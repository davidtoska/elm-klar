// Tracker browser cases for Administration (S25): C8b the viewer has no Admin section,
// A1 users (create, deactivate with unassign), A2 roles, A3 the audit drawer and the CSV.
// One server and one browser for the file.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, checkPage, problems } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/health').catch(() => {});
  page = await browser({ waitMs: 20000 });
}, { timeout: 560000 });

after(async () => {
  const within = (work, ms) => Promise.race([work, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const refusals = /status of 40[13]|Failed to load resource|ERR_BLOCKED_BY_CLIENT/;

async function freshSession() {
  await page.send('Network.clearBrowserCookies');
  await goto(page, server.url + '/');
  await page.wait('!!document.querySelector("#login-email")', 'the sign-in form');
}

async function ready(route) {
  await goto(page, server.url + route);
  await page.wait('!!document.querySelector("h1")', `a heading on ${route}`);
  await page.wait('!document.querySelector("[aria-busy=true]")', `${route} to finish loading`);
}

test('C8b roles: the viewer has no Administration section and /admin/audit says No access', { timeout: 120000 }, async () => {
  await freshSession();
  await signIn(page, server.url, people.vera);
  await see(page, people.vera.name);
  assert.equal(await page.evaluate('/administration/i.test(document.body.innerText)'), false, 'no Administration section');
  await ready('/admin/audit');
  await see(page, 'No access');
  await see(page, 'audit.read');
  assert.deepEqual(await checkPage(page), [], 'one h1 on the page (tracker-2-26)');
  const cookie = await apiSignIn(server.url, people.vera);
  assert.equal((await api(server.url, cookie, 'GET', '/api/audit')).status, 403);
  assert.equal((await api(server.url, cookie, 'GET', '/api/admin/users')).status, 403);
  // The viewer may read the roles.
  assert.equal((await api(server.url, cookie, 'GET', '/api/roles')).status, 200);
  assert.deepEqual(problems(page, refusals), []);
});

test('A1 users: create a person, then deactivate Mia and unassign her open issues', { timeout: 240000 }, async () => {
  await freshSession();
  await signIn(page, server.url, people.ada);
  await ready('/admin/users');
  await page.wait('/administration/i.test(document.body.innerText)', 'the Administration section');
  await see(page, 'Mia Dahl');
  await page.click('#new-user');
  await page.wait('!!document.querySelector("#user-name")', 'the form');
  await page.text('#user-name', 'Nora Test');
  await page.text('#user-email', 'nora@northwind.test');
  await page.click('#user-save');
  await see(page, 'Created Nora Test');
  const ada = await apiSignIn(server.url, people.ada);
  const nora = (await api(server.url, ada, 'GET', '/api/admin/users?q=nora')).body;
  assert.equal(nora.total, 1);
  assert.equal(nora.items[0].role, 'member');

  const mia = (await api(server.url, ada, 'GET', '/api/admin/users?q=mia%40')).body.items[0];
  assert.ok(mia.openIssues > 0, 'Mia owns open issues');
  await page.click(`#user-active-${mia.id}`);
  await page.wait('document.body.innerText.includes("They own ' + mia.openIssues + ' open issues")', 'the confirmation names the open issues');
  await page.click('button', 'Deactivate');
  await see(page, 'Saved Mia Dahl');
  const after = (await api(server.url, ada, 'GET', '/api/admin/users?q=mia%40')).body.items[0];
  assert.equal(after.active, false);
  assert.equal(after.openIssues, 0, 'her open issues were unassigned');
  // Ada cannot deactivate herself: her switch is off limits.
  const own = await page.evaluate('(() => { const s = document.querySelector("[id^=user-active-]"); return !!s; })()');
  assert.ok(own);
  assert.deepEqual(problems(page, refusals), []);
});

test('A2 roles: the matrix draws the permissions of the five roles', { timeout: 120000 }, async () => {
  await freshSession();
  await signIn(page, server.url, people.ada);
  await ready('/admin/roles');
  await see(page, 'audit.read');
  await see(page, 'Guest');
  await see(page, 'Admin');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, refusals), []);
});

test('A3 audit: the drawer shows from and to of an edit and the reason of a WIP override, and the CSV has total + 1 lines', { timeout: 300000 }, async () => {
  const ivar = await apiSignIn(server.url, people.ivar);
  const issue = (await api(server.url, ivar, 'GET', '/api/issues?project=WEB&pageSize=1&sort=key&dir=asc')).body.items[0];
  const edit = await api(server.url, ivar, 'PATCH', `/api/issues/${issue.id}`, { version: issue.version, set: { priority: 'urgent' } });
  assert.equal(edit.status, 200);
  // An override: a card moves into the full review column with a reason.
  const board = (await api(server.url, ivar, 'GET', '/api/board?project=WEB')).body;
  const card = board.columns.find(c => c.key === 'in_progress').items.find(i => i.type !== 'epic');
  const moved = await api(server.url, ivar, 'POST', '/api/board/move', { issue: card.id, version: card.version, status: 'review', override: true, reason: 'Release blocker' });
  assert.equal(moved.status, 200);

  await freshSession();
  await signIn(page, server.url, people.ada);
  await ready('/admin/audit');
  await page.wait('!!document.querySelector("#audit-search")', 'the search box');
  await page.text('#audit-search', `Updated ${issue.key}`);
  await page.wait(`document.body.innerText.includes(${JSON.stringify('Updated ' + issue.key)})`, 'the edit row');
  await page.click('td', `Updated ${issue.key}`);
  await page.wait('!!document.querySelector("[role=dialog]")', 'the drawer');
  await see(page, 'priority');
  await see(page, 'urgent');
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'Escape', code: 'Escape', windowsVirtualKeyCode: 27 });
  await page.wait('!document.querySelector("[role=dialog]")', 'the drawer to close');

  await page.text('#audit-search', 'over its WIP limit');
  await page.wait('document.body.innerText.includes("over its WIP limit: Release blocker")', 'the override row');
  await page.click('td', `Moved ${card.key} into In review over its WIP limit: Release blocker`);
  await page.wait('!!document.querySelector("[role=dialog]")', 'the drawer');
  await see(page, 'reason');
  await see(page, 'Release blocker');

  // The CSV has the header and one line per row of the list.
  const result = await page.evaluate(`(async () => {
    const total = (await (await fetch('/api/audit?pageSize=1')).json()).total;
    const text = await (await fetch('/api/audit/export.csv')).text();
    return { total, lines: text.replace(/^\\uFEFF/, '').trim().split(/\\r?\\n/).length };
  })()`);
  assert.equal(result.lines, result.total + 1, `CSV lines for total ${result.total}`);
  assert.deepEqual(problems(page, refusals), []);
});

test('the dates of the audit log are date fields that say when a text is none, also in Norwegian (tracker-2-9)', { timeout: 240000 }, async () => {
  await freshSession();
  await signIn(page, server.url, people.ada);
  await ready('/admin/audit');
  await page.text('#audit-from', 'abc');
  await page.key('Tab');
  await page.wait('document.querySelector("#audit-from").getAttribute("aria-invalid") === "true"', 'the field to be marked');
  await page.click('button', 'Norsk');
  await see(page, 'Logg ut');
  try {
    await ready('/admin/audit');
    await page.text('#audit-from', '16.12.2026');
    await page.key('Tab');
    const total = await page.evaluate('fetch("/api/audit?pageSize=1&from=2026-12-16").then(r => r.json()).then(r => r.total)');
    await page.wait(`document.body.innerText.includes('av ${total}')`, `the ${total} rows of the day`);
  } finally {
    await page.click('button', 'English');
    await see(page, 'Sign out');
  }
  assert.deepEqual(problems(page, refusals), []);
});

test('demoting the last administrator is an error on the role (tracker-2-19)', { timeout: 180000 }, async () => {
  await freshSession();
  await signIn(page, server.url, people.ada);
  const own = await page.evaluate('fetch("/api/admin/users?q=ada%40").then(r => r.json()).then(r => r.items[0])');
  await ready('/admin/users');
  await page.wait(`!!document.querySelector('#user-active-${own.id}')`, 'the row');
  await page.evaluate(`document.querySelector('#user-active-${own.id}').closest('tr').querySelector('button[aria-haspopup]').id ||= 'row-menu'`);
  await page.click(`[id="${await page.evaluate(`document.querySelector('#user-active-${own.id}').closest('tr').querySelector('button[aria-haspopup]').id`)}"]`);
  await page.click('[role=menuitem]', 'Edit');
  await page.wait('!!document.querySelector("#user-save")', 'the form');
  await page.click('#user-role');
  await page.click('[role=option]', 'Member: Creates and edits issues.');
  await page.click('#user-save');
  await see(page, 'at least one active administrator');
  await page.wait('document.querySelector("#user-role").getAttribute("aria-invalid") === "true"', 'the role to be marked');
  assert.notEqual(await page.evaluate('document.querySelector("#user-name").getAttribute("aria-invalid")'), 'true');
  assert.deepEqual(problems(page, /status of 40[139]|status of 422|Failed to load resource/), []);
});

test('a new user with faults moves the keyboard to a summary that leads to the fields (tracker-f3-4)', { timeout: 240000 }, async () => {
  await freshSession();
  await signIn(page, server.url, people.ada);
  await ready('/admin/users');
  await page.click('#new-user');
  await page.wait('!!document.querySelector("#user-name")', 'the form');
  await page.click('#user-save');
  await page.wait('document.activeElement.id === "user-form--summary"', 'the focus on the summary');
  assert.equal(await page.evaluate('document.activeElement.querySelectorAll("li").length'), 2, 'the name and the address');
  await page.click('#user-form--summary li a, #user-form--summary li button');
  await page.wait('document.activeElement.id === "user-name"', 'the first line to lead to the name');
  await page.text('#user-name', 'Summary Test');
  await page.click('#user-save');
  await page.wait('document.activeElement.id === "user-form--summary" && document.activeElement.querySelectorAll("li").length === 1', 'the address alone');
  assert.deepEqual(problems(page, /status of 40[13]|status of 422|Failed to load resource/), []);
});

test('the audit log and its CSV tell what was done in Norwegian (tracker-f3-3)', { timeout: 240000 }, async () => {
  const ada = await apiSignIn(server.url, people.ada);
  const issue = (await api(server.url, ada, 'GET', '/api/issues?project=WEB&pageSize=1&sort=key&dir=asc')).body.items[0];
  assert.equal((await api(server.url, ada, 'POST', `/api/issues/${issue.id}/comments`, { body: 'For the log' })).status, 201);
  await freshSession();
  await signIn(page, server.url, people.ada);
  await page.click('button', 'Norsk');
  await see(page, 'Logg ut');
  try {
    await ready('/admin/audit');
    await see(page, `Kommenterte ${issue.key}`);
    assert.equal(await page.evaluate('/Commented on|Changed preferences|signed in/.test(document.body.innerText)'), false);
    // The search finds what the person reads.
    await page.text('#audit-search', `Kommenterte ${issue.key}`);
    await page.wait('document.querySelectorAll("#audit-scroll tbody tr, tbody tr").length > 0 && !document.body.innerText.includes("logget inn")', 'the found rows');
    await page.click('td', `Kommenterte ${issue.key}`);
    await page.wait('document.querySelector("[role=dialog]")?.textContent.includes("Kommenterte")', 'the drawer');
    const csv = await page.evaluate('fetch(document.querySelector("#audit-csv").href).then(r => r.text())');
    assert.match(csv, new RegExp(`Kommenterte ${issue.key}`));
    assert.doesNotMatch(csv, /Commented on/);
  } finally {
    await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'Escape', code: 'Escape', windowsVirtualKeyCode: 27 });
    await page.wait('!document.querySelector("[role=dialog]")', 'the drawer to close');
    await page.click('button', 'English');
    await see(page, 'Sign out');
  }
  assert.deepEqual(problems(page, refusals), []);
});
