import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// What the second round of the role test found on the pages (harbor-r-1, r-2, r-3, r-6, r-7, r-8, r-11, r-14,
// r-15): the next step is on the page, the focus goes where the work goes on, and a control is there only for
// a person who can use it.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const sam = { email: 'sam@harborsupply.example', password: 'harbor-warehouse-1', name: 'Sam' };
const taylor = { email: 'taylor@harborsupply.example', password: 'harbor-manager-1', name: 'Taylor' };
const lin = { email: 'lin@harborsupply.example', password: 'harbor-procurement-1', name: 'Lin' };
const priya = { email: 'priya@harborsupply.example', password: 'harbor-finance-1', name: 'Priya' };
const QUIET = /status of (401|403|404)/;

const ok = r => { assert.equal(r.status, 200, JSON.stringify(r.body)); return r.body; };

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

async function submitForm(page) {
  await page.click('button', 'Review and submit');
  await page.wait('!document.querySelector("#command-form")', 'the form closed');
}

const focusOn = (page, id) => page.wait(`document.activeElement?.id === ${JSON.stringify(id)}`, `the focus on ${id}`);

test('A request for one kit: any quantity becomes a quotation, the offer shows the discount, the delivery is followed to its end on its page, and the customer finds the invoice', { timeout: 300000 }, async () => {
  const session = {};
  for (const [name, user] of Object.entries({ ...users, sam, priya })) session[name] = await apiLogin(server.url, user);
  const due = new Date(Date.now() + 40 * 86400000).toISOString().slice(0, 10);
  // Beacon Offices has twelve sites: one unit goes to the first.
  const request = ok(await command(server.url, session.riley, 'requests', '', 'create', { customer: 'harbor-customer-beacon', title: 'One kit', product: 'harbor-product-dock', quantity: '1', due, notes: 'For the reception.' })).record;
  let quote, order, shipment;

  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, `/#/harbor/requests/${request}`);
    await page.wait('!!document.querySelector("#action-quote") && !!document.querySelector("#action-edit")', 'both actions of the request');
    await page.click('#action-quote');
    await page.wait('!!document.querySelector("#field-discount")', 'the form');
    await page.text('#field-discount', '5');
    await page.click('button', 'Review and submit');
    await page.wait('location.hash.includes("/quotations/")', 'the quotation');
    quote = (await page.evaluate('location.hash')).split('/').pop();
    assert.deepEqual(problems(page, QUIET), []);
  });
  ok(await command(server.url, session.morgan, 'quotations', quote, 'submit'));
  ok(await command(server.url, session.noor, 'quotations', quote, 'approve', { reason: 'Reviewed.' }));
  ok(await command(server.url, session.morgan, 'quotations', quote, 'send'));

  await withPage(async page => {
    await harborSignIn(page, server.url, users.riley, `/#/harbor/portal/offers/${quote}`);
    await page.wait('!!document.querySelector("#portal-lines")', 'the offer');
    assert.match(await page.evaluate('document.querySelector("#portal-lines").innerText'), /Discount[\s\S]*2,000\.00 NOK\s+5 %\s+1,900\.00 NOK/);
    const words = await page.evaluate('document.querySelector("main").innerText');
    assert.match(words, /Decline this offer/);
    assert.doesNotMatch(words, /Record decline|cannot change/);
    assert.deepEqual(problems(page, QUIET), []);
  });
  order = ok(await command(server.url, session.riley, 'quotations', quote, 'accept', { reason: 'Yes.' })).record;
  const line = ok(await getApi(server.url, session.sam, `orders/${order}`)).record.data.lines[0].id;
  shipment = ok(await command(server.url, session.sam, 'orders', order, 'shipment', { line, quantity: '1', due })).record;

  await withPage(async page => {
    await harborSignIn(page, server.url, sam, `/#/harbor/shipments/${shipment}`);
    await page.click('#shipment-start');
    await focusOn(page, 'shipment-scan');
    await page.click('#shipment-pack');
    await focusOn(page, 'action-dispatch');
    assert.equal(await page.evaluate('document.querySelector("#shipment-board").getAttribute("href")'), `#/harbor/delivery-board?date=${due}`);
    await page.click('#action-dispatch');
    await page.wait('!!document.querySelector("#field-reason")', 'the form');
    await page.text('#field-reason', 'Left with the van.');
    await submitForm(page);
    await page.wait('!!document.querySelector("#action-deliver")', 'the next step');
    assert.notEqual(await page.evaluate('document.activeElement.tagName'), 'BODY');
    await page.click('#action-deliver');
    await page.wait('!!document.querySelector("#field-reason")', 'the form');
    await page.text('#field-reason', 'Signed at the reception.');
    await submitForm(page);
    await see(page, 'The goods have arrived.');
    // The board opens on the day of the link, and follows the address to another day.
    await page.click('#shipment-board');
    await page.wait(`document.querySelector('#delivery-day')?.value === '${due}'`, 'the day of the delivery');
    await page.evaluate('location.hash = "#/harbor/delivery-board?date=2027-01-04"');
    await page.wait('document.querySelector("#delivery-day")?.value === "2027-01-04"', 'the other day');
    assert.deepEqual(problems(page, QUIET), []);
  });

  const invoice = ok(await command(server.url, session.priya, 'orders', order, 'invoice')).record;
  await withPage(async page => {
    await harborSignIn(page, server.url, users.riley, `/#/harbor/portal/orders/${order}`);
    await page.wait('!!document.querySelector("#portal-invoices a")', 'the invoice on the order');
    assert.equal(await page.evaluate('[...document.querySelectorAll("nav a")].some(a => a.textContent.trim() === "Invoices")'), true);
    await page.click('#portal-invoices a');
    await page.wait(`location.hash.endsWith('/invoices/${invoice}')`, 'the invoice');
    await page.evaluate('location.hash = "#/harbor/notifications"');
    await see(page, 'Invoice INV-');
    // harbor-r-15.
    await page.evaluate('location.hash = "#/harbor/schedule"');
    await see(page, 'Your role does not include this screen.');
    await page.evaluate('location.hash = "#/harbor/incidents/harbor-incident-demo"');
    await see(page, 'INC-001');
    assert.doesNotMatch(await page.evaluate('document.querySelector("main").innerText'), /Inspect the next receipt/);
    assert.deepEqual(problems(page, QUIET), []);
  });
});

test('Several purchases are placed at once: the focus goes to what became of them', { timeout: 200000 }, async () => {
  const buyer = await apiLogin(server.url, lin);
  const deciders = [await apiLogin(server.url, taylor), await apiLogin(server.url, priya)];
  // A purchase is always there to place: a draft from the stock that runs low.
  await withPage(async page => {
    await harborSignIn(page, server.url, lin, '/#/harbor/replenishment');
    await page.wait('document.querySelectorAll("main tbody input[type=checkbox]").length > 0', 'the suggestions');
    await page.click('main tbody input[type=checkbox]');
    await page.click('#replenishment-create');
    await page.wait('!!document.querySelector("[role=dialog], [role=alertdialog]")', 'the question');
    await page.click('#replenishment-confirm-confirm');
    await focusOn(page, 'replenishment-created');
    for (const p of ok(await getApi(server.url, buyer, 'purchases?status=draft&pageSize=100')).items) {
      await command(server.url, buyer, 'purchases', p.id, 'submit');
      for (const who of [...deciders, deciders[0]]) await command(server.url, who, 'purchases', p.id, 'approve', { reason: 'Within the budget.' });
    }
    await page.evaluate('location.hash = "#/harbor/purchases?status=approved"');
    await page.wait('document.querySelectorAll("main tbody input[type=checkbox]").length > 0', 'an approved purchase');
    await page.click('main tbody input[type=checkbox]');
    await page.click('#purchases-place');
    await page.wait('!!document.querySelector("[role=dialog], [role=alertdialog]")', 'the question');
    await page.click('#purchases-place-dialog-confirm');
    await focusOn(page, 'purchases-place-result');
    assert.match(await page.evaluate('document.activeElement.innerText'), /1 placed, 0 refused/);
    assert.deepEqual(problems(page, QUIET), []);
  });
});

test('A manager reads the delivery board without a way to move a card; Sam sees where a transfer goes and is not asked to receive it at another warehouse', { timeout: 200000 }, async () => {
  const manager = await apiLogin(server.url, taylor);
  const planned = ok(await getApi(server.url, manager, 'shipments?status=planned&pageSize=25')).items;
  assert.ok(planned.length > 0);
  await withPage(async page => {
    await harborSignIn(page, server.url, taylor, `/#/harbor/delivery-board?date=${planned[0].date}`);
    await page.wait('document.querySelector("#delivery-column-planned")?.innerText.includes("SHP-")', 'the cards');
    assert.equal(await page.evaluate('document.querySelectorAll("[id^=delivery-board-move-]").length'), 0);
    assert.deepEqual(problems(page, QUIET), []);
  });
  await withPage(async page => {
    await harborSignIn(page, server.url, sam, '/#/harbor/transfers/harbor-transfer-0006');
    await see(page, 'Ålesund');
    const text = await page.evaluate('document.querySelector("main").innerText');
    assert.match(text, /From\s+Oslo central\s+To\s+Ålesund\s+Sent\s+\d{4}-\d\d-\d\d\s+Expected\s+\d{4}-\d\d-\d\d/);
    assert.equal(await page.evaluate('!!document.querySelector("#action-receive")'), false);
    // harbor-2-3 and harbor-r-11: no margin, and no advice about a button that is not there.
    await page.evaluate('location.hash = "#/harbor/quotations/harbor-quotation-001"');
    await page.wait('!!document.querySelector("#lines-gross")', 'the totals');
    assert.doesNotMatch(await page.evaluate('document.querySelector("main").innerText'), /Margin|New revision/);
    assert.deepEqual(problems(page, QUIET), []);
  });
});
