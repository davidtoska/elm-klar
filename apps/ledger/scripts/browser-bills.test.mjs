// S26 Bills: Anna enters and submits a bill (through the API); Kari opens the list, filters by
// status, opens the bill and approves it (posting it to accounts payable); the author's Approve is
// disabled and the API answers 403; the entry form opens clean.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, fill, frames, see, sessionCookie, shoot as picture, signIn, startApp } from './server.mjs';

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
  await see(page, 'The bill is approved and posted.');
  await page.wait(`document.activeElement?.id === 'bill-done'`, 'the focus is on what happened (ledger-2-10)');
  await picture(page, 'bill-approved');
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
  await fill(page, 'Line 1, Amount excl. VAT', '1000');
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

const INGRID = { email: 'ingrid.admin@ledger.example', password: 'ledger-admin-1' };

async function shoot(name, width = 1280, height = 900) {
  if (!process.env.LEDGER_SHOTS) return;
  await page.send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: false });
  await frames(page);
  const picture = await page.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: true });
  fs.writeFileSync(path.join(process.env.LEDGER_SHOTS, `${name}-${width}.png`), Buffer.from(picture.data, 'base64'));
  await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
  await new Promise(done => setTimeout(done, 500)); // the page settles at its width before the next click
}

async function as(user) {
  await page.evaluate(`fetch('/api/session', { method: 'DELETE', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'out-' + Date.now() } }).then(() => true)`);
  await signIn(page, app.url, user, 'Dashboard');
}

const rows = `Array.from(document.querySelectorAll('table tbody tr'))`;

// T1: a bill at the threshold needs Kari and then Ingrid, on the bill's page.
test('a large bill takes two approvals by two people, and rejecting asks for a reason', { timeout: 180000 }, async () => {
  const supplier = (await api(app.url, anna, 'GET', '/api/suppliers?q=Marinegrossisten')).body.items[0];
  const make = async (ref) => {
    const made = await api(app.url, anna, 'POST', '/api/bills', {
      supplierId: supplier.id, supplierRef: ref, billDate: '2026-12-10', dueDate: '2026-12-30', memo: 'Winter stock',
      lines: [{ description: 'Hull paint', accountId: supplier.defaultAccountId, vatCode: '1', net: 9000000 }],
    });
    assert.equal(made.status, 201, made.text);
    assert.equal((await api(app.url, anna, 'POST', `/api/bills/${made.body.id}/submit`, {})).status, 200);
    return made.body;
  };
  const bill = await make('T1-1');
  await open(`/bills/${bill.id}`, bill.number);
  await page.wait(`document.getElementById('bill-approvals')?.innerText.includes('Administrator')`, 'both steps');
  await shoot('bill-two-steps');
  await shoot('bill-two-steps', 390, 844);
  await click(page, 'button', 'Approve');
  await page.wait(`document.getElementById('bill-approve')?.getAttribute('aria-disabled') === 'true'`, 'Kari cannot take the second step');
  assert.ok((await api(app.url, anna, 'GET', `/api/bills/${bill.id}`)).body.entryId === null, 'nothing is posted yet');
  assert.deepEqual(await checkPage(page), [], 'the page with a blocked step is clean');

  await as(INGRID);
  await open(`/bills/${bill.id}`, bill.number);
  await click(page, 'button', 'Approve');
  await page.wait(`!!document.getElementById('bill-pay')`, 'the bill can be paid');
  const done = (await api(app.url, anna, 'GET', `/api/bills/${bill.id}`)).body;
  assert.equal(done.status, 'approved');
  assert.ok(done.entryId, 'the entry is posted');

  const second = await make('T1-2');
  await open(`/bills/${second.id}`, second.number);
  await click(page, 'button', 'Reject');
  await page.wait(`!!document.getElementById('bill-reason')`, 'the reason');
  const confirm = `Array.from(document.querySelectorAll('dialog[open] button, [role=dialog] button, [role=alertdialog] button')).find(b => b.textContent.trim() === 'Reject')`;
  await page.evaluate(`${confirm}.click()`);
  await see(page, 'Say why the bill is rejected.');
  await fill(page, 'Reason', 'Wrong supplier');
  await page.evaluate(`${confirm}.click()`);
  await see(page, 'Rejected');
  assert.equal((await api(app.url, anna, 'GET', `/api/bills/${second.id}`)).body.status, 'rejected');
});

test('an approved bill is paid from its page, and one without payments is reversed', { timeout: 180000 }, async () => {
  const bill = (await api(app.url, anna, 'GET', '/api/bills?q=T1-1')).body.items[0];
  await open(`/bills/${bill.id}`, bill.number);
  await page.wait(`!!document.getElementById('bill-pay')`, 'the pay button');
  await page.click('#bill-pay');
  await page.wait(`!!document.getElementById('bill-payment-form')`, 'the payment form');
  await page.wait(`document.querySelector('dialog[open], [role=dialog]')?.innerText.includes('1920')`, 'the operating account is chosen');
  await shoot('bill-pay');
  await fill(page, 'Amount', '200000');
  await page.evaluate(`Array.from(document.querySelectorAll('#bill-payment-form button')).find(b => b.textContent.includes('Register payment')).click()`);
  await see(page, 'The payment exceeds the outstanding');
  await fill(page, 'Amount', '112500');
  await page.evaluate(`Array.from(document.querySelectorAll('#bill-payment-form button')).find(b => b.textContent.includes('Register payment')).click()`);
  await page.wait(`document.getElementById('bill-payments')?.innerText.includes('Registered')`, 'the payment is listed');
  await see(page, 'Paid');
  await shoot('bill-paid');
  const other = (await api(app.url, anna, 'GET', '/api/bills?q=BT-1001')).body.items[0];
  await open(`/bills/${other.id}`, other.number);
  await click(page, 'button', 'Reverse');
  await page.wait(`!!document.getElementById('bill-reason')`, 'the reason');
  await fill(page, 'Reason', 'Entered twice');
  await page.evaluate(`Array.from(document.querySelectorAll('dialog[open] button, [role=dialog] button, [role=alertdialog] button')).find(b => b.textContent.trim() === 'Reverse').click()`);
  await see(page, 'Void');
  assert.equal((await api(app.url, anna, 'GET', `/api/bills/${other.id}`)).body.status, 'void');
});

test('Kari: the For you card opens "Awaiting my approval", the view survives a reload, and a bulk approval names the refused bill', { timeout: 180000 }, async () => {
  await as(KARI);
  await page.wait(`document.getElementById('dashboard-for-you')?.innerText.includes('bills wait for your approval')`, 'the card');
  const count = await page.evaluate(`parseInt(document.getElementById('dashboard-for-you').innerText.match(/(\\d+) bills wait/)[1], 10)`);
  await page.wait(`!!document.getElementById('tile-payables')?.innerText.match(/\\d/)`, 'the payables tile');
  await shoot('dashboard-bills');
  await page.evaluate(`Array.from(document.querySelectorAll('#dashboard-for-you a')).find(a => a.textContent.includes('bills wait')).click()`);
  await page.wait(`location.pathname === '/bills' && document.querySelector('h1')?.textContent.trim() === 'Bills'`, 'the bills');
  await page.wait(`${rows}.length === ${count}`, `the ${count} rows of the card`);
  await see(page, 'Awaiting my approval');
  await page.navigate(await page.evaluate('location.href'));
  await page.wait(`${rows}.length === ${count}`, 'the same rows after a reload');
  await shoot('bills-mine');
  await shoot('bills-mine', 390, 844);
  assert.deepEqual(await checkPage(page), [], 'the list is clean');
  const align = await page.evaluate(`(() => { const heads = Array.from(document.querySelectorAll('table thead th')); const at = heads.findIndex(h => h.textContent.includes('Gross')); return getComputedStyle(${rows}[0].children[at]).textAlign; })()`);
  assert.ok(['right', 'end'].includes(align), `gross is aligned ${align}`);

  // Every submitted bill, with the one Kari entered herself among them.
  await open('/bills?status=submitted', 'Bills');
  const submitted = (await api(app.url, anna, 'GET', '/api/bills?status=submitted&pageSize=100')).body;
  await page.wait(`${rows}.length === ${submitted.total}`, 'every submitted bill');
  await page.evaluate(`document.querySelector('table thead input[type=checkbox]').click()`);
  await page.wait(`!!document.getElementById('bill-bulk-approve')`, 'the bulk action');
  await page.click('#bill-bulk-approve');
  await see(page, 'Approve now');
  await click(page, 'button', 'Approve now');
  await page.wait(`!!document.getElementById('bill-bulk-result')`, 'the result');
  const text = await page.evaluate(`document.getElementById('bill-bulk-result').innerText`);
  assert.match(text, new RegExp(`${count} approved, ${submitted.total - count} skipped`));
  const kari = await sessionCookie(app.url, KARI);
  const me = (await api(app.url, kari, 'GET', '/api/session')).body.user.id;
  assert.ok(text.includes(submitted.items.find(b => b.enteredBy === me).number), `Kari's own bill is named: ${text}`);
  await shoot('bills-bulk');
  await open('/bills?approver=me', 'Bills');
  await see(page, 'Nothing waits for you');
});

test('a bank line with the KID of a bill suggests it, pays it with m, and undoing the match makes it owed again', { timeout: 180000 }, async () => {
  const bill = (await api(app.url, anna, 'GET', '/api/bills?status=approved&sort=dueDate')).body.items.find(b => b.kid);
  assert.ok(bill, 'an approved bill with a KID');
  const form = new FormData();
  form.set('bankAccountId', '2');
  form.set('file', new Blob([`date,text,amount,reference,kid\n2026-12-12,Payment out,-${(bill.outstanding / 100).toFixed(2)},,${bill.kid}\n`], { type: 'text/csv' }), 'bills.csv');
  const staged = await (await fetch(`${app.url}/api/bank/imports`, { method: 'POST', body: form, headers: { Cookie: anna, 'Idempotency-Key': `bill-up-${Date.now()}` } })).json();
  assert.equal(staged.errorCount, 0, JSON.stringify(staged));
  assert.equal((await api(app.url, anna, 'POST', `/api/bank/imports/${staged.id}/commit`, {})).status, 200);
  const line = (await api(app.url, anna, 'GET', '/api/bank/transactions?account=2&status=open&pageSize=50')).body.items.find(l => l.kid === bill.kid);
  await as(ANNA);
  await open('/bank/reconcile/2', 'Reconciliation');
  await page.wait(`!!document.getElementById('reconcile-line-${line.id}')`, 'the line');
  await page.click(`#reconcile-line-${line.id}`);
  await page.wait(`document.getElementById('reconcile-suggestion-1')?.innerText.includes(${JSON.stringify(bill.number)})`, 'the bill is suggested');
  await shoot('reconcile-bill');
  await page.key('m');
  await page.wait(`!document.getElementById('reconcile-line-${line.id}')`, 'the matched line leaves the list');
  const status = async () => (await api(app.url, anna, 'GET', `/api/bills/${bill.id}`)).body.status;
  assert.equal(await status(), 'paid');
  await page.key('u');
  await see(page, 'The match is undone');
  assert.equal(await status(), 'approved');
});

test('the same screens in Norwegian', { timeout: 120000 }, async () => {
  const other = await browser({ waitMs: 40000 });
  try {
    await other.send('Emulation.setLocaleOverride', { locale: 'nb-NO' });
    await other.send('Emulation.setUserAgentOverride', { userAgent: await other.evaluate('navigator.userAgent'), acceptLanguage: 'nb-NO,nb' });
    await other.navigate(app.url + '/');
    await other.wait(`!!document.querySelector('input[type=email],input[autocomplete=username]')`, 'the sign-in form');
    await fill(other, 'E-post', KARI.email);
    await fill(other, 'Passord', KARI.password);
    await other.key('Enter');
    await other.wait(`document.querySelector('h1')?.textContent.trim() === 'Dashbord'`, 'the dashboard');
    await other.navigate(app.url + '/bills');
    await other.wait(`document.body.innerText.includes('Venter på min godkjenning') && document.querySelectorAll('table tbody tr').length > 3`, 'the list in Norwegian');
    await other.wait(`document.body.innerText.includes('Leverandørgjeld')`, 'the tiles');
    const bill = (await api(app.url, anna, 'GET', '/api/bills?q=T1-1')).body.items[0];
    await other.navigate(`${app.url}/bills/${bill.id}`);
    await other.wait(`document.getElementById('bill-approvals')?.innerText.includes('Godkjenning')`, 'the approval');
    await see(other, 'Betalinger');
    assert.deepEqual(await checkPage(other), []);
  } finally {
    await other.close();
  }
});

test('ledger-1-8: the due date follows the payment days of the supplier, until it is typed', { timeout: 120000 }, async () => {
  const short = (await api(app.url, anna, 'GET', '/api/suppliers?pageSize=100')).body.items.find(s => s.paymentDays === 14 && s.active);
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, ANNA, 'Dashboard');
  await open('/bills/new', 'New bill');
  await page.wait(`!!document.getElementById('bill-form')`, 'the form');
  await pick('Supplier', '', short.number);
  // The form starts at the day of this machine, not of the server's clock, so the days between are compared.
  const between = `(() => { const at = text => [...document.querySelectorAll('#bill-form label')].find(l => l.textContent.startsWith(text)).control.value;
    return (Date.parse(at('Due date')) - Date.parse(at('Bill date'))) / 864e5; })()`;
  await page.wait(`Math.round(${between}) === 14`, 'due 14 days after the bill');
  await picture(page, 'bill-due');
});

test('ledger-2-1: the notification of a rejected bill says who and why', { timeout: 120000 }, async () => {
  const supplier = (await api(app.url, anna, 'GET', '/api/suppliers?pageSize=1&sort=name')).body.items[0];
  const account = (await api(app.url, anna, 'GET', '/api/accounts?kind=expense&postable=true&active=true&pageSize=1&sort=code')).body.items[0];
  const made = (await api(app.url, anna, 'POST', '/api/bills', { supplierId: supplier.id, supplierRef: 'BT-REJ', billDate: '2026-12-10', dueDate: '2026-12-30', lines: [{ description: 'Chairs', accountId: account.id, vatCode: '1', net: 80000 }] })).body;
  assert.equal((await api(app.url, anna, 'POST', `/api/bills/${made.id}/submit`, {})).status, 200);
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, KARI, 'Dashboard');
  await open(`/bills/${made.id}`, made.number);
  await click(page, 'button', 'Reject');
  await page.wait(`!!document.getElementById('bill-reason')`, 'the dialog');
  await fill(page, 'Reason', 'Wrong supplier');
  await page.click('#bill-dialog-confirm');
  await see(page, 'The bill is rejected.');
  await page.wait(`document.activeElement?.id === 'bill-done'`, 'the focus after the dialog');
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, ANNA, 'Dashboard');
  await open('/notifications', 'Notifications');
  await see(page, `${made.number} was rejected by Kari Hansen: Wrong supplier`);
  await picture(page, 'bill-rejected-note');
});

test('a fixed view made the default is kept on the server by its key, and opens again in both languages', { timeout: 120000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, ANNA, 'Dashboard');
  await open('/bills', 'Bills');
  await click(page, 'button', 'Saved views');
  const set = `[...document.querySelectorAll('button')].find(b => /default/i.test(b.getAttribute('aria-label') || b.textContent) && /Due this week/.test(b.getAttribute('aria-label') || b.closest('li')?.textContent || ''))`;
  await page.wait(`!!${set}`, 'the button that makes "Due this week" the default');
  await page.evaluate(`${set}.click()`);
  const stored = async () => (await api(app.url, anna, 'GET', '/api/saved-views/bills')).body;
  for (let i = 0; i < 50 && (await stored()).default !== 'due-this-week'; i++) await new Promise(r => setTimeout(r, 100));
  assert.deepEqual(await stored(), { views: [], default: 'due-this-week' });
  await page.navigate(app.url + '/bills');
  await page.wait(`decodeURIComponent(location.search).includes('week')`, 'the default view on entry');
  const old = (await api(app.url, anna, 'GET', '/api/session')).body.preferences;
  await api(app.url, anna, 'PUT', '/api/preferences', { locale: 'nb', mode: 'light', density: 'normal' });
  try {
    await page.navigate(app.url + '/bills');
    await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Regninger' && decodeURIComponent(location.search).includes('week')`, 'the default view in Norwegian');
  } finally {
    await api(app.url, anna, 'PUT', '/api/preferences', { locale: 'en', mode: 'light', density: 'normal', ...old });
    await api(app.url, anna, 'PUT', '/api/saved-views/bills', { views: [] });
  }
});
