// S36: approved bills are ticked, put in a run with a day and an account, and the file for the bank is
// ready. A bill in a run is not offered twice, a run is taken back while nothing of it is paid, an
// auditor reads without buttons and sales never comes in.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, fill, frames, gone, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };
const KARI = { email: 'kari.controller@ledger.example', password: 'ledger-controller-1' };
const INGRID = { email: 'ingrid.admin@ledger.example', password: 'ledger-admin-1' };
const VERA = { email: 'vera.auditor@ledger.example', password: 'ledger-auditor-1' };
const SARA = { email: 'sara.sales@ledger.example', password: 'ledger-sales-1' };

let app;
let page;
let anna;
let run;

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
  await page.wait(`document.querySelector('h1')?.textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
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

async function as(user) {
  await page.evaluate(`fetch('/api/session', { method: 'DELETE', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'out-' + Date.now() } }).then(() => true)`);
  await signIn(page, app.url, user, 'Dashboard');
}

const get = async url => (await api(app.url, anna, 'GET', url)).body;
const payable = async () => (await get('/api/payment-runs/payable')).bills;

async function tick(numbers) {
  for (const number of numbers) {
    await page.wait(`(() => { const row = [...document.querySelectorAll('#payable-card tbody tr')].find(r => r.innerText.includes(${JSON.stringify(number)})); row?.querySelector('input[type=checkbox]').click(); return !!row; })()`, `the bill ${number}`);
    await frames(page);
  }
}

async function createRun(numbers) {
  await open('/bills/pay', 'Pay bills');
  await tick(numbers);
  await page.click('#payment-run-ask');
  await page.wait(`!!document.getElementById('payment-run-form')`, 'the dialog');
  await frames(page);
}

test('ledger-f3-2: the search of the bills to pay and of the aged balances survives a reload and Back', { timeout: 240000 }, async () => {
  const bill = (await payable())[0].number;
  const customer = (await get('/api/reports/aged?side=receivables')).items[0].partyName;
  for (const [address, heading, scope, name] of [['/bills/pay', 'Pay bills', '#payable-card', bill], ['/reports/aged', 'Aged balances', 'main', customer]]) {
    const box = `document.querySelector('${scope} input[type=search], ${scope} input[placeholder^=Search]')`;
    const rows = `[...${box}.closest('.klar-table').querySelectorAll('tbody tr')].map(r => r.innerText)`;
    const only = `${box}?.value === ${JSON.stringify(name)} && ${rows}.length > 0 && ${rows}.every(r => r.includes(${JSON.stringify(name)}))`;
    await open(address, heading);
    const all = await page.evaluate(`${rows}.length`);
    await page.evaluate(`${box}.focus()`);
    await page.send('Input.insertText', { text: name });
    await page.wait(`new URLSearchParams(location.search).get('search') === ${JSON.stringify(name)} && ${only}`, `the search in the address of ${address}`);
    assert.ok(await page.evaluate(`document.activeElement === ${box}`), 'the search keeps the focus');
    assert.ok(await page.evaluate(`${rows}.length`) < all, 'fewer rows');
    await page.send('Page.reload');
    await page.wait(only, 'the search after a reload');
    await click(page, 'link', 'Suppliers');
    await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Suppliers'`, 'another page');
    await page.evaluate('history.back()');
    await page.wait(only, 'the search after Back');
  }
});

test('two bills are put in a run from the list of bills, and the bank file has them', { timeout: 240000 }, async () => {
  const before = await payable();
  assert.ok(before.length >= 3, `${before.length} bills to pay in the seed`);
  const [first, second] = before;

  await open('/bills', 'Bills');
  await page.click('#bill-pay-runs');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Pay bills'`, 'the page');
  await see(page, first.number);
  await see(page, 'PR-000001');
  await shoot('payruns');
  assert.deepEqual(await checkPage(page), [], 'the page is clean');

  await tick([first.number, second.number]);
  await page.click('#payment-run-ask');
  await page.wait(`!!document.getElementById('payment-run-form')`, 'the dialog');
  await see(page, '2 bills');
  await shoot('payrun-dialog');
  assert.deepEqual(await checkPage(page), [], 'the dialog is clean');

  await fill(page, 'Payment date', '2026-12-01');
  await page.click('#payment-run-form-save');
  await see(page, 'The payment date cannot be in the past.');
  await fill(page, 'Payment date', '2026-12-16');
  await page.click('#payment-run-form-save');
  await page.wait(`/^\\/bills\\/pay\\/\\d+$/.test(location.pathname)`, 'on the page of the run');
  await see(page, 'Waiting for the bank');
  await see(page, first.number);
  run = (await get('/api/payment-runs')).items[0];
  assert.equal(run.total, first.outstanding + second.outstanding);
  assert.equal(run.payDate, '2026-12-16');
  await shoot('payrun');
  assert.deepEqual(await checkPage(page), [], 'the run is clean');

  const href = await page.evaluate(`document.getElementById('payment-run-file').getAttribute('href')`);
  const file = await page.evaluate(`fetch(${JSON.stringify(href)}).then(r => r.text())`);
  assert.equal(file.trim().split('\n').length, 3, file);
  assert.ok(file.includes((first.outstanding / 100).toFixed(2)), file);

  const now = (await payable()).map(b => b.id);
  assert.equal(now.includes(first.id) || now.includes(second.id), false, 'not offered twice');
  await open(`/bills/${first.id}`, first.number);
  await page.wait(`document.getElementById('bill-facts')?.innerText.includes(${JSON.stringify(run.number)})`, 'the bill names its run');
  await shoot('bill-in-run');
});

test('a run with a paid bill cannot be cancelled, an untouched one can', { timeout: 240000 }, async () => {
  const bill = run.items[0];
  await open(`/bills/${bill.billId}`, bill.number);
  await page.click('#bill-pay');
  await page.wait(`!!document.getElementById('bill-payment-form')`, 'the payment dialog');
  await fill(page, 'Date', '2026-12-13');
  await page.click('#bill-payment-form-save');
  await page.wait(`!document.getElementById('bill-facts')?.innerText.includes(${JSON.stringify(run.number)})`, 'a paid bill waits in no run');
  await open(`/bills/pay/${run.id}`, run.number);
  await see(page, '1 of 2 paid');
  assert.equal(await page.evaluate(`(() => { const b = document.getElementById('payment-run-cancel'); return b.disabled || b.getAttribute('aria-disabled') === 'true'; })()`), true, 'cancel is off');

  const [next] = await payable();
  await createRun([next.number]);
  await see(page, '1 bill');
  await page.click('#payment-run-form-save');
  await page.wait(`/^\\/bills\\/pay\\/\\d+$/.test(location.pathname)`, 'the second run');
  await page.click('#payment-run-cancel');
  await see(page, 'Cancel run?');
  await click(page, 'button', 'Keep the run');
  await gone(page, 'Cancel run?');
  await page.click('#payment-run-cancel');
  await see(page, 'Cancel run?');
  await page.click('#payment-run-cancel-dialog-confirm');
  await see(page, 'Cancelled');
  await page.wait(`!document.getElementById('payment-run-file')`, 'no file for a cancelled run');
  assert.ok((await payable()).some(b => b.id === next.id), 'the bill can be paid again');
});

test('every role: controller and admin may pay, the auditor reads, sales is refused', { timeout: 240000 }, async () => {
  for (const user of [KARI, INGRID]) {
    await as(user);
    await open('/bills/pay', 'Pay bills');
    await page.wait(`!!document.querySelector('#payable-card tbody input[type=checkbox]')`, `${user.email} may tick`);
    await open(`/bills/pay/1`, 'PR-000001');
    await page.wait(`!!document.getElementById('payment-run-cancel')`, `${user.email} may cancel`);
  }
  await as(VERA);
  await open('/bills/pay', 'Pay bills');
  await see(page, 'PR-000001');
  assert.equal(await page.evaluate(`document.querySelectorAll('#payable-card tbody input[type=checkbox]').length`), 0, 'the auditor ticks nothing');
  await open(`/bills/pay/1`, 'PR-000001');
  assert.equal(await page.evaluate(`!document.getElementById('payment-run-cancel') && !!document.getElementById('payment-run-file')`), true, 'the auditor has the file only');
  await as(SARA);
  await page.navigate(`${app.url}/bills/pay`);
  await page.wait(`!!document.querySelector('h1') && !document.querySelector('[aria-busy="true"]')`, 'an answer');
  await frames(page);
  assert.equal(await page.evaluate(`!!document.getElementById('payable-card')`), false, 'sales does not see the page');
});

test('in Norwegian and narrow the pages are clean', { timeout: 240000 }, async () => {
  await as(ANNA);
  const saved = await page.evaluate(`fetch('/api/session').then(r => r.json()).then(s => s.preferences)`);
  await page.evaluate(`fetch('/api/preferences', { method: 'PUT', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'nb-' + Date.now() }, body: JSON.stringify({ ...${JSON.stringify(saved)}, locale: 'nb' }) }).then(r => r.status)`);
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 900, deviceScaleFactor: 1, mobile: false });
  await open('/bills/pay', 'Betal regninger');
  await see(page, 'Regninger å betale');
  assert.deepEqual(await checkPage(page), [], 'the page is clean');
  await open(`/bills/pay/${run.id}`, run.number);
  await see(page, '1 av 2 betalt');
  assert.deepEqual(await checkPage(page), [], 'the run is clean');
  await shoot('payrun-nb');
  assert.deepEqual(problems(page, /favicon|api\/session|status of 422/), [], 'nothing on the console');
});
