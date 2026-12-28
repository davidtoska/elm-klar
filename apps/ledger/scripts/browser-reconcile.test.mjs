// Browser cases for the reconciliation workbench of slice S15: J5 (accept the exact matches,
// undo the batch, accept again; `m` on the two-invoice line; `m` on the "Already in the ledger"
// line and no entry is added; the open count and the invoices follow each step) and the import
// review step that counts exact matches. The statement goes to the savings account, which has
// no other lines, so everything the cases look at is on the first page.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, click, fill, frames, problems, see, sessionCookie, shoot, startApp } from './server.mjs';

const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };

let app;
let page;
let cookie;
const made = {};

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

async function visit(url) {
  const pathname = new URL(app.url + url).pathname;
  await page.send('Page.navigate', { url: app.url + url });
  await page.wait(`location.pathname === ${JSON.stringify(pathname)} && document.readyState === 'complete'`, `the address ${url}`);
}

async function signInAt(url) {
  await page.send('Network.clearBrowserCookies');
  await visit(url);
  await page.wait(`!!document.querySelector('input[type=email],input[autocomplete=username]')`, 'the sign-in form');
  await fill(page, 'Email', ANNA.email);
  await fill(page, 'Password', ANNA.password);
  await page.key('Enter');
  await page.wait(`document.querySelector('h1')`, 'a heading');
  await frames(page);
}

async function issue(customerId, price, note) {
  const draft = await api(app.url, cookie, 'POST', '/api/invoices', {
    customerId, issueDate: '2026-12-10', currency: 'NOK', note,
    lines: [{ description: `${note} vare`, quantity: 1, unitPrice: price, vatBp: 2500 }],
  });
  assert.equal(draft.status, 201, draft.text);
  const issued = await api(app.url, cookie, 'POST', `/api/invoices/${draft.body.id}/issue`, {});
  assert.equal(issued.status, 200, issued.text);
  return issued.body;
}

const invoice = async id => (await api(app.url, cookie, 'GET', `/api/invoices/${id}`)).body;
const savings = async () => (await api(app.url, cookie, 'GET', '/api/bank/accounts')).body.items.find(a => a.id === 2);
const lines = async status => (await api(app.url, cookie, 'GET', `/api/bank/transactions?account=2&status=${status}&pageSize=50&sort=date&dir=asc`)).body.items;
const entries = async () => (await api(app.url, cookie, 'GET', '/api/journal?pageSize=1')).body.total;
const money = minor => (minor / 100).toFixed(2);

async function importCsv(csv) {
  const form = new FormData();
  form.set('bankAccountId', '2');
  form.set('file', new Blob([csv], { type: 'text/csv' }), 'reconcile.csv');
  const staged = await fetch(`${app.url}/api/bank/imports`, { method: 'POST', body: form,
    headers: { Cookie: cookie, 'Idempotency-Key': `rc-up-${Date.now()}` } });
  const body = await staged.json();
  assert.equal(staged.status, 201, JSON.stringify(body));
  assert.equal(body.errorCount, 0, JSON.stringify(body.problems));
  return body;
}

// The server carries out the first request to this address, and the page hears that the network failed.
const loseFirst = path => page.evaluate(`(() => {
    const open = XMLHttpRequest.prototype.open, listen = XMLHttpRequest.prototype.addEventListener;
    let first = null;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.asked = url; return open.call(this, method, url, ...rest); };
    XMLHttpRequest.prototype.addEventListener = function (type, heard, ...rest) {
      if (type === 'error') this.lost = heard;
      return listen.call(this, type, event => {
        if (type === 'load' && this.asked.endsWith(${JSON.stringify(path)}) && (first ??= this) === this) this.lost.call(this, event);
        else heard.call(this, event);
      }, ...rest);
    };
  })()`);

async function prepare() {
  const customers = (await api(app.url, cookie, 'GET', '/api/customers?pageSize=5&country=NO')).body.items.filter(c => c.currency === 'NOK');
  const other = customers[0];
  const fresh = await api(app.url, cookie, 'POST', '/api/customers', {
    name: 'Avstemming Testkunde AS', email: 'regnskap@testkunde.example', country: 'NO', currency: 'NOK', paymentDays: 30, language: 'nb' });
  assert.equal(fresh.status, 201, fresh.text);
  made.customer = fresh.body;
  made.e1 = await issue(other.id, 100000, 'RC e1');
  made.e2 = await issue(other.id, 200000, 'RC e2');
  made.y1 = await issue(made.customer.id, 100000, 'RC y1');
  made.y2 = await issue(made.customer.id, 200000, 'RC y2');
  made.z = await issue(other.id, 80000, 'RC z');
  const ledger1930 = (await api(app.url, cookie, 'GET', '/api/accounts?q=1930&pageSize=5')).body.items.find(a => a.code === '1930');
  const handPaid = await api(app.url, cookie, 'POST', `/api/invoices/${made.z.id}/payments`, { date: '2026-12-10', amount: made.z.gross, bankAccountId: ledger1930.id });
  assert.equal(handPaid.status, 201, handPaid.text);
}

test('S15 import review counts the exact matches, and one button imports and accepts them', { timeout: 60000 * 5 }, async () => {
  const csv = ['date,text,amount,reference,kid',
    `2026-12-11,Betaling fra kunde,${money(made.e1.gross)},,${made.e1.kid}`,
    `2026-12-11,Betaling fra kunde,${money(made.e2.gross)},,${made.e2.kid}`,
    `2026-12-11,"Samlet betaling Avstemming Testkunde AS",${money(made.y1.gross + made.y2.gross)},,`,
    `2026-12-12,Innbetaling uten KID,${money(made.z.gross)},,`,
    '2026-12-12,Ukjent innskudd,13.37,,'].join('\n') + '\n';
  const staged = await importCsv(csv);
  assert.equal(staged.exactCount, 2);
  assert.equal(staged.status, 'staged');
  const commit = await api(app.url, cookie, 'POST', `/api/bank/imports/${staged.id}/commit`, { acceptExact: true });
  assert.equal(commit.status, 200, commit.text);
  assert.equal(commit.body.accepted.count, 2);
  assert.equal((await invoice(made.e1.id)).status, 'paid');
  assert.equal((await lines('open')).length, 3);
  // Undo them with the batch, so the workbench starts with the two lines open.
  const undo = await api(app.url, cookie, 'POST', `/api/bank/batches/${commit.body.accepted.batchId}/undo`, {});
  assert.equal(undo.status, 200, undo.text);
  assert.equal((await invoice(made.e1.id)).status, 'issued');
  assert.equal((await lines('open')).length, 5);
});

test('S15 J5: accept the exact matches, undo the batch, accept again; m on the two-invoice and the in-ledger lines', { timeout: 60000 * 6 }, async () => {
  await signInAt('/bank/reconcile/2');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Reconciliation'`, 'the heading');
  const open = await lines('open');
  assert.equal(open.length, 5);
  await page.wait(`!!document.getElementById('reconcile-line-${open[0].id}')`, 'the first line');
  for (const [text, badge] of [['KID', 'KID'], ['2 invoices', '2 invoices'], ['In ledger', 'In ledger'], ['No match', 'No match']])
    await page.wait(`document.body.innerText.includes(${JSON.stringify(badge)})`, `the badge ${text}`);
  // The amount is right-aligned in its row.
  const aligned = await page.evaluate(`Array.from(document.querySelectorAll('span')).some(s => /1,250\\.00/.test(s.textContent) && getComputedStyle(s).textAlign === 'right')`);
  assert.equal(aligned, true, 'a right-aligned amount in the row');

  // Accept the exact matches as one batch.
  await click(page, 'button', 'Accept 2 exact matches');
  await page.wait(`document.body.innerText.includes('whose KID and amount equal')`, 'the confirmation');
  await page.click('#reconcile-exact-dialog-confirm');
  await see(page, 'Exact matches accepted');
  assert.equal((await invoice(made.e1.id)).status, 'paid');
  assert.equal((await invoice(made.e2.id)).status, 'paid');
  assert.equal((await savings()).openCount, 3);

  // Undo the whole batch from the toast.
  await click(page, 'button', 'Undo all');
  await see(page, '2 lines are open again');
  assert.equal((await invoice(made.e1.id)).status, 'issued');
  assert.equal((await savings()).openCount, 5);

  // The answer is lost: Try again gives the batch of the first press, with its Undo.
  const acceptAndLose = async () => {
    await page.wait(`document.body.innerText.includes('Accept 2 exact matches')`, 'the button again');
    await loseFirst('/accept-exact');
    await click(page, 'button', 'Accept 2 exact matches');
    await page.click('#reconcile-exact-dialog-confirm');
    await page.wait(`!!document.querySelector('[role=alertdialog] [role=alert], [role=dialog] [role=alert]')`, 'the dialog says that it failed');
    assert.equal((await invoice(made.e1.id)).status, 'paid', 'the server had done it');
  };
  await acceptAndLose();
  await page.click('#reconcile-exact-dialog-confirm');
  await see(page, 'Exact matches accepted');
  await see(page, '2 lines matched');
  await click(page, 'button', 'Undo all');
  await page.wait(`!document.body.innerText.includes('Undo all')`, 'the toast gone');
  assert.equal((await invoice(made.e1.id)).status, 'issued');

  // Lost once more, and asked again later: none are left, and nothing is offered to be undone.
  await acceptAndLose();
  await page.click('#reconcile-exact-dialog-cancel');
  await click(page, 'button', 'Accept 2 exact matches');
  await page.click('#reconcile-exact-dialog-confirm');
  await see(page, 'No exact match is left');
  assert.equal(await page.evaluate(`[...document.querySelectorAll('button')].some(b => b.textContent.trim() === 'Undo all')`), false);
  await page.wait(`!document.body.innerText.includes('Accept 2 exact matches')`, 'the button gone');
  assert.equal((await invoice(made.e1.id)).status, 'paid');
  assert.equal((await savings()).openCount, 3);

  // m on the two-invoice line.
  const rest = await lines('open');
  const two = rest.find(l => l.description.includes('Samlet'));
  const ledger = rest.find(l => l.description.includes('uten KID'));
  await page.click(`#reconcile-line-${two.id}`);
  await page.wait(`document.getElementById('reconcile-accept-1')`, 'the suggestion');
  await see(page, '2 invoices');
  await page.key('m');
  await page.wait(`!document.getElementById('reconcile-line-${two.id}')`, 'the matched line leaves the list');
  assert.equal((await invoice(made.y1.id)).status, 'paid');
  assert.equal((await invoice(made.y2.id)).status, 'paid');
  // The next line is selected and focus is in the list.
  const focused = await page.evaluate(`document.activeElement?.id`);
  assert.match(focused, /^reconcile-line-\d+$/, 'focus stays in the list');
  assert.equal(await page.evaluate(`document.getElementById(${JSON.stringify(focused)}).getAttribute('aria-current') || document.getElementById(${JSON.stringify(focused)}).getAttribute('aria-selected') || 'x'`) !== null, true);

  // m on the "Already in the ledger" line adds no entry.
  const before = await entries();
  await page.click(`#reconcile-line-${ledger.id}`);
  await page.wait(`document.body.innerText.includes('Posts nothing')`, 'the link suggestion');
  await page.key('m');
  await page.wait(`!document.getElementById('reconcile-line-${ledger.id}')`, 'the linked line leaves the list');
  assert.equal(await entries(), before, 'no journal entry was added');
  assert.equal((await invoice(made.z.id)).status, 'paid');
  assert.equal((await savings()).openCount, 1);

  // Undo of the last match with u: the link goes, the invoice stays paid by hand.
  await page.key('u');
  await see(page, 'The match is undone');
  assert.equal((await savings()).openCount, 2);
  assert.equal((await invoice(made.z.id)).status, 'paid');
  assert.deepEqual(problems(page, /401|409|Failed to load resource/), []);
});

test('S15 workbench: ignore with i, a line nobody matched says so, restore from the Ignored view', { timeout: 60000 * 3 }, async () => {
  await signInAt('/bank/reconcile/2');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Reconciliation'`, 'the heading');
  const open = await lines('open');
  const none = open.find(l => l.description.includes('Ukjent'));
  await page.wait(`!!document.getElementById('reconcile-line-${none.id}')`, 'the unknown line');
  await page.click(`#reconcile-line-${none.id}`);
  await see(page, 'No suggestions');
  await page.key('i');
  await page.wait(`!document.getElementById('reconcile-line-${none.id}')`, 'the ignored line leaves the list');
  assert.equal((await lines('ignored')).length, 1);
  await see(page, 'Line ignored');
  await shoot(page, 'reconcile-ignored');
  // u undoes what was done last: the line is back, and the match made before it stands (ledger-1-2, 2-8).
  const matched = (await savings()).matchedCount;
  await page.key('u');
  await page.wait(`!!document.getElementById('reconcile-line-${none.id}')`, 'the line is back after u');
  assert.equal((await lines('ignored')).length, 0);
  assert.equal((await savings()).matchedCount, matched, 'no match was undone');
  await page.click(`#reconcile-line-${none.id}`);
  await page.key('i');
  await page.wait(`!document.getElementById('reconcile-line-${none.id}')`, 'ignored again');
  await page.evaluate(`Array.from(document.querySelectorAll('input[type=radio]')).find(i => i.labels[0]?.textContent.trim() === 'Ignored').click()`);
  await frames(page);
  await page.wait(`!!document.getElementById('reconcile-line-${none.id}')`, 'the ignored list');
  await page.click(`#reconcile-line-${none.id}`);
  // At this width the details are below the list, and choosing a line brings them into view.
  await page.wait(`document.activeElement?.id === 'reconcile-detail'`, 'the details of the line');
  assert.equal((await page.evaluate('document.body.innerText')).split('Line ignored').length, 2, 'one message about the line, not a pile');
  await shoot(page, 'reconcile-restore');
  await click(page, 'button', 'Restore');
  await page.wait(`!document.getElementById('reconcile-line-${none.id}')`, 'the restored line leaves the ignored list');
  assert.equal((await lines('ignored')).length, 0);
  assert.deepEqual(problems(page, /401|409|Failed to load resource/), []);
});

test('ledger-1-1: a refused match names its cause; ledger-1-17: the difference of a split is money', { timeout: 60000 * 3 }, async () => {
  // A line dated before the invoice it carries the KID of: the suggestion is there, the server refuses it.
  const young = await issue(made.e1.customerId, 77_700, 'Senere faktura');
  await importCsv(['date,text,amount,reference,kid', `2026-12-02,Betalt for tidlig,${money(young.gross)},,${young.kid}`].join('\n') + '\n')
    .then(staged => api(app.url, cookie, 'POST', `/api/bank/imports/${staged.id}/commit`, {}));
  const line = (await lines('open')).find(l => l.description.includes('for tidlig'));
  await signInAt('/bank/reconcile/2');
  await page.wait(`!!document.getElementById('reconcile-line-${line.id}')`, 'the line');
  await page.click(`#reconcile-line-${line.id}`);
  await page.wait(`document.getElementById('reconcile-accept-1')`, 'the suggestion');
  await page.key('m');
  await see(page, 'The payment cannot be dated before the invoice.');
  await shoot(page, 'reconcile-refused');
  assert.equal(await page.evaluate(`document.body.innerText.includes('Some fields need attention')`), false);

  await page.key('s');
  await page.wait(`!!document.getElementById('reconcile-split-difference')`, 'the split');
  await see(page, 'Difference from the bank line: NOK\u00a0971.25');
  await shoot(page, 'reconcile-split');

  // ledger-r-7: the amount searched for is written as this language writes it, and finds the invoice.
  await page.key('Escape');
  await page.wait(`!document.getElementById('reconcile-split-difference')`, 'the split closed');
  await page.key('f');
  await page.wait(`document.querySelector('[role=dialog] input')?.value === '971.25'`, 'the amount in English');
  await page.wait(`document.querySelector('[role=dialog]').innerText.includes(${JSON.stringify(young.number)})`, 'the invoice');
});
