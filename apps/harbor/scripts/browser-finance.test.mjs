import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, harborSignIn, signOut, see, problems, apiLogin, getApi, users } from './lib-harbor.mjs';

// Finance (H20). J8 the three-way match: Priya matches an invoice inside the tolerance, a price
// variance is disputed with its line toned and named, a duplicate is voided, and the queue goes on
// to the next invoice each time with the focus in the detail pane. And the invoice page: a customer
// invoice is settled up to its open amount, never over it.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const priya = { email: 'priya@harborsupply.example', password: 'harbor-finance-1', name: 'Priya' };

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

const heading = page => page.evaluate('document.querySelector("#matching-detail h2")?.innerText ?? ""');

async function choose(page, number) {
  await page.evaluate(`[...document.querySelectorAll('#matching-queue button')].find(b => b.innerText.includes(${JSON.stringify(number)})).click()`);
  await page.wait(`(document.querySelector("#matching-detail h2")?.innerText ?? "").includes(${JSON.stringify(number)})`, `the invoice ${number}`);
}

async function decide(page, action, reason, prepare = async () => {}) {
  const before = await heading(page);
  await page.click(`#action-${action}`);
  await page.wait('!!document.querySelector("#field-reason")', 'the form');
  await prepare();
  await page.text('#field-reason', reason);
  await page.click('#command-form button[type=submit]');
  await page.wait(`(() => { const h = document.querySelector("#matching-detail h2"); return !!h && h.innerText !== ${JSON.stringify(before)}; })()`, 'the next invoice');
}

test('J8 Three-way match: agree, differ and duplicate; the queue goes on each time', { timeout: 180000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, priya);
  const queue = (await getApi(server.url, session, 'invoices?status=issued&status=disputed&flag=dir%3Asupplier&sort=date&dir=asc&page=1&pageSize=100')).body.items;
  const price = queue.find(i => i.flags.includes('var:price'));
  const duplicate = queue.find(i => i.flags.includes('dup'));
  assert.ok(price && duplicate, 'the seed has a price variance and a duplicate');

  await harborSignIn(page, server.url, priya, '/#/harbor/matching');
  await page.wait('!!document.querySelector("#matching-detail h2")', 'the first invoice');
  // The duplicate has the number of the first one, so it is found by its "Duplicate" fact.
  await page.evaluate(`[...document.querySelectorAll('#matching-queue button')].find(b => b.innerText.includes('Duplicate') || b.closest('li')?.innerText.includes('Duplicate')).click()`);
  await see(page, 'a reference that is already registered');
  await decideSame(page, 'void-duplicate', 'Sent twice by the supplier');
  assert.equal((await getApi(server.url, session, `invoices/${duplicate.id}`)).body.record.status, 'voided');

  // One that agrees: matched as it is.
  const waiting = (await getApi(server.url, session, 'invoices?status=issued&flag=dir%3Asupplier&sort=date&dir=asc&page=1&pageSize=100')).body.items;
  const agrees = waiting.find(i => !i.flags.some(f => f.startsWith('var:') || f === 'dup'));
  assert.ok(agrees, 'the seed has an invoice that agrees');
  await choose(page, agrees.number);
  await see(page, 'The invoice agrees with the purchase');
  await decide(page, 'match', 'Agrees with the purchase and the receipts');
  assert.equal((await getApi(server.url, session, `invoices/${agrees.id}`)).body.record.status, 'matched');

  await choose(page, price.number);
  await page.wait('document.querySelector("#match-result")?.innerText.includes("price outside the tolerance")', 'the difference is named');
  const detail = (await getApi(server.url, session, `invoices/${price.id}`)).body;
  assert.equal(detail.view.match.lines.filter(l => l.codes.length > 0).length, 1, 'one line differs');
  const toned = await page.evaluate(`[...document.querySelectorAll('#match-lines tbody tr, table tbody tr')].filter(r => r.innerText.includes('price outside the tolerance')).length`);
  assert.equal(toned, 1, 'exactly that line is marked');
  await decide(page, 'match', 'The price does not agree with the purchase');
  const after = (await getApi(server.url, session, `invoices/${price.id}`)).body;
  assert.equal(after.record.status, 'disputed');
  assert.deepEqual(after.view.match.codes, ['priceVariance']);
  assert.ok(await page.evaluate('!!document.activeElement?.closest("#matching-detail")'), 'the focus is in the detail pane');
  assert.deepEqual(problems(page, /401/), []);
}));

// A decision on an invoice whose number the next one may share: waits for the queue's answer instead.
async function decideSame(page, action, reason) {
  await page.click(`#action-${action}`);
  await page.wait('!!document.querySelector("#field-reason")', 'the form');
  await page.text('#field-reason', reason);
  await page.click('#command-form button[type=submit]');
  await page.wait('!document.querySelector("#field-reason") && !document.body.innerText.includes("a reference that is already registered") && !!document.querySelector("#matching-detail h2")', 'the next invoice');
}

test('J8 Invoice page: a customer invoice shows VAT and what is open, and a settlement never exceeds it', { timeout: 180000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, priya);
  const partly = (await getApi(server.url, session, 'invoices?status=partially%20settled&flag=dir%3Acustomer&page=1&pageSize=25')).body.items[0];
  assert.ok(partly && partly.open > 0, 'a partly settled invoice');
  await harborSignIn(page, server.url, priya, `/#/harbor/invoices/${partly.id}`);
  await page.wait('!!document.querySelector("#invoice-open")', 'the open amount');
  assert.match(await page.evaluate('document.querySelector("#invoice-facts").innerText'), /VAT (15|25) %/);
  assert.ok(await page.evaluate('document.querySelector("#invoice-settlements").innerText.includes("Bank transfer")'), 'the first settlement is listed');
  await page.click('#action-pay');
  await page.wait('!!document.querySelector("#field-amount")', 'the settlement form');
  await page.text('#field-amount', String(partly.open / 100 + 1));
  await page.text('#field-reason', 'Bank transfer');
  await page.click('#command-form button[type=submit]');
  await page.wait('document.querySelector("#field-amount")?.getAttribute("aria-invalid") === "true"', 'the amount is refused on its field');
  await page.text('#field-amount', String(partly.open / 100));
  await page.click('#command-form button[type=submit]');
  await page.wait('!document.querySelector("#field-amount") && document.querySelector("#invoice-open")?.innerText.includes("0.00")', 'nothing is left to pay');
  const detail = (await getApi(server.url, session, `invoices/${partly.id}`)).body;
  assert.equal(detail.record.status, 'settled');
  assert.equal(detail.view.paid, detail.view.gross);
  assert.deepEqual(problems(page, /401|422/), []);
}));

test('Invoices list: overdue and variance narrow it, the count is the server\'s; sales reads, and has no matching', { timeout: 180000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, priya);
  await harborSignIn(page, server.url, priya, '/#/harbor/invoices');
  await page.wait('document.querySelectorAll("table tbody tr").length > 1', 'rows');
  await page.click('#invoices-overdue');
  await page.wait('location.hash.includes("overdue=true")', 'the filter is in the address');
  const total = (await getApi(server.url, session, 'invoices?overdue=true&page=1&pageSize=25')).body.total;
  await page.wait(`document.body.innerText.includes('of ${total}')`, `the count ${total}`);
  assert.ok(await page.evaluate('!!document.querySelector("#invoice-new") && !!document.querySelector("#invoices-export")'));
  await harborSignOut(page);
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/matching');
  await see(page, 'Only the roles that do this work open it');
  assert.ok(!(await page.evaluate('[...document.querySelectorAll("nav a")].some(a => a.innerText.includes("Invoice matching"))')), 'no navigation entry');
  assert.deepEqual(problems(page, /401/), []);
}));

async function harborSignOut(page) {
  await signOut(page);
  await page.wait('!!document.querySelector("#sign-in")', 'signed out');
}

// harbor-2-10, 2-11, 2-12.
test('A supplier invoice is registered with the lines of its purchase; a customer invoice is settled without a match', { timeout: 180000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, priya);
  // Any purchase of two lines or more: which numbers those have depends on the day of the seed.
  const purchase = (await getApi(server.url, session, 'purchases?status=placed&pageSize=100')).body.items.find(p => p.lines > 1);
  assert.ok(purchase, 'a purchase of more than one line is placed');
  const number = purchase.number;
  await harborSignIn(page, server.url, priya, '/#/harbor/invoices');
  await page.click('button', 'Register supplier invoice');
  await page.click('#field-purchase');
  await page.wait('document.activeElement?.id === "field-purchase-search"');
  await page.send('Input.insertText', { text: number });
  // The unfiltered list may hold it too: Enter chooses only once the answer to the search is there.
  await page.wait(`(all => all.length > 0 && all.every(o => o.textContent.includes('${number}')))([...document.querySelectorAll("[role=option]")])`, 'the answer to the search');
  await page.wait(`document.getElementById(document.activeElement?.getAttribute("aria-activedescendant"))?.textContent.includes('${number}')`, 'the purchase is highlighted');
  await page.key('Enter');
  await page.wait(`!!document.getElementById('field-lines.1.quantity') && !!document.getElementById('field-lines.1.price')`, 'a quantity and a price per line');
  assert.doesNotMatch(await page.evaluate('document.querySelector("#command-form").innerText'), /JSON|purchaseLine/);
  await page.text('#field-reference', 'BROWSER-LINES-1');
  await page.text('#field-lines\\.0\\.quantity', '3');
  await page.click('button', 'Review and submit');
  await page.wait('!document.querySelector("#command-form")', 'the invoice is registered');
  const made = (await getApi(server.url, session, 'invoices?q=BROWSER-LINES-1')).body.items[0];
  const lines = (await getApi(server.url, session, `invoices/${made.id}`)).body.record.data.lines;
  assert.deepEqual(lines.map(l => l.quantity), [3], 'the line with 0 is left out');

  // Any customer invoice that waits for its whole amount: which ones do depends on the day of the seed.
  const issued = (await getApi(server.url, session, 'invoices?status=issued&pageSize=100')).body.items;
  let open;
  let due = 0;
  for (const row of issued) {
    const data = (await getApi(server.url, session, `invoices/${row.id}`)).body.record.data;
    if (data.direction === 'customer' && data.gross > 0 && !data.paid) { open = row; due = data.gross / 100; break; }
  }
  assert.ok(open, 'a customer invoice is issued and not paid');
  await page.evaluate(`location.hash = '#/harbor/invoices/${open.id}'`);
  await page.wait('!!document.querySelector("#action-pay")', 'Record settlement on an issued invoice');
  assert.equal(await page.evaluate('!!document.querySelector("#action-match, #action-void")'), false, 'a customer invoice is not matched');
  await page.click('#action-pay');
  await page.text('#field-amount', String(Math.ceil(due) + 1));
  await page.text('#field-reason', 'Paid');
  await page.click('button', 'Review and submit');
  await see(page, `At most ${open.currency || 'NOK'} ${due.toLocaleString('en-US', { minimumFractionDigits: 2 })}`);
}));
