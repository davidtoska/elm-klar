import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, see, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// S9c: on a server whose clock is 14 December 2026 the card page of the demo employee
// (10020) shows the year-end line, and its numbers equal the year-end preview API.
let server;
let page;
const employee = { email: 'employee@people.example', password: 'people-employee-1' };

before(async () => {
  server = await startApp({ args: ['--clock', '2026-12-14T09:00:00+01:00'] });
  page = await browser({ waitMs: 20000 });
  await page.navigate(server.url + '/');
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

test('The year-end line on My time off equals the year-end preview', { timeout: 150000 }, async () => {
  const cookie = await sessionCookie(server.url, employee.email, employee.password);
  const preview = (await api(server.url, cookie, 'GET', '/api/leave/year-end-preview?employee=me')).body;
  assert.equal(preview.window, true, 'inside the window of 1 November to 31 December');
  const lines = preview.items.filter(l => l.carryC > 0 || l.expiredC > 0);
  assert.ok(lines.length > 0, 'the employee has something to carry or lose');

  await signIn(page, server.url, employee, 'Home');
  await page.navigate(server.url + '/leave');
  await page.wait('document.querySelector("#year-end-line")', 'the year-end line');
  const text = await page.evaluate('document.querySelector("#year-end-line").innerText');
  const days = c => (c / 100).toLocaleString('en-US', { maximumFractionDigits: 2 });
  for (const l of lines) {
    assert.ok(text.includes(`${days(l.carryC)} days carry over`) || text.includes(`${days(l.carryC)} day carry over`) || l.carryC === 0, `carry ${l.carryC} in: ${text}`);
    assert.ok(text.includes(`${days(l.expiredC)} days are lost`) || text.includes(`${days(l.expiredC)} day are lost`) || l.expiredC === 0, `lost ${l.expiredC} in: ${text}`);
  }
  await see(page, 'Leave year 2026');
  await checkPage(page);
  assert.deepEqual(problems(page, /status of (401|409|422)/), []);
});
