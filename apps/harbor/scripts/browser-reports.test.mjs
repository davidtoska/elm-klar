import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, harborSignIn, see, problems, apiLogin, getApi, users } from './lib-harbor.mjs';

// The three reports (H23). J9: a bar of the late orders opens the list with its count, and the
// receivables footer is the total, its overdue part the finance tile; the period is in the address.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const person = (name, password) => ({ email: `${name}@harborsupply.example`, password, name: name[0].toUpperCase() + name.slice(1) });
const taylor = person('taylor', 'harbor-manager-1');
const priya = person('priya', 'harbor-finance-1');
const sam = person('sam', 'harbor-warehouse-1');

async function withPage(run) {
  const page = await browser({ waitMs: 40000 });
  try { await run(page); } finally { await page.close(); }
}

const digits = text => (text ?? '').replace(/[^\d]/g, '');
const footer = (page, table) => page.evaluate(`[...document.querySelectorAll(${JSON.stringify(table)} + " tfoot td, " + ${JSON.stringify(table)} + " tfoot th")].map(c => c.innerText.trim())`);
const ready = page => page.wait('document.querySelector("#report tfoot, main tfoot") && !document.querySelector("main [aria-busy=true]")', 'the report');

test('J9 Delivery report: a late reason opens the orders it counts', { timeout: 120000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, taylor);
  const report = (await getApi(server.url, session, 'reports/delivery')).body;
  await harborSignIn(page, server.url, taylor, '/#/harbor/reports/delivery');
  await ready(page);
  const reason = report.reasons[0];
  assert.ok(reason, 'the seed has late orders');
  await page.click('#report-late-reasons button');
  await page.wait(`location.hash.includes("reason=${reason.label}")`, 'the orders of the first reason');
  await see(page, 'late or incomplete: ');
  await page.wait(`document.querySelector("main").innerText.includes("of ${reason.values[0]}")`, 'the count of the bar');
  assert.equal((await getApi(server.url, session, `orders?${reason.query}`)).body.total, reason.values[0]);
  assert.deepEqual(problems(page, /401/), []);
}));

test('J9 Receivables report: the footer is the total, the overdue part is the finance tile, a customer opens the invoices', { timeout: 120000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, priya);
  const report = (await getApi(server.url, session, 'reports/receivables')).body;
  const tile = (await getApi(server.url, session, 'dashboard/receivables-late')).body;
  assert.equal(report.overdue, tile.value);
  await harborSignIn(page, server.url, priya, '/#/harbor/reports/receivables');
  await ready(page);
  const cells = await footer(page, 'main table');
  assert.equal(digits(cells.at(-1)), String(report.total));
  assert.equal(digits(await page.evaluate('document.querySelector("#report-overdue").innerText')), String(tile.value));
  assert.ok(await page.evaluate('document.querySelector("#report-export").getAttribute("href").endsWith("reports/receivables.csv")'));
  await page.click('main table tbody a');
  await page.wait('location.hash.includes("invoices?") && location.hash.includes("quick=open")', 'the invoices of the customer');
  await page.wait(`document.querySelector("main").innerText.includes("of ${report.rows[0].invoices}")`, 'as many as in the report');
  assert.deepEqual(problems(page, /401/), []);
}));

test('Sales report: grouping and period are in the address, every grouping has the same footer; a role without margin sees none', { timeout: 180000 }, async () => {
  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, '/#/harbor/reports/sales?from=2026-07-01&to=2026-11-30');
    await ready(page);
    const revenue = digits(await page.evaluate('document.querySelector("#report-revenue").innerText'));
    assert.ok(Number(revenue) > 0);
    assert.equal(digits((await footer(page, 'main table'))[2]), revenue);
    for (const group of ['Category', 'Customer']) {
      await page.evaluate(`[...document.querySelectorAll('#report-group input, #report-group button, [name="report-group"]')].concat([...document.querySelectorAll('label, button')]).find(e => e.textContent.trim() === '${group}').click()`);
      await page.wait(`location.hash.includes("group=${group.toLowerCase()}") && [...document.querySelectorAll("main table")].find(t => t.tFoot)?.tHead.innerText.includes("${group}") === true && !document.querySelector("main [aria-busy=true]")`, `grouped by ${group}`);
      assert.ok((await page.evaluate('location.hash')).includes('from=2026-07-01'), 'the period stays');
      assert.equal(digits((await footer(page, 'main table'))[2]), revenue, group);
    }
    await page.evaluate('history.back()');
    await page.wait('[...document.querySelectorAll("main table")].find(t => t.tFoot)?.tHead.innerText.includes("Category")', 'Back returns to the category');
    assert.deepEqual(problems(page, /401/), []);
  });
  await withPage(async page => {
    await harborSignIn(page, server.url, sam, '/#/harbor/reports/sales');
    await ready(page);
    assert.equal(await page.evaluate('!!document.querySelector("#report-margin")'), false);
    await page.evaluate('location.hash = "#/harbor/reports/receivables"');
    await see(page, 'See invoices, credits and payments');
  });
});
