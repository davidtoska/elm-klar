import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, problems } from './server.mjs';

// One server and one browser for the file. The routes are paths (/tickets, /tickets/12);
// the server answers index.html for every address that is neither /api/ nor a file.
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

  await fill(page, 'Password', 'helpdesk-lead-1');
  await page.click('#sign-in-submit');
  await page.wait('document.querySelector("h1")?.textContent.includes("Dashboard")', 'the dashboard');
  assert.ok(await page.evaluate('document.body.innerText.includes("Leon Berg")'), 'the shell shows the signed-in person');
  assert.deepEqual(problems(page, /status of 401.*\/api\/session/), []);
});

test('T0 Ticket list: rows are drawn and the count equals the API total', { timeout: 60000 }, async () => {
  const cookie = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const total = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=25')).body.total;
  assert.ok(total >= 100, `the small seed has tickets (${total})`);

  // The browser may still hold C1's session: sign in only when the page asks for it.
  await open('/');
  await page.wait('document.querySelector("#sign-in-submit") || document.querySelector("h1")?.textContent.includes("Dashboard")', 'the sign-in page or the dashboard');
  if (await page.evaluate('!!document.querySelector("#sign-in-submit")')) {
    await fill(page, 'Email', 'lead@helpdesk.test');
    await fill(page, 'Password', 'helpdesk-lead-1');
    await page.click('#sign-in-submit');
    await page.wait('document.querySelector("h1")?.textContent.includes("Dashboard")', 'the dashboard');
  }
  await open('/tickets');
  await page.wait('document.querySelector("h1")?.textContent.trim().startsWith("Tickets")', 'the Tickets heading');
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'ticket rows');
  await page.wait(`/\\bof\\s+${total}\\b/.test(document.body.innerText)`, `the table footer to say of ${total}`);
  const shown = await page.evaluate('document.querySelector("h1").parentElement.innerText');
  const digits = shown.replace(/[^0-9]/g, ' ').split(' ').filter(Boolean).map(Number);
  assert.ok(digits.includes(total), `the list says ${total} tickets, as the API does: ${JSON.stringify(shown)}`);
  // The first row's time cell shows a date: not a number of milliseconds, not "Invalid".
  const created = await page.evaluate(`(() => {
    const heads = Array.from(document.querySelectorAll('thead th'));
    const index = heads.findIndex(h => /^(Created|Opprettet)/.test(h.textContent.trim()));
    const cell = index < 0 ? null : document.querySelector('tbody tr')?.children[index];
    return cell ? cell.textContent.trim() : null;
  })()`);
  assert.ok(created, 'the table has a Created column with a value in its first row');
  assert.ok(/\d/.test(created) && !/Invalid|NaN|undefined/.test(created) && !/^\d{9,}$/.test(created), `the Created cell shows a date: ${JSON.stringify(created)}`);
  const rows = await page.evaluate('document.querySelectorAll("tbody tr").length');
  assert.ok(rows > 1 && rows <= Math.min(total, 100), `${rows} rows are drawn`);
  // The 401 answers are the signed-out session probes of C1 and of this case.
  assert.deepEqual(problems(page, /status of 401.*\/api\/session/), []);
});

test('D0 Switch demo user: the user menu switches to another demo user without typing', { timeout: 60000 }, async () => {
  await open('/');
  await page.wait('document.querySelector("#sign-in-submit") || document.querySelector("h1")', 'the sign-in page or a page');
  if (await page.evaluate('!!document.querySelector("#sign-in-submit")')) {
    await fill(page, 'Email', 'lead@helpdesk.test');
    await fill(page, 'Password', 'helpdesk-lead-1');
    await page.click('#sign-in-submit');
  }
  await page.wait('document.body.innerText.includes("Leon Berg")', 'the lead signed in');
  const press = label => page.evaluate(`(() => { const e = Array.from(document.querySelectorAll('button,[role=menuitem]')).find(x => (x.getAttribute('aria-label') || x.textContent).trim().startsWith(${JSON.stringify(label)})); if (e) e.click(); return !!e; })()`);
  await page.wait(`!!Array.from(document.querySelectorAll('button')).find(x => (x.getAttribute('aria-label') || '').startsWith('User menu'))`, 'the user menu button');
  assert.ok(await press('User menu'));
  await page.wait(`!!Array.from(document.querySelectorAll('[role=menuitem]')).find(x => x.textContent.includes('Switch demo user: Ada Lindqvist'))`, 'the switch entry');
  assert.ok(await press('Switch demo user: Ada Lindqvist'));
  await page.wait('document.body.innerText.includes("Ada Lindqvist") && !document.body.innerText.includes("Leon Berg")', 'the agent signed in');
  const cookie = await sessionCookie(server.url, 'agent@helpdesk.test', 'helpdesk-agent-1');
  const session = await api(server.url, cookie, 'GET', '/api/session');
  assert.equal(session.body.user.role, 'agent');
  assert.equal(session.body.demo, true);
});
