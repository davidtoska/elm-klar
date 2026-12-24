import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, harborSignIn, see, gone, problems, users, apiLogin, getApi, command } from './lib-harbor.mjs';

// The command palette, the shortcuts, the search page and the saved views (H24). C11: the work is
// done with the keyboard only after the sign-in.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

async function withPage(run) {
  const page = await browser({ waitMs: 40000 });
  try { await run(page); } finally { await page.close(); }
}

const idle = page => page.wait('!document.querySelector("main [aria-busy=true]")', 'the page has its data');
const chord = (page, key) => page.key(key, 2);
const type = (page, text) => page.send('Input.insertText', { text });
// A key that writes a character, as a keyboard sends it.
const press = async (page, key) => { await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key, text: key, unmodifiedText: key }); await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key }); };
const options = page => page.evaluate('[...document.querySelectorAll("[role=dialog] [role=option]")].map(e => e.innerText.replace(/\\s+/g, " ").trim())');
const openPalette = async page => { await chord(page, 'k'); await page.wait('document.activeElement?.matches("[role=dialog] input")', 'the palette has the focus'); };
const hash = (page, part) => page.wait(`location.hash.includes(${JSON.stringify(part)})`, `the address ${part}`);

test('C11 Keyboard only: the palette opens an order, g q the quotations, and a line is edited and saved', { timeout: 180000 }, () => withPage(async page => {
  const morgan = await apiLogin(server.url, users.morgan);
  const order = (await getApi(server.url, morgan, 'orders?pageSize=25')).body.items[0];
  const made = await command(server.url, morgan, 'quotations', '', 'create', { customer: 'harbor-customer-beacon', title: 'Keyboard only offer' });
  const lines = JSON.stringify([{ id: 'new-1', product: 'harbor-product-dock', site: 'site-01', quantity: 10, discount: 0 }]);
  assert.equal((await command(server.url, morgan, 'quotations', made.body.record, 'set-lines', { lines })).status, 200);
  const draft = (await getApi(server.url, morgan, `quotations/${made.body.record}`)).body.record;
  await harborSignIn(page, server.url, users.morgan);
  await idle(page);
  await openPalette(page);
  await type(page, order.number);
  await page.wait(`[...document.querySelectorAll("[role=dialog] [role=option]")].some(e => e.innerText.includes(${JSON.stringify(order.number)}))`, 'the order is a hit');
  await page.key('Enter');
  await hash(page, `orders/${order.id}`);
  await gone(page, 'Find a record, a page or a command');
  await idle(page);

  // The order is the first of the recent records.
  await openPalette(page);
  await page.wait(`document.querySelector("[role=dialog] [role=option]").innerText.includes(${JSON.stringify(order.title)})`, 'the order is recent');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog] input")', 'the palette is closed');

  await press(page, 'g');
  await press(page, 'q');
  await hash(page, '/quotations');
  await idle(page);
  await press(page, '/');
  await page.wait('document.activeElement?.id === "quotations-search"', 'the list search has the focus');

  await openPalette(page);
  await type(page, 'keyboard only');
  await page.wait(`[...document.querySelectorAll("[role=dialog] [role=option]")].some(e => e.innerText.includes(${JSON.stringify(draft.title)}))`, 'the draft is a hit');
  await page.key('Enter');
  await hash(page, `quotations/${draft.id}`);
  await page.wait('document.querySelector("main [role=grid] [role=gridcell]")', 'the grid');
  await idle(page);
  const before = (await getApi(server.url, morgan, `quotations/${draft.id}`)).body;
  // Tab until the grid has the focus: the way a person without a mouse comes there.
  for (let i = 0; i < 80 && !await page.evaluate('!!document.activeElement?.closest("[role=grid]")'); i++) await page.key('Tab');
  assert.ok(await page.evaluate('!!document.activeElement?.closest("[role=grid]")'), 'Tab reaches the grid');
  const quantityColumn = await page.evaluate('[...document.querySelectorAll("main [role=grid] [role=columnheader]")].findIndex(e => e.innerText.includes("Quantity"))');
  assert.ok(quantityColumn > 0, 'the grid has a quantity column');
  await page.key('Home');
  for (let i = 0; i < 12 && !await page.evaluate(`(() => { const c = document.activeElement?.closest("[role=gridcell]") ?? document.querySelector("[role=grid] [data-active=true]"); return !!c && Number(c.getAttribute("aria-colindex") ?? [...c.parentElement.children].indexOf(c) + 1) === ${quantityColumn + 1}; })()`); i++) await page.key('ArrowRight');
  await type(page, '37');
  await page.key('Enter');
  await chord(page, 's');
  let saved;
  for (let i = 0; i < 60; i++) {
    saved = (await getApi(server.url, morgan, `quotations/${draft.id}`)).body;
    if (saved.view.lines.some(line => line.quantity === 37)) break;
    await new Promise(done => setTimeout(done, 250));
  }
  assert.ok(saved.view.lines.some(line => line.quantity === 37), `a line has 37 units: ${JSON.stringify(before.view.lines.map(l => l.quantity))}`);
  assert.deepEqual(problems(page, /401/), []);
}));

test('C11 Typing in a field never triggers a shortcut; ? lists the keys of the page', { timeout: 120000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/orders');
  await idle(page);
  await press(page, '/');
  await page.wait('document.activeElement?.id === "orders-search"', 'the list search has the focus');
  for (const key of ['g', 'h', '?', 'n', '/']) await press(page, key);
  await page.wait('document.activeElement.value === "gh?n/"', 'the letters are in the field');
  assert.match(await page.evaluate('location.hash'), /\/orders/);
  assert.equal(await page.evaluate('document.querySelectorAll("[role=dialog]").length'), 0);
  await page.evaluate('document.activeElement.blur()');
  await press(page, '?');
  await see(page, 'Keyboard shortcuts');
  const help = await page.evaluate('document.querySelector("[role=dialog]").innerText');
  assert.match(help, /Search this list/);
  assert.match(help, /Quotations/);
  assert.match(help, /New record in this list/, 'an order can be made from this list (H27)');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]")', 'the help is closed');
  await page.evaluate('location.hash = "#/harbor/invoices"');
  await page.wait('!!document.querySelector("#invoices-search")', 'the invoices');
  await press(page, '?');
  await see(page, 'Keyboard shortcuts');
  assert.doesNotMatch(await page.evaluate('document.querySelector("[role=dialog]").innerText'), /New record in this list/, 'a salesperson makes no invoice');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]")', 'the help is closed again');
  assert.deepEqual(problems(page, /401/), []);
}));

test('The palette lists only what the role has: pages, commands and records; Norwegian too', { timeout: 180000 }, async () => {
  await withPage(async page => {
    await harborSignIn(page, server.url, users.riley);
    await idle(page);
    await openPalette(page);
    const riley = (await options(page)).join('\n');
    assert.match(riley, /Customer portal/);
    assert.match(riley, /New request/);
    assert.doesNotMatch(riley, /Suppliers|Purchases|Stock levels|New quotation|Sales report/);
    await type(page, 'supplier');
    await see(page, 'Nothing found for "supplier"');
    assert.deepEqual(problems(page, /401/), []);
  });
  await withPage(async page => {
    await harborSignIn(page, server.url, users.drew);
    await idle(page);
    await openPalette(page);
    const drew = (await options(page)).join('\n');
    assert.match(drew, /Memberships|People/);
    assert.doesNotMatch(drew, /^Customers|^Orders|New quotation/m);
    await type(page, 'norw');
    await page.wait('document.querySelectorAll("[role=dialog] [role=option]").length > 0 && document.querySelector("[role=dialog]").innerText.includes("Switch to Norwegian")', 'the command');
    await page.key('Enter');
    await see(page, 'Varsler');
    await openPalette(page);
    assert.match((await options(page)).join('\n'), /Bytt til engelsk/);
    assert.deepEqual(problems(page, /401/), []);
  });
});

test('"New quotation" from another page opens the form on the list; n opens it there', { timeout: 120000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan);
  await idle(page);
  await openPalette(page);
  await type(page, 'new quotation');
  await page.wait('document.querySelector("[role=dialog] [role=option]")?.innerText.includes("New quotation")', 'the command');
  await page.key('Enter');
  await hash(page, '/quotations');
  await page.wait('document.querySelector("main form")', 'the form');
  await page.click('main form button', 'Cancel editing');
  await page.wait('!document.querySelector("main form")', 'the form is closed');
  await page.evaluate('document.activeElement.blur()');
  await press(page, 'n');
  await page.wait('document.querySelector("main form")', 'the form by its key');
  assert.deepEqual(problems(page, /401/), []);
}));

test('Search page: the address has the text, a tab per kind with its number, and the whole list', { timeout: 120000 }, () => withPage(async page => {
  const morgan = await apiLogin(server.url, users.morgan);
  const groups = (await getApi(server.url, morgan, 'search?q=beacon')).body.groups;
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/search');
  await see(page, 'Type at least two characters');
  await page.text('#search-all', 'beacon');
  await hash(page, 'q=beacon');
  await page.wait('document.querySelectorAll("main [role=tab]").length > 0', 'the tabs');
  assert.deepEqual(await page.evaluate('[...document.querySelectorAll("main [role=tab]")].map(e => Number(e.innerText.match(/(\\d+)\\s*$/)[1]))'), groups.map(g => g.total));
  const orders = groups.find(g => g.kind === 'orders');
  await page.click('main [role=tab]', await page.evaluate('[...document.querySelectorAll("main [role=tab]")].find(e => e.innerText.includes("Orders")).textContent.trim()'));
  await page.wait(`document.querySelectorAll("main [role=tabpanel]:not([hidden]) li a").length === ${orders.items.length}`, 'the orders found');
  if (orders.total > orders.items.length) {
    await page.click('#search-all-orders');
    await hash(page, 'orders?search=beacon');
    await see(page, `of ${orders.total}`);
    await page.evaluate('history.back()');
    await page.wait('document.querySelector("#search-all")?.value === "beacon"', 'Back keeps the search');
  }
  await page.text('#search-all', 'zzzz');
  await see(page, 'Nothing found for "zzzz"');
  assert.deepEqual(problems(page, /401/), []);
}));

test('Saved views: a shared view is locked, an own view survives a reload and is not another person\'s', { timeout: 180000 }, async () => {
  const views = page => page.evaluate('document.querySelector("[role=dialog]").innerText');
  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, '/#/harbor/stock?below=true');
    await idle(page);
    await page.click('main button', 'Views');
    await see(page, 'On quality hold');
    await page.click('[role=dialog] button', 'Save current view ...');
    await page.wait('document.querySelector("[role=dialog] input[type=text], [role=dialog] input:not([type])")', 'the name field');
    await page.text('[role=dialog] input[type=text], [role=dialog] input:not([type])', 'Order today');
    await page.key('Enter');
    const morgan = await apiLogin(server.url, users.morgan);
    let own = [];
    for (let i = 0; i < 40 && own.length === 0; i++) { own = (await getApi(server.url, morgan, 'views/stock-levels')).body.views; await new Promise(done => setTimeout(done, 250)); }
    assert.deepEqual(own.map(v => v.name), ['Order today']);
    await page.navigate(server.url + '/#/harbor/stock');
    await page.send('Page.reload');
    await page.wait('document.querySelector("main table")', 'the list again');
    await idle(page);
    await page.click('main button', 'Views');
    await page.click('[role=dialog] button', 'Order today');
    await hash(page, 'below=true');
    assert.deepEqual(problems(page, /401/), []);
  });
  await withPage(async page => {
    await harborSignIn(page, server.url, users.noor, '/#/harbor/stock');
    await idle(page);
    await page.click('main button', 'Views');
    await see(page, 'On quality hold');
    assert.doesNotMatch(await views(page), /Order today/);
    assert.deepEqual(problems(page, /401/), []);
  });
});
