import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, harborSignIn, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// Supply (H17), J4 Replenishment: Lin selects suggestions, creates the purchases; the footer sum
// of the selection is the API's total of the purchases; Taylor (and Priya over NOK 250 000)
// approve, Lin places. And the empty state of a filter that matches nothing.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const people = {
  lin: { email: 'lin@harborsupply.example', password: 'harbor-procurement-1', name: 'Lin' },
  taylor: { email: 'taylor@harborsupply.example', password: 'harbor-manager-1', name: 'Taylor' },
  priya: { email: 'priya@harborsupply.example', password: 'harbor-finance-1', name: 'Priya' },
};

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

const clickTab = (page, label) => page.evaluate(`[...document.querySelectorAll('[role=tab]')].find(t => t.textContent.trim().startsWith(${JSON.stringify(label)}))?.click()`);
const digits = text => Number(text.replace(/[^0-9-]/g, ''));

test('J4 Replenishment: three suggestions of two suppliers become draft purchases; the footer sum equals their totals; approved and placed', { timeout: 240000 }, () => withPage(async page => {
  const lin = await apiLogin(server.url, people.lin);
  const all = (await getApi(server.url, lin, 'replenishment')).body.items;
  assert.ok(all.length >= 3, `the seed has suggestions: ${all.length}`);
  assert.ok(!all.some(s => s.title === 'Dock Pro kit'), 'Dock Pro kit has no reorder row');
  // Three NOK rows of two suppliers (the footer is in NOK).
  const nok = all.filter(s => s.currency === 'NOK' && all.filter(x => x.title === s.title).length === 1);
  const key = s => s.supplier + '|' + s.warehouse;
  const pair = nok.find(s => nok.some(x => x.id !== s.id && key(x) === key(s)));
  assert.ok(pair, 'two NOK rows of one supplier and warehouse');
  const first = pair;
  const same = nok.find(s => s.id !== first.id && key(s) === key(first));
  const other = nok.find(s => s.supplier !== first.supplier);
  assert.ok(other, 'a second supplier');
  const chosen = [first, same, other];
  const draftsBefore = (await getApi(server.url, lin, 'purchases?pageSize=1&status=draft')).body.total;

  await harborSignIn(page, server.url, people.lin, '/#/harbor/replenishment');
  await page.wait('!!document.querySelector("#replenishment-rows, table, [role=grid]")', 'the table');
  await page.wait('!!document.querySelector("#replenishment-pagination-size") && !!document.querySelector("#replenishment-select-page")', 'the table with its rows');
  // One page of 100 rows holds every suggestion.
  await page.evaluate("(() => { const s = document.querySelector('#replenishment-pagination-size'); s.value = '100'; s.dispatchEvent(new Event('change', { bubbles: true })); })()");
  await page.wait(`document.body.innerText.includes('of ${all.length}')`, 'all rows on one page');
  for (const s of chosen) {
    await page.wait(`!!Array.from(document.querySelectorAll('input[type=checkbox]')).find(c => (c.getAttribute('aria-label') || '') === ${JSON.stringify('Select ' + s.title)})`, `checkbox of ${s.title}`);
    await page.evaluate(`Array.from(document.querySelectorAll('input[type=checkbox]')).find(c => (c.getAttribute('aria-label') || '') === ${JSON.stringify('Select ' + s.title)}).click()`);
  }
  await page.wait('!document.querySelector("#replenishment-create")?.disabled', 'Create purchases enabled');
  await page.click('#replenishment-create');
  await page.wait('!!document.querySelector("[role=alertdialog]")', 'the confirm dialog');
  const dialog = await page.evaluate('document.querySelector("[role=alertdialog]").innerText');
  assert.ok(dialog.includes('Create 2 purchases?'), dialog);
  // The totals the dialog announces, in minor units, add up to what the API will hold.
  const announced = [...dialog.matchAll(/NOK\s([\d,]+\.\d\d)/g)].reduce((sum, m) => sum + digits(m[1]), 0);
  await page.click('[role=alertdialog] button', 'Create');
  await page.wait('!!document.querySelector("#replenishment-created")', 'the created notice');
  assert.match(await page.evaluate('document.querySelector("#replenishment-created").innerText'), /Created 2 draft purchases/);
  // harbor-1-14: the focus is on the message, not lost to the page.
  await page.wait('document.activeElement?.id === "replenishment-created"', 'the focus on the message');

  const drafts = (await getApi(server.url, lin, 'purchases?pageSize=50&status=draft&sort=updated&dir=desc')).body;
  assert.equal(drafts.total, draftsBefore + 2);
  const mine = drafts.items.slice(0, 2);
  let total = 0, lines = 0;
  for (const p of mine) {
    const d = (await getApi(server.url, lin, `purchases/${p.id}`)).body;
    total += d.view.total;
    lines += d.view.lines.length;
  }
  assert.equal(lines, 3, 'three lines in two purchases');
  assert.equal(total, announced, 'the dialog announced the totals the purchases got');
  assert.equal(total, chosen.reduce((sum, s) => sum + s.amountNok, 0), 'the totals are the selected suggestions summed');

  // A purchase page: the lines, the footer sum, the approval panel; Lin submits, Taylor approves, Lin places.
  const purchase = mine.find(p => true);
  await page.navigate(`${server.url}/#/harbor/purchases/${purchase.id}`);
  await page.wait('!!document.querySelector("#purchase-lines")', 'the lines card');
  await page.wait('!!document.querySelector("#purchase-approval")', 'the approval card');
  await see(page, 'Purchase lines');
  for (const p of mine) {
    assert.equal((await command(server.url, lin, 'purchases', p.id, 'submit')).status, 200);
    const taylor = await apiLogin(server.url, people.taylor);
    assert.equal((await command(server.url, taylor, 'purchases', p.id, 'approve', { reason: 'Reviewed lines and price.' })).status, 200);
    let state = (await getApi(server.url, lin, `purchases/${p.id}`)).body;
    if (state.record.status !== 'approved') {
      const priya = await apiLogin(server.url, people.priya);
      assert.equal((await command(server.url, priya, 'purchases', p.id, 'approve', { reason: 'Over the limit, reviewed.' })).status, 200);
      state = (await getApi(server.url, lin, `purchases/${p.id}`)).body;
    }
    assert.equal(state.record.status, 'approved');
    assert.equal((await command(server.url, lin, 'purchases', p.id, 'place')).status, 200);
  }
  await page.navigate(`${server.url}/#/harbor/purchases/${purchase.id}`);
  await see(page, 'placed');
  assert.deepEqual(problems(page, /status of 401/), []);
}));

test('A suggestion list with nothing below its point shows the empty state', { timeout: 120000 }, () => withPage(async page => {
  const lin = await apiLogin(server.url, people.lin);
  const none = (await getApi(server.url, lin, 'replenishment?product=harbor-product-none')).body;
  assert.equal(none.total, 0);
  await harborSignIn(page, server.url, people.lin, '/#/harbor/replenishment?product=harbor-product-none');
  await see(page, 'Nothing is below its reorder point');
  assert.deepEqual(problems(page, /status of 401/), []);
}));

test('A draft purchase: its lines are edited in the page and saved; the Receipts, Invoices and History tabs list the purchase\'s documents', { timeout: 180000 }, () => withPage(async page => {
  const lin = await apiLogin(server.url, people.lin);
  // J4 consumed its drafts: make a fresh one from the first NOK suggestion.
  const suggestion = (await getApi(server.url, lin, 'replenishment')).body.items.find(s => s.currency === 'NOK');
  const key = 'lines-' + Date.now() + '-' + Math.random().toString(36).slice(2, 8);
  const made = await fetch(`${server.url}/api/v1/scope/${lin.org}/${lin.actor}/replenishment/commands`, {
    method: 'POST',
    headers: { cookie: lin.cookie, 'Content-Type': 'application/json', 'X-Harbor-Request': '1', 'Idempotency-Key': key },
    body: JSON.stringify({ id: key, action: 'create-purchases', revision: 0, fields: { lines: JSON.stringify([{ product: suggestion.product, warehouse: suggestion.warehouse, quantity: suggestion.quantity }]) } }),
  });
  assert.equal(made.status, 200, 'a draft purchase is created');
  const drafts = (await getApi(server.url, lin, 'purchases?pageSize=50&status=draft&sort=updated&dir=desc')).body.items;
  assert.ok(drafts.length > 0, 'a draft purchase exists');
  const detail = (await getApi(server.url, lin, `purchases/${drafts[0].id}`)).body;
  assert.ok(detail.actions.some(a => a.id === 'set-lines'), 'Lin may set the lines of a draft');
  const before = detail.view.lines[0];
  const wanted = before.quantity + 7;

  await harborSignIn(page, server.url, people.lin, `/#/harbor/purchases/${drafts[0].id}`);
  await page.wait('!!document.querySelector("#purchase-lines-editor [role=grid]")', 'the line editor');
  const cell = '#purchase-lines-editor [role=gridcell][id$="_-_quantity"]';
  await page.wait(`!!document.querySelector(${JSON.stringify(cell)})`, 'a quantity cell');
  await page.text(cell, String(wanted));
  await page.key('Enter');
  await page.wait('document.querySelector("#purchase-lines-save")?.getAttribute("aria-disabled") !== "true"', 'Save lines enabled');
  await page.click('#purchase-lines-save');
  await page.wait(`(() => { const b = document.querySelector('#purchase-lines-save'); return !!b && b.getAttribute('aria-disabled') === 'true' && b.getAttribute('aria-busy') !== 'true'; })()`, 'saved and clean');
  await page.wait('document.activeElement?.id === "purchase-lines-save"', 'the focus stays on the button');
  const saved = (await getApi(server.url, lin, `purchases/${drafts[0].id}`)).body;
  assert.equal(saved.view.lines[0].quantity, wanted, 'the API holds the typed quantity');
  assert.equal(saved.view.lines.length, detail.view.lines.length);

  // A quantity of 0 is marked by the grid and cannot be saved; the API still holds the last save.
  await page.text(cell, '0');
  await page.key('Enter');
  await page.wait('!!document.querySelector("#purchase-lines-editor [aria-invalid=true]") && document.querySelector("#purchase-lines-save")?.getAttribute("aria-disabled") === "true"', 'the grid marks 0 and Save stays off');
  assert.equal((await getApi(server.url, lin, `purchases/${drafts[0].id}`)).body.view.lines[0].quantity, wanted);

  for (const tab of ['Receipts', 'Invoices', 'History']) {
    await clickTab(page, tab);
    await page.wait(`!!document.querySelector('[role=tabpanel]')`, `the ${tab} panel`);
  }
  await see(page, 'Revision');
  assert.deepEqual(problems(page, /status of 401|status of 422/), []);
}));

test('A purchase with receipts and invoices lists them in their tabs', { timeout: 120000 }, () => withPage(async page => {
  const lin = await apiLogin(server.url, people.lin);
  const placed = (await getApi(server.url, lin, 'purchases?pageSize=100&status=received')).body.items;
  let found = null;
  for (const p of placed) {
    const d = (await getApi(server.url, lin, `purchases/${p.id}`)).body;
    if (d.related.some(r => r.kind === 'receipts') && d.related.some(r => r.kind === 'invoices')) { found = d; break; }
  }
  assert.ok(found, 'a received purchase with a receipt and an invoice');
  await harborSignIn(page, server.url, people.lin, `/#/harbor/purchases/${found.record.id}`);
  await page.wait('!!document.querySelector("#purchase-lines")', 'the lines card');
  await clickTab(page, 'Receipts');
  await page.wait(`!!document.querySelector('[role=tabpanel] table') && document.querySelector('[role=tabpanel]').innerText.includes('Receipt')`, 'the receipts');
  await clickTab(page, 'Invoices');
  await page.wait(`document.querySelector('[role=tabpanel]').innerText.includes('Supplier invoice')`, 'the invoices');
  assert.deepEqual(problems(page, /status of 401/), []);
}));
