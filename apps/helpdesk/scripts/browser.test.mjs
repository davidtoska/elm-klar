import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, problems } from './server.mjs';

// One server and one browser for the file. The routes are still fragment routes (#/...);
// S5 moves them to paths.
let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

// page.navigate waits for the exact address, but the app may rewrite it (a fragment route,
// a query), so wait for the path instead.
async function open(route) {
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait('location.origin === ' + JSON.stringify(new URL(server.url).origin) + ' && document.readyState === "complete"', 'the page to load');
}

async function openSignIn() {
  await open('/');
  await page.wait('document.querySelector("#sign-in-submit")', 'the sign-in page');
}

test('C1 Sign in: a wrong password stays on the form, the right one opens the dashboard', { timeout: 60000 }, async () => {
  await openSignIn();
  const addressBefore = await page.evaluate('location.href');
  await fill(page, 'Email', 'lead@helpdesk.test');
  await fill(page, 'Password', 'not-the-password');
  await page.click('#sign-in-submit');
  await page.wait('document.body.innerText.includes("Sign-in failed")', 'the failure message on the form');
  assert.equal(await page.evaluate('location.href'), addressBefore, 'a failed sign-in does not navigate');
  assert.equal(await page.evaluate('document.querySelector("#sign-in-email").value'), 'lead@helpdesk.test', 'the email is kept');
  assert.ok(await page.evaluate('!!document.querySelector("#sign-in-submit")'), 'still on the sign-in page');

  await fill(page, 'Password', 'lead-demo-1');
  await page.click('#sign-in-submit');
  await page.wait('document.querySelector("h1")?.textContent.includes("Dashboard")', 'the dashboard');
  assert.ok(await page.evaluate('document.body.innerText.includes("Leon Berg")'), 'the shell shows the signed-in person');
  assert.deepEqual(problems(page, /status of 401.*\/api\/session/), []);
});

test('T0 Ticket list: rows are drawn and the count equals the API total', { timeout: 60000 }, async () => {
  const cookie = await sessionCookie(server.url, 'lead@helpdesk.test', 'lead-demo-1');
  const total = (await api(server.url, cookie, 'GET', '/api/tickets?size=25')).body.total;
  assert.ok(total >= 100, `the small seed has tickets (${total})`);

  // The browser may still hold C1's session: sign in only when the page asks for it.
  await open('/');
  await page.wait('document.querySelector("#sign-in-submit") || document.querySelector("h1")?.textContent.includes("Dashboard")', 'the sign-in page or the dashboard');
  if (await page.evaluate('!!document.querySelector("#sign-in-submit")')) {
    await fill(page, 'Email', 'lead@helpdesk.test');
    await fill(page, 'Password', 'lead-demo-1');
    await page.click('#sign-in-submit');
    await page.wait('document.querySelector("h1")?.textContent.includes("Dashboard")', 'the dashboard');
  }
  await page.evaluate('location.hash = "#/tickets"');
  await page.wait('document.querySelector("h1")?.textContent.trim().startsWith("Tickets")', 'the Tickets heading');
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'ticket rows');
  await page.wait(`/\\bof\\s+${total}\\b/.test(document.body.innerText)`, `the table footer to say of ${total}`);
  const shown = await page.evaluate('document.querySelector("h1").parentElement.innerText');
  const digits = shown.replace(/[^0-9]/g, ' ').split(' ').filter(Boolean).map(Number);
  assert.ok(digits.includes(total), `the list says ${total} tickets, as the API does: ${JSON.stringify(shown)}`);
  const rows = await page.evaluate('document.querySelectorAll("tbody tr").length');
  assert.ok(rows > 1 && rows <= Math.min(total, 100), `${rows} rows are drawn`);
  // The 401 answers are the signed-out session probes of C1 and of this case.
  assert.deepEqual(problems(page, /status of 401.*\/api\/session/), []);
});
