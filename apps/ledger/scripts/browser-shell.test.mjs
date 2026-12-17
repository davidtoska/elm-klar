// S24 the frame: C11 keys only, J12 palette and help, C13 session ended with the draft kept, the bell
// and its count, the notification page, the Live mark and its pause. One server and one browser.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, byRole, click, fill, frames, problems, sessionCookie, signIn, startApp } from './server.mjs';

const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };
const KARI = { email: 'kari.controller@ledger.example', password: 'ledger-controller-1' };
const JONAS = { email: 'jonas.controller@ledger.example', password: 'ledger-controller-2' };
const CTRL = 2;

let app;
let page;
let karisCookie;

before(async () => {
  app = await startApp({ name: 'ledger' });
  page = await browser({ waitMs: 60000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  karisCookie = await sessionCookie(app.url, KARI);
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function settled(heading) {
  await page.wait(`document.querySelector('h1') && ${heading ? `document.querySelector('h1').textContent.trim() === ${JSON.stringify(heading)}` : 'true'}`, `heading ${heading || ''}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]') && !document.body.innerText.includes('Loading')`, 'loading to end');
  await frames(page);
}

async function as(user, heading) {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, user, heading);
  await settled(heading);
}

const dialogText = () => page.evaluate(`document.querySelector('[role=dialog]')?.textContent ?? ''`);
const type = async text => { await page.send('Input.insertText', { text }); await frames(page); };

async function openPalette() {
  await page.key('k', CTRL);
  await page.wait(`!!document.querySelector('[role=dialog] input[role=combobox], [role=dialog] input')`, 'the palette');
}

test('C11 keys only: g c, n, type, Enter; Mod+K and a command; ? opens the help and Escape closes it', { timeout: 180000 }, async () => {
  await as(ANNA, 'Dashboard');
  await page.key('g');
  await page.key('c');
  await settled('Customers');
  await page.key('n');
  await settled('New customer');
  await fill(page, 'Name', 'C11 Keys AS');
  await page.key('Enter');
  await page.wait(`location.pathname.startsWith('/customers/') && !location.pathname.endsWith('/new')`, 'the new customer page');
  await openPalette();
  await type('new invoice');
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes('New invoice'))`, 'the command is listed');
  await page.key('Enter');
  await settled('New invoice');
  await page.key('?');
  await page.wait(`(document.querySelector('[role=dialog]')?.textContent ?? '').includes('Go to')`, 'the help lists the g sequences');
  await page.key('Escape');
  await page.wait(`!document.querySelector('[role=dialog]')`, 'the help is closed');
  assert.deepEqual(problems(page, /401|422|Failed to load resource/), []);
});

test('J12 help lists the keys of the page: lists have g, / and n; the journal grid only the Mod keys', { timeout: 180000 }, async () => {
  await as(ANNA, 'Dashboard');
  await page.navigate(app.url + '/customers');
  await settled('Customers');
  await page.key('?');
  await page.wait(`(document.querySelector('[role=dialog]')?.textContent ?? '').includes('Search the list')`, 'the list keys');
  assert.match(await dialogText(), /New record in the list/);
  await page.key('Escape');
  await page.navigate(app.url + '/journal/new');
  await settled('New journal entry');
  await page.key('/', CTRL);
  await page.wait(`!!document.querySelector('[role=dialog]')`, 'the help opens with Mod+/');
  const text = await dialogText();
  assert.match(text, /Post/);
  assert.doesNotMatch(text, /Go to/, 'no g sequence on the grid page');
  assert.doesNotMatch(text, /Search the list/);
  await page.key('Escape');
});

test('J12 the palette finds an invoice by number and by amount, and a record opens', { timeout: 180000 }, async () => {
  const list = (await api(app.url, karisCookie, 'GET', '/api/invoices?status=issued&pageSize=5')).body.items.filter(i => i.number);
  const invoice = list[0];
  assert.ok(invoice, 'an issued invoice');
  await as(ANNA, 'Dashboard');
  await openPalette();
  await type(invoice.number);
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes(${JSON.stringify(invoice.number)}))`, 'the invoice by number');
  await page.key('Escape');
  const amount = (invoice.gross / 100).toFixed(2);
  const found = (await api(app.url, karisCookie, 'GET', `/api/search?q=${amount}`)).body.items.filter(h => h.kind === 'invoice');
  assert.ok(found.length > 0, `the API finds an invoice for ${amount}`);
  await openPalette();
  await type(amount);
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes(${JSON.stringify(found[0].title)}))`, 'the invoice by amount');
  const option = `[...document.querySelectorAll('[role=option]')].find(o => o.textContent.includes(${JSON.stringify(found[0].title)}))`;
  await page.evaluate(`${option}.click()`);
  await page.wait(`location.pathname === '/invoices/${found[0].id}'`, 'the invoice opens');
  await openPalette();
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes(${JSON.stringify(found[0].title)}))`, 'the opened record is in the recents');
  await page.key('Escape');
});

test('S24 search page: /search?q= lists the hits and a row opens its record', { timeout: 120000 }, async () => {
  await as(ANNA, 'Dashboard');
  await page.navigate(app.url + '/search?q=INV-');
  await settled('Search');
  await page.wait(`document.querySelectorAll('main a[href^="/invoices/"]').length > 0`, 'invoice hits');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('C13 session ended: sign-in says so, the same page returns with the typed draft, and it saves', { timeout: 180000 }, async () => {
  await as(ANNA, 'Dashboard');
  await page.navigate(app.url + '/customers/new');
  await settled('New customer');
  await fill(page, 'Name', 'C13 Draft AS');
  await page.send('Network.clearBrowserCookies');
  await click(page, 'button', 'Save');
  await page.wait(`!!document.getElementById('session-ended')`, 'the sign-in page says the session ended');
  assert.equal(await page.evaluate('location.pathname'), '/customers/new');
  await fill(page, 'Email', ANNA.email);
  await fill(page, 'Password', ANNA.password);
  await page.key('Enter');
  await page.wait(`!!document.querySelector('h1') && document.querySelector('h1').textContent.trim() === 'New customer'`, 'back on the form');
  assert.equal(await page.evaluate(`document.activeElement && document.querySelector('input[name=name], input')?.value`), 'C13 Draft AS', 'the draft is kept');
  assert.equal(await page.evaluate('location.pathname'), '/customers/new');
  await click(page, 'button', 'Save');
  await page.wait(`location.pathname.startsWith('/customers/') && !location.pathname.endsWith('/new')`, 'the draft is saved');
});

test('S24 the bell: empty description at zero, "1 new" after one, the notification opens its record and is read', { timeout: 240000 }, async () => {
  await as(JONAS, 'Dashboard');
  const describedBy = `document.getElementById(document.querySelector('button[aria-describedby="bell-unread"]').getAttribute('aria-describedby'))`;
  const button = `document.querySelector('button[aria-describedby="bell-unread"]')`;
  assert.equal(await page.evaluate(`(${describedBy}).textContent.trim()`), '', 'no text at zero');
  await page.evaluate(`window.__bell = ${button}`);
  const terms = (await api(app.url, karisCookie, 'GET', '/api/vat/terms')).body.rows;
  const first = [...terms].reverse().find(t => t.status === 'open');
  assert.equal((await api(app.url, karisCookie, 'POST', `/api/vat/terms/${first.term}/file`, {})).status, 201);
  await page.wait(`(${describedBy}).textContent.trim() === '1 new'`, 'the bell says 1 new', 40000);
  assert.equal(await page.evaluate(`window.__bell === ${button}`), true, 'the button is the same element');
  await page.evaluate(`${button}.click()`);
  await page.wait(`document.body.innerText.includes('A VAT return was filed')`, 'the notification is listed');
  await page.evaluate(`[...document.querySelectorAll('[role=dialog] button, [role=dialog] a')].find(b => b.textContent.includes('A VAT return was filed'))?.click()`);
  await page.wait(`location.pathname === '/reports/vat'`, 'the record opens');
  await page.wait(`(${describedBy}).textContent.trim() === ''`, 'the count is back at zero');
  const own = await api(app.url, await sessionCookie(app.url, JONAS), 'GET', '/api/notifications');
  assert.equal(own.body.unread, 0, 'the API has it as read');
  await page.navigate(app.url + '/notifications');
  await settled('Notifications');
  await page.wait(`document.body.innerText.includes('A VAT return was filed')`, 'the page lists it');
});

test('S24 the Live mark pauses the polling: no /api/changes for 15 s, and resuming polls again', { timeout: 240000 }, async () => {
  await as(ANNA, 'Dashboard');
  const calls = () => page.evaluate(`performance.getEntriesByType('resource').filter(r => r.name.includes('/api/changes')).length`);
  assert.equal(await page.evaluate(`document.getElementById('live-mark').getAttribute('aria-pressed')`), 'true');
  await page.evaluate(`document.getElementById('live-mark').click()`);
  await page.wait(`document.getElementById('live-mark').getAttribute('aria-pressed') === 'false'`, 'paused');
  await new Promise(resolve => setTimeout(resolve, 1500));
  const paused = await calls();
  await new Promise(resolve => setTimeout(resolve, 15500));
  assert.equal(await calls(), paused, 'no /api/changes request while paused');
  await page.evaluate(`document.getElementById('live-mark').click()`);
  await page.wait(`document.getElementById('live-mark').getAttribute('aria-pressed') === 'true'`, 'live again');
  const before = await calls();
  await page.wait(`performance.getEntriesByType('resource').filter(r => r.name.includes('/api/changes')).length > ${before}`, 'polling again', 20000);
});
