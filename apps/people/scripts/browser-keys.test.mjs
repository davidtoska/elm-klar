import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, frames, type, see, api, sessionCookie, checkPage, problems } from './server.mjs';

// K1 (S24): the application by keys alone. No case here presses the mouse or calls focus():
// focus starts where the page left it and moves with Tab, as it does for a person.
let server;
let page;
const ctrl = process.platform === 'darwin' ? 4 : 2;
const admin = { email: 'admin@people.example', password: 'people-admin-1' };
const hr = { email: 'hr@people.example', password: 'people-hr-1' };
const manager = { email: 'manager@people.example', password: 'people-manager-1' };
const employee = { email: 'employee@people.example', password: 'people-employee-1' };
const allowed = /status of (401|403|422)/;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  await page.navigate(server.url + '/');
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
  await page.navigate(server.url + '/');
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const active = 'document.activeElement';

// Presses Tab until the focused element matches; fails with the stops it saw.
async function tabTo(expression, description, limit = 60) {
  const stops = [];
  for (let i = 0; i < limit; i++) {
    if (await page.evaluate(`(() => { const e = ${active}; return !!(${expression}); })()`)) return i;
    stops.push(await page.evaluate(`(${active}.getAttribute('aria-label') || ${active}.id || ${active}.textContent || ${active}.tagName).trim().slice(0, 30)`));
    await page.key('Tab');
    await frames(page);
  }
  throw Error(`Tab never reached ${description}: ${JSON.stringify(stops)}`);
}

const onSomething = where => page.wait(`${active} !== document.body`, `focus on something ${where}`);

async function keysIn(user) {
  await page.wait('document.querySelector("#sign-in-email")', 'the sign-in page');
  await tabTo('e.id === "sign-in-email"', 'the email field');
  await page.key('a', ctrl);
  await type(page, user.email);
  await page.key('Tab');
  await type(page, user.password);
  await page.key('Enter');
  await page.wait('document.querySelector("h1")?.textContent.includes("Home")', 'Home');
  await frames(page);
}

async function keysOut() {
  await tabTo('e.id === "sign-out"', 'Sign out', 120);
  await page.key('Enter');
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
}

test('K1 a manager approves from the Inbox: sign in, g i, a, u, then the help and back, all by keys', { timeout: 180000 }, async () => {
  const mine = await sessionCookie(server.url, employee.email, employee.password);
  const theirs = await sessionCookie(server.url, manager.email, manager.password);
  const made = await api(server.url, mine, 'POST', '/api/leave/requests', { type: 'vacation', startDate: '2027-02-01', endDate: '2027-02-03', reason: 'K1' });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const next = await api(server.url, mine, 'POST', '/api/leave/requests', { type: 'vacation', startDate: '2027-02-08', endDate: '2027-02-09', reason: 'K1' });
  assert.equal(next.status, 201, JSON.stringify(next.body));
  for (const i of (await api(server.url, theirs, 'GET', '/api/inbox')).body.items.filter(i => i.kind === 'followup')) {
    assert.equal((await api(server.url, theirs, 'POST', `/api/leave/follow-ups/${i.id}/done`, { note: '' })).status, 200);
  }
  // A seeded request of two steps stays pending after the manager's yes: this case takes the two above.
  for (const i of (await api(server.url, theirs, 'GET', '/api/inbox')).body.items.filter(i => i.id !== made.body.id && i.id !== next.body.id)) {
    assert.ok((await api(server.url, theirs, 'POST', `/api/leave/requests/${i.id}/decision`, { approve: true, comment: '' })).status < 300);
  }
  await keysIn(manager);
  await type(page, 'gi');
  await page.wait('location.pathname === "/inbox" && document.querySelector("#inbox-approve")', 'the Inbox and its first line');
  await onSomething('after g i');
  const head = (await api(server.url, theirs, 'GET', '/api/inbox')).body.items[0].id;
  await tabTo('e.id.startsWith("inbox-queue-item-")', 'the selected line of the queue');
  await page.key('a');
  await see(page, 'Approved.');
  const statusOf = async () => (await api(server.url, theirs, 'GET', `/api/leave/requests/${head}`)).body.request.status;
  assert.equal(await statusOf(), 'approved');
  // The line is gone; focus is still in the page, so the next key needs no mouse.
  // The next line has it (WorkQueue.focusSelected), so its keys work at once.
  await page.wait('document.activeElement?.id.startsWith("inbox-queue-item-") && document.activeElement.isConnected', 'focus on the next line');
  await page.key('u');
  await see(page, 'Decision undone.');
  assert.equal(await statusOf(), 'pending');
  // An undo reads the queue again too, and the line that came back has the focus.
  await page.wait(`document.activeElement?.id.startsWith("inbox-queue-item-") && document.activeElement.id.includes("${head}")`, 'focus on the line that came back');
  // The help opens over the page, lists the keys of the Inbox too, and gives focus back.
  const before = await page.evaluate(`${active}.id || ${active}.textContent`);
  await type(page, '?');
  await see(page, 'Keyboard shortcuts');
  // Group names are drawn in capitals, so the comparison ignores case.
  const help = await page.evaluate('document.querySelector("[role=dialog]").innerText');
  for (const line of ['Go to Home', 'Go to the search box of the list', 'In the Inbox', 'Approve', 'Fill down']) assert.ok(help.toLowerCase().includes(line.toLowerCase()), `the help lists ${line}: ${help}`);
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]")', 'the help to close');
  await page.wait(`(${active}.id || ${active}.textContent) === ${JSON.stringify(before)}`, 'focus back where it was: ' + before.slice(0, 60));
  await keysOut();
  assert.deepEqual(problems(page, allowed), []);
});

test('K1 HR edits a person: g p, /, a search, Enter on the row, the edit form, and Ctrl+K', { timeout: 180000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const person = (await api(server.url, cookie, 'GET', '/api/employees/31')).body;
  await keysIn(hr);
  await type(page, 'gp');
  await page.wait('location.pathname === "/people" && document.querySelectorAll("tbody tr").length > 1', 'the Directory');
  await onSomething('after g p');
  await type(page, '/');
  await page.wait(`${active}.id === "directory-search"`, 'the search box after /');
  await type(page, person.number);
  await page.wait('document.querySelectorAll("tbody tr").length === 1', 'one row');
  await tabTo('e.tagName === "TR"', 'the row');
  await page.key('Enter');
  await page.wait('location.pathname === "/people/31"', 'the record');
  await onSomething('on the record');
  await page.wait('!!document.querySelector("a[href=\\"/people/31/edit\\"], #employee-edit")', 'the way to the form');
  await tabTo('(e.getAttribute("href") || "") === "/people/31/edit" || e.id === "edit-employee"', 'Edit', 120);
  await page.key('Enter');
  await page.wait('document.querySelector("#save-employee")', 'the edit form');
  await tabTo('e.id === "employee-address"', 'the address', 120);
  await page.key('a', ctrl);
  await type(page, 'K1 Tastgata 1, Oslo');
  await tabTo('e.id === "save-employee"', 'Save', 120);
  await page.key('Enter');
  await page.wait('location.pathname === "/people/31"', 'the record after saving');
  assert.equal((await api(server.url, cookie, 'GET', '/api/employees/31')).body.address, 'K1 Tastgata 1, Oslo');
  await onSomething('after saving');
  // The palette opens from anywhere, goes to what was typed, and Escape gives focus back.
  const before = await page.evaluate(`${active}.id || ${active}.tagName`);
  await page.key('k', ctrl);
  await page.wait('!!document.querySelector("[role=dialog] input, [role=combobox]")', 'the palette');
  await page.key('Escape');
  await page.wait(`!document.querySelector("#palette-input") || !document.querySelector("#palette-input").offsetParent`, 'the palette to close');
  assert.equal(await page.evaluate(`${active}.id || ${active}.tagName`), before, 'focus is back');
  await page.key('k', ctrl);
  await page.wait('!!document.querySelector("[role=dialog] input, [role=combobox]")', 'the palette again');
  await type(page, 'absence cal');
  await page.wait('Array.from(document.querySelectorAll("[role=option]")).some(o => o.innerText.includes("Absence calendar"))', 'the entry');
  await page.key('Enter');
  await page.wait('location.pathname === "/leave/calendar"', 'the calendar');
  assert.deepEqual(problems(page, allowed), []);
});

test('K1 the absence matrix and the organization tree are operable by keys alone', { timeout: 180000 }, async () => {
  // The matrix: Tab reaches a person's row, the arrows move between people, Enter opens the
  // days of the person, Escape goes back to the same row.
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'the matrix');
  await tabTo('e.tagName === "TR"', 'a row of the matrix', 120);
  const first = await page.evaluate(`${active}.innerText.split("\\n")[0]`);
  await page.key('ArrowDown');
  await frames(page);
  const name = await page.evaluate(`${active}.querySelector("td, th").innerText`);
  assert.ok(!first.startsWith(name), 'the arrow moved to the next person');
  await page.key('Enter');
  await page.wait('document.querySelector("[role=dialog]")', 'the drawer of the person');
  assert.ok((await page.evaluate('document.querySelector("[role=dialog]").innerText')).includes(name), 'the drawer is about ' + name);
  assert.deepEqual(await checkPage(page), []);
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]")', 'the drawer to close');
  await frames(page);
  assert.ok(await page.evaluate(`!!${active}.closest("tr") && ${active}.closest("tr").innerText.includes(${JSON.stringify(name)})`), 'focus is back in the row: ' + await page.evaluate(`${active}.outerHTML.slice(0, 200)`));
  // The tree: arrows move, Right opens a branch, Space shows the details.
  await type(page, 'go');
  await page.wait('location.pathname === "/org" && document.querySelectorAll("[role=treeitem]").length > 2', 'the tree');
  await onSomething('after g o');
  await tabTo('e.getAttribute("role") === "treeitem"', 'the tree', 120);
  await page.key('ArrowDown');
  const unit = await page.evaluate(`${active}.innerText.split("\\n")[0]`);
  await page.key(' ');
  await page.wait(`document.querySelector("#org-edit") && Array.from(document.querySelectorAll("h2, h3")).some(h => ${JSON.stringify(unit)}.startsWith(h.innerText.trim()))`, 'the details of ' + unit);
  // A dialog of the page gives focus back to its button.
  await tabTo('e.id === "org-move"', 'Move', 120);
  await page.key('Enter');
  await page.wait('document.querySelector("#move-save")', 'the move dialog');
  await page.key('Escape');
  await page.wait('!document.querySelector("#move-save")', 'the dialog to close');
  await page.wait(`${active}.id === "org-move"`, 'focus back on Move');
  assert.deepEqual(problems(page, allowed), []);
});

test('Every disabled control says why, and at 200 % zoom nothing scrolls sideways', { timeout: 240000 }, async () => {
  await keysOut();
  await keysIn(admin);
  // 200 % of a 1280 px window is a page of 640 CSS pixels.
  await page.send('Emulation.setDeviceMetricsOverride', { width: 640, height: 450, deviceScaleFactor: 2, mobile: false });
  const found = [];
  for (const path of ['/', '/people', '/people/5', '/people/5/edit', '/leave/new', '/leave/calendar', '/org', '/pay/bands', '/admin/roles', '/audit']) {
    await page.navigate(server.url + path);
    await page.wait('document.querySelector("h1") && !document.body.innerText.includes("Loading")', 'the page ' + path);
    await frames(page);
    const over = await page.evaluate('document.documentElement.scrollWidth - document.documentElement.clientWidth');
    if (over > 1) found.push(`${path} is ${over} px too wide at 200 %`);
    // Buttons that only wait for a change (Save, Discard) and the ends of a pager explain
    // themselves; every other disabled control has a description or stands in a field with a hint.
    const mute = await page.evaluate(`Array.from(document.querySelectorAll('button, input, select, textarea')).filter(e => (e.disabled || e.getAttribute('aria-disabled') === 'true') && e.getClientRects().length > 0).filter(e => !e.getAttribute('aria-describedby') && !e.title && !/^(Save|Discard|Previous|Next|First|Last)/i.test(e.getAttribute('aria-label') || e.innerText || '')).map(e => (e.getAttribute('aria-label') || e.innerText || e.id || e.outerHTML).slice(0, 60))`);
    for (const e of mute) found.push(`${path}: "${e}" is disabled without a reason`);
  }
  assert.deepEqual(found, []);
  assert.deepEqual(problems(page, allowed), []);
});
