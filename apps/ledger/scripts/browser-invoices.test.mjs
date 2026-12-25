// Browser cases for the invoices of slice S12: issue with number and KID, the print document,
// bulk issue over "all matching" on the server, and the full credit note (J4). One server and one
// browser for the file; the clock is fixed by server.mjs (2026-12-13).
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, fill, frames, problems, see, sessionCookie, shoot, startApp } from './server.mjs';

const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };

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

async function signInAt(path) {
  await page.send('Network.clearBrowserCookies');
  await visit(path);
  await page.wait(`!!document.querySelector('input[type=email],input[autocomplete=username]')`, 'the sign-in form');
  await fill(page, 'Email', ANNA.email);
  await fill(page, 'Password', ANNA.password);
  await page.key('Enter');
  await page.wait(`document.querySelector('h1')`, 'a heading');
  await frames(page);
}

async function firstCustomer() {
  const customers = (await api(app.url, cookie, 'GET', '/api/customers?pageSize=5&country=NO')).body.items;
  return customers.find(c => c.currency === 'NOK') || customers[0];
}

async function newDraft(note, price = 100000, customerOf) {
  const customer = customerOf || await firstCustomer();
  const draft = await api(app.url, cookie, 'POST', '/api/invoices', {
    customerId: customer.id, issueDate: '2026-12-10', currency: 'NOK', note,
    lines: [{ description: `${note} vare`, quantity: 1, unitPrice: price, vatBp: 2500 }],
  });
  assert.equal(draft.status, 201, draft.text);
  return draft.body;
}

test('S12 issue: a draft gets a number and a KID, and its page shows both', { timeout: 60000 * 4 }, async () => {
  const draft = await newDraft('S12 utsted');
  await signInAt(`/invoices/${draft.id}`);
  await click(page, 'button', 'Issue invoice');
  await page.wait(`document.body.innerText.includes('Issue the invoice?')`, 'the confirmation');
  await see(page, 'Debit 1500 Accounts receivable');
  await click(page, 'button', 'Post and issue');
  await page.wait(`/^INV-\\d{6}$/.test(document.querySelector('h1').textContent.trim())`, 'the invoice number as heading');
  const issued = (await api(app.url, cookie, 'GET', `/api/invoices/${draft.id}`)).body;
  assert.equal(issued.status, 'issued');
  assert.equal(issued.kid.length, 14);
  await see(page, issued.kid);
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('S12 actions: a disabled action stays focusable and says why; the status diagram has no enabled button', { timeout: 60000 * 4 }, async () => {
  const draft = await newDraft('S12 handlinger');
  await signInAt(`/invoices/${draft.id}`);
  await page.wait(`!!document.querySelector('#invoice-print')`, 'the print action');
  assert.equal(await page.evaluate(`document.querySelector('#invoice-print').getAttribute('aria-disabled')`), 'true');
  const tip = await page.evaluate(`(() => { const d = document.querySelector('#invoice-print').getAttribute('aria-describedby');
    return d ? (document.getElementById(d)?.textContent || '') : ''; })()`);
  assert.match(tip, /Issue it first/);
  await see(page, 'Life cycle');
  const enabled = await page.evaluate(`Array.from(document.querySelectorAll('#invoice-status button')).filter(b => !b.disabled && b.getAttribute('aria-disabled') !== 'true').length`);
  assert.equal(enabled, 0, 'the diagram draws no enabled button');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('S12 payment: the modal names the bank account and the payment lands on it', { timeout: 60000 * 4 }, async () => {
  const draft = await newDraft('S12 betaling', 40000);
  const issued = (await api(app.url, cookie, 'POST', `/api/invoices/${draft.id}/issue`, {})).body;
  await signInAt(`/invoices/${issued.id}`);
  await click(page, 'button', 'Register payment');
  await page.wait(`!!document.querySelector('#payment-form')`, 'the payment modal');
  await see(page, '1920');
  await page.evaluate(`document.querySelector('#payment-form button[type=submit]').click()`);
  await page.wait(`!document.querySelector('#payment-form')`, 'the modal closes');
  const after = (await api(app.url, cookie, 'GET', `/api/invoices/${issued.id}`)).body;
  assert.equal(after.status, 'paid');
  assert.equal(after.payments.length, 1);
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('C4 list: page, search and sort live in the address and survive a reload', { timeout: 60000 * 4 }, async () => {
  const second = await api(app.url, cookie, 'GET', '/api/invoices?page=2&pageSize=25');
  assert.equal(second.status, 200);
  const wanted = second.body.items.find(i => i.number).number;
  await signInAt('/invoices?page=2');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(wanted)})`, `row ${wanted} of page 2`);
  assert.match(await page.evaluate('location.search'), /page=2/, 'the address says page 2');
  await page.send('Page.reload');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(wanted)})`, `row ${wanted} after a reload`);
  assert.match(await page.evaluate('location.search'), /page=2/, 'a reload keeps page 2');
  const word = second.body.items[0].customerName.split(/\s+/)[0];
  const found = await api(app.url, cookie, 'GET', `/api/invoices?page=1&pageSize=25&q=${encodeURIComponent(word)}`);
  const hit = found.body.items.find(i => i.number).number;
  await page.evaluate(`document.querySelector('input[type=search], input[placeholder="Search the books"]').focus()`);
  await page.send('Input.insertText', { text: word });
  await page.wait(`location.search.includes('search=')`, 'the search in the address');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(hit)})`, 'a hit');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('S12 tiles and bulk: "issue drafts" over all matching, one row taken out', { timeout: 60000 * 5 }, async () => {
  const customer = await firstCustomer();
  const before = (await api(app.url, cookie, 'GET', `/api/invoices?status=draft&customerId=${customer.id}&pageSize=100`)).body.total;
  for (let i = 0; i < 27; i++) await newDraft(`S12 bulk ${i}`, 10000, customer);
  const total = before + 27;
  await signInAt(`/invoices?status=draft&customerId=${customer.id}`);
  for (const id of ['invoice-tile-outstanding', 'invoice-tile-overdue', 'invoice-tile-drafts', 'invoice-tile-issued'])
    await page.wait(`!!document.getElementById('${id}') && !/loading/i.test(document.getElementById('${id}').innerText)`, `the tile ${id}`);
  await page.wait(`!!document.querySelector('[role=checkbox], input[type=checkbox]')`, 'row checkboxes');
  await page.evaluate(`(document.querySelector('thead input[type=checkbox], [role=columnheader] input[type=checkbox]')).click()`);
  await click(page, 'button', `Select all ${total}`);
  await see(page, 'Issue drafts');
  // take one row out again
  await page.evaluate(`(document.querySelector('tbody input[type=checkbox], [role=row] input[type=checkbox]:not([aria-label*="all" i])')).click()`);
  await frames(page);
  await click(page, 'button', 'Issue drafts');
  await see(page, 'Issue every draft that matches the list?');
  await click(page, 'button', 'Issue now');
  await page.wait(`!!document.getElementById('invoice-bulk-result')`, 'the result');
  const left = (await api(app.url, cookie, 'GET', `/api/invoices?status=draft&customerId=${customer.id}&pageSize=100`)).body.total;
  assert.equal(left, 1, 'only the row that was taken out is still a draft');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('S12 print: no navigation, the seller, the KID and the gross; the button is hidden under print media', { timeout: 60000 * 4 }, async () => {
  const draft = await newDraft('S12 utskrift', 200000);
  const issued = (await api(app.url, cookie, 'POST', `/api/invoices/${draft.id}/issue`, {})).body;
  await signInAt(`/print/invoice/${issued.id}`);
  await page.wait(`document.body.innerText.includes('Foretaksregisteret')`, 'the document');
  const text = await page.evaluate('document.body.innerText');
  assert.match(text, /Org\.nr\. NO 923 456 783 MVA/);
  assert.ok(text.includes(issued.kid), 'the KID is printed');
  assert.match(text, /2\s500,00/, 'the gross in the customer language (Norwegian)');
  assert.ok(await page.evaluate(`!document.querySelector('nav') && !document.querySelector('[role=navigation]')`), 'no navigation');
  await page.send('Emulation.setEmulatedMedia', { media: 'print' });
  assert.equal(await page.evaluate(`getComputedStyle(document.querySelector('.print-hide')).display`), 'none');
  await page.send('Emulation.setEmulatedMedia', { media: '' });
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('S12 bulk issue: all matching drafts of a customer except one', { timeout: 60000 * 3 }, async () => {
  const a = await newDraft('S12 bulk a');
  const b = await newDraft('S12 bulk b');
  const result = await api(app.url, cookie, 'POST', '/api/invoices/bulk/issue', { ids: [a.id, b.id] });
  assert.equal(result.status, 200, result.text);
  assert.equal(result.body.issued, 2);
  const again = await api(app.url, cookie, 'POST', '/api/invoices/bulk/issue', { ids: [a.id] });
  assert.equal(again.body.results[0].code, 'notDraft');
});

test('J4 credit in full: the credit note links to the invoice and back, and receivables are released', { timeout: 60000 * 4 }, async () => {
  const draft = await newDraft('S12 kreditt', 50000);
  const issued = (await api(app.url, cookie, 'POST', `/api/invoices/${draft.id}/issue`, {})).body;
  await signInAt(`/invoices/${issued.id}`);
  await page.click('#invoice-credit-action');
  await see(page, 'New credit note');
  await page.wait(`!!document.getElementById('credit-next')`, 'the lines, with all that remains');
  await page.click('#credit-next');
  await fill(page, 'Reason', 'J4 feil vare');
  await page.click('#credit-next');
  await see(page, 'Credit note net');
  await click(page, 'button', 'Create credit note');
  await page.wait(`location.pathname !== '/invoices/${issued.id}' && /^\\/invoices\\/\\d+$/.test(location.pathname)`, 'the credit note page');
  await page.wait(`/^CN-\\d{6}$/.test(document.querySelector('h1').textContent.trim())`, 'the credit note number');
  await see(page, 'Original invoice');
  const original = (await api(app.url, cookie, 'GET', `/api/invoices/${issued.id}`)).body;
  assert.equal(original.status, 'credited');
  assert.equal(original.baseSettled, original.baseClaim);
  assert.ok(original.creditedBy);

  // ledger-f2-1: both documents are in the history of the customer, by number, amount and link.
  await visit(`/customers/${original.customerId}?tab=history`);
  const card = `document.getElementById('customer-history-card')`;
  await page.wait(`!!${card}?.querySelector('a[href="/invoices/${issued.id}"]')`, 'the invoice in the history');
  const history = await page.evaluate(`${card}.innerText`);
  assert.match(history, new RegExp(`Invoice ${issued.number} issued`));
  assert.match(history, /Credit note CN-\d{6} issued/);
  assert.ok(history.includes('625.00'), 'the gross amount');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

// RB: a changed filter asks the server again (the list used to keep its old rows when the filter
// of the model already equalled the address).
test('RB invoice list: choosing a status asks again, and clearing it asks again', { timeout: 60000 * 3 }, async () => {
  await signInAt('/invoices');
  await page.wait(`document.querySelectorAll('tbody tr').length > 1`, 'rows');
  const drafts = (await api(app.url, cookie, 'GET', '/api/invoices?status=draft&pageSize=1')).body.total;
  const all = (await api(app.url, cookie, 'GET', '/api/invoices?pageSize=1')).body.total;
  assert.ok(drafts > 0 && drafts < all, 'the seed has drafts and other invoices');
  await page.evaluate(`Array.from(document.querySelectorAll('input[type=radio][name=invoice-status]')).find(i => i.labels[0]?.textContent.trim() === 'Draft').click()`);
  await page.wait(`location.search.includes('status=draft')`, 'the filter in the address');
  await page.wait(`document.body.innerText.includes('of ${drafts}') || document.querySelectorAll('tbody tr').length === ${Math.min(drafts, 25)}`, 'only the drafts');
  assert.ok(await page.evaluate(`Array.from(document.querySelectorAll('tbody tr')).every(r => /Draft/.test(r.textContent))`), 'every row is a draft');
  await page.evaluate(`Array.from(document.querySelectorAll('input[type=radio][name=invoice-status]')).find(i => i.labels[0]?.textContent.trim() === 'All').click()`);
  await page.wait(`!location.search.includes('status=draft')`, 'the filter is gone');
  await page.wait(`Array.from(document.querySelectorAll('tbody tr')).some(r => !/Draft/.test(r.textContent))`, 'other invoices are back');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('ledger-1-4, 1-20: the printed terms are those of the invoice, and the VAT heading stands once', { timeout: 60000 * 3 }, async () => {
  const customer = await firstCustomer();
  const draft = (await api(app.url, cookie, 'POST', '/api/invoices', { customerId: customer.id, issueDate: '2026-12-10', dueDate: '2026-12-17', currency: 'NOK',
    lines: [{ description: 'Vare', quantity: 1, unitPrice: 100000, vatBp: 2500 }] })).body;
  assert.equal((await api(app.url, cookie, 'POST', `/api/invoices/${draft.id}/issue`, {})).status, 200);
  await signInAt(`/print/invoice/${draft.id}`);
  await page.wait(`/INV-/.test(document.body.innerText)`, 'the document');
  const text = await page.evaluate('document.body.innerText');
  assert.match(text, /\b7 (days|dager)\b/i);
  assert.doesNotMatch(text, /\b30 (days|dager)\b/i);
  assert.equal(text.match(/VAT per rate|Mva per sats/gi)?.length, 1);
  await shoot(page, 'print');
});
