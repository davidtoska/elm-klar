import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { writeFileSync } from 'node:fs';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, signOut, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// Price lists (H37, journey J23): Lin makes a price change, types two prices, adjusts a category by 4 %
// and asks for approval; Noor approves; a quotation that was made before keeps its price.
// HARBOR_SHOTS=<directory> writes a picture of each new screen at 1280 and 390 px.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const lin = { email: 'lin@harborsupply.example', password: 'harbor-procurement-1', name: 'Lin' };
const allowed = /status of (401|409|422)/;
const standard = 'harbor-pricelist-standard';

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

async function shots(page, name) {
  if (!process.env.HARBOR_SHOTS) return;
  for (const [width, height] of [[1280, 1500], [390, 1700]]) {
    await page.send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 500 });
    await new Promise(done => setTimeout(done, 500));
    const { data } = await page.send('Page.captureScreenshot', { format: 'png' });
    writeFileSync(`${process.env.HARBOR_SHOTS}/${name}-${width}.png`, Buffer.from(data, 'base64'));
  }
  await page.send('Emulation.clearDeviceMetricsOverride');
}

// Types a price into the new-price cell of the nth row, as a person does: the cell, the digits, Enter.
async function price(page, row, value) {
  const cell = `[...document.querySelectorAll('[role=grid] [role=gridcell][id$="_-_next"]')][${row}]`;
  await page.wait(`!!${cell}`, 'the cell');
  await page.click(`[id="${await page.evaluate(`${cell}.id`)}"]`);
  await page.key('F2');
  await page.wait('document.activeElement?.tagName === "INPUT"', 'the open cell');
  await page.key('a', 2);
  await page.send('Input.insertText', { text: value });
  await page.key('Enter');
}

const day = async days => {
  const at = new Date(Date.now() + days * 86400000);
  return at.toISOString().slice(0, 10);
};

test('J23: a price change from the grid to the approval, and a quotation that keeps its price', { timeout: 240000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, lin);
  const noor = await apiLogin(server.url, users.noor);
  const quotation = (await getApi(server.url, noor, 'quotations?status=sent&pageSize=1')).body.items[0].id;
  const kept = JSON.stringify((await getApi(server.url, noor, `quotations/${quotation}`)).body.view.lines);

  await harborSignIn(page, server.url, lin, `/#/harbor/price-lists/${standard}`);
  await see(page, 'No price change has been made for this list.');
  await page.wait('document.querySelectorAll("#list-prices-card tbody tr").length > 2', 'the prices of the first category');
  await shots(page, 'price-list');
  await page.click('#action-change-prices');
  await page.wait('!!document.querySelector("#field-validFrom")', 'the day');
  await page.text('#field-validFrom', await day(10));
  await page.key('Tab');
  await page.click('button', 'Review and submit');
  await page.wait('location.hash.startsWith("#/harbor/price-changes/") && !!document.querySelector("[role=grid]")', 'the draft with its grid');
  const id = (await page.evaluate('location.hash')).split('/').pop();
  assert.equal(await page.evaluate('document.querySelector("#action-request-approval").disabled'), true, 'nothing to approve yet');
  const rows = async changed => (await getApi(server.url, session, `price-changes/${id}/prices?${changed ? 'changed=true' : `category=${(await getApi(server.url, session, `price-changes/${id}`)).body.view.categories[0].id}`}`)).body.items;
  const [first, second] = await rows(false);

  // A price below cost is refused on its cell and named above the grid; the good one beside it is not lost.
  await price(page, 0, '1');
  await price(page, 1, String(second.price / 100 + 10));
  await page.click('#price-save');
  await see(page, 'Below cost');
  await page.wait('document.activeElement?.innerText.includes("new price: Below cost")', 'the summary has the focus');
  await shots(page, 'price-problem');
  assert.equal((await rows(true)).length, 0, 'nothing is written');
  await price(page, 0, String(first.price * 0.85 / 100));
  await page.click('#price-save');
  await page.wait('document.querySelector("#price-changed")?.innerText.includes("2") && !document.querySelector("#price-problems--summary")', 'two prices are saved');
  assert.deepEqual((await rows(true)).map(l => l.next).sort((a, b) => a - b), [Math.round(first.price * 0.85), second.price + 1000].sort((a, b) => a - b));

  // Four percent on the category goes on from the typed prices, on the server.
  await page.click('#price-adjust-open');
  await page.wait('!!document.querySelector("#price-adjust-apply")', 'the dialog');
  await page.click('#price-adjust-apply');
  await see(page, 'Change: Required');
  const value = await page.evaluate(`[...document.querySelectorAll('label')].find(l => l.innerText.startsWith('Change'))?.htmlFor`);
  await page.text(`[id="${value}"]`, '4');
  await shots(page, 'price-adjust');
  await page.click('#price-adjust-apply');
  const total = (await rows(false)).length;
  await page.wait(`document.querySelector("#price-changed")?.innerText.includes("${total}")`, 'every price of the category');
  const adjusted = (await rows(true)).find(l => l.product === second.product);
  assert.equal(adjusted.next, Math.round((second.price + 1000) * 1.04));
  await page.wait('document.querySelectorAll("#price-review tbody tr").length > 3', 'the review');
  await shots(page, 'price-change');

  // More than 10 % down needs commercial: Lin waits, Noor finds it in her work and approves.
  await page.click('#action-request-approval');
  await page.wait('!!document.querySelector("#command-form")', 'the confirmation');
  await page.click('button', 'Review and submit');
  await see(page, 'Waiting for approval');
  await page.wait('!document.querySelector("#price-editor")', 'the grid is closed');
  await signOut(page);
  await harborSignIn(page, server.url, users.noor, `/#/harbor/price-changes/${id}`);
  await page.click('#action-approve');
  await page.wait('!!document.querySelector("#field-reason")', 'the reason');
  await page.text('#field-reason', 'Follows the market.');
  await page.click('button', 'Review and submit');
  await see(page, 'Approved, applies from its day');
  await shots(page, 'price-approved');
  assert.equal((await getApi(server.url, noor, `price-changes/${id}`)).body.record.status, 'approved');
  assert.equal(JSON.stringify((await getApi(server.url, noor, `quotations/${quotation}`)).body.view.lines), kept, 'the quotation keeps its prices');
  assert.deepEqual(problems(page, allowed), []);
}));

test('Prices saved, the page left and opened again: the next save is a command of its own', { timeout: 180000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, lin);
  const id = (await command(server.url, session, 'price-lists', standard, 'change-prices', { validFrom: await day(20) })).body.record;
  const written = async () => (await getApi(server.url, session, `price-changes/${id}/prices?changed=true`)).body.items.length;
  const category = (await getApi(server.url, session, `price-changes/${id}`)).body.view.categories[0].id;
  const lines = (await getApi(server.url, session, `price-changes/${id}/prices?category=${category}`)).body.items;
  await harborSignIn(page, server.url, lin, `/#/harbor/price-changes/${id}`);
  for (const [row, line] of lines.slice(0, 2).entries()) {
    await price(page, row, String(line.price / 100 + 10));
    await page.click('#price-save');
    for (let i = 0; i < 100 && await written() !== row + 1; i++) await new Promise(done => setTimeout(done, 100));
    assert.equal(await written(), row + 1, `save ${row + 1} is written`);
    await page.navigate(`${server.url}/#/harbor/price-lists/${standard}`);
    await page.wait('!!document.querySelector("#list-prices-card")', 'the list');
    await page.navigate(`${server.url}/#/harbor/price-changes/${id}`);
  }
  assert.deepEqual(problems(page, /401/), []);
}));

test('Price lists: who may read and write, in Norwegian', { timeout: 120000 }, () => withPage(async page => {
  const sam = await apiLogin(server.url, users.sam ?? { email: 'sam@harborsupply.example', password: 'harbor-warehouse-1' });
  assert.equal((await getApi(server.url, sam, `price-lists/${standard}`)).status, 403);
  const morgan = await apiLogin(server.url, users.morgan);
  assert.equal((await command(server.url, morgan, 'price-lists', standard, 'change-prices', { validFrom: await day(5) })).status, 403);
  const session = await apiLogin(server.url, lin);
  const id = (await command(server.url, session, 'price-lists', standard, 'change-prices', { validFrom: await day(5) })).body.record;
  await harborSignIn(page, server.url, users.morgan, `/#/harbor/price-changes/${id}`);
  await see(page, 'No price is changed yet');
  assert.equal(await page.evaluate('!!document.querySelector("#price-editor") || document.querySelectorAll("[id^=action-]").length > 0'), false, 'sales reads');
  await page.click('button', 'Norsk');
  await see(page, 'Ingen priser er endret ennå');
  await see(page, 'Gjelder fra');
  assert.deepEqual(problems(page, allowed), []);
}));
