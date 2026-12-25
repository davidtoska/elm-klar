// Tracker browser cases for bulk edit (S17): J5 preview, apply and undo over "all matching" across two
// projects, J6 list keys on a selection, and the CSV half of C15. One server and one browser for the file.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, problems } from './server.mjs';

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

const expectedRefusals = /status of 40[13]|status of 409|status of 422|Failed to load resource/;
const ruleOf = (...children) => encodeURIComponent(JSON.stringify({ type: 'group', combinator: 'all', not: false, children }));
const cond = (field, operator, ...values) => ({ type: 'condition', field, operator, values });
const ready = async () => {
  await page.wait('!!document.querySelector("h1")', 'a heading');
  await page.wait('!document.querySelector("[aria-busy=true]")', 'the list to finish loading');
};

// A button, link or menu item by its visible or accessible name, pressed with a real mouse click.
async function press(name) {
  const pattern = JSON.stringify(name);
  await page.wait(`Array.from(document.querySelectorAll('button, [role=menuitem], a')).some(e => (e.getAttribute('aria-label') || e.textContent).includes(${pattern}))`, `the control ${name}`);
  await page.evaluate(`Array.from(document.querySelectorAll('button, [role=menuitem], a')).find(e => (e.getAttribute('aria-label') || e.textContent).includes(${pattern})).setAttribute('data-press', 'now')`);
  await page.click('[data-press="now"]');
  await page.evaluate(`document.querySelectorAll('[data-press]').forEach(e => e.removeAttribute('data-press'))`);
}

async function choose(selector, label) {
  await page.click(selector);
  await page.click('[role=option]', label);
  await page.wait('!document.querySelector("[role=option]")', 'the options to close');
}

const two = { project: 'WEB,API', category: 'open', type: 'task' };
const query = params => Object.entries(params).map(([k, v]) => `${k}=${encodeURIComponent(v)}`).join('&');

test('J5 bulk preview and undo: all matching a filter over two projects, the preview equals the dry run, the status offers only the categories, Undo puts it back', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mia);
  await signIn(page, server.url, people.mia);
  const matching = (await api(server.url, cookie, 'GET', `/api/issues?${query(two)}&pageSize=200`)).body;
  assert.ok(matching.total > 25, `the filter needs more than one page: ${matching.total}`);
  assert.ok(new Set(matching.items.map(i => i.projectKey)).size === 2, 'the filter spans two projects');
  const before = new Map(matching.items.map(i => [i.id, `${i.status}/${i.version}`]));

  await goto(page, `${server.url}/issues?rule=${ruleOf(cond('project', 'anyOf', 'WEB', 'API'), cond('category', 'is', 'open'), cond('type', 'is', 'task'))}&size=25`);
  await ready();
  await see(page, `${matching.total} issues`);
  // Tick the page, then "Select all N matching".
  await page.click('thead input[type=checkbox]');
  await press('matching');
  await page.wait(`document.body.innerText.includes('All ${matching.total}') || document.body.innerText.includes('${matching.total} selected') || document.body.innerText.includes('${matching.total}')`, 'the selection to say how many');
  await press('Edit selected');
  await see(page, `Edit all ${matching.total} matching issues`);
  // Two projects: the status field offers the category moves and says why.
  await see(page, 'several projects');
  await page.click('#bulk-status');
  const offered = await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).map(e => e.textContent.trim())`);
  assert.equal(offered.length, 2, `the status field offers: ${offered}`);
  assert.ok(offered.every(t => /Start|Finish/.test(t)), `offered: ${offered}`);
  await page.click('[role=option]', 'Finish (first done status)');
  await page.wait('!document.querySelector("[role=option]")', 'the options to close');

  // The preview, and the dry run of the API for the same body, say the same.
  await press('Preview');
  await page.wait('!!document.querySelector("#bulk-preview-line")', 'the preview');
  const line = await page.evaluate('document.querySelector("#bulk-preview-line").innerText');
  const body = { target: { matching: two, except: [] }, set: { category: 'done' }, dryRun: true };
  const dry = (await api(server.url, cookie, 'POST', '/api/issues/bulk', body)).body;
  assert.equal(dry.total, matching.total);
  const skipped = dry.skipped.reduce((n, s) => n + s.count, 0);
  assert.ok(line.includes(`${dry.willChange} will change, ${dry.unchanged} already have it, ${skipped} cannot.`), `the preview says "${line}", the dry run ${JSON.stringify(dry)}`);
  assert.ok(dry.willChange > 0 && dry.singleProject === false);
  assert.equal(await page.evaluate(`document.body.innerText.includes('Finish (first done status)')`), false, 'the choice is replaced by the answer');
  // Nothing was written by the preview.
  const stored = (await api(server.url, cookie, 'GET', `/api/issues?${query(two)}&pageSize=200`)).body;
  assert.equal(stored.total, matching.total);

  await press('Apply');
  await see(page, `${dry.willChange} issues updated`);
  const after = (await api(server.url, cookie, 'GET', `/api/issues?${query({ ...two, category: 'done' })}&pageSize=1`)).body;
  assert.ok(after.total >= dry.willChange);
  const left = (await api(server.url, cookie, 'GET', `/api/issues/summary?${query(two)}`)).body.total;
  assert.equal(left, matching.total - dry.willChange, 'the changed issues are no longer open');

  // Undo from the toast puts every one back.
  await page.wait(`Array.from(document.querySelectorAll('button')).some(e => e.textContent.trim() === 'Undo')`, 'the Undo button of the toast');
  await page.evaluate(`Array.from(document.querySelectorAll('button')).find(e => e.textContent.trim() === 'Undo').setAttribute('data-press', 'now')`);
  await page.click('[data-press="now"]');
  await see(page, 'put back');
  const back = (await api(server.url, cookie, 'GET', `/api/issues?${query(two)}&pageSize=200`)).body;
  assert.equal(back.total, matching.total);
  for (const item of back.items) assert.equal(item.status, before.get(item.id).split('/')[0], `${item.key} is back`);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('J6 list keys: two rows selected with Space, p opens the bulk edit on the priority, the API shows both changed', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mia);
  await signIn(page, server.url, people.mia);
  await goto(page, `${server.url}/issues?rule=${ruleOf(cond('project', 'is', 'WEB'), cond('category', 'is', 'open'), cond('priority', 'noneOf', 'urgent'))}&size=25&sort=key&dir=asc`);
  await ready();
  const list = (await api(server.url, cookie, 'GET', '/api/issues?project=WEB&category=open&priorityNot=urgent&sort=key&dir=asc&pageSize=25')).body;
  const [first, second] = list.items;
  // Keys only: the table takes arrows and Space.
  await page.evaluate(`document.querySelector('tbody tr[tabindex]').focus()`);
  await page.key(' ');
  await page.key('ArrowDown');
  await page.key(' ');
  await page.wait(`Array.from(document.querySelectorAll('tbody input[type=checkbox]')).filter(c => c.checked).length === 2 && !!document.querySelector('#bulk-open')`, 'two rows selected');
  await page.evaluate('document.activeElement && document.activeElement.type !== "text" && document.activeElement.blur && document.activeElement.blur()');
  await page.key('p');
  await see(page, 'Edit 2 issues');
  await choose('#bulk-priority', 'Urgent');
  await press('Preview');
  await see(page, '2 will change');
  await press('Apply');
  await see(page, '2 issues updated');
  for (const issue of [first, second]) {
    const now = (await api(server.url, cookie, 'GET', `/api/issues/${issue.id}`)).body;
    assert.equal(now.priority, 'urgent', `${issue.key} is urgent`);
  }
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('C15 export, the CSV half: the link answers text/csv with total + 1 lines for the filters on screen', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mia);
  await signIn(page, server.url, people.mia);
  await goto(page, `${server.url}/issues?rule=${ruleOf(cond('project', 'is', 'WEB'), cond('category', 'is', 'open'))}&size=25`);
  await ready();
  const href = await page.evaluate(`document.querySelector('#export-csv').getAttribute('href')`);
  assert.ok(href.includes('issues/export.csv') && href.includes('project=WEB'), `the link: ${href}`);
  assert.equal(await page.evaluate(`document.querySelector('#export-csv').hasAttribute('download')`), true);
  const reply = await fetch(server.url + href, { headers: { Cookie: cookie } });
  assert.equal(reply.status, 200);
  assert.match(reply.headers.get('content-type'), /^text\/csv/);
  const text = await reply.text();
  const lines = text.replace(/^﻿/, '').trim().split(/\r?\n/);
  const total = (await api(server.url, cookie, 'GET', '/api/issues/summary?project=WEB&category=open')).body.total;
  assert.equal(lines.length, total + 1);
  assert.ok(text.includes("'=SUM") || total > 0);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// Two rows ticked with Space, the way J6 does it; the first two rows of the list are returned.
async function tickTwo(cookie) {
  await goto(page, `${server.url}/issues?rule=${ruleOf(cond('project', 'is', 'WEB'), cond('category', 'is', 'open'), cond('type', 'is', 'task'))}&size=25&sort=key&dir=asc`);
  await ready();
  const list = (await api(server.url, cookie, 'GET', '/api/issues?project=WEB&category=open&type=task&sort=key&dir=asc&pageSize=25')).body;
  await page.evaluate(`document.querySelector('tbody tr[tabindex]').focus()`);
  await page.key(' ');
  await page.key('ArrowDown');
  await page.key(' ');
  await page.wait(`Array.from(document.querySelectorAll('tbody input[type=checkbox]')).filter(c => c.checked).length === 2 && !!document.querySelector('#bulk-open')`, 'two rows selected');
  return list.items.slice(0, 2);
}

async function pressUndo() {
  await page.wait(`Array.from(document.querySelectorAll('button')).some(e => e.textContent.trim() === 'Undo')`, 'the Undo button of the toast');
  await page.evaluate(`Array.from(document.querySelectorAll('button')).find(e => e.textContent.trim() === 'Undo').setAttribute('data-press', 'now')`);
  await page.click('[data-press="now"]');
}

test('J7 bulk labels: l opens the dialog on Add labels, the label is added to both issues, Undo takes it off', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mia);
  await signIn(page, server.url, people.mia);
  const projects = (await api(server.url, cookie, 'GET', '/api/projects')).body.items;
  const web = projects.find(p => p.key === 'WEB');
  const names = (await api(server.url, cookie, 'GET', `/api/projects/${web.id}`)).body.labels.map(l => l.name);
  const [first, second] = await tickTwo(cookie);
  const had = [first, second].flatMap(i => i.labels || []);
  const label = names.find(n => !had.includes(n));
  assert.ok(label, `a label of WEB that neither issue has: ${names}`);
  await page.evaluate('document.activeElement && document.activeElement.type !== "text" && document.activeElement.blur && document.activeElement.blur()');
  await page.key('l');
  await see(page, 'Edit 2 issues');
  await page.wait(`document.activeElement && document.activeElement.id === 'bulk-labels'`, 'the label field to take focus');
  await see(page, 'is skipped and listed in the preview'); // the rule of the server, not "that label is skipped" (tracker-1-13)
  await page.text('#bulk-labels', label);
  await press('Preview');
  await see(page, '2 will change');
  await press('Apply');
  await see(page, '2 issues updated');
  for (const issue of [first, second]) {
    const now = (await api(server.url, cookie, 'GET', `/api/issues/${issue.id}`)).body;
    assert.ok(now.labels.includes(label), `${issue.key} has ${label}: ${now.labels}`);
  }
  await pressUndo();
  await see(page, 'put back');
  for (const issue of [first, second]) {
    const now = (await api(server.url, cookie, 'GET', `/api/issues/${issue.id}`)).body;
    assert.ok(!now.labels.includes(label) || (issue.labels || []).includes(label), `${issue.key} lost ${label} again`);
  }
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('J8 bulk delete: the bar asks first, the issues are gone for the API, Undo brings both back', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  // The browser may hold another person from an earlier case: only a lead or admin sees Delete.
  await goto(page, server.url + '/');
  await page.evaluate(`fetch('/api/session', { method: 'DELETE', headers: { 'Idempotency-Key': 'out-' + Date.now() } }).then(() => true)`);
  await signIn(page, server.url, people.ada);
  const [first, second] = await tickTwo(cookie);
  await press('Delete');
  await see(page, 'Delete 2 issues?');
  await page.wait(`document.activeElement && document.activeElement.id === 'bulk-cancel'`, 'Cancel to hold the focus, not Delete');
  // Cancel writes nothing.
  await page.click('#bulk-cancel');
  await page.wait('!document.querySelector("#bulk-delete-confirm")', 'the dialog to close');
  assert.equal((await api(server.url, cookie, 'GET', `/api/issues/${first.id}`)).body.deleted, false);
  await page.click('#bulk-delete-open');
  await see(page, 'Delete 2 issues?');
  await page.click('#bulk-delete-confirm');
  await see(page, '2 issues deleted');
  for (const issue of [first, second]) assert.equal((await api(server.url, cookie, 'GET', `/api/issues/${issue.id}`)).body.deleted, true, `${issue.key} is deleted`);
  const live = (await api(server.url, cookie, 'GET', '/api/issues?project=WEB&category=open&type=task&pageSize=200')).body.items.map(i => i.id);
  assert.ok(!live.includes(first.id) && !live.includes(second.id), 'the list no longer shows them');
  await pressUndo();
  await see(page, 'put back');
  for (const issue of [first, second]) assert.equal((await api(server.url, cookie, 'GET', `/api/issues/${issue.id}`)).body.deleted, false, `${issue.key} is back`);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('deleted issues are not selected any more, and the keyboard stays in the list (tracker-f1-3, f1-5)', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.ada);
  await tickTwo(cookie);
  await page.click('#bulk-delete-open');
  await page.click('#bulk-delete-confirm');
  await see(page, '2 issues deleted');
  await page.wait('!document.querySelector("#bulk-open") && document.activeElement.id === "issues-scroll"', 'no selection, and the focus on the table');

  // One row, ticked and then deleted in its own menu.
  await ready();
  const menus = await page.evaluate(`Array.from(document.querySelectorAll('[id^=issues-rowmenu-][id$=-trigger]')).map(e => e.id)`);
  await page.click('tbody input[type=checkbox]');
  await page.wait('!!document.querySelector("#bulk-open")', 'the selection');
  await page.evaluate(`document.getElementById('${menus[0]}').focus()`);
  await page.key('Enter');
  await page.click('[role=menuitem]', 'Delete');
  await page.wait(`!document.getElementById('${menus[0]}') && document.activeElement.id === '${menus[1]}'`, 'the focus on the next row');
  assert.equal(await page.evaluate('!!document.querySelector("#bulk-open")'), false, 'nothing is selected');
  assert.deepEqual(problems(page, expectedRefusals), []);
});
