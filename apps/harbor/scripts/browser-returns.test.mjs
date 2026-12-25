import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { writeFileSync } from 'node:fs';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, signOut, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// Returns, credit notes and incidents (H31, journey J21): Riley sends goods back, Jamie authorises and
// inspects them, Sam receives them, Priya credits the invoice; an incident holds a batch and lists what
// it touches. HARBOR_SHOTS=<directory> writes a picture of each new screen at 1280 and 390 px.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const jamie = { email: 'jamie@harborsupply.example', password: 'harbor-quality-1', name: 'Jamie' };
const sam = { email: 'sam@harborsupply.example', password: 'harbor-warehouse-1', name: 'Sam' };
const priya = { email: 'priya@harborsupply.example', password: 'harbor-finance-1', name: 'Priya' };
const allowed = /status of (401|409|422)/;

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

// Opens a select by its label, and picks the option with the text; `search` types into its search box.
async function choose(page, label, text, search) {
  const id = await page.evaluate(`[...document.querySelectorAll('label')].find(l => l.innerText.includes(${JSON.stringify(label)}))?.htmlFor`);
  assert.ok(id, `a control labelled ${label}`);
  await page.click(`#${CSS_escape(id)}`);
  if (search) await page.send('Input.insertText', { text: search });
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.innerText.includes(${JSON.stringify(text)}))`, `the choice ${text}`);
  await page.evaluate(`[...document.querySelectorAll('[role=option]')].filter(o => o.innerText.includes(${JSON.stringify(text)})).pop().id = 'choice-under-test'`);
  await page.click('#choice-under-test');
}
const CSS_escape = id => id.replace(/([^a-zA-Z0-9_-])/g, '\\$1');

// Types into the nth control with this label.
async function fill(page, label, value, nth = 0) {
  const id = await page.evaluate(`[...document.querySelectorAll('label')].filter(l => l.innerText.includes(${JSON.stringify(label)}))[${nth}]?.htmlFor`);
  assert.ok(id, `a control labelled ${label}`);
  await page.text(`#${CSS_escape(id)}`, value);
}

async function act(page, action, fields) {
  await page.click(`#action-${action}`);
  await page.wait('!!document.querySelector("#command-form")', `the form of ${action}`);
  for (const [key, value] of Object.entries(fields)) await page.text(`#field-${key}`, value);
  await page.click('button', 'Review and submit');
}

const ok = async (reply, what) => { const r = await reply; assert.ok(r.status < 300, `${what}: ${r.status} ${JSON.stringify(r.body)}`); return r.body; };

// Beacon's order for twelve locations, all of it delivered: forty units had to be bought first.
async function delivered() {
  const login = async (email, password) => apiLogin(server.url, { email: `${email}@harborsupply.example`, password });
  const [morgan, noor, warehouse, alex, finance, riley] = [await login('morgan', 'harbor-sales-1'), await login('noor', 'harbor-commercial-1'), await login('sam', 'harbor-warehouse-1'), await login('alex', 'harbor-planner-1'), await login('priya', 'harbor-finance-1'), await apiLogin(server.url, users.riley)];
  const run = (session, kind, id, action, fields) => ok(command(server.url, session, kind, id, action, fields), action);
  const reason = 'Counted and signed for.';
  await run(morgan, 'customers', 'harbor-customer-beacon', 'edit-site', { site: 'site-12', contact: 'Ada, facilities', access: 'Weekdays 09:00-16:00' });
  const quote = (await run(morgan, 'requests', 'harbor-request-beacon', 'quote', { discount: '500' })).record;
  await run(morgan, 'quotations', quote, 'submit');
  await run(noor, 'quotations', quote, 'approve', { reason });
  await run(morgan, 'quotations', quote, 'send');
  const order = (await run(riley, 'quotations', quote, 'accept', { reason })).record;
  await run(warehouse, 'orders', order, 'reserve');
  const buyer = await login('lin', 'harbor-procurement-1');
  const manager = await login('taylor', 'harbor-manager-1');
  const { view } = (await getApi(server.url, alex, `orders/${order}`)).body;
  const due = view.lines[0].due;
  if (view.short > 0) {
    const purchase = (await run(buyer, 'orders', order, 'purchase', { supplier: 'harbor-supplier-north', quantity: String(view.short), cost: '140000', due })).record;
    await run(buyer, 'purchases', purchase, 'submit');
    await run(manager, 'purchases', purchase, 'approve', { reason });
    await run(buyer, 'purchases', purchase, 'place');
    await run(warehouse, 'purchases', purchase, 'receive', { quantity: String(view.short), warehouse: 'harbor-warehouse-0', reason });
    await run(warehouse, 'orders', order, 'reserve');
  }
  for (const line of view.lines) {
    const shipment = (await run(alex, 'orders', order, 'shipment', { line: line.id, quantity: String(line.quantity), due })).record;
    for (const step of ['pack', 'dispatch', 'deliver']) await run(warehouse, 'shipments', shipment, step, { reason });
  }
  return { order, finance };
}

test('J21: a return from the request to the credit note', { timeout: 300000 }, () => withPage(async page => {
  const { order, finance } = await delivered();

  // Riley starts from the order in the portal and asks for all ten back.
  await harborSignIn(page, server.url, users.riley, `/#/harbor/portal/orders/${order}`);
  await page.click('#order-return');
  await page.wait('location.hash.startsWith("#/harbor/returns/new?order=")', 'the form');
  await page.wait('/Beacon|ORD-/.test(document.querySelector("form").innerText)', 'the order is chosen');
  await shots(page, 'return-order');
  await page.click('#return-next');
  await see(page, 'Delivered 10');
  await page.click('#return-next');
  await see(page, 'Enter a quantity on at least one line');

  await fill(page, 'Send back', '11');
  await choose(page, 'Reason', 'Damaged');
  await page.click('#return-next');
  await see(page, 'At most 10');
  await fill(page, 'Send back', '10');
  await fill(page, 'Anything we should know', 'The cartons were wet.');
  await shots(page, 'return-goods');
  await page.click('#return-next');
  await see(page, '10 · Damaged');
  await shots(page, 'return-review');
  await page.click('#return-next');
  await page.wait('/^#\\/harbor\\/returns\\/(?!new)/.test(location.hash) && !!document.querySelector("#return-lines")', 'the return');
  const id = (await page.evaluate('location.hash')).split('/').pop();
  await see(page, 'The cartons were wet.');
  assert.equal(await page.evaluate('document.querySelectorAll("[id^=action-]").length'), 0, 'a customer decides nothing');
  assert.equal(await page.evaluate('!!document.querySelector("#return-lines a")'), false, 'and has no link into the catalogue');

  // Jamie finds it in the list by its state, and authorises it.
  await signOut(page);
  await harborSignIn(page, server.url, jamie, '/#/harbor/returns?status=requested');
  await page.wait('[...document.querySelectorAll(\'table[aria-label="Return list"] tbody tr\')].some(r => r.innerText.includes("Beacon"))', 'the request');
  await shots(page, 'returns');
  await page.navigate(`${server.url}/#/harbor/returns/${id}`);
  await page.wait('!!document.querySelector("#action-authorize")', 'the actions');
  await act(page, 'authorize', { reason: 'The photos show the damage.' });
  await page.wait('document.querySelector("[aria-current=step]")?.innerText.includes("Authorised")', 'authorised');

  // Sam receives the goods, and may not inspect them.
  const warehouse = await apiLogin(server.url, sam);
  await ok(command(server.url, warehouse, 'returns', id, 'receive', { warehouse: 'harbor-warehouse-0', reason: 'Counted at the dock.' }), 'receive');
  assert.equal((await command(server.url, warehouse, 'returns', id, 'set-dispositions', { lines: '[]', reason: 'x' })).status, 403);

  // The inspection: ten units must go somewhere; eight to stock and two scrapped.
  await page.navigate(`${server.url}/#/harbor/returns`);
  await page.navigate(`${server.url}/#/harbor/returns/${id}`);
  await page.click('#action-set-dispositions');
  await page.wait('!!document.querySelector("#return-inspect")', 'the inspection');
  await fill(page, 'Restock', '8');
  await fill(page, 'What the inspection showed', 'Two are cracked.');
  await page.click('#inspect-save');
  await see(page, 'Restock and scrap must add up to 10');
  await fill(page, 'Scrap', '2');
  await shots(page, 'return-inspect');
  await page.click('#inspect-save');
  await page.wait('!document.querySelector("#return-inspect") && document.body.innerText.includes("8 to stock, 2 scrapped, 10 credited")', 'the decision');
  await page.wait('document.activeElement?.id === "return-decided"', 'harbor-r-6: the focus on the word that it is saved');
  await shots(page, 'return');

  // Priya makes the invoice and credits it: never more than it is for, on the field itself.
  const invoice = (await ok(command(server.url, finance, 'orders', order, 'invoice', {}), 'invoice')).record;
  const before = (await getApi(server.url, finance, `invoices/${invoice}`)).body.view;
  await signOut(page);
  await harborSignIn(page, server.url, priya, `/#/harbor/invoices/${invoice}`);
  await page.wait('!!document.querySelector("#action-credit")', 'the action');
  await act(page, 'credit', { credit: String(before.gross / 100 + 1000), reason: 'Too much' });
  await page.wait('document.querySelector("#field-credit")?.getAttribute("aria-invalid") === "true"', 'the problem on the amount');
  await shots(page, 'invoice-credit');
  await page.click('button', 'Cancel editing');

  await page.navigate(`${server.url}/#/harbor/returns/${id}`);
  await page.wait('!!document.querySelector("#action-credit")', 'the credit of the return');
  await act(page, 'credit', { reason: 'Damaged goods came back.' });
  await page.wait('/CRN|CN-|Credit note/.test(document.querySelector("#return-facts")?.innerText || "")', 'the credit note');
  const after = (await getApi(server.url, finance, `returns/${id}`)).body.view;
  assert.ok(after.credit.amount > 0);
  const credited = (await getApi(server.url, finance, `invoices/${invoice}`)).body.view;
  if (after.credit.status === 'posted') assert.ok(credited.credited > 0 && credited.open < before.open);
  await page.navigate(`${server.url}/#/harbor/invoices/${invoice}`);
  await page.wait(`!!document.querySelector("#invoice-print") && ${after.credit.status === 'posted' ? 'document.querySelector("#invoice-settlements").innerText.includes("Damaged goods")' : 'document.body.innerText.includes("Credit note waits for approval")'}`, 'the credit on the invoice');
  await shots(page, 'invoice');
  await page.navigate(`${server.url}/#/print/credit-note/${after.credit.id}`.replace('#/print', '#/harbor/print'));
  await page.wait('document.querySelector("#print-document")?.innerText.includes("Damaged goods")', 'the printed credit note');
  await shots(page, 'print-credit');
  await page.navigate(`${server.url}/#/harbor/print/invoice/${invoice}`);
  await page.wait('/Pay by|Betales innen/.test(document.querySelector("#print-document")?.innerText || "")', 'the printed invoice');
  await shots(page, 'print-invoice');
  assert.deepEqual(problems(page, allowed), []);
}));

test('An incident holds a batch, names what it touches, and is resolved after the release', { timeout: 150000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, jamie, '/#/harbor/incidents');
  await page.wait('document.querySelectorAll(\'table[aria-label="Incident list"] tbody tr\').length > 3', 'the incidents');
  const links = await page.evaluate('[...document.querySelectorAll("nav a")].map(a => a.innerText.trim())');
  for (const name of ['Returns', 'Incidents']) assert.ok(links.some(l => l.startsWith(name)), `${name} in the navigation: ${links}`);

  await page.click('label', 'High');
  await page.wait('location.hash.includes("severity=high")', 'the filter in the address');
  await shots(page, 'incidents');
  await page.navigate(`${server.url}/#/harbor/incidents/harbor-incident-demo`);
  await page.wait('!!document.querySelector("#action-hold-batch")', 'the actions');
  await see(page, 'This incident holds no goods');
  const session = await apiLogin(server.url, jamie);
  const stock = (await getApi(server.url, session, 'stock?status=available&pageSize=100')).body.items;
  let batch = stock[0];
  for (const item of stock.slice(0, 40)) if (item.reserved > 0) { batch = item; break; }
  await ok(command(server.url, session, 'incidents', 'harbor-incident-demo', 'hold-batch', { batch: batch.id, reason: 'Wet cartons.' }), 'hold');
  await page.navigate(`${server.url}/#/harbor/incidents`);
  await page.navigate(`${server.url}/#/harbor/incidents/harbor-incident-demo`);
  await page.wait(`!!document.querySelector("#release-${batch.id}")`, 'the held batch');
  await shots(page, 'incident');
  assert.equal((await command(server.url, session, 'incidents', 'harbor-incident-demo', 'resolve', { reason: 'Done' })).status, 409);
  await page.click(`#release-${batch.id}`);
  await page.wait('!!document.querySelector("#command-form")', 'the release form');
  await shots(page, 'incident-release');
  await page.text('#field-reason', 'Dry and whole.');
  await page.click('button', 'Review and submit');
  await page.wait('document.querySelector("#incident-batches")?.innerText.includes("Released")', 'released');
  await act(page, 'resolve', { reason: 'The carrier changed the wrapping.' });
  await see(page, 'The carrier changed the wrapping.');
  assert.deepEqual(problems(page, allowed), []);
}));

test('In Norwegian, and what each role may see', { timeout: 150000 }, () => withPage(async page => {
  const lin = await apiLogin(server.url, { email: 'lin@harborsupply.example', password: 'harbor-procurement-1' });
  assert.equal((await getApi(server.url, lin, 'returns')).status, 403);
  const riley = await apiLogin(server.url, users.riley);
  assert.equal((await getApi(server.url, riley, 'returns/harbor-return-001')).status, 404);
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/returns');
  await page.wait('!!document.querySelector("#returns-search")', 'the list');
  assert.equal(await page.evaluate('!!document.querySelector("#return-new")'), false, 'sales does not ask for returns');
  await page.navigate(`${server.url}/#/harbor/returns/new`);
  await see(page, 'access');
  await page.navigate(`${server.url}/#/harbor/returns/harbor-return-001`);
  await page.wait('!!document.querySelector("#return-lines")', 'the return');
  await page.click('button', 'Norsk');
  await see(page, 'Avgjørelse');
  await see(page, 'Skadet');
  await shots(page, 'return-nb');
  assert.deepEqual(problems(page, allowed), []);
}));
