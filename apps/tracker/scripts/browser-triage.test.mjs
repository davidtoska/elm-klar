// Tracker browser cases for the triage queue (E2): JE2 works through issues with keys only, and a person
// who may not edit issues has neither the page, the entry nor the API.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, problems, checkPage } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 40000 });
}, { timeout: 560000 });

after(async () => {
  const within = (work, ms) => Promise.race([work, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const named = { Enter: 13, Escape: 27, ArrowDown: 40, Tab: 9 };
async function key(k, modifiers = 0) {
  const code = named[k] ?? k.toUpperCase().charCodeAt(0);
  const text = k === 'Enter' ? '\r' : named[k] ? undefined : k;
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: k, code: k, text, windowsVirtualKeyCode: code, modifiers });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: k, code: k, windowsVirtualKeyCode: code, modifiers });
}
const type = text => page.send('Input.insertText', { text });
const onRow = id => page.wait(`document.activeElement && document.activeElement.id === 'triage-queue-item-${id}'`, `focus on the row of ${id}`);
const queueOf = async cookie => (await api(server.url, cookie, 'GET', '/api/triage')).body;
const issueOf = async (cookie, id) => (await api(server.url, cookie, 'GET', `/api/issues/${id}`)).body;
const until = async (what, check) => {
  for (let i = 0; i < 100; i++) {
    if (await check()) return;
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  assert.fail(`never: ${what}`);
};

test('JE2 triage with keys only: priority, assignee and label, then accept, close as the first duplicate and decline', { timeout: 300000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mia);
  const start = await queueOf(cookie);
  assert.ok(start.total >= 5, `${start.total} issues wait`);
  await signIn(page, server.url, people.mia);
  await page.wait('!!document.querySelector("main")', 'the first page');
  await key('g');
  await key('t');
  await page.wait('location.pathname === "/triage"', 'g t opens triage');
  await page.wait(`Array.from(document.querySelectorAll('nav a')).some(a => a.innerText.includes('Triage') && a.innerText.includes('${start.total}'))`, 'the count in the navigation');
  const [first] = start.items;
  await page.wait(`!!document.querySelector('#triage-queue-item-${first.id}')`, 'the oldest issue');

  // Tab until the list has the focus.
  for (let i = 0; i < 60 && !(await page.evaluate(`document.activeElement.id.startsWith('triage-queue-item-')`)); i++) await key('Tab');
  await onRow(first.id);

  // 2 is high; a opens the assignee; l the labels.
  await key('2');
  await until('priority high', async () => (await issueOf(cookie, first.id)).priority === 'high');
  await key('a');
  await page.wait(`document.activeElement.closest('#triage-assignee, [id^="triage-assignee"]') !== null`, 'the assignee list open');
  await type('Ola');
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).filter(o => o.getClientRects().length).length === 1`, 'one person');
  await key('Enter');
  await until('assigned to Ola', async () => (await issueOf(cookie, first.id)).assigneeName === 'Ola Haugen');

  await page.evaluate(`document.querySelector('#triage-queue-item-${first.id}').focus()`);
  await key('l');
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(o => o.getClientRects().length)`, 'the labels open');
  await key('ArrowDown');
  await key('Enter');
  await key('Escape');
  await until('a label saved', async () => (await issueOf(cookie, first.id)).labels.length === first.labels.length + 1);

  // g d goes to the dashboard: the d of a sequence never closes an issue.
  await page.evaluate(`document.querySelector('#triage-queue-item-${first.id}').focus()`);
  await key('g');
  await key('d');
  await page.wait('location.pathname === "/"', 'g d leads home from the list');
  await new Promise(resolve => setTimeout(resolve, 600));
  assert.equal((await queueOf(cookie)).total, start.total, 'nothing left the queue');
  await key('g');
  await key('t');
  await page.wait(`!!document.querySelector('#triage-queue-item-${first.id}')`, 'the queue again');
  for (let i = 0; i < 60 && !(await page.evaluate(`document.activeElement.id.startsWith('triage-queue-item-')`)); i++) await key('Tab');

  // Accept: the next issue is shown and has the focus.
  await key('Enter');
  await onRow(start.items[1].id);
  await see(page, `${first.key} is accepted`);
  assert.equal((await issueOf(cookie, first.id)).untriaged, false);

  // Walk down to an issue with a suggestion and close it as that one.
  const rest = (await queueOf(cookie)).items;
  let target, original;
  for (const item of rest) {
    const found = (await api(server.url, cookie, 'GET', `/api/issues/${item.id}/duplicates`)).body.items;
    if (found.length) { target = item; original = found[0]; break; }
  }
  assert.ok(target, 'an issue with a suggested duplicate');
  for (let i = 0; i < rest.indexOf(target); i++) await key('ArrowDown');
  assert.ok(rest.indexOf(target) < 7, 'the target is among the drawn rows');
  await onRow(target.id);
  await page.wait(`!!document.querySelector('#triage-same-${original.id}')`, 'the suggestion');
  await key('d');
  await see(page, `${target.key} is closed as a duplicate of ${original.key}`);
  assert.equal((await issueOf(cookie, target.id)).resolution, 'duplicate');

  // Decline needs a reason.
  const next = rest[rest.indexOf(target) + 1];
  await onRow(next.id);
  await key('x');
  await page.wait(`document.activeElement.id === 'triage-reason'`, 'the reason field');
  await key('Tab');
  await key('Enter');
  await see(page, 'Say why you decline it');
  await page.evaluate(`document.querySelector('#triage-reason').focus()`);
  await type('We do not support this browser');
  await key('Tab');
  await key('Enter');
  await see(page, `${next.key} is declined`);
  assert.equal((await issueOf(cookie, next.id)).resolution, 'wontfix');
  const end = await queueOf(cookie);
  assert.equal(end.total, start.total - 3, 'three issues left the queue');
  assert.equal(end.handledToday, start.handledToday + 3);
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of (401|422)/), []);
});

test('E2 on a narrow queue: a and l show the issue and open its control, and a saved label is there', { timeout: 150000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  const cookie = await apiSignIn(server.url, people.mia);
  const [first] = (await queueOf(cookie)).items;
  await signIn(page, server.url, people.mia);
  try {
    await page.setViewport(390, 844);
    for (const [letter, id] of [['a', 'triage-assignee'], ['l', 'triage-labels']]) {
      await goto(page, `${server.url}/triage`);
      await page.wait(`!!document.querySelector('#triage-queue-item-${first.id}')`, 'the oldest issue');
      assert.equal(await page.evaluate(`!!document.querySelector('#triage-accept')?.getClientRects().length`), false, 'the list is shown, not the issue');
      await page.evaluate(`document.querySelector('#triage-queue-item-${first.id}').focus()`);
      await onRow(first.id);
      await key(letter);
      await page.wait(`document.activeElement.id.startsWith('${id}') && document.activeElement.getClientRects().length > 0 && Array.from(document.querySelectorAll('[role=option]')).some(o => o.getClientRects().length)`, `${letter} opens ${id}`);
    }
    await key('ArrowDown');
    await key('Enter');
    await key('Escape');
    await until('a label changed', async () => (await issueOf(cookie, first.id)).labels.length !== first.labels.length);
  } finally {
    await page.resetViewport();
  }
  assert.deepEqual(problems(page, /status of (401|403|422)/), []);
});

test('E2 triage: a viewer has no entry and no page, and the API refuses', { timeout: 120000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.vera);
  await goto(page, `${server.url}/triage`);
  await see(page, 'issue.edit');
  assert.equal(await page.evaluate(`Array.from(document.querySelectorAll('nav a')).some(a => a.getAttribute('href') === '/triage')`), false);
  assert.equal((await api(server.url, await apiSignIn(server.url, people.vera), 'GET', '/api/triage')).status, 403);
});
