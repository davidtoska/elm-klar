import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, see, problems, apiLogin, getApi, lowContrast } from './lib-harbor.mjs';

// The sweep of H34: C3 in light and dark, normal and compact, on every page of the menu and a
// record of each kind; the same pages on a phone and at 200 % zoom; where the focus is after a
// page change and after a form or an overlay closes; the desk and the board with keys alone.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const taylor = { email: 'taylor@harborsupply.example', password: 'harbor-manager-1', name: 'Taylor' };
const sam = { email: 'sam@harborsupply.example', password: 'harbor-warehouse-1', name: 'Sam' };
const lin = { email: 'lin@harborsupply.example', password: 'harbor-procurement-1', name: 'Lin' };
const casey = { email: 'casey@suppliernorth.example', password: 'harbor-supplier-1', name: 'Casey' };
const QUIET = /status of (401|422)/;

async function withPage(run, options = {}) {
  const page = await browser({ waitMs: 20000, ...options });
  try { await run(page); } finally { await page.close(); }
}

async function open(page, href) {
  await page.evaluate(`location.hash = ${JSON.stringify(href)}`);
  await page.wait(`location.hash.split('?')[0] === ${JSON.stringify(href.split('?')[0])} && !!document.querySelector('main h1')?.textContent.trim() && !document.querySelector('[aria-busy=true]')`, href);
  await new Promise(done => setTimeout(done, 100));
}

const menuOf = page => page.evaluate(`[...new Set([...document.querySelectorAll('nav a[href^="#/"]')].map(a => a.getAttribute('href')))]`);

// The first record of each kind the person may read.
async function recordsOf(user) {
  const session = await apiLogin(server.url, user);
  const found = [];
  for (const kind of ['customers', 'requests', 'products', 'suppliers', 'quotations', 'orders', 'order-changes', 'rfqs', 'purchases', 'receipts', 'transfers', 'projects', 'work-items', 'bookings', 'shipments', 'returns', 'incidents', 'invoices', 'credits', 'payments', 'documents', 'workflow-definitions', 'workflow-runs', 'price-lists', 'price-changes', 'counts', 'notifications']) {
    const { status, body } = await getApi(server.url, session, kind);
    if (status === 200 && body.items?.length > 0) found.push(`#/harbor/${kind}/${body.items[0].id}`);
  }
  return found;
}

// The forms of a customer are open to those who may write one (Morgan), the others to the manager.
const CUSTOMER_FORMS = ['customers/new', 'customers/harbor-customer-beacon/edit'].map(path => '#/harbor/' + path);
const FORMS = ['products/new', 'suppliers/new', 'search?q=beacon'].map(path => '#/harbor/' + path);

// Checks every page and names all that is wrong at once.
async function sweep(page, hrefs, { contrast = false } = {}) {
  const wrong = [];
  for (const href of hrefs) {
    try {
      await open(page, href);
      const text = await page.evaluate('document.querySelector("main").innerText');
      if (/No access|Page not found/.test(text)) wrong.push(`${href}: an error page`);
      await checkPage(page, href);
      // The dash of an empty table cell is Klar's own faint colour (FINDINGS, H34).
      if (contrast) wrong.push(...(await lowContrast(page)).map(c => `${href}: contrast ${c}`));
    } catch (error) { wrong.push(error.message.split('\n').slice(0, 6).join('\n')); }
  }
  assert.deepEqual(wrong, []);
}

const look = async (page, user, mode, density) => {
  await harborSignIn(page, server.url, user, '/#/harbor/settings');
  await page.click(`#mode-${mode}`);
  await page.click(`#density-${density}`);
  await page.wait(`document.querySelector('#mode-${mode}').getAttribute('aria-pressed') === 'true' && document.querySelector('#density-${density}').getAttribute('aria-pressed') === 'true'`, 'both chosen');
};

for (const [mode, density] of [['light', 'normal'], ['light', 'compact'], ['dark', 'normal'], ['dark', 'compact']]) {
  test(`C3 Route sweep, ${mode} and ${density}: every page of the menu and a record of each kind is clean, with enough contrast`, { timeout: 400000 }, async () => {
    if (density === 'compact') await withPage(async page => {
      await look(page, users.morgan, mode, density);
      await sweep(page, CUSTOMER_FORMS, { contrast: true });
    });
    await withPage(async page => {
    await look(page, taylor, mode, density);
    const menu = await menuOf(page);
    assert.ok(menu.length > 30, `pages in the menu: ${menu.length}`);
    // The records and forms once per mode; the menu in all four.
    await sweep(page, density === 'compact' ? [...menu, ...await recordsOf(taylor), ...FORMS] : menu, { contrast: true });
    assert.deepEqual(problems(page, QUIET), []);
    });
  });
}

test('C3 The pages of the administrator are clean, dark and compact', { timeout: 200000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.drew, '/#/harbor/settings');
  await page.click('#mode-dark');
  await page.click('#density-compact');
  await sweep(page, await menuOf(page), { contrast: true });
  assert.deepEqual(problems(page, QUIET), []);
}));

for (const [name, width, height] of [['a phone, 390 px', 390, 844], ['1280 px at 200 % zoom', 640, 450]]) {
  test(`C14 No page scrolls sideways: ${name}`, { timeout: 300000 }, async () => {
    await withPage(async page => {
      await harborSignIn(page, server.url, users.morgan);
      await page.setViewport(width, height, { mobile: width < 500 });
      await sweep(page, CUSTOMER_FORMS);
    });
    await withPage(async page => {
    const records = await recordsOf(taylor);
    await harborSignIn(page, server.url, taylor);
    const menu = await menuOf(page);
    await page.setViewport(width, height, { mobile: width < 500 });
    await sweep(page, [...menu, ...records, ...FORMS]);
    });
  });
}

const focused = page => page.evaluate(`(() => { const e = document.activeElement; return e.id || e.tagName; })()`);
async function focusIs(page, id, what) {
  await page.wait(`(document.activeElement.id || document.activeElement.tagName) === ${JSON.stringify(id)}`, `${what}: focus on ${id}`);
}

test('Focus: a new page, the way back, a cancelled form, a sent form and a closed overlay each leave the focus where the work is', { timeout: 200000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan);
  for (const path of ['customers', 'orders', 'products', 'stock', 'invoices', 'work', 'delivery-board', 'reports/sales']) {
    await page.click(`nav a[href="#/harbor/${path}"]`);
    await page.wait(`location.hash.startsWith('#/harbor/${path}') && !document.querySelector('[aria-busy=true]')`, path);
    await focusIs(page, 'harbor-content', path);
  }
  await page.click('nav a[href="#/harbor/customers"]');
  await page.click('table a', 'Beacon Offices');
  await page.wait('document.querySelector("h1")?.textContent === "Beacon Offices"', 'the customer');
  await focusIs(page, 'harbor-content', 'a row of a list');
  // An action form takes the focus; Cancel gives it back to the button.
  await page.click('#action-edit-site');
  await focusIs(page, 'action-heading', 'the form');
  await page.click('button', 'Cancel editing');
  await focusIs(page, 'action-edit-site', 'the cancelled form');
  // A sent form is gone, and so may its button be: the focus is on the page with the message.
  await page.click('#action-edit-site');
  await page.wait('!!document.querySelector("#field-site")', 'the form again');
  await page.click('#field-site');
  await page.wait('document.activeElement?.id === "field-site-search"', 'the search of the choice');
  await page.send('Input.insertText', { text: 'Location 12' });
  await page.wait('document.querySelectorAll("[role=option]").length === 1', 'one site left');
  await page.key('Enter');
  await page.text('#field-contact', 'Ada, facilities');
  await page.text('#field-access', 'Weekdays 09:00-16:00');
  await page.click('button', 'Review and submit');
  await page.wait('!document.querySelector("#command-form")', 'the form is gone');
  await focusIs(page, 'harbor-content', 'the sent form');
  // Klar's overlays give the focus back to what opened them.
  await page.click('button[aria-label="Account menu"]');
  await page.wait('!!document.querySelector("[role=menu]")', 'the account menu');
  await page.key('Escape');
  await focusIs(page, 'user-menu-trigger', 'the closed menu');
  await page.key('k', 2);
  await focusIs(page, 'palette-input', 'the palette');
  await page.key('Escape');
  await page.wait('!document.querySelector("#palette-input")', 'the closed palette');
  assert.notEqual(await focused(page), 'BODY');
  assert.deepEqual(problems(page, QUIET), []);
}));

// Presses Tab until the focus is on `selector`: the way a person without a mouse gets there.
async function tabTo(page, selector, most = 120) {
  for (let i = 0; i < most; i += 1) {
    if (await page.evaluate(`!!document.activeElement?.matches(${JSON.stringify(selector)})`)) return;
    await page.key('Tab');
  }
  assert.fail(`Tab did not reach ${selector} in ${most} presses; focus on ${await focused(page)}`);
}

const typed = (page, text) => page.send('Input.insertText', { text });


test('The customer, the supplier and the buyer: their pages are clean on a phone, dark', { timeout: 200000 }, async () => {
  for (const [user, more] of [[users.riley, '#/harbor/returns/new'], [casey, '#/harbor/portal'], [lin, '#/harbor/rfqs/new']]) {
    await withPage(async page => {
      await harborSignIn(page, server.url, user, '/#/harbor/settings');
      await page.click('#mode-dark');
      const menu = await menuOf(page);
      await page.setViewport(390, 844, { mobile: true });
      await sweep(page, [...menu, more], { contrast: true });
      assert.deepEqual(problems(page, QUIET), []);
    });
  }
});

test('C11 The receiving desk with keys alone: choose the purchase, scan twice, type the quantity in the grid, post', { timeout: 200000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, sam);
  const purchase = (await getApi(server.url, session, 'receiving')).body.items.find(i => i.kind === 'purchases' && i.lines.length > 0 && i.lines[0].expected >= 6);
  const line = purchase.lines[0];
  await harborSignIn(page, server.url, sam, '/#/harbor/receiving');
  await page.wait(`!!document.querySelector('#receiving-item-${purchase.id}') && !document.querySelector('[aria-busy=true]')`, 'the list');
  await page.evaluate(`document.querySelector('main').focus()`);
  await tabTo(page, `#receiving-item-${purchase.id}`);
  await page.key('Enter');
  await page.wait('!!document.querySelector("#receiving-scan")', 'the scan field');
  await tabTo(page, '#receiving-scan');
  for (let i = 0; i < 2; i += 1) {
    await typed(page, line.ean);
    await page.key('Enter');
    await page.wait(`document.querySelector('#receiving-scan').value === ''`, 'the field is ready for the next scan');
  }
  await tabTo(page, '#receiving-purchase [role=gridcell], #receiving-purchase [role=gridcell] *, #receiving-purchase [role=grid], #receiving-purchase textarea');
  await page.wait(`/2/.test(document.querySelector('#receiving-purchase [role=gridcell][id$="_-_received"]').innerText)`, 'two scans counted');
  for (let i = 0; i < 6 && !await page.evaluate(`document.activeElement.closest('[role=gridcell]')?.id.endsWith('_-_received') === true`); i += 1) await page.key('ArrowRight');
  assert.ok(await page.evaluate(`document.activeElement.closest('[role=gridcell]')?.id.endsWith('_-_received')`), 'the arrows reach the received cell');
  await typed(page, '3');
  await page.key('Enter');
  // Enter may come before or after the grid has put its field in the cell; the three is there either way.
  await page.wait(`(c => (c.querySelector('input')?.value ?? c.innerText.split('\\n')[0].trim()) === '3')(document.querySelector('#receiving-purchase [role=gridcell][id$="_-_received"]'))`, 'three in the cell');
  await tabTo(page, '#receiving-post');
  await page.key('Enter');
  await see(page, 'Receipt posted');
  const now = (await getApi(server.url, session, `purchases/${purchase.id}`)).body.view.lines.find(l => l.id === line.id).received;
  assert.equal(now, (line.received || 0) + 3, 'three more are received');
  assert.deepEqual(problems(page, QUIET), []);
}));

test('C11 The delivery board with keys alone: a card, its move button, the next column', { timeout: 200000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, sam);
  let day = '', card = null;
  for (let i = 0; i < 10 && !card; i += 1) {
    day = new Date(Date.now() + i * 86400000).toISOString().slice(0, 10);
    card = (await getApi(server.url, session, `shipments/board?date=${day}`)).body.groups.find(g => g.status === 'planned') || null;
  }
  assert.ok(card, 'a planned delivery in the next ten days');
  await harborSignIn(page, server.url, sam, '/#/harbor/shipments/board');
  await page.wait('!!document.querySelector("#delivery-day")', 'the day');
  await page.evaluate(`document.querySelector('main').focus()`);
  await tabTo(page, '#delivery-day');
  await page.key('a', 2);
  await typed(page, day);
  await page.key('Enter');
  const id = `delivery-${card.delivery}`;
  await page.wait(`!!document.getElementById(${JSON.stringify(id)})`, 'the card');
  await tabTo(page, `[id=${JSON.stringify(id)}]`);
  // The card's own button "Move to…": the arrows choose the column, Enter confirms.
  await tabTo(page, `[id=${JSON.stringify(id)}] ~ * button, .klar-kanban__card:has([id=${JSON.stringify(id)}]) button`);
  await page.key('Enter');
  await page.key('ArrowRight');
  await page.key('Enter');
  for (let i = 0; i < 40; i += 1) {
    const now = (await getApi(server.url, session, `shipments/board?date=${day}`)).body.groups.find(g => g.delivery === card.delivery);
    if (now.status === 'picking') { card = now; break; }
    await new Promise(done => setTimeout(done, 250));
  }
  assert.equal(card.status, 'picking', 'the delivery is being picked');
  // harbor-r-6: the focus follows the card to its new column, and stays there when the board is loaded again.
  await page.wait('/is now|Picking/.test(document.querySelector("[id^=delivery-toast]")?.innerText ?? "") || !document.querySelector("main [aria-busy=true]")', 'the answer');
  await new Promise(done => setTimeout(done, 900));
  assert.equal(await page.evaluate(`!!document.getElementById(${JSON.stringify(id)})?.closest('.klar-kanban__card')?.contains(document.activeElement)`), true, 'the focus is on the card');
  assert.deepEqual(problems(page, QUIET), []);
}));

// What the two testers with every role found (harbor-1-2, 1-16, 1-20, 2-6, 2-22).
test('Roles: a page of other roles is No access, a quotation is read only for who may not change it, and what is free in stock is in view', { timeout: 200000 }, async () => {
  const ellis = users.ellis;
  await withPage(async page => {
    await page.setViewport(1280, 850);
    await harborSignIn(page, server.url, casey, '/#/harbor/replenishment');
    await page.wait('document.querySelector("h1")?.textContent === "No access"', 'the supplier does not see replenishment');
  });
  await withPage(async page => {
    await page.setViewport(1280, 850);
    await harborSignIn(page, server.url, lin, '/#/harbor/customers/new');
    await page.wait('document.querySelector("h1")?.textContent === "No access"', 'no empty form for who may not create a customer');
  });
  await withPage(async page => {
    await page.setViewport(1280, 850);
    const session = await apiLogin(server.url, ellis);
    const quote = (await getApi(server.url, session, 'quotations?q=QUO-20061')).body.items[0].id;
    await harborSignIn(page, server.url, ellis, `/#/harbor/quotations/${quote}`);
    await see(page, 'QUO-20061');
    await page.wait('document.querySelectorAll("[role=grid] [role=row]").length > 1', 'the lines');
    assert.equal(await page.evaluate('!!document.querySelector("#quotation-lines-product, .klar-split, #quotation-returns-to-draft")'), false, 'no editor and no warning about saving');
  });
  await withPage(async page => {
    await page.setViewport(1280, 850);
    const session = await apiLogin(server.url, sam);
    const order = (await getApi(server.url, session, 'orders?q=ORD-10150')).body.items[0].id;
    await harborSignIn(page, server.url, sam, `/#/harbor/orders/${order}`);
    await page.wait('!!document.querySelector("main table tbody tr")', 'the lines of the order');
    // harbor-1-30, 2-23: every column is in view.
    assert.deepEqual(await page.evaluate(`(() => { let e = document.querySelector('main table'); const widest = e.scrollWidth; while (e && !/auto|scroll/.test(getComputedStyle(e).overflowX)) e = e.parentElement; return !e || widest <= e.clientWidth + 1; })()`), true, 'the lines need no sideways scroll at 1280 px');
    assert.doesNotMatch(await page.evaluate('document.querySelector("main table").innerText'), /site-0\d/, 'sites have their names');
    await page.evaluate('location.hash = "#/harbor/stock"');
    await page.wait('[...document.querySelectorAll("thead th")].some(h => h.textContent.trim().startsWith("Available")) && document.querySelectorAll("tbody tr").length > 5', 'the levels');
    const seen = await page.evaluate(`(() => {
      const head = [...document.querySelectorAll('thead th')].find(h => h.textContent.trim().startsWith('Available')).getBoundingClientRect();
      const at = document.elementFromPoint(head.right - 12, head.top + head.height / 2);
      return at?.closest('th')?.textContent.trim() ?? '';
    })()`);
    assert.match(seen, /^Available/, 'nothing lies over the right side of Available, where its number stands');
    assert.deepEqual(problems(page, QUIET), []);
  });
});
