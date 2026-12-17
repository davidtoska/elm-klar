// Fleet browser cases of the maintenance screen (F26): the mechanic lands on it, EL 10001 is first in
// the Due tab with its overdue days, and a tile click filters the table.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, see, signIn, checkPage, problems } from './server.mjs';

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

test('F26 the mechanic lands on maintenance: EL 10001 is first and overdue 12 days, a tile click filters the table', { timeout: 150000 }, async () => {
  await signIn(page, server.url, people.mona, '/');
  await page.wait(`location.pathname === '/maintenance'`, 'the maintenance screen');
  await see(page, 'Maintenance');
  await page.wait(`document.querySelectorAll('tbody tr').length > 0`, 'the due plans');
  const first = await page.evaluate(`document.querySelector('tbody tr').innerText`);
  assert.match(first, /EL 10001/, 'the most overdue plan is first: ' + first);
  assert.match(first, /Overdue 12 days/, 'it says how late: ' + first);
  const all = await page.evaluate(`document.querySelectorAll('tbody tr').length`);
  await page.click('#tile-overdue');
  await page.wait(`document.querySelectorAll('tbody tr').length > 0 && Array.from(document.querySelectorAll('tbody tr')).every(r => /Overdue|Forfalt/.test(r.innerText))`, 'only the overdue plans');
  const overdue = await page.evaluate(`document.querySelectorAll('tbody tr').length`);
  assert.ok(overdue <= all, 'the filter keeps no more rows: ' + overdue + ' of ' + all);
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of 40[13]|Failed to load resource/), []);
});
