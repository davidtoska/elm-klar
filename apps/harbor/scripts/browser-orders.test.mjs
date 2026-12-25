import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, see, problems, apiLogin, getApi, command, signOut } from './lib-harbor.mjs';

// Order entry, amendment, credit hold (H27): J18 a repeat order over the credit limit, J3 two people
// on one grid, and an order entered without a quotation and amended after it was confirmed.
let server, morgan;
const priya = { email: 'priya@harborsupply.example', password: 'harbor-finance-1', name: 'Priya' };
before(async () => {
  server = await startHarbor();
  morgan = await apiLogin(server.url, users.morgan);
});
after(async () => { if (server) await server.close(); });

async function withPage(run) {
  const page = await browser({ waitMs: 30000 });
  try { await run(page); } finally { await page.close(); }
}

const ok = r => { assert.equal(r.status, 200, JSON.stringify(r.body)); return r.body; };
const act = async (session, kind, id, action, fields) => ok(await command(server.url, session, kind, id, action, fields)).record;
const orderOf = async id => (await getApi(server.url, morgan, `orders/${id}`)).body;
const day = n => new Date(Date.now() + n * 86400000).toISOString().slice(0, 10);
const SAVE = '.klar-split > .klar-button';
const canSave = `document.querySelector('${SAVE}')?.getAttribute('aria-disabled') !== 'true'`;

// An order through the API: a draft with these lines.
async function draftOrder(lines) {
  const id = await act(morgan, 'orders', '', 'create', { customer: 'harbor-customer-beacon', due: day(40) });
  await act(morgan, 'orders', id, 'amend-lines', { lines: JSON.stringify(lines.map((l, i) => ({ id: `new-${i + 1}`, site: 'site-01', discount: 0, price: 0, ...l }))) });
  return id;
}

// A product of the catalogue with stock where Beacon is delivered from, and its price today.
async function stocked() {
  const items = (await getApi(server.url, morgan, 'lookup/products?q=kit-')).body.items.filter(i => !/discontinued/i.test(i.description));
  const { record, view } = await orderOf(await draftOrder(items.map(i => ({ product: i.id, quantity: 5 }))));
  assert.equal(record.status, 'draft');
  const line = view.edit.lines.find(l => l.availability.short === 0);
  assert.ok(line, 'nothing is in stock');
  return { ...line, other: view.edit.lines.find(l => l.product !== line.product && l.product !== 'harbor-product-dock').product };
}

// The cell of line `n` (0 is the first) in the grid's column, with a typed value committed with Enter.
const cellAt = (n, column) => `[...document.querySelectorAll('[role=grid] [id$="_-_${column}"]')].filter(c => c.matches('[role=gridcell]'))[${n}]`;
async function setCell(page, n, column, text) {
  await page.wait(`(() => { const cell = ${cellAt(n, column)}; document.querySelectorAll('[data-test=cell]').forEach(e => e.removeAttribute('data-test')); if (cell) cell.setAttribute('data-test', 'cell'); return !!cell; })()`, `the cell ${column}`);
  await page.click('[data-test=cell]');
  await page.send('Input.insertText', { text });
  await page.key('Enter');
}

test('An order without a quotation: New order, a product line, confirm; then the line is amended and the reservation follows', { timeout: 180000 }, () => withPage(async page => {
  const kit = await stocked();
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/orders');
  await page.wait('!!document.querySelector("#order-new")', 'New order');
  await page.click('#order-new');
  await page.wait('!!document.querySelector("#field-customer")', 'the form');
  await page.click('#field-customer');
  await page.send('Input.insertText', { text: 'Beacon' });
  await page.wait('[...document.querySelectorAll("[role=option]")].some(o => o.textContent.includes("Beacon"))', 'Beacon');
  await page.wait('!!document.activeElement?.getAttribute("aria-activedescendant")', 'the answer to the search: before it, Enter chooses nothing');
  await page.key('Enter');
  await page.click('#field-due');
  await page.send('Input.insertText', { text: day(40) });
  await page.key('Tab');
  await page.click('#command-form button', 'Review and submit');
  await page.wait('!!document.querySelector("#order-line-editor-product")', 'the line editor of the draft');
  const id = (await page.evaluate('location.hash')).split('/').pop();
  await page.click('#order-line-editor-product');
  await page.send('Input.insertText', { text: kit.sku });
  await page.wait(`[...document.querySelectorAll("[role=option]")].some(o => o.textContent.includes(${JSON.stringify(kit.sku)}))`, 'the product');
  await page.key('Enter');
  await page.wait(`document.activeElement?.closest('[role=gridcell]')?.id.endsWith('new-1_-_quantity')`, 'the quantity cell');
  await page.send('Input.insertText', { text: '4' });
  await page.key('Enter');
  await page.wait(canSave, 'Save');
  await page.click(SAVE);
  await page.wait('!!document.querySelector("#action-confirm") && !document.querySelector("[id$=\'new-1_-_quantity\']")', 'the saved line');
  await page.click('#action-confirm');
  await page.wait('!!document.querySelector("#command-form")', 'the confirm form');
  await page.click('#command-form button', 'Review and submit');
  await page.wait('!!document.querySelector("#order-amend")', 'the confirmed order');
  assert.equal((await orderOf(id)).view.reserved, 4);
  await page.click('#order-amend');
  await setCell(page, 0, 'quantity', '3');
  await page.wait(canSave, 'Save');
  await page.click(SAVE);
  await page.wait('!!document.querySelector("#order-amend")', 'the table again');
  await page.wait('document.activeElement?.id === "order-amend"', 'harbor-r-6: the focus on the button that opened the editor');
  assert.equal((await orderOf(id)).view.reserved, 3);
  assert.deepEqual(problems(page, /401/), []);
}));

test('J18 a repeat order over the credit limit waits for finance; Priya releases it from My work and the stock is reserved', { timeout: 180000 }, async () => {
  const kit = await stocked();
  const { exposure, creditLimit } = (await getApi(server.url, morgan, 'customers/harbor-customer-beacon')).body.view;
  // An order that takes most of Beacon's credit limit.
  const first = await draftOrder([{ product: kit.product, quantity: 5 }, { product: kit.other, quantity: 1 }]);
  const lines = (await orderOf(first)).view.edit.lines.map((l, i) => ({ id: l.id, product: l.product, site: l.site, quantity: i === 0 ? l.quantity : Math.floor((creditLimit - exposure) * 0.7 / 1.25 / l.price), price: l.price, discount: 0, due: l.due }));
  await act(morgan, 'orders', first, 'amend-lines', { lines: JSON.stringify(lines) });
  await act(morgan, 'orders', first, 'confirm');
  assert.equal((await orderOf(first)).record.status, 'confirmed');

  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, `/#/harbor/orders/${first}`);
    await page.wait('!!document.querySelector("#action-copy")', 'the order');
    let presses = 0;
    const press = async (selector, text) => { presses++; await page.click(selector, text); };
    await press('#action-copy');
    await page.wait('!!document.querySelector("#command-form")', 'the copy form');
    await press('#command-form button', 'Review and submit');
    await page.wait(`location.hash.startsWith("#/harbor/orders/") && !location.hash.includes("${first}")`, 'the new order');
    const copy = (await page.evaluate('location.hash')).split('/').pop();
    await page.wait('!!document.querySelector("#action-confirm")', 'the draft');
    await press('#action-confirm');
    await page.wait('!!document.querySelector("#command-form")', 'the confirm form');
    await press('#command-form button', 'Review and submit');
    await page.wait('document.querySelector("#order-credit-hold")?.innerText.includes("It waits in My work for finance")', 'the credit hold');
    assert.ok(presses <= 5, `${presses} presses`);
    const held = await orderOf(copy);
    assert.equal(held.record.status, 'on hold');
    assert.equal(held.view.reserved, 0);
    assert.equal(await page.evaluate('!!document.querySelector("#action-release-credit")'), false, 'a salesperson cannot release');

    await signOut(page);
    await harborSignIn(page, server.url, priya, `/#/harbor/work?item=${copy}`);
    await page.wait(`!!document.querySelector("#work-queue-item-${copy}")`, 'the work item');
    await page.click(`#work-queue-item-${copy}`);
    await page.wait('[...document.querySelectorAll("main button")].some(b => b.innerText.includes("Release from credit hold"))', 'the release');
    await page.click('main button', 'Release from credit hold');
    await page.wait('!!document.querySelector("#command-form #field-reason")', 'the reason');
    await page.text('#field-reason', 'Paid by transfer today; seen on the account.');
    await page.click('#command-form button', 'Review and submit');
    await page.wait(`!document.querySelector("#work-queue-item-${copy}")`, 'the item is done');
    const free = await orderOf(copy);
    assert.equal(free.record.status, 'confirmed');
    assert.ok(free.view.reserved >= 5, `${free.view.reserved} reserved`);
    assert.deepEqual(problems(page, /401/), []);
  });
});

test('J3 two people on one grid: the refused save keeps what was typed, Reapply saves all three changes, and a cell both changed keeps theirs', { timeout: 180000 }, async () => {
  const id = await draftOrder([{ product: 'harbor-product-dock', quantity: 10 }, { product: 'harbor-product-dock', site: 'site-02', quantity: 20 }]);
  const other = await apiLogin(server.url, users.morgan);
  // Somebody else's save, straight to the API.
  const elsewhere = async change => {
    const lines = (await orderOf(id)).view.edit.lines.map(l => ({ id: l.id, product: l.product, site: l.site, quantity: l.quantity, price: l.price, discount: l.discount, due: l.due }));
    change(lines);
    await act(other, 'orders', id, 'amend-lines', { lines: JSON.stringify(lines) });
  };
  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, `/#/harbor/orders/${id}`);
    await setCell(page, 0, 'quantity', '11');
    await setCell(page, 1, 'quantity', '21');
    await elsewhere(lines => { lines[0].discount = 500; });
    await page.wait(canSave, 'Save');
    await page.evaluate(`document.querySelector('${SAVE}').click()`);
    await page.wait('document.querySelector("#lines-conflict")?.innerText.includes("5 %")', 'what they changed');
    assert.equal(await page.evaluate(`${canSave}`), false, 'Save waits for the choice');
    await page.click('#lines-reapply');
    await page.wait(`!document.querySelector("#lines-conflict") && ${canSave}`, 'my changes on their version');
    await page.click(SAVE);
    let saved;
    for (let i = 0; i < 40 && saved?.view.edit.lines[0].quantity !== 11; i++) { saved = await orderOf(id); await new Promise(r => setTimeout(r, 250)); }
    assert.deepEqual(saved.view.edit.lines.map(l => [l.quantity, l.discount]), [[11, 500], [21, 0]]);

    // The same cell: theirs stays and mine is named; the entry leads to the cell.
    await page.wait(`!(${canSave})`, 'saved');
    await setCell(page, 1, 'quantity', '30');
    await elsewhere(lines => { lines[1].quantity = 25; });
    await page.evaluate(`document.querySelector('${SAVE}').click()`);
    await page.wait('!!document.querySelector("#lines-reapply")', 'the second conflict');
    await page.click('#lines-reapply');
    await see(page, 'Line 2, Quantity: their value is kept; you had 30.');
    await page.evaluate(`[...document.querySelectorAll('button, a')].find(b => b.textContent.trim().startsWith('Line 2, Quantity')).click()`);
    await page.wait(`${cellAt(1, 'quantity')}.contains(document.activeElement)`, 'the focus in the cell');
    assert.deepEqual((await orderOf(id)).view.edit.lines.map(l => l.quantity), [11, 25]);
    assert.deepEqual(problems(page, /40[19]/), []);
  });
});
