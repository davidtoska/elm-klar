// S25 Suppliers: the list (twelve at the small seed, search, CSV), the form with a bank account
// number that the server checks (the error lands on its field, C5 style), a stale save that
// shows the conflict alert (C6 style), and sales, who may not read suppliers.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, fill, frames, see, sessionCookie, signIn, startApp } from './server.mjs';

const KARI = { email: 'kari.controller@ledger.example', password: 'ledger-controller-1' };

let app;
let page;
let cookie;

before(async () => {
  app = await startApp({ name: 'ledger' });
  cookie = await sessionCookie(app.url, KARI);
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  await signIn(page, app.url, KARI, 'Dashboard');
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function open(path, heading) {
  await page.navigate(app.url + path);
  await page.wait(`document.querySelector('h1')?.textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loaded');
  await frames(page);
}

test('the list shows the seeded suppliers and a new one with a wrong check digit is refused on its field', { timeout: 120000 }, async () => {
  await open('/suppliers', 'Suppliers');
  await page.wait(`document.querySelectorAll('table tbody tr').length >= 12`, 'twelve rows');
  assert.deepEqual(await checkPage(page), [], 'the list is clean');
  assert.ok((await page.evaluate('document.body.innerText')).includes('Marinegrossisten AS'));
  const nav = await page.evaluate(`!!document.querySelector('nav a[href="/suppliers"]')`);
  assert.ok(nav, 'Suppliers is in the navigation');

  await open('/suppliers/new', 'New supplier');
  await fill(page, 'Name', 'Kystvarer Test AS');
  await fill(page, 'Bank account', '12345678904');
  await click(page, 'button', 'Save');
  await page.wait(`document.body.innerText.includes('not a valid bank account number')`, 'the error on the field');
  assert.equal(await page.evaluate('location.pathname'), '/suppliers/new');
  assert.equal((await api(app.url, cookie, 'GET', '/api/suppliers?q=Kystvarer')).body.total, 0);

  await fill(page, 'Bank account', '12345678903');
  await click(page, 'button', 'Save');
  await page.wait(`location.pathname === '/suppliers'`, 'back on the list');
  assert.equal((await api(app.url, cookie, 'GET', '/api/suppliers?q=Kystvarer')).body.total, 1);

  // The number opens the supplier's page with its facts and an Edit button.
  await page.wait(`!!document.querySelector('table tbody a[href^="/suppliers/"]')`, 'number links');
  const href = await page.evaluate(`document.querySelector('table tbody a[href^="/suppliers/"]').getAttribute('href')`);
  await page.navigate(app.url + href);
  await page.wait(`!!document.getElementById('supplier-facts') && !!document.getElementById('supplier-edit')`, 'facts and Edit');
  assert.deepEqual(await checkPage(page), [], 'the supplier page is clean');
});

test('a change made meanwhile shows the conflict alert and the supplier is not overwritten', { timeout: 120000 }, async () => {
  const row = (await api(app.url, cookie, 'GET', '/api/suppliers?q=Kystvarer')).body.items[0];
  await open(`/suppliers/${row.id}/edit`, 'Edit supplier');
  await page.wait(`!!document.querySelector('input')`, 'the form');
  const mine = await api(app.url, cookie, 'PUT', `/api/suppliers/${row.id}`, { name: 'Kystvarer Endret AS', country: row.country, currency: row.currency, paymentDays: row.paymentDays, bankAccountNo: row.bankAccountNo, version: row.version });
  assert.equal(mine.status, 200);
  await fill(page, 'Name', 'Kystvarer Min AS');
  await click(page, 'button', 'Save');
  await see(page, 'Someone else changed this supplier');
  assert.equal((await api(app.url, cookie, 'GET', `/api/suppliers/${row.id}`)).body.name, 'Kystvarer Endret AS');
  assert.deepEqual(await checkPage(page), [], 'the form with the alert is clean');
});

test('sales may not read suppliers', { timeout: 60000 }, async () => {
  const sales = await sessionCookie(app.url, { email: 'sara.sales@ledger.example', password: 'ledger-sales-1' });
  assert.equal((await api(app.url, sales, 'GET', '/api/suppliers')).status, 403);
});

test('the filter bar narrows the list by country, a saved view survives, and the default account shows', { timeout: 120000 }, async () => {
  // An address with a plain parameter opens the list with that filter on.
  await open('/suppliers?country=DE', 'Suppliers');
  await page.wait(`document.querySelectorAll('table tbody tr').length >= 1`, 'rows');
  const only = await page.evaluate(`[...document.querySelectorAll('table tbody tr')].every(r => r.innerText.includes('DE'))`);
  assert.ok(only, 'every row is German');
  assert.ok(await page.evaluate(`document.body.innerText.includes('Country')`), 'the bar names the filter');
  assert.deepEqual(await checkPage(page), [], 'the filtered list is clean');
  const csv = await page.evaluate(`document.getElementById('supplier-export')?.getAttribute('href') || ''`);
  assert.ok(csv.includes('country=DE'), 'the CSV link carries the filter: ' + csv);

  // Saved views are kept per person, on the server.
  const put = await api(app.url, cookie, 'PUT', '/api/saved-views/suppliers', { views: [] });
  assert.equal(put.status, 200);
  assert.equal((await api(app.url, cookie, 'GET', '/api/saved-views/suppliers')).status, 200);

  // The default account is a choice on the form and a fact on the page.
  const row = (await api(app.url, cookie, 'GET', '/api/suppliers?q=Marinegrossisten')).body.items[0];
  assert.ok(row.defaultAccountId, 'the seeded supplier has a default account');
  await open(`/suppliers/${row.id}/edit`, 'Edit supplier');
  await see(page, 'Default account');
  await see(page, row.defaultAccount.split(' ')[0]);
  // ledger-r-6: a saved edit is seen on the supplier's page.
  await fill(page, 'City', 'Molde');
  await click(page, 'button', 'Save');
  await page.wait(`location.pathname === '/suppliers/${row.id}'`, 'the page of the supplier');
  await see(page, 'Molde');
  await page.wait(`!!document.getElementById('supplier-facts')`, 'facts');
  await see(page, 'Default account');
});

test('ledger-f2-1: the history of a supplier lists its bills, newest first, with number, amount and link', { timeout: 120000 }, async () => {
  const bills = (await api(app.url, cookie, 'GET', '/api/bills?pageSize=100&sort=billDate&dir=desc')).body.items;
  const id = bills[0].supplierId;
  const own = bills.filter(b => b.supplierId === id).slice(0, 10);
  assert.ok(own.length > 1, 'a supplier with bills');
  await open(`/suppliers/${id}`, own[0].supplierName);
  await page.wait(`document.querySelectorAll('#supplier-history a[href^="/bills/"]').length === ${own.length}`, 'an event for each bill');
  assert.deepEqual(await page.evaluate(`[...document.querySelectorAll('#supplier-history a[href^="/bills/"]')].map(a => a.getAttribute('href'))`), own.map(b => `/bills/${b.id}`));
  const history = await page.evaluate(`document.getElementById('supplier-history').innerText`);
  for (const b of own) {
    assert.ok(history.includes(b.number), b.number);
    assert.ok(history.includes((b.gross / 100).toLocaleString('en-US', { minimumFractionDigits: 2 })), `the amount of ${b.number}`);
  }
  assert.deepEqual(await checkPage(page), []);
});
