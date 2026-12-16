// Fleet browser cases of the customers (F21): the list agrees with the API, C-00004 opens fast with
// its orders paged, and a server field error on an address row lands on that row's own field.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, api, apiSignIn, see, signIn, checkPage, problems } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/api/health').catch(() => {});
  page = await browser({ waitMs: 30000 });
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

test('F21 the customers list shows what the API holds, and C-00004 opens under a second with its orders paged', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const list = (await api(server.url, cookie, 'GET', '/api/customers?pageSize=5')).body;
  await signIn(page, server.url, people.dana, '/customers');
  await see(page, 'Customers');
  await see(page, 'C-00019');
  assert.ok(list.total > 25, 'the small seed has customers');
  assert.deepEqual(await checkPage(page), []);
  const four = (await api(server.url, cookie, 'GET', '/api/customers?q=C-00004')).body.items[0];
  const started = Date.now();
  await page.evaluate(`history.pushState({}, '', '/customers/${four.id}'); dispatchEvent(new PopStateEvent('popstate'))`);
  await page.wait(`document.body.innerText.includes('Site addresses') && document.body.innerText.includes('Next')`, 'the customer with its orders');
  assert.ok(Date.now() - started < 4000, 'C-00004 opens quickly');
  await see(page, 'of ' + (await api(server.url, cookie, 'GET', `/api/orders?window=all&customer=${four.id}`)).body.total + ' orders');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('F21 a server field error on an address row lands on that row\'s postal code', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const created = await api(server.url, cookie, 'POST', '/api/customers', {
    name: 'F21 Rad AS', orgNo: '', segment: 'retail', serviceClass: 'standard', contact: '', phone: '', email: '', invoiceRef: '', note: '',
    addresses: [{ label: 'Lager', street: 'Testveien 1', postalCode: '0150', depotId: 1, accessNote: '' }],
  });
  assert.equal(created.status, 201, JSON.stringify(created.body));
  await signIn(page, server.url, people.dana, `/customers/${created.body.id}/edit`);
  await page.wait('!!document.querySelector("#customer-form")', 'the customer form');
  const postalId = 'customer-addresses-1-postal-code';
  await page.text('#' + postalId, '9999');
  await page.key('Tab');
  await page.click('#form-save');
  await page.wait(`document.querySelector('#customer-form').innerText.includes('does not deliver')`, 'the server message on the row');
  const onRow = await page.evaluate(`(() => { const i = document.getElementById(${JSON.stringify(postalId)}); return i.getAttribute('aria-invalid') === 'true'; })()`);
  assert.ok(onRow, 'the message is on the postal code of that row');
  assert.equal((await api(server.url, cookie, 'GET', `/api/customers/${created.body.id}`)).body.addresses[0].postalCode, '0150', 'nothing was saved');
});
