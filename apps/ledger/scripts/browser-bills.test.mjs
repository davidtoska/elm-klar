// S26 Bills: Anna enters and submits a bill (through the API); Kari opens the list, filters by
// status, opens the bill and approves it (posting it to accounts payable); the author's Approve is
// disabled and the API answers 403; the entry form opens clean.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, frames, see, sessionCookie, signIn, startApp } from './server.mjs';

const KARI = { email: 'kari.controller@ledger.example', password: 'ledger-controller-1' };
const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };

let app;
let page;
let anna;
let billId;

before(async () => {
  app = await startApp({ name: 'ledger' });
  anna = await sessionCookie(app.url, ANNA);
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

test('a submitted bill is listed, opened and approved by someone other than its author', { timeout: 120000 }, async () => {
  const supplier = (await api(app.url, anna, 'GET', '/api/suppliers?pageSize=1&sort=name')).body.items[0];
  const account = (await api(app.url, anna, 'GET', '/api/accounts?kind=expense&postable=true&active=true&pageSize=1&sort=code')).body.items[0];
  const made = await api(app.url, anna, 'POST', '/api/bills', {
    supplierId: supplier.id, supplierRef: 'BT-1001', billDate: '2026-12-10', dueDate: '2026-12-30', memo: 'Browser bill',
    lines: [{ description: 'Office chairs', accountId: account.id, vatCode: '1', net: 80000 }],
  });
  assert.equal(made.status, 201, made.text);
  billId = made.body.id;
  assert.equal((await api(app.url, anna, 'POST', `/api/bills/${billId}/submit`, {})).status, 200);
  assert.equal((await api(app.url, anna, 'POST', `/api/bills/${billId}/approve`, {})).status, 403, 'Anna lacks bill.approve');

  await open('/bills?status=submitted', 'Bills');
  await page.wait(`document.querySelectorAll('table tbody tr').length >= 1`, 'a row');
  assert.ok(await page.evaluate(`document.body.innerText.includes('Awaiting approval')`), 'status badge');
  assert.ok(await page.evaluate(`!!document.querySelector('nav a[href="/bills"]')`), 'Bills is in the navigation');
  assert.deepEqual(await checkPage(page), [], 'the list is clean');

  await open(`/bills/${billId}`, made.body.number);
  await page.wait(`!!document.getElementById('bill-facts') && !!document.getElementById('bill-approve')`, 'facts and Approve');
  assert.deepEqual(await checkPage(page), [], 'the bill page is clean');
  await page.click('#bill-approve');
  await see(page, 'Approved');
  const done = (await api(app.url, anna, 'GET', `/api/bills/${billId}`)).body;
  assert.equal(done.status, 'approved');
  assert.ok(done.entryId, 'posted to the journal');
});

test('the form opens clean and a duplicate supplier invoice number is refused on its field', { timeout: 120000 }, async () => {
  await open('/bills/new', 'New bill');
  await page.wait(`!!document.getElementById('bill-form')`, 'the form');
  assert.deepEqual(await checkPage(page), [], 'the form is clean');
  const supplier = (await api(app.url, anna, 'GET', '/api/suppliers?pageSize=1&sort=name')).body.items[0];
  const account = (await api(app.url, anna, 'GET', '/api/accounts?kind=expense&postable=true&active=true&pageSize=1&sort=code')).body.items[0];
  const dup = await api(app.url, anna, 'POST', '/api/bills', {
    supplierId: supplier.id, supplierRef: 'BT-1001', billDate: '2026-12-10', dueDate: '2026-12-30',
    lines: [{ description: 'Again', accountId: account.id, net: 1000 }],
  });
  assert.equal(dup.status, 422);
  assert.ok(dup.body.fields.supplierRef, 'the duplicate lands on its field');
});
