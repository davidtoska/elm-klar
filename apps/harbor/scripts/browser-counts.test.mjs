import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { writeFileSync } from 'node:fs';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, signOut, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// Cycle counts (H38, journey J24): Sam counts an aisle without seeing what the ledger says; Jamie
// sends two lines back; Sam counts them again and Jamie posts the difference.
// HARBOR_SHOTS=<directory> writes a picture of each new screen at 1280 and 390 px.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const sam = { email: 'sam@harborsupply.example', password: 'harbor-warehouse-1', name: 'Sam' };
const jamie = { email: 'jamie@harborsupply.example', password: 'harbor-quality-1', name: 'Jamie' };
const allowed = /status of (401|403|409|422)/;
const warehouse = 'harbor-warehouse-0';

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

async function shots(page, name) {
  if (!process.env.HARBOR_SHOTS) return;
  await page.evaluate('window.scrollTo(0, 0); document.querySelectorAll("*").forEach(e => { if (e.scrollTop > 200) e.scrollTop = 0; })');
  for (const [width, height] of [[1280, 1400], [390, 1500]]) {
    await page.send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 500 });
    await new Promise(done => setTimeout(done, 500));
    const { data } = await page.send('Page.captureScreenshot', { format: 'png' });
    writeFileSync(`${process.env.HARBOR_SHOTS}/${name}-${width}.png`, Buffer.from(data, 'base64'));
  }
  await page.send('Emulation.clearDeviceMetricsOverride');
}

const cellAt = row => `[...document.querySelectorAll('[role=grid] [role=gridcell][id$="_-_counted"]')][${row}]`;

// The first cell is clicked; Enter commits and goes down, so a list is typed as with a scanner's keypad.
async function typeCounts(page, row, values) {
  await page.wait(`!!${cellAt(row)}`, 'the cell');
  await page.click(`[id="${await page.evaluate(`${cellAt(row)}.id`)}"]`);
  for (const [i, value] of values.entries()) {
    await page.send('Input.insertText', { text: String(value) });
    await page.key('Enter');
    await page.wait(`${cellAt(row + i)}.innerText.replace(/\\D/g, "").includes("${value}")`, 'the cell is written');
  }
}

async function submitAction(page, id, reason) {
  await page.click(`#action-${id}`);
  await page.wait('!!document.querySelector("#command-form")', 'the form');
  if (reason) await page.text('#field-reason', reason);
  await page.click('button', 'Review and submit');
}

test('J24: Sam counts blind, two lines are counted again, Jamie posts the difference', { timeout: 240000 }, () => withPage(async page => {
  const quality = await apiLogin(server.url, jamie);
  const warehouseSession = await apiLogin(server.url, sam);
  // An aisle with a few batches, found the way a person would: from the list of batches.
  const batches = (await getApi(server.url, quality, 'batches?pageSize=100')).body.items.filter(b => b.warehouse === warehouse && b.onHand > 12);
  const aisles = {};
  for (const batch of batches) {
    const bin = (await getApi(server.url, quality, `stock/${batch.id}`)).body.record.data.bin ?? '';
    if (/^[A-Z]-/.test(bin)) aisles[bin.slice(0, 2)] = (aisles[bin.slice(0, 2)] ?? 0) + 1;
  }
  const aisle = Object.entries(aisles).sort((a, b) => a[1] - b[1]).find(([, n]) => n >= 2)[0];

  await harborSignIn(page, server.url, sam, '/#/harbor/counts');
  await see(page, 'Cycle counts');
  await page.click('#count-new');
  await page.wait('!!document.querySelector("#field-warehouse")', 'the form');
  await page.click('#field-warehouse');
  await page.wait('document.querySelectorAll("[role=option]").length > 0', 'the warehouses');
  await page.send('Input.insertText', { text: (await getApi(server.url, quality, `warehouses/${warehouse}`)).body.record.title.split(' · ').pop().slice(0, 6) });
  await page.wait('document.querySelectorAll("[role=option]").length === 1', 'one warehouse');
  await page.key('Enter');
  await page.text('#field-aisle', aisle);
  await page.click('button', 'Review and submit');
  await page.wait('location.hash.includes("/counts/") && !!document.querySelector("[role=grid]")', 'the sheet');
  const id = (await page.evaluate('location.hash')).split('/').pop();
  const lines = async () => (await getApi(server.url, quality, `counts/${id}`)).body.view.lines;
  const expected = (await lines()).map(l => l.expected);
  assert.ok(expected.length >= 2);
  await see(page, 'hidden until the count is posted');
  const blind = async () => {
    const view = (await getApi(server.url, warehouseSession, `counts/${id}`)).body.view;
    assert.ok(view.blind && view.lines.every(l => !('expected' in l) && !('variance' in l) && !('value' in l)), 'the answer has no expected quantity');
    const text = await page.evaluate('document.querySelector("main").innerText');
    assert.ok(!/Expected|Difference\b/.test(text), 'nor has the page');
  };
  await blind();
  assert.equal(await page.evaluate('document.querySelector("#action-submit").disabled'), true);
  await shots(page, 'count-open');

  await typeCounts(page, 0, expected.map((n, i) => i === 0 ? n + 7 : n));
  await page.click('#count-save');
  await page.wait('document.activeElement?.id === "count-saved"', 'harbor-r-6: the focus on the word that the count is saved');
  await page.wait('!document.querySelector("#action-submit").disabled', 'every line is counted');
  await shots(page, 'count-typed');
  await submitAction(page, 'submit');
  await see(page, 'A line is over the limit. Quality or a manager looks at it now.');
  assert.equal(await page.evaluate('!!document.querySelector("#action-approve")'), false, 'the warehouse does not post it');
  await blind();
  await shots(page, 'count-waiting');
  await signOut(page);

  await harborSignIn(page, server.url, jamie, `/#/harbor/counts/${id}`);
  await see(page, 'Over the limit');
  await page.wait('[...document.querySelectorAll("#count-review th")].some(h => h.innerText.includes("Expected"))', 'quality sees the differences');
  await shots(page, 'count-review');
  await page.click('#count-review tbody [role=checkbox], #count-review tbody input[type=checkbox]');
  await page.click('#count-recount-chosen');
  await see(page, '1 chosen line');
  await page.text('#field-reason', 'Look behind the pillar');
  await page.click('button', 'Review and submit');
  await see(page, 'To be counted again: Look behind the pillar');
  await signOut(page);

  await harborSignIn(page, server.url, sam, `/#/harbor/counts/${id}`);
  await page.wait(`!!${cellAt(0)}`, 'the sheet again');
  const open = await page.evaluate(`[...document.querySelectorAll('[role=grid] [role=gridcell][id$="_-_counted"]')].findIndex(c => c.innerText.trim() === '')`);
  assert.ok(open >= 0, 'one line is empty');
  const now = (await lines()).map(l => l.expected);
  await typeCounts(page, open, [now[open] + 6]);
  await page.click('#count-save');
  await page.wait('!document.querySelector("#action-submit").disabled', 'every line is counted');
  await submitAction(page, 'submit');
  await see(page, 'Quality or a manager looks at it now.');
  await signOut(page);

  await harborSignIn(page, server.url, jamie, `/#/harbor/counts/${id}`);
  await submitAction(page, 'approve');
  await see(page, 'Posted by');
  const after = (await getApi(server.url, quality, `counts/${id}`)).body;
  assert.equal(after.record.status, 'approved');
  const batch = after.view.lines[open].batch;
  const ledger = (await getApi(server.url, quality, `stock/${batch}`)).body.view.ledger.filter(l => l.record === id);
  assert.ok(ledger.length === 1 && ledger[0].kind === 'count', 'one movement on the batch');
  await shots(page, 'count-posted');
  assert.deepEqual(problems(page, allowed), []);
}));

test('Counts: an old count, who may count, in Norwegian', { timeout: 120000 }, () => withPage(async page => {
  const riley = await apiLogin(server.url, users.riley);
  assert.equal((await getApi(server.url, riley, 'counts')).status, 403);
  const morgan = await apiLogin(server.url, users.morgan);
  assert.equal((await command(server.url, morgan, 'counts', '', 'create', { warehouse })).status, 403);
  await harborSignIn(page, server.url, users.ellis, '/#/harbor/counts');
  await page.wait('document.querySelectorAll("main tbody tr").length > 2', 'the counts of the seed');
  await page.click('label', 'Posted');
  await page.wait('[...document.querySelectorAll("main tbody tr")].length > 2 && !document.querySelector("main [aria-busy=true]")', 'the posted ones');
  await shots(page, 'counts');
  assert.equal(await page.evaluate('!!document.querySelector("#count-new")'), false, 'the auditor reads');
  await page.click('main tbody a', 'Oslo central');
  await see(page, 'Posted differences');
  await page.click('button', 'Norsk');
  await see(page, 'Bokførte avvik');
  await see(page, 'Talte linjer');
  await shots(page, 'count-old');
  assert.deepEqual(problems(page, allowed), []);
}));

// harbor-2-1.
test('A refused command stays in the form: the person is still signed in, and only their own warehouses are offered', { timeout: 150000 }, () => withPage(async page => {
  const drew = await apiLogin(server.url, users.drew);
  await harborSignIn(page, server.url, sam, '/#/harbor/counts');
  await page.click('#count-new');
  await page.click('#field-warehouse');
  await page.wait('document.querySelectorAll("[role=option]").length > 0');
  const offered = await page.evaluate('[...document.querySelectorAll("[role=option]")].map(o => o.textContent)');
  assert.equal(offered.some(o => /Bergen/.test(o)), false, `Sam works in Oslo and Drammen: ${offered}`);
  await page.click('[role=option]', offered.find(o => /Drammen/.test(o)));
  // The administrator takes Drammen off his list while the form is open.
  const member = (await getApi(server.url, drew, 'memberships?q=Sam')).body.items[0].id;
  assert.equal((await command(server.url, drew, 'memberships', member, 'set-warehouses', { warehouses: warehouse, reason: 'Oslo only' })).status, 200);
  await page.click('button', 'Review and submit');
  await see(page, 'Your warehouse list does not include Drammen');
  assert.equal(await page.evaluate('!document.querySelector("#sign-in") && !!document.querySelector("#command-form")'), true, 'signed in, with the form open');
}));
