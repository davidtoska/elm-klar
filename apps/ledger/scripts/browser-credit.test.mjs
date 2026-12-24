// S30 T4: part of a paid invoice is credited line by line, never more than what remains, and the money
// goes back to the customer. An advance pays an invoice, and an open one is written off.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, fill, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };
const SARA = { email: 'sara.sales@ledger.example', password: 'ledger-sales-1' };
const VERA = { email: 'vera.auditor@ledger.example', password: 'ledger-auditor-1' };

let app;
let page;
let anna;

before(async () => {
  app = await startApp({ name: 'ledger' });
  anna = await sessionCookie(app.url, ANNA);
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
  if (heading) await page.wait(`document.querySelector('h1')?.textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loaded');
  await frames(page);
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

async function put(selector, value) {
  await page.wait(`!!document.querySelector(${JSON.stringify(selector)})`, selector);
  await page.evaluate(`(() => { const e = document.querySelector(${JSON.stringify(selector)}); e.focus(); e.select(); })()`);
  await page.send('Input.insertText', { text: value });
  await frames(page);
}

const post = async (url, body) => {
  const answer = await api(app.url, anna, 'POST', url, body);
  assert.ok(answer.status < 300, `${url}: ${answer.status} ${answer.text}`);
  return answer.body;
};
const invoice = async id => (await api(app.url, anna, 'GET', `/api/invoices/${id}`)).body;
const has = id => page.evaluate(`!!document.getElementById(${JSON.stringify(id)})`);

async function issued(customerId = 1) {
  const draft = await post('/api/invoices', { customerId, issueDate: '2026-12-01', currency: 'NOK', lines: [
    { description: 'Chairs', quantity: 5, unitPrice: 10000, vatBp: 2500 }, { description: 'Lamps', quantity: 3, unitPrice: 3333, vatBp: 2500 }] });
  return post(`/api/invoices/${draft.id}/issue`, {});
}

let paid;

test('T4 part of a paid invoice is credited, and the customer gets the money back', { timeout: 300000 }, async () => {
  paid = await issued();
  await post(`/api/invoices/${paid.id}/payments`, { date: '2026-12-05', amount: paid.gross });
  await open(`/invoices/${paid.id}`, paid.number);
  assert.equal(await has('invoice-owed'), false, 'nothing is owed yet');
  await page.click('#invoice-credit-action');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'New credit note' && !!document.querySelector('#credit-lines-1-quantity')`, 'the lines');
  assert.deepEqual(await page.evaluate(`[...document.querySelectorAll('[id^="credit-lines-"][id$="-quantity"]')].map(e => e.value)`), ['5', '3'], 'all that remains to begin with');

  await put('#credit-lines-1-quantity', '6');
  await page.click('#credit-next');
  await see(page, 'At most 5 remain on this line.');
  assert.deepEqual(await page.evaluate(`[...document.querySelectorAll('#credit-form [aria-invalid="true"]')].map(e => e.id)`), ['credit-lines-1-quantity'], 'the message is on that row');
  await shoot('credit-too-many');
  await put('#credit-lines-1-quantity', '0');
  await put('#credit-lines-2-quantity', '0');
  await page.click('#credit-next');
  await page.wait(`!!document.getElementById('credit-none')`, 'nothing chosen');
  await put('#credit-lines-1-quantity', '2');
  await put('#credit-lines-2-quantity', '1');
  await checkPage(page, { title: 'credit lines' });
  await page.click('#credit-next');
  await page.wait(`!!document.getElementById('credit-reason')`, 'the reason');
  await page.click('#credit-next');
  await page.wait(`document.getElementById('credit-reason').getAttribute('aria-invalid') === 'true'`, 'the reason is asked for');
  await fill(page, 'Reason', 'Two chairs and a lamp came back');
  await shoot('credit-reason');
  await page.click('#credit-next');
  await page.wait(`!!document.getElementById('credit-compare')`, 'the review');
  // 2 x 100 + 1 x 33.33, and 25 % of each: 291.66 in all.
  await see(page, '291.66');
  await page.wait(`document.getElementById('credit-owed')?.innerText.includes('291.66')`, 'what the customer will be owed');
  await shoot('credit-review');
  await checkPage(page, { title: 'credit review' });
  await page.click('#credit-next');
  await page.wait(`/^CN-/.test(document.querySelector('h1')?.textContent.trim())`, 'the credit note');
  let now = await invoice(paid.id);
  assert.deepEqual([now.credited, now.outstanding, now.status, now.creditNotes.length], [29166, -29166, 'paid', 1]);

  await open(`/invoices/${paid.id}`, paid.number);
  await see(page, now.creditNotes[0].number);
  await shoot('invoice-owed');
  await page.click('#invoice-owed-button');
  await see(page, 'Pay money back to the customer');
  await put('#invoice-money-amount', '291.67');
  await page.click('#invoice-money-form-save');
  await see(page, 'can be paid back');
  await put('#invoice-money-amount', '291.66');
  await shoot('refund');
  await page.click('#invoice-money-form-save');
  await page.wait(`!document.getElementById('invoice-owed')`, 'nothing is owed any more');
  await see(page, 'Paid back');
  assert.notEqual(await page.evaluate(`document.activeElement?.tagName`), 'BODY', 'the focus is kept');
  now = await invoice(paid.id);
  assert.deepEqual([now.outstanding, now.payments.at(-1).kind, now.payments.at(-1).amount], [0, 'refund', -29166]);
  await open(`/invoices/${paid.id}/credit`, 'New credit note');
  await see(page, '3 of 5 remaining');
  await see(page, '2 of 3 remaining');
});

test('an advance pays an invoice, and an open invoice is written off', { timeout: 300000 }, async () => {
  const customers = (await api(app.url, anna, 'GET', '/api/customers?pageSize=100')).body.items;
  const rich = customers.find(customer => customer.number === 'C-00006');
  const target = await issued(rich.id);
  assert.ok(target.customerAdvance > 10000, 'the demo company holds an advance');
  await open(`/invoices/${target.id}`, target.number);
  await shoot('invoice-advance');
  await page.click('#invoice-advance-button');
  await see(page, 'Pay with the advance');
  await put('#invoice-money-amount', '100');
  await page.click('#invoice-money-form-save');
  await see(page, 'Advance used');
  let now = await invoice(target.id);
  assert.deepEqual([now.outstanding, now.payments[0].kind], [target.gross - 10000, 'advance']);

  await page.click('#invoice-write-off');
  await see(page, 'Write off the invoice');
  await page.click('#invoice-money-form-save');
  await page.wait(`document.getElementById('invoice-money-reason').getAttribute('aria-invalid') === 'true'`, 'the reason is asked for');
  await put('#invoice-money-reason', 'The customer is bankrupt');
  await shoot('write-off');
  await page.click('#invoice-money-form-save');
  await page.wait(`document.querySelector('header, h1')?.closest('main, body').innerText.includes('Written off') && document.getElementById('invoice-pay')?.getAttribute('aria-disabled') === 'true'`, 'written off');
  now = await invoice(target.id);
  assert.deepEqual([now.status, now.outstanding], ['written_off', 0]);
  await shoot('written-off');
  await checkPage(page, { title: 'written-off invoice' });
  await open('/invoices?status=written_off', 'Invoices');
  await see(page, target.number);
  await shoot('invoices-written-off');
  await checkPage(page, { title: 'written-off invoices' });
});

test('sales and the auditor neither credit, pay back nor write off', { timeout: 300000 }, async () => {
  const target = await issued();
  await post(`/api/invoices/${target.id}/payments`, { date: '2026-12-05', amount: target.gross });
  await post(`/api/invoices/${target.id}/credit-note`, { date: '2026-12-06', reason: 'Returned', lines: [{ lineId: target.lines[0].id, quantity: 1 }] });
  for (const person of [SARA, VERA]) {
    await page.send('Network.clearBrowserCookies');
    await signIn(page, app.url, person, 'Dashboard');
    await open(`/invoices/${target.id}`, target.number);
    await page.wait(`!!document.getElementById('invoice-owed')`, 'they see that money is owed');
    for (const id of ['invoice-credit-action', 'invoice-write-off', 'invoice-owed-button']) assert.equal(await has(id), false, `${person.email} ${id}`);
  }
  assert.deepEqual(problems(page, /401|403|422|favicon|Failed to load resource/), []);
});

test('S30 in Norwegian', { timeout: 240000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, ANNA, 'Dashboard');
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'nb-NO,nb' });
  await page.send('Emulation.setLocaleOverride');
  await page.send('Emulation.setLocaleOverride', { locale: 'nb-NO' });
  await open(`/invoices/${paid.id}/credit`, 'Ny kreditnota');
  await see(page, '3 av 5 gjenstår');
  // The row's name is hidden text in the label.
  await page.wait(`[...document.querySelectorAll('label')].some(l => l.getClientRects().length && l.textContent.trim().startsWith('Linje 1, Antall å kreditere'))`, 'the field of line 1');
  await see(page, 'Se over');
  await put('#credit-lines-1-quantity', '4');
  await page.click('#credit-next');
  await see(page, 'Høyst 3 gjenstår på linjen.');
  await shoot('credit-nb');
  await checkPage(page, { title: 'ny kreditnota' });
  assert.deepEqual(problems(page, /401|403|422|favicon|Failed to load resource/), []);
});
