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

// Click the visible button whose whole text is `text` inside an open dialog.
async function clickInDialog(text) {
  const target = `Array.from(document.querySelectorAll('[role=dialog] button,[role=alertdialog] button,dialog button')).find(b => b.textContent.trim() === ${JSON.stringify(text)} && b.getBoundingClientRect().width > 0)`;
  await page.wait(`!!(${target})`, `the dialog button ${text}`);
  const at = await page.evaluate(`(() => { const e = ${target}; const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...at, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...at, button: 'left', clickCount: 1 });
  await frames(page);
}

test('S13 delete draft: a button and a dialog; the draft is gone, and Sara cannot delete Anna\'s draft', { timeout: 60000 * 4 }, async () => {
  const customer = await norwegianCustomer();
  const draft = async () => (await api(app.url, cookie, 'POST', '/api/invoices', {
    customerId: customer.id, issueDate: '2026-12-10', currency: 'NOK', note: 'delete me',
    lines: [{ description: 'Delete vare', quantity: 1, unitPrice: 100000, vatBp: 2500 }],
  })).body;
  const mine = await draft();
  await signInAt(`/invoices/${mine.id}`);
  await click(page, 'button', 'Delete draft');
  await see(page, 'Delete the draft?');
  await clickInDialog('Delete');
  await page.wait(`location.pathname === '/invoices'`, 'the list after the delete');
  assert.equal((await api(app.url, cookie, 'GET', `/api/invoices/${mine.id}`)).status, 404, 'the draft is gone');
  // Sara may see Anna's draft but the server refuses her delete, and the dialog says so.
  const annas = await draft();
  await signInAt(`/invoices/${annas.id}`, SARA);
  await click(page, 'button', 'Delete draft');
  await clickInDialog('Delete');
  await page.wait(`document.querySelector('[role=dialog],[role=alertdialog],dialog')?.innerText.length > 40 && !document.body.innerText.includes('The draft is saved')`, 'the dialog stays open');
  assert.equal((await api(app.url, cookie, 'GET', `/api/invoices/${annas.id}`)).status, 200, 'the draft is still there');
});

test('S13 new customer: Create in the customer select opens a dialog; the customer made is chosen', { timeout: 60000 * 4 }, async () => {
  await signInAt('/invoices/new');
  await page.wait(`!!document.querySelector('#invoice-form')`, 'the editor');
  await click(page, 'combobox', 'Customer');
  await page.send('Input.insertText', { text: 'Brand New Customer AS' });
  await frames(page);
  const option = `Array.from(document.querySelectorAll('[role=option]')).find(e => e.textContent.includes('Create'))`;
  await page.wait(`!!(${option})`, 'the Create row');
  const at = await page.evaluate(`(() => { const e = ${option}; const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...at, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...at, button: 'left', clickCount: 1 });
  await frames(page);
  await see(page, 'New customer');
  await page.wait(`Array.from(document.querySelectorAll('input')).some(i => i.value === 'Brand New Customer AS')`, 'the typed name in the dialog');
  await clickInDialog('Create customer');

  await page.wait(`!document.body.innerText.includes('Create customer')`, 'the dialog closed');
  await page.wait(`document.body.innerText.includes('Brand New Customer AS')`, 'the customer chosen');
  const made = (await api(app.url, cookie, 'GET', '/api/customers?pageSize=5&q=Brand%20New%20Customer')).body.items;
  assert.equal(made.length, 1, 'one customer was made');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

// A customer that is no longer among the hits stays chosen, with its name, when the new customer is cancelled.
test('S13 new customer cancelled: the customer chosen before stays', { timeout: 60000 * 4 }, async () => {
  // the select's first 25 customers go by name, so this one is found only by searching
  const customer = (await api(app.url, cookie, 'POST', '/api/customers', { name: 'Zz Last In The List AS', email: 'zz@example.com', country: 'NO', currency: 'NOK', paymentDays: 30, language: 'nb' })).body;
  assert.ok(customer.number, 'a customer');
  await signInAt('/invoices/new');
  await page.wait(`!!document.querySelector('#invoice-form')`, 'the editor');
  await pick('Customer', customer.number, customer.name);
  await pick('Customer', 'Nobody Yet AS', 'Create');
  await page.wait(`Array.from(document.querySelectorAll('[role=dialog] input')).some(i => i.value === 'Nobody Yet AS')`, 'the typed name in the dialog');
  await page.key('Escape');
  await page.wait(`!document.querySelector('[role=dialog]')`, 'the dialog closed');
  await page.wait(`document.querySelector('#invoice-form').innerText.includes(${JSON.stringify(customer.name)}) || Array.from(document.querySelectorAll('#invoice-form input')).some(i => i.value.includes(${JSON.stringify(customer.name)}))`, 'the customer chosen before');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

// J11: the editor in Norwegian and dark mode. The totals card is checked against the saved invoice.
test('J11 Norwegian and dark: the editor and its totals card agree with the saved invoice', { timeout: 60000 * 5 }, async () => {
  const customer = await norwegianCustomer();
  const product = (await api(app.url, cookie, 'GET', '/api/products?pageSize=5&active=true&kind=service')).body.items[0];
  const set = await api(app.url, cookie, 'PUT', '/api/preferences', { locale: 'nb', mode: 'dark', density: 'comfortable' });
  assert.equal(set.status, 200, set.text);
  try {
    await signInAt('/invoices/new');
    await page.wait(`!!document.querySelector('#invoice-form')`, 'the editor');
    await see(page, 'Legg til linje');
    const dark = `(() => { const m = getComputedStyle(document.body).backgroundColor.match(/\\d+/g).map(Number); return (m[0] + m[1] + m[2]) / 3 < 100; })()`;
    assert.ok(await page.evaluate(dark), 'the editor is dark');
    await pick('Kunde', customer.name.slice(0, 12), customer.name);
    await pick('Linje 1, Produkt', product.sku, product.sku);
    await fill(page, 'Linje 1, Antall', '3');
    await fill(page, 'Linje 1, Rabatt %', '10');
    await click(page, 'button', 'Legg til linje');
    await fill(page, 'Linje 2, Beskrivelse', 'Reise');
    await fill(page, 'Linje 2, Enhetspris', '333,33');
    await see(page, 'Totalt');
    const card = await page.evaluate(`document.querySelector('#invoice-totals').innerText`);
    assert.match(card, /\d[\d\s ]*,\d\d/, 'amounts with a comma: ' + card);
    assert.doesNotMatch(card, /\d\.\d\d\b/, 'no decimal point');
    await click(page, 'button', 'Lagre utkast');
    await page.wait(`/^\\/invoices\\/\\d+$/.test(location.pathname)`, 'the draft page');
    const id = Number(await page.evaluate('location.pathname.split("/").pop()'));
    const saved = (await api(app.url, cookie, 'GET', `/api/invoices/${id}`)).body;
    // The card's grand total is the saved gross: the same figure, in minor units, in the card's own text.
    const digits = s => s.replace(/[^\d]/g, '');
    const total = card.split('\n').map(l => l.trim()).filter(Boolean);
    const grandLine = total[total.indexOf('Totalt') + 1];
    assert.equal(digits(grandLine), String(saved.net + saved.vat), `the card says ${grandLine}, the invoice has ${saved.net + saved.vat}`);
    assert.ok(await page.evaluate(dark), 'the invoice page is dark');
    assert.deepEqual(problems(page, /401|Failed to load resource/), []);
  } finally {
    await api(app.url, cookie, 'PUT', '/api/preferences', { locale: 'en', mode: 'light', density: 'comfortable' });
  }
});
