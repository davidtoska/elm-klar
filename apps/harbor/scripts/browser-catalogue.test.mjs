import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// The catalogue (H28): the tree narrows the list and the address keeps the category, C5 on the
// product form, a 409 with the merge, and a discontinued product refused on a quotation's line.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const lin = { email: 'lin@harborsupply.example', password: 'harbor-procurement-1', name: 'Lin' };
const rows = 'document.querySelectorAll(\'table[aria-label="Products"] tbody tr\')';
const allowed = /status of (401|409|422)/;

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

const total = page => page.evaluate('Number((document.body.innerText.match(/of (\\d+)\\s*\\n/) || [])[1])');

// Opens a choice, searches in its box and presses the only hit that says `text`.
async function choose(page, id, search, text, role = 'option') {
  await page.click(id);
  await page.wait('document.activeElement?.tagName === "INPUT"', 'the search box');
  await page.send('Input.insertText', { text: search });
  await page.wait(`[...document.querySelectorAll('[role=${role}]')].some(o => o.innerText.includes(${JSON.stringify(text)}))`, `the choice ${text}`);
  await page.evaluate(`[...document.querySelectorAll('[role=${role}]')].filter(o => o.innerText.includes(${JSON.stringify(text)})).pop().id = 'choice-under-test'`);
  await page.click('#choice-under-test');
}

test('Catalogue: a category narrows the list to its count, and the address opens it again', { timeout: 120000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, users.morgan);
  const categories = (await getApi(server.url, session, 'categories')).body;
  const screens = categories.items.find(c => c.nameEn === 'Screens');
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/products');
  await page.wait(`${rows}.length > 5 && document.querySelectorAll("[role=treeitem]").length === 10`, 'the list and the closed tree');
  assert.equal(await total(page), categories.total);
  await page.evaluate('[...document.querySelectorAll("[role=treeitem]")].find(n => n.innerText.startsWith("Screens")).id = "node-under-test"');
  await page.click('#node-under-test');
  await page.wait(`location.hash.includes("branch=${screens.id}") && document.body.innerText.includes("of ${screens.count}\\n")`, 'the branch in the address and its count');
  assert.equal((await getApi(server.url, session, `products?branch=${screens.id}`)).body.total, screens.count);
  // A deep link to a leaf opens the branches above it, and the state filter is added to the category.
  const leaf = categories.items.find(c => c.nameEn === 'USB-C docks');
  await page.evaluate(`location.hash = "#/harbor/products?branch=${leaf.id}"`);
  await page.wait('[...document.querySelectorAll("[role=treeitem][aria-selected=true]")].some(n => n.innerText.startsWith("USB-C docks"))', 'the leaf open and selected');
  await page.wait(`document.body.innerText.includes("of ${leaf.count}\\n")`, 'the count of the leaf');
  await page.evaluate("[...document.querySelectorAll('[name=products-state]')].find(i => (i.labels?.[0] || i.closest('label')).textContent.trim() === 'Discontinued').click()");
  await page.wait(`location.hash.includes("status=discontinued") && location.hash.includes("branch=${leaf.id}")`, 'both filters in the address');
  await page.wait(`[...${rows}].every(r => r.innerText.includes("Discontinued"))`, 'only discontinued rows');
  // Sales reads the catalogue and may not change it.
  assert.equal(await page.evaluate('!!document.querySelector("#product-new")'), false);
  // The administrator keeps the plain list; the catalogue's counts are for people who sell and buy.
  assert.equal((await getApi(server.url, await apiLogin(server.url, users.drew), 'categories')).status, 403);
  assert.deepEqual(problems(page, allowed), []);
}));

test('C5 on the product form: the empty form, a taken SKU, a new product, and one more after it', { timeout: 180000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, lin);
  await harborSignIn(page, server.url, lin, '/#/harbor/products');
  await page.click('#product-new');
  await page.wait('location.hash === "#/harbor/products/new" && !!document.querySelector("#product-save")', 'the product form');
  await page.click('#product-save');
  await page.wait('document.querySelector("#product-name")?.getAttribute("aria-invalid") === "true" && document.querySelector("#product-price")?.getAttribute("aria-invalid") === "true"', 'the required fields marked');
  const fillIn = async (name, sku) => {
    await page.text('#product-name', name);
    await page.text('#product-sku', sku);
    await choose(page, '#product-category', 'USB-C', 'USB-C docks', 'treeitem');
    await page.text('#product-price', '1290');
  };
  await fillIn('Browser dock', 'kit-0000');
  await page.click('#product-reorder-points');
  await page.wait('document.querySelectorAll("[id^=product-][id*=reorder-point]").length > 1', 'the reorder row');
  const inputs = await page.evaluate('[...document.querySelectorAll("form input, form button")].map(e => e.id).filter(id => /order-quantity$|-reorder-point$|-warehouse$/.test(id))');
  assert.equal(inputs.length, 3, `the fields of the row: ${inputs}`);
  const [warehouse, point, quantity] = ['-warehouse', '-reorder-point', '-order-quantity'].map(end => `#${inputs.find(id => id.endsWith(end))}`);
  await choose(page, warehouse, 'Oslo', 'Oslo');
  await page.text(point, '12');
  await page.text(quantity, '40');
  await page.click('#product-save');
  await see(page, 'This SKU already exists');
  assert.equal(await page.evaluate('document.querySelector("#product-name").value'), 'Browser dock', 'the typed text stays');
  await page.text('#product-sku', 'browser-dock');
  await page.click('#product-save');
  await page.wait('document.querySelector("h1")?.textContent === "Browser dock" && !!document.querySelector("#product-facts")', 'the page of the new product');
  const saved = (await getApi(server.url, session, 'products?q=browser-dock')).body.items;
  assert.equal(saved.length, 1);
  const view = (await getApi(server.url, session, `products/${saved[0].id}`)).body.view;
  assert.deepEqual([view.sku, view.price, view.reorder.map(r => [r.point, r.quantity])], ['BROWSER-DOCK', 129000, [[12, 40]]]);
  // A second product in the same session is a new command, not a repeat of the first.
  await page.navigate(`${server.url}/#/harbor/products/new`);
  await page.wait('document.querySelector("#product-name")?.value === ""', 'an empty form');
  await fillIn('Browser dock two', 'browser-dock-2');
  await page.click('#product-save');
  await page.wait('document.querySelector("h1")?.textContent === "Browser dock two"', 'the second product');
  assert.deepEqual(problems(page, allowed), []);
}));

test('Edit: a 409 shows both versions and the merge saves both; leaving a changed form asks first', { timeout: 150000 }, () => withPage(async page => {
  const taylor = await apiLogin(server.url, { email: 'taylor@harborsupply.example', password: 'harbor-manager-1' });
  const product = (await getApi(server.url, taylor, 'products?status=active&pageSize=25&sort=title&dir=desc')).body.items[3];
  await harborSignIn(page, server.url, lin, `/#/harbor/products/${product.id}/edit`);
  await page.wait('!!document.querySelector("#product-save") && document.querySelector("#product-name").value !== ""', 'the edit form');
  await page.text('#product-price', '4321');
  const before = (await getApi(server.url, taylor, `products/${product.id}`)).body.view;
  const renamed = await command(server.url, taylor, 'products', product.id, 'edit', { title: 'Renamed by Taylor', sku: before.sku, category: before.category.id, price: String(before.price), currency: before.currency });
  assert.equal(renamed.status, 200, JSON.stringify(renamed.body));
  await page.click('#product-save');
  await page.wait('!!document.querySelector("#product-conflict-card") && document.body.innerText.includes("Renamed by Taylor")', 'both versions');
  await page.click('button', 'Apply resolved values');
  await page.wait('!document.querySelector("#product-conflict-card") && document.querySelector("#product-name").value === "Renamed by Taylor"', 'the merge applied');
  // The merged form is not saved yet: a link asks before it leaves.
  await page.click('nav a', 'Suppliers');
  await page.wait('document.body.innerText.includes("Leave without saving?")', 'the question');
  await page.key('Escape');
  await page.wait('!document.body.innerText.includes("Leave without saving?")', 'the question closed');
  await page.click('#product-save');
  await page.wait(`location.hash === "#/harbor/products/${product.id}" && document.querySelector("h1")?.textContent === "Renamed by Taylor"`, 'the saved product');
  assert.equal((await getApi(server.url, taylor, `products/${product.id}`)).body.view.price, 432100);
  await page.evaluate('[...document.querySelectorAll("[role=tab]")].find(t => t.textContent.trim() === "Prices").click()');
  await page.wait('document.querySelector(\'table[aria-label="Prices"]\')?.innerText.includes("4,321.00") && document.querySelector(\'table[aria-label="Prices"]\').innerText.includes("Earlier")', 'the new price and the one before it');
  assert.deepEqual(problems(page, allowed), []);
}));

test('Discontinue from the page; a quotation then refuses the product and names the substitute', { timeout: 150000 }, () => withPage(async page => {
  const morgan = await apiLogin(server.url, users.morgan);
  await harborSignIn(page, server.url, lin, '/#/harbor/products/harbor-product-dock');
  await page.click('#action-discontinue');
  await page.wait('!!document.querySelector("#command-form")', 'the form');
  await page.text('#field-reason', 'Replaced by the next model.');
  await page.click('button', 'Review and submit');
  await page.wait('!!document.querySelector("#product-discontinued")', 'the notice');
  assert.equal(await page.evaluate('!!document.querySelector("#action-discontinue")'), false);
  const draft = await command(server.url, morgan, 'quotations', '', 'create', { customer: 'harbor-customer-beacon' });
  assert.equal(draft.status, 200, JSON.stringify(draft.body));
  const refused = await command(server.url, morgan, 'quotations', draft.body.record, 'set-lines', { lines: JSON.stringify([{ product: 'harbor-product-dock', site: 'site-01', quantity: 1 }]) });
  assert.equal(refused.status, 422, JSON.stringify(refused.body));
  assert.match(refused.body.fields['lines.1.product'], /is discontinued/);
  // The Norwegian page, on a phone.
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: false });
  await page.click('button', 'Norsk');
  await see(page, 'Dette produktet er utgått');
  assert.ok(await page.evaluate('document.documentElement.scrollWidth <= 391'), 'no sideways scroll at 390 px');
  assert.deepEqual(problems(page, allowed), []);
}));
