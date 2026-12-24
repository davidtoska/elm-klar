import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, problems, checkPage } from './server.mjs';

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

// Signs the lead in when the page asks for it (the browser may hold an earlier case's session).
async function asLead() {
  await open('/');
  await page.wait('document.querySelector("#sign-in-submit") || document.querySelector("h1")', 'the sign-in page or a page');
  if (await page.evaluate('!document.querySelector("#sign-in-submit") && document.body.innerText.includes("Oda Viken")')) {
    // The observer of C8 is still signed in: end that session first.
    await page.evaluate('fetch("/api/session", { method: "DELETE", headers: { "Idempotency-Key": "end-" + Math.random() } }).then(r => r.status)');
    await open('/');
    await page.wait('document.querySelector("#sign-in-submit")', 'the sign-in page');
  }
  if (await page.evaluate('!!document.querySelector("#sign-in-submit")')) {
    await fill(page, 'Email', 'lead@helpdesk.test');
    await fill(page, 'Password', 'helpdesk-lead-1');
    await page.click('#sign-in-submit');
  }
  // The sign-in page lists "Leon Berg" as a demo user: wait until the form is gone, or a navigation aborts the sign-in.
  await page.wait('!document.querySelector("#sign-in-submit") && document.body.innerText.includes("Leon Berg")', 'the lead signed in');
}

test('R1 Reload /tickets?<query>: the search, the status filter and the sort survive a reload', { timeout: 90000 }, async () => {
  const cookie = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const first = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=1&sort=id&dir=desc')).body.items[0];
  const word = first.subject.split(/\s+/).find(w => /^[A-Za-z]{4,}$/.test(w));
  assert.ok(word, `a word to search for in ${JSON.stringify(first.subject)}`);
  const expected = (await api(server.url, cookie, 'GET', `/api/tickets?pageSize=25&q=${encodeURIComponent(word)}&status=${first.status}`)).body.total;
  assert.ok(expected >= 1, `the search ${word} with status ${first.status} finds tickets`);
  const searchOnly = (await api(server.url, cookie, 'GET', `/api/tickets?pageSize=25&q=${encodeURIComponent(word)}`)).body.total;

  await asLead();
  const rule = JSON.stringify({ type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field: 'status', operator: 'is', values: [first.status] }] });
  await open(`/tickets?search=${encodeURIComponent(word)}&rule=${encodeURIComponent(rule)}&sort=-id`);
  await page.wait('document.querySelectorAll("tbody tr").length >= 1', 'ticket rows');
  await page.wait(`/\\bof\\s+${expected}\\b/.test(document.body.innerText)`, `the footer to say of ${expected} for the address's search and filter`);
  const address = await page.evaluate('location.search');
  assert.ok(address.includes(encodeURIComponent(word)) || address.includes(word), `the address keeps the search: ${address}`);

  await page.send('Page.reload');
  await page.wait('document.readyState === "complete" && document.querySelectorAll("tbody tr").length >= 1', 'rows after the reload');
  await page.wait(`/\\bof\\s+${expected}\\b/.test(document.body.innerText)`, `the footer to say of ${expected} after the reload`);
  assert.equal(await page.evaluate('location.search'), address, 'the reload keeps the address');
  const search = await page.evaluate('Array.from(document.querySelectorAll("input")).map(i => i.value).filter(Boolean)');
  assert.ok(search.includes(word), `the search box shows ${word} after the reload: ${JSON.stringify(search)}`);
  const firstId = await page.evaluate('document.querySelector("tbody tr a")?.textContent.trim()');
  assert.equal(firstId, '#' + first.id, 'the newest matching ticket is first: the sort survived');
  if (searchOnly !== expected) {
    assert.ok(!new RegExp(`\\bof\\s+${searchOnly}\\b`).test(await page.evaluate('document.body.innerText')), 'the status filter is applied, not only the search');
  }
});

test('N1 Not found: an unknown address shows Not found inside the shell', { timeout: 60000 }, async () => {
  await asLead();
  await open('/no-such-page');
  await page.wait('document.querySelector("h1")?.textContent.includes("Page not found")', 'the Not found heading');
  assert.ok(await page.evaluate('document.body.innerText.includes("Leon Berg")'), 'the shell is still drawn around it');
  assert.ok(await page.evaluate('!!document.querySelector("nav")'), 'the navigation is still there');
  await open('/tickets/not-a-number');
  await page.wait('document.querySelector("h1")?.textContent.includes("Page not found")', 'Not found for a ticket address without a number');
});

test('K1 Ticket page: the page loads its ticket and an internal note is saved and shown', { timeout: 60000 }, async () => {
  const cookie = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const ticket = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=1&status=open')).body.items[0];
  await asLead();
  await open(`/tickets/${ticket.id}`);
  await page.wait(`document.querySelector("h1")?.textContent.includes("#${ticket.id}")`, 'the ticket heading');
  const note = `Browser note ${Date.now()}`;
  await fill(page, 'Message', note);
  await press('Internal note');
  await page.click(SEND);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(note)})`, 'the note in the conversation');
  const detail = (await api(server.url, cookie, 'GET', `/api/tickets/${ticket.id}`)).body;
  const saved = detail.messages.find(m => m.body === note);
  assert.ok(saved, 'the server has the note');
  assert.equal(saved.internal, true, 'the note is internal');
  assert.ok(await page.evaluate(`document.querySelector('a[href="/tickets"], a[href^="/tickets?"]') !== null`), 'the back link leads to the list');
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

// ---- S6: session end, preferences, the route sweep ----

const ADMIN = { email: 'admin@helpdesk.test', password: 'helpdesk-admin-1' };
// KLAR GAP: a Select inside a Form.Spec form gives its field wrapper and its combobox the same id (ticket-props-priority).
const KNOWN = /duplicate id: ticket-(edit|props)-/;
// The main part of the reply box's split Send button (S14).
const SEND = '#composer button[id^="send-reply"]';
const PROBE_401 = /status of 401/; // the cases end the session on purpose, so a request may meet it

// Ends the browser's session from inside the page (the cookie is HttpOnly).
async function endSession() {
  await open('/');
  // Let the app finish booting first: ending the session while its first request is still
  // to be sent would make that request meet a 401 that no person caused.
  await page.wait('document.querySelector("h1") || document.querySelector("#sign-in-submit")', 'the app to boot');
  await page.evaluate(`fetch('/api/session', { method: 'DELETE', headers: { 'Idempotency-Key': 'end-' + Math.random() } }).then(r => r.status)`);
}

// Signs in through the form at `route`: the session is ended first, so the page asks.
async function signInAt(route, { email, password }, heading) {
  await endSession();
  await open(route);
  await page.wait('document.querySelector("#sign-in-submit")', 'the sign-in page');
  await fillSignIn({ email, password });
  await page.click('#sign-in-submit');
  await page.wait(`document.querySelector("h1")?.textContent.includes(${JSON.stringify(heading)})`, `the heading ${heading}`);
}

// The sign-in fields by id: their labels follow the language kept in localStorage.
async function fillSignIn({ email, password }) {
  for (const [id, value] of [['sign-in-email', email], ['sign-in-password', password]]) {
    await page.wait(`!!document.getElementById('${id}')`, id);
    await page.evaluate(`(() => { const c = document.getElementById('${id}'); c.focus(); c.select && c.select(); })()`);
    await page.send('Input.insertText', { text: value });
  }
}

async function press(label) {
  const done = await page.evaluate(`(() => { const e = Array.from(document.querySelectorAll('button,[role=menuitem],label')).find(x => (x.getAttribute('aria-label') || x.textContent).trim().startsWith(${JSON.stringify(label)})); if (e) e.click(); return !!e; })()`);
  assert.ok(done, `a control named ${label}`);
}

// The preferences the server holds, once they match (the save is a request that may still be on its way).
async function savedPreferences(cookie, matches = () => true) {
  let saved;
  for (let i = 0; i < 50; i++) {
    saved = (await api(server.url, cookie, 'GET', '/api/session')).body.preferences;
    if (matches(saved)) break;
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  return saved;
}

async function setPreferences(cookie, locale, mode, density = 'normal') {
  const answer = await api(server.url, cookie, 'PUT', '/api/preferences', { locale, mode, density });
  assert.equal(answer.status, 200);
}

async function resetPreferences(cookie) {
  await setPreferences(cookie, 'en', 'light');
  await open('/');
  await page.evaluate('localStorage.clear()');
}

test('C2 Deep link and sign out: a ticket address asked for signed out opens after sign-in; Back after sign-out shows nothing', { timeout: 90000 }, async () => {
  page.errors.length = 0; // each case judges only its own console
  const cookie = await sessionCookie(server.url, ADMIN.email, ADMIN.password);
  await resetPreferences(cookie);
  const ticket = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=1&status=open')).body.items[0];
  await signInAt(`/tickets/${ticket.id}`, ADMIN, `#${ticket.id}`);
  assert.equal(await page.evaluate('location.pathname'), `/tickets/${ticket.id}`, 'the asked address is kept');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(ticket.subject)})`, 'the ticket is drawn');

  // Move inside the app first, so Back stays in this document and not in an earlier page load.
  await page.evaluate(`Array.from(document.querySelectorAll('nav a')).find(a => a.getAttribute('href') === '/tickets').click()`);
  await page.wait('document.querySelector("h1")?.textContent.includes("Tickets")', 'the ticket list');
  await press('User menu');
  await page.wait(`!!Array.from(document.querySelectorAll('[role=menuitem]')).find(x => x.textContent.includes('Sign out'))`, 'the sign-out entry');
  await press('Sign out');
  await page.wait('document.querySelector("#sign-in-submit")', 'the sign-in page after sign-out');
  await page.evaluate('history.back()');
  await page.wait('location.pathname === ' + JSON.stringify(`/tickets/${ticket.id}`), 'Back to the ticket address');
  await page.wait('document.querySelector("#sign-in-submit")', 'the sign-in page again');
  assert.ok(!(await page.evaluate(`document.body.innerText.includes(${JSON.stringify(ticket.subject)})`)), 'no ticket data after Back');
  assert.deepEqual(problems(page, PROBE_401), []);
});

test('C2b A lost session: the next action shows sign-in with a message, and after sign-in the same page', { timeout: 90000 }, async () => {
  page.errors.length = 0; // each case judges only its own console
  await signInAt('/', ADMIN, 'Dashboard');
  // The dashboard's own requests are done first: one that meets the ended session would show sign-in before the click.
  await page.wait('document.querySelectorAll("main [aria-busy=true]").length === 0 && !/Loading/.test(document.body.innerText)', 'the dashboard to finish loading');
  // The server forgets the session while the page stays open; the next thing the person does is a click.
  await page.evaluate(`fetch('/api/session', { method: 'DELETE', headers: { 'Idempotency-Key': 'lost-' + Math.random() } }).then(r => r.status)`);
  await page.evaluate(`Array.from(document.querySelectorAll('nav a')).find(a => a.getAttribute('href') === '/customers').click()`);
  await page.wait('document.querySelector("#sign-in-submit")', 'sign-in after the lost session');
  assert.ok(await page.evaluate('document.body.innerText.includes("You are signed out")'), 'the page says why');
  assert.equal(await page.evaluate('location.pathname'), '/customers', 'the address is the one asked for');
  await fillSignIn(ADMIN);
  await page.click('#sign-in-submit');
  await page.wait('document.querySelector("h1")?.textContent.includes("Customers")', 'the customer list again');
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'customer rows');
  assert.deepEqual(problems(page, /status of 401/), []);
});

// One sweep over every navigation entry and two detail pages as the administrator.
async function sweep(names) {
  const cookie = await sessionCookie(server.url, ADMIN.email, ADMIN.password);
  const ticket = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=1')).body.items[0];
  const customer = (await api(server.url, cookie, 'GET', '/api/customers?pageSize=1')).body.items[0];
  const routes = [
    ['/', names.dashboard], ['/inbox', names.queue], ['/tickets', names.tickets], ['/views', names.views],
    ['/customers', names.customers], ['/organisations', names.organisations], ['/settings', names.settings],
    ['/macros', names.macros], ['/sla', names.sla], ['/audit', names.audit], ['/automations', names.automations],
    [`/tickets/${ticket.id}`, `#${ticket.id}`], [`/customers/${customer.id}`, customer.name],
  ];
  for (const [route, heading] of routes) {
    await open(route);
    await page.wait(`document.querySelector("h1")?.textContent.includes(${JSON.stringify(heading)})`, `the heading ${heading} at ${route}`);
    await page.wait('!/Loading|Laster|Try again|Prøv igjen/.test(document.body.innerText)', `${route} to finish loading without an error`);
    if (['/tickets', '/customers', '/organisations'].includes(route)) await page.wait('document.querySelectorAll("tbody tr").length > 1', `rows at ${route}`);
    assert.deepEqual(await checkPage(page, KNOWN), [], `checkPage at ${route}`);
  }
  assert.deepEqual(problems(page, PROBE_401), []);
}

test('C3 Route sweep: every entry in English and light, then in Norwegian and dark (restored from the server)', { timeout: 150000 }, async () => {
  page.errors.length = 0; // each case judges only its own console
  const cookie = await sessionCookie(server.url, ADMIN.email, ADMIN.password);
  await setPreferences(cookie, 'en', 'light');
  await signInAt('/', ADMIN, 'Dashboard');
  await sweep({ dashboard: 'Dashboard', queue: 'Inbox', tickets: 'Tickets', views: 'Saved views', customers: 'Customers',
    organisations: 'Organisations', settings: 'Settings', macros: 'Macros', sla: 'SLA', audit: 'Audit log', automations: 'Automations' });
  // After a change of route inside the app the focus is in the page, not on the body.
  await open('/');
  await page.wait('document.querySelector("h1")?.textContent.includes("Dashboard")', 'the dashboard');
  await page.evaluate(`Array.from(document.querySelectorAll('nav a')).find(a => a.getAttribute('href') === '/customers').click()`);
  await page.wait('document.querySelector("h1")?.textContent.includes("Customers")', 'the customers page through the navigation');
  assert.notEqual(await page.evaluate('document.activeElement && document.activeElement.tagName'), 'BODY', 'focus is not left on the body after a route change');

  await setPreferences(cookie, 'nb', 'dark');
  await signInAt('/', ADMIN, 'Oversikt');
  assert.ok(await page.evaluate('document.documentElement.lang === "nb" || document.body.innerText.includes("Saker")'), 'the page is Norwegian');
  await sweep({ dashboard: 'Oversikt', queue: 'Innboks', tickets: 'Saker', views: 'Lagrede visninger', customers: 'Kunder',
    organisations: 'Organisasjoner', settings: 'Innstillinger', macros: 'Makroer', sla: 'SLA', audit: 'Revisjonslogg', automations: 'Automatiseringer' });
  await resetPreferences(cookie);
});

test('C9 Norwegian: the switch in settings is kept across a reload and a new sign-in', { timeout: 120000 }, async () => {
  page.errors.length = 0; // each case judges only its own console
  const cookie = await sessionCookie(server.url, ADMIN.email, ADMIN.password);
  await resetPreferences(cookie);
  await signInAt('/settings', ADMIN, 'Settings');
  await press('Appearance');
  await page.wait('!!document.querySelector("#setting-mode")', 'the Appearance tab');
  await press('Norsk bokmål');
  await page.wait('document.querySelector("h1")?.textContent.includes("Innstillinger")', 'the Norwegian heading');
  assert.ok(await page.evaluate('document.body.innerText.includes("Saker") && document.body.innerText.includes("Kunder")'), 'the navigation is Norwegian');
  assert.equal((await savedPreferences(cookie, p => p.locale === 'nb')).locale, 'nb', 'the server holds nb');
  assert.equal(JSON.parse(await page.evaluate('localStorage.getItem("helpdesk.preferences")')).locale, 'nb', 'localStorage holds nb');

  // A message from the client's own validation, in Norwegian.
  await open('/tickets/new');
  await page.wait('document.querySelector("h1")?.textContent.includes("Ny sak")', 'the Norwegian new-ticket page');
  await page.evaluate(`Array.from(document.querySelectorAll('button')).find(b => /Opprett|Lagre|Send/.test(b.textContent))?.click()`);
  await page.wait('/obligatorisk|påkrevd|Skriv|Velg|Fyll/i.test(document.body.innerText)', 'a Norwegian validation message');
  assert.ok(!/is required|Enter |Choose /.test(await page.evaluate('document.body.innerText')), 'no English validation message');
  // A date in the list.
  await open('/tickets');
  await page.wait('Array.from(document.querySelectorAll("tbody td")).some(td => /^\\d{2}\\.\\d{2}\\.\\d{4}/.test(td.textContent.trim()))', 'a Norwegian date in the table');
  const created = await page.evaluate(`(() => {
    const heads = Array.from(document.querySelectorAll('thead th'));
    const index = heads.findIndex(h => /^Opprettet/.test(h.textContent.trim()));
    return index < 0 ? null : document.querySelector('tbody tr').children[index].textContent.trim();
  })()`);
  assert.ok(created && /\d/.test(created) && /^\d{2}\.\d{2}\.\d{4}/.test(created), `a Norwegian date: ${JSON.stringify(created)}`);

  await page.send('Page.reload');
  await page.wait('document.querySelector("h1")?.textContent.includes("Saker")', 'Norwegian after the reload');
  // A server message in Norwegian: sign out and submit the empty form.
  await endSession();
  await open('/');
  await page.wait('document.querySelector("#sign-in-submit")', 'the sign-in page');
  assert.ok(await page.evaluate('document.body.innerText.includes("Logg inn")'), 'the sign-in page is Norwegian before anyone is signed in');
  await page.click('#sign-in-submit');
  await page.wait('document.body.innerText.includes("Skriv inn en e-postadresse.")', 'the server message in Norwegian');
  await fillSignIn(ADMIN);
  await page.click('#sign-in-submit');
  await page.wait('document.querySelector("h1")?.textContent.includes("Oversikt")', 'Norwegian after a new sign-in');
  assert.deepEqual(problems(page, /status of (401|422).*\/api\/session/), []);
  await resetPreferences(cookie);
});

test('C10 Dark and compact: both persist, the page is dark and the rows are tighter', { timeout: 120000 }, async () => {
  page.errors.length = 0; // each case judges only its own console
  const cookie = await sessionCookie(server.url, ADMIN.email, ADMIN.password);
  await resetPreferences(cookie);
  await signInAt('/tickets', ADMIN, 'Tickets');
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'ticket rows');
  const rowHeight = () => page.evaluate('document.querySelector("tbody tr").getBoundingClientRect().height');
  const before = await rowHeight();
  await open('/settings');
  await page.wait('document.querySelector("h1")?.textContent.includes("Settings")', 'settings');
  await press('Appearance');
  await page.wait('!!document.querySelector("#setting-mode")', 'the Appearance tab');
  await press('Dark');
  // Two saves in flight at once may land in either order; a person's clicks are further apart than that.
  await savedPreferences(cookie, p => p.mode === 'dark');
  await press('Compact');
  await page.wait(`(() => { const p = JSON.parse(localStorage.getItem('helpdesk.preferences') || '{}'); return p.mode === 'dark' && p.density === 'compact'; })()`, 'both kept in localStorage');
  const darkExpression = `(() => {
    for (let e = document.querySelector('h1'); e; e = e.parentElement) {
      const m = /rgba?\\((\\d+), (\\d+), (\\d+)(?:, ([\\d.]+))?\\)/.exec(getComputedStyle(e).backgroundColor);
      if (m && (m[4] === undefined || Number(m[4]) > 0.5)) return (Number(m[1]) * 299 + Number(m[2]) * 587 + Number(m[3]) * 114) / 1000;
    }
    return 255;
  })() < 80`;
  await page.wait(darkExpression, 'the page background to turn dark');
  const saved = await savedPreferences(cookie, p => p.mode === 'dark' && p.density === 'compact');
  assert.deepEqual([saved.mode, saved.density], ['dark', 'compact'], 'the server holds them');

  await page.send('Page.reload');
  await page.wait('document.querySelector("h1")?.textContent.includes("Settings")', 'settings after the reload');
  await page.wait(darkExpression, 'still dark after the reload');
  await endSession();
  await signInAt('/tickets', ADMIN, 'Tickets');
  await page.wait(darkExpression, 'still dark after a new sign-in');
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'ticket rows');
  assert.ok(await rowHeight() < before, `compact rows are tighter than normal (${await rowHeight()} < ${before})`);
  for (const route of ['/', '/tickets', '/customers', '/organisations', '/settings']) {
    await open(route);
    await page.wait('document.querySelector("h1")', `a heading at ${route}`);
    assert.deepEqual(await checkPage(page), [], `checkPage at ${route}`);
  }
  assert.deepEqual(problems(page, PROBE_401), []);
  await resetPreferences(cookie);
});

test('J4 Pause: pending on the customer pauses the SLA clock, back to open starts it again', { timeout: 90000 }, async () => {
  page.errors.length = 0; // each case judges only its own console
  const cookie = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const ticket = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=1&status=open&sla=ok')).body.items[0];
  assert.ok(ticket, 'an open ticket on track exists');
  const reply = await api(server.url, cookie, 'POST', `/api/tickets/${ticket.id}/messages`, { body: `J4 reply ${Date.now()}`, internal: false });
  assert.equal(reply.status, 201, 'the public reply is stored');
  await endSession();
  await asLead();
  await open(`/tickets/${ticket.id}`);
  await page.wait(`document.querySelector("h1")?.textContent.includes("#${ticket.id}")`, 'the ticket heading');
  // Under load the heading can be drawn before the ticket's SLA and actions are: act on an enabled button only.
  await page.wait('(() => { const b = document.querySelector("#pending-customer"); return !!b && !b.disabled && b.getAttribute("aria-disabled") !== "true"; })()', 'an enabled pending button');
  await page.click('#pending-customer');
  await page.wait('/Paused: waiting on customer/.test(document.body.innerText)', 'the paused chip');
  let sla = (await api(server.url, cookie, 'GET', `/api/tickets/${ticket.id}`)).body.ticket.sla;
  assert.equal(sla.state, 'paused');
  assert.equal(sla.dueAt, null, 'no due time while paused');
  await page.click('#back-to-open');
  await page.wait('!/Paused: waiting on customer/.test(document.body.innerText) && !!document.querySelector("#pending-customer")', 'the chip to leave the paused state');
  sla = (await api(server.url, cookie, 'GET', `/api/tickets/${ticket.id}`)).body.ticket.sla;
  assert.notEqual(sla.state, 'paused');
  assert.equal(typeof sla.dueAt, 'number', 'a due time again');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, PROBE_401), []);
});

test('C8 Roles: the observer has no administration entry, no write controls, a No access page and 403 on a write', { timeout: 90000 }, async () => {
  const lead = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const ticket = (await api(server.url, lead, 'GET', '/api/tickets?pageSize=1&status=open')).body.items[0];
  await endSession();
  await asLead();
  const navigationText = 'Array.from(document.querySelectorAll("nav a")).map(a => a.textContent.trim()).join("|")';
  await page.wait(`/Audit log/.test(${navigationText})`, 'the lead sees the administration entries');
  // Switch to the observer with the user menu, as a person would.
  await page.wait(`!!Array.from(document.querySelectorAll('button')).find(x => (x.getAttribute('aria-label') || '').startsWith('User menu'))`, 'the user menu button');
  await press('User menu');
  await page.wait(`!!Array.from(document.querySelectorAll('[role=menuitem]')).find(x => x.textContent.includes('Switch demo user: Oda Viken'))`, 'the switch entry for the observer');
  await press('Switch demo user: Oda Viken');
  await page.wait('(document.querySelector("header")?.innerText || "").includes("Oda Viken") && !(document.querySelector("header")?.innerText || "").includes("Leon Berg")', 'the observer signed in');
  const names = await page.evaluate(navigationText);
  assert.ok(/Tickets/.test(names), `the observer still reads tickets: ${names}`);
  for (const hidden of ['Audit log', 'Macros', 'SLA policies']) {
    assert.ok(!names.includes(hidden), `no ${hidden} entry for the observer: ${names}`);
  }
  // The list has no "New ticket", the ticket page has its controls disabled with a reason.
  await open('/tickets');
  await page.wait('document.querySelector("h1")?.textContent.trim().startsWith("Tickets")', 'the Tickets heading');
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'ticket rows');
  assert.ok(await page.evaluate('!document.querySelector("#new-ticket")'), 'no New ticket button');
  await open(`/tickets/${ticket.id}`);
  await page.wait(`document.querySelector("h1")?.textContent.includes("#${ticket.id}")`, 'the ticket heading');
  await page.wait('!!document.querySelector("#send-reply-main")', 'the reply form');
  assert.ok(await page.evaluate('document.querySelector("#send-reply-main").disabled'), 'Send is disabled');
  // S14: the reply box says why with the server's allowed.reply reason.
  assert.ok(await page.evaluate('document.body.innerText.includes("Needs the permission ticket.reply")'), 'the reason names the permission');
  assert.ok(await page.evaluate('!document.querySelector("#solve") || document.querySelector("#solve").disabled'), 'Solve is not available');
  assert.deepEqual(await checkPage(page), []);
  // A typed address the role may not open is No access, and names the permission.
  await open('/audit');
  await page.wait('document.querySelector("h1")?.textContent.includes("No access")', 'the No access heading');
  assert.ok(await page.evaluate('document.body.innerText.includes("audit.read")'), 'the page names the permission');
  assert.ok(await page.evaluate('document.body.innerText.includes("Oda Viken")'), 'the shell is still drawn around it');
  assert.deepEqual(await checkPage(page), []);
  // The server answers the same to a direct write.
  const observer = await sessionCookie(server.url, 'observer@helpdesk.test', 'helpdesk-observer-1');
  const write = await api(server.url, observer, 'POST', `/api/tickets/${ticket.id}/messages`, { body: 'not allowed', internal: false });
  assert.equal(write.status, 403, 'the API refuses the observer');
  assert.equal(write.body.code, 'forbidden');
  assert.deepEqual(problems(page, PROBE_401), []);
});

// ---- S13: the ticket list, done completely ----

const ruleOf = (field, ...values) => JSON.stringify({ type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field, operator: values.length > 1 ? 'isAnyOf' : 'is', values }] });

test('C4/C12 A pasted address with queue=: the first drawn total is the filtered one; a search with no hits shows the empty state', { timeout: 120000 }, async () => {
  const cookie = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const queue = (await api(server.url, cookie, 'GET', '/api/queues')).body.items[1];
  const expected = (await api(server.url, cookie, 'GET', `/api/tickets?pageSize=25&queue=${queue.id}`)).body.total;
  const all = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=25')).body.total;
  assert.ok(expected > 0 && expected < all, `queue ${queue.name} has ${expected} of ${all}`);
  await asLead();
  await open(`/tickets?rule=${encodeURIComponent(ruleOf('queue', String(queue.id)))}`);
  await page.wait('document.querySelectorAll("tbody tr").length >= 1', 'ticket rows');
  await page.wait(`/\\bof\\s+${expected}\\b/.test(document.body.innerText)`, `the footer to say of ${expected}, the queue's total`);
  assert.ok(!new RegExp(`\\bof\\s+${all}\\b`).test(await page.evaluate('document.body.innerText')), 'the unfiltered total was never what the first request drew');
  // The on-screen count equals the API's total for two more filters.
  for (const [param, rule] of [['priority=urgent', ruleOf('priority', 'urgent')], ['assignee=none', ruleOf('assignee', 'none')]]) {
    const total = (await api(server.url, cookie, 'GET', `/api/tickets?pageSize=25&${param}`)).body.total;
    await open(`/tickets?rule=${encodeURIComponent(rule)}`);
    await page.wait(total === 0 ? 'document.body.innerText.includes("No tickets match")' : `/\\bof\\s+${total}\\b/.test(document.body.innerText) || (${total} <= 25 && document.querySelectorAll("tbody tr").length === ${total})`, `${param}: ${total} on screen`);
  }
  // A search with no hits: the empty state.
  await open('/tickets?search=zzqqxxnothing');
  await page.wait('document.body.innerText.includes("No matches") && document.body.innerText.includes("Clear search and filters")', 'the empty state and its clear action');
  await page.evaluate('Array.from(document.querySelectorAll("button")).find(b => b.textContent.includes("Clear search and filters")).click()');
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'the rows after clearing');
});

test('C15 Export: the CSV link answers text/csv with total + 1 lines, and the observer has no export', { timeout: 90000 }, async () => {
  const cookie = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const total = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=25&status=open')).body.total;
  const response = await fetch(server.url + '/api/tickets/export.csv?status=open', { headers: { Cookie: cookie } });
  assert.equal(response.status, 200);
  assert.ok((response.headers.get('content-type') || '').startsWith('text/csv'), response.headers.get('content-type'));
  const lines = (await response.text()).trim().split('\n').length;
  assert.equal(lines, total + 1, 'the header and one line per open ticket (no ticket subject holds a line break)');
  const observer = await sessionCookie(server.url, 'observer@helpdesk.test', 'helpdesk-observer-1');
  assert.equal((await fetch(server.url + '/api/tickets/export.csv', { headers: { Cookie: observer } })).status, 403);
  await asLead();
  await open('/tickets?search=');
  await page.wait('document.querySelectorAll("tbody tr").length >= 1', 'ticket rows');
  await page.wait('!!document.querySelector("#export-tickets")', 'the export link');
  const href = await page.evaluate('document.querySelector("#export-tickets").getAttribute("href")');
  assert.ok(/\/api\/tickets\/export\.csv/.test(href), `the link goes to the CSV route: ${href}`);
});

test('J8 Saved view: a view made through the API opens by name with its rows; a shared view is visible to a colleague and locked', { timeout: 120000 }, async () => {
  const lead = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const agent = await sessionCookie(server.url, 'agent@helpdesk.test', 'helpdesk-agent-1');
  const made = await api(server.url, lead, 'POST', '/api/views', { name: 'J8 view', json: '', params: 'priority=urgent&status=new,open', shared: true });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const expected = (await api(server.url, lead, 'GET', '/api/tickets?pageSize=25&priority=urgent&status=new,open')).body.total;
  const seen = (await api(server.url, agent, 'GET', '/api/views')).body.items.find(v => v.name === 'J8 view');
  assert.ok(seen && seen.shared && !seen.mine, 'the colleague sees the shared view as someone else\'s');
  assert.equal((await api(server.url, agent, 'PUT', `/api/views/${seen.key}`, { name: 'x', json: '', params: '', version: 1 })).status, 403, 'it is locked for them');
  await asLead();
  await open('/tickets?view=' + encodeURIComponent('J8 view'));
  await page.wait('document.querySelectorAll("tbody tr").length >= 1 || document.body.innerText.includes("No tickets match")', 'rows of the view');
  if (expected > 0) await page.wait(`/\\bof\\s+${expected}\\b/.test(document.body.innerText) || document.querySelectorAll("tbody tr").length === ${expected}`, `the view's ${expected} rows`);
  assert.ok(await page.evaluate('document.body.innerText.includes("J8 view")'), 'the saved views button names the active view');
});

test('J9 Bulk with preview: the preview count equals the result and the API count; a macro over 3 tickets is previewed and sends replies', { timeout: 120000 }, async () => {
  const lead = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const tag = (await api(server.url, lead, 'POST', '/api/tags', { name: 'j9-tag', color: 'info' })).body;
  const filter = 'status=pending';
  const total = (await api(server.url, lead, 'GET', `/api/tickets?pageSize=25&${filter}`)).body.total;
  const preview = (await api(server.url, lead, 'POST', '/api/tickets/bulk', { filter, except: [], action: 'addTag', tagId: tag.id, preview: true })).body;
  assert.equal(preview.wouldChange, total, 'the preview count equals the list total');
  assert.equal((await api(server.url, lead, 'GET', `/api/tickets?pageSize=25&tag=${tag.id}`)).body.total, 0, 'the preview wrote nothing');
  const done = (await api(server.url, lead, 'POST', '/api/tickets/bulk', { filter, except: [], action: 'addTag', tagId: tag.id })).body;
  assert.equal(done.changed.length, total);
  assert.equal((await api(server.url, lead, 'GET', `/api/tickets?pageSize=25&tag=${tag.id}`)).body.total, total, 'the API count after equals the preview');
  const macros = (await api(server.url, lead, 'GET', '/api/macros')).body.items.filter(m => !m.internal);
  const three = (await api(server.url, lead, 'GET', '/api/tickets?pageSize=3&status=open&sort=id&dir=asc')).body.items.map(t => t.id);
  const replies = (await api(server.url, lead, 'POST', '/api/tickets/bulk', { ids: three, action: 'macro', macroId: macros[0].id, preview: true })).body;
  assert.equal(replies.wouldSendReplies, replies.wouldChange, 'every changed ticket gets a reply');
});

// Clicks through the bulk UI as a person does: pick rows, open the bulk menu, change them, read the
// result dialog, press Undo on the toast. A tag marks the rows so that the list shows exactly them.
async function markedRows(lead, tagName, count, extra = '') {
  const tag = (await api(server.url, lead, 'POST', '/api/tags', { name: tagName, color: 'info' })).body;
  const ids = (await api(server.url, lead, 'GET', `/api/tickets?pageSize=${count}&status=open&sort=id&dir=desc${extra}`)).body.items.map(t => t.id);
  assert.equal(ids.length, count, 'enough open tickets');
  const marked = await api(server.url, lead, 'POST', '/api/tickets/bulk', { ids, action: 'addTag', tagId: tag.id });
  assert.equal(marked.body.changed.length, count, JSON.stringify(marked.body));
  return { tag, ids };
}

// The menu opens with a short animation: click its item when it has stopped moving.
async function menuItem(text) {
  await page.wait(`Array.from(document.querySelectorAll('[role=menuitem]')).some(e => e.textContent.trim() === ${JSON.stringify(text)})`, `the menu item ${text}`);
  await new Promise(r => setTimeout(r, 400));
  await page.click('[role=menuitem]', text);
}

async function selectRows(count) {
  for (let i = 1; i <= count; i++) await page.click(`tbody tr:nth-child(${i}) input[type=checkbox]`);
  await page.wait(`document.body.innerText.includes("${count} selected")`, `${count} rows selected`);
}

test('J9b Bulk UI: select rows, bulk menu, result dialog, Undo; a macro asks for the typed count first', { timeout: 150000 }, async () => {
  const lead = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const { tag, ids } = await markedRows(lead, 'j9b-undo', 2);
  await api(server.url, lead, 'POST', '/api/tickets/bulk', { ids, action: 'priority', priority: 'normal' });
  const priorities = async () => (await api(server.url, lead, 'GET', `/api/tickets?pageSize=25&tag=${tag.id}`)).body.items.map(t => t.priority);
  assert.deepEqual(await priorities(), ['normal', 'normal']);
  await asLead();
  await open('/tickets?rule=' + encodeURIComponent(ruleOf('tag', String(tag.id))));
  await page.wait('document.querySelectorAll("tbody tr").length === 2', 'the two marked rows');
  await selectRows(2);
  await page.click('#bulk-menu-trigger');
  await menuItem('Set priority: Urgent');
  // Two tickets and no replies: no typed count, the result dialog opens.
  await page.wait('!!document.querySelector("#bulk-result-summary")', 'the result dialog');
  assert.ok(await page.evaluate('document.querySelector("#bulk-result-summary").textContent.includes("2 changed, 0 skipped")'), 'the dialog counts the change');
  assert.deepEqual(await priorities(), ['urgent', 'urgent']);
  await page.click('#bulk-result-close');
  await page.wait('!document.querySelector("#bulk-result-summary")', 'the dialog to close');
  // The Undo toast stays 30 seconds; pressing it puts the priorities back.
  await page.click('button', 'Undo');
  const deadline = Date.now() + 15000;
  while (Date.now() < deadline && (await priorities()).join() !== 'normal,normal') await new Promise(r => setTimeout(r, 200));
  assert.deepEqual(await priorities(), ['normal', 'normal'], 'Undo restored the priorities');

  // A macro sends replies: preview, then the typed count in the ConfirmDialog, then the result dialog.
  const macro = (await api(server.url, lead, 'GET', '/api/macros')).body.items.find(m => !m.internal);
  const marked = await markedRows(lead, 'j9b-macro', 3, '');
  const preview = (await api(server.url, lead, 'POST', '/api/tickets/bulk', { ids: marked.ids, action: 'macro', macroId: macro.id, preview: true })).body;
  assert.ok(preview.wouldChange >= 1 && preview.wouldSendReplies === preview.wouldChange, JSON.stringify(preview));
  await open('/tickets?rule=' + encodeURIComponent(ruleOf('tag', String(marked.tag.id))));
  await page.wait('document.querySelectorAll("tbody tr").length === 3', 'the three marked rows');
  await selectRows(3);
  await page.click('#bulk-menu-trigger');
  await menuItem(macro.name);
  await page.wait('!!document.querySelector("[role=alertdialog], [role=dialog]") && document.body.innerText.includes("Apply the bulk action?")', 'the confirm dialog');
  assert.equal((await api(server.url, lead, 'GET', `/api/tickets/${marked.ids[0]}`)).body.messages.filter(m => m.macroId === macro.id).length, 0, 'nothing was sent before the confirmation');
  const applyDisabled = () => page.evaluate('(() => { const b = Array.from(document.querySelectorAll("button")).find(x => x.textContent.trim() === "Apply"); return !b || b.disabled || b.getAttribute("aria-disabled") === "true"; })()');
  assert.ok(await applyDisabled(), 'Apply waits for the typed count');
  await page.text('[role=alertdialog] input, [role=dialog] input', String(preview.wouldChange));
  assert.ok(!(await applyDisabled()), 'Apply is enabled by the right count');
  await page.click('[role=alertdialog] button, [role=dialog] button', 'Apply');
  await page.wait('!!document.querySelector("#bulk-result-summary")', 'the result dialog after the macro');
  assert.ok(await page.evaluate(`document.querySelector("#bulk-result-summary").textContent.includes("${preview.wouldChange} changed")`), 'the dialog counts the macro');
  assert.deepEqual(await checkPage(page), []);
});

test('J8b Saved view: a view saved with a hidden column draws without it when it is opened again', { timeout: 120000 }, async () => {
  await asLead();
  await open('/tickets?search=');
  await page.wait('document.querySelectorAll("tbody tr").length >= 1', 'ticket rows');
  const headers = () => page.evaluate('Array.from(document.querySelectorAll("thead th")).map(h => h.textContent.trim())');
  assert.ok((await headers()).some(h => h.startsWith('Priority')), 'Priority is a default column');
  await page.click('#tickets-trigger-columns');
  await page.wait('Array.from(document.querySelectorAll("label")).some(x => x.textContent.trim() === "Priority")', 'the column choices');
  await page.evaluate('(() => { const l = Array.from(document.querySelectorAll("label")).find(x => x.textContent.trim() === "Priority"); (l.control || document.getElementById(l.htmlFor)).click(); })()');
  await page.click('button', 'Done');
  await page.wait('!Array.from(document.querySelectorAll("thead th")).some(h => h.textContent.trim().startsWith("Priority"))', 'Priority hidden');
  await page.click('#tickets-views-trigger');
  await page.click('button', 'Save current view ...');
  await fill(page, 'Name', 'J8b columns');
  await page.click('[role=dialog] button', 'Save');
  await page.wait('document.body.innerText.includes("J8b columns")', 'the view saved and active');
  // Another visit: the plain list shows the column again, the saved view hides it.
  await open('/tickets?search=');
  await page.wait('document.querySelectorAll("tbody tr").length >= 1', 'rows');
  await open('/tickets?view=' + encodeURIComponent('J8b columns'));
  await page.wait('document.querySelectorAll("tbody tr").length >= 1 && document.body.innerText.includes("J8b columns")', 'the view opened');
  const opened = await headers();
  assert.ok(!opened.some(h => h.startsWith('Priority')), `the view hides Priority: ${opened}`);
  assert.ok(opened.some(h => h.startsWith('Subject')), 'the other columns are there');
});

// ---- S14: conversation and composer ----

// Opens a ticket as the lead and waits for its reply box.
async function openTicket(id) {
  await asLead();
  await open(`/tickets/${id}`);
  await page.wait(`document.querySelector("h1")?.textContent.includes("#${id}")`, 'the ticket heading');
  await page.wait(`!!document.querySelector(${JSON.stringify(SEND)})`, 'the reply box');
}

async function ticketBySubject(cookie, subject) {
  const found = (await api(server.url, cookie, 'GET', `/api/tickets?pageSize=5&q=${encodeURIComponent(subject)}`)).body.items.find(t => t.subject === subject);
  assert.ok(found, `the fixture ${subject}`);
  return found;
}

test('C7 One write: two fast presses on Send, and Ctrl+Enter twice, each store one message', { timeout: 90000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const ticket = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=1&status=open')).body.items[0];
  await openTicket(ticket.id);
  const first = `C7 click ${Date.now()}`;
  await fill(page, 'Message', first);
  await page.evaluate(`(() => { const b = document.querySelector(${JSON.stringify(SEND)}); b.click(); b.click(); })()`);
  await page.wait(`document.querySelector("#conversation").innerText.includes(${JSON.stringify(first)})`, 'the message in the conversation');
  const second = `C7 keys ${Date.now()}`;
  await fill(page, 'Message', second);
  await page.key('Enter', 2);
  await page.key('Enter', 2);
  await page.wait(`document.querySelector("#conversation").innerText.includes(${JSON.stringify(second)})`, 'the second message');
  const detail = (await api(server.url, cookie, 'GET', `/api/tickets/${ticket.id}`)).body;
  assert.equal(detail.messages.filter(m => m.body === first).length, 1, 'two clicks store one message');
  assert.equal(detail.messages.filter(m => m.body === second).length, 1, 'Ctrl+Enter twice stores one message');
  assert.equal(await page.evaluate('document.getElementById("reply-body").value'), '', 'the reply box is empty after sending');
  assert.deepEqual(problems(page, PROBE_401), []);
});

test('J3 Macro: a long first message is cut with Show more; m picks "Refund issued" with the first name, Send applies its status and tag', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  // Read only: the 40-line customer mail of the webhook fixture is cut, the short messages are not.
  const webhook = await ticketBySubject(cookie, 'Webhook signature check fails after key rotation');
  const firstMessage = (await api(server.url, cookie, 'GET', `/api/tickets/${webhook.id}`)).body.messages[0];
  await openTicket(webhook.id);
  const toggle = `message-${firstMessage.id}-body-toggle`;
  await page.wait(`document.getElementById(${JSON.stringify(toggle)})?.textContent.includes("Show more")`, 'the Show more button');
  assert.equal(await page.evaluate('document.querySelectorAll("[id$=-body-toggle]").length'), 1, 'only the long message has a button');
  const cut = `(() => { const c = document.getElementById(${JSON.stringify(`message-${firstMessage.id}-body`)}); return c.scrollHeight > c.clientHeight + 2; })()`;
  assert.ok(await page.evaluate(cut), 'the message is cut');
  await page.click('#' + toggle);
  await page.wait(`document.getElementById(${JSON.stringify(toggle)})?.textContent.includes("Show less")`, 'the Show less button');
  assert.ok(!(await page.evaluate(cut)), 'the whole message, its last line included, is shown');
  assert.deepEqual(await checkPage(page, KNOWN), []);

  // The macro on an open ticket that has a contact reason (solving needs one).
  const list = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=50&status=open')).body.items;
  const ticket = list.find(t => t.topicId !== null && t.id !== webhook.id);
  assert.ok(ticket, 'an open ticket with a contact reason');
  const detail = (await api(server.url, cookie, 'GET', `/api/tickets/${ticket.id}`)).body;
  const firstName = detail.customer.name.split(' ')[0];
  const greeting = detail.customer.language === 'nb' ? 'Hei' : 'Hi'; // the macro answers in the customer's language (S28)
  await openTicket(ticket.id);
  await page.evaluate('document.activeElement && document.activeElement.blur()');
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'm', text: 'm', windowsVirtualKeyCode: 77 });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'm', windowsVirtualKeyCode: 77 });
  await page.wait("Array.from(document.querySelectorAll('[role=menuitem]')).some(e => e.textContent.trim() === 'Refund issued')", 'the macro picker');
  // The picker opens with the focus in it (also when it is below the fold): type to jump to the macro, Enter picks it.
  await page.wait("document.activeElement?.id === 'macro-menu-popup'", 'the focus in the picker');
  for (const ch of 'Ref') {
    await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: ch, text: ch });
    await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: ch });
  }
  await page.wait("document.getElementById(document.activeElement.getAttribute('aria-activedescendant') || 'none')?.textContent.trim() === 'Refund issued'", 'Refund issued highlighted');
  await page.key('Enter');
  await page.wait(`document.getElementById("reply-body").value.startsWith(${JSON.stringify(`${greeting} ${firstName},`)})`, 'the reply with the first name');
  assert.ok(await page.evaluate('document.body.innerText.includes("Macro: Refund issued")'), 'the reply box names the macro');
  await page.click(SEND);
  await page.wait('document.getElementById("reply-body").value === ""', 'the reply to be sent');
  const after = (await api(server.url, cookie, 'GET', `/api/tickets/${ticket.id}`)).body;
  assert.equal(after.ticket.status, 'solved', 'the macro solves');
  assert.ok(after.ticket.tags.some(t => t.name === 'refund'), 'the macro adds its tag');
  const last = after.messages[after.messages.length - 1];
  assert.equal(last.via, 'macro');
  assert.ok(last.body.startsWith(`${greeting} ${firstName},`), 'the stored reply has the first name');
  assert.deepEqual(problems(page, PROBE_401), []);
});

test('J7 Internal note: a note is drawn as internal and does not count as the reply', { timeout: 90000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const created = await api(server.url, cookie, 'POST', '/api/tickets', { subject: `J7 ${Date.now()}`, body: 'The invoice is wrong.', priority: 'normal', channel: 'email', customerId: 5, queueId: 1 });
  assert.equal(created.status, 201);
  const id = created.body.ticket.id;
  await openTicket(id);
  const note = `J7 note ${Date.now()}`;
  await press('Internal note');
  await fill(page, 'Message', note);
  await page.click(SEND);
  await page.wait(`Array.from(document.querySelectorAll("#conversation section, #conversation article, #conversation [id^=message-]")).some(c => c.innerText.includes(${JSON.stringify(note)}))`, 'the note in the conversation');
  const card = `Array.from(document.querySelectorAll("#conversation *")).filter(e => e.innerText && e.innerText.includes(${JSON.stringify(note)}) && e.innerText.includes("Internal note")).length > 0`;
  assert.ok(await page.evaluate(card), 'the note carries the Internal note badge');
  const detail = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body;
  assert.equal(detail.messages.find(m => m.body === note)?.internal, true);
  assert.equal(detail.ticket.firstRespondedAt, null, 'a note is no first response');
  assert.equal(detail.ticket.awaiting, 'agent', 'the customer still waits');
  assert.deepEqual(problems(page, PROBE_401), []);
});

test('J20 Draft: a typed reply is saved as a draft and is there again after a reload', { timeout: 90000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const ticket = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=2&status=open')).body.items[1];
  await openTicket(ticket.id);
  const text = `J20 draft ${Date.now()}`;
  await fill(page, 'Message', text);
  await page.wait('/Draft saved \\d/.test(document.body.innerText)', 'Draft saved with its time');
  await open(`/tickets/${ticket.id}`);
  await page.wait(`document.getElementById("reply-body")?.value === ${JSON.stringify(text)}`, 'the draft in the reply box after the reload');
  assert.ok(await page.evaluate('/Draft saved \\d/.test(document.body.innerText)'), 'the time of the draft is shown');
  const detail = (await api(server.url, cookie, 'GET', `/api/tickets/${ticket.id}`)).body;
  assert.equal(detail.draft?.body, text, 'the server keeps the draft for the lead');
  assert.deepEqual(problems(page, PROBE_401), []);
});

test('K2 Long thread: the 210-message ticket opens with 50 messages and loads the earlier ones', { timeout: 90000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const ticket = await ticketBySubject(cookie, 'Kassesystem: recurring sync failure');
  await openTicket(ticket.id);
  const cards = 'document.querySelectorAll("#conversation h3").length';
  await page.wait('document.getElementById("show-earlier")?.textContent.includes("Show 160 earlier messages")', 'the earlier-messages button');
  assert.equal(await page.evaluate(cards), 50, '50 messages first');
  await page.click('#show-earlier');
  await page.wait('document.getElementById("show-earlier")?.textContent.includes("Show 110 earlier messages")', 'the next 50');
  assert.equal(await page.evaluate(cards), 100);
  assert.deepEqual(await checkPage(page, KNOWN), []);
  assert.deepEqual(problems(page, PROBE_401), []);
});

// ---- S16: collision ----

// The refused reply of the review state is a 409 on purpose.
const PROBE_409 = /status of 409.*\/messages/;

// A fresh ticket for the lead, opened in the page.
async function freshTicket(label) {
  const cookie = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const created = await api(server.url, cookie, 'POST', '/api/tickets', { subject: `${label} ${Date.now()}`, body: 'The export fails.', priority: 'normal', channel: 'email', customerId: 5, queueId: 1 });
  assert.equal(created.status, 201);
  return { cookie, id: created.body.ticket.id };
}

// Waits (in Node, on the API) until the ticket has this many messages.
async function messagesOn(cookie, id, count) {
  for (let i = 0; i < 50; i++) {
    if ((await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.messages.length === count) return;
    await new Promise(r => setTimeout(r, 200));
  }
  assert.fail(`the ticket never had ${count} messages`);
}

test('J5 Collision notice: the demo menu puts Jonas on the ticket and the banner names him', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const { id } = await freshTicket("J5");
  await openTicket(id);
  assert.equal(await page.evaluate('!!document.getElementById("collision-banner")'), false, 'nobody else is here');
  await press('Demo');
  await menuItem('Simulate Jonas Moen replying here');
  await page.wait('document.getElementById("collision-banner")?.innerText.includes("Jonas Moen is replying")', 'the banner naming Jonas');
  assert.equal(await page.evaluate('document.getElementById("collision-banner").getAttribute("role")'), 'status', 'a polite live region');
  assert.ok(await page.evaluate('!!document.querySelector("#collision-banner [aria-label*=avatar], #collision-banner [role=img]")'), 'avatars are drawn');
  assert.deepEqual(problems(page, PROBE_409), []);
});

test('J6 New activity: a customer reply while a draft is open makes Send show the review state, the draft stays, Send anyway stores it', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const { cookie, id } = await freshTicket('J6');
  await openTicket(id);
  const text = `J6 answer ${Date.now()}`;
  await fill(page, 'Message', text);
  await page.wait('/Draft saved \\d/.test(document.body.innerText)', 'the draft is saved');
  await press('Demo');
  await menuItem('Simulate customer reply');
  await messagesOn(cookie, id, 2);
  await page.click(SEND);
  await page.wait('!!document.getElementById("activity-review")', 'the review state');
  assert.ok(await page.evaluate('document.getElementById("activity-review").innerText.includes("Thanks, but I still see the same problem")'), 'it shows what the customer wrote');
  assert.equal(await page.evaluate('document.getElementById("reply-body").value'), text, 'the draft is kept');
  let detail = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body;
  assert.equal(detail.messages.length, 2, 'nothing was stored');
  await page.click('#send-anyway');
  await page.wait('!document.getElementById("activity-review") && document.getElementById("reply-body").value === ""', 'the review state gone and the box empty');
  detail = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body;
  assert.equal(detail.messages.filter(m => m.body === text).length, 1, 'Send anyway stores the reply once');
  assert.deepEqual(problems(page, PROBE_409), []);
});

test('J6b Review: Review shows the new messages in the conversation and the next Send goes through', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const { cookie, id } = await freshTicket('J6b');
  await openTicket(id);
  const text = `J6b answer ${Date.now()}`;
  await fill(page, 'Message', text);
  await press('Demo');
  await menuItem('Simulate customer reply');
  await messagesOn(cookie, id, 2);
  await page.click(SEND);
  await page.wait('!!document.getElementById("review-activity")', 'the review state');
  await page.click('#review-activity');
  await page.wait('!document.getElementById("activity-review") && document.querySelector("#conversation").innerText.includes("Thanks, but I still see")', 'the new message in the conversation');
  assert.equal(await page.evaluate('document.getElementById("reply-body").value'), text, 'the draft is kept');
  await page.click(SEND);
  await page.wait('document.getElementById("reply-body").value === ""', 'the reply sent');
  const detail = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body;
  assert.equal(detail.messages.filter(m => m.body === text).length, 1);
  assert.deepEqual(problems(page, PROBE_409), []);
});

// ---- S15: properties, history, related ----

// Chooses an option of a Select by the label of its field (the popup is a listbox of options).
async function choose(fieldLabel, optionText) {
  // The selects of the properties come in this order; the status machine has none.
  const index = { Priority: 0, Queue: 1, Assignee: 2 }[fieldLabel];
  await page.evaluate(`document.querySelectorAll('#ticket-properties [role=combobox]')[${index}].click()`);
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(e => e.textContent.trim().startsWith(${JSON.stringify(optionText)}))`, `the option ${optionText}`);
  await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).find(e => e.textContent.trim().startsWith(${JSON.stringify(optionText)})).click()`);
}

test('J19 Non-member: Eirin opens a Technical ticket: Reply is disabled with the reason and the API answers 403', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const lead = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const ticket = (await api(server.url, lead, 'GET', '/api/tickets?pageSize=1&queue=2&status=open')).body.items[0];
  assert.ok(ticket, 'a Technical ticket exists');
  const eirin = await sessionCookie(server.url, 'editor@helpdesk.test', 'helpdesk-editor-1');
  const refused = await api(server.url, eirin, 'PUT', `/api/tickets/${ticket.id}`, { subject: ticket.subject, status: ticket.status, priority: 'low', queueId: ticket.queueId, assigneeId: null, tags: [], version: ticket.version });
  assert.equal(refused.status, 403, 'the write is refused');
  await signInAt(`/tickets/${ticket.id}`, { email: 'editor@helpdesk.test', password: 'helpdesk-editor-1' }, `#${ticket.id}`);
  await page.wait('!!document.querySelector("#ticket-blocked")', 'the reason on the properties');
  assert.ok(await page.evaluate('document.querySelector("#ticket-blocked").innerText.includes("not a member of Technical")'), 'the reason names the queue');
  assert.ok(await page.evaluate('(() => { const b = document.querySelector("#composer button[id^=send-reply]"); return !b || b.disabled || b.getAttribute("aria-disabled") === "true"; })()'), 'Reply is disabled');
  assert.deepEqual(problems(page, PROBE_401), []);
  await endSession(); // the next case signs the lead in
});

test('P1 Properties: a priority change saves at once, moves the SLA due time, and Undo restores it in the API', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const { cookie, id } = await freshTicket('P1');
  const before = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.ticket;
  await openTicket(id);
  await page.wait('!!document.querySelector("#ticket-properties [role=combobox]")', 'the property selects');
  await choose('Priority', 'Urgent');
  await page.wait(`Array.from(document.querySelectorAll('[role=status],[role=alert],button')).some(e => e.textContent.trim() === 'Undo')`, 'the Undo toast');
  let now = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.ticket;
  assert.equal(now.priority, 'urgent', 'the API has the new priority');
  assert.notEqual(now.sla.dueAt, before.sla.dueAt, 'the SLA due time moved');
  await page.evaluate(`Array.from(document.querySelectorAll('button')).find(e => e.textContent.trim() === 'Undo').click()`);
  for (let i = 0; i < 50 && now.priority !== before.priority; i++) {
    await new Promise(r => setTimeout(r, 200));
    now = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.ticket;
  }
  assert.equal(now.priority, before.priority, 'Undo restores the old priority');
  assert.deepEqual(problems(page, PROBE_401), []);
});

test('P2 Conflict: a change made through the API shows the alert with both choices; Keep my change saves mine', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const { cookie, id } = await freshTicket('P2');
  await openTicket(id);
  await page.wait('!!document.querySelector("#ticket-properties [role=combobox]")', 'the property selects');
  const t = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.ticket;
  const theirs = await api(server.url, cookie, 'PUT', `/api/tickets/${id}`, { subject: t.subject, status: 'open', priority: 'low', queueId: t.queueId, assigneeId: null, tags: [], version: t.version });
  assert.equal(theirs.status, 200);
  await choose('Priority', 'High');
  await page.wait('!!document.querySelector("#ticket-conflict") && !!document.querySelector("#conflict-keep") && !!document.querySelector("#conflict-theirs")', 'the conflict alert with both choices');
  await page.click('#conflict-keep');
  await page.wait('!document.querySelector("#ticket-conflict")', 'the alert gone');
  let now = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.ticket;
  for (let i = 0; i < 50 && now.priority !== 'high'; i++) {
    await new Promise(r => setTimeout(r, 200));
    now = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.ticket;
  }
  assert.equal(now.priority, 'high', 'my change was saved on the new version');
  assert.deepEqual(problems(page, /status of 409.*\/api\/tickets\/\d+|status of 401/), []);
});

// ---- S17: the customer form and the new ticket form ----

// Opens the select labelled `label` and clicks the option that starts with `text`.
async function pick(label, text) {
  await page.evaluate(`(() => { const l = Array.from(document.querySelectorAll('label')).find(x => x.textContent.trim().startsWith(${JSON.stringify(label)})); const c = l.control || document.getElementById(l.htmlFor); c.click(); })()`);
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(e => e.textContent.trim().startsWith(${JSON.stringify(text)}))`, `the option ${text} of ${label}`);
  await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).find(e => e.textContent.trim().startsWith(${JSON.stringify(text)})).click()`);
}

async function adminCookie() {
  return sessionCookie(server.url, ADMIN.email, ADMIN.password);
}

test('C5 Create customer: empty form shows messages, a duplicate email lands on its field, success is in the list and the API', { timeout: 90000 }, async () => {
  page.errors.length = 0;
  const cookie = await adminCookie();
  const before = (await api(server.url, cookie, 'GET', '/api/customers?pageSize=1')).body;
  const existing = before.items[0];
  await signInAt('/customers/new', ADMIN, 'New customer');
  await page.wait('!!document.querySelector("#customer-submit")', 'the form');
  await page.click('#customer-submit');
  await page.wait('document.querySelectorAll("#customer-form [aria-invalid=true]").length >= 2', 'field messages after an empty submit');
  await fill(page, 'Name', 'C5 Nordlys AS');
  await fill(page, 'Email', existing.email);
  await pick('Organisation', '');
  await page.click('#customer-submit');
  await page.wait('document.body.innerText.includes("Another customer has this email address.")', 'the duplicate message on the email field');
  assert.equal(await page.evaluate('location.pathname'), '/customers/new', 'still on the form');
  await fill(page, 'Email', 'c5.nordlys@example.test');
  await page.click('#customer-submit');
  await page.wait('/^\\/customers\\/\\d+$/.test(location.pathname)', 'the customer page after saving');
  const after = (await api(server.url, cookie, 'GET', '/api/customers?pageSize=1')).body;
  assert.equal(after.total, before.total + 1, 'the API holds one more customer');
  const found = (await api(server.url, cookie, 'GET', '/api/customers?q=c5.nordlys')).body;
  assert.equal(found.total, 1);
  assert.deepEqual(problems(page, /status of (422|401)/), []);
});

test('C6 Conflict: another save changes the name; the 409 view shows both, choosing mine saves the merge', { timeout: 90000 }, async () => {
  page.errors.length = 0;
  const cookie = await adminCookie();
  const made = (await api(server.url, cookie, 'POST', '/api/customers', { name: 'C6 Conflict Co', email: 'c6.conflict@example.test', phone: '', orgId: 1, language: 'en', notes: '', blocked: false })).body;
  await signInAt(`/customers/${made.id}/edit`, ADMIN, 'Edit customer');
  await page.wait('document.getElementById("customer-submit") && document.querySelector("#customer-form input").value.includes("C6 Conflict")', 'the loaded customer');
  const theirs = await api(server.url, cookie, 'PUT', `/api/customers/${made.id}`, { name: 'C6 Theirs', email: made.email, phone: '', orgId: 1, language: 'en', notes: '', blocked: false, version: made.version });
  assert.equal(theirs.status, 200);
  await fill(page, 'Name', 'C6 Mine');
  await page.click('#customer-submit');
  await page.wait('!!document.querySelector("#customer-conflict")', 'the conflict view');
  const text = await page.evaluate('document.querySelector("#customer-conflict").innerText');
  assert.ok(text.includes('C6 Mine') && text.includes('C6 Theirs'), 'both versions are shown: ' + text);
  await page.evaluate(`Array.from(document.querySelectorAll('#customer-conflict input[type=radio]')).find(r => r.closest('label')?.innerText.includes('C6 Mine')).click()`);
  await page.wait('Array.from(document.querySelectorAll("#customer-conflict button")).some(b => !b.disabled && /apply/i.test(b.innerText))', 'Apply enabled');
  await page.evaluate(`Array.from(document.querySelectorAll('#customer-conflict button')).find(b => /apply/i.test(b.innerText)).click()`);
  await page.wait('/^\\/customers\\/\\d+$/.test(location.pathname)', 'saved with the merged value');
  const now = (await api(server.url, cookie, 'GET', `/api/customers/${made.id}`)).body;
  assert.equal(now.name, 'C6 Mine');
  assert.equal(now.version, made.version + 2);
  assert.deepEqual(problems(page, /status of (409|401)/), []);
});

test('C13 Session ended: a dirty customer form is still there after signing in again', { timeout: 90000 }, async () => {
  page.errors.length = 0;
  const cookie = await adminCookie();
  const made = (await api(server.url, cookie, 'POST', '/api/customers', { name: 'C13 Draft Co', email: 'c13.draft@example.test', phone: '', orgId: 1, language: 'en', notes: '', blocked: false })).body;
  await signInAt(`/customers/${made.id}/edit`, ADMIN, 'Edit customer');
  await page.wait('document.getElementById("customer-submit") && document.querySelector("#customer-form input").value.includes("C13")', 'the loaded customer');
  await fill(page, 'Notes', 'C13 a draft note');
  await page.evaluate(`fetch('/api/session', { method: 'DELETE', headers: { 'Idempotency-Key': 'c13-' + Math.random() } }).then(r => r.status)`);
  await page.click('#customer-submit');
  await page.wait('document.querySelector("#sign-in-submit")', 'sign-in after the lost session');
  assert.ok(await page.evaluate('document.body.innerText.includes("You are signed out")'), 'the page says why');
  await fillSignIn(ADMIN);
  await page.click('#sign-in-submit');
  await page.wait('document.querySelector("#customer-form")', 'the form again');
  assert.equal(await page.evaluate('location.pathname'), `/customers/${made.id}/edit`);
  assert.equal(await page.evaluate(`Array.from(document.querySelectorAll('#customer-form textarea')).map(t => t.value).join('')`), 'C13 a draft note', 'the draft is kept');
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('F3 New ticket: phone shows "met at creation", a dirty form asks before leaving, New customer fills the requester, Create and open another keeps the form', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const cookie = await adminCookie();
  await signInAt('/tickets/new', ADMIN, 'New ticket');
  await page.wait('!!document.querySelector("#new-ticket-form")', 'the form');
  await fill(page, 'Subject', 'F3 phone call');
  await pick('Customer', '');
  await pick('Queue', '');
  await pick('Priority', 'High');
  await pick('Channel', 'Email');
  await page.wait('!!document.querySelector("#sla-preview-body")', 'the SLA preview');
  assert.ok(!(await page.evaluate('document.querySelector("#sla-preview").innerText')).includes('met at creation'));
  await pick('Channel', 'Phone');
  await page.wait('document.querySelector("#sla-preview").innerText.includes("First response: met at creation")', 'met at creation for phone');
  // Leaving a dirty form asks first.
  await page.evaluate(`Array.from(document.querySelectorAll('nav a')).find(a => a.getAttribute('href') === '/customers').click()`);
  await page.wait('!!document.querySelector("[role=dialog]") && document.body.innerText.includes("Leave without saving")', 'the question');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=dialog] button')).find(b => b.innerText.trim() === 'Stay').click()`);
  await page.wait('!document.querySelector("[role=dialog]")', 'the dialog closed');
  assert.equal(await page.evaluate('location.pathname'), '/tickets/new', 'Stay keeps the form');
  // The New customer dialog fills the requester.
  await page.click('#new-ticket-customer-add');
  await page.wait('!!document.querySelector("[role=dialog] #customer-form")', 'the customer dialog');
  await fill(page, 'Name', 'F3 Dialog Customer');
  await fill(page, 'Email', 'f3.dialog@example.test');
  await pick('Organisation', '');
  await page.click('#customer-submit');
  await page.wait('!document.querySelector("[role=dialog]")', 'the dialog closed after saving');
  assert.equal((await api(server.url, cookie, 'GET', '/api/customers?q=f3.dialog')).body.total, 1, 'the customer exists');
  assert.ok(await page.evaluate('document.body.innerText.includes("F3 Dialog Customer")'), 'the requester is the new customer');
  await fill(page, 'Description', 'F3 the description');
  const before = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=1')).body.total;
  await page.click('#new-ticket-another');
  await page.wait('document.body.innerText.includes("created.") && location.pathname === "/tickets/new"', 'created, still on the form');
  assert.equal((await api(server.url, cookie, 'GET', '/api/tickets?pageSize=1')).body.total, before + 1);
  assert.equal(await page.evaluate('document.querySelector("#new-ticket-form input").value'), '', 'an empty form');
  // Now clean: leaving asks nothing.
  await page.evaluate(`Array.from(document.querySelectorAll('nav a')).find(a => a.getAttribute('href') === '/customers').click()`);
  await page.wait('location.pathname === "/customers"', 'the list without a question');
  assert.deepEqual(problems(page, PROBE_401), []);
});
