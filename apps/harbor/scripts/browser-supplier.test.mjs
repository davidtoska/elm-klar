import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { writeFileSync } from 'node:fs';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, signOut, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// The supplier's portal (H40, journey J26): Casey answers a request, confirms a purchase and reports it
// late; Lin finds the task in her work and the order says why.
// HARBOR_SHOTS=<directory> writes a picture of each new screen at 1280 and 390 px.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const casey = { email: 'casey@suppliernorth.example', password: 'harbor-supplier-1', name: 'Casey' };
const lin = { email: 'lin@harborsupply.example', password: 'harbor-procurement-1', name: 'Lin' };
const taylor = { email: 'taylor@harborsupply.example', password: 'harbor-manager-1', name: 'Taylor' };
const allowed = /status of (401|403|409|422)/;
const day = days => new Date(Date.now() + days * 86400000).toISOString().slice(0, 10);

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

async function shots(page, name) {
  if (!process.env.HARBOR_SHOTS) return;
  for (const [width, height] of [[1280, 1100], [390, 1500]]) {
    await page.send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 500 });
    await new Promise(done => setTimeout(done, 500));
    const { data } = await page.send('Page.captureScreenshot', { format: 'png' });
    writeFileSync(`${process.env.HARBOR_SHOTS}/${name}-${width}.png`, Buffer.from(data, 'base64'));
  }
  await page.send('Emulation.clearDeviceMetricsOverride');
}

// Writes a day into a date field, as a person does.
async function date(page, id, value) {
  await page.text(`#${id}`, value);
  await page.key('Tab');
}

const act = async (session, kind, id, action, fields = {}) => {
  const { status, body } = await command(server.url, session, kind, id, action, fields);
  assert.ok(status < 300, `${action}: ${JSON.stringify(body)}`);
  return body.record;
};

// A purchase for an order that is short, placed with Casey's company.
async function placed(buyer, manager) {
  let order, purchase;
  for (const row of (await getApi(server.url, buyer, 'orders?status=confirmed&pageSize=100')).body.items) {
    // The action takes an order of one product with something missing; the others are refused.
    const { status, body } = await command(server.url, buyer, 'orders', row.id, 'purchase', { supplier: 'harbor-supplier-north', quantity: '3', cost: '10000', due: day(10) });
    if (status < 300) { [order, purchase] = [row.id, body.record]; break; }
  }
  assert.ok(purchase, 'no order can be bought for');
  await act(buyer, 'purchases', purchase, 'submit');
  await act(manager, 'purchases', purchase, 'approve', { reason: 'Needed for the order' });
  await act(buyer, 'purchases', purchase, 'place');
  return { order, purchase };
}

test('J26: Casey answers a request, confirms a purchase and reports a delay; Lin gets the task and the order says so', { timeout: 240000 }, () => withPage(async page => {
  const [buyer, manager, vendor] = [await apiLogin(server.url, lin), await apiLogin(server.url, taylor), await apiLogin(server.url, casey)];
  const { order: short, purchase } = await placed(buyer, manager);

  await harborSignIn(page, server.url, casey);
  await see(page, 'Supplier portal');
  await page.wait('!!document.querySelector("#portal-requests a") && !!document.querySelector("#portal-confirm a")', 'the requests and the purchases');
  await shots(page, 'vendor-home');
  const request = await page.evaluate('document.querySelector("#portal-requests a").getAttribute("href").split("/").pop()');
  await page.click('#portal-requests a');
  await page.wait('!!document.querySelector("#request-facts")', 'the request');
  await see(page, 'You have not given an offer yet');
  await shots(page, 'vendor-request');
  await page.click('#action-offer');
  await page.wait('!!document.querySelector("#offer-price")', 'the form');
  await page.click('#offer-dialog-send');
  await see(page, 'Unit price: Required');
  const wanted = Number(await page.evaluate('document.querySelector("#offer-quantity").value'));
  assert.ok(wanted > 0, 'the quantity that was asked for is there');
  await page.text('#offer-price', '750');
  await page.text('#offer-shipping', '100');
  await page.text('#offer-minimum', String(wanted + 1));
  await page.text('#offer-remark', 'Our price this month');
  await page.click('#offer-dialog-send');
  await see(page, 'More than the quantity you offer');
  await shots(page, 'vendor-offer');
  await page.text('#offer-minimum', '1');
  await page.click('#offer-dialog-send');
  await page.wait('!document.querySelector("#offer-dialog-send") && document.querySelectorAll("#own-offers tbody tr").length === 1 && document.querySelector("#action-offer").innerText.includes("Change")', 'the offer on the page');
  const answer = (await getApi(server.url, vendor, `portal-request/${request}`)).body;
  assert.deepEqual([answer.status, answer.offers.length, answer.offers[0].price, answer.offers[0].total], ['answered', 1, 75000, 75000 * wanted + 10000]);

  await page.navigate(`${server.url}/#/harbor/portal`);
  // The answered request moves to its own section, and the cards under it move with it.
  await page.wait(`!!document.querySelector('#portal-answered a[href$="${request}"]') && !!document.querySelector('#portal-confirm a[href$="${purchase}"]')`, 'the purchase');
  await page.click(`#portal-confirm a[href$="${purchase}"]`);
  await page.wait('!!document.querySelector("#purchase-facts")', 'the purchase page');
  await page.click('#action-acknowledge');
  await page.wait('!!document.querySelector("#confirm-due")', 'the day');
  await page.click('#confirm-dialog-send');
  await page.wait('!document.querySelector("#confirm-dialog-send") && !document.querySelector("#action-acknowledge")', 'confirmed');
  await page.click('#action-report-delay');
  await page.wait('!!document.querySelector("#delay-due")', 'the new day');
  await date(page, 'delay-due', day(10));
  await page.text('#delay-why', 'The factory is short of parts');
  await page.click('#delay-dialog-send');
  await see(page, 'Give a day after the promised one');
  await shots(page, 'vendor-delay');
  await date(page, 'delay-due', day(17));
  await page.click('#delay-dialog-send');
  await page.wait('!document.querySelector("#delay-dialog-send") && !!document.querySelector("#purchase-delays")', 'the delay is on the page');
  await see(page, 'The factory is short of parts');
  await shots(page, 'vendor-purchase');
  const task = (await getApi(server.url, buyer, 'work')).body.items.find(i => i.kind === 'work-items' && i.title.startsWith('Supplier delay'));
  assert.ok(task, 'the buyer has a task');
  assert.equal((await getApi(server.url, buyer, `orders/${short}`)).body.record.data.exception, 'supplier delay');
  await signOut(page);

  await harborSignIn(page, server.url, lin, '/#/harbor/work');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(task.title)})`, 'the task in her work');
  assert.deepEqual(problems(page, allowed), []);
}));

test('H40: the supplier in Norwegian, and who has no business here', { timeout: 120000 }, () => withPage(async page => {
  const vendor = await apiLogin(server.url, casey);
  const buyer = await apiLogin(server.url, lin);
  const card = { id: (await placed(buyer, await apiLogin(server.url, taylor))).purchase };
  await harborSignIn(page, server.url, casey, `/#/harbor/purchases/${card.id}`);
  await page.wait('!!document.querySelector("#purchase-facts")', 'the purchase page');
  await page.click('button', 'Norsk');
  await see(page, 'Bekreft innkjøpet');
  await see(page, 'Må bekreftes');
  await page.click('#action-report-delay');
  await see(page, 'Innkjøperen får beskjed med en gang.');
  await page.click('button', 'Avbryt');
  await page.wait('document.activeElement?.id === "action-report-delay"', 'the focus is back');
  await page.navigate(`${server.url}/#/harbor/portal`);
  await see(page, 'Leverandørportal');
  await see(page, 'Innkjøp å bekrefte');
  await shots(page, 'vendor-home-nb');
  // Another supplier's purchase does not exist here, and nobody else reads the supplier's pages.
  const other = (await getApi(server.url, buyer, 'purchases?pageSize=100')).body.items.find(p => p.supplier !== 'harbor-supplier-north' && p.status !== 'draft');
  assert.equal((await getApi(server.url, vendor, `portal-purchase/${other.id}`)).status, 404);
  for (const user of [lin, taylor, users.riley, users.ellis]) {
    const session = await apiLogin(server.url, user);
    assert.equal((await getApi(server.url, session, `portal-purchase/${card.id}`)).status, 403, user.name);
    // Riley cannot even read the purchase, so there is no command to try.
    if (user !== users.riley) assert.equal((await command(server.url, session, 'purchases', card.id, 'report-delay', { due: day(60), reason: 'Not mine' })).status, 403, `${user.name} may not report a delay`);
  }
  assert.deepEqual(problems(page, allowed), []);
}));
