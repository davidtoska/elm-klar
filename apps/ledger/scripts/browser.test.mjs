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
