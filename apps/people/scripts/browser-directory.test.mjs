import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// The Directory's saved views, bulk reassign and CSV (S8b): J17 a saved view on the
// Directory, "My reports" as the manager, J9 bulk reassign with "select all matching", and
// C15 the CSV of the list. One server, small seed.
let server;
let page;
const manager = { email: 'manager@people.example', password: 'people-manager-1' };
const hr = { email: 'hr@people.example', password: 'people-hr-1' };
const allowed = /status of (401|409|422)|[/]api[/](employees|saved-views|departments|employee-options)[/]?/;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  await page.navigate(server.url + '/');
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

async function signOutAndIn(user) {
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-out") || document.querySelector("#sign-in")', 'the shell or the sign-in page');
  if (await page.evaluate('!!document.querySelector("#sign-out")')) {
    await page.click('#sign-out');
    await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  }
  await signIn(page, server.url, user, 'Home');
}

async function typeInto(selector, text) {
  await page.evaluate(`(() => { const c = document.querySelector(${JSON.stringify(selector)}); c.focus(); c.select && c.select(); })()`);
  await page.send('Input.insertText', { text });
}

test('"My reports" as the manager lists exactly the 8 reports; the address carries the view', { timeout: 120000 }, async () => {
  await signOutAndIn(manager);
  await page.navigate(server.url + '/people?view=' + encodeURIComponent('My reports'));
  await page.wait('document.querySelectorAll("tbody tr").length >= 1', 'rows');
  await page.wait('document.querySelectorAll("tbody tr").length === 8', 'exactly 8 rows');
  assert.ok((await page.evaluate('location.search')).includes('view=My'), 'the view is in the address');
  assert.equal(await page.evaluate('!!document.querySelector("#bulk-manager")'), false, 'a manager has no bulk actions');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('J17 A saved view on the Directory: save, reload, apply; the address carries the view and the filter', { timeout: 150000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  await signOutAndIn(hr);
  await page.navigate(server.url + '/people?view=' + encodeURIComponent('Starting soon'));
  await page.wait('document.querySelectorAll("tbody tr").length >= 1', 'rows');
  const starting = (await api(server.url, cookie, 'GET', '/api/employees?state=starting&pageSize=1')).body.total;
  assert.ok(starting >= 1, 'someone is starting');
  await page.wait(`document.querySelectorAll("tbody tr").length === ${Math.min(starting, 25)}`, 'the starting people');
  assert.ok((await page.evaluate('location.search')).includes('view=Starting'), 'the view is in the address');

  await page.click('#directory-views button');
  await page.click('button', 'Save current view ...');
  await page.wait('document.querySelector("input[type=text]:focus, [role=dialog] input")', 'the name field');
  await page.send('Input.insertText', { text: 'My starters' });
  await page.key('Enter');
  await page.wait(`(async () => (await (await fetch('/api/saved-views?list=directory')).json()).items.some(v => v.name === 'My starters'))()`, 'the view on the server');
  await page.navigate(server.url + '/people?view=' + encodeURIComponent('My starters'));
  await page.wait(`document.querySelectorAll("tbody tr").length === ${Math.min(starting, 25)}`, 'the same rows after a reload');
  assert.ok((await page.evaluate('location.search')).includes('view=My'), 'the saved view is in the address after a reload');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('J9 Bulk reassign: select all matching, change manager from next month; the records are scheduled and the organisation shows them', { timeout: 240000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const mine = (await api(server.url, await sessionCookie(server.url, manager.email, manager.password), 'GET', '/api/session')).body.user.employeeId;
  const day = '2026-07-01';
  // A boss whose reports can all change from that day (a planned record would block a later one).
  const everyone = (await api(server.url, cookie, 'GET', '/api/employees?state=active&pageSize=200')).body.items;
  const reports = new Map();
  for (const p of everyone) if (p.managerId) reports.set(p.managerId, [...(reports.get(p.managerId) || []), p]);
  let boss = null;
  for (const [id, list] of reports) {
    if (id === mine || list.length < 2 || list.length > 12) continue;
    let fine = true;
    for (const p of list) {
      const preview = await api(server.url, cookie, 'GET', `/api/employees/${p.id}/change-preview?effectiveFrom=${day}&reason=reorganisation&managerId=${mine}`);
      if (preview.status !== 200) { fine = false; break; }
    }
    if (fine) { boss = { id, list }; break; }
  }
  assert.ok(boss, 'a boss with changeable reports');
  const target = (await api(server.url, cookie, 'GET', `/api/employees/${mine}`)).body;
  const targetName = `${target.firstName} ${target.lastName}`;

  await signOutAndIn(hr);
  await page.navigate(server.url + '/people?managerId=' + boss.id);
  await page.wait(`document.querySelectorAll("tbody tr").length === ${boss.list.length}`, 'the reports of the boss');
  await page.click('thead input[type=checkbox]');
  const more = `Array.from(document.querySelectorAll('button')).find(b => /^Select all \\d+ matching/.test(b.textContent.trim()))`;
  if (await page.evaluate(`!!(${more})`)) await page.click('button', await page.evaluate(`${more}.textContent.trim()`));
  await page.wait('document.querySelector("#bulk-manager")', 'the bulk actions');
  await page.click('#bulk-manager');
  await page.wait('document.querySelector("#directory-bulk-manager")', 'the dialog');
  await page.wait('document.querySelector("[aria-modal=true]")?.contains(document.activeElement)', 'the focus in the dialog');
  assert.deepEqual(await page.evaluate('Array.from(document.querySelectorAll("[id]")).map(e => e.id).filter((x, i, all) => all.indexOf(x) !== i)'), [], 'one element for each id');
  await page.click('#directory-bulk-manager');
  await page.send('Input.insertText', { text: target.lastName });
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(o => o.textContent.includes(${JSON.stringify(targetName)}))`, 'the new manager among the options');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).find(o => o.textContent.includes(${JSON.stringify(targetName)})).click()`);
  await typeInto('#directory-bulk-date', day);
  await page.key('Tab');
  await page.click('#bulk-apply');
  await page.wait('document.querySelector("#bulk-outcome")', 'the outcome');
  const text = await page.evaluate('document.querySelector("#bulk-outcome").innerText');
  assert.ok(text.includes(String(boss.list.length)), text);
  await page.wait('document.activeElement?.id === "bulk-outcome"', 'the focus on the outcome, since the button is gone');

  const planned = (await api(server.url, cookie, 'GET', `/api/org/planned?asOf=${day}`)).body.items.filter(m => m.effectiveFrom === day && boss.list.some(p => p.id === m.employeeId));
  assert.equal(planned.length, boss.list.length, 'one scheduled record each');
  const under = (await api(server.url, cookie, 'GET', `/api/employees/${mine}/reports?asOf=${day}`)).body.items.map(r => r.id);
  for (const p of boss.list) assert.ok(under.includes(p.id), `${p.firstName} reports to ${targetName} from ${day}`);
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('C15 The CSV button downloads the Directory: total + 1 lines, the same filters', { timeout: 180000 }, async () => {
  await signOutAndIn(hr);
  await page.navigate(server.url + '/people?state=active');
  await page.wait('document.querySelector("#export-csv")', 'the CSV button');
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const list = (await api(server.url, cookie, 'GET', '/api/employees?state=active&pageSize=1')).body;
  const file = await page.evaluate(`fetch('/api/employees/export.csv?state=active', { credentials: 'same-origin' }).then(r => r.text().then(t => ({ type: r.headers.get('content-type'), disposition: r.headers.get('content-disposition'), text: t })))`);
  assert.ok(file.type.startsWith('text/csv') && file.disposition.startsWith('attachment'), JSON.stringify(file.type + file.disposition));
  assert.equal(file.text.replace(/^﻿/, '').trim().split(/\r?\n/).length, list.total + 1, 'total + 1 lines');
});
