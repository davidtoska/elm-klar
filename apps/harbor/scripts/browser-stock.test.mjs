import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, see, problems, apiLogin, getApi } from './lib-harbor.mjs';

// Stock (H16): J6 warehouse scope (the dialog's button disabled with the reason, the API's 403),
// a hold that shows what it affects before it is confirmed, the ledger by scrolling with its
// filtered sum, and the CSV half of C15 on stock levels.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const people = {
  jamie: { email: 'jamie@harborsupply.example', password: 'harbor-quality-1', name: 'Jamie' },
  taylor: { email: 'taylor@harborsupply.example', password: 'harbor-manager-1', name: 'Taylor' },
  ingrid: { email: 'ingrid@harborsupply.example', password: 'harbor-warehouse-2', name: 'Ingrid' },
};

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

// The first available batch with reservations in `warehouse` (or any warehouse), read through the API.
async function reservedBatch(session, warehouse) {
  const list = (await getApi(server.url, session, 'batches?pageSize=100&sort=id')).body.items.filter(b => b.status === 'available' && (!warehouse || b.warehouse === warehouse));
  for (const b of list) {
    const detail = (await getApi(server.url, session, `stock/${b.id}`)).body;
    if (detail.view.affected.orders > 0) return { id: b.id, view: detail.view };
  }
  throw new Error('the seed has no reserved batch');
}

test('J6 Warehouse scope: Ingrid (Bergen) sees an Oslo batch with its actions disabled and the reason; the API answers 403 naming the warehouse', { timeout: 120000 }, () => withPage(async page => {
  const taylor = await apiLogin(server.url, people.taylor);
  const oslo = (await getApi(server.url, taylor, 'batches?pageSize=100&sort=id')).body.items.find(b => b.status === 'available' && b.warehouse === 'harbor-warehouse-0');
  assert.ok(oslo, 'an Oslo batch');
  await harborSignIn(page, server.url, people.ingrid, `/#/harbor/stock/${oslo.id}`);
  await page.wait('!!document.querySelector("#batch-out-of-scope")', 'the out-of-scope notice');
  assert.match(await page.evaluate('document.querySelector("#batch-out-of-scope").innerText'), /Your warehouse list does not include/);
  await page.wait('!!document.querySelector("#action-adjust")', 'the count action is drawn');
  assert.equal(await page.evaluate('document.querySelector("#action-adjust").getAttribute("aria-disabled")'), 'true');
  // The API refuses the same command: 403 naming the warehouse, and the batch does not change.
  const ingrid = await apiLogin(server.url, people.ingrid);
  const read = (await getApi(server.url, ingrid, `stock/${oslo.id}`)).body;
  const response = await fetch(`${server.url}/api/v1/scope/${ingrid.org}/${ingrid.actor}/stock/${oslo.id}/commands`, {
    method: 'POST',
    headers: { cookie: ingrid.cookie, 'Content-Type': 'application/json', 'X-Harbor-Request': '1', 'Idempotency-Key': 'j6-scope-0001' },
    body: JSON.stringify({ id: 'j6-scope-0001', action: 'adjust', revision: read.record.revision, fields: { difference: '1', reason: 'Counted again.' } }),
  });
  const body = await response.json();
  assert.equal(response.status, 403, JSON.stringify(body));
  assert.equal(body.code, 'forbidden');
  assert.match(body.message, /warehouse list does not include/);
  assert.equal((await getApi(server.url, ingrid, `stock/${oslo.id}`)).body.record.revision, read.record.revision);
  assert.deepEqual(problems(page, /status of 401/), []);
}));

test('A hold shows the affected orders before it is confirmed, and the levels row changes', { timeout: 150000 }, () => withPage(async page => {
  const jamie = await apiLogin(server.url, people.jamie);
  const batch = await reservedBatch(jamie);
  const product = (await getApi(server.url, jamie, `stock/${batch.id}`)).body.record.data.product;
  const levels = async () => (await getApi(server.url, jamie, `stock-levels?pageSize=100&product=${product}`)).body.items.reduce((sum, row) => sum + row.held, 0);
  const heldBefore = await levels();
  await harborSignIn(page, server.url, people.jamie, `/#/harbor/stock/${batch.id}`);
  await page.wait('!!document.querySelector("#batch-affected")', 'the affected notice');
  const notice = await page.evaluate('document.querySelector("#batch-affected").innerText');
  const counted = (n, one) => n === 1 ? `1 ${one}` : `${n} ${one}s`;
  assert.ok(notice.includes(`affects ${counted(batch.view.affected.orders, 'order')}, ${counted(batch.view.affected.units, 'reserved unit')} and `), notice);
  assert.ok(await page.evaluate('document.querySelectorAll("#batch-reservations-table [role=row], #batch-reservations tbody tr").length') > 0, 'the reservations are listed');
  await page.click('#action-hold');
  await page.wait('!!document.querySelector("#command-form")', 'the hold dialog');
  // The count is still on the page while the dialog is open.
  assert.ok(await page.evaluate('!!document.querySelector("#batch-affected")'));
  await page.text('#field-reason', 'Supplier recall notice for this lot.');
  await page.click('button', 'Review and submit');
  await page.wait('!document.querySelector("#command-form")', 'the form closed');
  await see(page, 'quarantined');
  assert.equal((await getApi(server.url, jamie, `stock/${batch.id}`)).body.record.status, 'quarantined');
  assert.ok(await levels() > heldBefore, 'the held column of the levels grew');
  await page.navigate(`${server.url}/#/harbor/stock`);
  await page.wait('!!document.querySelector("#levels-below")', 'the levels page');
  assert.deepEqual(problems(page, /status of 401/), []);
}));

test('Ledger: scrolling loads a second block and the filter sum equals the API; C15 CSV of the levels', { timeout: 150000 }, () => withPage(async page => {
  const taylor = await apiLogin(server.url, people.taylor);
  const all = (await getApi(server.url, taylor, 'movements?limit=1')).body;
  assert.ok(all.total > 150, `the seed has more than two blocks: ${all.total}`);
  await harborSignIn(page, server.url, people.taylor, '/#/harbor/movements');
  await page.wait(`document.body.innerText.includes("of ${all.total} rows")`, 'the first block');
  await page.wait(`document.querySelector("#ledger-sum")?.innerText.replace(/[^0-9-]/g, "") === ${JSON.stringify(String(all.sum))}`, 'the unfiltered sum');
  const requests = () => page.evaluate('performance.getEntriesByType("resource").filter(e => e.name.includes("/movements?")).map(e => e.name)');
  const before = (await requests()).length;
  await page.evaluate(`(() => { const el = [...document.querySelectorAll("*")].filter(e => e.scrollHeight > e.clientHeight + 200 && getComputedStyle(e).overflowY !== "visible").pop(); el.scrollTop = 6000; })()`);
  await page.wait(`performance.getEntriesByType("resource").filter(e => e.name.includes("/movements?") && e.name.includes("offset=1")).length > 0 || performance.getEntriesByType("resource").filter(e => e.name.includes("/movements?")).length > ${before}`, 'a second block asked');
  assert.ok((await requests()).some(url => /offset=(?!0&)\d+/.test(url)), 'a block from a later offset');
  // The kind filter: the sum on the page is the API's sum for the same filter.
  const receipts = (await getApi(server.url, taylor, 'movements?limit=1&kind=receipt')).body;
  await page.click('#ledger-kind');
  await page.click('[role="option"]', 'Receipt');
  await page.wait("location.hash.includes('kind=receipt')", 'the kind in the address');
  await page.wait(`document.querySelector("#ledger-sum")?.innerText.replace(/[^0-9-]/g, "") === ${JSON.stringify(String(receipts.sum))}`, 'the receipt sum');
  // The period, typed in its fields: the address, the sum and a reload follow it.
  const day = n => new Date(Date.now() - n * 86400000).toISOString().slice(0, 10);
  const period = (await getApi(server.url, taylor, `movements?limit=1&kind=receipt&from=${day(60)}&to=${day(10)}`)).body;
  assert.ok(period.total > 0 && period.total < receipts.total, 'the period holds some of the receipts');
  await page.text('#ledger-period-from', day(60));
  await page.text('#ledger-period-to', day(10));
  await page.wait(`location.hash.includes('from=${day(60)}') && location.hash.includes('to=${day(10)}')`, 'the period in the address');
  const periodSum = `document.querySelector("#ledger-sum")?.innerText.replace(/[^0-9-]/g, "") === ${JSON.stringify(String(period.sum))}`;
  await page.wait(periodSum, 'the sum of the period');
  await page.send('Page.reload', {});
  await page.wait(`${periodSum} && document.querySelector('#ledger-period-from')?.value === ${JSON.stringify(day(60))}`, 'the period after a reload');
  // C15, the CSV half: the levels export has a row for each level the list totals.
  const total = (await getApi(server.url, taylor, 'stock-levels?pageSize=25')).body.total;
  const csv = await fetch(`${server.url}/api/v1/scope/${taylor.org}/${taylor.actor}/stock-levels/export.csv`, { headers: { cookie: taylor.cookie } });
  assert.equal(csv.status, 200);
  const lines = (await csv.text()).trim().split(/\r?\n/);
  assert.equal(lines.length - 1, total, 'the CSV has the rows the list counts');
  assert.deepEqual(problems(page, /status of 401/), []);
}));
