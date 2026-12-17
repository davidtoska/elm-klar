// S23 Live data: another person's write reaches the open page through /api/changes (C16 on the cash
// tile), and a refresh from the polling leaves typing and an open dialog alone. The poll is every
// 10 seconds, so a case waits up to 40 s for it.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, click, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const KARI = { email: 'kari.controller@ledger.example', password: 'ledger-controller-1' };
const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };

let app;
let page;
let cookie;

before(async () => {
  app = await startApp({ name: 'ledger' });
  page = await browser({ waitMs: 60000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  cookie = await sessionCookie(app.url, ANNA);
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function settled() {
  await page.wait(`!document.querySelector('[aria-busy="true"]') && !document.body.innerText.includes('Loading')`, 'loading to end');
  await frames(page);
}

const text = id => page.evaluate(`document.getElementById(${JSON.stringify(id)})?.innerText ?? ''`);

test('C16 the cash tile follows a colleague\'s entry without a reload', { timeout: 120000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, KARI, 'Dashboard');
  await settled();
  await page.wait(`/\\d/.test(document.getElementById('tile-cash')?.innerText ?? '')`, 'the cash tile has its figure');
  const before = await text('tile-cash');
  const accounts = (await api(app.url, cookie, 'GET', '/api/accounts?pageSize=200')).body.items;
  const id = code => accounts.find(a => a.code === code).id;
  const posted = await api(app.url, cookie, 'POST', '/api/journal', { date: '2026-12-10', memo: 'S23 live', currency: 'NOK',
    lines: [{ accountId: id('6800'), debit: 98765 }, { accountId: id('1920'), credit: 98765 }] });
  assert.equal(posted.status, 201, posted.text);
  await page.wait(`(document.getElementById('tile-cash')?.innerText ?? '') !== ${JSON.stringify(before)}`, 'the cash tile shows the new figure', 40000);
  assert.notEqual(await text('tile-cash'), before);
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

async function newInvoice(note) {
  const customer = (await api(app.url, cookie, 'GET', '/api/customers?pageSize=5&country=NO')).body.items[0];
  const draft = await api(app.url, cookie, 'POST', '/api/invoices', { customerId: customer.id, issueDate: '2026-12-10', currency: 'NOK', note,
    lines: [{ description: `${note} vare`, quantity: 1, unitPrice: 50000, vatBp: 2500 }] });
  assert.equal(draft.status, 201, draft.text);
  return (await api(app.url, cookie, 'POST', `/api/invoices/${draft.body.id}/issue`, {})).body;
}

test('S23 a refresh from the polling keeps focus and typing in the search field', { timeout: 120000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, KARI, 'Dashboard');
  await page.navigate(app.url + '/invoices');
  await settled();
  const box = `document.querySelector('input[type=search], input[placeholder="Search the books"]')`;
  await page.wait(`!!${box}`, 'the search field');
  await page.evaluate(`${box}.focus()`);
  await page.send('Input.insertText', { text: 'INV-0' });
  await page.wait(`location.search.includes('search=')`, 'the search in the address');
  await settled();
  await new Promise(resolve => setTimeout(resolve, 1500));
  const issued = await newInvoice('S23 live list');
  assert.match(issued.number ?? '', /^INV-\d+$/, 'the invoice is issued with a number');
  assert.equal(await page.evaluate(`document.body.innerText.includes(${JSON.stringify(issued.number)})`), false, 'the list does not show it yet');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(issued.number)})`, `the new invoice ${issued.number} reaches the list`, 40000);
  assert.equal(await page.evaluate(`document.activeElement === ${box}`), true, 'focus stays in the search field');
  assert.equal(await page.evaluate(`${box}.value`), 'INV-0', 'the typing is kept');
});

test('S23 a refresh from the polling does not close the payment modal', { timeout: 120000 }, async () => {
  const issued = await newInvoice('S23 live modal');
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, KARI, 'Dashboard');
  await page.navigate(`${app.url}/invoices/${issued.id}`);
  await settled();
  await click(page, 'button', 'Register payment');
  await page.wait(`!!document.querySelector('#payment-form')`, 'the payment modal');
  await newInvoice('S23 live modal other');
  await new Promise(resolve => setTimeout(resolve, 22000));
  assert.equal(await page.evaluate(`!!document.querySelector('#payment-form')`), true, 'the modal is still open after two polls');
  await see(page, '1920');
});
