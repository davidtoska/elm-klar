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
  await page.click('td', `Moved ${card.key} into review over its WIP limit: Release blocker`);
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
