// Browser case of slice S16, J7: `c` on a line creates an entry to 6900 with VAT code 1 (the entry
// has a generated VAT line); `s` splits an overpayment into the invoice and an advance (a split that
// does not add up is refused with the difference shown); the Matched view unmatches it and the line
// is open again with the payment reversed; `f` finds the invoice by the line's amount.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, click, fill, frames, problems, see, sessionCookie, startApp } from './server.mjs';

const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };

let app;
let page;
let cookie;
let invoice;

before(async () => {
  app = await startApp({ name: 'ledger' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  cookie = await sessionCookie(app.url, ANNA);
  await prepare();
});

after(async () => {
  await page?.close();
  await app?.close();
});

const money = minor => (minor / 100).toFixed(2);
const lines = async status => (await api(app.url, cookie, 'GET', `/api/bank/transactions?account=2&status=${status}&pageSize=50&sort=date&dir=asc`)).body.items;
const invoiceNow = async () => (await api(app.url, cookie, 'GET', `/api/invoices/${invoice.id}`)).body;

async function prepare() {
  const customer = (await api(app.url, cookie, 'GET', '/api/customers?pageSize=10&country=NO')).body.items.find(c => c.currency === 'NOK' && c.active);
  const draft = await api(app.url, cookie, 'POST', '/api/invoices', {
    customerId: customer.id, issueDate: '2026-12-10', currency: 'NOK', note: 'J7',
    lines: [{ description: 'J7 vare', quantity: 1, unitPrice: 100000, vatBp: 2500 }],
  });
  assert.equal(draft.status, 201, draft.text);
  const issued = await api(app.url, cookie, 'POST', `/api/invoices/${draft.body.id}/issue`, {});
  assert.equal(issued.status, 200, issued.text);
  invoice = issued.body;
  const csv = ['date,text,amount,reference,kid',
    '2026-12-11,Telenor desember,-125.00,,',
    `2026-12-12,Overbetaling fra kunde,${money(invoice.gross + 5000)},,${invoice.kid}`,
    '2026-12-12,Innbetaling som ingen vet,1234.56,,'].join('\n') + '\n';
  const form = new FormData();
  form.set('bankAccountId', '2');
  form.set('file', new Blob([csv], { type: 'text/csv' }), 'j7.csv');
  const staged = await fetch(`${app.url}/api/bank/imports`, { method: 'POST', body: form, headers: { Cookie: cookie, 'Idempotency-Key': `j7-up-${Date.now()}` } });
  const body = await staged.json();
  assert.equal(staged.status, 201, JSON.stringify(body));
  const commit = await api(app.url, cookie, 'POST', `/api/bank/imports/${body.id}/commit`, {});
  assert.equal(commit.status, 200, commit.text);
}

async function signInAt(url) {
  await page.send('Network.clearBrowserCookies');
  await page.send('Page.navigate', { url: app.url + url });
  await page.wait(`!!document.querySelector('input[type=email],input[autocomplete=username]')`, 'the sign-in form');
  await fill(page, 'Email', ANNA.email);
  await fill(page, 'Password', ANNA.password);
  await page.key('Enter');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Reconciliation'`, 'the heading');
  await frames(page);
}

// Open a searching select, type, and click the option whose text equals (or starts with) the text.
async function pick(label, search, optionText) {
  await click(page, 'combobox', label);
  await page.send('Input.insertText', { text: search });
  await frames(page);
  const option = `Array.from(document.querySelectorAll('[role=option]')).find(e => e.textContent.trim().startsWith(${JSON.stringify(optionText)}))`;
  await page.wait(`!!(${option})`, `the option ${optionText}`);
  const at = await page.evaluate(`(() => { const e = ${option}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...at, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...at, button: 'left', clickCount: 1 });
  await frames(page);
}

test('S16 J7: create an entry with VAT, split an overpayment, unmatch from the Matched view, find by amount', { timeout: 60000 * 6 }, async () => {
  await signInAt('/bank/reconcile/2');
  const open = await lines('open');
  assert.equal(open.length, 3);
  const phone = open.find(l => l.description.includes('Telenor'));
  const over = open.find(l => l.description.includes('Overbetaling'));
  const unknown = open.find(l => l.description.includes('ingen vet'));

  // c: the Telenor line to 6900 with VAT code 1.
  await page.wait(`!!document.getElementById('reconcile-line-${phone.id}')`, 'the Telenor line');
  await page.click(`#reconcile-line-${phone.id}`);
  await page.wait(`!!document.getElementById('reconcile-create')`, 'the create button');
  await page.key('c');
  await page.wait(`!!document.getElementById('reconcile-dialog-submit')`, 'the create dialog');
  await pick('Account', '6900', '6900');
  await pick('VAT code', '1', '1');
  await page.click('#reconcile-dialog-submit');
  await page.wait(`!document.getElementById('reconcile-line-${phone.id}')`, 'the line leaves the open list');
  const detail = (await api(app.url, cookie, 'GET', `/api/bank/transactions/${phone.id}`)).body;
  assert.equal(detail.status, 'matched');
  assert.equal(detail.matches[0].kind, 'entry');
  const entry = (await api(app.url, cookie, 'GET', `/api/journal/${detail.matches[0].entryId}`)).body;
  assert.equal(entry.bankAccountId, 2, 'the entry names its bank account');
  assert.ok(entry.lineItems.some(l => l.generated && l.debit === 2500), 'a generated VAT line of 25.00');
  assert.ok(entry.lineItems.some(l => l.accountCode === '6900' && l.debit === 10000), 'net 100.00 on 6900');

  // s: the overpayment is split into the invoice and an advance; a split that does not add up is refused.
  await page.click(`#reconcile-line-${over.id}`);
  await page.wait(`document.getElementById('reconcile-split')`, 'the split button');
  await page.key('s');
  await page.wait(`!!document.getElementById('reconcile-row-amount-0')`, 'the split dialog');
  await fill(page, 'Amount 1', money(invoice.gross));
  await fill(page, 'Account or invoice no. 1', invoice.number);
  await see(page, 'Difference from the bank line');
  await page.click('#reconcile-dialog-submit');
  await page.wait(`!!document.getElementById('reconcile-dialog-failure')`, 'the refusal');
  assert.equal((await lines('open')).length, 2, 'a split that does not add up changes nothing');
  await fill(page, 'Amount 2', '50,00');
  await fill(page, 'Account or invoice no. 2', '2900');
  await see(page, 'The rows add up to the line');
  await page.click('#reconcile-dialog-submit');
  await page.wait(`!document.getElementById('reconcile-line-${over.id}')`, 'the split line leaves the open list');
  assert.equal((await invoiceNow()).status, 'paid');

  // Unmatch from the Matched view: the line is open again and the payment is reversed.
  await page.evaluate(`Array.from(document.querySelectorAll('input[type=radio]')).find(i => i.labels[0]?.textContent.trim() === 'Matched').click()`);
  await frames(page);
  await page.wait(`!!document.getElementById('reconcile-line-${over.id}')`, 'the matched list');
  await page.click(`#reconcile-line-${over.id}`);
  await click(page, 'button', 'Unmatch');
  await page.wait(`!document.getElementById('reconcile-line-${over.id}')`, 'the line leaves the matched list');
  assert.equal((await invoiceNow()).status, 'issued');
  assert.ok((await lines('open')).some(l => l.id === over.id), 'the line is open again');

  // f: find the invoice by the line's amount (prefilled) and settle it.
  await page.evaluate(`Array.from(document.querySelectorAll('input[type=radio]')).find(i => i.labels[0]?.textContent.trim() === 'Open').click()`);
  await frames(page);
  await page.wait(`!!document.getElementById('reconcile-line-${unknown.id}')`, 'the open list');
  await page.click(`#reconcile-line-${over.id}`);
  await page.wait(`document.getElementById('reconcile-find')`, 'the find button');
  await page.key('f');
  await page.wait(`!!document.getElementById('reconcile-find-query')`, 'the find dialog');
  await fill(page, 'Find invoice', money(invoice.gross));
  await page.wait(`!!document.getElementById('reconcile-pick-${invoice.id}')`, 'the invoice among the results');
  await page.click(`#reconcile-pick-${invoice.id}`);
  await page.wait(`!document.getElementById('reconcile-line-${over.id}')`, 'the found line leaves the open list');
  assert.equal((await invoiceNow()).status, 'paid');
  assert.deepEqual(problems(page, /401|409|422|Failed to load resource/), []);
});

test('ledger-f1-4: a row added to a split has the focus, and so has the row left after one is removed', { timeout: 120000 }, async () => {
  await signInAt('/bank/reconcile/2');
  await page.wait(`!!document.querySelector('[id^="reconcile-line-"]')`, 'the lines');
  await page.click('[id^="reconcile-line-"]');
  await page.key('s');
  await page.wait(`!!document.getElementById('reconcile-add-row')`, 'the split');
  await page.evaluate(`document.getElementById('reconcile-add-row').focus()`);
  await page.key('Enter');
  const focused = id => page.wait(`document.activeElement?.id === '${id}'`, `focus in ${id}`);
  await focused('reconcile-row-amount-2');
  await page.key('Tab');
  await focused('reconcile-row-target-2');
  await page.click('#reconcile-row-remove-2');
  await focused('reconcile-row-amount-1');
  await page.click('#reconcile-row-remove-0');
  await focused('reconcile-row-amount-0');
  assert.equal(await page.evaluate(`document.querySelectorAll('input[id^="reconcile-row-amount-"]').length`), 1);
});
