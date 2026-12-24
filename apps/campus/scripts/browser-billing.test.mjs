// J19, second half: the billing run, reminders, credit notes, the fee documents, the fee report and what a
// guardian sees (S31), with a server of its own, because the cases bill a whole term.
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
const present = (selector) => page.wait(`!!document.querySelector(${JSON.stringify(selector)})`, selector);
const absent = (selector) => page.wait(`!document.querySelector(${JSON.stringify(selector)})`, `${selector} to go`);
const has = (selector) => page.evaluate(`!!document.querySelector(${JSON.stringify(selector)})`);
const read = async (selector) => (await page.evaluate(`document.querySelector(${JSON.stringify(selector)})?.innerText ?? ''`)).replace(/\s/g, ' ');
const says = (selector, text) => page.wait(`(document.querySelector(${JSON.stringify(selector)})?.innerText ?? '').replace(/\\s/g, ' ').includes(${JSON.stringify(text)})`, `${selector} to say ${text}`);
const pick = async (text) => {
  const is = `(o) => o.innerText.includes(${JSON.stringify(text)})`;
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(${is})`, `the option ${text}`);
  await page.evaluate(`[...document.querySelectorAll('[role=option]')].find(${is}).setAttribute('data-pick', '')`);
  await page.click('[data-pick]');
};
const get = async (cookie, path) => (await api(server.url, cookie, 'GET', path)).body;

test('J19 the billing run previews the term, makes one draft per student, and a second run makes none', { timeout: 180000 }, async () => {
  const henrik = await apiSignIn(server.url, people.henrik);
  const active = (await get(henrik, '/api/students?status=active')).total;
  await signIn(page, server.url, people.henrik, '/fees/billing-run');
  await present('#billing-preview');
  assert.equal(await page.evaluate('document.querySelector("#billing-preview").disabled'), true, 'nothing to preview without a term');
  await page.click('#billing-term');
  await pick('Term 2 2026/27');
  await page.click('#billing-preview');
  await present('#billing-new');
  const count = Number((await read('#billing-new')).match(/\d+/)[0]);
  const without = Number((await read('#billing-without-payer')).match(/\d+/)?.[0] ?? 0);
  assert.equal(count + without, active, 'every active student is billed, or named as one without a payer');
  assert.ok(await has('#billing-total-NOK') && await has('#billing-total-EUR'), 'a total per currency');
  assert.deepEqual(await checkPage(page), []);
  await page.click('#billing-run');
  await says('#billing-done', `${count} created, 0 already invoiced`);

  await page.click('#billing-again');
  await page.click('#billing-preview');
  await says('#billing-new', '0');
  await page.click('#billing-run');
  await says('#billing-done', `0 created, ${count} already invoiced`);
  await page.click('#billing-drafts');
  await page.wait('location.search.includes("status=draft")', 'the drafts');
  await present('tbody a');
  assert.deepEqual(problems(page, expected), []);
});

test('J19 an overdue invoice is reminded once in 14 days, and the payer has the message', { timeout: 180000 }, async () => {
  const henrik = await apiSignIn(server.url, people.henrik);
  const late = (await get(henrik, '/api/invoices?overdue=true')).items;
  await signIn(page, server.url, people.henrik, `/fees/invoices/${late[0].id}`);
  await present('#invoice-remind');
  await page.click('#invoice-remind');
  await see(page, 'Reminder sent');
  await page.wait(`document.querySelector('main').innerText.includes('1, last on ')`, 'the reminder on the invoice');
  await page.click('#invoice-remind');
  await says('#invoice-problem', '2026-12-14');

  // the rest from the list: every match, with the one just reminded named in the answer
  await goto(page, `${server.url}/fees/invoices?overdue=true`);
  await present('tbody a');
  await page.click('thead input[type=checkbox]');
  await present('#invoice-remind-selected');
  await page.click('#invoice-remind-selected');
  await see(page, `${late.length - 1} sent, 1 were reminded in the last 14 days.`);
  assert.deepEqual(problems(page, expected), []);
});

test('J19 a credit note comes off the invoice, has its own number and prints with it', { timeout: 180000 }, async () => {
  const henrik = await apiSignIn(server.url, people.henrik);
  const open = (await get(henrik, '/api/invoices?status=issued&currency=NOK')).items.find((i) => i.kind === 'tuition');
  await signIn(page, server.url, people.henrik, `/fees/invoices/${open.id}`);
  await present('#invoice-credit');
  await page.click('#invoice-credit');
  await present('#credit-amount');
  await page.text('#credit-description', 'Activity not offered');
  await page.text('#credit-amount', String(open.balanceMinor / 100 + 1));
  await page.text('#credit-reason', 'The ski week was cancelled');
  await page.click('#invoice-dialog-save');
  await page.wait('document.querySelector("#credit-amount").getAttribute("aria-invalid") === "true"', 'too much to be refused');
  await page.text('#credit-amount', '1800');
  assert.deepEqual(await checkPage(page), []);
  await page.click('#invoice-dialog-save');
  await absent('#credit-amount');
  await see(page, 'The ski week was cancelled');
  const after = await get(henrik, `/api/invoices/${open.id}`);
  assert.deepEqual([after.balanceMinor, after.creditedMinor, after.credits.length], [open.balanceMinor - 180000, 180000, 1]);
  assert.equal(await has('#invoice-void'), false, 'a credited invoice is not voided');

  await page.click('#invoice-print');
  await present('#print-invoice');
  await see(page, 'Tuition is exempt from VAT.');
  await see(page, open.kid);
  await says('#print-invoice-lines', 'Credited');
  assert.equal(await has('nav'), false, 'the document has no shell');
  await goto(page, `${server.url}/print/invoice/${after.credits[0].id}`);
  await see(page, 'Credit note');
  await see(page, open.number);
  await goto(page, `${server.url}/guardians/${open.guardianId}`);
  await present('[role=tab]');
  await page.click('[role=tab]', 'Fees');
  await present('#fees-statement');
  await page.click('#fees-statement');
  await present('#statement-invoices');
  await says('#statement-invoices', after.credits[0].number);
  assert.deepEqual(problems(page, expected), []);
});

test('the fee report has the same sums in the chart, the table and the file', { timeout: 120000 }, async () => {
  const henrik = await apiSignIn(server.url, people.henrik);
  const report = await get(henrik, '/api/reports/fees?currency=NOK');
  await signIn(page, server.url, people.henrik, '/reports/fees');
  await present('#fees-aged-chart');
  await page.wait(`document.querySelectorAll('tbody tr').length >= ${report.aged.length}`, 'a row per year level');
  const digits = (minor) => (minor / 100).toLocaleString('en-US', { minimumFractionDigits: 2 });
  await says('#fees-open', digits(report.totalMinor));
  await says('main', digits(report.aged[0].totalMinor));
  // the chart's text for a screen reader or its table has every year of the table
  for (const row of report.aged) assert.ok((await read('#fees-aged-chart')).includes(String(row.yearLevel)), `Year ${row.yearLevel} in the chart`);
  assert.deepEqual(await checkPage(page), []);
  const file = await api(server.url, henrik, 'GET', '/api/reports/fees.csv?currency=NOK');
  assert.ok(String(file.body).includes((report.aged[0].totalMinor / 100).toFixed(2)), 'the same sum in the file');
  await page.click('button, [role=radio], label', 'EUR');
  await says('#fees-open', 'EUR');
  assert.deepEqual(problems(page, expected), []);
});

test('a guardian sees the invoices of the child in the portal and opens one; the registrar has no billing run', { timeout: 120000 }, async () => {
  const kari = await apiSignIn(server.url, people.kari);
  const children = await get(kari, '/api/portal/children');
  const list = Array.isArray(children) ? children : children.items;
  let child, own;
  for (const c of list) {
    const items = (await get(kari, `/api/portal/children/${c.id}/invoices`)).items;
    if (items.length > 0) [child, own] = [c, items];
  }
  assert.ok(child, 'Kari pays for a child');
  await signIn(page, server.url, people.kari, `/portal/children/${child.id}`);
  await present('[role=tab]');
  await page.click('[role=tab]', 'Fees');
  await see(page, own[0].number);
  assert.deepEqual(await checkPage(page), []);
  await page.click('tbody a', own[0].number);
  await present('#print-invoice');
  await see(page, 'Kari Haugen');
  await goto(page, `${server.url}/fees/invoices`);
  await page.wait(`!document.querySelector('tbody a')`, 'no list of the school');

  await signIn(page, server.url, people.marte, '/fees/invoices');
  await present('tbody a');
  assert.equal(await has('nav a[href="/fees/billing-run"]'), false);
  await goto(page, `${server.url}/fees/billing-run`);
  await see(page, 'access');
  assert.equal(await has('#billing-preview'), false);
  assert.deepEqual(problems(page, expected), []);
});
