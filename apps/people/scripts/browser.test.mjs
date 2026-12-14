import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, see, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// One server and one browser for the file: the small seed and the fixed clock.
let server;
let page;
const hr = { email: 'hr@people.example', password: 'people-hr-1' };
// The signed-out probe of /api/me and the wrong sign-in are 401s the cases cause.
const signedOut = /status of 401/;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

test('C1 Sign in: a wrong password stays on the form, the right one opens the home page', { timeout: 60000 }, async () => {
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  const before = await page.evaluate('location.href');
  await fill(page, 'Email', hr.email);
  await fill(page, 'Password', 'not-the-password');
  await page.click('#sign-in');
  await see(page, 'The email or password is not correct.');
  assert.equal(await page.evaluate('location.href'), before, 'a failed sign-in does not navigate');
  assert.equal(await page.evaluate('document.querySelector("#sign-in-email").value'), hr.email, 'the email is kept');
  assert.ok(await page.evaluate('!!document.querySelector("#sign-in")'), 'still on the sign-in page');

  await fill(page, 'Password', hr.password);
  await page.click('#sign-in');
  try { await page.wait('document.querySelector("h1")?.textContent.includes("Dashboard")', 'the home page'); } catch (error) { throw Error(error.message + '\nconsole: ' + JSON.stringify(page.errors).slice(0, 1500)); }
  await see(page, 'Kari Moen');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, signedOut), []);
});

test('C3 Route sweep: every navigation entry has its heading, its data and a clean page', { timeout: 60000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const total = (await api(server.url, cookie, 'GET', '/api/employees?pageSize=25')).body.total;
  await signIn(page, server.url, hr, 'Dashboard');
  const entries = await page.evaluate(`Array.from(document.querySelectorAll('nav a[href^="/"]')).map(a => ({ href: a.getAttribute('href'), name: a.textContent.trim() }))`);
  const hrefs = entries.map(e => e.href);
  for (const wanted of ['/', '/people', '/departments', '/leave', '/reviews', '/approvals', '/audit', '/settings']) assert.ok(hrefs.includes(wanted), `the navigation has ${wanted}: ${JSON.stringify(hrefs)}`);
  for (const entry of entries) {
    await page.click(`nav a[href="${entry.href}"]`);
    await page.wait(`location.pathname === ${JSON.stringify(entry.href)} && document.querySelector("h1")`, `the heading of ${entry.href}`);
    await page.wait('!document.body.innerText.includes("Loading") || document.querySelector("tbody tr") || document.querySelector("h1")', 'the page to settle');
    await page.wait('!/could not|failed to|went wrong|read the server reply/i.test(document.body.innerText)', `no error state on ${entry.href}`);
    assert.deepEqual(await checkPage(page), [], entry.href);
    assert.ok(await page.evaluate('document.title.endsWith(" - People")'), `the title names ${entry.href}`);
    if (entry.href === '/people') {
      await page.wait('document.querySelectorAll("tbody tr").length > 1', 'directory rows');
      await page.wait(`new RegExp('\\\\b${total}\\\\b').test(document.body.innerText)`, `the total ${total} on the page`);
    }
  }
  // An address that is no screen, and one that is declared but not built, show Not found in the shell.
  for (const path of ['/no/such/page', '/people/new']) {
    await page.navigate(server.url + path);
    await see(page, 'Page not found');
    assert.ok(await page.evaluate('!!document.querySelector("nav")'), `${path} is inside the shell`);
  }
  assert.deepEqual(problems(page, signedOut), []);
});
