// Browser cases for Ledger (COMMON 4.3): C1 sign in, C3 route sweep, C4 list, and the
// not-found address. One server and one browser for the file. Routes are paths
// (`/journal`); set LEDGER_HASH=1 to drive the old fragment routes (`/#/journal`).
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, byRole, checkPage, click, fill, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const HASH = process.env.LEDGER_HASH === '1';
const route = path => (HASH ? '/#' + path : path);
const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };
const KARI = { email: 'kari.controller@ledger.example', password: 'ledger-controller-1' };

let app;
let page;
let cookie;

before(async () => {
  app = await startApp({ name: 'ledger' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  cookie = await sessionCookie(app.url, KARI);
});

after(async () => {
  await page?.close();
  await app?.close();
});

// Waits until the page shows a heading and no loading skeleton or error alert is left.
async function settled(heading) {
  await page.wait(`document.querySelector('h1') && ${heading ? `document.querySelector('h1').textContent.trim() === ${JSON.stringify(heading)}` : 'true'}`, `heading ${heading || ''}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]') && !document.body.innerText.includes('Loading')`, 'loading to end');
  await frames(page);
}

// `page.navigate` waits for the exact address, but a list writes its query back
// (`/journal` becomes `/journal?size=25`), so the case waits for the path instead.
async function visit(path) {
  const pathname = new URL(app.url + path).pathname;
  await page.send('Page.navigate', { url: app.url + route(path) });
  await page.wait(`location.pathname === ${JSON.stringify(HASH ? '/' : pathname)} && document.readyState === 'complete'`, `the address ${path}`);
  await page.wait(`document.querySelector('h1')`, `a heading at ${path}`);
}

test('C1 sign in: a wrong password stays on the form, the right one opens the app', { timeout: 180000 }, async () => {
  await page.navigate(app.url + route('/'));
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await fill(page, 'Email', ANNA.email);
  await fill(page, 'Password', 'not-the-password');
  await page.key('Enter');
  await page.wait(`document.body.innerText.includes('Could not sign in')`, 'a failure message');
  assert.equal(await page.evaluate(`document.querySelector('input[type=email]').value`), ANNA.email, 'the email is kept');
  assert.ok(await page.evaluate(`!!document.querySelector('#sign-in')`), 'still on the sign-in form');
  await fill(page, 'Password', ANNA.password);
  await page.key('Enter');
  await page.wait(`document.body.innerText.includes('Anna Berg') && !document.querySelector('#sign-in')`, 'the shell with the person\'s name');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

// The eight active demo users of the seed (README); Rolf Moen is inactive and is refused.
const DEMO = [
  ['anna.accountant@ledger.example', 'ledger-accountant-1', 'Anna Berg'],
  ['ola.accountant@ledger.example', 'ledger-accountant-2', 'Ola Nilsen'],
  ['kari.controller@ledger.example', 'ledger-controller-1', 'Kari Hansen'],
  ['jonas.controller@ledger.example', 'ledger-controller-2', 'Jonas Lie'],
  ['ingrid.admin@ledger.example', 'ledger-admin-1', 'Ingrid Solheim'],
  ['henrik.admin@ledger.example', 'ledger-admin-2', 'Henrik Aas'],
  ['sara.sales@ledger.example', 'ledger-sales-1', 'Sara Dahl'],
  ['vera.auditor@ledger.example', 'ledger-auditor-1', 'Vera Lund'],
];

test('C1 for all eight active demo users: each signs in to the shell with a heading and no error', { timeout: 60000 * 6 }, async () => {
  const bad = [];
  for (const [email, password, name] of DEMO) {
    await page.send('Network.clearBrowserCookies');
    await page.navigate(app.url + route('/'));
    await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
    await fill(page, 'Email', email);
    await fill(page, 'Password', password);
    await page.key('Enter');
    await page.wait(`document.body.innerText.includes(${JSON.stringify(name)}) && !document.querySelector('#sign-in') && !!document.querySelector('h1')`, `the shell for ${name}`);
    await page.wait(`!document.querySelector('[aria-busy="true"]') && !document.body.innerText.includes('Loading')`, `the first page for ${name}`);
    if (/Something went wrong|could not be loaded|Decode/i.test(await page.evaluate('document.body.innerText'))) bad.push(`${name}: an error state is shown`);
  }
  assert.deepEqual(bad, []);
  assert.deepEqual(problems(page, /401|403|Failed to load resource/), []);
});

test('Switch demo user: the user menu signs in as another demo user without a password', { timeout: 180000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, ANNA);
  await page.wait(`document.body.innerText.includes('Anna Berg') && !document.querySelector('#sign-in')`, 'the shell for Anna');
  const menuButton = `document.querySelector('button[aria-haspopup][aria-label="Settings"]')`;
  await page.wait(`!!${menuButton}`, 'the user menu button');
  await page.evaluate(`${menuButton}.click()`);
  await click(page, 'menuitem', 'Switch demo user');
  // The demo users are radio items (the signed-in one is checked).
  await page.wait(`!!${byRole('menuitemradio', 'Ola Nilsen')}`, 'the demo users in the submenu');
  assert.ok(await page.evaluate(`!!${byRole('menuitemradio', 'Anna Berg')}?.matches('[aria-checked="true"]')`), 'Anna is the checked item');
  await click(page, 'menuitemradio', 'Ola Nilsen');
  await page.wait(`document.body.innerText.includes('Ola Nilsen') && !document.body.innerText.includes('Anna Berg')`, 'the shell for Ola');
  const session = await page.evaluate(`fetch('/api/session').then(r => r.json())`);
  assert.equal(session.user.email, 'ola.accountant@ledger.example', 'the server session is Ola\'s');
  assert.deepEqual(problems(page, /401|403|Failed to load resource/), []);
});

const SWEEP = [
  ['/', 'Dashboard'], ['/accounts', 'Chart of accounts'], ['/journal', 'Journal'], ['/customers', 'Customers'], ['/invoices', 'Invoices'],
  ['/bank', 'Bank accounts'], ['/bank/import', 'Import statement'], ['/periods', 'Periods'], ['/reports/trial-balance', 'Trial balance'], ['/reports/profit-loss', 'Profit and loss'], ['/reports/balance-sheet', 'Balance sheet'], ['/reports/vat', 'VAT terms'], ['/reports/vat/2026-T5', 'VAT return 2026-T5'], ['/audit', 'Audit log'], ['/settings', 'Settings'],
  ['/accounts/new', null], ['/journal/new', null], ['/customers/new', null],
];

test('C3 route sweep: every screen draws its data and passes the page checks', { timeout: 60000 * 6 }, async () => {
  // Detail screens need ids: the first row of each list, from the API.
  const first = async path => (await api(app.url, cookie, 'GET', path)).body.items[0].id;
  const routes = [...SWEEP,
    [`/accounts/${await first('/api/accounts')}`, null], [`/accounts/${await first('/api/accounts')}/edit`, null],
    [`/journal/${await first('/api/journal')}`, null],
    [`/customers/${await first('/api/customers')}`, null], [`/customers/${await first('/api/customers')}?tab=statement`, null],
    [`/customers/${await first('/api/customers')}?tab=history`, null], [`/customers/${await first('/api/customers')}/edit`, null], ['/customers/new', null],
    [`/invoices/${await first('/api/invoices')}`, null]];
  const bad = [];
  // C1 left the page signed in as the accountant; the sweep needs the controller (the audit log).
  await page.send('Network.clearBrowserCookies');
  await page.navigate(app.url + route('/'));
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, KARI);
  // The sign-in card lists the demo users too, so the name alone is not the shell: klar-go
  // hashes with 600 000 rounds, and a navigation before the answer arrived lost the session.
  await page.wait(`document.body.innerText.includes('Kari Hansen') && !document.querySelector('#sign-in')`, 'the signed-in shell');
  for (const [path, heading] of routes) {
    await visit(path);
    await settled(heading);
    const text = await page.evaluate('document.body.innerText');
    if (/Something went wrong|could not be loaded|Decode|decode/i.test(text)) bad.push(`${path}: an error state is shown`);
    for (const problem of await checkPage(page)) bad.push(`${path}: ${problem}`);
  }
  assert.deepEqual(bad, []);
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('an address that is no screen shows Not found inside the shell', { timeout: 120000 }, async () => {
  await visit('/no-such-page');
  await see(page, 'Not found');
  assert.ok(await page.evaluate(`!!${byRole('navigation', '')}`), 'the shell (navigation) is still drawn');
  assert.ok(await page.evaluate(`document.body.innerText.includes('Kari Hansen')`), 'the user is still shown');
  assert.deepEqual(await page.evaluate(`document.title.includes('Not found')`), true, 'the document title names the page');
});

// A list keeps its query in the address: page, search and sort survive a reload, and the
// rows on screen are the rows the server answers for that query.
test('C4 list: page, search and sort live in the address and survive a reload', { timeout: 60000 * 4 }, async () => {
  const second = await api(app.url, cookie, 'GET', '/api/journal?page=2&pageSize=25&sort=date&dir=desc');
  assert.equal(second.status, 200);
  const wanted = second.body.items[0].number;
  await visit('/journal?page=2');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(wanted)})`, `row ${wanted} of page 2`);
  assert.match(await page.evaluate('location.search'), /page=2/, 'the address says page 2');
  await page.send('Page.reload');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(wanted)})`, `row ${wanted} after a reload`);
  assert.match(await page.evaluate('location.search'), /page=2/, 'a reload keeps page 2');

  // Search: one word of a memo, typed into the table's search box.
  const memo = second.body.items[0].memo.split(/\s+/).find(word => word.length > 4) || second.body.items[0].number;
  const found = await api(app.url, cookie, 'GET', `/api/journal?page=1&pageSize=25&sort=date&dir=desc&q=${encodeURIComponent(memo)}`);
  await page.evaluate(`document.querySelector('input[type=search], input[placeholder="Search the books"]').focus()`);
  await page.send('Input.insertText', { text: memo });
  await page.wait(`location.search.includes('search=')`, 'the search in the address');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(found.body.items[0].number)})`, 'the first hit');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

// C9 and C10 (S6, first part): the language chosen on the settings page is applied at once,
// survives a reload, and comes back from the server in a new sign-in with nothing in localStorage.
test('C9 C10 preferences: the language survives a reload and a new sign-in', { timeout: 180000 }, async () => {
  // A SegmentedControl is a group of radio inputs that share the control's id as their name.
  const choose = async (group, text) => {
    const label = `(i => (Array.from(i.labels || []).map(l => l.textContent).join(' ') || i.getAttribute('aria-label') || '').trim())`;
    const target = `Array.from(document.querySelectorAll('input[type=radio][name="${group}"]')).find(i => ${label}(i) === ${JSON.stringify(text)})`;
    await page.wait(`!!${target}`, `the option ${text}`);
    await page.evaluate(`${target}.click()`);
    await frames(page);
  };
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, ANNA);
  await page.wait(`document.body.innerText.includes('Anna Berg') && !document.querySelector('#sign-in')`, 'the shell for Anna');
  await visit('/settings');
  await choose('settings-language', 'Norwegian');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Innstillinger'`, 'the page in Norwegian');
  await page.send('Page.reload');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Innstillinger'`, 'Norwegian after a reload');
  // A new sign-in with nothing kept in the browser: the server's copy decides.
  await page.evaluate(`localStorage.clear()`);
  await page.send('Network.clearBrowserCookies');
  await page.navigate(app.url + route('/settings'));
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await fill(page, 'Email', ANNA.email);
  await page.wait(`!!document.querySelector('input[type=password]')`, 'the password field');
  await page.evaluate(`document.querySelector('input[type=password]').focus()`);
  await page.send('Input.insertText', { text: ANNA.password });
  await page.key('Enter');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Innstillinger'`, 'Norwegian after a new sign-in');
  await choose('settings-language', 'Engelsk');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Settings'`, 'back in English');
  assert.deepEqual(problems(page, /401|403|Failed to load resource/), []);
});

// C10 (S6): density and mode are chosen on the settings page, applied at once, kept in the
// stored preferences and survive a reload and a new sign-in; the main routes stay clean.
test('C10 dark and compact: both survive a reload and a new sign-in, and five routes are clean', { timeout: 60000 * 5 }, async () => {
  const choose = async (group, text) => {
    const target = `Array.from(document.querySelectorAll('input[type=radio][name="${group}"]')).find(i => (Array.from(i.labels || []).map(l => l.textContent).join(' ').trim()) === ${JSON.stringify(text)})`;
    await page.wait(`!!${target}`, `the option ${text}`);
    await page.evaluate(`${target}.click()`);
    await frames(page);
  };
  const dark = `(() => { if (!document.body) return false; const m = getComputedStyle(document.body).backgroundColor.match(/\\d+/g).map(Number); return (m[0] + m[1] + m[2]) / 3 < 100; })()`;
  const compact = `!!document.querySelector('[data-klar-density="compact"]')`;
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, ANNA);
  await page.wait(`document.body.innerText.includes('Anna Berg') && !document.querySelector('#sign-in')`, 'the shell for Anna');
  await visit('/settings');
  await choose('settings-mode', 'Dark');
  await choose('settings-density', 'Compact');
  await page.wait(dark, 'a dark page');
  await page.wait(compact, 'a compact page');
  const stored = await api(app.url, await sessionCookie(app.url, ANNA), 'GET', '/api/session');
  assert.deepEqual([stored.body.preferences.mode, stored.body.preferences.density], ['dark', 'compact'], 'the server has both');
  // A reload, then a new sign-in with nothing kept in the browser.
  await page.send('Page.reload');
  await page.wait(dark, 'dark after a reload');
  await page.wait(compact, 'compact after a reload');
  await page.evaluate(`localStorage.clear()`);
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, ANNA);
  await page.wait(`document.body.innerText.includes('Anna Berg') && !document.querySelector('#sign-in')`, 'the shell again');
  await page.wait(dark, 'dark after a new sign-in');
  await page.wait(compact, 'compact after a new sign-in');
  const bad = [];
  for (const [path, heading] of [['/', 'Dashboard'], ['/accounts', 'Chart of accounts'], ['/journal', 'Journal'], ['/customers', 'Customers'], ['/invoices', 'Invoices']]) {
    await visit(path);
    await settled(heading);
    assert.ok(await page.evaluate(dark), `${path} is dark`);
    for (const problem of await checkPage(page)) bad.push(`${path}: ${problem}`);
  }
  assert.deepEqual(bad, []);
  // Put the account back to the defaults for the cases after this one.
  await visit('/settings');
  await choose('settings-mode', 'Light');
  await choose('settings-density', 'Normal');
  await page.wait(`!(${compact})`, 'normal density again');
  assert.deepEqual(problems(page, /401|403|Failed to load resource/), []);
});

// C2: a detail address opened signed out returns there after sign-in; after sign-out, Back shows no data.
test('C2 deep link and sign out: the address survives sign-in, and Back after sign-out shows no data', { timeout: 60000 * 3 }, async () => {
  const first = (await api(app.url, cookie, 'GET', '/api/customers')).body.items[0];
  await page.send('Network.clearBrowserCookies');
  await visit(`/customers/${first.id}`);
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card at the deep link');
  assert.equal(await page.evaluate('location.pathname'), `/customers/${first.id}`, 'the address is kept on the sign-in screen');
  await fill(page, 'Email', ANNA.email);
  await fill(page, 'Password', ANNA.password);
  await page.key('Enter');
  await page.wait(`document.querySelector('h1') && document.body.innerText.includes(${JSON.stringify(first.name)})`, 'the customer after sign-in');
  assert.equal(await page.evaluate('location.pathname'), `/customers/${first.id}`, 'still the same address');
  // Sign out from the user menu.
  await click(page, 'button', 'Settings');
  await click(page, 'menuitem', 'Sign out');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card after sign-out');
  await page.evaluate('history.back()');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card after Back');
  assert.ok(await page.evaluate(`!document.body.innerText.includes(${JSON.stringify(first.name)})`), 'no customer data after Back');
});

// C12: a search with no hits shows the empty state and its clear action; offline, the failure
// has a retry and the old rows stay; online again, the retry works.
test('C12 empty and failed: no hits, then offline with retry', { timeout: 60000 * 4 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, ANNA);
  await page.wait(`document.body.innerText.includes('Anna Berg') && !document.querySelector('#sign-in')`, 'the shell for Anna');
  await visit('/journal?search=zzzqqq-no-such-memo');
  await page.wait(`/no .*(match|result|entr|found)|nothing/i.test(document.body.innerText)`, 'the empty state');
  await page.wait(`!!${byRole('button', 'Clear')}`, 'the clear action');
  await click(page, 'button', 'Clear');
  await page.wait(`!location.search.includes('zzzqqq') && document.querySelectorAll('tbody tr').length > 1`, 'rows again after clear');
  const rows = await page.evaluate(`document.querySelectorAll('tbody tr').length`);
  // Offline: the next request fails; the rows stay and a retry is offered.
  await page.send('Network.enable');
  await page.send('Network.emulateNetworkConditions', { offline: true, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });
  await click(page, 'button', 'Refresh').catch(async () => { await page.evaluate(`document.querySelector('th button')?.click()`); });
  await page.wait(`!!${byRole('button', 'Try again')}`, 'the retry button while offline');
  assert.equal(await page.evaluate(`document.querySelectorAll('tbody tr').length`), rows, 'the old rows are kept');
  await page.send('Network.emulateNetworkConditions', { offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });
  await click(page, 'button', 'Try again');
  await page.wait(`!${byRole('button', 'Try again')} && document.querySelectorAll('tbody tr').length > 1`, 'rows after the retry');
});

// S7: the customer list keeps its filters in the address, and the form shows a server-only rule on its field.
test('S7 customers: the overdue filter lives in the address; the form puts a duplicate organisation number on its field', { timeout: 60000 * 4 }, async () => {
  const total = (await api(app.url, cookie, 'GET', '/api/customers?overdue=true&pageSize=200')).body;
  assert.ok(total.total > 0, 'the seed has customers with overdue invoices');
  await visit('/customers?overdue=true');
  await settled('Customers');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(total.items[0].number)})`, 'an overdue customer');
  await page.send('Page.reload');
  await settled('Customers');
  assert.match(await page.evaluate('location.search'), /overdue=true/, 'a reload keeps the filter');

  const before = (await api(app.url, cookie, 'GET', '/api/customers?pageSize=1')).body.total;
  await visit('/customers/new');
  await settled('New customer');
  await fill(page, 'Name', 'C5 Nordlys AS');
  await fill(page, 'Organisation number', '987654326');
  await click(page, 'button', 'Save');
  await see(page, 'The check digit is wrong'); // the masked field checks the digits before the server is asked
  await fill(page, 'Organisation number', '987654325');
  await click(page, 'button', 'Save');
  await page.wait(`location.pathname.startsWith('/customers/') && !location.pathname.endsWith('/new')`, 'the new customer page');
  assert.equal((await api(app.url, cookie, 'GET', '/api/customers?pageSize=1')).body.total, before + 1, 'one customer was created');

  await visit('/customers/new');
  await settled('New customer');
  await fill(page, 'Name', 'C5 Nordlys Dublett AS');
  await fill(page, 'Organisation number', '987654325');
  await click(page, 'button', 'Save');
  await see(page, 'already uses this organisation number');
  assert.equal((await api(app.url, cookie, 'GET', '/api/customers?pageSize=1')).body.total, before + 1, 'the duplicate was not created');
  assert.deepEqual(problems(page, /401|422|Failed to load resource/), []);
});

// Signed in as the controller, whether or not an earlier case left the browser signed in.
async function asController() {
  await visit('/customers');
  const form = await page.evaluate(`!!document.querySelector('input[type=email],input[autocomplete=username]')`);
  if (form) {
    await fill(page, 'Email', KARI.email);
    await fill(page, 'Password', KARI.password);
    await page.key('Enter');
  }
  await settled('Customers');
}

const newCustomer = name => ({ name, email: '', country: 'NO', currency: 'NOK', vatNo: '', paymentDays: 30, active: true, orgNo: '', address: '',
  postalCode: '', city: '', contactName: '', phone: '', language: 'nb', creditLimit: 0, notes: '' });

// C6 (S7): another person saves first; the 409 shows both versions; the merge is applied and saved.
test('C6 conflict: a change made meanwhile opens the resolver, and the merged value is saved', { timeout: 60000 * 4 }, async () => {
  await asController();
  const made = (await api(app.url, cookie, 'POST', '/api/customers', newCustomer('C6 Konflikt AS'))).body;
  assert.ok(made.id, 'the customer was made through the API');
  await visit(`/customers/${made.id}/edit`);
  await settled('Edit customer');
  await page.wait(`!!${byRole('textbox', 'Name')} && ${byRole('textbox', 'Name')}.value === 'C6 Konflikt AS'`, 'the loaded name');
  const theirs = await api(app.url, cookie, 'PUT', `/api/customers/${made.id}`, { ...newCustomer('C6 Konflikt AS (theirs)'), version: made.version });
  assert.equal(theirs.status, 200);
  await fill(page, 'Name', 'C6 Konflikt AS (mine)');
  await click(page, 'button', 'Save');
  await see(page, 'Someone else changed this first');
  await see(page, 'C6 Konflikt AS (theirs)');
  assert.equal((await api(app.url, cookie, 'GET', `/api/customers/${made.id}`)).body.name, 'C6 Konflikt AS (theirs)', 'nothing was overwritten');
  // Keep my version of the name, then apply and save again.
  await page.evaluate(`(() => { const r = Array.from(document.querySelectorAll('input[type=radio]')).find(e => /mine|yours/i.test((e.labels?.[0]?.textContent || '') + (e.getAttribute('aria-label') || '') + e.value)); if (r) r.click(); })()`);
  await frames(page);
  await click(page, 'button', 'Apply resolved values');
  await page.wait(`${byRole('textbox', 'Name')}.value === 'C6 Konflikt AS (mine)'`, 'the merged name in the form');
  await click(page, 'button', 'Save');
  await page.wait(`location.pathname === '/customers/${made.id}'`, 'the customer page after the save');
  const saved = (await api(app.url, cookie, 'GET', `/api/customers/${made.id}`)).body;
  assert.equal(saved.name, 'C6 Konflikt AS (mine)');
  assert.equal(saved.version, made.version + 2, 'one change by the other person and one merged save');
  assert.deepEqual(problems(page, /401|409|422|Failed to load resource/), []);
});

// C7 (S7): two fast presses on Save and Enter twice make one customer.
test('C7 one write: a double press on Save creates one customer', { timeout: 60000 * 4 }, async () => {
  const count = async () => (await api(app.url, cookie, 'GET', '/api/customers?q=C7%20Dobbel&pageSize=50')).body.total;
  await asController();
  const before = await count();
  await visit('/customers/new');
  await settled('New customer');
  await fill(page, 'Name', 'C7 Dobbel AS');
  const target = byRole('button', 'Save');
  const position = await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({block: 'center'}); const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  for (let i = 0; i < 2; i++) {
    await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
    await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  }
  await page.wait(`location.pathname.startsWith('/customers/') && !location.pathname.endsWith('/new')`, 'the new customer page');
  assert.equal(await count(), before + 1, 'two presses made one customer');

  await visit('/customers/new');
  await settled('New customer');
  await fill(page, 'Name', 'C7 Dobbel Enter AS');
  await page.key('Enter');
  await page.key('Enter');
  await page.wait(`location.pathname.startsWith('/customers/') && !location.pathname.endsWith('/new')`, 'the second customer page');
  assert.equal(await count(), before + 2, 'two presses of Enter made one more customer');
  assert.deepEqual(problems(page, /401|422|Failed to load resource/), []);
});

// S7: the detail page has tabs in the address, the figures, the chart, the statement and the history;
// notes are edited in place; an unsaved form asks before it is left; the CSV link answers.
test('S7 customer page: tabs, tiles, notes in place, leave guard, CSV and a saved view survive a reload', { timeout: 60000 * 5 }, async () => {
  await asController();
  const list = (await api(app.url, cookie, 'GET', '/api/customers?overdue=true&pageSize=5')).body;
  const one = list.items[0];
  await visit(`/customers/${one.id}`);
  await settled(`${one.number} ${one.name}`);
  await see(page, 'Average days to pay');
  await see(page, 'Revenue, 12 months');
  assert.ok(await page.evaluate(`!!document.querySelector('[role=img][aria-label*="Revenue"], figure, svg')`), 'the chart is drawn');
  await click(page, 'tab', 'Statement');
  await page.wait(`location.search === '?tab=statement'`, 'the tab in the address');
  await page.send('Page.reload');
  await page.wait(`document.querySelector('[role=tab][aria-selected=true]')?.textContent.includes('Statement')`, 'the statement tab after a reload');
  await see(page, one.number.startsWith('K-') ? 'Open items' : 'Open items');
  await click(page, 'tab', 'History');
  await page.wait(`location.search === '?tab=history'`, 'the history tab');
  await click(page, 'tab', 'Overview');

  // Notes in place.
  await click(page, 'button', 'Edit Notes');
  await page.evaluate(`document.activeElement.select && document.activeElement.select()`);
  await page.send('Input.insertText', { text: 'S7 notat i linjen' });
  await page.key('Tab');
  await page.wait(`document.body.innerText.includes('S7 notat i linjen')`, 'the note on the page');
  await page.wait(`true`, 'a frame');
  const kept = async () => (await api(app.url, cookie, 'GET', `/api/customers/${one.id}`)).body.notes;
  for (let i = 0; i < 40 && (await kept()) !== 'S7 notat i linjen'; i++) await new Promise(r => setTimeout(r, 250));
  assert.equal(await kept(), 'S7 notat i linjen', 'the server holds the note');

  // The leave guard: a dirty form asks; Stay keeps it; Leave goes.
  await visit(`/customers/${one.id}/edit`);
  await settled('Edit customer');
  await page.wait(`!!${byRole('textbox', 'Name')} && ${byRole('textbox', 'Name')}.value.length > 0`, 'the loaded name');
  await fill(page, 'Name', one.name + ' x');
  await click(page, 'link', 'Customers');
  await see(page, 'Leave without saving');
  await click(page, 'button', 'Stay');
  assert.equal(await page.evaluate('location.pathname'), `/customers/${one.id}/edit`, 'Stay keeps the page');
  await click(page, 'link', 'Customers');
  await click(page, 'button', 'Leave');
  await page.wait(`location.pathname === '/customers'`, 'the list after Leave');
  assert.equal((await api(app.url, cookie, 'GET', `/api/customers/${one.id}`)).body.name, one.name, 'nothing was saved');

  // The CSV link: the server's file, total + 1 lines.
  await visit('/customers?overdue=true');
  await settled('Customers');
  const href = await page.evaluate(`${byRole('link', 'Download CSV')}?.getAttribute('href') || ${byRole('button', 'Download CSV')}?.getAttribute('href')`);
  assert.match(href, /^\/api\/customers\/export\.csv\?.*overdue=true/, 'the link goes to the server file');
  const csv = await fetch(app.url + href, { headers: { Cookie: cookie } });
  assert.match(csv.headers.get('content-type'), /text\/csv/);
  const lines = (await csv.text()).replace(/^﻿/, '').trim().split(/\r?\n/);
  assert.equal(lines.length, list.total + 1, 'total + 1 lines');

  // A saved view survives a reload.
  await click(page, 'button', 'Saved views');
  await click(page, 'button', 'Save current');
  await fill(page, 'Name of the view', 'S7 forfalt');
  await page.key('Enter');
  await see(page, 'S7 forfalt');
  await page.send('Page.reload');
  await settled('Customers');
  await click(page, 'button', 'Saved views');
  await see(page, 'S7 forfalt');
  // Applying it puts its filters in the address again.
  await visit('/customers');
  await settled('Customers');
  assert.doesNotMatch(await page.evaluate('location.search'), /overdue/);
  await click(page, 'button', 'Saved views');
  await click(page, 'button', 'S7 forfalt');
  await page.wait(`location.search.includes('overdue=true')`, 'the view applied to the address');

  // The person's default view opens on a bare /customers; an address with its own filters wins.
  // (the page's own session: an earlier case may have left someone else signed in beside `cookie`)
  const mine = (await page.send('Network.getCookies', { urls: [app.url] })).cookies.map(c => `${c.name}=${c.value}`).join('; ');
  const stored = (await api(app.url, mine, 'GET', '/api/views/customers')).body.views;
  const flag = Object.keys(stored[0]).find(k => /default/i.test(k));
  assert.ok(flag, `a stored view has a default flag: ${Object.keys(stored[0])}`);
  await api(app.url, mine, 'PUT', '/api/views/customers', { views: stored.map(v => ({ ...v, [flag]: v.name === 'S7 forfalt' })) });
  await visit('/customers');
  await page.wait(`location.search.includes('overdue=true')`, 'the default view applied on entry');
  await visit('/customers?active=true');
  await settled('Customers');
  assert.doesNotMatch(await page.evaluate('location.search'), /overdue/, 'an address with filters is left alone');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

// S9: typing 1920 in the chart's filter lands on the bank account; its ledger closes at the
// tree's balance; the ledger has no sortable header and no search; a counterparty hides the running
// balance; the CSV link answers total + 1 lines.
test('S9 chart and ledger: 1920 finds the bank account, the ledger agrees with the tree, a counterparty hides the running balance', { timeout: 60000 * 5 }, async () => {
  await asController();
  const tree = (await api(app.url, cookie, 'GET', '/api/accounts/tree')).body.items;
  const bank = tree.find(a => a.code === '1920');
  await visit('/accounts');
  await settled('Chart of accounts');
  await page.evaluate(`document.querySelector('input[placeholder="Filter accounts: code or name"]').focus()`);
  await page.send('Input.insertText', { text: '1920' });
  await page.wait(`!!document.querySelector('#account-open-ledger')`, 'the detail of the chosen account');
  await see(page, 'Balance today');
  await click(page, 'link', 'Open ledger').catch(async () => { await page.evaluate(`document.querySelector('#account-open-ledger').click()`); });
  await page.wait(`location.pathname === '/accounts/${bank.id}'`, 'the ledger address');
  await settled(null);
  await page.wait(`!!document.querySelector('#ledger-closing')`, 'the closing balance');
  const digits = text => text.replace(/\D/g, '').replace(/^0+/, '');
  const closing = digits(await page.evaluate(`document.querySelector('#ledger-closing').innerText`));
  assert.equal(closing, digits((Math.abs(bank.balance) / 100).toFixed(2)), 'the ledger closes at the balance of the tree');
  assert.equal(await page.evaluate(`document.querySelectorAll('thead button, thead [aria-sort]').length`), 0, 'no sortable header');
  assert.equal(await page.evaluate(`document.querySelectorAll('input[type=search]').length`), 0, 'no search box');
  assert.ok(await page.evaluate(`document.body.innerText.includes('Running balance')`), 'the running balance is shown');

  // The CSV link: total + 1 lines.
  const total = (await api(app.url, cookie, 'GET', `/api/accounts/${bank.id}/lines?pageSize=1`)).body.total;
  const href = await page.evaluate(`document.querySelector('#ledger-export')?.getAttribute('href')`);
  assert.match(href, new RegExp(`^/api/accounts/${bank.id}/lines/export\\.csv`));
  const csv = await fetch(app.url + href, { headers: { Cookie: cookie } });
  assert.match(csv.headers.get('content-type'), /text\/csv/);
  assert.equal((await csv.text()).replace(/^﻿/, '').trim().split(/\r?\n/).length, total + 1, 'total + 1 lines');

  // A counterparty on the receivables account hides the running balance and keeps the filter in the address.
  const receivables = tree.find(a => a.code === '1500');
  const invoice = (await api(app.url, cookie, 'GET', '/api/invoices?status=issued&pageSize=1')).body.items[0];
  await visit(`/accounts/${receivables.id}?customer=${invoice.customerId}`);
  await settled(null);
  await page.wait(`!!document.querySelector('#ledger-closing')`, 'the totals');
  assert.ok(await page.evaluate(`!document.querySelector('thead')?.innerText.includes('Running balance')`), 'no running balance with a counterparty');
  assert.ok(await page.evaluate(`document.body.innerText.includes('not shown while a counterparty is set')`), 'the page says why');
  assert.match(await page.evaluate('location.search'), new RegExp(`customer=${invoice.customerId}`));
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

// S9: the account form puts a duplicate code on its field, saves a sub-account, and says why a system account's fields are locked.
test('S9 account form: a duplicate code lands on the field, a system account says what is locked', { timeout: 60000 * 4 }, async () => {
  await asController();
  const tree = (await api(app.url, cookie, 'GET', '/api/accounts/tree')).body.items;
  const bank = tree.find(a => a.code === '1920');
  const before = (await api(app.url, cookie, 'GET', '/api/accounts?pageSize=1')).body.total;
  await visit('/accounts/new');
  await settled('New account');
  await fill(page, 'Code', '1920');
  await fill(page, 'Name (English)', 'S9 duplicate');
  await click(page, 'button', 'Save');
  await see(page, 'Another account already uses this code');
  assert.equal((await api(app.url, cookie, 'GET', '/api/accounts?pageSize=1')).body.total, before, 'nothing was created');
  await fill(page, 'Code', '1925');
  await fill(page, 'Name (Norwegian)', 'S9 sparekonto');
  await click(page, 'button', 'Save');
  await page.wait(`location.pathname.startsWith('/accounts/') && !location.pathname.endsWith('/new')`, 'the ledger of the new account');
  assert.equal((await api(app.url, cookie, 'GET', '/api/accounts?pageSize=1')).body.total, before + 1, 'one account was created');

  await visit(`/accounts/${bank.id}/edit`);
  await settled('Edit account');
  await see(page, 'System account: some fields are locked');
  assert.ok(await page.evaluate(`Array.from(document.querySelectorAll('input')).some(e => e.readOnly && e.value === '1920')`), 'the code is read-only');
  await see(page, 'Locked: system account');
  assert.deepEqual(problems(page, /401|422|Failed to load resource/), []);
});

// S10: the journal keeps its source filter in the address; an entry posted gross shows its generated
// VAT line and the NOK amounts beside EUR; the author is refused with the reason, another person
// reverses it, and two fast presses make one reversal.
test('S10 journal: filter survives reload, generated line marked, own reversal refused, double press reverses once', { timeout: 60000 * 6 }, async () => {
  // Earlier cases may have left someone else signed in: start from a clean browser and sign in as the controller.
  await page.send('Network.clearBrowserCookies');
  await visit('/journal?source=manual');
  await page.wait(`!!document.querySelector('input[type=email],input[autocomplete=username]')`, 'the sign-in form');
  await fill(page, 'Email', KARI.email);
  await fill(page, 'Password', KARI.password);
  await page.key('Enter');
  await settled('Journal');
  await page.wait(`document.querySelectorAll('tbody tr').length > 1`, 'manual entries');
  await page.send('Page.reload');
  await settled('Journal');
  assert.match(await page.evaluate('location.search'), /source=manual/, 'a reload keeps the filter');
  assert.ok(await page.evaluate(`!Array.from(document.querySelectorAll('tbody tr')).some(r => /Invoice|Payment/.test(r.children[3]?.textContent || ''))`), 'only manual entries are listed');

  const accounts = (await api(app.url, cookie, 'GET', '/api/accounts?pageSize=200')).body.items;
  const id = code => accounts.find(a => a.code === code).id;
  const today = new Date().toISOString().slice(0, 10);
  const entry = memo => ({ date: today, memo, currency: 'EUR', ratePpm: 11650000, lines: [{ accountId: id('6540'), debit: 12500, credit: 0, vatCode: '1' }, { accountId: id('1920'), debit: 0, credit: 12500 }] });
  const anna = await sessionCookie(app.url, ANNA);
  const own = (await api(app.url, cookie, 'POST', '/api/journal', entry('S10 eget bilag'))).body;
  assert.ok(own.id, 'the controller posted an entry');
  assert.equal(own.lineItems.length, 3, 'the gross line became net plus a generated VAT line');

  await visit(`/journal/${own.id}`);
  await settled(own.number);
  await see(page, 'Generated');
  await see(page, 'Debit NOK');
  await fill(page, 'Reason', 'Feil leverandør');
  await click(page, 'button', 'Reverse the entry');
  await see(page, 'This cannot be undone');
  await click(page, 'button', 'Confirm reversal');
  await see(page, 'someone other than its author');
  assert.equal((await api(app.url, cookie, 'GET', `/api/journal/${own.id}`)).body.status, 'posted', 'the refused reversal changed nothing');

  const theirs = (await api(app.url, anna, 'POST', '/api/journal', entry('S10 annas bilag'))).body;
  await visit(`/journal/${theirs.id}`);
  await settled(theirs.number);
  await fill(page, 'Reason', 'Dobbelttrykk');
  await click(page, 'button', 'Reverse the entry');
  await see(page, 'This cannot be undone');
  const target = byRole('button', 'Confirm reversal');
  const position = await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({block: 'center'}); const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  for (let i = 0; i < 2; i++) {
    await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
    await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  }
  await page.wait(`location.pathname.startsWith('/journal/') && location.pathname !== '/journal/${theirs.id}'`, 'the reversal entry');
  const after = (await api(app.url, cookie, 'GET', `/api/journal/${theirs.id}`)).body;
  assert.equal(after.status, 'reversed');
  const reversals = (await api(app.url, cookie, 'GET', `/api/journal?q=${encodeURIComponent('Reversal of ' + theirs.number)}&pageSize=50`)).body;
  assert.equal(reversals.total, 1, 'two presses made one reversal');
  assert.deepEqual(problems(page, /401|403|422|Failed to load resource/), []);
});

// ---- S11: the journal entry grid ----

const gridCell = (row, column) => `entry-grid_-_c_-_${row}_-_${column}`;

async function clickElement(id) {
  const position = await page.evaluate(`(() => { const e = document.getElementById(${JSON.stringify(id)}); e.scrollIntoView({ block: 'center' });
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

// Click a cell, start editing it with an empty text (Backspace, as in a spreadsheet), type, and
// commit (Enter): as a person does.
async function typeCell(row, column, text, { commit = true } = {}) {
  await clickElement(gridCell(row, column));
  await page.key('Backspace');
  await page.send('Input.insertText', { text });
  if (commit) await page.key('Enter');
}

const cellText = (row, column) => page.evaluate(`document.getElementById(${JSON.stringify(gridCell(row, column))}).textContent.replace(/\\s*\\((changed|endret)\\)\\s*$/, '').trim()`);
const postDisabled = () => page.evaluate(`document.getElementById('post-entry').getAttribute('aria-disabled') === 'true'`);
const CTRL = process.platform === 'darwin' ? 4 : 2;

async function signInAsOn(user, path, { grid = true } = {}) {
  await page.send('Network.clearBrowserCookies');
  await visit(path);
  await page.wait(`!!document.querySelector('input[type=email],input[autocomplete=username]')`, 'the sign-in form');
  await fill(page, 'Email', user.email);
  await fill(page, 'Password', user.password);
  await page.key('Enter');
  if (!grid) return;
  await page.wait(`!!document.getElementById('entry-grid-grid')`, 'the grid');
  await page.wait(`!document.getElementById('post-reason')?.textContent.includes('loading')`, 'the chart');
}

async function chooseCurrency(code) {
  await clickElement('entry-currency');
  await page.wait(`!!${byRole('option', code)}`, `the option ${code}`);
  await click(page, 'option', code);
  await page.wait(`document.getElementById('entry-rate') && document.getElementById('entry-rate').value !== ''`, 'the rate from the table');
}

// J1: six lines typed in EUR; unbalanced shows the difference and a disabled Save; Balance on last
// line; `?` and `n` typed in a memo cell stay in the cell; Mod+Enter on a cell that is not being
// edited posts the entry; the entry balances in NOK and so does the trial balance.
test('J1 journal entry: six lines in EUR, the difference, balance on last line, ? and n in a memo, Mod+Enter', { timeout: 60000 * 6 }, async () => {
  await signInAsOn(ANNA, '/journal/new');
  await fill(page, 'Memo', 'J1 seks linjer');
  await chooseCurrency('EUR');
  assert.ok(await postDisabled(), 'Save is disabled on an empty entry');
  const lines = [
    ['1920', 'Bank', '800', '', ''], ['1910', 'Cash', '200', '', ''], ['3100', 'Sale', '', '300', '3'],
    ['3110', 'Consulting', '', '200', ''], ['6540', 'Software', '100', '', '1'], ['1930', 'Savings', '', '500', ''],
  ];
  for (const [i, [account, memo, debit, credit, vat]] of lines.entries()) {
    const row = i + 1;
    await typeCell(row, 'account', account);
    await typeCell(row, 'memo', memo);
    if (debit) await typeCell(row, 'debit', debit);
    if (credit) await typeCell(row, 'credit', credit);
    if (vat) await typeCell(row, 'vat', vat);
  }
  assert.equal(await cellText(1, 'name'), 'Operating bank account', 'the account name is looked up');
  await see(page, 'Debit and credit differ by');
  assert.ok(await postDisabled(), 'Save is disabled while the entry does not balance');
  assert.match(await page.evaluate(`document.getElementById('total-difference').textContent`), /100\.00/, 'the difference is shown');
  assert.match(await page.evaluate(`document.getElementById('vat-preview').textContent`), /Line 3: 3100 .*net.*VAT/, 'the VAT preview names the generated lines');
  assert.ok(await page.evaluate(`!!document.getElementById('base-debit')`), 'the NOK totals are shown beside EUR');
  await click(page, 'button', 'Balance on last line');
  await page.wait(`document.getElementById('post-entry').getAttribute('aria-disabled') !== 'true'`, 'Save enabled once balanced');
  assert.equal(await cellText(6, 'credit'), '600.00', 'the last line took the difference');
  // A printable key on a cell starts editing it: `?` and `n` are text, no overlay opens.
  await clickElement(gridCell(7, 'memo'));
  await page.key('?');
  await page.send('Input.insertText', { text: 'n' });
  await page.key('Enter');
  assert.equal(await cellText(7, 'memo'), '?n', '? and n ended up in the memo cell');
  assert.ok(await page.evaluate(`!document.querySelector('[role=dialog]')`), 'no overlay opened');
  await clickElement(gridCell(7, 'memo'));
  await page.key('Delete');
  assert.equal(await cellText(7, 'memo'), '', 'Delete empties the cell');
  // The focus is on a cell that is not being edited: the grid swallows Mod+Enter (KLAR GAP), the page takes it.
  await clickElement(gridCell(1, 'memo'));
  await page.key('Enter', CTRL);
  await page.wait(`/^\\/journal\\/\\d+$/.test(location.pathname)`, 'the posted entry');
  const id = Number(await page.evaluate('location.pathname.split("/")[2]'));
  const entry = (await api(app.url, cookie, 'GET', `/api/journal/${id}`)).body;
  assert.equal(entry.currency, 'EUR');
  assert.ok(entry.ratePpm > 0 && entry.ratePpm !== 1000000, 'the rate came from the table');
  assert.equal(entry.lineItems.filter(l => l.generated).length, 2, 'two generated VAT lines');
  const sum = key => entry.lineItems.reduce((total, l) => total + l[key], 0);
  assert.equal(sum('baseDebit'), sum('baseCredit'), 'base debit equals base credit');
  assert.equal(sum('debit'), sum('credit'), 'debit equals credit');
  const trial = (await api(app.url, cookie, 'GET', '/api/reports/trial-balance')).body;
  assert.equal(trial.debit, trial.credit, 'the trial balance still balances');
  assert.deepEqual(problems(page, /401|403|422|Failed to load resource/), []);
});

// J2: the example pasted in English and in Norwegian; an unknown code is listed with a button that
// focuses its cell; an account deactivated by someone else comes back as the server's 422 on the
// cell; Mod+Enter posts while a cell is being edited.
test('J2 grid paste and errors: example in two languages, unknown code, server 422 on a cell, Mod+Enter while editing', { timeout: 60000 * 8 }, async () => {
  const exampleText = async () => {
    await click(page, 'button', 'Example to paste');
    await page.wait(`!!document.getElementById('paste-example-text')`, 'the example');
    const text = await page.evaluate(`document.getElementById('paste-example-text').value`);
    await page.key('Escape');
    return text;
  };
  const pasteExample = async text => {
    await clickElement(gridCell(1, 'account'));
    // The grid reads a paste from the `input` event (`insertFromPaste`) of its hidden box, not from
    // the `paste` event, so a synthetic ClipboardEvent (page.paste) only types the text. The same
    // event the browser sends for Ctrl+V is made here (FINDINGS 20).
    await page.evaluate(`(() => { const box = document.activeElement; box.value = ${JSON.stringify(text)};
      box.dispatchEvent(new InputEvent('input', { inputType: 'insertFromPaste', data: null, bubbles: true })); })()`);
    await frames(page);
    await page.wait(`document.getElementById(${JSON.stringify(gridCell(6, 'credit'))}).textContent.trim() !== ''`, 'the pasted rows');
  };
  await signInAsOn(ANNA, '/journal/new');
  await fill(page, 'Memo', 'J2 innliming');
  const english = await exampleText();
  assert.equal(english.split('\n').length, 6, 'six lines to paste');
  assert.match(english, /1,250\.50/, 'amounts in the English number format');
  await pasteExample(english);
  assert.equal(await cellText(1, 'account'), '1920');
  assert.equal(await cellText(3, 'vat'), '3', 'a pasted VAT code is one of the labels');
  await page.wait(`document.getElementById('post-entry').getAttribute('aria-disabled') !== 'true'`, 'the pasted example balances');

  // An unknown code is listed, and its button focuses the cell.
  await typeCell(3, 'account', '9999');
  await page.wait(`document.getElementById('entry-problems')?.textContent.includes('No account has the code 9999')`, 'the problem is listed');
  assert.ok(await postDisabled(), 'Save is disabled with a problem');
  await click(page, 'button', 'Go to the cell: Line 3, Account');
  assert.ok(await page.evaluate(`document.getElementById(${JSON.stringify(gridCell(3, 'account'))}).contains(document.activeElement)`), 'the button focused the cell');
  await typeCell(3, 'account', '3100');
  await page.wait(`!document.getElementById('entry-problems')`, 'the problem is gone');

  // Someone else deactivates a used account: the server's 422 lands on the cell.
  const bank = (await api(app.url, cookie, 'GET', '/api/accounts?pageSize=200')).body.items.find(a => a.code === '6540');
  const deactivated = await api(app.url, cookie, 'PUT', `/api/accounts/${bank.id}`, { code: bank.code, name: bank.name, kind: bank.kind, parentId: bank.parentId, active: false, version: bank.version });
  assert.equal(deactivated.status, 200, JSON.stringify(deactivated.body));
  await clickElement(gridCell(1, 'memo'));
  await page.key('Enter', CTRL);
  await page.wait(`document.getElementById('entry-problems')?.textContent.includes('inactive')`, 'the server problem on the cell');
  assert.match(await page.evaluate(`document.getElementById('entry-problems').textContent`), /Line 5, Account/, 'it names the line');
  await click(page, 'button', 'Go to the cell: Line 5, Account');
  assert.ok(await page.evaluate(`document.getElementById(${JSON.stringify(gridCell(5, 'account'))}).contains(document.activeElement)`), 'its button focuses the cell');
  // The fix is typed and left being edited: Mod+Enter posts with the text of the cell.
  await typeCell(5, 'account', '6800', { commit: false });
  await page.key('Enter', CTRL);
  await page.wait(`/^\\/journal\\/\\d+$/.test(location.pathname)`, 'the posted entry');
  const id = Number(await page.evaluate('location.pathname.split("/")[2]'));
  const entry = (await api(app.url, cookie, 'GET', `/api/journal/${id}`)).body;
  assert.ok(entry.lineItems.some(l => l.accountCode === '6800'), 'the text of the cell being edited was posted');
  assert.equal(entry.lineItems.filter(l => !l.generated).length, 6);

  // The same example in Norwegian.
  const choose = async (group, text) => {
    const target = `Array.from(document.querySelectorAll('input[type=radio][name="${group}"]')).find(i => (Array.from(i.labels || []).map(l => l.textContent).join(' ') || i.getAttribute('aria-label') || '').trim() === ${JSON.stringify(text)})`;
    await page.wait(`!!${target}`, `the option ${text}`);
    await page.evaluate(`${target}.click()`);
    await frames(page);
  };
  await visit('/settings');
  await choose('settings-language', 'Norwegian');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Innstillinger'`, 'Norwegian');
  await visit('/journal/new');
  await page.wait(`!!document.getElementById('entry-grid-grid')`, 'the grid in Norwegian');
  await fill(page, 'Tekst', 'J2 innliming nb');
  const norwegian = await (async () => {
    await click(page, 'button', 'Eksempel å lime inn');
    await page.wait(`!!document.getElementById('paste-example-text')`, 'the example');
    const text = await page.evaluate(`document.getElementById('paste-example-text').value`);
    await page.key('Escape');
    return text;
  })();
  assert.match(norwegian, /1\s250,50/, 'amounts in the Norwegian number format');
  await pasteExample(norwegian);
  assert.equal(await cellText(3, 'vat'), '3');
  // The Norwegian numbers were read: the entry balances, and the only problem is the account that was
  // deactivated above, which the freshly loaded chart now knows (in Norwegian).
  await page.wait(`/^0,00/.test(document.getElementById('total-difference').textContent.replace(/^\\D+/, '')) && /13\\s750,50/.test(document.getElementById('total-debit').textContent)`, 'the Norwegian example balances');
  assert.match(await page.evaluate(`document.getElementById('entry-problems').textContent`), /Linje 5, Konto: Konto 6540 er inaktiv/);
  await visit('/settings');
  await choose('settings-language', 'Engelsk');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Settings'`, 'back in English');
  assert.deepEqual(problems(page, /401|403|422|Failed to load resource/), []);
});

// S11: "Copy to new" on the entry page starts a new entry from an old one: the generated VAT line is
// folded back into the gross amount, the currency and the memo come with it, the date is today's.
test('S11 copy to new: the entry page copies a gross line with its VAT code into the grid', { timeout: 60000 * 3 }, async () => {
  const accounts = (await api(app.url, cookie, 'GET', '/api/accounts?pageSize=200')).body.items;
  const id = code => accounts.find(a => a.code === code).id;
  const today = new Date().toISOString().slice(0, 10);
  const source = (await api(app.url, cookie, 'POST', '/api/journal', { date: today, memo: 'S11 kilde', currency: 'EUR', ratePpm: 11650000,
    lines: [{ accountId: id('6800'), debit: 12500, credit: 0, vatCode: '1' }, { accountId: id('1920'), debit: 0, credit: 12500 }] })).body;
  assert.equal(source.lineItems.length, 3, 'the source has a generated line');
  await signInAsOn(ANNA, `/journal/${source.id}`, { grid: false });
  await settled(source.number);
  await click(page, 'link', 'Copy to new');
  await page.wait(`!!document.getElementById('entry-grid-grid') && document.getElementById('entry-copied')`, 'the copied entry');
  await page.wait(`document.getElementById(${JSON.stringify(gridCell(1, 'account'))})?.textContent.includes('6800')`, 'the lines');
  assert.equal(await cellText(1, 'debit'), '125.00', 'the gross amount, not the net');
  assert.equal(await cellText(1, 'vat'), '1');
  assert.equal(await cellText(2, 'credit'), '125.00');
  assert.equal(await page.evaluate(`document.getElementById('entry-memo').value`), 'S11 kilde');
  assert.match(await page.evaluate(`document.getElementById('entry-currency').textContent`), /EUR/);
  assert.equal(await postDisabled(), false, 'the copy balances and can be posted');
  assert.deepEqual(problems(page, /401|403|422|Failed to load resource/), []);
});
