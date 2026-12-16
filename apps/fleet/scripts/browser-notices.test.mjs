// Fleet browser case of the bell (F20): Dana sees the unread count on the bell, opens the drawer,
// opens a notification, lands on its record, and the count goes down by one (an unread one is opened).
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, see, goto, signIn, checkPage, problems } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/api/health').catch(() => {});
  page = await browser({ waitMs: 30000 });
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const unread = () => page.evaluate(`(() => { const e = document.getElementById('notices-unread'); const n = e ? parseInt(e.innerText, 10) : 0; return Number.isNaN(n) ? 0 : n; })()`);

test('F20 the bell counts unread notifications; opening one goes to its record and marks it read', { timeout: 180000 }, async () => {
  await signIn(page, server.url, people.dana, '/');
  await see(page, 'Orders due today');
  await page.wait(`!!document.getElementById('notices-bell')`, 'the bell');
  await page.wait(`(() => { const e = document.getElementById('notices-unread'); return !!e && parseInt(e.innerText, 10) >= 3; })()`, 'three or more unread');
  const before = await unread();
  await page.click('#notices-bell');
  await page.wait(`!!document.querySelector('[role=dialog]') && document.querySelector('[role=dialog]').innerText.includes('EX-')`, 'the drawer with exceptions');
  await page.evaluate(`(() => { const dialog = document.querySelector('[role=dialog]'); const all = Array.from(dialog.querySelectorAll('button')); const open = all[all.findIndex(b => /^Mark as read/.test(b.textContent.trim())) - 1]; open.setAttribute('data-probe', '1'); })()`);
  await page.click('[data-probe="1"]');
  await page.wait(`/^\\/(routes|exceptions)\\/\\d+/.test(location.pathname)`, 'the record of the notification');
  await page.wait(`(() => { const e = document.getElementById('notices-unread'); return !!e && parseInt(e.innerText, 10) === ${before - 1}; })()`, 'one unread less');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of 401/), []);
});
