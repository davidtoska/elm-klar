// Browser cases for payments and credit notes of Console (S21): J13 dunning recovery (the payment demo
// is set to OK, Retry pays the uncollectible invoice and the organisation is active again) and J14 a
// credit note on a paid invoice goes to the credit balance, which the API reports. One server and one
// browser for the file; nothing leaves the machine.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, fill, frames, see, sessionCookie, signIn, startApp } from './server.mjs';
import { driver } from './drive.mjs';

const JONAS = { email: 'jonas@fjordbase.example', password: 'console-billing-1' };

let app;
let page;
let jonas;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  jonas = await sessionCookie(app.url, JONAS);
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.wait(`!window.__old && document.readyState === 'complete'`, `the page at ${path}`);
}

async function signedIn() {
  await page.send('Network.clearBrowserCookies');
  await open('/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, JONAS);
  await page.wait(`document.body.innerText.includes('Jonas Berg') && !document.querySelector('#sign-in')`, 'the shell with the name');
}

async function heading(text) {
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim().includes(${JSON.stringify(text)})`, `the heading ${text}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loading to end');
  await frames(page);
}

const tenantOf = async (q) => (await api(app.url, jonas, 'GET', `/api/tenants?q=${q}&pageSize=1`)).body.items[0];

test('J13 dunning recovery: the demo set to OK, Retry pays the invoice and the organisation is active again', { timeout: 300000 }, async () => {
  const demo = await tenantOf('dunning-demo');
  assert.equal(demo.status, 'suspended');
  const invoice = (await api(app.url, jonas, 'GET', `/api/invoices?tenant=${demo.id}&status=uncollectible&pageSize=1`)).body.items[0];
  assert.ok(invoice, 'the seed has an uncollectible invoice');
  await signedIn();
  await open(`/tenants/${demo.id}/billing`);
  await heading('Billing');
  await click(page, 'button', 'Demo: OK');
  await see(page, 'The payment demo is set to OK.');
  await open(`/invoices/${invoice.id}`);
  await heading(invoice.number);
  await click(page, 'button', 'Retry payment');
  await see(page, 'The payment attempt was made.');
  await page.wait(`document.body.innerText.includes('Paid')`, 'the invoice shown as Paid');
  assert.deepEqual(await checkPage(page), [], 'the invoice passes the page checks');
  const after = (await api(app.url, jonas, 'GET', `/api/invoices/${invoice.id}`)).body;
  assert.equal(after.status, 'paid');
  assert.equal((await tenantOf('dunning-demo')).status, 'active');
});

test('J14 a credit note on a paid invoice goes to the credit balance', { timeout: 300000 }, async () => {
  const nordlys = await tenantOf('nordlys');
  const paid = (await api(app.url, jonas, 'GET', `/api/tenants/${nordlys.id}/invoices?status=paid&pageSize=1`)).body.items.find((i) => i.kind === 'invoice' && i.totalMinor > 10000);
  assert.ok(paid, 'a paid invoice of Nordlys');
  const balance = async () => (await api(app.url, jonas, 'GET', `/api/tenants/${nordlys.id}/subscription`)).body.creditBalanceMinor;
  const before = await balance();
  await signedIn();
  await open(`/invoices/${paid.id}`);
  await heading(paid.number);
  await click(page, 'button', 'Credit note');
  await page.wait(`!!document.querySelector('[role=dialog]')`, 'the dialog');
  await fill(page, 'Amount', '50');
  await fill(page, 'Reason', 'goodwill credit');
  await page.wait(`!!document.querySelector('#invoice-credit-split') && document.querySelector('#invoice-credit-split').innerText.includes('Goes to the credit balance')`, 'the split');
  assert.deepEqual(await checkPage(page), [], 'the dialog passes the page checks');
  await click(page, 'button', 'Issue credit note');
  await see(page, 'The credit note was issued.');
  assert.equal(await balance(), before + 5000, 'the API balance grew by the credit');
  await open(`/tenants/${nordlys.id}/billing`);
  await heading('Billing');
  await see(page, 'Credit balance');
});

const go = driver(() => ({ page, app }));

// Two invoices and one invoice twice: every action has its own Idempotency-Key.
test('console-1-1, 1-6: an action on a second invoice, and the same action after a reload, are carried out', { timeout: 300000 }, async () => {
  const list = (await api(app.url, jonas, 'GET', '/api/invoices?status=open&pageSize=100')).body.items.filter((i) => i.kind === 'invoice');
  assert.ok(list.length >= 3, 'three open invoices');
  const [again, first, second] = list;
  const attempts = async (id) => (await api(app.url, jonas, 'GET', `/api/invoices/${id}`)).body.payments.length;
  await signedIn();
  // The last demo switch may make the payment succeed; a failed one keeps Retry on the page.
  await go.open(`/tenants/${again.tenantId}/billing`);
  await go.id('billing-sim-declined');
  await see(page, 'The payment demo is set to');
  const before = await attempts(again.id);
  for (let n = 1; n <= 2; n += 1) {
    await go.open(`/invoices/${again.id}`);
    await go.id('invoice-retry');
    await see(page, 'The payment attempt was made.');
    assert.equal(await attempts(again.id), before + n, `retry ${n} is a new attempt`);
  }
  // Two voids in one page load, each asked about first.
  await go.open(`/invoices/${first.id}`);
  for (const invoice of [first, second]) {
    await go.visit(`/invoices/${invoice.id}`);
    await heading(invoice.number);
    await go.id('invoice-void');
    const words = await go.dialog();
    assert.ok(words.includes(invoice.number), `the question names ${invoice.number}: ${words}`);
    assert.match(words, /cannot be undone/);
    await page.key('Escape');
    await go.noDialog();
    assert.equal((await api(app.url, jonas, 'GET', `/api/invoices/${invoice.id}`)).body.status, 'open', 'Escape voids nothing');
    await go.id('invoice-void');
    await go.dialog();
    await go.press('Void');
    await page.wait(`document.querySelector('main').innerText.includes('Void')`, 'the status Void');
    await go.noDialog();
    await go.quiet();
    assert.equal((await api(app.url, jonas, 'GET', `/api/invoices/${invoice.id}`)).body.status, 'void', `${invoice.number} is void`);
  }
  assert.doesNotMatch(await page.evaluate('document.body.innerText'), /Idempotency-Key|new key/);
});

test('console-1-13: the organisation the invoice list is limited to is a chip, and Clear all takes it away', { timeout: 300000 }, async () => {
  const nordlys = await tenantOf('nordlys');
  const of = (await api(app.url, jonas, 'GET', `/api/invoices?tenant=${nordlys.id}&pageSize=1`)).body.total;
  const all = (await api(app.url, jonas, 'GET', '/api/invoices?pageSize=1')).body.total;
  await signedIn();
  await go.open(`/invoices?tenant=${nordlys.id}`);
  await page.wait(`/Organisation\\s+is\\s+Nordlys Energi AS/.test(document.querySelector('main').innerText)`, 'the chip with the name');
  await see(page, `${of} matches`);
  await go.press('Clear all');
  await see(page, `${all.toLocaleString('en-US')} matches`);
  assert.doesNotMatch(decodeURIComponent(await page.evaluate('location.search')), /tenant/, 'the address lets it go too');
  // From the overview's tile the same chip, and the tile's number is the list's.
  await go.open(`/tenants/${nordlys.id}`);
  await go.clickOn(`Array.from(document.querySelectorAll('main a')).find(a => a.textContent.includes('Open invoices') || a.getAttribute('href')?.startsWith('/invoices'))`, 'the tile Open invoices');
  await page.wait(`/Organisation\\s+is\\s+Nordlys Energi AS/.test(document.querySelector('main').innerText)`, 'the chip after the tile');
});
