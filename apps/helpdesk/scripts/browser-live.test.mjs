import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, problems, checkPage } from './server.mjs';

// S19: live updates. This file starts its own server with the ticker on (--simulate with a
// 300 ms interval), so the desk moves while the cases run; the polls come every 10 seconds,
// so the waits are long on purpose (the page's wait looks for 45 s).
let server;
let page;

before(async () => {
  server = await startApp({ args: ['--simulate', '--simulate-interval', '300ms'] });
  page = await browser({ waitMs: 45000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const LEAD = { email: 'lead@helpdesk.test', password: 'helpdesk-lead-1' };

async function open(route) {
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait('location.origin === ' + JSON.stringify(new URL(server.url).origin) + ' && document.readyState === "complete"', 'the page to load');
}

// The lead, signed in at `route` (the session of an earlier case is kept).
async function asLead(route = '/') {
  await open(route);
  await page.wait('document.querySelector("#sign-in-submit") || document.querySelector("h1")', 'the sign-in page or a page');
  if (await page.evaluate('!!document.querySelector("#sign-in-submit")')) {
    await fill(page, 'Email', LEAD.email);
    await fill(page, 'Password', LEAD.password);
    await page.click('#sign-in-submit');
  }
  await page.wait('document.querySelector("h1") && document.body.innerText.includes("Leon Berg")', 'the lead signed in');
}

async function press(label) {
  const done = await page.evaluate(`(() => { const e = Array.from(document.querySelectorAll('button,[role=menuitem]')).find(x => (x.getAttribute('aria-label') || x.textContent).trim().startsWith(${JSON.stringify(label)})); if (e) e.click(); return !!e; })()`);
  assert.ok(done, `a control named ${label}`);
}

// How many times the page asked for this address (XHR shows in the resource timing).
const asked = path => page.evaluate(`performance.getEntriesByType('resource').filter(e => new URL(e.name).pathname + new URL(e.name).search === ${JSON.stringify(path)} || new URL(e.name).pathname === ${JSON.stringify(path)}).length`);

const unread = () => page.evaluate('parseInt((document.getElementById("bell-unread")?.textContent.match(/\\d+/) || ["0"])[0], 10)');

test('C16 Live: the dashboard changes without a reload, and a search field with text in it keeps its focus while the list follows the server', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  await asLead('/');
  await page.wait('document.getElementById("dashboard-body")?.innerText.includes("Open")', 'the dashboard numbers');
  assert.ok(await page.evaluate('!!document.getElementById("live-mark")'), 'the Live mark is in the header');
  const marker = await page.evaluate('(() => { window.__noReload = 1; return document.getElementById("dashboard-body").innerText; })()');
  await page.wait(`document.getElementById("dashboard-body").innerText !== ${JSON.stringify(marker)}`, 'a dashboard number to change');
  assert.ok(await page.evaluate('window.__noReload === 1'), 'the page was not reloaded');

  await page.click('a[href="/tickets"]');
  await page.wait('location.pathname === "/tickets" && document.querySelectorAll("tbody tr").length > 0', 'the ticket list');
  await page.evaluate('(() => { const s = document.querySelector("#helpdesk-shell-content input[type=search], #helpdesk-shell-content input[type=text]"); s.focus(); })()');
  await page.send('Input.insertText', { text: 'kasse' });
  const search = 'document.activeElement && document.activeElement.value === "kasse"';
  assert.ok(await page.evaluate(search), 'the search field holds the text and the focus');
  await page.wait('location.search.includes("kasse")', 'the search to reach the address');
  const lookups = await asked('/api/tickets');
  await page.wait(`performance.getEntriesByType('resource').filter(e => new URL(e.name).pathname === '/api/tickets').length > ${lookups}`, 'the list to follow the server');
  assert.ok(await page.evaluate('window.__noReload === 1'), 'the page was not reloaded');
  assert.ok(await page.evaluate(search), 'focus and text are still in the search field');
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('L1 Bell: a customer reply through the demo route raises the count within a poll, the bell keeps its focus, the list names the ticket', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  await asLead('/');
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const me = (await api(server.url, cookie, 'GET', '/api/session')).body.user;
  const subject = `L1 bell ${Date.now()}`;
  const created = await api(server.url, cookie, 'POST', '/api/tickets', { subject, body: 'The export fails.', priority: 'normal', channel: 'email', customerId: 5, queueId: 1, assigneeId: me.id });
  assert.equal(created.status, 201);
  const id = created.body.ticket.id;
  await page.wait('!!document.getElementById("bell-trigger")', 'the bell');
  const before = await unread();
  await page.evaluate('document.getElementById("bell-trigger").focus()');
  assert.equal((await api(server.url, cookie, 'POST', '/api/demo/customer-reply', { ticketId: id })).status, 200);
  await page.wait(`(parseInt((document.getElementById("bell-unread")?.textContent.match(/\\d+/) || ["0"])[0], 10)) > ${before}`, 'the bell count to rise');
  assert.equal(await page.evaluate('document.activeElement.id'), 'bell-trigger', 'the bell kept the keyboard focus');
  await page.click('#bell-trigger');
  await page.wait(`document.getElementById("bell-list")?.innerText.includes(${JSON.stringify(subject)})`, 'the list with the ticket');
  const href = await page.evaluate(`Array.from(document.querySelectorAll('#bell-list a')).find(a => a.textContent.includes(${JSON.stringify(subject)})).getAttribute('href')`);
  assert.equal(href, `/tickets/${id}`);
  assert.ok(await page.evaluate('document.getElementById("bell-list").innerText.includes("The customer replied")'), 'the line says what happened');
  await page.key('Escape');
  await page.wait('!document.getElementById("bell-list")', 'the list closed');
  assert.equal(await page.evaluate('document.activeElement.id'), 'bell-trigger', 'focus is back on the bell');
  assert.deepEqual(await checkPage(page, /duplicate id: ticket-/), []);
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('L2 Draft: the reply box keeps its text and focus while the ticket page follows the server', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const created = await api(server.url, cookie, 'POST', '/api/tickets', { subject: `L2 ${Date.now()}`, body: 'The export fails.', priority: 'normal', channel: 'email', customerId: 5, queueId: 1 });
  const id = created.body.ticket.id;
  await asLead(`/tickets/${id}`);
  await page.wait(`document.querySelector("h1")?.textContent.includes("#${id}") && !!document.getElementById("reply-body")`, 'the reply box');
  const text = `L2 draft ${Date.now()}`;
  await fill(page, 'Message', text);
  const before = await asked(`/api/tickets/${id}`);
  await page.wait(`performance.getEntriesByType('resource').filter(e => new URL(e.name).pathname === '/api/tickets/${id}').length > ${before}`, 'the ticket to be asked for again');
  await page.wait('document.querySelector("h1")', 'the page after the refresh');
  assert.equal(await page.evaluate('document.getElementById("reply-body").value'), text, 'the text is kept');
  assert.equal(await page.evaluate('document.activeElement.id'), 'reply-body', 'focus is in the reply box');
  assert.deepEqual(problems(page, /status of 401|status of 409/), []);
});

test('L3 Demo menu: a simulated new ticket and a simulated rating reach the server', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  await asLead('/');
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const subjects = async () => (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=5&sort=created&desc=1')).body.total;
  const total = await subjects();
  await press('Demo');
  await page.click('[role=menuitem]', 'Simulate new ticket');
  await page.wait('document.body.innerText.includes("A new ticket arrived from a customer")', 'the toast');
  assert.ok(await subjects() > total, 'a ticket was made');
  const solved = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=50&status=solved')).body.items.find(t => t.csat === null);
  assert.ok(solved, 'a solved ticket without a rating');
  await open(`/tickets/${solved.id}`);
  await page.wait(`document.querySelector("h1")?.textContent.includes("#${solved.id}")`, 'the ticket');
  await press('Demo');
  await page.click('[role=menuitem]', 'Simulate a customer rating');
  await page.wait('/The customer gave \\d of 5/.test(document.body.innerText)', 'the toast');
  const rated = (await api(server.url, cookie, 'GET', `/api/tickets/${solved.id}`)).body.ticket;
  assert.ok(rated.csat >= 1 && rated.csat <= 5, 'the rating is stored');
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('L4 Pause and offline: Pause stops the polls; two failed polls show the banner and Try again clears it', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  await asLead('/');
  await page.wait('!!document.getElementById("live-mark")', 'the Live mark');
  await page.click('#live-mark');
  await page.wait('document.getElementById("live-mark").textContent.includes("Paused")', 'the mark to say Paused');
  const polls = await asked('/api/changes');
  await new Promise(r => setTimeout(r, 11000));
  assert.equal(await asked('/api/changes'), polls, 'no poll while paused');
  await page.click('#live-mark');
  await page.wait('document.getElementById("live-mark").textContent.includes("Live")', 'the mark to say Live');
  await page.send('Network.enable');
  await page.send('Network.emulateNetworkConditions', { offline: true, latency: 0, downloadThroughput: 0, uploadThroughput: 0 });
  await page.wait('!!document.getElementById("offline-banner")', 'the offline banner after two failed polls');
  await page.send('Network.emulateNetworkConditions', { offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });
  await page.click('#offline-banner button');
  await page.wait('!document.getElementById("offline-banner")', 'the banner gone');
  assert.deepEqual(problems(page, /status of 401|ERR_INTERNET_DISCONNECTED|Failed to load|net::/), []);
});
