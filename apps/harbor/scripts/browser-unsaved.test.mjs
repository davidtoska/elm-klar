import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, see, problems, apiLogin, getApi, command, signOut } from './lib-harbor.mjs';

// What is typed and not saved (harbor-g0-1, harbor-g1-1, harbor-g1-2 and harbor-g1-5): every way out of a
// page asks first, the question lies on top of a dialog, nobody signs out from it, and an action on a
// document waits until its lines are saved or given up.
let server, morgan;
before(async () => {
  server = await startHarbor();
  morgan = await apiLogin(server.url, users.morgan);
});
after(async () => { if (server) await server.close(); });

const lin = { email: 'lin@harborsupply.example', password: 'harbor-procurement-1', name: 'Lin' };
const sam = { email: 'sam@harborsupply.example', password: 'harbor-warehouse-1', name: 'Sam' };
const ingrid = { email: 'ingrid@harborsupply.example', password: 'harbor-warehouse-2', name: 'Ingrid' };
const ok = r => { assert.equal(r.status, 200, JSON.stringify(r.body)); return r.body; };
const SAVE = '.klar-split > .klar-button';
const QUESTION = '#leave-harbor-stay';
const at = (page, hash) => page.wait(`location.hash.split("?")[0] === ${JSON.stringify(hash)}`, hash);
const menu = (page, kind) => page.click(`nav a[href="#/harbor/${kind}"]`);
const focusIn = (page, id) => page.wait(`document.activeElement?.id === ${JSON.stringify(id)}`, `the focus on ${id}`);

async function withPage(run) {
  const page = await browser({ waitMs: 30000 });
  try { await page.setViewport(1280, 850); await run(page); } finally { await page.close(); }
}

// The question is what a press on its button hits, and it has the focus.
async function asked(page) {
  await focusIn(page, 'leave-harbor-stay');
  await page.wait(`(() => { const b = document.querySelector("${QUESTION}"), r = b.getBoundingClientRect(); return b.contains(document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2)); })()`, 'the question lies on top');
  await see(page, 'Leave without saving?');
}
const stay = async page => { await page.click(QUESTION); await page.wait(`!document.querySelector("${QUESTION}")`, 'the question closed'); };
const leave = page => page.click('button', 'Leave');

const first = column => `[role=gridcell][id$="_-_${column}"]`;
const value = (page, column) => page.evaluate(`document.querySelector('${first(column)}')?.innerText.trim()`);
async function type(page, column, text) {
  await page.wait(`!!document.querySelector('${first(column)}')`, `the cell ${column}`);
  await page.text(first(column), text);
  await page.key('Enter');
  await page.wait(`document.querySelector('${first(column)}').innerText.trim().startsWith(${JSON.stringify(text)})`, `${column} is ${text}`);
}
const off = (page, id) => page.wait(`(b => !!b && (b.disabled || b.getAttribute("aria-disabled") === "true"))(document.getElementById("${id}"))`, `${id} is off`);
const on = (page, id) => page.wait(`(b => !!b && !b.disabled && b.getAttribute("aria-disabled") !== "true")(document.getElementById("${id}"))`, `${id} is on`);

async function newLine(page, editor, text, quantity) {
  await page.click(`#${editor}-product`);
  await page.send('Input.insertText', { text });
  await page.wait(`[...document.querySelectorAll("[role=option]")].some(o => o.textContent.includes(${JSON.stringify(text)}))`, 'the product');
  await page.key('Enter');
  await page.wait(`document.activeElement?.closest('[role=gridcell]')?.id.includes('new-') && document.activeElement.closest('[role=gridcell]').id.endsWith('_-_quantity')`, 'the quantity cell');
  await page.send('Input.insertText', { text: quantity });
  await page.key('Enter');
}

test('An order with an unsaved quantity: a link asks, Stay keeps it, Leave gives it up; nobody signs out or switches meanwhile', { timeout: 240000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/orders/harbor-order-132');
  await page.wait(`!!document.querySelector('${first('quantity')}')`, 'the lines');
  const saved = await value(page, 'quantity');
  await type(page, 'quantity', '58');
  await page.click('button[aria-label="Account menu"]');
  await page.wait('[...document.querySelectorAll("[role=menuitem]")].some(i => i.textContent.trim() === "Sign out" && i.getAttribute("aria-disabled") === "true")', 'Sign out is off');
  await page.wait('[...document.querySelectorAll("[role=menuitem]")].some(i => i.textContent.trim() === "Switch demo user" && i.getAttribute("aria-disabled") === "true")', 'Switch demo user is off');
  await page.key('Escape');
  await menu(page, 'customers');
  await asked(page);
  await stay(page);
  await at(page, '#/harbor/orders/harbor-order-132');
  assert.match(await value(page, 'quantity'), /^58/);
  await menu(page, 'customers');
  await asked(page);
  await leave(page);
  await at(page, '#/harbor/customers');
  // Nothing of it is left to ask about, also not on the way back.
  await menu(page, 'orders');
  await at(page, '#/harbor/orders');
  await page.evaluate('location.hash = "#/harbor/orders/harbor-order-132"');
  await page.wait(`document.querySelector('${first('quantity')}')?.innerText.trim() === ${JSON.stringify(saved)}`, 'the saved quantity');
  assert.deepEqual(problems(page, /401/), []);
}));

test('An order is not confirmed with a quantity that is typed and not saved', { timeout: 240000 }, () => withPage(async page => {
  const id = ok(await command(server.url, morgan, 'orders', '', 'create', { customer: 'harbor-customer-beacon', due: new Date(Date.now() + 40 * 86400000).toISOString().slice(0, 10) })).record;
  await harborSignIn(page, server.url, users.morgan, `/#/harbor/orders/${id}`);
  await page.wait('!!document.querySelector("#order-line-editor-product")', 'the editor');
  await newLine(page, 'order-line-editor', 'Dock Pro', '4');
  await off(page, 'action-confirm');
  await page.click(SAVE);
  await on(page, 'action-confirm');
  await type(page, 'quantity', '9');
  await off(page, 'action-confirm');
  await see(page, 'Save or discard your changes before you go on.');
  assert.equal(await page.evaluate('[...document.querySelectorAll("#order-lifecycle button")].filter(b => !b.disabled && b.getAttribute("aria-disabled") !== "true").length'), 0, 'the states wait too');
  // Given up: the action is back and the cell shows what is saved.
  await page.click('#lines-undo');
  await on(page, 'action-confirm');
  assert.equal(await value(page, 'quantity'), '4');
  await type(page, 'quantity', '9');
  await page.click(SAVE);
  await on(page, 'action-confirm');
  await page.click('#action-confirm');
  await page.click('#command-form button', 'Review and submit');
  await page.wait('!!document.querySelector("#order-amend")', 'the confirmed order');
  assert.equal(ok(await getApi(server.url, morgan, `orders/${id}`)).view.lines[0].quantity, 9);
  assert.deepEqual(problems(page, /401/), []);
}));

test('A new quotation: Back asks about the added line, and its review is asked for when the lines are saved', { timeout: 240000 }, () => withPage(async page => {
  const id = ok(await command(server.url, morgan, 'quotations', '', 'create', { customer: 'harbor-customer-beacon' })).record;
  const here = `#/harbor/quotations/${id}`;
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/quotations');
  await page.evaluate(`location.hash = "${here}"`);
  await page.wait('!!document.querySelector("#quotation-lines-product")', 'the editor');
  await newLine(page, 'quotation-lines', 'Dock Pro', '4');
  await page.evaluate('history.back()');
  await asked(page);
  await stay(page);
  await at(page, here);
  await page.wait(`document.querySelector('${first('quantity')}')?.innerText.trim().startsWith("4")`, 'the line is still there');
  await off(page, 'action-submit');
  await page.click(SAVE);
  await on(page, 'action-submit');
  await type(page, 'quantity', '9');
  await off(page, 'action-submit');
  await page.click(SAVE);
  await on(page, 'action-submit');
  await page.click('#action-submit');
  await page.click('#command-form button', 'Review and submit');
  await see(page, 'It waits for its review.');
  assert.equal(await page.evaluate('!!document.querySelector("#lines-conflict") || document.body.innerText.includes("It has been reviewed")'), false, 'nobody else did anything');
  assert.equal(ok(await getApi(server.url, morgan, `quotations/${id}`)).view.lines[0].quantity, 9);
  // A decision by somebody else, on the same lines, is no conflict with what is typed here.
  await type(page, 'quantity', '12');
  const noor = await apiLogin(server.url, users.noor);
  ok(await command(server.url, noor, 'quotations', id, 'reject', { reasonCode: 'other', reason: 'Ask for less' }));
  await see(page, 'Sent back by Noor');
  assert.match(await value(page, 'quantity'), /^12/);
  assert.equal(await page.evaluate('!!document.querySelector("#lines-conflict")'), false);
  await page.click(SAVE);
  await on(page, 'action-submit');
  assert.equal(ok(await getApi(server.url, morgan, `quotations/${id}`)).view.lines[0].quantity, 12);
  assert.deepEqual(problems(page, /401/), []);
}));

test('Two draft purchases: opening the other one asks about the typed line, and the approval waits for it', { timeout: 240000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, lin);
  const suggestions = ok(await getApi(server.url, session, 'replenishment')).items;
  const two = [suggestions[0], suggestions.find(s => s.supplier !== suggestions[0].supplier)];
  const key = `unsaved-${Date.now()}-abcdef`;
  const made = await fetch(`${server.url}/api/v1/scope/${session.org}/${session.actor}/replenishment/commands`, {
    method: 'POST',
    headers: { cookie: session.cookie, 'Content-Type': 'application/json', 'X-Harbor-Request': '1', 'Idempotency-Key': key },
    body: JSON.stringify({ id: key, action: 'create-purchases', revision: 0, fields: { lines: JSON.stringify(two.map(s => ({ product: s.product, warehouse: s.warehouse, quantity: s.quantity }))) } }),
  });
  assert.equal(made.status, 200);
  const [one, other] = ok(await getApi(server.url, session, 'purchases?pageSize=50&status=draft&sort=updated&dir=desc')).items.map(i => i.id);
  await harborSignIn(page, server.url, lin, `/#/harbor/purchases/${one}`);
  await page.wait(`!!document.querySelector('${first('quantity')}')`, 'the lines');
  const saved = await value(page, 'quantity');
  await type(page, 'quantity', '71');
  await off(page, 'action-submit');
  await page.evaluate(`location.hash = "#/harbor/purchases/${other}"`);
  await asked(page);
  await stay(page);
  assert.match(await value(page, 'quantity'), /^71/);
  await page.evaluate(`location.hash = "#/harbor/purchases/${other}"`);
  await asked(page);
  await leave(page);
  await on(page, 'action-submit');
  await page.evaluate(`location.hash = "#/harbor/purchases/${one}"`);
  await page.wait(`document.querySelector('${first('quantity')}')?.innerText.trim() === ${JSON.stringify(saved)}`, 'the saved quantity');
  await type(page, 'quantity', '72');
  await page.click('#purchase-lines-undo');
  await on(page, 'action-submit');
  assert.equal(await value(page, 'quantity'), saved);
  assert.deepEqual(problems(page, /401/), []);
}));

test('A pick with a typed quantity asks before it is left, and another warehouse is not offered it', { timeout: 240000 }, () => withPage(async page => {
  // Any planned delivery from Drammen: which orders have one depends on the day of the seed.
  const planned = (await getApi(server.url, morgan, 'shipments?status=planned&pageSize=100')).body.items;
  const id = planned.find(s => s.warehouse === 'harbor-warehouse-3')?.id;
  assert.ok(id, 'a delivery from Drammen is planned');
  await harborSignIn(page, server.url, ingrid, `/#/harbor/shipments/${id}`);
  await see(page, 'The warehouse the goods are in starts picking.');
  assert.equal(await page.evaluate('!!document.querySelector("#shipment-start")'), false, 'Ingrid works in Bergen, the goods are in Drammen');
  await page.navigate(`${server.url}/#/harbor/home`);
  await signOut(page);
  await harborSignIn(page, server.url, sam, `/#/harbor/shipments/${id}`);
  await page.click('#shipment-start');
  const field = 'input[id^="pick-"]';
  await page.wait(`!!document.querySelector('${field}')`, 'the pick list');
  // Nothing is typed: the page is left without a question.
  await menu(page, 'stock');
  await at(page, '#/harbor/stock');
  await page.evaluate(`location.hash = "#/harbor/shipments/${id}"`);
  await page.wait(`!!document.querySelector('${field}')`, 'the pick list again');
  await page.text(field, '0');
  await menu(page, 'stock');
  await asked(page);
  await stay(page);
  assert.equal(await page.evaluate(`document.querySelector('${field}').value`), '0');
  await menu(page, 'stock');
  await asked(page);
  await leave(page);
  await at(page, '#/harbor/stock');
  assert.deepEqual(problems(page, /401/), []);
}));

test('The receiving desk keeps what is counted when the page is left, so nobody signs out from it', { timeout: 180000 }, () => withPage(async page => {
  const signOutIs = async off => {
    await page.click('button[aria-label="Account menu"]');
    await page.wait(`[...document.querySelectorAll("[role=menuitem]")].some(i => i.textContent.trim() === "Sign out" && (i.getAttribute("aria-disabled") === "true") === ${off})`, `Sign out is ${off ? 'off' : 'on'}`);
    await page.key('Escape');
  };
  await harborSignIn(page, server.url, sam, '/#/harbor/receiving');
  await page.click('[id^=receiving-item-]');
  await page.wait(`!!document.querySelector('${first('received')}')`, 'the lines');
  await signOutIs(false);
  await type(page, 'received', '1');
  await signOutIs(true);
  await menu(page, 'stock');
  await at(page, '#/harbor/stock');
  await signOutIs(true);
  await menu(page, 'receiving');
  await page.wait(`document.querySelector('${first('received')}')?.innerText.trim().startsWith("1")`, 'the count is still there');
  assert.deepEqual(problems(page, /401/), []);
}));

// Back and a link in the dialog: the question is in front of the dialog and has the focus.
async function questionOverDialog(page, dialog, act, from, to) {
  await act();
  await asked(page);
  await stay(page);
  await at(page, from);
  assert.ok(await page.evaluate(`!!document.querySelector(${JSON.stringify(dialog)})`), 'the dialog is still open');
  await act();
  await asked(page);
  await leave(page);
  await at(page, to);
  await page.wait('!document.querySelector("[role=dialog], [role=alertdialog]")', 'no dialog on the next page');
}

test('A booking with a typed reason: the link to the work item and Back ask in front of the dialog', { timeout: 240000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, users.alex);
  const day = n => new Date(Date.now() + n * 86400000).toISOString().slice(0, 10);
  const booking = ok(await getApi(server.url, session, `schedule?from=${day(1)}&to=${day(30)}`)).items[0];
  assert.ok(booking, 'the seed has a booking');
  const date = new Date(booking.start).toISOString().slice(0, 10);
  const schedule = `#/harbor/schedule?date=${date}&span=week`;
  await harborSignIn(page, server.url, users.alex, '/#/harbor/home');
  const open = async () => {
    await page.evaluate(`location.hash = "${schedule}"`);
    await page.click(`[id="schedule-grid-event-${booking.id}"]`);
    await page.wait('!!document.querySelector("#booking-reason")', 'the dialog');
    await page.text('#booking-reason', 'The site asked for it');
  };
  await open();
  await questionOverDialog(page, '#booking-reason', () => page.click('[role=dialog] a'), '#/harbor/schedule', `#/harbor/work-items/${booking.workItem}`);
  await page.evaluate('location.hash = "#/harbor/home"');
  await at(page, '#/harbor/home');
  await open();
  await questionOverDialog(page, '#booking-reason', () => page.evaluate('history.back()'), '#/harbor/schedule', '#/harbor/home');
  assert.deepEqual(problems(page, /401/), []);
}));

for (const [name, who, from, open, field, text] of [
  ['A new policy', users.drew, 'policies', '#policy-new', '#policy-title', 'Large orders'],
  ['An invitation', users.drew, 'memberships', '#person-add', '[role=dialog] input[type=text], [role=dialog] input:not([type])', 'Robin'],
  ['A transfer', sam, 'stock', '[id^="transfer-harbor-product"]', '[role=dialog] input[inputmode=numeric], [role=dialog] input[inputmode=decimal]', '3'],
]) {
  test(`${name} with something typed: Back asks in front of the dialog`, { timeout: 180000 }, () => withPage(async page => {
    await harborSignIn(page, server.url, who, '/#/harbor/home');
    await page.evaluate(`location.hash = "#/harbor/${from}"`);
    await page.click(open);
    await page.wait(`!!document.querySelector(${JSON.stringify(field)})`, 'the dialog');
    await page.text(field, text);
    await questionOverDialog(page, field, () => page.evaluate('history.back()'), `#/harbor/${from}`, '#/harbor/home');
    // The page is as new when it is opened again, and it can be left.
    await page.evaluate(`location.hash = "#/harbor/${from}"`);
    await page.wait(`!!document.querySelector(${JSON.stringify(open)})`, 'the page again');
    await page.evaluate('history.back()');
    await at(page, '#/harbor/home');
    assert.equal(await page.evaluate(`!!document.querySelector("${QUESTION}")`), false);
    assert.deepEqual(problems(page, /401/), []);
  }));
}

// harbor-g2-1. A question about nothing teaches people to press Leave.
test('A booking dialog with nothing typed is left without a question, also when a letter was typed and removed', { timeout: 240000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, users.alex);
  const day = n => new Date(Date.now() + n * 86400000).toISOString().slice(0, 10);
  const booking = ok(await getApi(server.url, session, `schedule?from=${day(1)}&to=${day(30)}`)).items[0];
  const schedule = `#/harbor/schedule?date=${new Date(booking.start).toISOString().slice(0, 10)}&span=week`;
  const work = `#/harbor/work-items/${booking.workItem}`;
  const grid = `[id="schedule-grid-event-${booking.id}"]`;
  await harborSignIn(page, server.url, users.alex, '/#/harbor/home');
  const back = () => page.evaluate('history.back()');
  const link = () => page.click('[role=dialog] a');
  const typeAndRemove = async () => {
    await page.text('#booking-reason', 'x');
    await page.key('Backspace');
    await page.wait('document.querySelector("#booking-reason").value === ""', 'the letter is gone');
  };
  for (const [open, field, first, act, to] of [
    [grid, '#booking-reason', null, link, work],
    [grid, '#booking-reason', null, back, '#/harbor/home'],
    [grid, '#booking-reason', typeAndRemove, link, work],
    ['BACKLOG', '#booking-job', null, back, '#/harbor/home'],
  ]) {
    await page.evaluate('location.hash = "#/harbor/home"');
    await at(page, '#/harbor/home');
    await page.evaluate(`location.hash = "${schedule}"`);
    if (open === 'BACKLOG') await page.click('[id^="schedule-harbor-"]');
    else await page.click(open);
    await page.wait(`!!document.querySelector("[role=dialog] ${field}")`, 'the dialog');
    if (first) await first();
    await act();
    await at(page, to);
    await page.wait('!document.querySelector("[role=dialog], [role=alertdialog]")', 'no dialog on the next page');
  }
  assert.deepEqual(problems(page, /401/), []);
}));
