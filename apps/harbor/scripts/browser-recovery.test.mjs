import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { writeFileSync } from 'node:fs';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, signOut, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// The recovery plan (H41, journey J27): Morgan compares the ways out for the Beacon order, rejects the two
// wrong suggestions, proposes a later day, two people approve it and Riley accepts it in the portal.
// HARBOR_SHOTS=<directory> writes a picture of the screens at 1280 and 390 px.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const sam = { email: 'sam@harborsupply.example', password: 'harbor-warehouse-1', name: 'Sam' };
const lin = { email: 'lin@harborsupply.example', password: 'harbor-procurement-1', name: 'Lin' };
const taylor = { email: 'taylor@harborsupply.example', password: 'harbor-manager-1', name: 'Taylor' };
const day = days => new Date(Date.now() + days * 86400000).toISOString().slice(0, 10);
const allowed = /status of (401|403|409|422)/;

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

async function shots(page, name) {
  if (!process.env.HARBOR_SHOTS) return;
  for (const [width, height] of [[1280, 2000], [390, 3200]]) {
    await page.send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 500 });
    await new Promise(done => setTimeout(done, 500));
    const { data } = await page.send('Page.captureScreenshot', { format: 'png' });
    writeFileSync(`${process.env.HARBOR_SHOTS}/${name}-${width}.png`, Buffer.from(data, 'base64'));
  }
  await page.send('Emulation.clearDeviceMetricsOverride');
}

const act = async (user, kind, id, action, fields = {}) => {
  const { status, body } = await command(server.url, await apiLogin(server.url, user), kind, id, action, fields);
  assert.ok(status < 300, `${action}: ${JSON.stringify(body)}`);
  return body.record;
};

// The Beacon order of the seed: twelve sites, 80 units reserved, 40 missing.
let beacon;
async function beaconOrder() {
  if (beacon) return beacon;
  await act(users.morgan, 'customers', 'harbor-customer-beacon', 'edit-site', { site: 'site-12', contact: 'Ada, facilities', access: 'Weekdays 09:00–16:00' });
  const offer = await act(users.morgan, 'requests', 'harbor-request-beacon', 'quote', { discount: '500' });
  await act(users.morgan, 'quotations', offer, 'submit');
  await act(users.noor, 'quotations', offer, 'approve', { reason: 'Checked' });
  await act(users.morgan, 'quotations', offer, 'send');
  await act(users.riley, 'quotations', offer, 'accept', { reason: 'Accepted' });
  beacon = (await getApi(server.url, await apiLogin(server.url, users.morgan), `orders?parent=${offer}`)).body.items[0].id;
  // The forty units are bought, and come a month late; another supplier can deliver them too.
  const bought = await act(lin, 'orders', beacon, 'purchase', { supplier: 'harbor-supplier-north', quantity: '40', cost: '140000', due: day(45) });
  await act(lin, 'purchases', bought, 'submit');
  await act(taylor, 'purchases', bought, 'approve', { reason: 'Needed for the order' });
  await act(lin, 'purchases', bought, 'place');
  const asked = await act(lin, 'rfqs', '', 'create', { product: 'harbor-product-dock', quantity: '40', needBy: day(20), due: day(0), warehouse: 'harbor-warehouse-0', suppliers: 'harbor-supplier-north,harbor-supplier-east' });
  await act(lin, 'rfqs', asked, 'offer', { supplier: 'harbor-supplier-east', price: '150000', shipping: '20000', currency: 'NOK', minimum: '5', quantity: '40', due: day(18), reason: 'Written offer' });
  return beacon;
}

const ready = 'document.querySelectorAll("#recovery-options thead th").length >= 3 && !document.querySelector("main [aria-busy=true]")';

test('J27: Morgan rejects the wrong suggestions, proposes a later day, two people approve and Riley accepts', { timeout: 240000 }, () => withPage(async page => {
  const id = await beaconOrder();
  const morgan = await apiLogin(server.url, users.morgan);
  const plan = async () => (await getApi(server.url, morgan, `orders/${id}/recovery`)).body;
  await harborSignIn(page, server.url, users.morgan, `/#/harbor/orders/${id}`);
  await page.wait('!!document.querySelector("#order-recovery")', 'the link on the order');
  await page.click('#order-recovery');
  await page.wait(ready, 'the options');
  await see(page, 'Rule-based proposals, no model is called');
  await see(page, 'No other warehouse has enough free units');
  await shots(page, 'recovery');

  // A yes to a wrong suggestion is refused by the server; a no with a reason is kept.
  const choose = async (index, label) => {
    await page.evaluate(`[...document.querySelectorAll('main input[type=radio]')].filter(r => r.closest('label')?.innerText.trim() === ${JSON.stringify(label)} || document.querySelector('label[for="' + r.id + '"]')?.innerText.trim() === ${JSON.stringify(label)})[${index}].click()`);
  };
  const labels = await page.evaluate(`[...new Set([...document.querySelectorAll('main input[type=radio]')].map(r => (r.closest('label') || document.querySelector('label[for="' + r.id + '"]'))?.innerText.trim()))]`);
  const [yes, no] = [labels.find(l => /approve/i.test(l)), labels.find(l => /reject/i.test(l))];
  assert.ok(yes && no, labels.join(', '));
  const button = `[...document.querySelectorAll('main button')].find(b => /^Save/.test(b.innerText.trim()))`;
  const save = async () => { await page.wait(`${button}?.disabled === false`, 'the save button'); await page.evaluate(`${button}.click()`); };
  await choose(0, yes);
  await save();
  await see(page, 'Discontinued products cannot be delivered');
  assert.equal((await plan()).suggestions.length, 2, 'nothing was stored');
  await choose(0, no);
  await choose(1, no);
  const notes = await page.evaluate(`[...document.querySelectorAll('main textarea')].map(t => t.id)`);
  assert.equal(notes.length, 2);
  for (const note of notes) await page.text(`[id="${note}"]`, 'It cannot be delivered');
  await save();
  await see(page, 'No suggestions are left to check.');
  assert.equal((await plan()).suggestions.length, 0);

  // A later day goes to two approvals.
  await page.click('#propose-wait');
  await page.wait('!!document.querySelector("#change-due")', 'the form');
  await page.text('#change-reason', '');
  await page.click('#change-dialog-send');
  await see(page, 'Reason for the customer: Required');
  await page.text('#change-reason', 'The goods are late');
  await shots(page, 'recovery-change');
  await page.click('#change-dialog-send');
  await see(page, 'Waits for the commercial review');
  const { change, line } = await plan();
  assert.ok(change && line);
  await act(users.noor, 'order-changes', change, 'commercial-review', { reason: 'No extra cost' });
  await act(users.alex, 'order-changes', change, 'planning-review', { reason: 'The day holds' });
  await page.navigate('about:blank');
  await page.navigate(`${server.url}/#/harbor/orders/${id}/recovery`);
  await see(page, 'Waits for the customer');
  await see(page, 'Noor');
  await shots(page, 'recovery-approval');
  await signOut(page);

  await harborSignIn(page, server.url, users.riley, `/#/harbor/order-changes/${change}`);
  await page.wait('!!document.querySelector("#action-accept") || [...document.querySelectorAll("button")].some(b => b.innerText.trim() === "Accept revised delivery")', 'the change in the portal');
  await page.click('button', 'Accept revised delivery');
  await page.wait('!!document.querySelector("form textarea")', 'the reason');
  await page.text('form textarea', 'That is fine');
  await page.evaluate('document.querySelector("form textarea").closest("form").querySelector("button[type=submit]")?.click() ?? document.querySelector("form textarea").closest("form").requestSubmit()');
  for (let i = 0; i < 60 && (await plan()).changeStatus !== 'accepted'; i++) await new Promise(done => setTimeout(done, 250));
  assert.equal((await plan()).changeStatus, 'accepted');
  const order = (await getApi(server.url, morgan, `orders/${id}`)).body.record;
  assert.ok(order.data.lines.some(l => l.id === line && l.revisedDue), 'the line has the new day');
  assert.deepEqual(problems(page, allowed), []);
}));

test('H41: the warehouse reads the plan without margin and buttons, in Norwegian on a phone; a customer has no such page', { timeout: 120000 }, () => withPage(async page => {
  const id = await beaconOrder();
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
  await harborSignIn(page, server.url, sam, `/#/harbor/orders/${id}/recovery`);
  await page.wait(ready, 'the options');
  await page.click('button', 'Norsk');
  await see(page, 'Regelbaserte forslag, ingen modell blir brukt');
  await see(page, 'Vises ikke for din rolle');
  assert.equal(await page.evaluate('document.querySelectorAll("[id^=propose-], main input[type=radio]").length'), 0);
  assert.ok(await page.evaluate('document.documentElement.scrollWidth <= innerWidth + 1'), 'no sideways scroll');
  await shots(page, 'recovery-nb');
  const customer = await apiLogin(server.url, users.riley);
  assert.ok([403, 404].includes((await getApi(server.url, customer, `orders/${id}/recovery`)).status));
  assert.deepEqual(problems(page, allowed), []);
}));
