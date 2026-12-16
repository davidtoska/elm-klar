// Browser cases for the invoice editor of slice S13: a draft made from the screen (J3), what a sales
// user does not see, and a conflict on a draft (C6). One server and one browser for the file; the
// clock is fixed by server.mjs (2026-12-13).
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, click, fill, frames, problems, see, sessionCookie, startApp } from './server.mjs';

const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };
const SARA = { email: 'sara.sales@ledger.example', password: 'ledger-sales-1' };

let app;
let page;
let cookie;

before(async () => {
  app = await startApp({ name: 'ledger' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  cookie = await sessionCookie(app.url, ANNA);
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function visit(path) {
  const pathname = new URL(app.url + path).pathname;
  await page.send('Page.navigate', { url: app.url + path });
  await page.wait(`location.pathname === ${JSON.stringify(pathname)} && document.readyState === 'complete'`, `the address ${path}`);
}

async function signInAt(path, user = ANNA) {
  await page.send('Network.clearBrowserCookies');
  await visit(path);
  await page.wait(`!!document.querySelector('input[type=email],input[autocomplete=username]')`, 'the sign-in form');
  await fill(page, 'Email', user.email);
  await fill(page, 'Password', user.password);
  await page.key('Enter');
  await page.wait(`document.querySelector('h1')`, 'a heading');
  await frames(page);
}

// Type into a searching select and click the option that carries the text.
async function pick(label, search, optionText) {
  await click(page, 'combobox', label);
  await page.send('Input.insertText', { text: search });
  await frames(page);
  const option = `Array.from(document.querySelectorAll('[role=option]')).find(e => e.textContent.includes(${JSON.stringify(optionText)}))`;
  await page.wait(`!!(${option})`, `the option ${optionText}`);
  const at = await page.evaluate(`(() => { const e = ${option}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...at, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...at, button: 'left', clickCount: 1 });
  await frames(page);
}

async function norwegianCustomer() {
  const customers = (await api(app.url, cookie, 'GET', '/api/customers?pageSize=10&country=NO')).body.items;
  return customers.find(c => c.currency === 'NOK' && c.active) || customers[0];
}

test('J3 draft: two lines, a product and a discount, saved from the screen; Edit and Copy to new draft on the page', { timeout: 60000 * 5 }, async () => {
  const customer = await norwegianCustomer();
  const product = (await api(app.url, cookie, 'GET', '/api/products?pageSize=5&active=true&kind=service')).body.items[0];
  assert.ok(product, 'the seed has products');
  await signInAt('/invoices/new');
  await page.wait(`!!document.querySelector('#invoice-form')`, 'the editor');
  await pick('Customer', customer.name.slice(0, 12), customer.name);
  await pick('Line 1, Product', product.sku, product.sku);
  await page.wait(`Array.from(document.querySelectorAll('input')).some(i => i.value === ${JSON.stringify(product.name)})`, 'the description from the product');
  await fill(page, 'Line 1, Quantity', '3');
  await fill(page, 'Line 1, Discount %', '10');
  await click(page, 'button', 'Add line');
  await fill(page, 'Line 2, Description', 'Travel expenses');
  await fill(page, 'Line 2, Unit price', '200');
  await see(page, 'Totals');
  await click(page, 'button', 'Save draft');
  await page.wait(`/^\\/invoices\\/\\d+$/.test(location.pathname)`, 'the draft page');
  const id = Number(await page.evaluate('location.pathname.split("/").pop()'));
  const saved = (await api(app.url, cookie, 'GET', `/api/invoices/${id}`)).body;
  assert.equal(saved.status, 'draft');
  assert.equal(saved.customerId, customer.id);
  assert.equal(saved.lines.length, 2);
  assert.equal(saved.lines[0].productId, product.id);
  assert.equal(saved.lines[0].quantity, 3);
  assert.equal(saved.lines[0].discountBp, 1000);
  assert.equal(saved.lines[0].net, Math.round(3 * product.unitPrice * 0.9) , 'net after the discount');
  await see(page, 'Copy to new draft');
  await click(page, 'link', 'Edit');
  await page.wait(`location.pathname === '/invoices/${id}/edit'`, 'the edit address');
  await page.wait(`Array.from(document.querySelectorAll('input')).some(i => i.value === 'Travel expenses')`, 'the saved line in the editor');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('S13 sales: Sara sees no account or VAT code column; Anna does', { timeout: 60000 * 4 }, async () => {
  await signInAt('/invoices/new', SARA);
  await page.wait(`!!document.querySelector('#invoice-form')`, 'the editor for Sara');
  await see(page, 'Unit price');
  assert.equal(await page.evaluate(`document.body.innerText.includes('Revenue account') || document.body.innerText.includes('VAT code')`), false, 'no account or VAT code for sales');
  await signInAt('/invoices/new', ANNA);
  await page.wait(`!!document.querySelector('#invoice-form')`, 'the editor for Anna');
  await see(page, 'Revenue account');
  await see(page, 'VAT code');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('C6 draft conflict: a change made meanwhile is reported and nothing is overwritten', { timeout: 60000 * 4 }, async () => {
  const customer = await norwegianCustomer();
  const made = (await api(app.url, cookie, 'POST', '/api/invoices', {
    customerId: customer.id, issueDate: '2026-12-10', currency: 'NOK', note: 'C6 mine',
    lines: [{ description: 'C6 vare', quantity: 1, unitPrice: 100000, vatBp: 2500 }],
  })).body;
  await signInAt(`/invoices/${made.id}/edit`);
  await page.wait(`Array.from(document.querySelectorAll('input')).some(i => i.value === 'C6 vare')`, 'the loaded line');
  const theirs = await api(app.url, cookie, 'PUT', `/api/invoices/${made.id}`, {
    customerId: customer.id, issueDate: '2026-12-10', currency: 'NOK', note: 'C6 theirs', version: made.version,
    lines: [{ description: 'C6 vare', quantity: 2, unitPrice: 100000, vatBp: 2500 }],
  });
  assert.equal(theirs.status, 200, theirs.text);
  await fill(page, 'Note', 'C6 mine');
  await click(page, 'button', 'Save draft');
  await see(page, 'Someone else changed this draft');
  assert.equal((await api(app.url, cookie, 'GET', `/api/invoices/${made.id}`)).body.note, 'C6 theirs', 'nothing was overwritten');
  await click(page, 'button', 'Reload');
  await page.wait(`Array.from(document.querySelectorAll('input')).some(i => i.value === 'C6 theirs')`, 'their note after the reload');
  assert.deepEqual(problems(page, /401|409|Failed to load resource/), []);
});
