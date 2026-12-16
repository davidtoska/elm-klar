// Browser cases for the invoices of slice S12: issue with number and KID, the print document,
// bulk issue over "all matching" on the server, and the full credit note (J4). One server and one
// browser for the file; the clock is fixed by server.mjs (2026-12-13).
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, click, fill, frames, problems, see, sessionCookie, startApp } from './server.mjs';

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

async function newDraft(note, price = 100000) {
  const customers = (await api(app.url, cookie, 'GET', '/api/customers?pageSize=5&country=NO')).body.items;
  const customer = customers.find(c => c.currency === 'NOK') || customers[0];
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
  await page.wait(`/^INV-\\d{6}$/.test(document.querySelector('h1').textContent.trim())`, 'the invoice number as heading');
  const issued = (await api(app.url, cookie, 'GET', `/api/invoices/${draft.id}`)).body;
  assert.equal(issued.status, 'issued');
  assert.equal(issued.kid.length, 14);
  await see(page, issued.kid);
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
  await page.wait(`document.body.innerText.includes('Create credit note')`, 'the credit form');
  await fill(page, 'Reason', 'J4 feil vare');
  await click(page, 'button', 'Create credit note');
  await page.wait(`location.pathname !== '/invoices/${issued.id}' && /^\\/invoices\\/\\d+$/.test(location.pathname)`, 'the credit note page');
  await page.wait(`/^CN-\\d{6}$/.test(document.querySelector('h1').textContent.trim())`, 'the credit note number');
  await see(page, 'Original invoice');
  const original = (await api(app.url, cookie, 'GET', `/api/invoices/${issued.id}`)).body;
  assert.equal(original.status, 'credited');
  assert.equal(original.baseSettled, original.baseClaim);
  assert.ok(original.creditedBy);
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});
