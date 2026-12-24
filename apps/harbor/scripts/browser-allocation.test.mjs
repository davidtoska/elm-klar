import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { writeFileSync } from 'node:fs';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, signOut, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// Transfers and allocation (H39, journey J25): Sam sends free goods from a row of the stock levels and
// Ingrid receives them; Alex moves a reservation to the order that waits and gives the rest back.
// HARBOR_SHOTS=<directory> writes a picture of each new screen at 1280 and 390 px.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const sam = { email: 'sam@harborsupply.example', password: 'harbor-warehouse-1', name: 'Sam' };
const ingrid = { email: 'ingrid@harborsupply.example', password: 'harbor-warehouse-2', name: 'Ingrid' };
const taylor = { email: 'taylor@harborsupply.example', password: 'harbor-manager-1', name: 'Taylor' };
const allowed = /status of (401|409|422)/;
const bergen = 'harbor-warehouse-1';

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

// Opens the select of a form field and picks the option that has the text.
async function pick(page, id, text) {
  await page.click(`#${id}`);
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.innerText.includes(${JSON.stringify(text)}))`, `the option ${text}`);
  await page.evaluate(`[...document.querySelectorAll('[role=option]')].filter(o => o.innerText.includes(${JSON.stringify(text)})).pop().id = 'choice-under-test'`);
  await page.click('#choice-under-test');
}

const level = async (session, product, warehouse) => (await getApi(server.url, session, `stock-levels?pageSize=100&product=${product}`)).body.items.find(row => row.warehouse === warehouse);
const productView = async (session, id) => (await getApi(server.url, session, `products/${id}`)).body.view;

// A short order holds all there is of a product, and Morgan confirms a second order for three of it.
async function contested(session) {
  for (let page = 1; page < 6; page++) {
    const { body } = await getApi(server.url, session, `products?pageSize=100&page=${page}`);
    for (const row of body.items) {
      const { claims } = await productView(session, row.id);
      const giver = claims.find(c => c.movable > 1 && c.status !== 'on hold');
      if (!giver?.missing) continue;
      const morgan = await apiLogin(server.url, users.morgan);
      const act = async (kind, id, action, fields) => {
        const { status, body } = await command(server.url, morgan, kind, id, action, fields);
        assert.ok(status < 300, `${action}: ${JSON.stringify(body)}`);
        return body.record;
      };
      const due = new Date(Date.now() + 40 * 86400000).toISOString().slice(0, 10);
      const order = await act('orders', '', 'create', { customer: 'harbor-customer-beacon', due });
      await act('orders', order, 'amend-lines', { lines: JSON.stringify([{ id: 'new-1', product: row.id, site: 'site-01', quantity: 3 }]) });
      await act('orders', order, 'confirm', {});
      const now = (await productView(session, row.id)).claims;
      return { id: row.id, giver: now.find(c => c.id === giver.id), taker: now.find(c => c.id === order) };
    }
    if (body.items.length < 100) break;
  }
  throw new Error('no confirmed order holds goods and waits for more');
}

test('J25: Sam transfers from a row of the stock levels, Ingrid receives', { timeout: 200000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, taylor); // Sam sees his own warehouses only
  await harborSignIn(page, server.url, sam, '/#/harbor/stock');
  await page.wait('!!document.querySelector(`button[id^="transfer-"]`)', 'a row with free goods');
  const opener = await page.evaluate('[...document.querySelectorAll(`button[id^="transfer-"]`)].find(b => !b.id.endsWith("warehouse-1")).id');
  const cut = opener.indexOf('-harbor-warehouse-');
  const [product, from] = [opener.slice('transfer-'.length, cut), opener.slice(cut + 1)];
  const [before, arriving] = [await level(session, product, from), await level(session, product, bergen)];
  await shots(page, 'levels');
  await page.click(`[id="${opener}"]`);
  await page.wait('!!document.querySelector("#transfer-quantity")', 'the form');
  await page.wait(`document.querySelector('#transfer-from').innerText.includes(${JSON.stringify(before.warehouseTitle)}) || document.querySelector('#transfer-from').value?.includes(${JSON.stringify(before.warehouseTitle)})`, 'the row is where it starts');
  await page.click('#transfer-send');
  await see(page, 'To: Required');
  await pick(page, 'transfer-to', 'Bergen');
  await page.wait('!!document.querySelector("#transfer-lane")', 'the lane');
  assert.match(await page.evaluate('document.querySelector("#transfer-lane").innerText'), /working days? on the road. Arrives /);
  // More than what is free is refused by the server, on the field.
  await page.text('#transfer-quantity', String(before.available + 1));
  await page.text('#transfer-reason', 'Bergen runs short next week');
  await page.click('#transfer-send');
  await page.wait('document.querySelector("#transfer-quantity").getAttribute("aria-invalid") === "true"', 'the quantity is refused');
  await shots(page, 'transfer');
  await page.text('#transfer-quantity', '1');
  await page.click('#transfer-send');
  await page.wait('!!document.querySelector("#transfer-sent") && !document.querySelector("#transfer-send")', 'the notice, and no dialog');
  const [after, incoming] = [await level(session, product, from), await level(session, product, bergen)];
  assert.equal(after.onHand, before.onHand - 1);
  assert.equal(incoming.incoming, (arriving?.incoming ?? 0) + 1, 'it is on its way');
  assert.equal(incoming.onHand, arriving?.onHand ?? 0);
  await page.click('#transfer-sent a', 'Open the transfer');
  await page.wait('location.hash.startsWith("#/harbor/transfers/")', 'the transfer');
  const address = await page.evaluate('location.hash');
  await signOut(page);

  await harborSignIn(page, server.url, ingrid, `/${address}`);
  await page.click('#action-receive');
  await page.wait('!!document.querySelector("#field-reason")', 'the reason');
  await page.text('#field-reason', 'Counted at the gate');
  await page.click('button', 'Review and submit');
  await page.wait('!document.querySelector("#command-form")', 'received');
  const end = await level(session, product, bergen);
  assert.equal(end.onHand, (arriving?.onHand ?? 0) + 1);
  assert.equal(end.incoming, arriving?.incoming ?? 0);
  assert.deepEqual(problems(page, allowed), []);
}));

test('J25: Alex moves a reservation to the order that waits and releases the rest', { timeout: 200000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, users.alex);
  const { id, giver, taker } = await contested(session);
  const claim = async order => (await productView(session, id)).claims.find(c => c.id === order);
  await harborSignIn(page, server.url, users.alex, `/#/harbor/products/${id}`);
  await page.click('[role=tab]', 'Demand and supply');
  await page.wait('!!document.querySelector("#product-claims")', 'who gets the stock');
  await see(page, 'earliest promised day first');
  await shots(page, 'claims');
  await page.click(`[id="claim-${giver.id}"]`);
  await page.wait('!!document.querySelector("#reservation-order")', 'the form');
  await pick(page, 'reservation-order', taker.number);
  await page.text('#reservation-quantity', String(giver.movable + 1000));
  await page.text('#reservation-reason', 'This one leaves first');
  await page.click('#reservation-send');
  await page.wait('document.querySelector("#reservation-quantity").getAttribute("aria-invalid") === "true"', 'more than it holds is refused');
  await shots(page, 'reservation');
  await page.text('#reservation-quantity', '1');
  await page.click('#reservation-send');
  await page.wait('!document.querySelector("#reservation-send")', 'moved');
  assert.equal((await claim(giver.id)).reserved, giver.reserved - 1);
  assert.equal((await claim(taker.id)).reserved, taker.reserved + 1);
  // One unit back to free stock.
  const { free } = await productView(session, id);
  await page.wait(`!!document.querySelector('[id="claim-${giver.id}"]')`, 'the row is there again');
  await page.click(`[id="claim-${giver.id}"]`);
  await page.wait('!!document.querySelector("#reservation-send")', 'the form again');
  await page.click('label', 'Free stock');
  await page.wait('!document.querySelector("#reservation-order")', 'no order to choose');
  await page.text('#reservation-quantity', '1');
  await page.text('#reservation-reason', 'Not needed on this order');
  await page.click('#reservation-send');
  await page.wait('!document.querySelector("#reservation-send")', 'released');
  assert.equal((await productView(session, id)).free, free + 1);
  // The order does not offer the two among its own actions, and Alex does not transfer goods.
  await page.click('[role=tab]', 'Stock');
  await page.wait('!!document.querySelector("#product-stock")', 'the stock tab');
  assert.equal(await page.evaluate('!!document.querySelector("#product-transfer-open")'), false);
  await page.navigate(`${server.url}/#/harbor/orders/${giver.id}`);
  await page.wait('!!document.querySelector("#order-detail")', 'the order');
  assert.equal(await page.evaluate('!!document.querySelector("#action-move-reservation, #action-release-reservation")'), false);
  assert.deepEqual(problems(page, allowed), []);
}));

test('H39: the product page in Norwegian for the warehouse, and the roles that may not', { timeout: 200000 }, () => withPage(async page => {
  const warehouse = await apiLogin(server.url, sam);
  const free = (await getApi(server.url, warehouse, 'stock-levels?pageSize=100')).body.items.find(row => row.available > 0);
  await harborSignIn(page, server.url, sam, `/#/harbor/products/${free.product}`);
  await page.click('button', 'Norsk');
  await page.click('[role=tab]', 'Lager');
  await page.click('#product-transfer-open');
  await page.wait('!!document.querySelector("#transfer-quantity")', 'the form');
  await see(page, 'Bare ledige varer kan sendes');
  await see(page, 'Send varene');
  await shots(page, 'transfer-nb');
  await page.click('button', 'Avbryt');
  await page.wait('!document.querySelector("#transfer-quantity")', 'closed');
  // The dialog gives the focus back two frames after it closed.
  await page.wait('document.activeElement.id === "product-transfer-open"', 'the focus back on the opener');
  await page.click('[role=tab]', 'Behov og tilgang');
  await see(page, 'Hvem får varene');
  assert.equal(await page.evaluate('!!document.querySelector(`button[id^="claim-"]`)'), false, 'the warehouse does not hand out goods');
  await page.click('button', 'English');
  await signOut(page);
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/stock');
  await page.wait('!!document.querySelector("#stock-levels tbody tr, #stock-levels [role=row]")', 'the levels');
  assert.equal(await page.evaluate('!!document.querySelector(`button[id^="transfer-"]`)'), false);
  for (const user of [users.morgan, users.ellis, users.alex, taylor]) {
    const session = await apiLogin(server.url, user);
    const answer = await command(server.url, session, 'products', free.product, 'transfer', { from: free.warehouse, warehouse: 'harbor-warehouse-2', quantity: '1', reason: 'Not mine to do' });
    assert.equal(answer.status, 403, user.name);
  }
  assert.deepEqual(problems(page, allowed), []);
}));
