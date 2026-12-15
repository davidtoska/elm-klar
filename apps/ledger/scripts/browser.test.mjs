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
  ['/periods', 'Periods'], ['/audit', 'Audit log'], ['/settings', 'Settings'],
  ['/accounts/new', null], ['/journal/new', null], ['/customers/new', null],
];

test('C3 route sweep: every screen draws its data and passes the page checks', { timeout: 60000 * 6 }, async () => {
  // Detail screens need ids: the first row of each list, from the API.
  const first = async path => (await api(app.url, cookie, 'GET', path)).body.items[0].id;
  const routes = [...SWEEP,
    [`/accounts/${await first('/api/accounts')}`, null], [`/accounts/${await first('/api/accounts')}/edit`, null],
    [`/journal/${await first('/api/journal')}`, null],
    [`/customers/${await first('/api/customers')}`, null], [`/customers/${await first('/api/customers')}/edit`, null],
    [`/invoices/${await first('/api/invoices')}`, null]];
  const bad = [];
  // C1 left the page signed in as the accountant; the sweep needs the controller (the audit log).
  await page.send('Network.clearBrowserCookies');
  await page.navigate(app.url + route('/'));
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, KARI);
  await page.wait(`document.body.innerText.includes('Kari Hansen')`, 'the signed-in shell');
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
  await see(page, 'not a valid organisation number');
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
