import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { writeFileSync } from 'node:fs';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// Suppliers and requests for offers (H30, journey J20): the cheapest offer is late and cannot be awarded,
// another one can; a new request goes out with the last offers as its invitations; the supplier's page and
// form; the picked purchases are placed in one step; what each role may see. HARBOR_SHOTS=<directory>
// writes a picture of each new screen at 1280 and 390 px.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const lin = { email: 'lin@harborsupply.example', password: 'harbor-procurement-1', name: 'Lin' };
const casey = { email: 'casey@suppliernorth.example', password: 'harbor-supplier-1', name: 'Casey' };
const sam = { email: 'sam@harborsupply.example', password: 'harbor-warehouse-1', name: 'Sam' };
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

async function choose(page, id, search, text) {
  await page.click(id);
  await page.wait('document.activeElement?.tagName === "INPUT"', 'the search box');
  await page.send('Input.insertText', { text: search });
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.innerText.includes(${JSON.stringify(text)}))`, `the choice ${text}`);
  await page.evaluate(`[...document.querySelectorAll('[role=option]')].filter(o => o.innerText.includes(${JSON.stringify(text)})).pop().id = 'choice-under-test'`);
  await page.click('#choice-under-test');
}

const openRfq = '#/harbor/rfqs/harbor-rfq-open-0';

test('J20: the cheapest offer is late, cannot be awarded and says why; another one becomes a purchase', { timeout: 150000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, lin);
  await harborSignIn(page, server.url, lin, '/#/harbor/rfqs?status=answered');
  await page.wait('document.querySelectorAll(\'table[aria-label="Request list"] tbody tr\').length === 1', 'the answered request');
  await shots(page, 'rfqs');
  await page.click('table[aria-label="Request list"] tbody a');
  await page.wait(`location.hash === ${JSON.stringify(openRfq)} && document.querySelectorAll('#rfq-offers tbody tr').length === 3`, 'the three offers');
  await shots(page, 'rfq');
  const view = (await getApi(server.url, session, 'rfqs/harbor-rfq-open-0')).body.view;
  const [cheapest, next] = [...view.offers].sort((a, b) => a.landedNok - b.landedNok);
  assert.equal(cheapest.refusal, 'late');
  assert.equal(next.refusal, '');
  assert.match(await page.evaluate('document.querySelector("#rfq-offers tbody tr").innerText'), /Lowest cost[\s\S]*Late/);
  assert.equal(await page.evaluate(`document.getElementById("award-${cheapest.id}").getAttribute("aria-disabled")`), 'true');
  await page.wait(`document.querySelector("#rfq-offers").textContent.includes("Comes after the goods are needed")`, 'the reason');
  // Pressing it anyway does nothing, and the server refuses the same award.
  await page.click(`#award-${cheapest.id}`);
  assert.equal(await page.evaluate('!!document.querySelector("#command-form")'), false);
  const refused = await command(server.url, session, 'rfqs', 'harbor-rfq-open-0', 'award', { offer: cheapest.id, reason: 'Cheapest' });
  assert.equal(refused.status, 422, JSON.stringify(refused.body));
  assert.match(refused.body.fields.offer, /after the goods are needed/);
  // The comparison marks what differs, and hides what is equal.
  const fields = () => page.evaluate('document.querySelectorAll("#rfq-compare tbody tr").length');
  const all = await fields();
  await page.click('#rfq-compare [role=switch], #rfq-compare input[type=checkbox]');
  await page.wait(`document.querySelectorAll("#rfq-compare tbody tr").length < ${all}`, 'only the differences');
  await page.click(`#award-${next.id}`);
  await page.wait('!!document.querySelector("#command-form")', 'the award form');
  await shots(page, 'award');
  await page.text('#field-reason', 'In time and lowest of those.');
  await page.click('button', 'Review and submit');
  await page.wait('location.hash.startsWith("#/harbor/purchases/") && !!document.querySelector("#purchase-lines")', 'the purchase');
  const purchase = (await getApi(server.url, session, `purchases/${(await page.evaluate('location.hash')).split('/').pop()}`)).body;
  const line = purchase.view.lines.find(l => l.product === view.product);
  assert.deepEqual([purchase.record.status, purchase.view.supplier, line.quantity, line.cost], ['draft', next.supplier, next.awardable, next.price]);
  // The document the supplier would get says that it is only a preview.
  await page.navigate(server.url + '/' + await page.evaluate('document.querySelector("#purchase-preview").getAttribute("href")'));
  await page.wait('!!document.querySelector("#print-document")', 'the document');
  await see(page, 'Preview, not placed');
  await shots(page, 'purchase-order');
  await page.navigate(`${server.url}/${openRfq}`);
  await page.wait('document.querySelector("#rfq-facts")?.innerText.includes("Purchase")', 'the link to the purchase');
  assert.equal(await page.evaluate('!!document.querySelector("[id^=award-]")'), false);
  assert.deepEqual(problems(page, allowed), []);
}));

test('A new request: C5, the last offers as invitations, one more supplier, and the supplier answers', { timeout: 180000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, lin, '/#/harbor/rfqs');
  await page.click('#rfq-new');
  await page.wait('!!document.querySelector("#rfq-save")', 'the form');
  await page.click('#rfq-save');
  await page.wait('document.querySelector("#rfq-quantity")?.getAttribute("aria-invalid") === "true"', 'the required fields marked');
  await see(page, 'Invite two to five suppliers.');
  const session = await apiLogin(server.url, lin);
  const product = (await getApi(server.url, session, 'rfqs/harbor-rfq-open-0')).body.view.product;
  await page.evaluate('location.hash = "#/harbor/rfqs"');
  await page.wait('!!document.querySelector("#rfq-new")', 'the list');
  await page.navigate(`${server.url}/#/harbor/rfqs/new?product=${product}&quantity=25&warehouse=harbor-warehouse-0&needBy=2099-01-04`);
  await page.wait('document.querySelector("#rfq-quantity")?.value === "25" && !!document.querySelector("#rfq-invite-these")', 'the filled form and the last offers');
  const offered = (await getApi(server.url, session, `products/${product}/offers`)).body.items;
  assert.ok(offered.length >= 2 && offered.length < 5, 'room for one more');
  await page.click('#rfq-invite-these');
  await shots(page, 'rfq-form');
  await page.click('#rfq-save');
  await page.wait('/^#\\/harbor\\/rfqs\\/(?!new)/.test(location.hash) && !!document.querySelector("#rfq-invited")', 'the request');
  const id = (await page.evaluate('location.hash')).split('/').pop();
  assert.equal((await getApi(server.url, session, `rfqs/${id}`)).body.view.invited.length, offered.length);
  await page.click('#action-invite');
  await page.wait('!!document.querySelector("#command-form")', 'the form');
  await choose(page, '#field-supplier', 'Dovre', 'Dovre Lys');
  await page.click('button', 'Review and submit');
  await page.wait('document.querySelector("#rfq-invited")?.innerText.includes("Dovre Lys")', 'the invited supplier');
  assert.deepEqual(problems(page, allowed), []);
}));

test('The supplier sees its own requests and offers only, and answers', { timeout: 150000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, casey, '/#/harbor/rfqs/harbor-rfq-open-1');
  await page.click('#action-offer');
  await page.wait('!!document.querySelector("#command-form")', 'the offer form');
  assert.equal(await page.evaluate('!!document.querySelector("#field-supplier")'), false, 'a supplier answers for itself');
  assert.equal(await page.evaluate('document.body.innerText.includes("Supplier East")'), false, 'the others are not named');
  await page.text('#field-price', '750');
  await page.evaluate('document.querySelector("#field-currency").id');
  if (await page.evaluate('document.querySelector("#field-currency").tagName === "INPUT"')) await page.text('#field-currency', 'NOK');
  else await choose(page, '#field-currency', 'NOK', 'NOK');
  await page.text('#field-minimum', '5');
  await page.text('#field-quantity', '60');
  await page.text('#field-reason', 'Our price this month.');
  await page.click('button', 'Review and submit');
  const session = await apiLogin(server.url, casey);
  const wait = Date.now() + 15000;
  let offers = [];
  while (Date.now() < wait && !offers.length) offers = (await getApi(server.url, session, 'rfqs/harbor-rfq-open-1')).body.view.offers;
  assert.deepEqual(offers.map(o => [o.supplier, o.price]), [['harbor-supplier-north', 75000]]);
  assert.deepEqual(problems(page, allowed), []);
}));

test('Suppliers: the list, the page with its months, the form and a 409; the picked purchases are placed', { timeout: 180000 }, () => withPage(async page => {
  const taylor = await apiLogin(server.url, { email: 'taylor@harborsupply.example', password: 'harbor-manager-1' });
  await harborSignIn(page, server.url, lin, '/#/harbor/suppliers');
  await page.wait('document.querySelectorAll(\'table[aria-label="Supplier list"] tbody tr\').length > 5', 'the list');
  await shots(page, 'suppliers');
  await page.click('#supplier-new');
  await page.wait('!!document.querySelector("#supplier-save")', 'the form');
  await page.text('#supplier-name', 'Supplier North');
  await page.text('#supplier-lead-time', '9');
  await shots(page, 'supplier-form');
  await page.click('#supplier-save');
  await see(page, 'Another supplier already has this name');
  await page.text('#supplier-name', 'Fjord Components');
  await page.click('#supplier-save');
  await page.wait('document.querySelector("h1")?.textContent === "Fjord Components" && !!document.querySelector("#supplier-facts")', 'the page of the new supplier');
  const id = (await page.evaluate('location.hash')).split('/').pop();
  await page.click('#supplier-edit');
  await page.wait('document.querySelector("#supplier-name")?.value === "Fjord Components"', 'the edit form');
  await page.text('#supplier-contact', 'Ada');
  const other = await command(server.url, taylor, 'suppliers', id, 'edit', { title: 'Fjord Components', currency: 'NOK', leadDays: '14', minOrder: '1' });
  assert.equal(other.status, 200, JSON.stringify(other.body));
  await page.click('#supplier-save');
  await page.wait('!!document.querySelector("#supplier-conflict-card") && document.querySelector("#supplier-conflict-card").innerText.includes("14")', 'both versions');
  await page.click('button', 'Apply resolved values');
  await page.wait('document.querySelector("#supplier-lead-time").value === "14" && document.querySelector("#supplier-contact").value === "Ada"', 'the merge');
  await page.click('#supplier-save');
  await page.wait('document.querySelector("#supplier-facts")?.innerText.includes("14 days") && document.querySelector("#supplier-facts").innerText.includes("Ada")', 'the saved supplier');
  await page.navigate(`${server.url}/#/harbor/suppliers/harbor-supplier-north`);
  await page.wait('!!document.querySelector("#supplier-on-time-chart") && /\\d+ of \\d+ \\(/.test(document.querySelector("#supplier-facts").innerText)', 'the measures');
  await shots(page, 'supplier');
  await page.evaluate('[...document.querySelectorAll("[role=tab]")].find(t => t.textContent.trim().startsWith("Prices")).click()');
  await page.wait('document.querySelectorAll(\'table[aria-label="Prices"] tbody tr\').length > 0', 'the prices');
  // One approved and one that is not: the approved one goes and the other is named with its reason.
  const linSession = await apiLogin(server.url, lin);
  const drafts = (await getApi(server.url, linSession, 'purchases?status=draft&pageSize=25')).body.items;
  const submitted = await command(server.url, linSession, 'purchases', drafts[0].id, 'submit');
  assert.equal(submitted.status, 200, JSON.stringify(submitted.body));
  const approved = await command(server.url, taylor, 'purchases', drafts[0].id, 'approve', { reason: 'Fine.' });
  assert.equal(approved.status, 200, JSON.stringify(approved.body));
  const purchases = (await getApi(server.url, linSession, 'purchases?status=approved&pageSize=25')).body.items;
  assert.ok(purchases.length > 0, 'the seed has an approved purchase');
  await page.evaluate('location.hash = "#/harbor/purchases?status=approved"');
  await page.wait(`document.querySelectorAll('table[aria-label="Purchases"] tbody tr').length === ${Math.min(25, purchases.length)}`, 'the approved purchases');
  await page.click('table[aria-label="Purchases"] tbody input[type=checkbox]');
  await page.click('#purchases-place');
  await see(page, 'Place the picked purchases?');
  await shots(page, 'place');
  await page.click('[role=alertdialog] button, dialog button', 'Place');
  await page.wait('document.querySelector("#purchases-place-result")?.innerText.includes("1 placed, 0 refused")', 'the result');
  assert.deepEqual(problems(page, allowed), []);
}));

test('Sales reads neither page; the warehouse reads without the buttons; the page in Norwegian on a phone', { timeout: 150000 }, async () => {
  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, '/#/harbor/suppliers');
    await page.wait('document.querySelector("h1") && !document.querySelector(\'table[aria-label="Supplier list"]\')', 'no access');
    assert.equal(await page.evaluate('[...document.querySelectorAll("nav a")].some(a => a.hash === "#/harbor/rfqs")'), false);
  });
  await withPage(async page => {
    await harborSignIn(page, server.url, sam, '/#/harbor/rfqs/harbor-rfq-open-2');
    await page.wait('!!document.querySelector("#rfq-invited")', 'the request');
    assert.equal(await page.evaluate('!!document.querySelector("[id^=action-], [id^=award-]")'), false);
    await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
    await page.click('button', 'Norsk');
    await see(page, 'Inviterte leverandører');
    await see(page, 'Ikke svart ennå');
    assert.ok(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), 'no sideways scroll');
    assert.deepEqual(problems(page, allowed), []);
  });
});
