// Fleet browser cases of the live updates (F19): C16 a dashboard number changes without a reload
// while the focus stays in a search field with text in it, the dispatch board refreshes without
// closing an open drawer, pausing stops the requests, and three lost answers show the stale notice.
// The server of this file runs with --simulate --simulate-interval 300ms.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, see, gone, goto, signIn, checkPage, problems, tagAt, dayAt } from './server.mjs';

let server;
let page;
const board = `/dispatch/${dayAt(0)}?depot=1`;
const lost = /Failed to load resource|ERR_INTERNET_DISCONNECTED|status of 40[0-9]|Failed to fetch/;

before(async () => {
  server = await startApp({ args: ['--simulate', '--simulate-interval', '300ms'] });
  await fetch(server.url + '/api/health').catch(() => {});
  page = await browser({ waitMs: 60000 });
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

// How many requests the page has made whose address contains the text.
const requests = part => page.evaluate(`performance.getEntriesByType('resource').filter(e => e.name.includes(${JSON.stringify(part)})).length`);
const tiles = () => page.evaluate(`Array.from(document.querySelectorAll('[id^=tile-]')).map(e => e.innerText).join('|')`);

test('C16 live: a dashboard number changes with no reload, and the focus stays in a search field that has text', { timeout: 180000 }, async () => {
  await signIn(page, server.url, people.dana, '/');
  await see(page, 'Orders due today');
  await page.wait(`!!document.getElementById('tile-week') && /\\d/.test(document.getElementById('tile-week').innerText)`, 'the dashboard');
  await see(page, 'Live');
  await page.evaluate('window.__noReload = 1');
  const first = await tiles();
  await page.wait(`Array.from(document.querySelectorAll('[id^=tile-]')).map(e => e.innerText).join('|') !== ${JSON.stringify(first)}`, 'a tile to change by itself');
  assert.equal(await page.evaluate('window.__noReload'), 1, 'the page was not reloaded');
  // The orders list: type in the search, wait for the list to ask again, the field keeps its focus and text.
  await goto(page, server.url + '/orders');
  await page.wait('!!document.querySelector(\'input[id$="-search"]\')', 'the search field');
  await page.text('input[id$="-search"]', 'Oslo');
  await page.wait(`location.search.includes("search=Oslo")`, 'the search in the address');
  const before = await requests('/api/orders?');
  await page.evaluate('window.__noReload = 2');
  await page.wait(`performance.getEntriesByType('resource').filter(e => e.name.includes('/api/orders?')).length > ${before}`, 'the list to refresh by itself');
  const focus = await page.evaluate(`({ id: document.activeElement.id, value: document.activeElement.value, kept: window.__noReload })`);
  assert.ok(focus.id.endsWith('-search') && focus.value === 'Oslo' && focus.kept === 2, `focus and text kept: ${JSON.stringify(focus)}`);
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, lost), []);
});

test('F19 the board refreshes by itself and keeps an open drawer', { timeout: 180000 }, async () => {
  await goto(page, server.url + board);
  await page.wait('!!document.querySelector("[id^=dispatch-routes-move-]")', 'the cards of board A');
  await page.click('button', `OSL-${tagAt(0)}-02`);
  await page.wait(`!!document.querySelector('[role=dialog]') && document.querySelector('[role=dialog]').innerText.includes('Jonas Lie')`, 'the drawer');
  const before = await requests('/api/board/');
  await page.wait(`performance.getEntriesByType('resource').filter(e => e.name.includes('/api/board/')).length > ${before}`, 'the board to refresh by itself');
  assert.ok(await page.evaluate(`!!document.querySelector('[role=dialog]') && document.querySelector('[role=dialog]').innerText.includes('Jonas Lie')`), 'the drawer is still open');
  await page.click('#dispatch-drawer-close');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, lost), []);
});

test('F19 pausing stops the requests and resuming asks at once; three lost answers show the stale notice', { timeout: 240000 }, async () => {
  await goto(page, server.url + '/orders');
  await see(page, 'Live');
  const beat = () => new Promise(resolve => setTimeout(resolve, 11000));
  const asked = await requests('/api/changes');
  await beat();
  assert.ok(await requests('/api/changes') > asked, 'a live page asks every ten seconds');
  await page.click('#live-toggle');
  await see(page, 'Paused');
  const paused = await requests('/api/changes');
  await beat();
  await beat();
  assert.equal(await requests('/api/changes'), paused, 'no request while paused');
  await page.click('#live-toggle');
  await see(page, 'Live');
  await page.wait(`performance.getEntriesByType('resource').filter(e => e.name.includes('/api/changes')).length > ${paused}`, 'a request on resume');
  await page.setOffline(true);
  await see(page, 'may be out of date');
  await page.setOffline(false);
  await gone(page, 'may be out of date');
  assert.deepEqual(problems(page, lost), []);
});
