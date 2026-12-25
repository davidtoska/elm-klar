// Tracker browser cases for the saved views (S16): J1 filter and view, the Views page, My issues.
// One server and one browser for the file.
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

const expectedRefusals = /status of 40[13]|status of 409|Failed to load resource/;
const summaryText = `(() => { const m = document.body.innerText.match(/(\\d[\\d\\s]*) issues?, (\\d+) points?/); return m ? Number(m[1].replace(/\\s/g, '')) : null; })()`;
const ready = async () => {
  await page.wait('!!document.querySelector("h1")', 'a heading');
  await page.wait('!document.querySelector("[aria-busy=true]")', 'the list to finish loading');
};
const ruleOf = (...children) => encodeURIComponent(JSON.stringify({ type: 'group', combinator: 'all', not: false, children }));
const cond = (field, operator, ...values) => ({ type: 'condition', field, operator, values });

// A button by its visible or accessible name, pressed with a real mouse click.
async function press(name) {
  const pattern = JSON.stringify(name);
  await page.wait(`Array.from(document.querySelectorAll('button, [role=menuitem], a')).some(e => (e.getAttribute('aria-label') || e.textContent).includes(${pattern}))`, `the control ${name}`);
  await page.evaluate(`Array.from(document.querySelectorAll('button, [role=menuitem], a')).find(e => (e.getAttribute('aria-label') || e.textContent).includes(${pattern})).setAttribute('data-press', 'now')`);
  await page.click('[data-press="now"]');
  await page.evaluate(`document.querySelectorAll('[data-press]').forEach(e => e.removeAttribute('data-press'))`);
}

async function views(cookie, scope) {
  const reply = await api(server.url, cookie, 'GET', `/api/views${scope ? `?scope=${scope}` : ''}`);
  assert.equal(reply.status, 200);
  return reply.body.items;
}

test('J1 filter and view: two chips (one "is none of"), save as a view, reload, apply it; the rows equal the API total', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mia);
  await signIn(page, server.url, people.mia);
  const name = 'J1 open, not epics';
  await goto(page, `${server.url}/issues?rule=${ruleOf(cond('type', 'noneOf', 'epic'), cond('category', 'is', 'open'))}&size=25`);
  await ready();
  const expected = (await api(server.url, cookie, 'GET', '/api/issues/summary?typeNot=epic&category=open')).body.total;
  await page.wait(`${summaryText} === ${expected}`, 'the totals of the two chips');

  // Save the filter as a view.
  await press('Saved views');
  await press('Save current view');
  await page.wait('!!document.querySelector("[role=dialog] input")', 'the name field of the save form');
  await page.click('[role=dialog] input');
  await page.send('Input.insertText', { text: name });
  await page.key('Enter');
  await page.wait(`(async () => (await (await fetch('/api/views?scope=issues')).json()).items.some(v => v.name === ${JSON.stringify(name)}))()`, 'the view to be stored');
  const stored = (await views(cookie, 'issues')).find(v => v.name === name);
  assert.ok(stored && stored.scope === 'issues' && stored.version === 1, `the view is stored: ${JSON.stringify(stored)}`);

  // After a reload the plain list has every issue again; the view brings the filter back.
  await goto(page, server.url + '/issues');
  await ready();
  const everything = (await api(server.url, cookie, 'GET', '/api/issues/summary')).body.total;
  await page.wait(`${summaryText} === ${everything}`, 'the unfiltered list');
  await goto(page, `${server.url}/issues?view=${encodeURIComponent(name)}`);
  await ready();
  await page.wait(`${summaryText} === ${expected}`, 'the rows of the applied view to equal the API total');
  assert.notEqual(expected, everything, 'the view narrows the list');
  // The navigation lists the new view.
  await see(page, name);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('the Views page: a shared view of the lead is listed for Mia with its owner and cannot be changed by her; reordering changes the navigation', { timeout: 240000 }, async () => {
  const ivar = await apiSignIn(server.url, people.ivar);
  const made = await api(server.url, ivar, 'POST', '/api/views', { name: 'S16 shared by Ivar', json: { type: 'bug' }, shared: true });
  assert.equal(made.status, 201);
  const miaCookie = await apiSignIn(server.url, people.mia);
  const first = await api(server.url, miaCookie, 'POST', '/api/views', { name: 'S16 first', json: { type: 'task' } });
  const second = await api(server.url, miaCookie, 'POST', '/api/views', { name: 'S16 second', json: { type: 'story' } });
  assert.equal(first.status, 201);
  assert.equal(second.status, 201);

  await signIn(page, server.url, people.mia);
  await goto(page, server.url + '/views');
  await ready();
  await see(page, 'S16 shared by Ivar');
  await see(page, 'Shared by Ivar Berg');
  // Her controls on his view are disabled; the API refuses the same change.
  assert.equal(await page.evaluate(`document.querySelector('#view-delete-${made.body.id}').disabled`), true);
  const refused = await api(server.url, miaCookie, 'PUT', `/api/views/${made.body.id}`, { version: 1, name: 'Mine now' });
  assert.equal(refused.status, 403);
  assert.equal((await api(server.url, miaCookie, 'DELETE', `/api/views/${made.body.id}`)).status, 403);

  // Moving S16 second up puts it before S16 first, in the page and in the navigation.
  const order = async () => (await views(miaCookie, 'issues')).filter(v => v.userId === first.body.userId).map(v => v.name);
  const before = await order();
  assert.ok(before.indexOf('S16 first') < before.indexOf('S16 second'));
  await page.click(`#view-up-${second.body.id}`);
  await page.wait(`(async () => { const items = (await (await fetch('/api/views?scope=issues')).json()).items.filter(v => v.userId === ${first.body.userId}).map(v => v.name); return items.indexOf('S16 second') < items.indexOf('S16 first'); })()`, 'the new order on the server');
  await page.wait(`(() => { const t = document.body.innerText; return t.indexOf('S16 second') < t.indexOf('S16 first'); })()`, 'the new order on the page');

  // Delete asks first.
  await page.click(`#view-delete-${first.body.id}`);
  await see(page, 'Delete this view?');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=dialog] button, [role=alertdialog] button')).find(e => e.textContent.trim() === 'Delete').setAttribute('data-press', 'now')`);
  await page.click('[data-press="now"]');
  await page.wait(`!document.querySelector('#view-row-${first.body.id}')`, 'the view to go');
  assert.ok(!(await order()).includes('S16 first'));
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('My issues: the three tabs are routes, each lists what the API lists, and Back keeps the tab', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mia);
  await signIn(page, server.url, people.mia);
  const tabs = [['/my', 'assignee=me'], ['/my/reported', 'reporter=me'], ['/my/watching', 'watching=1']];
  for (const [route, query] of tabs) {
    await goto(page, server.url + route);
    await ready();
    const total = (await api(server.url, cookie, 'GET', `/api/issues/summary?${query}`)).body.total;
    if (total > 0) await page.wait(`${summaryText} === ${total}`, `the totals of ${route}`);
    assert.equal(await page.evaluate('document.querySelector("h1").innerText'), 'My issues');
  }
  await press('Reported by me');
  await page.wait('location.pathname === "/my/reported"', 'the reported tab');
  await page.evaluate('history.back()');
  await page.wait('location.pathname === "/my/watching"', 'Back to the watching tab');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('the keyboard follows a view that moves, and goes to the one beside a deleted one (tracker-f1-3)', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ivar);
  for (const v of (await views(cookie)).filter(v => v.ownerName === people.ivar.name)) await api(server.url, cookie, 'DELETE', `/api/views/${v.id}`);
  const ids = [];
  for (const name of ['F1 a', 'F1 b', 'F1 c']) ids.push((await api(server.url, cookie, 'POST', '/api/views', { name, json: { type: 'task' } })).body.id);
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.ivar);
  await goto(page, server.url + '/views');
  await ready();
  const order = async () => (await views(cookie)).filter(v => ids.includes(v.id)).map(v => v.name);
  await page.wait(`!!document.querySelector('#view-down-${ids[0]}')`, 'the views');
  await page.evaluate(`document.querySelector('#view-down-${ids[0]}').focus()`);
  await page.key('Enter');
  await page.wait(`document.activeElement.id === 'view-down-${ids[0]}'`, 'the button of the moved view');
  assert.deepEqual(await order(), ['F1 b', 'F1 a', 'F1 c']);
  await page.key('Enter');
  await page.wait(`document.activeElement.id === 'view-up-${ids[0]}'`, 'the button that still works at the end');
  assert.deepEqual(await order(), ['F1 b', 'F1 c', 'F1 a'], 'the same view moved twice');
  await page.click(`#view-delete-${ids[1]}`);
  await page.wait('!!document.querySelector("#view-delete-dialog-confirm")', 'the question');
  await page.click('#view-delete-dialog-confirm');
  await page.wait(`document.activeElement.id === 'view-open-${ids[2]}'`, 'the view beside it');
  assert.deepEqual(problems(page, expectedRefusals), []);
});
