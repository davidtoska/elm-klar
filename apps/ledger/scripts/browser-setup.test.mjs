// S31 T5 products: a price is changed in the drawer and a new draft picks it up; the kind filter; a stale
// save offers the other version; sales reads only. C6 on the company form: field errors, unsaved typing,
// and a conflict settled field by field; the same on a customer, supplier, account and bill, where the other
// person changed a field this one did not. The exchange rates of a currency as a chart and a table.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, fill, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const INGRID = { email: 'ingrid.admin@ledger.example', password: 'ledger-admin-1' };
const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };
const SARA = { email: 'sara.sales@ledger.example', password: 'ledger-sales-1' };
const VERA = { email: 'vera.auditor@ledger.example', password: 'ledger-auditor-1' };

let app;
let page;
let anna;
let ingrid;

before(async () => {
  app = await startApp({ name: 'ledger' });
  anna = await sessionCookie(app.url, ANNA);
  ingrid = await sessionCookie(app.url, INGRID);
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  await signIn(page, app.url, ANNA, 'Dashboard');
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function open(address, heading) {
  await page.navigate(app.url + address);
  await page.wait(`document.querySelector('h1')?.textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loaded');
  await frames(page);
}

async function as(user) {
  await page.evaluate(`fetch('/api/session', { method: 'DELETE', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'out-' + Date.now() } }).then(() => true)`);
  await signIn(page, app.url, user, 'Dashboard');
}

async function shoot(name) {
  if (!process.env.LEDGER_SHOTS) return;
  for (const [width, height] of [[1280, 1000], [390, 1100]]) {
    await page.send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: false });
    await new Promise(done => setTimeout(done, 500));
    const picture = await page.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: true });
    fs.writeFileSync(path.join(process.env.LEDGER_SHOTS, `${name}-${width}.png`), Buffer.from(picture.data, 'base64'));
  }
  await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
  await new Promise(done => setTimeout(done, 500)); // the page settles at its width before the next click
  await frames(page);
}

// The server refuses a field it does not know, so an answer is not a body.
const without = (record, ...names) => Object.fromEntries(Object.entries(record).filter(([name]) => !names.includes(name)));

const drawerClosed = `!document.querySelector('[role=dialog]')`;

test('T5 a new price is saved in the drawer, and a new draft invoice picks it up', { timeout: 240000 }, async () => {
  const product = (await api(app.url, anna, 'GET', '/api/products?q=P-0001')).body.items[0];
  await open('/products', 'Products');
  await page.wait(`document.querySelectorAll('table tbody tr').length >= 20`, 'the products');
  assert.deepEqual(await checkPage(page), [], 'the list is clean');
  await shoot('products');
  await page.evaluate(`document.getElementById('product-${product.id}').click()`);
  await page.wait(`!!document.getElementById('product-form')`, 'the drawer');
  await page.wait(`(() => { const e = document.querySelector('#product-form input'); return e && e.value === 'P-0001'; })()`, 'the record in the form');
  assert.deepEqual(await checkPage(page), [], 'the drawer is clean');
  await shoot('product-drawer');
  await fill(page, 'Unit price', '1234.50');
  await click(page, 'button', 'Save');
  await page.wait(drawerClosed, 'the drawer is closed');
  await see(page, '1,234.50');
  await page.wait(`document.activeElement?.id === 'product-${product.id}'`, 'focus is back on the product');
  assert.equal((await api(app.url, anna, 'GET', '/api/products?q=P-0001')).body.items[0].unitPrice, 123450);

  await open('/invoices/new', 'New invoice');
  await page.wait(`!!document.querySelector('[id*="product"][role=combobox]')`, 'the product field');
  await page.evaluate(`document.querySelector('[id*="product"][role=combobox]').click()`);
  await page.send('Input.insertText', { text: 'P-0001' });
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.innerText.includes('P-0001') || o.innerText.includes(${JSON.stringify(product.name)}))`, 'the product is found');
  await page.evaluate(`[...document.querySelectorAll('[role=option]')].find(o => o.innerText.includes('P-0001') || o.innerText.includes(${JSON.stringify(product.name)})).click()`);
  await page.wait(`[...document.querySelectorAll('input')].some(i => i.value.replace(/[^0-9.]/g, '') === '1234.50')`, 'the new price on the line');
});

test('S31 a new product: the server refuses a taken number on its field, then it is saved; the filter narrows the list', { timeout: 240000 }, async () => {
  await open('/products', 'Products');
  await click(page, 'button', 'New product');
  await page.wait(`!!document.getElementById('product-form')`, 'the drawer');
  await fill(page, 'Product number', 'P-0001');
  await fill(page, 'Name in English', 'Mooring line');
  await fill(page, 'Unit', 'pcs');
  await fill(page, 'Unit price', '99');
  await page.evaluate(`[...document.querySelectorAll('#product-form [role=combobox]')][0].click()`);
  await page.wait(`document.querySelectorAll('[role=option]').length > 1`, 'the revenue accounts');
  await page.evaluate(`document.querySelectorAll('[role=option]')[1].click()`);
  await click(page, 'button', 'Save');
  await see(page, 'Another product already uses this number.');
  await fill(page, 'Product number', 'X-77');
  await click(page, 'button', 'Save');
  await page.wait(drawerClosed, 'saved');
  assert.equal((await api(app.url, anna, 'GET', '/api/products?q=X-77')).body.items[0].name, 'Mooring line');
  await page.navigate(app.url + '/products?rule=' + encodeURIComponent(JSON.stringify({ all: [{ field: 'kind', op: 'is', value: 'goods' }] })));
  const goods = (await api(app.url, anna, 'GET', '/api/products?kind=goods')).body.total;
  await page.wait(`document.body.innerText.includes('${goods}')`, 'the goods');
});

test('S31 a stale save is refused and offers the other version', { timeout: 240000 }, async () => {
  const p = (await api(app.url, anna, 'GET', '/api/products?q=X-77')).body.items[0];
  await open('/products?q=X-77', 'Products');
  await page.wait(`!!document.getElementById('product-${p.id}')`, 'the product');
  await page.evaluate(`document.getElementById('product-${p.id}').click()`);
  await page.wait(`!!document.getElementById('product-form')`, 'the drawer');
  const theirs = await api(app.url, ingrid, 'PUT', `/api/products/${p.id}`, { ...without(p, 'id', 'vatBp'), unitPrice: 5500 });
  assert.equal(theirs.status, 200, theirs.text);
  await fill(page, 'Unit price', '44');
  await click(page, 'button', 'Save');
  await see(page, 'Someone else changed this product');
  await click(page, 'button', 'Load their version');
  await page.wait(`[...document.querySelectorAll('#product-form input')].some(i => i.value.startsWith('55'))`, 'their price');
  await fill(page, 'Unit price', '44');
  await click(page, 'button', 'Save');
  await page.wait(drawerClosed, 'saved');
  assert.equal((await api(app.url, anna, 'GET', '/api/products?q=X-77')).body.items[0].unitPrice, 4400);
});

test('S31 the rates of a currency: a line and a table, and the page says they are made up', { timeout: 120000 }, async () => {
  await open('/admin/rates', 'Exchange rates');
  await see(page, 'made up for the demonstration');
  await page.wait(`!!document.querySelector('#rates-chart') && document.querySelectorAll('table tbody tr').length >= 30`, 'the chart and the days');
  assert.deepEqual(await checkPage(page), [], 'the page is clean');
  await shoot('rates');
  await page.evaluate(`[...document.querySelectorAll('[role=radio], input[type=radio], button')].find(e => (e.getAttribute('aria-label') || e.innerText || e.closest('label')?.innerText || '').trim() === 'USD').click()`);
  await see(page, 'NOK per USD');
});

test('C6 the company: errors on their fields, unsaved typing is guarded, a conflict is settled field by field', { timeout: 240000 }, async () => {
  await as(INGRID);
  await open('/admin/company', 'Company');
  assert.deepEqual(await checkPage(page), [], 'the page is clean');
  await fill(page, 'Bank account', '12345678904');
  await click(page, 'button', 'Save');
  await see(page, 'not a valid bank account number');
  await fill(page, 'Bank account', '12345678903');
  await fill(page, 'Address', 'Strandkaien 20');

  await page.evaluate(`document.querySelector('nav a[href="/customers"]').click()`);
  await page.wait(`!!document.querySelector('[role=dialog], [role=alertdialog]')`, 'the unsaved question');
  await page.evaluate(`[...document.querySelectorAll('[role=dialog] button, [role=alertdialog] button')].find(b => /stay|keep/i.test(b.innerText)).click()`);
  await page.wait(`!document.querySelector('[role=dialog], [role=alertdialog]') && location.pathname === '/admin/company'`, 'still here');

  const now = (await api(app.url, ingrid, 'GET', '/api/company')).body;
  const theirs = await api(app.url, ingrid, 'PUT', '/api/company', { ...without(now, 'vatRegistered'), address: 'Bryggen 1', invoiceTermsDays: 21 });
  assert.equal(theirs.status, 200, theirs.text);
  await click(page, 'button', 'Save');
  await see(page, 'Someone else changed the company');
  await shoot('company-conflict');
  await page.evaluate(`[...document.querySelectorAll('#company-conflict button, #company-conflict input[type=radio], #company-conflict [role=radio]')].find(e => /yours|your/i.test(e.innerText || e.getAttribute('aria-label') || e.closest('label')?.innerText || '')).click()`);
  await frames(page);
  await page.evaluate(`[...document.querySelectorAll('#company-conflict button')].filter(b => /apply|use/i.test(b.innerText) && b.getAttribute('aria-disabled') !== 'true').pop().click()`);
  await page.wait(`!document.getElementById('company-conflict-alert') && document.activeElement?.tagName === 'INPUT'`, 'the conflict is settled, the focus is in the form');
  await click(page, 'button', 'Save');
  await see(page, 'Saved');
  const saved = (await api(app.url, ingrid, 'GET', '/api/company')).body;
  assert.equal(saved.address, 'Strandkaien 20', 'the address typed here');
  assert.equal(saved.invoiceTermsDays, 21, 'the terms they changed are kept');
  await shoot('company');
});

// ledger-f1-1: what somebody else changed stands in the panel, whichever field it is, and survives the save.
async function settle({ address, heading, record, change, label, value, says }) {
  const before = (await api(app.url, anna, 'GET', record)).body;
  await open(address, heading);
  const theirs = await api(app.url, ingrid, 'PUT', record, change(before));
  assert.equal(theirs.status, 200, theirs.text);
  await fill(page, label, value);
  await click(page, 'button', 'Save');
  await page.wait(`!!document.querySelector('.klar-conflict-resolver')`, 'the panel');
  const panel = await page.evaluate(`document.querySelector('.klar-conflict-resolver').innerText`);
  for (const words of says) assert.ok(panel.includes(words), `"${words}" in the panel of ${address}: ${panel}`);
  await shoot('conflict-' + record.split('/').at(-2));
  await click(page, 'button', 'Apply resolved values');
  await page.wait(`!document.querySelector('.klar-conflict-resolver') && ['INPUT', 'TEXTAREA'].includes(document.activeElement?.tagName)`, 'the panel is gone and the focus is in the form');
  await click(page, 'button', 'Save');
  await page.wait(`location.pathname === ${JSON.stringify(address.replace('/edit', ''))}`, 'saved, on the page of the record');
  return (await api(app.url, anna, 'GET', record)).body;
}

const only = (record, ...names) => Object.fromEntries(names.map(name => [name, record[name]]));

test('ledger-f1-1: a conflict shows every field the other person changed, and keeps it', { timeout: 240000 }, async () => {
  await as(ANNA);
  const customer = await settle({ address: '/customers/3/edit', heading: 'Edit customer', record: '/api/customers/3', label: 'Name', value: 'Third Customer', says: ['City', 'Moss', 'Phone', '99887766'],
    change: c => ({ ...only(c, 'name', 'email', 'country', 'currency', 'vatNo', 'paymentDays', 'active', 'version', 'orgNo', 'address', 'postalCode', 'contactName', 'language', 'creditLimit', 'notes'), city: 'Moss', phone: '99887766' }) });
  assert.deepEqual(only(customer, 'name', 'city', 'phone'), { name: 'Third Customer', city: 'Moss', phone: '99887766' });

  const supplier = await settle({ address: '/suppliers/2/edit', heading: 'Edit supplier', record: '/api/suppliers/2', label: 'Name', value: 'Second Supplier', says: ['City', 'Bergen', 'Payment days', '21'],
    change: s => ({ ...only(s, 'name', 'country', 'orgNo', 'email', 'address', 'postalCode', 'currency', 'bankAccountNo', 'iban', 'defaultAccountId', 'defaultVatCode', 'active', 'version'), city: 'Bergen', paymentDays: 21 }) });
  assert.deepEqual(only(supplier, 'name', 'city', 'paymentDays'), { name: 'Second Supplier', city: 'Bergen', paymentDays: 21 });

  const account = await settle({ address: '/accounts/82/edit', heading: 'Edit account', record: '/api/accounts/82', label: 'Name (English)', value: 'Rent of offices', says: ['Active', 'Yes', 'No', 'Default VAT code'],
    change: a => ({ ...only(a, 'code', 'name', 'nameNb', 'kind', 'parentId', 'postable', 'version'), active: false, vatCode: '' }) });
  assert.deepEqual(only(account, 'name', 'active', 'vatCode'), { name: 'Rent of offices', active: false, vatCode: '' });

  const drafted = await api(app.url, anna, 'POST', '/api/bills', { supplierId: 1, supplierRef: 'F1-1', billDate: '2026-12-10', dueDate: '2027-01-09', memo: '', kid: '', version: 0, lines: [{ description: 'Paper', accountId: 85, vatCode: '1', net: 100000 }] });
  assert.equal(drafted.status, 201, drafted.text);
  const address = `/bills/${drafted.body.id}`;
  const bill = await settle({ address: address + '/edit', heading: 'Edit bill', record: '/api' + address, label: 'Note', value: 'Typed here', says: ['Bill date'],
    change: b => ({ ...only(b, 'supplierId', 'supplierRef', 'dueDate', 'memo', 'kid', 'version'), billDate: '2026-12-04', lines: b.lines.map(l => only(l, 'description', 'accountId', 'vatCode', 'net')) }) });
  assert.deepEqual(only(bill, 'billDate', 'dueDate', 'memo'), { billDate: '2026-12-04', dueDate: '2027-01-09', memo: 'Typed here' });
  assert.equal(bill.lines.length, 1);
});

test('S31 roles: sales reads products and has no company or rates; the auditor changes nothing', { timeout: 240000 }, async () => {
  await as(SARA);
  await open('/products', 'Products');
  await page.wait(`document.querySelectorAll('table tbody tr').length >= 20`, 'the products');
  assert.ok(await page.evaluate(`!document.getElementById('product-new') && !document.querySelector('[id^="product-"][type=button]')`), 'sales has no New and no Edit');
  assert.ok(await page.evaluate(`!document.querySelector('nav a[href="/admin/company"]') && !document.querySelector('nav a[href="/admin/rates"]')`), 'no entries for them');
  await as(VERA);
  await page.navigate(app.url + '/admin/company');
  await see(page, 'access');
  assert.ok(await page.evaluate(`!document.getElementById('company-form')`), 'the auditor sees no form');
  assert.deepEqual(problems(page, /401|403|409|422|Failed to load resource/), []);
});

test('S31 in Norwegian: the three screens and the drawer', { timeout: 240000 }, async () => {
  await as(INGRID);
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'nb-NO,nb' });
  await page.send('Emulation.setLocaleOverride');
  await page.send('Emulation.setLocaleOverride', { locale: 'nb-NO' });
  await open('/products', 'Produkter');
  await page.wait(`!!document.getElementById('product-new')`, 'the button');
  await page.evaluate(`document.getElementById('product-new').click()`);
  await see(page, 'Navn på norsk');
  assert.ok(!(await page.evaluate(`/Product number|Unit price|Revenue account/.test(document.body.innerText)`)), 'no English label');
  await open('/admin/company', 'Selskap');
  await see(page, 'To godkjenninger fra');
  await open('/admin/rates', 'Valutakurser');
  await see(page, 'Endring på en dag');
});
