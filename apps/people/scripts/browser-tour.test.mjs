import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, frames, type, see, gone, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// TOUR (S26): the five-minute demo of the README, start to end in one browser, on the day it
// is written for and with simulated activity. People change through "Switch demo user".
let server;
let page;
const ctrl = process.platform === 'darwin' ? 4 : 2;
const hr = { email: 'hr@people.example', password: 'people-hr-1', name: 'Kari Moen' };
const manager = { email: 'manager@people.example', password: 'people-manager-1', name: 'Henrik Solberg' };
const employee = { email: 'employee@people.example', password: 'people-employee-1', name: 'Maja Lunde' };
const newhire = { name: 'Sofie Dahl' };
const admin = { name: 'Tor Halvorsen' };

before(async () => {
  server = await startApp({ args: ['--clock', '2026-12-14T09:00:00+01:00', '--simulate', '--simulate-interval', '1s'] });
  page = await browser({ waitMs: 30000 });
  await page.setViewport(1280, 900, { mobile: false });
  await page.navigate(server.url + '/');
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const text = selector => page.evaluate(`document.querySelector(${JSON.stringify(selector)})?.innerText || ''`);

async function goTo(name, path) {
  await page.click(`nav a[href="${path}"]`);
  await page.wait(`location.pathname === ${JSON.stringify(path)} && document.querySelector("h1")`, name);
}

// The search page is an entry of its own ("All results"), so wait for the person.
async function palette(words, name, address) {
  await page.key('k', ctrl);
  await page.wait('!!document.querySelector("[role=dialog] input, [role=combobox]")', 'the palette');
  await type(page, words);
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(o => o.innerText.includes(${JSON.stringify(name)}))`, `${name} in the palette`);
  await page.key('Enter');
  await page.wait(`location.pathname === ${JSON.stringify(address)}`, address);
}

async function option(id, words) {
  await page.click('#' + id);
  await page.wait(`document.querySelector('[id^="${id}-opt-"]')`, 'the options of ' + id);
  await page.click(`[id^="${id}-opt-"]`, words);
  await frames(page);
}

async function become(user) {
  await page.click('button[aria-haspopup="menu"][id^="user-menu"]');
  const item = `Array.from(document.querySelectorAll('[role=menuitemradio]')).find(i => i.textContent.includes(${JSON.stringify(user.name)}))`;
  await page.wait(`!!${item}`, 'the demo user ' + user.name);
  await page.evaluate(`${item}.scrollIntoView({ block: 'center' })`);
  const id = await page.evaluate(`${item}.id`);
  if (id) await page.click('#' + id); else await page.evaluate(`${item}.click()`);
  await page.wait(`document.querySelector('button[aria-haspopup="menu"][id^="user-menu"]')?.innerText.includes(${JSON.stringify(user.name)}) || document.querySelector('header')?.innerText.includes(${JSON.stringify(user.name)})`, 'signed in as ' + user.name);
  await page.wait('!!document.querySelector("nav a[href=\\"/leave\\"]")', 'the navigation of ' + user.name);
}

const matrixCell = (role, permission) => `Array.from(document.querySelectorAll('#role-matrix [role=gridcell]')).find(c => (c.getAttribute('aria-label') || '').startsWith(${JSON.stringify(role + ', ' + permission)}))`;

test('TOUR the five-minute demo of the README, step by step', { timeout: 400000 }, async t => {
  const hrCookie = await sessionCookie(server.url, hr.email, hr.password);
  const managerCookie = await sessionCookie(server.url, manager.email, manager.password);

  await t.test('1 Home lives: the figures, and a new line in the activity without a reload', async () => {
    await signIn(page, server.url, hr, 'Home');
    for (const tile of ['headcount', 'joiners', 'leavers', 'sick-rate', 'away-today', 'requests-waiting']) await page.wait(`/\\d/.test(document.querySelector('#tile-${tile}')?.innerText || '')`, 'the tile ' + tile);
    await page.wait('!!document.querySelector("#block-activity li, #block-activity [role=listitem]")', 'the latest activity');
    const before = await text('#block-activity');
    await page.wait(`document.querySelector('#block-activity').innerText !== ${JSON.stringify(before)}`, 'a new line of activity');
  });

  await t.test('2 The palette opens Ingrid Nygaard, whose promotion is scheduled', async () => {
    await palette('nyg', 'Ingrid Nygaard', '/people/10');
    await page.click('[role=tab], nav a[href="/people/10/job"], a[href="/people/10/job"]', 'Job and pay');
    await page.wait('location.pathname === "/people/10/job"', 'Job and pay');
    await see(page, 'Position in the band');
    await see(page, 'Scheduled');
    await gone(page, 'Outside the band');
  });

  await t.test('3 Jonas Berg is promoted: a salary over the band needs the tick', async () => {
    await palette('jonas berg', 'Jonas Berg', '/people/11');
    await page.click('button[aria-haspopup="menu"][id^="employee-actions-11"]');
    await page.wait('Array.from(document.querySelectorAll("[role=menuitem]")).some(i => i.textContent.includes("Change job or pay"))', 'the action');
    await page.evaluate('Array.from(document.querySelectorAll("[role=menuitem]")).find(i => i.textContent.includes("Change job or pay")).click()');
    await page.wait('document.querySelector("#change-kind-of-change")', 'the form');
    await option('change-kind-of-change', 'Promotion');
    await fill(page, 'Effective from', '2027-01-01');
    await fill(page, 'Job title', 'Staff Engineer');
    await fill(page, 'Annual salary', '3000000');
    await page.click('#save-change');
    await see(page, 'confirm that it is outside the band');
    await page.click('#change-outside-the-band');
    await page.click('#save-change');
    await page.wait('location.pathname === "/people/11/job"', 'the record after saving');
    await see(page, 'Scheduled');
    const job = (await api(server.url, hrCookie, 'GET', '/api/employees/11/records')).body.job;
    assert.equal(job.find(r => r.state === 'scheduled').title, 'Staff Engineer');
  });

  await t.test('4 History: choose a change, compare two records, and read the record as of last year', async () => {
    await page.navigate(server.url + '/people/10/history');
    await page.wait('document.querySelectorAll("tbody tr input[type=checkbox]").length >= 2', 'the job records');
    await page.evaluate('Array.from(document.querySelectorAll("tbody tr input[type=checkbox]")).slice(0, 2).forEach(b => b.click())');
    await page.wait('!!document.querySelector("#compare-records")', 'the comparison');
    await fill(page, 'As of', '2025-12-01');
    await see(page, 'Showing the record as it was on 2025-12-01');
    assert.deepEqual(await checkPage(page), []);
  });

  await t.test('5 The organization on 1 January lists both promotions', async () => {
    await goTo('the organization', '/org');
    await page.click('label', 'By reporting line');
    await fill(page, 'As of', '2027-01-01');
    await page.wait('/Nygaard/.test(document.querySelector("#org-banner")?.innerText) && /Jonas Berg/.test(document.querySelector("#org-banner").innerText)', 'the planned moves of both');
  });

  let request;
  await t.test('6 Maja asks for a week off with a holiday in it', async () => {
    await become(employee);
    await goTo('My time off', '/leave');
    await page.navigate(server.url + '/leave/new');
    await page.wait('document.querySelector("#leave-period-from")', 'the form');
    for (const [id, value] of [['leave-period-from', '2027-05-17'], ['leave-period-to', '2027-05-21']]) {
      await page.evaluate(`(() => { const c = document.getElementById('${id}'); c.focus(); c.select(); })()`);
      await page.send('Input.insertText', { text: value });
      await page.key('Tab');
    }
    await page.wait('/4 working days/.test(document.querySelector("#leave-preview")?.innerText)', 'four working days');
    const preview = await text('#leave-preview');
    for (const words of ['2027-05-17', 'projected', '2027']) assert.ok(preview.includes(words), `${words} in: ${preview}`);
    await page.click('#send-leave');
    await page.wait('/^[/]leave[/]requests[/][0-9]+$/.test(location.pathname)', 'the request');
    request = Number((await page.evaluate('location.pathname')).split('/').pop());
  });

  await t.test('7 Henrik approves it with a, undoes with u, approves again, and the calendar shows it', async () => {
    await become(manager);
    await goTo('the Inbox', '/inbox');
    const line = `document.getElementById('inbox-queue-item-${request}') || Array.from(document.querySelectorAll('[id^=inbox-queue-item-]')).find(e => e.innerText.includes('2027-05-17'))`;
    await page.wait(`!!(${line})`, 'the request in the queue');
    const id = await page.evaluate(`(${line}).id`);
    const status = async () => (await api(server.url, managerCookie, 'GET', `/api/leave/requests/${request}`)).body.request.status;
    const press = async (key, said, wanted) => {
      await page.click('#' + id);
      await page.key(key);
      await see(page, said);
      assert.equal(await status(), wanted);
    };
    await press('a', 'Approved.', 'approved');
    // The line has left the queue, so "u" is pressed on another one, or Undo in the message.
    await page.click('button', 'Undo');
    await see(page, 'Decision undone.');
    assert.equal(await status(), 'pending');
    await page.wait(`!!document.getElementById(${JSON.stringify(id)})`, 'the request is back');
    await press('a', 'Approved.', 'approved');
    await page.navigate(server.url + '/leave/calendar?month=2027-05');
    await page.wait('!!document.querySelector("[data-absence=\\"2027-05-18\\"]")', 'the vacation in May');
  });

  await t.test('8 Pay is restricted for the manager', async () => {
    await page.navigate(server.url + '/people/20/job');
    await see(page, 'Restricted');
  });

  await t.test('9 The administrator opens it, and the employee sees who looked', async () => {
    await become(admin);
    await goTo('Roles', '/admin/roles');
    const cell = matrixCell('Manager', "See the team's pay");
    await page.wait(`!!${cell}`, 'the cell');
    await page.evaluate(`(${cell}).scrollIntoView({ block: 'center' })`);
    await page.evaluate(`(${cell}).click()`);
    await page.click('#roles-save');
    await see(page, 'The permissions are saved.');
    await become(manager);
    await page.navigate(server.url + '/people/20/job');
    await page.wait('/NOK|DKK/.test(document.body.innerText)', 'an amount');
    await gone(page, 'Restricted');
    await become(employee);
    await page.navigate(server.url + '/people/20/activity');
    await see(page, 'Who has seen my data');
    await see(page, 'Henrik Solberg');
  });

  await t.test('10 Calibration: two ratings change and the distribution follows', async () => {
    await become(hr);
    await page.navigate(server.url + '/reviews/cycles/4/calibration');
    await page.wait('document.querySelectorAll("#calibration-grid [role=gridcell]").length > 8', 'the grid');
    const chart = () => text('#calibration-distribution');
    const before = await chart();
    const rows = (await api(server.url, hrCookie, 'GET', '/api/review-cycles/4/calibration')).body.rows;
    for (const row of [1, 2]) {
      const spot = await page.evaluate(`(() => { const c = document.querySelectorAll('#calibration-grid [role=row]')[${row}].querySelectorAll('[role=gridcell]')[5]; c.scrollIntoView({ block: 'center', inline: 'center' }); const r = c.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
      await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...spot, button: 'left', clickCount: 1 });
      await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...spot, button: 'left', clickCount: 1 });
      await frames(page);
      await type(page, rows[row - 1].final === 1 ? '2' : '1');
      await page.key('Enter');
    }
    await page.wait(`document.querySelector('#calibration-distribution').innerText !== ${JSON.stringify(before)}`, 'the chart to follow');
    await page.click('#calibration-save');
    await see(page, '2 ratings saved.');
  });

  await t.test("11 Sofie finishes the two open tasks of her checklist, and the next stage opens", async () => {
    const run = (await api(server.url, hrCookie, 'GET', '/api/employees/27/checklists')).body.items.find(r => r.kind === 'onboarding');
    await goTo('the checklists', '/checklists');
    await page.click('main input[type=search], main .klar-table input');
    await type(page, 'Sofie');
    await page.click(`main a[href="/checklists/${run.id}"]`);
    await page.wait(`location.pathname === '/checklists/${run.id}' && document.querySelector('[id^=tasks-active-]')`, "Sofie's checklist");
    const tasks = (await api(server.url, hrCookie, 'GET', `/api/checklists/${run.id}`)).body.tasks;
    const bank = tasks.find(x => x.itemId === 'bank');
    const handbook = tasks.find(x => x.itemId === 'handbook');
    await page.wait('!!document.querySelector("#tasks-active-before")', 'the stage before the first day');
    assert.equal(await page.evaluate(`!!document.querySelector('#task-read-${handbook.id}')`), false, 'only Sofie can accept the handbook');
    // The two open tasks are Sofie's own: she fills in the account on her record and accepts the text.
    await become(newhire);
    await page.navigate(server.url + '/checklists/' + run.id);
    await page.click(`#task-fill-${bank.id}`);
    await page.wait('location.pathname === "/people/27/edit"', 'her record');
    await fill(page, 'Bank account', '86011117947');
    await page.click('#save-employee');
    await page.wait('location.pathname !== "/people/27/edit"', 'the record after saving');
    await page.navigate(server.url + '/checklists/' + run.id);
    await page.wait(`document.querySelector('#task-${bank.id}')?.dataset.status === 'done'`, 'the bank details are done');
    await page.click(`#task-read-${handbook.id}`);
    await page.click(`#task-accept-${handbook.id}`);
    await page.wait('!!document.querySelector("#tasks-active-wait")', 'the next stage');
    // The process is for those who run checklists.
    await become(hr);
    await page.navigate(server.url + '/checklists/' + run.id);
    await page.click('[role=tab]', 'Process');
    await page.wait('!!document.querySelector("#stage-wait")', 'the process');
  });

  await t.test('12 Settings: Norwegian, dark and compact, also after a reload', async () => {
    await goTo('the settings', '/settings');
    for (const [id, words] of [['settings-theme', 'Dark'], ['settings-density', 'Compact'], ['settings-language', 'Norsk (bokmål)']]) await option(id, words);
    await page.wait('document.title.startsWith("Innstillinger")', 'the page in Norwegian');
    await page.navigate(server.url + '/');
    await page.wait('document.querySelector("h1")?.textContent.includes("Oversikt")', 'Home in Norwegian after a reload');
    assert.deepEqual(await checkPage(page), []);
    assert.deepEqual(problems(page, /status of (401|403|409|422)/), []);
  });
});
