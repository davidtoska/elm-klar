import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, checkPage, problems } from './server.mjs';

// S36: SLA plans and business hours. J15: a target changed in the grid gives a new ticket
// another due time. The calendar's holidays, the recalculation and its count, the order of
// the plans, two people saving the same plan, and who may open the pages.
let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 30000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const user = role => [`${role}@helpdesk.test`, `helpdesk-${role}-1`];

// Signs a role in by its cookie and opens a page.
async function openAs(role, route) {
  const cookie = await sessionCookie(server.url, ...user(role));
  const [name, value] = cookie.split('=');
  await page.send('Network.clearBrowserCookies');
  await page.send('Network.setCookie', { name, value, url: server.url });
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait(`location.origin === ${JSON.stringify(new URL(server.url).origin)} && document.readyState === "complete" && !!document.querySelector("h1")`, 'the page');
  return cookie;
}

const text = selector => page.evaluate(`document.querySelector(${JSON.stringify(selector)})?.innerText || ''`);
const plans = async cookie => (await api(server.url, cookie, 'GET', '/api/sla/plans')).body.items;
const calendars = async cookie => (await api(server.url, cookie, 'GET', '/api/calendars')).body.items;
const cell = (row, column) => `Array.from(document.querySelectorAll('#sla-targets [role=row]')).find(r => r.innerText.includes(${JSON.stringify(row)}))?.querySelectorAll('[role=gridcell], [role=rowheader]')[${column}]`;

async function pressEnter() {
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13 });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13 });
}

// Focuses a cell of the grid with the mouse and types over it.
async function typeCell(row, column, value) {
  await page.wait(`!!(${cell(row, column)})`, `the cell ${column} of ${row}`);
  const box = await page.evaluate(`(() => { const c = ${cell(row, column)}; c.scrollIntoView({ block: 'center' }); const r = c.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  for (const type of ['mousePressed', 'mouseReleased']) await page.send('Input.dispatchMouseEvent', { type, x: box.x, y: box.y, button: 'left', clickCount: 1 });
  await page.wait(`(${cell(row, column)}).contains(document.activeElement)`, 'the focus in the cell');
  for (const digit of value) {
    await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: digit, text: digit, windowsVirtualKeyCode: digit.charCodeAt(0) });
    await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: digit, windowsVirtualKeyCode: digit.charCodeAt(0) });
  }
  await pressEnter();
  await page.wait(`(${cell(row, column)}).innerText.replace(/\\D/g, '') === ${JSON.stringify(value)}`, `${value} in the cell`);
}

test('J15 SLA plan: a changed target is saved, and a new ticket gets the new due time', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const cookie = await openAs('lead', '/sla');
  await page.wait('document.querySelectorAll("#sla-plans h2").length === 3', 'three plans');
  assert.match(await text('#sla-plans'), /Applies to organisations on Enterprise/);
  assert.deepEqual(await checkPage(page), []);
  const standard = (await plans(cookie))[2];
  const queue = 1;
  const orgs = (await api(server.url, cookie, 'GET', '/api/organisations?plan=standard&pageSize=100')).body.items.map(o => o.id);
  const customer = (await api(server.url, cookie, 'GET', '/api/customers?pageSize=100')).body.items.find(c => orgs.includes(c.orgId) && !c.blocked);
  const preview = async () => (await api(server.url, cookie, 'GET', `/api/sla/preview?customer=${customer.id}&queue=${queue}&priority=normal&channel=email`)).body;
  const before = await preview();
  assert.equal(before.planName, 'Standard');

  await page.click(`#sla-plan-edit-${standard.id}`);
  await page.wait('location.pathname === "/sla/plan/3" && !!document.querySelector("#sla-targets")', 'the editor');
  // The server's rule across two cells lands on its cell.
  await typeCell('Normal', 1, '9999');
  await page.click('#sla-plan-save');
  await page.wait(`(${cell('Normal', 1)}).getAttribute('aria-invalid') === 'true'`, 'the refused cell');
  assert.equal((await plans(cookie))[2].version, standard.version, 'nothing was saved');
  await typeCell('Normal', 1, '45');
  assert.match(await page.evaluate(`(${cell('Normal', 4)}).innerText`), /^45 min/, 'the words follow the typing');
  await page.click('#sla-plan-save');
  await page.wait('document.body.innerText.includes("Saved. The change applies to tickets created")', 'the answer');
  const saved = (await plans(cookie))[2];
  assert.equal(saved.targets.find(t => t.priority === 'normal').firstResponseMinutes, 45);
  assert.equal(saved.version, standard.version + 1);
  const after = await preview();
  // Wednesday 9 December 10:30 plus 45 business minutes.
  assert.equal(new Date(after.firstResponseDueAt).toISOString().slice(0, 16), '2026-12-09T10:15');
  assert.notEqual(after.firstResponseDueAt, before.firstResponseDueAt);
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of 422/), []);
});

test('J15b Calendar: a picked day is added and taken away, hours are checked, and the recalculation says its count', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const cookie = await openAs('lead', '/sla/calendar/3');
  const office = (await calendars(cookie))[2];
  await page.wait('!!document.querySelector("#sla-holidays")', 'the calendar');
  const day = label => `Array.from(document.querySelectorAll('#sla-holidays button')).find(b => (b.getAttribute('aria-label') || b.innerText).includes(${JSON.stringify(label)}))`;
  const press = async label => { await page.wait(`!!(${day(label)})`, label); await page.evaluate(`(${day(label)}).click()`); };
  await page.wait('document.querySelector("#sla-holiday-2026-12-25")?.value === "Christmas Day"', 'the holidays of 2026');
  // Add a company day, name it, and take Christmas Day away.
  await press('10 December 2026');
  await page.wait('!!document.querySelector("#sla-holiday-2026-12-10")', 'the new holiday in the table');
  await page.evaluate('(() => { const i = document.querySelector("#sla-holiday-2026-12-10"); i.focus(); i.select(); })()');
  await page.send('Input.insertText', { text: 'Company day' });
  await press('25 December 2026');
  await page.wait('!document.querySelector("#sla-holiday-2026-12-25")', 'Christmas Day gone');
  // Closing before opening is refused, on its day.
  await fill(page, 'Monday closes', '07:00');
  await page.click('#sla-calendar-save');
  await page.wait('document.querySelector("#sla-day-1").innerText.includes("Closing must be after opening.")', 'the message on Monday');
  await fill(page, 'Monday closes', '16:00');
  await page.click('#sla-calendar-save');
  await page.wait('!!document.querySelector("#sla-calendar-saved")', 'saved');
  const saved = (await calendars(cookie))[2];
  assert.equal(saved.version, office.version + 1);
  assert.ok(saved.holidays.some(h => h.date === '2026-12-10' && h.name === 'Company day'));
  assert.ok(!saved.holidays.some(h => h.date === '2026-12-25'));
  assert.equal(saved.hours.find(h => h.weekday === 1).closeMinute, 960);
  assert.deepEqual(await checkPage(page), []);

  // Recalculate: the dialog names the server's count, and tickets move.
  await page.click('a[href="/sla"]');
  await page.click('#sla-recalculate');
  const { active } = (await api(server.url, cookie, 'GET', '/api/sla/recalculate')).body;
  await page.wait(`document.querySelector("[role=alertdialog], [role=dialog]")?.innerText.includes("${active} active tickets")`, 'the count in the dialog');
  await page.click('[role=alertdialog] button, [role=dialog] button', 'Recalculate');
  await page.wait(`/${active} active tickets were recalculated; [1-9]\\d* got new due times/.test(document.body.innerText)`, 'what it did');
  await page.wait('!document.querySelector("[role=alertdialog], [role=dialog]")', 'the dialog closed');
  assert.deepEqual(problems(page, /status of 422/), []);
});

test('SLA order and conflict: the last plan stays last, a move can be undone, and my change goes on top of theirs', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const cookie = await openAs('admin', '/sla');
  const names = 'Array.from(document.querySelectorAll("#sla-plans h2")).map(h => h.innerText).join("|")';
  await page.wait(`${names} === "Enterprise 24/7|Business|Standard"`, 'the plans in order');
  await page.evaluate('Array.from(document.querySelectorAll("#sla-plans button")).find(b => /down/i.test(b.getAttribute("aria-label") || "") && !b.disabled && b.getAttribute("aria-disabled") !== "true").click()');
  await page.wait(`${names} === "Business|Enterprise 24/7|Standard"`, 'the new order');
  await page.wait('!!document.querySelector("#sla-order-undo")', 'Undo');
  for (let i = 0; (await plans(cookie))[0].name !== 'Business'; i++) assert.ok(i < 50, 'the order reached the server');
  await page.click('#sla-order-undo');
  await page.wait(`${names} === "Enterprise 24/7|Business|Standard"`, 'the old order');

  await page.click('#sla-plan-edit-2');
  await page.wait('location.pathname === "/sla/plan/2" && !!document.querySelector("#sla-targets")', 'the editor');
  await typeCell('Low', 3, '3000');
  const theirs = (await plans(cookie)).find(p => p.id === 2);
  const put = await api(server.url, cookie, 'PUT', '/api/sla/plans/2', { ...theirs, name: 'Business hours', position: undefined, calendarName: undefined, id: undefined });
  assert.equal(put.status, 200);
  await page.click('#sla-plan-save');
  await page.wait('!!document.querySelector("#sla-plan-conflict")', 'the conflict');
  await page.click('#sla-plan-keep');
  await page.wait('!document.querySelector("#sla-plan-conflict") && document.body.innerText.includes("Saved. The change applies")', 'saved on top');
  const merged = (await plans(cookie)).find(p => p.id === 2);
  assert.equal(merged.name, 'Business hours', 'their name');
  assert.equal(merged.targets.find(t => t.priority === 'low').resolutionMinutes, 3000, 'my target');

  // Unsaved work is asked about.
  await typeCell('Low', 3, '3100');
  await page.click('a[href="/sla"]');
  await page.wait('!!document.querySelector("[role=dialog], [role=alertdialog]")', 'the question');
  await page.click('[role=dialog] button, [role=alertdialog] button', 'Leave');
  await page.wait('location.pathname === "/sla"', 'the list');
  assert.equal((await plans(cookie)).find(p => p.id === 2).targets.find(t => t.priority === 'low').resolutionMinutes, 3000);
  assert.deepEqual(problems(page, /status of 409/), []);
});

test('SLA roles and Norwegian: an agent and an editor get No access; the pages are Norwegian and fit 390 px', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  for (const role of ['observer', 'agent', 'editor']) {
    for (const route of ['/sla', '/sla/plan/1', '/sla/calendar/1']) {
      await openAs(role, route);
      await page.wait('document.body.innerText.includes("Change SLA plans")', `No access for ${role} on ${route}`);
      assert.ok(!(await page.evaluate('!!document.querySelector("nav a[href=\\"/sla\\"]")')), 'no navigation entry');
    }
  }
  const cookie = await sessionCookie(server.url, ...user('lead'));
  const preferences = locale => api(server.url, cookie, 'PUT', '/api/preferences', { locale, mode: 'light', density: 'normal' });
  assert.equal((await preferences('nb')).status, 200);
  await page.setViewport(390, 844, { mobile: true });
  try {
    for (const [route, words] of [['/sla', 'Regn ut aktive saker på nytt'], ['/sla/plan/3', 'Første svar'], ['/sla/calendar/3', 'Åpningstider']]) {
      await openAs('lead', route);
      await page.wait(`document.body.innerText.includes(${JSON.stringify(words)})`, words);
      assert.ok(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), `${route} does not scroll sideways`);
      assert.deepEqual(await checkPage(page), []);
    }
  } finally {
    await preferences('en');
    await page.setViewport(1280, 900, { mobile: false });
  }
  assert.deepEqual(problems(page, /status of 40[13]/), []);
});
