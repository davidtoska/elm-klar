import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, harborSignIn, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// The receiving desk (H18), J5 and J6 repeated: Sam scans an EAN twice, types received now and
// damaged, attaches a file and posts; the purchase line shows what was received; focus is on the
// list and the next purchase is selected. Ingrid (Bergen) does not see an Oslo purchase and the
// API refuses her command naming the warehouse.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const people = {
  sam: { email: 'sam@harborsupply.example', password: 'harbor-warehouse-1', name: 'Sam' },
  ingrid: { email: 'ingrid@harborsupply.example', password: 'harbor-warehouse-2', name: 'Ingrid' },
};

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

test('J5 Receive by line: two scans, typed quantities, a file; the purchase line shows the receipt; the next purchase is selected', { timeout: 240000 }, () => withPage(async page => {
  const sam = await apiLogin(server.url, people.sam);
  const expected = (await getApi(server.url, sam, 'receiving')).body.items.filter(i => i.kind === 'purchases' && i.lines.length > 0 && i.lines[0].expected >= 6);
  assert.ok(expected.length >= 2, `Sam has purchases to receive: ${expected.length}`);
  const purchase = expected[0];
  const line = purchase.lines[0];
  const received = Math.min(40, line.expected);
  const scan = (await getApi(server.url, sam, `scan?code=${line.ean}`)).body;
  assert.equal(scan.product, line.product, 'the scan route resolves the EAN');

  await harborSignIn(page, server.url, people.sam, '/#/harbor/receiving');
  await page.wait(`!!document.querySelector('#receiving-item-${purchase.id}')`, 'the purchase in the list');
  await page.click(`#receiving-item-${purchase.id}`);
  await page.wait('!!document.querySelector("#receiving-scan")', 'the scan field');
  await page.text('#receiving-scan', line.ean);
  await page.key('Enter');
  await page.wait('!!document.querySelector("#receiving-scan-result")', 'the scan answer');
  await page.text('#receiving-scan', line.ean);
  await page.key('Enter');
  await page.text('#receiving-scan', '0000000000000');
  await page.key('Enter');
  await see(page, '1 unknown');

  const cell = column => `#receiving-purchase [role=gridcell][id$="_-_${column}"]`;
  await page.wait(`!!document.querySelector(${JSON.stringify(cell('received'))})`, 'the received cell');
  assert.match(await page.evaluate(`document.querySelector(${JSON.stringify(cell('received'))}).innerText`), /2/, 'two scans counted');
  await page.text(cell('received'), String(received));
  await page.key('Enter');
  await page.text(cell('damaged'), '5');
  await page.key('Enter');

  const file = path.join(os.tmpdir(), `harbor-damage-${Date.now()}.txt`);
  fs.writeFileSync(file, 'a photo of the damaged pallet');
  try {
    await page.setFileInputFiles('#receiving-purchase input[type=file]', [file]);
    await see(page, path.basename(file));
    await page.wait('!document.querySelector("#receiving-post")?.disabled', 'Post enabled once the file is staged');
    await page.click('#receiving-post');
    await see(page, 'Receipt posted');
  } finally {
    fs.rmSync(file, { force: true });
  }

  const after = (await getApi(server.url, sam, `purchases/${purchase.id}`)).body;
  assert.equal(after.view.lines.find(l => l.id === line.id).received, received, 'the purchase line shows the received quantity');
  assert.ok(after.related.some(r => r.kind === 'receipts'), 'a receipt exists');
  // Focus is on the list and the next purchase is selected.
  await page.wait('(document.activeElement?.id || "").startsWith("receiving-item-")', 'focus on the list');
  const next = await page.evaluate('document.activeElement.id');
  assert.notEqual(next, `receiving-item-${purchase.id}`, 'the next purchase is selected');
  assert.deepEqual(problems(page, /status of 401|status of 422/), []);
}));

test('The desk fits 390 px with no sideways scroll outside the grid', { timeout: 120000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, people.sam, '/#/harbor/receiving');
  await page.wait('!!document.querySelector("[id^=receiving-item-]")', 'the list');
  try {
    await page.setViewport(390, 844, { mobile: true });
    await page.click('[id^=receiving-item-]');
    await page.wait('!!document.querySelector("#receiving-scan")', 'the scan field');
    assert.equal(await page.evaluate('document.documentElement.scrollWidth <= 390'), true, 'no horizontal scroll at 390 px');
  } finally {
    await page.resetViewport();
  }
}));

test('J6 on the desk: a warehouse member does not see another warehouse\'s purchase, and the API names the warehouse', { timeout: 120000 }, () => withPage(async page => {
  const sam = await apiLogin(server.url, people.sam);
  const ingrid = await apiLogin(server.url, people.ingrid);
  const mine = (await getApi(server.url, sam, 'receiving')).body.items.filter(i => i.kind === 'purchases');
  const hers = new Set((await getApi(server.url, ingrid, 'receiving')).body.items.map(i => i.id));
  const oslo = mine.find(i => !hers.has(i.id));
  assert.ok(oslo, 'an Oslo purchase Ingrid does not see');
  const refused = await command(server.url, ingrid, 'purchases', oslo.id, 'receive-lines', { lines: JSON.stringify([{ line: oslo.lines[0].id, received: 1, damaged: 0, bin: '' }]), warehouse: oslo.warehouse });
  assert.equal(refused.status, 403);
  assert.match(refused.body.message, /warehouse list does not include/);
  await harborSignIn(page, server.url, people.ingrid, '/#/harbor/receiving');
  await page.wait('!!document.querySelector("#receiving-items")', 'the list');
  assert.equal(await page.evaluate(`!!document.querySelector('#receiving-item-${oslo.id}')`), false);
  assert.deepEqual(problems(page, /status of 401|status of 403/), []);
}));

// harbor-2-7.
test('What is typed for one purchase is there again after another was chosen', { timeout: 120000 }, () => withPage(async page => {
  const sam = await apiLogin(server.url, people.sam);
  const [first, second] = (await getApi(server.url, sam, 'receiving')).body.items.filter(i => i.kind === 'purchases' && i.lines.length > 0);
  await harborSignIn(page, server.url, people.sam, '/#/harbor/receiving');
  await page.click(`#receiving-item-${first.id}`);
  await page.text('#receiving-note', 'Two boxes are open');
  await page.text('#receiving-bin', 'Z-99');
  await page.key('Tab');
  await page.click(`#receiving-item-${second.id}`);
  await page.wait('document.querySelector("#receiving-note")?.value === ""', 'the other purchase starts empty');
  await page.click(`#receiving-item-${first.id}`);
  await page.wait('document.querySelector("#receiving-note")?.value === "Two boxes are open"', 'the note is back');
  assert.equal(await page.evaluate('document.querySelector("#receiving-bin").value'), 'Z-99');
}));
