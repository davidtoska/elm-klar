import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, type, click, see, gone, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// Live updates, the Live mark and the bell (S16): C16 on a server that simulates activity,
// and the bell's count, read state and pause on a quiet one.
let server;
let page;
const hr = { email: 'hr@people.example', password: 'people-hr-1' };
const manager = { email: 'manager@people.example', password: 'people-manager-1' };
const employee = { email: 'employee@people.example', password: 'people-employee-1' };

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  await page.navigate(server.url + '/');
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const unreadText = () => page.evaluate('document.getElementById("bell-unread")?.textContent || ""');
const changesRequests = () => page.evaluate('performance.getEntriesByType("resource").filter(e => e.name.includes("/api/changes")).length');

test('C16 Live: a number changes without reload while the search text keeps focus', { timeout: 150000 }, async () => {
  const busy = await startApp({ args: ['--simulate', '--simulate-interval', '300ms'] });
  const long = await browser({ waitMs: 90000 });
  try {
    await long.navigate(busy.url + '/');
    await long.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
    await signIn(long, busy.url, hr, 'Home');
    await long.navigate(busy.url + '/leave/requests');
    await long.wait('/[0-9]+ match/.test(document.body.innerText)', 'the list with its count');
    await long.evaluate('document.querySelector("input[type=text]").focus()');
    await type(long, 'a');
    await long.wait('document.querySelector("input[type=text]").value === "a" && /[0-9]+ match/.test(document.body.innerText)', 'the filtered count');
    const count = () => long.evaluate('Number((/([0-9][0-9\\s\\u00a0]*) match/.exec(document.body.innerText) || [0, "0"])[1].replace(/[^0-9]/g, ""))');
    const start = await count();
    await long.wait(`Number((/([0-9][0-9\\s\\u00a0]*) match/.exec(document.body.innerText) || [0, "0"])[1].replace(/[^0-9]/g, "")) > ${start}`, 'the count to grow without a reload');
    assert.equal(await long.evaluate('document.activeElement === document.querySelector("input[type=text]") && document.activeElement.value'), 'a', 'the typed text still has focus');
    assert.deepEqual(problems(long, /status of (401|403|404)/), []);
  } finally {
    await long.close();
    await busy.close();
  }
});

test('The bell counts what is unread, a read notification stays read after reload, zero draws no mark', { timeout: 120000 }, async () => {
  const cookie = await sessionCookie(server.url, employee.email, employee.password);
  const made = await api(server.url, cookie, 'POST', '/api/leave/requests', { employeeId: 0, type: 'vacation', startDate: '2026-10-05', endDate: '2026-10-07', reason: '' });
  assert.equal(made.status, 201);
  const mine = await sessionCookie(server.url, manager.email, manager.password);
  const before = (await api(server.url, mine, 'GET', '/api/notifications')).body.unread;
  assert.ok(before >= 1, 'the manager has something unread');
  await signIn(page, server.url, manager, 'Home');
  await page.wait(`document.getElementById("bell-unread")?.textContent.startsWith("${before} unread")`, 'the count in the bell');
  // The accessible description names the count and the button points at it.
  assert.equal(await page.evaluate('document.getElementById("bell-trigger").getAttribute("aria-describedby")'), 'bell-unread');
  await click(page, 'button', 'Notifications');
  await see(page, 'A request is waiting for you');
  await click(page, 'button', 'Mark as read');
  await page.wait(`document.getElementById("bell-unread")?.textContent.startsWith("${before - 1} unread") || (${before - 1} === 0 && !document.getElementById("bell-unread")?.textContent)`, 'one less');
  assert.equal((await api(server.url, mine, 'GET', '/api/notifications')).body.unread, before - 1, 'the server holds the read state');
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("h1")', 'the page after a reload');
  await page.wait(`(document.getElementById("bell-unread")?.textContent || "").startsWith("${before - 1} unread") || (${before - 1} === 0 && !document.getElementById("bell-unread")?.textContent)`, 'the count after a reload');
  // Read everything: no mark, no text.
  await click(page, 'button', 'Notifications');
  await click(page, 'button', 'Mark loaded as read');
  await page.wait('!document.getElementById("bell-unread")?.textContent', 'no count');
  assert.equal(await unreadText(), '');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of (401|403|404)/), []);
});

test('Pausing Live stops the requests to /api/changes', { timeout: 90000 }, async () => {
  await page.navigate(server.url + '/');
  await page.wait('document.getElementById("live-toggle")', 'the Live mark');
  assert.equal(await page.evaluate('document.getElementById("live-toggle").getAttribute("aria-pressed")'), 'true');
  await click(page, 'button', 'Live');
  assert.equal(await page.evaluate('document.getElementById("live-toggle").getAttribute("aria-pressed")'), 'false');
  const paused = await changesRequests();
  await new Promise(resolve => setTimeout(resolve, 12000));
  assert.equal(await changesRequests(), paused, 'no request while paused');
  await click(page, 'button', 'Live');
  await page.wait(`performance.getEntriesByType("resource").filter(e => e.name.includes("/api/changes")).length > ${paused}`, 'a request after Live is on again');
  assert.deepEqual(problems(page, /status of (401|403|404)/), []);
});
