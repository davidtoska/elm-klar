import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, harborSignIn, see, apiLogin, getApi, problems, users } from './lib-harbor.mjs';

// The delivery board and the print document (H19, J7 first half): Sam opens the board for a day
// that has a planned delivery, sees its card in the Planned column and its pick lines in bin
// order below; the delivery note opens without the shell and names batch numbers.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const sam = { email: 'sam@harborsupply.example', password: 'harbor-warehouse-1', name: 'Sam' };

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

test('J7 Delivery board: a planned delivery is on its day, its pick lines are listed, the delivery note prints batch numbers', { timeout: 180000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, sam);
  let day = '';
  let card = null;
  for (let i = 0; i < 10 && !card; i += 1) {
    const d = new Date(Date.now() + i * 86400000).toISOString().slice(0, 10);
    const board = (await getApi(server.url, session, `shipments/board?date=${d}`)).body;
    card = board.groups.find(g => g.status === 'planned') || null;
    day = d;
  }
  assert.ok(card, 'a planned delivery exists in the next ten days');
  const picks = (await getApi(server.url, session, `shipments/pick?date=${day}`)).body;
  assert.ok(picks.total > 0, 'the pick list has lines');

  await harborSignIn(page, server.url, sam, '/#/harbor/shipments/board');
  await page.wait('!!document.querySelector("#delivery-day")', 'the day field');
  // A whole ISO date is taken as it is typed; Enter would then open the calendar over the board.
  await page.text('#delivery-day', day);
  await see(page, card.number);
  await see(page, 'Pick list');
  await page.wait(`!!document.getElementById(${JSON.stringify('delivery-' + card.delivery)})`, 'the card itself');
  // harbor-2-18: numbers, never the ids of the store.
  assert.doesNotMatch(await page.evaluate('document.querySelector("main").innerText'), /harbor-(batch|shipment)-/);
  // The card's own menu: a right click offers the next step and the way to the order.
  const at = await page.evaluate(`(() => { const e = document.getElementById(${JSON.stringify('delivery-' + card.delivery)}); e.scrollIntoView({ block: 'center' }); const r = e.getBoundingClientRect(); return { x: r.x + 20, y: r.y + 10 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...at, button: 'right', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...at, button: 'right', clickCount: 1 });
  await page.wait('[...document.querySelectorAll("[role=menuitem]")].some(i => i.innerText.includes("Move to picking"))', 'the next step in the menu');
  assert.ok(await page.evaluate('[...document.querySelectorAll("a[role=menuitem]")].some(i => i.innerText.includes("Open the order") && i.getAttribute("href").includes("/orders/"))'));
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=menuitem]")', 'the menu is closed');

  const note = await getApi(server.url, session, `deliveries/${card.delivery}`);
  assert.equal(note.status, 200, JSON.stringify(note.body));
  await page.navigate(`${server.url}/#/harbor/print/delivery-note/${card.delivery}`);
  await page.wait('!!document.querySelector("#print-document")', 'the delivery note');
  const text = await page.evaluate('document.body.innerText');
  assert.match(text, /Delivery note|Følgeseddel/);
  assert.match(text, /Batch numbers|Partinumre/);
  assert.doesNotMatch(await page.evaluate('document.title + document.body.innerText'), /harbor-(batch|shipment)-|[a-z]+_[0-9a-f]{16}/);
  assert.ok(!(await page.evaluate('!!document.querySelector("nav, [role=navigation]")')), 'no navigation on the document');
}));

test('J7 Orders: pick an order, release it to the warehouse, the result names every order', { timeout: 180000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, sam, '/#/harbor/orders');
  await page.wait('!!document.querySelector("table tbody input[type=checkbox]")', 'a row checkbox');
  await page.evaluate('document.querySelector("table tbody input[type=checkbox]").click()');
  await page.wait('!!document.querySelector("#orders-release")', 'the bulk bar action');
  await page.click('#orders-release');
  await page.wait('!!document.querySelector("#orders-release-dialog-confirm")', 'the confirm dialog');
  await page.click('#orders-release-dialog-confirm');
  await page.wait('!!document.querySelector("#orders-release-result")', 'the result of the release');
  const text = await page.evaluate('document.querySelector("#orders-release-result").innerText');
  assert.match(text, /\d+ released, \d+ refused/);
  assert.equal(problems(page, /401/).length, 0, JSON.stringify(problems(page, /401/)));
}));

test('C15 Prints: the pick list and a quotation open without the shell, under print media, with the whole table', { timeout: 180000 }, () => withPage(async page => {
  const morgan = await apiLogin(server.url, users.morgan);
  const list = await getApi(server.url, morgan, 'quotations?pageSize=1');
  assert.equal(list.status, 200, JSON.stringify(list.body));
  const quote = list.body.items[0];
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/orders');
  await page.navigate(`${server.url}/#/harbor/print/quotation/${quote.id}`);
  await page.send('Emulation.setEmulatedMedia', { media: 'print' });
  await page.wait('!!document.querySelector("#print-document")', 'the quotation');
  let text = await page.evaluate('document.body.innerText');
  assert.match(text, /Quotation|Tilbud/);
  assert.match(text, /Unit price|Enhetspris/);
  assert.ok(!(await page.evaluate('!!document.querySelector("nav, [role=navigation], header")')), 'no navigation on the quotation');
  assert.ok(await page.evaluate('document.querySelectorAll("#print-document tbody tr").length > 0'), 'the lines are all in the document');
  assert.equal(problems(page, /401/).length, 0, JSON.stringify(problems(page, /401/)));

  const sam2 = await apiLogin(server.url, sam);
  let day = '';
  for (let i = 0; i < 10 && !day; i += 1) {
    const d = new Date(Date.now() + i * 86400000).toISOString().slice(0, 10);
    const picks = (await getApi(server.url, sam2, `shipments/pick?date=${d}`)).body;
    if (picks.total > 0) day = d;
  }
  assert.ok(day, 'a day has pick lines');
  const second = await browser({ waitMs: 20000 });
  try {
    await harborSignIn(second, server.url, sam, '/#/harbor/orders');
    await second.navigate(`${server.url}/#/harbor/print/pick-list/${day}`);
    await second.send('Emulation.setEmulatedMedia', { media: 'print' });
    await second.wait('!!document.querySelector("#print-document")', 'the pick list');
    text = await second.evaluate('document.body.innerText');
    assert.match(text, /Pick list/);
    assert.ok(!(await second.evaluate('!!document.querySelector("nav, [role=navigation]")')), 'no navigation on the pick list');
    assert.ok(await second.evaluate('document.querySelectorAll("#print-document tbody tr").length > 0'), 'the pick lines are in the document');
  } finally { await second.close(); }
}));

test('J7 Shipment: start picking, pick one unit short, plan the rest as a backorder, the shipment is packed', { timeout: 180000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, sam);
  // A planned shipment that can be started and has at least two units: try the first few.
  let target = null;
  const list = (await getApi(server.url, session, 'shipments?status=planned&pageSize=25')).body.items;
  for (const row of list) {
    const key = `probe-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
    const detail = (await getApi(server.url, session, `shipments/${row.id}`)).body;
    if (Number(detail.record.data.quantity) < 2) continue;
    const response = await fetch(`${server.url}/api/v1/scope/${session.org}/${session.actor}/shipments/${row.id}/commands`, {
      method: 'POST',
      headers: { cookie: session.cookie, 'Content-Type': 'application/json', 'X-Harbor-Request': '1', 'Idempotency-Key': key },
      body: JSON.stringify({ id: key, action: 'start-pick', revision: detail.record.revision, fields: {} }),
    });
    if (response.ok) { target = row; break; }
  }
  assert.ok(target, 'a planned shipment with two units can start picking');
  await harborSignIn(page, server.url, sam, `/#/harbor/shipments/${target.id}`);
  await page.wait('!!document.querySelector("#shipment-pack")', 'the pick lines and the confirm button');
  // A scan counts from zero; a wrong code changes nothing and says so.
  const code = (await getApi(server.url, session, `shipments/${target.id}`)).body.record.data.ean;
  assert.match(code, /^\d{13}$/, 'the product has a code');
  await page.text('#shipment-scan', 'NOT-A-CODE');
  await page.key('Enter');
  await page.wait('document.querySelector("#shipment-scan-result")?.innerText.includes("NOT-A-CODE")', 'the unknown code');
  await page.text('#shipment-scan', code);
  await page.key('Enter');
  await page.wait('[...document.querySelectorAll("input[id^=pick-]")].reduce((n, i) => n + Number(i.value), 0) === 1', 'one unit is counted');
  await page.text('#shipment-scan', code);
  await page.key('Enter');
  await page.wait('[...document.querySelectorAll("input[id^=pick-]")].reduce((n, i) => n + Number(i.value), 0) === 2', 'two units are counted');
  const first = await page.evaluate('document.querySelector("input[id^=pick-]").id');
  const quantity = Number((await getApi(server.url, session, `shipments/${target.id}`)).body.record.data.quantity);
  const full = Math.min(quantity, Number(await page.evaluate(`document.getElementById(${JSON.stringify(first)}).closest('tr').children[2].innerText`)));
  await page.text('#' + first, String(full - 1));
  // harbor-2-9: the button says what is missing.
  await page.click('#shipment-pack');
  await see(page, 'Write why fewer units were picked.');
  assert.equal(await page.evaluate('document.activeElement?.id'), 'shipment-reason');
  await page.text('#shipment-reason', 'Counted at the shelf.');
  await page.wait('!!document.querySelector("#shipment-short")', 'the short pick notice');
  await page.evaluate('document.querySelector("#shipment-backorder").click()');
  await page.click('#shipment-pack');
  await page.wait('!document.querySelector("#shipment-pack") && document.body.innerText.includes("Packed")', 'the shipment is packed');
  // harbor-2-8: the page shows what was picked, not what was planned.
  const picked = (await getApi(server.url, session, `shipments/${target.id}`)).body.record.data.picks.reduce((n, p) => n + p.quantity, 0);
  assert.ok(picked < quantity);
  await page.evaluate('location.reload()');
  await page.wait(`[...document.querySelectorAll('tbody tr')].map(r => Number(r.children[3]?.innerText)).reduce((a, b) => a + b, 0) === ${picked}`, 'the picked quantity');
  const rest = (await getApi(server.url, session, `shipments?status=planned&pageSize=100`)).body.items;
  assert.ok(rest.length > 0, 'the rest is planned again');
  assert.equal(problems(page, /401/).length, 0, JSON.stringify(problems(page, /401/)));
}));

test('J7 Deliveries list: the state filter narrows the list and a row opens its shipment', { timeout: 180000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, sam, '/#/harbor/shipments');
  await page.wait('!!document.querySelector("#shipments-status")', 'the state filter');
  await see(page, 'SHP-');
  await page.evaluate('Array.from(document.querySelectorAll("label")).find(e => e.textContent.trim() === "Planned").click()');
  await page.wait('location.hash.includes("status=planned")', 'the filter is in the address');
  await page.evaluate('document.querySelector("table tbody a").click()');
  await page.wait('location.hash.includes("/shipments/harbor-shipment")', 'a shipment opens');
  await see(page, 'Delivery');
  assert.equal(problems(page, /401/).length, 0, JSON.stringify(problems(page, /401/)));
}));

const priya = { email: 'priya@harborsupply.example', password: 'harbor-finance-1', name: 'Priya' };

test('J11 Invoices: the list has a state filter and rows; Create invoices names every order it did not invoice', { timeout: 180000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, priya, '/#/harbor/invoices');
  await page.wait('!!document.querySelector("#invoices-status")', 'the state filter');
  await see(page, 'Invoices');
  await page.wait('document.querySelectorAll("table tbody tr").length > 0', 'invoice rows');
  await page.evaluate('Array.from(document.querySelectorAll("label")).find(e => e.textContent.trim() === "Issued").click()');
  await page.wait('location.hash.includes("status=issued")', 'the filter is in the address');
  await page.navigate(`${server.url}/#/harbor/orders`);
  await page.wait('!!document.querySelector("table tbody input[type=checkbox]")', 'a row checkbox');
  await page.evaluate('document.querySelector("table tbody input[type=checkbox]").click()');
  await page.wait('!!document.querySelector("#orders-invoice")', 'the Create invoices action');
  assert.ok(!(await page.evaluate('!!document.querySelector("#orders-release")')), 'finance does not release orders');
  await page.click('#orders-invoice');
  await page.wait('!!document.querySelector("#orders-release-dialog-confirm")', 'the confirm dialog');
  await page.click('#orders-release-dialog-confirm');
  await page.wait('!!document.querySelector("#orders-release-result")', 'the result');
  const text = await page.evaluate('document.querySelector("#orders-release-result").innerText');
  assert.match(text, /\d+ invoiced, \d+ refused/);
  assert.equal(problems(page, /401/).length, 0, JSON.stringify(problems(page, /401/)));
}));
