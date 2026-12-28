import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { appDir, startHarbor, users, fillSignIn, harborSignIn, signOut, see, gone, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// The common cases C1, C2, C3, C10, C13 and the four journeys of today (J13-J16). The first
// fifteen share one server; J16 changes a role and starts its own.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

async function withPage(run, options = {}) {
  const page = await browser({ waitMs: 20000, ...options });
  try { await run(page); } finally { await page.close(); }
}

const luminance = async page => page.evaluate(`(() => { const [r, g, b] = getComputedStyle(document.body).backgroundColor.match(/\\d+/g).map(Number); return (r * 299 + g * 587 + b * 114) / 1000; })()`);

test('C1 Sign in: a wrong password shows the message and keeps the email; the right one opens Home', { timeout: 60000 }, () => withPage(async page => {
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-in")?.getAttribute("aria-busy") === null');
  assert.match(await page.evaluate('document.title'), /^Sign in - Harbor$/);
  await fillSignIn(page, users.morgan.email, 'not-the-password');
  await see(page, 'email address or the password is not correct');
  assert.equal(await page.evaluate('document.querySelector("#login-email").value'), users.morgan.email);
  assert.equal(await page.evaluate('location.hash'), '');
  await page.text('#login-password', users.morgan.password);
  await page.click('#sign-in');
  await see(page, 'Good work starts here, Morgan');
  assert.equal(await page.evaluate('document.title'), 'Home - Harbor');
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

test('C2 Deep link and sign out: the address survives sign-in; Back after sign-out shows no data', { timeout: 60000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/customers/harbor-customer-beacon');
  await page.wait('location.hash === "#/harbor/customers/harbor-customer-beacon" && document.querySelector("h1")?.textContent === "Beacon Offices"');
  assert.equal(await page.evaluate('document.title'), 'Beacon Offices - Harbor');
  await page.click('a', 'Customers');
  await page.wait('location.hash.split("?")[0] === "#/harbor/customers"');
  await signOut(page);
  await page.wait('document.querySelector("#sign-in")');
  await page.evaluate('setTimeout(() => history.back(), 0)');
  await page.wait('location.hash === "#/harbor/customers/harbor-customer-beacon"');
  await page.wait('document.querySelector("#sign-in")');
  assert.equal(await page.evaluate('document.body.innerText.includes("Beacon Offices")'), false);
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

test('C3 Route sweep: every navigation entry of the administrator draws its heading and data; edges show Not found and No access', { timeout: 120000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.drew);
  const hrefs = await page.evaluate('Array.from(document.querySelectorAll("nav a[href^=\\"#/\\"]")).map(a => a.getAttribute("href"))');
  assert.ok(hrefs.length >= 8, `navigation entries: ${hrefs.length}`);
  for (const href of hrefs) {
    await page.evaluate(`location.hash = ${JSON.stringify(href)}`);
    // A list writes its query (`?size=25`) into the address.
    await page.wait(`location.hash.split("?")[0] === ${JSON.stringify(href)} && document.querySelector("h1")?.textContent.trim() !== "" && !document.querySelector("[aria-busy=true]")`, href);
    const text = await page.evaluate('document.body.innerText');
    assert.ok(!/No access|Page not found|Something went wrong/.test(text), `${href} shows an error page`);
  }
  assert.deepEqual(problems(page, /status of (401|403|422)/), []);
  // The administrator has no audit permission? The role table gives it audit.read, so the address is not No access.
  await page.evaluate('location.hash = "#/harbor/nowhere/at-all"');
  await page.wait('document.querySelector("h1")?.textContent === "Page not found"');
  assert.equal(await page.evaluate('document.title'), 'Not found - Harbor');
}));

test('C3b Edges as Morgan: an unknown address is Not found, #/harbor/audit is No access, both inside the shell', { timeout: 60000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/audit');
  await page.wait('document.querySelector("h1")?.textContent === "No access"');
  assert.equal(await page.evaluate('document.title'), 'No access - Harbor');
  // The right is named in words, as in the table of permissions; its code is not shown.
  assert.match(await page.evaluate('document.body.innerText'), /See the audit log/);
  assert.doesNotMatch(await page.evaluate('document.body.innerText'), /audit\.read/);
  assert.ok(await page.evaluate('!!document.querySelector("nav")'));
  await page.evaluate('location.hash = "#/harbor/unknown-screen"');
  await page.wait('document.querySelector("h1")?.textContent === "Page not found"');
  assert.equal(await page.evaluate('document.title'), 'Not found - Harbor');
  await page.evaluate('location.hash = "#/harbor/orders"');
  await page.wait('document.title === "Orders - Harbor"');
  assert.deepEqual(problems(page, /status of (401|403|404|422)/), []);
}));

// H10: the customer list is the pattern for lists (C4, C12) and the create action for forms (C5).
const customerRows = 'table[aria-label="Customer list"] tbody tr';
const customersApi = (page, query) => page.evaluate(`fetch('/api/v1/scope/harbor/morgan/customers?${query}').then(r => r.json())`);
const firstCell = page => page.evaluate(`document.querySelector('${customerRows} td')?.textContent.trim() || ''`);

test('C4 Customers: search, sort, a filter, page 2; the address carries them, a reload keeps them, the count is the API total', { timeout: 120000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/customers');
  await page.wait(`document.querySelectorAll('${customerRows}').length > 0 && document.querySelector('h1')?.textContent === 'Customers'`, 'the customer list');
  const total = (await customersApi(page, 'pageSize=25')).total;
  assert.ok(total > 25, `more than one page of customers (${total})`);
  await page.wait(`document.body.innerText.replace(/[\\s\\u00a0,]/g, '').includes('of${total}')`, `the count ${total} on the screen`);

  // sort by number, then page 2
  await page.click('#customers-sort-number');
  await page.wait(`location.hash.includes('sort=number')`, 'the sort in the address');
  const byNumber = (await customersApi(page, 'sort=number&dir=asc&pageSize=25')).items.map(i => i.number);
  await page.wait(`document.querySelector('${customerRows} td')?.textContent.trim() === ${JSON.stringify(byNumber[0])}`, 'the first row by number');
  await page.evaluate('document.querySelector(\'button[aria-label="Next page"]\').click()');
  await page.wait(`location.hash.includes('page=2')`, 'page 2 in the address');
  const second = (await customersApi(page, 'sort=number&dir=asc&pageSize=25&page=2')).items.map(i => i.number);
  await page.wait(`document.querySelector('${customerRows} td')?.textContent.trim() === ${JSON.stringify(second[0])}`, 'the first row of page 2');
  const address = await page.evaluate('location.hash');
  await page.evaluate('location.reload()');
  await page.wait(`document.querySelector('${customerRows} td')?.textContent.trim() === ${JSON.stringify(second[0])}`, 'page 2 after the reload');
  assert.equal(await page.evaluate('location.hash'), address);

  // a filter of the page: has overdue invoices
  await page.click('#customers-overdue');
  await page.wait(`location.hash.includes('overdue=true') && !location.hash.includes('page=2')`, 'the filter in the address');
  const overdue = (await customersApi(page, 'overdue=true&pageSize=25')).total;
  assert.ok(overdue > 0, 'the seed has customers with overdue invoices');
  await page.wait(`document.querySelectorAll('${customerRows}').length === ${Math.min(overdue, 25)}`, `${overdue} overdue customers`);
  await page.click('#customers-overdue');
  await page.wait(`!location.hash.includes('overdue=')`, 'the filter off');

  // search
  await page.text('#customers-search', 'Beacon');
  await page.wait(`location.hash.includes('search=Beacon') && document.querySelectorAll('${customerRows}').length === ${(await customersApi(page, 'q=Beacon')).total}`, 'the rows for Beacon');
  await page.evaluate('location.reload()');
  await page.wait(`document.querySelector('#customers-search')?.value === 'Beacon' && document.body.innerText.includes('Beacon Offices')`, 'the search after the reload');
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

// H12: the order list copies the customer list; the workspace reads the order's typed view.
const orderRows = 'table[aria-label="Order list"] tbody tr';
// Presses the control inside a group whose own text is exactly the label (a segment, a step).
const pressIn = (page, scope, label) => page.wait(`(() => { const all = Array.from(document.querySelectorAll('${scope} button')); const e = all.find(e => e.textContent.trim() === '${label}') || all.find(e => e.textContent.includes('${label}')); if (e) e.click(); return !!e; })()`, `${label} in ${scope}`);
// Chooses the segment of a SegmentedControl (its segments share the control's id as name).
const chooseSegment = (page, name, label) => page.wait(`(() => { const i = Array.from(document.querySelectorAll('[name=${name}]')).find(i => ((i.labels && i.labels[0]) || i.closest('label') || i).textContent.trim() === '${label}'); if (i) i.click(); return !!i; })()`, `the segment ${label}`);
const ordersApi = (page, query) => page.evaluate(`fetch('/api/v1/scope/harbor/morgan/orders?${query}').then(r => r.json())`);

test('C4 Orders: a quick filter, sort and page 2 in the address; a reload keeps them; the count is the API total', { timeout: 120000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/orders');
  await page.wait(`document.querySelectorAll('${orderRows}').length > 0 && document.querySelector('h1')?.textContent === 'Orders'`, 'the order list');
  const total = (await ordersApi(page, 'pageSize=25')).total;
  await page.wait(`document.body.innerText.replace(/[\\s\\u00a0,]/g, '').includes('of${total}')`, `the count ${total} on the screen`);
  await chooseSegment(page, 'orders-quick', 'Shortage');
  await page.wait(`location.hash.includes('quick=shortage')`, 'the quick filter in the address');
  const shortage = (await ordersApi(page, 'quick=shortage&pageSize=25')).total;
  assert.ok(shortage > 0 && shortage < total, `shortage orders ${shortage} of ${total}`);
  await page.wait(`document.body.innerText.replace(/[\\s\\u00a0,]/g, '').includes('of${shortage}')`, `the count ${shortage} on the screen`);
  await page.click('#orders-sort-number');
  await page.wait(`location.hash.includes('sort=number') && location.hash.includes('quick=shortage')`, 'the sort in the address');
  const first = (await ordersApi(page, 'quick=shortage&sort=number&dir=asc&pageSize=25')).items[0].number;
  await page.wait(`document.querySelector('${orderRows} td:nth-child(2)')?.textContent.trim() === ${JSON.stringify(first)}`, 'the first row by number');
  const address = await page.evaluate('location.hash');
  await page.evaluate('location.reload()');
  await page.wait(`document.querySelector('${orderRows} td:nth-child(2)')?.textContent.trim() === ${JSON.stringify(first)}`, 'the same rows after the reload');
  assert.equal(await page.evaluate('location.hash'), address);
  const late = (await ordersApi(page, 'late=true&pageSize=25')).total;
  await chooseSegment(page, 'orders-quick', 'Late');
  await page.wait(`location.hash.includes('quick=late') && document.body.innerText.replace(/[\\s\\u00a0,]/g, '').includes('of${late}')`, `${late} late orders`);
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

test('Order workspace: the Beacon order shows three state badges and 80 reserved, 40 short; the Purchases step selects its tab', { timeout: 120000 }, async () => {
  // Its own server: the flagship request is J13's on the shared one.
  const own = await startHarbor();
  try { await withPage(async page => {
  const morgan = await apiLogin(own.url, users.morgan);
  const noor = await apiLogin(own.url, users.noor);
  const riley = await apiLogin(own.url, users.riley);
  const ok = r => { assert.equal(r.status, 200, JSON.stringify(r.body)); return r.body; };
  ok(await command(own.url, morgan, 'customers', 'harbor-customer-beacon', 'edit-site', { site: 'site-12', contact: 'Ada, facilities', access: 'Weekdays 09:00–16:00' }));
  const quote = ok(await command(own.url, morgan, 'requests', 'harbor-request-beacon', 'quote', { discount: '500' })).record;
  ok(await command(own.url, morgan, 'quotations', quote, 'submit'));
  ok(await command(own.url, noor, 'quotations', quote, 'approve', { reason: 'Reviewed all twelve sites and exact price.' }));
  ok(await command(own.url, morgan, 'quotations', quote, 'send'));
  ok(await command(own.url, riley, 'quotations', quote, 'accept', { reason: 'Accepted for all twelve locations.' }));
  const order = (await getApi(own.url, morgan, `orders?parent=${quote}`)).body.items[0].id;
  await harborSignIn(page, own.url, users.morgan, `/#/harbor/orders/${order}`);
  await page.wait(`document.querySelector('#order-availability')?.innerText.includes('80 reserved, 40 short')`, 'the availability summary');
  const text = await page.evaluate('document.body.innerText');
  for (const badge of ['Fulfilment: confirmed', 'Financial: not invoiced', 'Exception: ']) assert.ok(text.includes(badge), `badge ${badge}`);
  assert.match(text, /8 lines in stock, 4 lines short \(40 units\)/);
  await pressIn(page, '[aria-label=\"Document chain\"]', 'Purchases');
  await page.wait(`document.querySelector('[role=tab][aria-selected=true]')?.textContent.includes('Purchases')`, 'the Purchases tab');

  // The long order (250 lines in the full seed, 60 in the small one): its last line after scrolling.
  const long = (await getApi(own.url, morgan, 'orders/harbor-order-long')).body.view.lines;
  const last = long[long.length - 1];
  await page.evaluate('location.hash = "#/harbor/orders/harbor-order-long"');
  await page.wait(`document.querySelectorAll('table[aria-label="Lines"] tbody tr').length > 0`, 'the lines of the long order');
  await page.wait(`(() => { const rows = Array.from(document.querySelectorAll('table[aria-label="Lines"] tbody tr')); const row = rows.find(r => r.querySelector('td')?.textContent.trim() === '${last.position}'); if (row) row.scrollIntoView(); else rows[rows.length - 1].scrollIntoView(); return !!row && row.innerText.includes(${JSON.stringify(last.productTitle)}); })()`, `line ${last.position} after scrolling`);
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}); } finally { await own.close(); }
});

test('Orders: a saved view sets the quick filter; the workspace has History, the lifecycle panel and the why-late drawer', { timeout: 120000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/orders');
  await page.wait(`document.querySelectorAll('${orderRows}').length > 0`, 'the order list');
  await page.click('button', 'Views');
  await page.wait(`[...document.querySelectorAll('[role=dialog] button')].some(b => b.textContent.includes('Late orders'))`, 'the saved views');
  await pressIn(page, '[role=dialog]', 'Late orders');
  await page.wait(`location.hash.includes('quick=late')`, 'the view sets the quick filter');
  const first = (await ordersApi(page, 'quick=late&pageSize=25')).items[0].id;
  await page.evaluate(`location.hash = '#/harbor/orders/${first}'`);
  await page.wait(`document.querySelector('#order-lifecycle') && document.querySelector('#order-machine')`, 'the lifecycle panel');
  await pressIn(page, '[role=tablist]', 'History');
  await page.wait(`document.querySelector('[role=tab][aria-selected=true]')?.textContent.includes('History') && document.querySelector('[aria-label="Changes to this order"]')`, 'the History tab');
  await pressIn(page, '[role=tablist]', 'Lines');
  await page.wait(`document.querySelectorAll('table[aria-label="Lines"] tbody tr').length > 0`, 'the lines');
  await page.wait(`(() => { const r = document.querySelector('table[aria-label="Lines"] tbody tr.klar-table__row--clickable'); if (r && !document.querySelector('[role=dialog]')) r.querySelector('td').click(); return !!document.querySelector('[role=dialog]') && document.body.innerText.includes('Why is this line late?'); })()`, 'the drawer');
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

test('C12 Customers: no hits shows the empty state and Clear filters; offline keeps the old rows with a retry', { timeout: 120000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/customers');
  await page.wait(`document.querySelectorAll('${customerRows}').length > 0`, 'rows');
  await page.text('#customers-search', 'zzzz no such customer');
  // With a search the table draws its own no-hits state and clear action (the page's empty state is for an empty list).
  await page.wait(`document.body.innerText.includes('No rows match the search or filters') && [...document.querySelectorAll('button')].some(b => b.textContent.trim() === 'Clear search and filters')`, 'the no-hits state');
  await page.click('button', 'Clear search and filters');
  await page.wait(`document.querySelectorAll('${customerRows}').length > 1 && !location.hash.includes('search=')`, 'the rows back after Clear filters');
  const before = await firstCell(page);
  await page.setOffline(true);
  await page.text('#customers-search', 'Beacon');
  await page.wait(`[...document.querySelectorAll('button')].some(b => b.textContent.trim() === 'Try again')`, 'the failure with Try again');
  assert.equal(await firstCell(page), before, 'the old rows stay');
  await page.setOffline(false);
  await page.click('button', 'Try again');
  await page.wait(`document.body.innerText.includes('Beacon Offices') && ![...document.querySelectorAll('button')].some(b => b.textContent.trim() === 'Try again')`, 'the rows after Try again');
}));

test('C5 Customers: a duplicate organisation number lands on its field; a valid one creates the customer', { timeout: 90000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/customers');
  await page.wait('!!document.querySelector("#customer-new")');
  const session = await apiLogin(server.url, users.morgan);
  const beacon = await getApi(server.url, session, 'customers/harbor-customer-beacon');
  await page.click('#customer-new');
  await page.wait('location.hash === "#/harbor/customers/new" && !!document.querySelector("#customer-save")', 'the customer form');
  const name = await fieldId(page, 'Name');
  const orgNumber = await fieldId(page, 'Organisation number');
  // empty: the summary and the field messages, nothing sent
  await page.click('#customer-save');
  await page.wait(`document.querySelector('#${name}')?.getAttribute('aria-invalid') === 'true'`, 'the name marked');
  await page.text(`#${name}`, 'Browser Fjell AS');
  await page.text(`#${orgNumber}`, beacon.body.view.orgNumber);
  // A masked field checks itself when it loses focus; page.click measures Save after that render.
  await page.click('#customer-save');
  await see(page, 'Another customer already has this organisation number');
  assert.equal(await page.evaluate(`document.querySelector('#${name}').value`), 'Browser Fjell AS');
  await page.text(`#${orgNumber}`, '987654023');
  // harbor-1-1: a site the server refuses is an error on its field, and nothing is saved.
  await page.click('button', 'Add site');
  await page.wait("[...document.querySelectorAll('label')].some(l => l.textContent.includes('Access window'))", 'the site');
  await page.wait('/site-name$/.test(document.activeElement.id)', 'the focus in the new site');
  const inSite = async (label, text) => {
    // The label of a field in a row starts with the name of its row, for a screen reader.
    const id = await page.evaluate(`[...document.querySelectorAll('label')].find(l => l.textContent.includes(${JSON.stringify(label)}))?.htmlFor || ''`);
    assert.ok(id, label);
    await page.evaluate(`(e => { e.focus(); e.select(); })(document.getElementById(${JSON.stringify(id)}))`);
    await page.send('Input.insertText', { text });
    return id;
  };
  await inSite('Site name', 'Dock');
  const access = await inSite('Access window', 'whenever');
  await page.click('#customer-save');
  await page.wait(`document.getElementById(${JSON.stringify(access)})?.getAttribute('aria-invalid') === 'true'`, 'the access window marked');
  assert.equal((await getApi(server.url, session, 'customers?q=Browser%20Fjell')).body.total, 0, 'nothing is saved');
  assert.equal(await page.evaluate('location.hash'), '#/harbor/customers/new');
  await inSite('Access window', 'Weekdays 09:00-16:00');
  await page.click('#customer-save');
  await page.wait('document.querySelector("h1")?.textContent === "Browser Fjell AS" && document.querySelector("#customer-credit")?.innerText.includes("No limit")', 'the new customer page');
  const list = await getApi(server.url, session, 'customers?q=Browser%20Fjell');
  assert.equal(list.body.total, 1);
  // One more customer from the same page: a new command, not a repeat of the first one's id.
  await page.navigate(`${server.url}/#/harbor/customers/new`);
  await page.wait(`document.querySelector('#${name}')?.value === ''`, 'an empty form');
  await page.text(`#${name}`, 'Browser Skog AS');
  await page.text(`#${orgNumber}`, '987654031');
  await page.click('#customer-save');
  await page.wait('document.querySelector("h1")?.textContent === "Browser Skog AS"', 'the second customer');
}));

const clickTab = (page, label) => page.evaluate(`[...document.querySelectorAll('[role=tab]')].find(t => t.textContent.trim().startsWith(${JSON.stringify(label)}))?.click()`);

// The id of the form input whose label reads `label` (the ids come from Form.Spec labels).
const fieldId = (page, label) => page.evaluate(`[...document.querySelectorAll('label')].find(l => l.textContent.trim().replace(/\\s*\\*$/, '').startsWith(${JSON.stringify(label)}))?.htmlFor || ''`);

test('C6 Conflict: Noor renames the customer while Morgan edits; the 409 shows both versions; the merge saves both changes', { timeout: 120000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/customers/harbor-customer-nordlys/edit');
  await page.wait('!!document.querySelector("#customer-save") && !document.querySelector("[aria-busy=true]")', 'the edit form');
  const email = await fieldId(page, 'Contact email');
  assert.ok(email, 'the email field');
  await page.text(`#${email}`, 'morgan-merge@example.test');
  // Noor changes the name through the API meanwhile.
  const noor = await apiLogin(server.url, users.noor);
  const nordlys = await getApi(server.url, noor, 'customers/harbor-customer-nordlys');
  const renamed = await command(server.url, noor, 'customers', 'harbor-customer-nordlys', 'edit', { title: 'Nordlys Renamed by Noor', orgNumber: nordlys.body.view.orgNumber });
  assert.equal(renamed.status, 200, JSON.stringify(renamed.body));
  await page.click('#customer-save');
  await page.wait('!!document.querySelector("#customer-conflict-card") && document.body.innerText.includes("Nordlys Renamed by Noor")', 'the conflict with both versions');
  await page.click('button', 'Apply resolved values');
  await page.wait('!document.querySelector("#customer-conflict-card")', 'the merge applied');
  await page.click('#customer-save');
  await page.wait('location.hash === "#/harbor/customers/harbor-customer-nordlys" && document.querySelector("h1")?.textContent === "Nordlys Renamed by Noor"', 'the saved customer');
  const saved = await getApi(server.url, noor, 'customers/harbor-customer-nordlys');
  assert.equal(saved.body.record.title, 'Nordlys Renamed by Noor');
  assert.equal(saved.body.record.data.email, 'morgan-merge@example.test');
  assert.deepEqual(problems(page, /status of (401|409|422)/), []);
}));

test('Customer page: tabs for account, sites and history; the history opens a field diff', { timeout: 90000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/customers/harbor-customer-beacon');
  await page.wait('document.querySelector("h1")?.textContent === "Beacon Offices" && !!document.querySelector("#customer-credit")', 'the account tab');
  await clickTab(page, 'Delivery sites');
  await page.wait('!!document.querySelector(\'table[aria-label="Delivery sites"]\')', 'the sites tab');
  await clickTab(page, 'History');
  await page.wait('!!document.querySelector("#customer-history")', 'the history tab');
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

test('C8 Customers as Ellis (auditor): the list reads, no create button, the API refuses a direct write', { timeout: 90000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.ellis, '/#/harbor/customers');
  await page.wait(`document.querySelectorAll('${customerRows}').length > 0`, 'the list for Ellis');
  assert.equal(await page.evaluate('!!document.querySelector("#customer-new")'), false);
  const session = await apiLogin(server.url, users.ellis);
  const write = await command(server.url, session, 'customers', 'harbor-customer-beacon', 'hold', { reason: 'Auditor tries' });
  assert.equal(write.status, 403);
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

test('Switch demo user: choosing Noor keeps the address', { timeout: 60000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/quotations');
  await page.wait('document.title === "Quotations - Harbor"');
  await page.click('button[aria-label="Account menu"]');
  await page.click('[role="menuitem"]', 'Switch demo user');
  await page.click('[role="menuitemcheckbox"]', 'Noor · Commercial manager');
  await page.wait('document.body.innerText.includes("Noor · Commercial manager")');
  // The quotation list (H13) writes its query into the address.
  assert.equal(await page.evaluate('location.hash.split("?")[0]'), '#/harbor/quotations');
  assert.equal(await page.evaluate('document.title'), 'Quotations - Harbor');
  // A role without the permission goes home instead: Ellis cannot open memberships.
  await page.evaluate('location.hash = "#/harbor/memberships"');
  await page.wait('document.querySelector("h1")?.textContent === "No access"');
  assert.deepEqual(problems(page, /status of (401|403|422)/), []);
}));

test('C10 Dark and compact: both persist through the settings page and a reload; ten routes stay clean', { timeout: 90000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/settings');
  await page.wait('document.title === "Settings - Harbor"');
  const light = await luminance(page);
  await page.click('#mode-dark');
  await page.click('#density-compact');
  await page.wait('document.querySelector("#mode-dark")?.getAttribute("aria-pressed") === "true"');
  assert.ok((await luminance(page)) < light && (await luminance(page)) < 100, 'the page background is dark');
  await page.navigate(server.url + '/#/harbor/settings', { exact: false });
  await page.evaluate('location.reload()');
  await page.wait('document.readyState === "complete"');
  await page.wait('document.querySelector("#sign-in") || document.querySelector("h1")');
  assert.ok((await luminance(page)) < 100, 'dark before and after sign-in');
  const session = await apiLogin(server.url, users.morgan);
  const saved = await getApi(server.url, session, 'preferences');
  assert.equal(saved.body.mode, 'dark');
  assert.equal(saved.body.density, 'compact');
  for (const route of ['work', 'customers', 'orders', 'quotations', 'invoices', 'stock', 'products', 'receipts', 'delivery-board', 'settings']) {
    await page.evaluate(`location.hash = "#/harbor/${route}"`);
    await page.wait(`location.hash.split("?")[0] === "#/harbor/${route}" && document.querySelector("h1")?.textContent.trim() !== "" && !document.querySelector("[aria-busy=true]")`, route);
  }
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

test('C13 Session ended: after the cookie is cleared the sign-in page shows; the same page and the open draft come back', { timeout: 90000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/customers/harbor-customer-beacon');
  await page.wait('document.querySelector("#action-edit-site")');
  await page.click('#action-edit-site');
  await page.wait('document.querySelector("#field-contact")');
  await page.text('#field-contact', 'Kept through sign-in');
  await page.send('Network.enable');
  await page.send('Network.clearBrowserCookies');
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page after the next poll');
  await fillSignIn(page, users.morgan.email, users.morgan.password);
  await page.wait('document.querySelector("#field-contact")');
  assert.equal(await page.evaluate('document.querySelector("#field-contact").value'), 'Kept through sign-in');
  assert.equal(await page.evaluate('location.hash'), '#/harbor/customers/harbor-customer-beacon');
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

test('J13 Harbor: real sign-in, keyboard validation, drafts, persistence and responsive portals', { timeout: 120000 }, () => withPage(async page => {
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-in")?.getAttribute("aria-busy") === null');
  await fillSignIn(page, 'morgan@harborsupply.example', 'not-the-password');
  await page.wait('document.body.innerText.includes("email address or the password is not correct")');
  assert.equal(await page.evaluate('document.querySelector("#login-email").value'), 'morgan@harborsupply.example');
  assert.equal(await page.evaluate('document.querySelector("#login-password").value'), '');
  await page.text('#login-password', 'harbor-sales-1');
  await page.click('#sign-in');
  await page.wait('document.body.innerText.includes("Good work starts here, Morgan")');
  // The twelve-location request, by its link in the list of requests.
  await page.evaluate('location.hash = "#/harbor/requests/harbor-request-beacon"');
  await page.wait('document.querySelector("#action-quote")');
  await page.click('#action-quote');
  await page.wait('document.querySelector("#field-discount")');
  // The discount is a percentage control; the command still carries basis points (5 % = 500).
  assert.equal(await page.evaluate('parseFloat(document.querySelector("#field-discount").value)'), 5);
  await page.text('#field-discount', 'abc');
  await page.click('button', 'Review and submit');
  // Text that is not a number is sent as typed (NumberInput.text, run 39), so the server says so.
  await page.wait('document.querySelector("#command-form")?.innerText.includes("Line discount (%): Enter a whole number.")');
  assert.equal(await page.evaluate('document.querySelector("#field-discount").value'), 'abc');
  await page.text('#field-discount', '5');
  await page.click('button', 'Save draft');
  await page.wait('document.body.innerText.includes("Draft saved. The business action has not been submitted.")');
  await page.click('button', 'Cancel editing');
  await page.wait('!document.querySelector("#field-discount")');
  await page.click('#action-quote');
  await page.wait('Array.from(document.querySelectorAll("button")).some(b=>b.textContent.includes("Recover saved draft"))');
  await page.click('button', 'Recover saved draft');
  await page.wait('!Array.from(document.querySelectorAll("button")).some(b=>b.textContent.includes("Recover saved draft"))');
  assert.equal(await page.evaluate('parseFloat(document.querySelector("#field-discount").value)'), 5);
  await page.click('button', 'Review and submit');
  // The quotation workspace (H13): the totals come from the line part.
  await page.wait('document.querySelector("#lines-net")?.innerText.replace(/[^0-9]/g, "") === "22800000" && document.querySelector("#action-submit")');
  await page.click('#action-submit');
  await page.click('button', 'Review and submit');
  await page.wait('document.body.innerText.includes("Add a site contact")');
  assert.match(await page.evaluate('document.body.innerText'), /location|Location/);
  await page.click('button', 'Cancel editing');
  await page.wait('!document.querySelector("#action-heading")');

  // Keyboard navigation and tab focus remain real browser input.
  await page.click('#action-edit-line');
  await page.key('Tab');
  const focused = await page.evaluate('document.activeElement.tagName');
  assert.notEqual(focused, 'BODY');
  await page.text('#field-quantity', '9');
  await page.click('a', 'Customers');
  await page.wait('document.querySelector("[role=dialog]")');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]")');
  assert.equal(await page.evaluate('document.querySelector("#field-quantity").value'), '9');
  await page.click('button', 'Save draft');
  await page.wait('document.body.innerText.includes("Draft saved.")');
  await page.click('button', 'Cancel editing');
  await page.wait('!document.querySelector("#action-heading")');
  await page.click('a', 'Customers');
  await page.wait('location.hash.split("?")[0] === "#/harbor/customers" && document.querySelector("table[aria-label=\\\"Customer list\\\"]")?.innerText.includes("Beacon Offices")');
  await page.evaluate('new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))');
  await page.click('a[href="#/harbor/customers/harbor-customer-beacon"]');
  await page.wait('document.querySelector("#action-edit-site")');
  await page.click('#action-edit-site');
  await page.click('#field-site');
  await page.key('ArrowDown');
  await page.key('Escape');
  await page.text('#field-contact', 'A new contact draft');
  await page.click('button', 'Norsk');
  assert.equal(await page.evaluate('document.querySelector("#field-contact").value'), 'A new contact draft');
  await page.click('button', 'English');

  fs.mkdirSync(path.join(appDir, 'screenshots'), { recursive: true });
  const screenshot = await page.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: false });
  fs.writeFileSync(path.join(appDir, 'screenshots', 'customer-editor-1024.png'), Buffer.from(screenshot.data, 'base64'));
  await page.click('button', 'Save draft');
  await page.wait('document.body.innerText.includes("Draft saved.")');
  await page.click('button', 'Cancel editing');
  await page.wait('!document.querySelector("#action-heading")');
  await signOut(page);
  await page.wait('document.querySelector("#sign-in")');
  await fillSignIn(page, 'riley@beaconoffices.example', 'harbor-customer-1');
  await page.wait('document.body.innerText.includes("Riley") && !document.querySelector("#sign-in")');
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
  await page.navigate(server.url + '/#/harbor/orders');
  // A customer has the portal in place of the lists of the staff.
  await page.wait('document.body.innerText.includes("Nothing waits for you")');
  assert.equal(await page.evaluate('document.documentElement.scrollWidth <= 390'), true);
  assert.equal(await page.evaluate('Array.from(document.querySelectorAll("nav a")).some(a=>a.textContent.includes("Inventory"))'), false);
  const mobile = await page.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: false });
  fs.writeFileSync(path.join(appDir, 'screenshots', 'customer-portal-390.png'), Buffer.from(mobile.data, 'base64'));
  const unexpected = page.errors.filter(error => !(error.source === 'network' && /status of (401|422)/.test(error.text)));
  assert.equal(unexpected.length, 0, JSON.stringify(unexpected));
}, { waitMs: 12000 }));

test('J13b Typed dialog: receive goods has a quantity input and a labelled warehouse select; two bad fields show both messages', { timeout: 90000 }, () => withPage(async page => {
  const lin = await apiLogin(server.url, { email: 'lin@harborsupply.example', password: 'harbor-procurement-1', name: 'Lin' });
  const taylor = await apiLogin(server.url, { email: 'taylor@harborsupply.example', password: 'harbor-manager-1', name: 'Taylor' });
  // Several lines are received at the desk; the form is for one line. On some days the seed has no such
  // purchase, so Lin buys for a short order, and somebody who works in every warehouse takes it in.
  const kim = { email: 'kim@harborsupply.example', password: 'harbor-everywhere-1', name: 'Kim' };
  assert.equal((await command(server.url, await apiLogin(server.url, users.drew), 'memberships', '', 'create', { ...kim, role: 'warehouse' })).status, 200);
  const due = new Date(Date.now() + 10 * 86400000).toISOString().slice(0, 10);
  let id;
  for (const order of (await getApi(server.url, lin, 'orders?status=confirmed&pageSize=100')).body.items) {
    const bought = await command(server.url, lin, 'orders', order.id, 'purchase', { supplier: 'harbor-supplier-north', quantity: '3', cost: '10000', due });
    if (bought.status !== 200) continue;
    const made = bought.body.record;
    for (const [who, action, fields] of [[lin, 'submit'], [taylor, 'approve', { reason: 'Checked.' }], [lin, 'place']]) {
      const { status, body } = await command(server.url, who, 'purchases', made, action, fields);
      assert.equal(status, 200, JSON.stringify(body));
    }
    id = made;
    break;
  }
  assert.ok(id, 'a purchase to receive');
  await harborSignIn(page, server.url, kim, '/#/harbor/purchases/' + id);
  await page.wait('document.querySelector("#action-receive")');
  await page.click('#action-receive');
  await page.wait('document.querySelector("#field-quantity")');
  const labelOf = id => `(() => { const el = document.getElementById('${id}'); const by = el?.getAttribute('aria-labelledby'); return (el?.labels?.[0]?.textContent || (by && document.getElementById(by.split(' ')[0])?.textContent) || '').trim(); })()`;
  assert.match(await page.evaluate(labelOf('field-quantity')), /Quantity/);
  assert.equal(await page.evaluate('document.querySelector("#field-quantity").tagName'), 'INPUT');
  assert.match(await page.evaluate(labelOf('field-warehouse')), /Warehouse/);
  assert.notEqual(await page.evaluate('document.querySelector("#field-warehouse").getAttribute("type")'), 'text');
  await page.click('#field-quantity');
  await page.key('a', 2);
  await page.key('Backspace');
  await page.click('button', 'Review and submit');
  // One answer of the server carries both problems; each lands on its control and in the summary.
  await page.wait('document.querySelector("#command-form")?.innerText.includes("The form has 2 errors")');
  // The summary draws first; the messages under the controls follow a frame later.
  await page.wait('(() => { const t = document.querySelector("#command-form").innerText; return (t.match(/Quantity is required\\./g) || []).length === 2 && (t.match(/Reason and evidence is required\\./g) || []).length === 2; })()', 'both messages in the summary and under their controls');
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

test('J14 Harbor: lost acknowledgement reconciliation and retained-focus refresh failure', { timeout: 120000 }, () => withPage(async page => {
  await page.navigate(server.url + '/#/harbor/customers');
  await page.wait('document.querySelector("#sign-in")?.getAttribute("aria-busy") === null');
  await fillSignIn(page, 'morgan@harborsupply.example', 'harbor-sales-1');
  await page.wait('document.querySelector("table[aria-label=\\\"Customer list\\\"]")?.innerText.includes("Beacon Offices")');
  // H10: the customer form. A lost answer keeps the draft and the command ids, so Try again
  // gets the first outcome back from the server instead of creating a second customer.
  await page.click('#customer-new');
  await page.wait('!!document.querySelector("#customer-save")');
  const name = await fieldId(page, 'Name');
  await page.text(`#${name}`, 'One persisted customer');
  await page.text(`#${await fieldId(page, 'Organisation number')}`, '987654015');
  await page.text(`#${await fieldId(page, 'Contact email')}`, 'one@example.invalid');
  await page.send('Network.enable');
  await page.send('Network.setExtraHTTPHeaders', { headers: { 'X-Harbor-Fault': 'F03' } });
  await page.click('#customer-save');
  await page.wait('document.body.innerText.includes("connection was interrupted")');
  assert.equal(await page.evaluate(`document.querySelector('#${name}').value`), 'One persisted customer');
  await page.send('Network.setExtraHTTPHeaders', { headers: {} });
  await page.click('button', 'Try again');
  await page.wait('document.querySelector("#action-edit-site") && document.querySelector("h1")?.textContent === "One persisted customer"');
  await page.click('#action-edit-site');
  await page.wait('document.querySelector("#field-contact")');
  await page.text('#field-contact', 'Unsubmitted contact');
  await page.send('Network.emulateNetworkConditions', { offline: true, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });
  await page.wait('document.body.innerText.includes("Old data") || document.body.innerText.includes("Could not update") || document.body.innerText.includes("connection was interrupted")');
  assert.equal(await page.evaluate('document.querySelector("#field-contact").value'), 'Unsubmitted contact');
  assert.equal(await page.evaluate('document.activeElement.id'), 'field-contact');
  await page.send('Network.emulateNetworkConditions', { offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });
  await page.wait('!document.body.innerText.includes("Old data") && !document.body.innerText.includes("connection was interrupted")');
  assert.equal(await page.evaluate('document.activeElement.id'), 'field-contact');
  assert.equal(await page.evaluate('document.querySelector("#field-contact").value'), 'Unsubmitted contact');
  const missingReferences = await page.evaluate(`Array.from(document.querySelectorAll('[aria-labelledby],[aria-describedby]')).flatMap(element => ['aria-labelledby','aria-describedby'].flatMap(name => (element.getAttribute(name)||'').split(/\\s+/).filter(id=>id&&!document.getElementById(id))))`);
  assert.deepEqual(missingReferences, []);
  assert.equal(await page.evaluate('document.querySelectorAll("h1").length'), 1);
  const session = await apiLogin(server.url, users.morgan);
  const list = await getApi(server.url, session, 'customers?q=One%20persisted%20customer');
  assert.equal(list.body.total, 1);
  const unexpected = page.errors.filter(error => !(error.source === 'network' && /401|ERR_EMPTY_RESPONSE|ERR_INTERNET_DISCONNECTED|ERR_NETWORK_CHANGED|ERR_CONNECTION_CLOSED|ERR_FAILED/.test(error.text)));
  assert.deepEqual(unexpected, []);
}, { waitMs: 12000 }));

test('J15 Harbor: workflow draft uses the public visual builder', { timeout: 60000 }, () => withPage(async page => {
  await page.navigate(server.url + '/#/harbor/workflow-definitions/harbor-W01');
  await page.wait('document.querySelector("#sign-in")?.getAttribute("aria-busy") === null');
  await page.click('#demo-alex-harborsupply\\.example');
  assert.equal(await page.evaluate('document.querySelector("#login-email").value'), 'alex@harborsupply.example');
  await fillSignIn(page, 'alex@harborsupply.example', 'harbor-planner-1');
  await page.wait('document.querySelector("#action-edit")');
  await page.click('#action-edit');
  await page.wait('document.querySelector("#process-builder")');
  assert.equal(await page.evaluate('!!document.querySelector("textarea#field-nodes")'), false);
  assert.match(await page.evaluate('document.querySelector("#process-builder").innerText'), /Input|input/);
  fs.mkdirSync(path.join(appDir, 'screenshots'), { recursive: true });
  const screenshot = await page.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: false });
  fs.writeFileSync(path.join(appDir, 'screenshots', 'workflow-builder-1024.png'), Buffer.from(screenshot.data, 'base64'));
  const unexpected = page.errors.filter(error => !(error.source === 'network' && /401/.test(error.text)));
  assert.deepEqual(unexpected, []);
}, { waitMs: 12000 }));

test('J16 Harbor: changed permissions remove open content and do not restore an unauthorized editor', { timeout: 90000 }, async () => {
  const own = await startHarbor();
  const page = await browser({ waitMs: 12000 });
  try {
    await page.navigate(own.url + '/#/harbor/customers/harbor-customer-beacon');
    await page.wait('document.querySelector("#sign-in")?.getAttribute("aria-busy") === null');
    await fillSignIn(page, 'morgan@harborsupply.example', 'harbor-sales-1');
    await page.wait('document.querySelector("#action-edit-site")');
    await page.click('#action-edit-site');
    await page.wait('document.querySelector("#field-contact")');
    await page.text('#field-contact', 'Private contact draft');
    const session = await fetch(own.url + '/api/v1/session', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Harbor-Request': '1' }, body: JSON.stringify({ email: 'drew@harborsupply.example', password: 'harbor-admin-1', org: 'harbor' }) });
    const cookie = session.headers.get('set-cookie').split(';')[0];
    const membership = await (await fetch(own.url + '/api/v1/memberships/harbor-membership-morgan', { headers: { cookie } })).json();
    const changed = await fetch(own.url + '/api/v1/memberships/harbor-membership-morgan/commands', {
      method: 'POST', headers: { cookie, 'Content-Type': 'application/json', 'X-Harbor-Request': '1', 'Idempotency-Key': 'browser-narrow-permission' },
      body: JSON.stringify({ id: 'browser-narrow-permission', action: 'change-role', revision: membership.record.revision, fields: { role: 'supplier', scope: 'harbor-supplier-north', reason: 'Change to a scoped external membership' } })
    });
    assert.equal(changed.status, 200, await changed.text());
    await page.wait('document.querySelector("#sign-in")');
    assert.equal(await page.evaluate('document.body.innerText.includes("Beacon Offices")'), false);
    assert.equal(await page.evaluate('!!document.querySelector("#field-contact")'), false);
    await fillSignIn(page, 'morgan@harborsupply.example', 'harbor-sales-1');
    // Deviation from today's text "This record is unavailable": a supplier lacks sales.read, so the
    // address is now No access (H7: a typed address the role may not open shows the permission).
    await page.wait('!document.querySelector("#sign-in") && (document.body.innerText.includes("This record is unavailable") || document.body.innerText.includes("No access"))');
    assert.equal(await page.evaluate('!!document.querySelector("#field-contact")'), false);
    assert.equal(await page.evaluate('document.body.innerText.includes("Beacon Offices")'), false);
    const unexpected = page.errors.filter(error => !(error.source === 'network' && /401|403|404/.test(error.text)));
    assert.deepEqual(unexpected, []);
  } finally { await page.close(); await own.close(); }
});
