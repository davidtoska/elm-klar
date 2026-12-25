// J19, first half: invoices and payments (S30), with a server of its own, because the cases issue, pay and
// void invoices. The bursar does the work, the registrar only reads, a teacher sees nothing of it.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, checkPage, englishBrowser, goto, people, problems, see, signIn } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  await englishBrowser(page);
});

after(async () => {
  await page?.close();
  await server?.close();
});

const expected = /status of 40[1349]|status of 422|Failed to load resource/;
const option = async (text) => {
  const has = `(o) => o.innerText.replace(/\\s+/g, ' ').includes(${JSON.stringify(text)})`;
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(${has})`, `the option ${text}`);
  await page.evaluate(`(document.querySelectorAll('[data-pick]').forEach((o) => o.removeAttribute('data-pick')), [...document.querySelectorAll('[role=option]')].find(${has}).setAttribute('data-pick', ''))`);
  await page.click('[data-pick]');
};
const present = (selector) => page.wait(`!!document.querySelector(${JSON.stringify(selector)})`, selector);
const absent = (selector) => page.wait(`!document.querySelector(${JSON.stringify(selector)})`, `${selector} to go`);
const has = (selector) => page.evaluate(`!!document.querySelector(${JSON.stringify(selector)})`);
const says = (selector, text) => page.wait(`(document.querySelector(${JSON.stringify(selector)})?.innerText ?? '').replace(/\\s/g, ' ').includes(${JSON.stringify(text)})`, `${selector} to say ${text}`);
const invoices = async (cookie, query) => (await api(server.url, cookie, 'GET', `/api/invoices?${query}`)).body;
const sum = (list, currency) => list.totals.find((t) => t.currency === currency);
// The id in the address, when it is an invoice.
const opened = async () => {
  await page.wait('/^\\/fees\\/invoices\\/\\d+$/.test(location.pathname)', 'the address of the invoice');
  return Number((await page.evaluate('location.pathname')).split('/').pop());
};
// Writes an invoice in the form and saves the draft; answers its id.
const draft = async (student, { price, item }) => {
  await goto(page, `${server.url}/fees/invoices/new`);
  await present('#invoice-save');
  await page.click('#invoice-student');
  await present('#invoice-student-search');
  await page.text('#invoice-student-search', student);
  await option(student);
  await page.wait(`!document.querySelector('#invoice-payer').innerText.includes('Select')`, 'the billing guardian to be chosen');
  if (item) {
    await page.click('#invoice-lines-1-item');
    await option(item);
    await page.wait(`document.querySelector('#invoice-lines-1-description').value !== ''`, 'the line to be filled in from the price list');
  } else {
    await page.text('#invoice-lines-1-description', 'School trip');
    await page.text('#invoice-lines-1-unit', price);
  }
  await page.click('#invoice-save');
  return opened();
};

test('J19 the bursar writes a draft, issues it and records a part payment, and the balance and the status follow', { timeout: 180000 }, async () => {
  await signIn(page, server.url, people.henrik, '/fees/invoices/new');
  await present('#invoice-save');
  // an empty form names what is missing and sends nothing
  await page.click('#invoice-save');
  await page.wait('document.querySelectorAll("#invoice-form [aria-invalid=true]").length >= 3', 'the missing fields to be marked');
  assert.deepEqual(await checkPage(page), []);

  const id = await draft('Nora Vik', { price: '1000' });
  await says('#invoice-total', '1,000.00');
  await says('main', 'Draft');
  assert.equal(await has('#invoice-pay'), false, 'a draft takes no payment');

  // the draft is edited: two of them
  await page.click('#invoice-edit');
  await present('#invoice-lines-1-quantity');
  await page.wait(`document.querySelector('#invoice-lines-1-description').value === 'School trip'`, 'the draft in the form');
  await page.text('#invoice-lines-1-quantity', '2');
  await page.key('s', 2); // Ctrl+S saves the form
  assert.equal(await opened(), id);
  await says('#invoice-total', '2,000.00');

  await page.click('#invoice-issue');
  await present('#invoice-pay');
  await says('h1', 'INV-2026-');
  assert.equal(await has('#invoice-edit'), false, 'an issued invoice is not edited');

  // more than is open is refused in the form; the server refuses it too (TestPaymentOverBalanceRefused)
  await page.click('#invoice-pay');
  await present('#payment-amount');
  await page.text('#payment-amount', '2000.01');
  await page.click('#invoice-dialog-save');
  await page.wait('document.querySelector("#payment-amount").getAttribute("aria-invalid") === "true"', 'the amount to be marked');
  assert.deepEqual(await checkPage(page), []);
  await page.text('#payment-amount', '500');
  await page.text('#payment-reference', 'Giro 12');
  await page.click('#invoice-dialog-save');
  await absent('#payment-amount');
  await says('#invoice-balance', '1,500.00');
  await says('#invoice-paid', '500.00');
  await says('main', 'Partly paid');
  await see(page, 'Giro 12');
  assert.equal(await has('#invoice-void'), false, 'an invoice with a payment is not voided');
  assert.deepEqual(problems(page, expected), []);
});

test('J19 a reversed payment is open again, and a void invoice leaves the sums', { timeout: 180000 }, async () => {
  const henrik = await apiSignIn(server.url, people.henrik);
  await signIn(page, server.url, people.henrik, '/fees/invoices/new');
  const id = await draft('Nora Vik', { price: '300' });
  await page.click('#invoice-issue');
  await present('#invoice-pay');
  await page.click('#invoice-pay');
  await present('#payment-amount');
  await page.text('#payment-amount', '300');
  await page.click('#invoice-dialog-save');
  await says('#invoice-balance', '0.00');
  await absent('#invoice-pay');
  await page.click('[id^=payment-reverse-]');
  await present('#reason-text');
  await page.click('#invoice-dialog-save');
  await page.wait('document.querySelector("#reason-text").getAttribute("aria-invalid") === "true"', 'a reason to be asked for');
  await page.text('#reason-text', 'Paid to the wrong account');
  await page.click('#invoice-dialog-save');
  await says('#invoice-balance', '300.00');
  await see(page, 'Reversed: Paid to the wrong account');
  assert.equal(await has('[id^=payment-reverse-]'), false, 'a payment is reversed once');

  const before = sum(await invoices(henrik, ''), 'NOK');
  await page.click('#invoice-void');
  await present('#reason-text');
  await page.text('#reason-text', 'The trip was cancelled');
  await page.click('#invoice-dialog-save');
  await see(page, 'Voided: The trip was cancelled');
  const after = sum(await invoices(henrik, ''), 'NOK');
  assert.deepEqual([before.totalMinor - after.totalMinor, before.balanceMinor - after.balanceMinor], [30000, 30000]);
  assert.equal((await api(server.url, henrik, 'GET', `/api/invoices/${id}`)).body.invoice?.status ?? 'void', 'void');
  assert.deepEqual(problems(page, expected), []);
});

test('J19 an invoice in euro is in no krone total, and the list filters in the address and issues the selected drafts', { timeout: 180000 }, async () => {
  const henrik = await apiSignIn(server.url, people.henrik);
  const before = await invoices(henrik, '');
  await signIn(page, server.url, people.henrik, '/fees/invoices/new');
  await draft('Daniel Farah', { item: 'Activity fee' });
  await says('#invoice-total', 'EUR 155.00');
  const after = await invoices(henrik, '');
  assert.deepEqual(sum(after, 'NOK'), sum(before, 'NOK'));
  assert.equal(sum(after, 'EUR').totalMinor - sum(before, 'EUR').totalMinor, 15500);

  await goto(page, `${server.url}/fees/invoices?status=draft`);
  await present('tbody a');
  await present('#invoice-total-EUR');
  await see(page, 'Draft');
  const drafts = (await invoices(henrik, 'status=draft')).total;
  await page.click('thead input[type=checkbox]');
  await present('#invoice-issue-selected');
  await page.click('#invoice-issue-selected');
  await see(page, 'Invoices issued');
  assert.ok((await invoices(henrik, 'status=draft')).total < drafts);

  await page.click('button, [role=radio], label', 'Overdue');
  await page.wait('location.search.includes("overdue=true")', 'the filter in the address');
  await page.wait(`(() => { const rows = [...document.querySelectorAll('tbody tr')]; return rows.length > 1 && rows.every((r) => r.innerText.includes('Overdue')); })()`, 'only overdue invoices');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, expected), []);
});

test('J19 the price list changes what the next invoice starts from', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.henrik, '/fees/items');
  await present('[id^=fee-edit-]');
  await page.evaluate(`[...document.querySelectorAll('tbody tr')].find((r) => r.innerText.includes('Activity fee') && r.innerText.includes('NOK')).querySelector('button').click()`);
  await present('#fee-amount');
  await page.text('#fee-amount', '1950');
  await page.click('#fee-save');
  await absent('#fee-amount');
  await see(page, '1,950.00');
  await draft('Nora Vik', { item: 'Activity fee' });
  await says('#invoice-total', '1,950.00');
  assert.deepEqual(problems(page, expected), []);
});

test('the bursar starts at the tiles, and finds the account of a student and of a guardian', { timeout: 120000 }, async () => {
  const henrik = await apiSignIn(server.url, people.henrik);
  const overdue = await invoices(henrik, 'overdue=true');
  await signIn(page, server.url, people.henrik, '/');
  await says('#tile-invoices-overdue', String(overdue.total));
  await page.click('#tile-invoices-overdue');
  await page.wait('location.search.includes("overdue=true")', 'the overdue invoices');

  const one = overdue.items[0];
  await goto(page, `${server.url}/students/${one.studentId}`);
  await present('[role=tab]');
  assert.equal(await page.evaluate(`[...document.querySelectorAll('[role=tab]')].some((t) => /Grades|Attendance/.test(t.innerText))`), false, 'the bursar sees no marks and no absence');
  await page.click('[role=tab]', 'Fees');
  await see(page, one.number);
  await goto(page, `${server.url}/guardians/${one.guardianId}`);
  await present('[role=tab]');
  await page.click('[role=tab]', 'Fees');
  await see(page, one.number);
  await goto(page, `${server.url}/fees/payments`);
  await present('tbody a');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, expected), []);
});

test('the registrar reads invoices and changes none, and a teacher is refused', { timeout: 120000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const open = (await invoices(marte, 'status=issued')).items[0];
  await signIn(page, server.url, people.marte, `/fees/invoices/${open.id}`);
  await says('h1', open.number);
  assert.deepEqual([await has('#invoice-pay'), await has('#invoice-void')], [false, false]);
  await goto(page, `${server.url}/fees/invoices`);
  await present('tbody a');
  assert.equal(await has('#invoice-new'), false);

  await signIn(page, server.url, people.ingrid, '/');
  assert.equal(await page.evaluate(`!!document.querySelector('nav a[href="/fees/invoices"]')`), false);
  await goto(page, `${server.url}/fees/invoices`);
  await see(page, 'access');
  assert.equal(await has('tbody'), false);
  assert.deepEqual(problems(page, expected), []);
});

test('in Norwegian the amounts are typed and shown the Norwegian way', { timeout: 120000 }, async () => {
  const henrik = await apiSignIn(server.url, people.henrik);
  const open = (await invoices(henrik, 'status=issued&currency=NOK')).items.find((i) => i.balanceMinor > 200000);
  const saved = await api(server.url, henrik, 'PUT', '/api/preferences', { locale: 'nb', mode: 'light', density: 'normal' });
  assert.equal(saved.status, 200);
  await signIn(page, server.url, people.henrik, `/fees/invoices/${open.id}`);
  await present('#invoice-pay');
  await page.click('#invoice-pay');
  await present('#payment-amount');
  await page.text('#payment-amount', '1 234,50');
  await page.click('#invoice-dialog-save');
  await absent('#payment-amount');
  await says('#invoice-paid', '1 234,50');
  await says('main', 'Delvis betalt');
  // campus-f3-2: the history writes the amount as the rest of the page
  await says('#invoice-history', 'Betaling på 1 234,50 NOK for');
  assert.ok(!(await page.evaluate('/1234\\.50/.test(document.querySelector("main").innerText)')), 'no amount as it is stored');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, expected), []);
});

// (after the Norwegian case, so Henrik reads Norwegian)
test('campus-2-3 "Select all matching" and "Issue" issue every draft of the list, not only the page', { timeout: 180000 }, async () => {
  const henrik = await apiSignIn(server.url, people.henrik);
  const astrid = await apiSignIn(server.url, people.astrid);
  const students = (await api(server.url, henrik, 'GET', '/api/students?pageSize=100')).body.items;
  for (let left = 30 - (await invoices(henrik, 'status=draft')).total, i = 0; left > 0 && i < students.length; i++) {
    const guardians = (await api(server.url, astrid, 'GET', `/api/students/${students[i].id}`)).body.guardians ?? [];
    const payer = guardians.find((g) => g.isBilling) ?? guardians[0];
    if (!payer) continue;
    const made = await api(server.url, henrik, 'POST', '/api/invoices', { studentId: students[i].id, guardianId: payer.id, kind: 'other', currency: 'NOK', note: '', lines: [{ description: 'School trip', quantity: 1, unitMinor: 10000 }] });
    assert.ok(made.status < 300, `${made.status} ${JSON.stringify(made.body)}`);
    left--;
  }
  const drafts = (await invoices(henrik, 'status=draft')).total;
  assert.ok(drafts > 25, 'more drafts than a page');
  await signIn(page, server.url, people.henrik, '/fees/invoices?status=draft');
  await present('tbody a');
  await page.click('thead input[type=checkbox]');
  await page.click('button', `Velg alle ${drafts} treff`);
  await present('#invoice-issue-selected');
  await page.click('#invoice-issue-selected');
  await see(page, 'Fakturaer utstedt');
  await see(page, `${drafts} utstedt`);
  assert.equal((await invoices(henrik, 'status=draft')).total, 0);
  assert.deepEqual(problems(page, expected), []);
});

// ---- the third fresh tester: the audit log, the tiles of Start and a record that is not the teacher's

test('campus-f3 in Norwegian the audit log has words, days and amounts as the page writes them, and the tiles of Start have whole names', { timeout: 120000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  const speak = async (locale) => assert.equal((await api(server.url, astrid, 'PUT', '/api/preferences', { locale, mode: 'light', density: 'normal' })).status, 200);
  const item = (await api(server.url, astrid, 'GET', '/api/fee-items')).body.find((i) => i.currency === 'NOK');
  assert.equal((await api(server.url, astrid, 'PUT', `/api/fee-items/${item.id}`, { version: item.version, name: item.name, amountMinor: 1234500, active: true })).status, 200);
  const absence = await api(server.url, astrid, 'POST', '/api/absence-notices', { studentId: 2, from: '2026-12-17', to: '2026-12-18', reason: 'illness', text: '' });
  assert.ok(absence.status < 300, JSON.stringify(absence.body));
  await speak('nb');
  try {
    await signIn(page, server.url, people.astrid, '/audit');
    await see(page, 'Pris i prislisten: endret');
    await see(page, 'Fraværsmelding 17.12.2026 til 18.12.2026 registrert');
    const log = (await page.evaluate('document.querySelector("main").innerText')).replace(/\s/g, ' ');
    assert.ok(log.includes(`${item.name}: 12 345,00 NOK`), log);
    assert.doesNotMatch(log, /feeItem|\d{4}-\d\d-\d\d|\d\.\d\d NOK/);
    // the search finds the day as it is shown
    await page.text('#audit-search', '17.12.2026');
    await page.wait('document.querySelectorAll("main tbody tr").length === 1', 'the one entry of that day');
    await goto(page, server.url + '/');
    await see(page, 'Grupper til godkjenning');
    for (const width of [1280, 1024, 390]) {
      await page.setViewport(width, 800);
      const cut = await page.evaluate('[...document.querySelectorAll("[id^=tile-] *")].filter((e) => e.clientWidth > 1 && e.scrollWidth > e.clientWidth + 1).map((e) => e.innerText)');
      assert.deepEqual(cut, [], `${width} px`);
    }
  } finally {
    await page.resetViewport();
    await speak('en');
  }
  assert.deepEqual(problems(page, expected), []);
});

test('campus-f3-3 a record that is not the teacher\'s says why, with no tab or button above the answer', { timeout: 120000 }, async () => {
  const jonas = await apiSignIn(server.url, people.jonas);
  const astrid = await apiSignIn(server.url, people.astrid);
  const refused = async (list, path) => {
    for (const { id } of list) if ((await api(server.url, jonas, 'GET', path(id))).status === 403) return id;
    throw Error('Jonas may read every ' + path('id'));
  };
  const guardian = await refused((await api(server.url, astrid, 'GET', '/api/guardians?pageSize=100')).body.items, (id) => `/api/guardians/${id}`);
  const section = await refused((await api(server.url, astrid, 'GET', '/api/sections?pageSize=100')).body.items, (id) => `/api/sections/${id}/gradebook`);
  await signIn(page, server.url, people.jonas, '/');
  for (const [address, reason] of [
    [`/guardians/${guardian}`, 'You do not teach a child of this guardian.'],
    [`/guardians/${guardian}?tab=messages`, 'You do not teach a child of this guardian.'],
    [`/gradebook/${section}`, 'You do not teach this section.'],
    ['/report-cards/1', 'This is not your own homeroom group.'],
  ]) {
    await goto(page, server.url + address);
    await see(page, reason);
    assert.deepEqual(await page.evaluate('[...document.querySelectorAll("main [role=tab], main button, main table")].map((e) => e.innerText)'), [], address);
    assert.ok(!(await page.evaluate('/It needs|\\.read/.test(document.querySelector("main").innerText)')), address);
    assert.deepEqual(await checkPage(page), [], address);
  }
  assert.deepEqual(problems(page, expected), []);
});
