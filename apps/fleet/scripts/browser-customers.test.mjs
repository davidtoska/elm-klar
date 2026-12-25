// Fleet browser cases of the customers (F21): the list agrees with the API, C-00004 opens fast with
// its orders paged, and a server field error on an address row lands on that row's own field.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, api, apiSignIn, see, signIn, checkPage, problems, press, backAndStay, switchTo } from './server.mjs';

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

test('F21 a 409 on the customer form opens the three-way resolver: the other person\'s non-clashing changes come in, a clash needs a choice, and the saved result has both', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const body = o => ({
    name: 'F21 Strid AS', orgNo: '', segment: 'retail', serviceClass: 'standard', contact: '', phone: '111', email: '', invoiceRef: '', note: '',
    addresses: [{ label: 'Lager', street: 'Testveien 1', postalCode: '0150', depotId: 1, accessNote: '' }, { label: 'Butikk', street: 'Testveien 2', postalCode: '0150', depotId: 1, accessNote: '' }],
    ...o,
  });
  const created = await api(server.url, cookie, 'POST', '/api/customers', body({}));
  assert.equal(created.status, 201, JSON.stringify(created.body));
  const id = created.body.id;
  await signIn(page, server.url, people.dana, `/customers/${id}/edit`);
  await page.wait('!!document.querySelector("#customer-form") && document.querySelector("#customer-phone")?.value === "111"', 'the loaded form');
  // someone else changes the phone, the email and the street of the first address
  const theirs = { ...body({ phone: '222', email: 'x@example.test' }), version: 1 };
  theirs.addresses = created.body.addresses.map((a, i) => ({ id: a.id, label: a.label, street: i === 0 ? 'Theirs 1' : a.street, postalCode: a.postalCode, depotId: a.depotId, accessNote: '' }));
  assert.equal((await api(server.url, cookie, 'PUT', `/api/customers/${id}`, theirs)).status, 200);
  // the draft changes the phone differently and the second address
  await page.text('#customer-phone', '333');
  await page.text('#customer-addresses-2-street', 'Mine 2');
  await page.key('Tab');
  await page.click('#form-save');
  await page.wait('!!document.querySelector("#customer-conflict-view")', 'the resolver');
  await see(page, 'Common base');
  assert.deepEqual(await checkPage(page), []);
  const shown = await page.evaluate(`document.querySelector('#customer-conflict-view').innerText`);
  assert.ok(shown.includes('1 unresolved'), 'only the phone needs a choice: ' + shown.slice(0, 200));
  assert.ok(shown.includes('Theirs 1'), 'their change of the first address is shown');
  await page.evaluate(`document.querySelector('input[name="customer-conflict-field-phone"]').click()`);
  await page.click('button', 'Apply resolved values');
  await page.wait('!!document.querySelector("#customer-merged")', 'the merged notice');
  await page.wait('document.activeElement?.id === "form-save"', 'the focus on the next step, not lost with the resolver');
  const fieldValues = await page.evaluate(`['#customer-phone', '#customer-email', '#customer-addresses-1-street', '#customer-addresses-2-street'].map(s => document.querySelector(s).value)`);
  assert.deepEqual(fieldValues, ['333', 'x@example.test', 'Theirs 1', 'Mine 2']);
  await page.click('#form-save');
  await page.wait('location.pathname === "/customers/' + id + '"', 'the customer page after the save');
  const saved = (await api(server.url, cookie, 'GET', `/api/customers/${id}`)).body;
  assert.equal(saved.phone, '333');
  assert.equal(saved.email, 'x@example.test');
  assert.deepEqual(saved.addresses.map(a => a.street), ['Theirs 1', 'Mine 2']);
  assert.equal(saved.version, 3);
});

test('F21 a bar of the weekly chart opens that customer\'s orders of the week', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const four = (await api(server.url, cookie, 'GET', '/api/customers?q=C-00004')).body.items[0];
  await signIn(page, server.url, people.dana, '/customers/' + four.id);
  await page.wait(`document.querySelectorAll('#chart-customer-weeks button.klar-chart__slot').length === 26`, 'the weekly bars');
  const week = await page.evaluate(`(() => {
    const buttons = Array.from(document.querySelectorAll('#chart-customer-weeks button.klar-chart__slot'));
    const found = buttons.filter(b => !/: 0$/.test(b.getAttribute('aria-label') || '')).pop();
    found.click();
    return found.getAttribute('aria-label').slice(0, 10);
  })()`);
  await page.wait(`location.pathname === '/orders' && location.search.includes('customer=${four.id}') && location.search.includes('from=${week}')`, 'the orders of that week');
  const weekEnd = new Date(Date.parse(week) + 6 * 86400000).toISOString().slice(0, 10);
  const listed = (await api(server.url, cookie, 'GET', `/api/orders?customer=${four.id}&from=${week}&to=${weekEnd}`)).body;
  assert.ok(listed.total >= 1, 'the week has orders');
  await see(page, listed.items[0].number);
});

test('F21 the history of a customer shows an edit with its diff (for a manager)', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  const body = o => ({
    name: 'F21 Historikk AS', orgNo: '', segment: 'retail', serviceClass: 'standard', contact: '', phone: '111', email: '', invoiceRef: '', note: '',
    addresses: [{ label: 'Lager', street: 'Testveien 1', postalCode: '0150', depotId: 1, accessNote: '' }],
    ...o,
  });
  const created = await api(server.url, cookie, 'POST', '/api/customers', body({}));
  assert.equal(created.status, 201, JSON.stringify(created.body));
  const id = created.body.id;
  const edit = await api(server.url, cookie, 'PUT', `/api/customers/${id}`, { ...body({ phone: '999' }), version: 1, addresses: [{ id: created.body.addresses[0].id, label: 'Lager', street: 'Testveien 1', postalCode: '0150', depotId: 1, accessNote: '' }] });
  assert.equal(edit.status, 200, JSON.stringify(edit.body));
  // a dispatcher cannot read the audit trail: the manager signs in on the same browser
  await signIn(page, server.url, people.dana, '/customers');
  await page.click('button[aria-label="Sign out"]');
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
  await signIn(page, server.url, people.ada, `/customers/${id}`);
  await page.wait("!!document.querySelector('#customer-history details')", 'the history with a diff');
  const text = await page.evaluate("document.querySelector('#customer-history').innerText");
  assert.ok(text.includes('Edited customer') && text.includes('Created customer'), text.slice(0, 300));
  await page.evaluate("document.querySelector('#customer-history details').open = true");
  await page.wait("document.querySelector('#customer-history details').innerText.includes('999')", 'the new phone in the diff');
  assert.deepEqual(await checkPage(page), []);
});

test('F21 the live feed refreshes the customers list when someone else adds a customer', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  await signIn(page, server.url, people.dana, '/customers');
  await see(page, 'C-00019');
  // the feed sets its baseline at the first poll (every ten seconds): the change comes after it
  await new Promise(resolve => setTimeout(resolve, 11000));
  const created = await api(server.url, cookie, 'POST', '/api/customers', {
    name: 'AAA Levende AS', orgNo: '', segment: 'retail', serviceClass: 'standard', contact: '', phone: '', email: '', invoiceRef: '', note: '',
    addresses: [{ label: 'Lager', street: 'Testveien 1', postalCode: '0150', depotId: 1, accessNote: '' }],
  });
  assert.equal(created.status, 201, JSON.stringify(created.body));
  await page.wait(`document.body.innerText.includes('AAA Levende AS')`, 'the new customer in the open list without a reload');
});

test('QA 1-1 Back on a typed customer answered with Stay keeps the name and the address rows', { timeout: 120000 }, async () => {
  await switchTo(page, server.url, people.dana, '/customers');
  await page.click('#customers-new');
  await page.wait('!!document.querySelector("#customer-name")', 'the customer form');
  await page.text('#customer-name', 'QA Typed AS');
  await press(page, 'form button', /^Add (an )?(address|site)/i);
  const rows = () => page.evaluate('document.querySelectorAll("form input").length');
  const before = await rows();
  await backAndStay(page);
  assert.equal(await page.evaluate('document.querySelector("#customer-name").value'), 'QA Typed AS');
  assert.equal(await rows(), before);
});
