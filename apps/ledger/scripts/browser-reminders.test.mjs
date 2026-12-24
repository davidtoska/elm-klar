// S29 T3: every first reminder of the list is sent in one run; each invoice goes up a level and owes the
// fee more; an invoice on hold is left out. The latest reminder is taken back, the letters print in
// the language of the customer, and the aged table opens rows that sum to the cell.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, fill, frames, gone, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };
const SARA = { email: 'sara.sales@ledger.example', password: 'ledger-sales-1' };
const VERA = { email: 'vera.auditor@ledger.example', password: 'ledger-auditor-1' };

let app;
let page;
let anna;

before(async () => {
  app = await startApp({ name: 'ledger' });
  anna = await sessionCookie(app.url, ANNA);
  const customers = (await api(app.url, anna, 'GET', '/api/customers?active=true&currency=NOK&pageSize=3&sort=name')).body.items;
  for (const customer of customers) {
    const draft = await api(app.url, anna, 'POST', '/api/invoices', { customerId: customer.id, issueDate: '2026-11-02', dueDate: '2026-11-16', currency: 'NOK', note: 'Late',
      lines: [{ description: 'Late vare', quantity: 1, unitPrice: 100000, vatBp: 2500 }] });
    assert.equal(draft.status, 201, draft.text);
    const issued = await api(app.url, anna, 'POST', `/api/invoices/${draft.body.id}/issue`, {});
    assert.equal(issued.status, 200, issued.text);
  }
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

const get = async url => (await api(app.url, anna, 'GET', url)).body;
const candidates = async (query = '') => (await get(`/api/reminders/candidates?pageSize=100${query}`)).items;
const invoice = id => get(`/api/invoices/${id}`);
const minor = text => Math.round(Number(text.replace(/[^\d.-]/g, '')) * 100);

test('T3 the first reminders go out in one run, and a held invoice stays behind', { timeout: 300000 }, async () => {
  const first = await candidates('&level=1');
  assert.ok(first.length >= 2, `${first.length} first reminders`);
  const held = first[0];

  await open(`/invoices/${held.id}`, held.number);
  await page.click('#invoice-hold');
  await see(page, 'Hold the reminders of this invoice');
  await page.click('#hold-form-save');
  await page.wait(`document.querySelectorAll('#hold-form [aria-invalid="true"]').length === 2`, 'both fields are asked for');
  await fill(page, 'Hold until', '2026-12-31');
  await page.evaluate(`document.querySelectorAll('#hold-form input')[1].focus()`);
  await page.send('Input.insertText', { text: 'The customer disputes the delivery' });
  await shoot('hold');
  await page.click('#hold-form-save');
  await page.wait(`!!document.getElementById('invoice-hold-note')`, 'the note of the hold');
  await checkPage(page, { title: 'held invoice' });

  await open('/reminders?level=1', 'Reminders');
  await see(page, first[1].number);
  assert.equal(await page.evaluate(`document.body.innerText.includes(${JSON.stringify(held.number)})`), false, 'the held invoice is out of the list');
  await shoot('reminders');
  await page.click(`thead input[type=checkbox]`);
  await page.wait(`!!document.getElementById('reminder-send')`, 'the bulk action');
  if (first.length - 1 > 25) await click(page, 'button', `Select all ${first.length - 1} matching`);
  await page.click('#reminder-send');
  await see(page, `Send ${first.length - 1} reminder`);
  await see(page, `${((first.length - 1) * 35).toLocaleString('en-US', { minimumFractionDigits: 2 })} in total`);
  await shoot('reminder-dialog');
  await page.click('#reminder-dialog-confirm');
  await page.wait(`!!document.getElementById('reminder-result')`, 'the result');
  await shoot('reminder-result');
  await checkPage(page, { title: 'reminder run' });

  for (const before of first) {
    const now = await invoice(before.id);
    if (before.id === held.id) {
      assert.deepEqual([now.reminderLevel, now.outstanding], [0, before.outstanding], 'the held invoice is untouched');
      continue;
    }
    assert.equal(now.reminderLevel, 1, before.number);
    assert.equal(now.outstanding, before.outstanding + now.reminders[0].fee, before.number);
    assert.ok(now.reminders[0].fee > 0);
  }

  await open(`/invoices/${held.id}`, held.number);
  await page.click('#invoice-release');
  await page.wait(`!!document.getElementById('invoice-hold')`, 'released');
  assert.equal((await invoice(held.id)).holdUntil, '');
});

test('invoices picked in the list come ticked, the letter prints, and the reminder is cancelled', { timeout: 300000 }, async () => {
  // The held one was released in the test before, so it is a candidate again.
  const [target] = await candidates('&level=1');
  await open(`/invoices?status=issued`, 'Invoices');
  await page.wait(`(() => { const row = [...document.querySelectorAll('tbody tr')].find(r => r.innerText.includes(${JSON.stringify(target.number)})); row?.querySelector('input[type=checkbox]').click(); return !!row; })()`, 'the invoice in the list');
  await page.click('#invoice-bulk-remind');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Reminders' && !!document.getElementById('reminder-picked')`, 'the picked invoices');
  await page.wait(`document.querySelector('tbody input[type=checkbox]')?.checked`, 'ticked');
  await page.click('#reminder-send');
  await see(page, 'Send 1 reminder?');
  await fill(page, 'Fee per reminder', '70.01');
  await page.click('#reminder-dialog-confirm');
  await frames(page);
  assert.equal((await invoice(target.id)).reminderLevel, 0, 'a fee above the maximum is not sent');
  await fill(page, 'Fee per reminder', '50');
  await page.click('#reminder-dialog-confirm');
  await page.wait(`!!document.getElementById('reminder-result')`, 'the result');
  const sent = (await invoice(target.id)).reminders[0];
  assert.equal(await page.evaluate(`document.getElementById('reminder-print-${sent.id}').getAttribute('href')`), `/print/reminder/${sent.id}`);

  await open(`/print/reminder/${sent.id}`);
  const norwegian = (await get(`/api/reminders/${sent.id}`)).customer.language === 'nb';
  await see(page, norwegian ? 'Første purring' : 'First reminder');
  await see(page, norwegian ? 'Å betale nå' : 'To pay now');
  await shoot('letter');
  await checkPage(page, { title: 'reminder letter' });

  await open(`/invoices/${target.id}`, target.number);
  await page.click('#reminder-cancel');
  await see(page, 'Cancel the latest reminder?');
  await page.click('#reminder-cancel-dialog-confirm');
  await page.wait(`!document.getElementById('reminder-cancel')`, 'nothing left to cancel');
  await see(page, 'Cancelled');
  await shoot('invoice-reminders');
  assert.equal((await invoice(target.id)).outstanding, target.outstanding);
});

test('an amount of the aged table opens the documents it is the sum of', { timeout: 300000 }, async () => {
  await open('/reports/aged', 'Aged balances');
  await page.wait(`!!document.getElementById('aged-control')`, 'the control account');
  await see(page, 'The total equals account');
  await shoot('aged');
  const cell = await page.evaluate(`(() => { const b = [...document.querySelectorAll('[id^=aged-][id$=-all]')][0]; return { id: b.id, text: b.innerText }; })()`);
  await page.click(`#${cell.id}`);
  await page.wait(`document.querySelectorAll('#aged-drawer tbody tr').length > 0`, 'the documents');
  await shoot('aged-drawer');
  const amounts = await page.evaluate(`[...document.querySelectorAll('#aged-drawer tbody tr')].map(r => r.lastElementChild.innerText)`);
  assert.equal(amounts.map(minor).reduce((a, b) => a + b, 0), minor(cell.text));
  await page.click('#aged-close');
  await gone(page, 'Days late').catch(() => {});
  await page.evaluate(`[...document.querySelectorAll('#aged-side label, #aged-side [role=radio], label')].find(e => e.textContent.trim() === 'Payables').click()`);
  await page.wait(`location.search.includes('side=payables') && document.querySelector('#aged-control')?.innerText.includes('24')`, 'the payables');
  await see(page, 'The total equals account');
  await checkPage(page, { title: 'aged payables' });

  const [some] = await candidates();
  await open(`/customers/${some.customerId}?tab=statement`);
  await page.wait(`!!document.getElementById('customer-statement-print')`, 'the print button');
  await open(`/print/statement/${some.customerId}`);
  await see(page, some.number);
  await shoot('statement');
  await checkPage(page, { title: 'statement of account' });
});

test('sales sends reminders but does not hold; the auditor only reads', { timeout: 300000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, SARA, 'Dashboard');
  const [some] = await candidates('&level=1');
  await open(`/invoices/${some.id}`, some.number);
  assert.equal(await page.evaluate(`!!document.getElementById('invoice-hold')`), false, 'sales does not hold');
  await open('/reminders', 'Reminders');
  await page.click('tbody input[type=checkbox]');
  await page.wait(`!!document.getElementById('reminder-send')`, 'sales sends');
  await open('/reports/aged');
  assert.equal(await page.evaluate(`!!document.getElementById('aged-control')`), false, 'sales does not read the ledger');
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, VERA, 'Dashboard');
  await open('/reminders', 'Reminders');
  await page.wait(`document.querySelectorAll('tbody tr').length > 0`, 'the auditor reads');
  assert.equal(await page.evaluate(`document.querySelectorAll('tbody input[type=checkbox]').length`), 0);
  assert.deepEqual(problems(page, /401|403|422|favicon|Failed to load resource/), []);
});

test('S29 in Norwegian: the reminders, the aged table and the hold', { timeout: 240000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, ANNA, 'Dashboard');
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'nb-NO,nb' });
  await page.send('Emulation.setLocaleOverride');
  await page.send('Emulation.setLocaleOverride', { locale: 'nb-NO' });
  await open('/reminders', 'Purringer');
  await see(page, 'Neste purring');
  await open('/reports/aged', 'Aldersfordelt saldo');
  await see(page, 'Summen er lik konto');
  const [some] = await candidates('&level=1');
  await open(`/invoices/${some.id}`, some.number);
  await page.click('#invoice-hold');
  await see(page, 'Hold tilbake purringer på fakturaen');
  await page.wait(`!/Hold until|Reminder/.test(document.querySelector('#invoice-hold-dialog, [role=dialog]').innerText)`, 'no English label');
  const refused = await fetch(`${app.url}/api/invoices/${some.id}/hold`, { method: 'POST', headers: { Cookie: anna, 'Content-Type': 'application/json', 'Accept-Language': 'nb', 'Idempotency-Key': 'nb-hold' }, body: JSON.stringify({ until: '2026-12-01', reason: '' }) });
  assert.match(await refused.text(), /Velg en dato etter i dag/);
});
