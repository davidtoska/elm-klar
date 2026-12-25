import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// Price import (H42, journey J28): Lin uploads a file, the ambiguous price is refused on its row until
// the number format is chosen, one row is left out, and the rest changes in one go.
// HARBOR_SHOTS=<directory> writes a picture of each step at 1280 and 390 px.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const lin = { email: 'lin@harborsupply.example', password: 'harbor-procurement-1', name: 'Lin' };
const address = '/#/harbor/imports/prices';

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

async function shots(page, name) {
  if (!process.env.HARBOR_SHOTS) return;
  for (const [width, height] of [[1280, 1100], [390, 1300]]) {
    await page.send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 500 });
    await new Promise(done => setTimeout(done, 500));
    const { data } = await page.send('Page.captureScreenshot', { format: 'png' });
    fs.writeFileSync(`${process.env.HARBOR_SHOTS}/${name}-${width}.png`, Buffer.from(data, 'base64'));
  }
  await page.send('Emulation.clearDeviceMetricsOverride');
}

const next = page => page.click('#import-next');
const box = title => `[...document.querySelectorAll('tbody tr, [role=row]')].find(r => r.innerText.includes(${JSON.stringify(title)}))?.querySelector('input[type=checkbox], [role=checkbox]')`;

test('J28: a file with an ambiguous price, a row left out, and the prices changed together', async () => withPage(async page => {
  const session = await apiLogin(server.url, lin);
  const product = async id => (await getApi(server.url, session, `products/${id}`)).body.record;
  const dock = await product('harbor-product-dock');
  const arm = await product('harbor-product-002');
  const armPrice = arm.data.price / 100 + 10;
  const file = path.join(os.tmpdir(), `harbor-prices-${Date.now()}.csv`);
  fs.writeFileSync(file, `Varenummer;Navn;Ny pris\n${dock.data.sku};Dock;2.090\n${arm.data.sku};Arm;${armPrice},00\n`);
  try {
    await harborSignIn(page, server.url, lin, '/#/harbor/price-lists/harbor-pricelist-standard');
    await page.click('#import-prices');
    await see(page, 'New prices for the standard list');
    await next(page);
    await see(page, 'Content: Required');
    await page.setFileInputFiles('input[type=file]', [file]);
    await page.wait('[...document.querySelectorAll("textarea")].some(t => t.value.startsWith("Varenummer"))', 'the content of the file');
    await shots(page, 'import-1-file');
  } finally {
    fs.rmSync(file, { force: true });
  }
  await next(page);
  await see(page, 'First values: 2.090');
  await shots(page, 'import-2-columns');
  await next(page);
  await see(page, '2.090 can be read in two ways. Choose the number format.');
  await see(page, '1 of 2 rows are wrong. Nothing was changed.');
  assert.equal(await page.evaluate('document.querySelector("#import-next").disabled'), true, 'no way past a wrong row');
  await shots(page, 'import-3-problem');

  await page.click('#import-back');
  await page.click('label', 'Decimal comma: 1.234,50');
  await next(page);
  await see(page, '2 prices can be changed.');
  await shots(page, 'import-3-ready');
  await next(page);
  await see(page, '2 of 2 rows are imported');
  await page.wait(`!!${box(arm.title)}`, 'the row of the arm');
  await shots(page, 'import-4-review');
  await page.evaluate(`(box => { box.id = box.id || 'arm-box'; })(${box(arm.title)})`);
  await page.click(`[id="${await page.evaluate(`${box(arm.title)}.id`)}"]`);
  await see(page, '1 of 2 rows are imported');
  await next(page);
  await see(page, 'Rows left out');
  await shots(page, 'import-5-commit');
  assert.equal((await product(dock.id)).data.price, dock.data.price, 'nothing has changed before the last step');
  await page.click('#import-next');
  await see(page, 'Why the prices change: Required');
  await page.text('textarea', 'New agreement with the factory.');
  await page.click('#import-next');
  await page.wait('/imports\\/harbor-|imports\\/(?!prices)/.test(location.hash)', 'the page of the import');
  await see(page, 'New agreement with the factory.');
  await shots(page, 'import-6-done');

  const id = (await page.evaluate('location.hash')).split('/').pop();
  const done = (await getApi(server.url, session, `imports/${id}`)).body.record;
  assert.equal(done.status, 'committed');
  assert.deepEqual(done.data.rows.map(r => r.target), [dock.id], 'the row left out is not in the import');
  assert.equal((await product(dock.id)).data.price, 209000);
  assert.equal((await product(arm.id)).data.price, arm.data.price);
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

test('an import that needs an approval is finished by another person, and a role without the right is refused', async () => withPage(async page => {
  const session = await apiLogin(server.url, lin);
  const dock = (await getApi(server.url, session, 'products/harbor-product-dock')).body.record;
  await harborSignIn(page, server.url, lin, address);
  await page.wait('!!document.querySelector("textarea")', 'the first step');
  await page.text('textarea', `sku,price\n${dock.data.sku},1500.00\n`);
  await next(page);
  await see(page, 'First values: 1500.00');
  await next(page);
  await see(page, '1 price can be changed.');
  await next(page);
  await see(page, '1 of 1 rows are imported');
  await next(page);
  await see(page, 'Another person must finish this import');
  assert.equal(await page.evaluate('document.querySelector("#import-next").disabled'), true);
  await shots(page, 'import-approval');
  const plan = (await getApi(server.url, session, 'imports?status=prepared&pageSize=1')).body.items[0].id;

  assert.equal((await command(server.url, session, 'imports', plan, 'commit', { reason: 'I want to' })).status, 409);
  const ellis = await apiLogin(server.url, users.ellis);
  assert.equal((await command(server.url, ellis, 'imports', plan, 'commit', { reason: 'No' })).status, 403);
  // Noor opens it from the list, reads the prices and commits it.
  const reviewer = await browser({ waitMs: 20000 });
  try {
    await harborSignIn(reviewer, server.url, users.noor, `/#/harbor/imports/${plan}`);
    await see(reviewer, 'NOK 1,500.00');
    await shots(reviewer, 'import-record');
    await reviewer.click('button', 'Commit reviewed import');
    await reviewer.wait('!!document.querySelector("#field-reason")', 'the reason');
    await reviewer.text('#field-reason', 'Agreed for the campaign.');
    await reviewer.click('button', 'Review and submit');
    await see(reviewer, 'Agreed for the campaign.');
    await reviewer.wait('document.body.innerText.includes("committed")', 'the finished import');
  } finally {
    await reviewer.close();
  }
  const morgan = await apiLogin(server.url, users.morgan);
  assert.equal((await getApi(server.url, morgan, 'products/harbor-product-dock')).body.record.data.price, 150000);

  const other = await browser({ waitMs: 20000 });
  try {
    await harborSignIn(other, server.url, users.ellis, address);
    await other.wait('!!document.querySelector("#no-access")', 'the page without access');
  } finally {
    await other.close();
  }
  assert.deepEqual(problems(page, /status of (401|409|422)/), []);
}));

test('the import in Norwegian, with the rows pasted', async () => withPage(async page => {
  await harborSignIn(page, server.url, lin, '/#/harbor/settings');
  await page.click('#language-nb');
  await page.wait('document.documentElement.lang === "nb"', 'Norwegian');
  await page.navigate(server.url + address);
  await see(page, 'Importer priser');
  await page.text('textarea', 'sku;pris\nKIT-0002;1.234\n');
  await next(page);
  await see(page, 'Kolonne med ny pris');
  await next(page);
  await see(page, '1.234 kan leses på to måter. Velg tallformatet.');
  await shots(page, 'import-nb');
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));
