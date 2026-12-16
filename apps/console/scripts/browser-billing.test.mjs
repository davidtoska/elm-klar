// Browser cases for the invoices of Console (S19): the list with its totals line and CSV (C15), an
// invoice and its printed form under print media (Norwegian with MVA; English for a Swedish
// buyer), and the member's route (Kari reads her own invoice and gets Not found for another
// organisation's). One server and one browser for the file. Nothing here reaches an outside address.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, frames, see, sessionCookie, signIn, startApp } from './server.mjs';

const JONAS = { email: 'jonas@fjordbase.example', password: 'console-billing-1' };
const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };

let app;
let page;
let cookie;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  cookie = await sessionCookie(app.url, JONAS);
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.wait(`!window.__old && document.readyState === 'complete'`, `the page at ${path}`);
}

async function signedInAs(who, name) {
  await page.send('Network.clearBrowserCookies');
  await open('/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, who);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(name)}) && !document.querySelector('#sign-in')`, 'the shell with the name');
}

async function heading(text) {
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim().includes(${JSON.stringify(text)})`, `the heading ${text}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loading to end');
  await frames(page);
}

test('C15 invoices: the totals line equals the API totals and the CSV has one line per invoice', { timeout: 300000 }, async () => {
  await signedInAs(JONAS, 'Jonas Berg');
  await open('/invoices');
  await heading('Invoices');
  await page.wait(`document.querySelectorAll('#invoice-totals [data-currency]').length > 0`, 'the totals line');
  const list = (await api(app.url, cookie, 'GET', '/api/invoices?pageSize=25&sort=issued&dir=desc')).body;
  assert.ok(list.total > 0, 'the seed has invoices');
  assert.ok(list.totals.length > 0, 'the answer has totals');
  const shown = await page.evaluate(`Array.from(document.querySelectorAll('#invoice-totals [data-currency]')).map(e => ({ currency: e.dataset.currency, totalMinor: Number(e.dataset.totalMinor), netMinor: Number(e.dataset.netMinor), remainingMinor: Number(e.dataset.remainingMinor) }))`);
  const byCurrency = list.totals.map(t => ({ currency: t.currency, totalMinor: t.totalMinor, netMinor: t.netMinor, remainingMinor: t.remainingMinor }));
  const sort = rows => [...rows].sort((a, b) => a.currency.localeCompare(b.currency));
  assert.deepEqual(sort(shown), sort(byCurrency), 'the line above the list is the API totals, per currency');
  assert.deepEqual(await checkPage(page), [], 'the list passes the page checks');
  await page.wait(`!!document.querySelector('#invoices-export')`, 'the export link');
  const href = await page.evaluate(`document.querySelector('#invoices-export').getAttribute('href')`);
  assert.match(href, /^\/api\/invoices\/export\.csv/);
  const [type, text] = await page.evaluate(`fetch(${JSON.stringify(href)}).then(async r => [r.headers.get('content-type'), await r.text()])`);
  assert.match(type, /^text\/csv/);
  assert.equal(text.split('\n').filter(line => line.trim() !== '').length, list.total + 1, 'a header and one line per invoice');
});

test('B1 an invoice opens from the list and prints in the language of its buyer', { timeout: 300000 }, async () => {
  const nordlys = (await api(app.url, cookie, 'GET', '/api/tenants?q=nordlys&pageSize=1')).body.items[0];
  const mine = (await api(app.url, cookie, 'GET', `/api/invoices?tenant=${nordlys.id}&pageSize=1&sort=issued&dir=desc`)).body.items[0];
  assert.ok(mine, 'Nordlys has an invoice');
  await open(`/invoices/${mine.id}`);
  await heading(mine.number);
  await see(page, 'Invoice lines');
  assert.deepEqual(await checkPage(page), [], 'the invoice passes the page checks');
  await page.evaluate(`document.querySelector('#invoice-print').click()`);
  await page.wait(`!!document.querySelector('#print-invoice')`, 'the printed invoice');
  await see(page, 'Faktura');
  await see(page, 'MVA 25 %');
  await see(page, 'Org.nr.');
  await page.emulateMedia('print');
  assert.equal(await page.evaluate(`getComputedStyle(document.querySelector('#invoice-print-now')).display`), 'none', 'the button is not printed');
  assert.ok(await page.evaluate(`document.body.innerText.includes('MVA 25 %')`), 'the document is still there under print media');
  await page.emulateMedia('screen');

  const swedish = (await api(app.url, cookie, 'GET', '/api/invoices?currency=SEK&pageSize=1')).body.items[0];
  if (swedish) {
    await open(`/print/tenants/${swedish.tenantId}/invoices/${swedish.id}`);
    await page.wait(`!!document.querySelector('#print-invoice')`, 'the printed invoice of a Swedish buyer');
    await see(page, 'Invoice');
    await see(page, 'VAT 0 %');
    assert.ok(!(await page.evaluate(`document.body.innerText.includes('Faktura') || document.body.innerText.includes('MVA 25')`)), 'an English invoice is not in Norwegian (the seller\'s own number says MVA)');
  }
});

test('B2 a member reads her own invoice through the organisation route and not another one\'s', { timeout: 300000 }, async () => {
  const nordlys = (await api(app.url, cookie, 'GET', '/api/tenants?q=nordlys&pageSize=1')).body.items[0];
  const mine = (await api(app.url, cookie, 'GET', `/api/invoices?tenant=${nordlys.id}&pageSize=1`)).body.items[0];
  const other = (await api(app.url, cookie, 'GET', '/api/invoices?pageSize=100')).body.items.find(i => i.tenantId !== nordlys.id);
  assert.ok(mine && other, 'two organisations have invoices');
  await signedInAs(KARI, 'Kari Nordmann');
  await open(`/tenants/${nordlys.id}/billing`);
  await heading('Billing');
  await see(page, 'Subscription');
  await see(page, 'Upcoming invoice');
  await see(page, mine.number);
  await open(`/tenants/${nordlys.id}/invoices/${mine.id}`);
  await heading(mine.number);
  await open(`/tenants/${nordlys.id}/invoices/${other.id}`);
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim() === 'Not found'`, 'Not found for another organisation\'s invoice');
});
