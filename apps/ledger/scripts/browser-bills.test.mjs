// S26 Bills: Anna enters and submits a bill (through the API); Kari opens the list, filters by
// status, opens the bill and approves it (posting it to accounts payable); the author's Approve is
// disabled and the API answers 403; the entry form opens clean.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, fill, frames, see, sessionCookie, signIn, startApp } from './server.mjs';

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

async function pick(label, search, optionText) {
  await click(page, 'combobox', label);
  if (search) await page.send('Input.insertText', { text: search });
  await frames(page);
  const option = `Array.from(document.querySelectorAll('[role=option]')).find(e => e.textContent.includes(${JSON.stringify(optionText)}))`;
  await page.wait(`!!(${option})`, `the option ${optionText}`);
  const at = await page.evaluate(`(() => { const e = ${option}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...at, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...at, button: 'left', clickCount: 1 });
  await frames(page);
}

test('the form fills the account from the supplier, saves a draft, and the supplier page lists the bill', { timeout: 120000 }, async () => {
  const supplier = (await api(app.url, anna, 'GET', '/api/suppliers?q=Marinegrossisten')).body.items[0];
  assert.ok(supplier.defaultAccountId, 'the supplier has a default account');
  await open('/bills/new', 'New bill');
  await page.wait(`!!document.getElementById('bill-form')`, 'the form');
  await pick('Supplier', '', supplier.number);
  await fill(page, 'Supplier invoice number', 'UI-2001');
  await fill(page, 'Line 1, Description', 'Rope and shackles');
  await fill(page, 'Line 1, Amount', '1000');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(supplier.defaultAccount.split(' ')[0])})`, 'the default account is chosen');
  await click(page, 'button', 'Save draft');
  await page.wait(`/^\\/bills\\/\\d+$/.test(location.pathname)`, 'on the bill page');
  await see(page, 'Draft');
  const saved = (await api(app.url, anna, 'GET', '/api/bills?q=UI-2001')).body.items[0];
  assert.equal(saved.supplierId, supplier.id);
  assert.equal(saved.status, 'draft');
  assert.equal(saved.net, 100000);
  await open(`/suppliers/${supplier.id}`, supplier.name);
  await page.wait(`!!document.getElementById('supplier-bills')`, 'the bills card');
  await page.wait(`document.getElementById('supplier-bills').querySelectorAll('tbody tr').length >= 1`, 'a bill row');
  await page.wait(`!!document.getElementById('supplier-history')`, 'the history card');
  assert.deepEqual(await checkPage(page), [], 'the supplier page is clean');
});
