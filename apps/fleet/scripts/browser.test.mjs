// Fleet browser cases (COMMON 4.3). One server (small seed, fixed clock) and one browser for the file.
// F5: C1 sign in, C2 deep link and sign out, C3 route sweep (the app signs in and shows orders and
// vehicles), C4 lists, C1b the "Switch demo user" menu (COMMON 1.5), C12 empty and failed, C13a a typed
// search survives a 401 and a new sign-in.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, gone, goto, signIn, checkPage, problems, dayAt, tagAt, loseAnswer } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/api/health').catch(() => {});
  page = await browser({ waitMs: 20000 });
  // The app picks Norwegian from navigator.language on a first visit; pin English so a machine
  // whose browser speaks Norwegian does not change the texts the cases wait for (C9 switches on purpose).
  try { await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US' }); } catch { /* an old browser: the cases then run in its language */ }
}, { timeout: 560000 });

after(async () => {
  const within = (work, ms) => Promise.race([work, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

// What a 401 on the first session check, or a refused sign-in, writes to the console.
const expectedRefusals = /status of 40[13]|Failed to load resource/;

const signOut = async () => {
  await page.click('button[aria-label="Sign out"]');
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
};

test('C1 sign in: a wrong password stays on the form, the right one opens the app', { timeout: 60000 }, async () => {
  await goto(page, server.url + '/');
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
  await see(page, 'Ada Admin · Administrator');
  await see(page, 'Ola Hansen');

  await page.click('button', 'Ada Admin · Administrator');
  assert.equal(await page.evaluate('document.querySelector("#sign-in-email").value'), people.ada.email, 'one click fills the email');
  await page.click('input[type=password]');
  await page.send('Input.insertText', { text: 'not-the-password' });
  await page.click('#sign-in');
  await see(page, 'Email or password is wrong.');
  assert.equal(await page.evaluate('document.querySelector("#sign-in-email").value'), people.ada.email, 'the email is kept');

  await page.evaluate('(() => { const p = document.querySelector("input[type=password]"); p.focus(); p.select(); })()');
  await page.send('Input.insertText', { text: people.ada.password });
  await page.click('#sign-in');
  await page.wait('!document.querySelector("#sign-in-email")', 'the sign-in form to go');
  await see(page, people.ada.name);
  await see(page, 'Dashboard');
  assert.deepEqual(problems(page, expectedRefusals), []);

  const session = await api(server.url, await apiSignIn(server.url, people.ada), 'GET', '/api/session');
  assert.equal(session.body.name, people.ada.name);
  assert.ok(session.body.permissions.includes('audit.read'));
});

test('C2 deep link and sign out: the address survives sign-in, Back shows no data after sign-out', { timeout: 60000 }, async () => {
  await signIn(page, server.url, people.ada);
  await signOut();
  // F8: the deep link is an order's own address.
  const failed = await api(server.url, await apiSignIn(server.url, people.ada), 'GET', '/api/orders?status=failed&window=all&pageSize=1');
  assert.equal(failed.status, 200);
  const order = failed.body.items[0];
  await goto(page, server.url + `/orders/${order.id}`);
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form on a deep link');
  await page.text('#sign-in-email', people.ada.email);
  await page.click('input[type=password]');
  await page.send('Input.insertText', { text: people.ada.password });
  await page.click('#sign-in');
  await page.wait('!document.querySelector("#sign-in-email")', 'the sign-in form to go');
  await page.wait(`location.pathname === "/orders/${order.id}"`, 'the deep link address kept');
  await page.wait(`Array.from(document.querySelectorAll("h1")).some(h => h.textContent.includes(${JSON.stringify(order.number)}))`, 'the order heading');

  await signOut();
  await page.send('Runtime.evaluate', { expression: 'history.back()' });
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form after Back');
  assert.ok(!(await page.evaluate('document.body.innerText.includes("NF-1")')), 'no order data after sign-out');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('C3 route sweep: the app signs in and shows orders and vehicles', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  const orders = await api(server.url, cookie, 'GET', '/api/orders?pageSize=25');
  const vehicles = await api(server.url, cookie, 'GET', '/api/vehicles?pageSize=25');
  assert.equal(orders.status, 200);
  assert.equal(vehicles.status, 200);
  assert.ok(orders.body.total > 0 && vehicles.body.total > 0);

  await signIn(page, server.url, people.ada);
  await see(page, people.ada.name);
  const firstOrder = orders.body.items[0].number;
  const firstPlate = vehicles.body.items[0].plate;
  const firstRoute = (await api(server.url, cookie, 'GET', '/api/routes?pageSize=1')).body.items[0];
  const firstCustomer = (await api(server.url, cookie, 'GET', '/api/customers?pageSize=1')).body.items[0];
  const routes = [
    ['/', 'Dashboard', null],
    ['/orders', 'Orders', firstOrder],
    ['/routes', 'Routes', firstRoute.code],
    [`/routes/${firstRoute.id}`, firstRoute.code, 'Stops in sequence'],
    [`/routes/${firstRoute.id}/sequence`, `Stop sequence of ${firstRoute.code}`, 'Unplanned orders of the day'],
    ['/customers', 'Customers', firstCustomer.number],
    [`/customers/${firstCustomer.id}`, firstCustomer.name, 'Site addresses'],
    ['/customers/new', 'New customer', null],
    ['/vehicles', 'Vehicles', firstPlate],
    ['/exceptions', 'Exceptions', null],
    ['/settings', 'Settings', null],
    ['/no-such-page', 'Page not found', null],
  ];
  const failures = [];
  for (const [route, heading, expected] of routes) {
    await goto(page, server.url + route);
    await page.wait(`Array.from(document.querySelectorAll("h1")).some(h => h.textContent.includes(${JSON.stringify(heading)}))`, `the heading ${heading} on ${route}`);
    if (expected) await see(page, expected);
    // Data drawn, no error state.
    // (A route's own state is also called "Loading", so the route pages are asked for a busy marker instead of the word.)
    await page.wait(route.startsWith('/routes') ? '!document.querySelector("[aria-busy=true]")' : '!document.body.innerText.includes("Loading")', `${route} to finish loading`);
    const alerts = await page.evaluate('Array.from(document.querySelectorAll("[role=alert]")).map(e => e.textContent.trim())');
    if (alerts.length) failures.push(`${route}: alert ${alerts.join(' | ')}`);
    for (const issue of await checkPage(page)) failures.push(`${route}: ${issue}`);
  }
  assert.deepEqual(failures, []);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// Finds the first element of `selector` whose accessible name matches `pattern`, tags it and clicks it.
async function pressMatching(selector, pattern) {
  await page.wait(`Array.from(document.querySelectorAll(${JSON.stringify(selector)})).some(e => ${pattern}.test(e.getAttribute('aria-label') || e.textContent))`, `${selector} ${pattern}`);
  await page.evaluate(`(() => { document.querySelectorAll('[data-probe]').forEach(e => e.removeAttribute('data-probe')); Array.from(document.querySelectorAll(${JSON.stringify(selector)})).find(e => ${pattern}.test(e.getAttribute('aria-label') || e.textContent)).setAttribute('data-probe', '1'); })()`);
  await page.click('[data-probe="1"]');
}

const address = () => page.evaluate('location.pathname + location.search');

test('C4 list: search, sort, filter, window, the address carries them, reload keeps them, the export link downloads', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  await signIn(page, server.url, people.ada, '/orders');
  const defaultTotal = (await api(server.url, cookie, 'GET', '/api/orders?pageSize=1')).body.total;

  // The window line and the "All dates" link (plan 6.2).
  await see(page, 'Showing orders due in the last 90 days');
  await see(page, 'All dates');
  await page.click('button', 'All dates');
  await page.wait('location.search.includes("window=all")', 'window=all in the address');
  await gone(page, 'Showing orders due in the last 90 days');
  const allTotal = (await api(server.url, cookie, 'GET', '/api/orders?pageSize=1&window=all')).body.total;
  assert.ok(allTotal >= defaultTotal);
  await see(page, String(allTotal));

  // A filter (the address carries it), page 2 and a sort.
  await goto(page, server.url + '/orders?status=failed&window=all');
  const failed = (await api(server.url, cookie, 'GET', '/api/orders?pageSize=1&window=all&status=failed')).body.total;
  assert.ok(failed > 0, 'the seed has failed orders');
  await see(page, String(failed));
  await pressMatching('button', /^\s*Number\s*$/);
  await page.wait('location.search.includes("sort=number")', 'sort=number in the address');
  assert.ok((await address()).includes('status=failed'), 'the filter stays in the address');
  await page.wait(`document.querySelector('table, [role=table], [role=grid]')?.innerText.includes('Failed')`, 'failed rows');

  // Reload keeps the filter and the sort.
  const before = await address();
  await goto(page, server.url + before);
  await page.wait('document.body.innerText.includes("Failed")', 'rows after reload');
  const after = await address();
  assert.ok(after.includes('status=failed') && after.includes('sort=number'), `reload kept the query: ${after}`);

  // Search, with a text that finds nothing and one that finds an order.
  const first = (await api(server.url, cookie, 'GET', '/api/orders?pageSize=1&window=all&status=failed&sort=number&dir=asc')).body.items[0];
  await page.text('input[id$="-search"]', first.number);
  await page.wait(`location.search.includes("search=${first.number}")`, 'the search in the address');
  await see(page, first.number);

  // Page 2 of the whole list.
  await goto(page, server.url + '/orders?window=all&size=25');
  await pressMatching('button', /^(Next page|Neste side)/);
  await page.wait('location.search.includes("page=2")', 'page=2 in the address');

  // The export link answers CSV with total + 1 lines and the address does not change.
  await goto(page, server.url + '/orders?status=failed&window=all');
  const href = await page.evaluate(`(document.querySelector('#export-csv') || {}).href || null`);
  assert.ok(href && href.includes('/api/orders/export.csv') && href.includes('status=failed'), `export link: ${href}`);
  const file = await fetch(href, { headers: { Cookie: cookie } });
  assert.match(file.headers.get('content-type'), /^text\/csv/);
  assert.equal((await file.text()).replace(/^﻿/, '').trim().split('\n').length, failed + 1);

  // Vehicles keep their filter in the address too.
  await goto(page, server.url + '/vehicles?status=in_service');
  const vehicles = (await api(server.url, cookie, 'GET', '/api/vehicles?pageSize=1&status=in_service')).body.total;
  await see(page, String(vehicles));
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('C1b switch demo user: the user menu signs in as another demo user and keeps the address when it may', { timeout: 60000 }, async () => {
  await signIn(page, server.url, people.ada, '/vehicles');
  await see(page, people.ada.name);
  await pressMatching('button', /^Switch demo user$/);
  await pressMatching('[role=menuitem]', /Ola Hansen/);
  await see(page, people.ola.name);
  // A driver may not open vehicles: the switch goes to the driver's home, not to No access.
  await page.wait('location.pathname === "/my-route"', 'the driver landing on the run sheet');
  await pressMatching('button', /^Switch demo user$/);
  await pressMatching('[role=menuitem]', /Dana Dispatcher/);
  await see(page, people.dana.name);
  await goto(page, server.url + '/orders');
  const session = await page.evaluate(`fetch('/api/session').then(r => r.json()).then(s => s.email)`);
  assert.equal(session, people.dana.email);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('C12 empty and failed: no hits show the empty state, offline shows the failure with old rows, online retry works', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.ada, '/orders?window=all');
  await see(page, 'Orders');
  await page.wait(`document.querySelectorAll('table tbody tr, [role=row]').length > 2`, 'rows');
  await page.text('input[id$="-search"]', 'zzzz-nothing-matches');
  // The table says what Table.noMatchState says, with its clear action, when a search or filter is active.
  await see(page, 'No orders match');
  assert.deepEqual(await checkPage(page), []);
  await pressMatching('button', /^\s*Clear search and filters\s*$/);
  await gone(page, 'No orders match');
  await page.wait(`document.querySelectorAll('table tbody tr, [role=row]').length > 2`, 'rows after clearing the search');

  // Offline: the next request fails, the rows already shown stay, and a retry is offered.
  const rowsBefore = await page.evaluate(`document.querySelectorAll('table tbody tr, [role=row]').length`);
  await page.setOffline(true);
  await pressMatching('button', /^\s*Refresh\s*$/);
  await page.wait(`/retry|try again/i.test(document.body.innerText)`, 'a retry offer');
  assert.ok(await page.evaluate(`document.querySelectorAll('table tbody tr, [role=row]').length`) >= Math.min(rowsBefore, 3), 'the old rows stay');
  await page.setOffline(false);
  await pressMatching('button', /retry|try again/i);
  await page.wait(`!/retry|try again/i.test(document.body.innerText)`, 'the failure to go after the retry');
  await page.wait(`document.querySelectorAll('table tbody tr, [role=row]').length > 2`, 'rows after the retry');
  assert.deepEqual(await checkPage(page), []);
});

test('C13a session ended: a typed search survives a 401 and a new sign-in', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  const first = (await api(server.url, cookie, 'GET', '/api/orders?pageSize=1&window=all&sort=number&dir=asc')).body.items[0];
  await signIn(page, server.url, people.ada, '/orders?window=all');
  await page.wait(`!!document.querySelector('input[id$="-search"]')`, 'the search field');
  await page.text('input[id$="-search"]', first.number);
  await page.wait(`location.search.includes("search=${first.number}")`, 'the search in the address');
  // The session ends behind the page's back; the next action meets a 401.
  await page.send('Network.deleteCookies', { name: 'fleet_session', url: server.url });
  await pressMatching('button', /^\s*Refresh\s*$/);
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form after the 401');
  await see(page, 'Your session has ended. Sign in again.');
  await page.text('#sign-in-email', people.ada.email);
  await page.click('input[type=password]');
  await page.send('Input.insertText', { text: people.ada.password });
  await page.click('#sign-in');
  await page.wait('!document.querySelector("#sign-in-email")', 'the sign-in form to go');
  await page.wait(`location.pathname === "/orders" && location.search.includes("search=${first.number}")`, 'the same page and search');
  assert.equal(await page.evaluate(`document.querySelector('input[id$="-search"]').value`), first.number, 'the typed text is still there');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('F8 order page: tracking, proof picture, hold then Undo, the delivery note, a new attempt with pickers, the row menu, another depot is refused', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const find = async (query) => (await api(server.url, cookie, 'GET', `/api/orders?window=all&pageSize=1&${query}`)).body.items[0];
  const delivered = await find('q=NF-100007');
  assert.equal(delivered.number, 'NF-100007');
  const target = await find('status=new&depot=1&sort=number&dir=desc');

  await signIn(page, server.url, people.dana, `/orders/${delivered.id}`);
  await page.wait(`Array.from(document.querySelectorAll("h1")).some(h => h.textContent.includes("NF-100007"))`, 'the order heading');
  // Tracking: four entries or more, newest first.
  await pressMatching('[role=tab]', /Tracking/);
  await page.wait(`document.querySelectorAll('#order-tracking li, [id^="order-tracking"] li').length >= 4`, 'four tracking entries');
  const server_ = await api(server.url, cookie, 'GET', `/api/orders/${delivered.id}`);
  const times = server_.body.tracking.map(e => e.at);
  assert.ok(times.length >= 4 && times.every((t, i) => i === 0 || times[i - 1] >= t), 'tracking is newest first');
  // Proof: a picture that loaded.
  await pressMatching('[role=tab]', /Proof/);
  await page.wait(`Array.from(document.querySelectorAll('img.proof-picture')).some(i => i.complete && i.naturalWidth > 0)`, 'the proof picture');
  assert.deepEqual(await checkPage(page), []);

  // Hold, then Undo leaves the order new.
  await goto(page, server.url + `/orders/${target.id}`);
  await page.wait(`!!document.querySelector('#order-hold')`, 'the hold button');
  await page.click('#order-hold');
  await see(page, 'is on hold');
  assert.equal((await api(server.url, cookie, 'GET', `/api/orders/${target.id}`)).body.status, 'on_hold');
  await pressMatching('button', /^\s*Undo\s*$/);
  await page.wait(`!!document.querySelector('#order-hold')`, 'the hold button again after Undo');
  assert.equal((await api(server.url, cookie, 'GET', `/api/orders/${target.id}`)).body.status, 'new');

  // The delivery note: no navigation, the order's numbers, and the print button is hidden under print media.
  await goto(page, server.url + `/print/delivery-note/${delivered.id}`);
  await page.wait(`!!document.querySelector('#delivery-note')`, 'the delivery note');
  await see(page, 'NF-100007');
  assert.equal(await page.evaluate(`!!document.querySelector('nav, [role=navigation], aside')`), false, 'no navigation on the note');
  await page.send('Emulation.setEmulatedMedia', { media: 'print' });
  assert.equal(await page.evaluate(`getComputedStyle(document.querySelector('#print-now').parentElement).display`), 'none', 'the print button is hidden when printing');
  await page.send('Emulation.setEmulatedMedia', { media: '' });

  // A new attempt: the dialog suggests a day and the order's window in two pickers; confirming
  // makes the order new again with one more attempt.
  const failedOrder = await find('status=failed&depot=1');
  assert.ok(failedOrder, 'a failed Oslo order in the seed');
  const before_ = (await api(server.url, cookie, 'GET', `/api/orders/${failedOrder.id}`)).body;
  await goto(page, server.url + `/orders/${failedOrder.id}`);
  await page.wait(`!!document.querySelector('#order-reattempt')`, 'the new attempt button');
  await page.click('#order-reattempt');
  await page.wait(`!!document.querySelector('[id^="reattempt-day"]')`, 'the day picker in the dialog');
  await page.wait(`['reattempt-day', 'reattempt-from', 'reattempt-to'].every(p => Array.from(document.querySelectorAll('input[id^="' + p + '"]')).some(i => i.value.trim() !== ''))`, 'the day and window filled in');
  await pressMatching('button', /Create the new attempt/);
  await see(page, 'New attempt: ' + failedOrder.number);
  const after_ = (await api(server.url, cookie, 'GET', `/api/orders/${failedOrder.id}`)).body;
  assert.equal(after_.status, 'new');
  assert.equal(after_.attempts, before_.attempts + 1);

  // The orders list's row menu opens the order.
  await goto(page, server.url + '/orders?search=NF-100007&window=all');
  await page.wait(`document.querySelectorAll('tbody button[aria-haspopup]').length === 1`, 'one row with its menu');
  await page.click('tbody button[aria-haspopup]');
  assert.equal(await page.evaluate(`Array.from(document.querySelectorAll('[role=menuitem]')).every(e => e.matches('a[href]'))`), true, 'every entry is a link that can open in a new tab');
  await pressMatching('[role=menuitem]', /^\s*Open\s*$/);
  await page.wait(`location.pathname === "/orders/${delivered.id}"`, 'the order opened from the row menu');
  await page.wait('document.activeElement !== document.body', 'the focus in the new page, not lost with the menu');

  // A dispatcher of another depot (Bjørn: Bergen, Stavanger) is refused with the depot message.
  const bjorn = await api(server.url, '', 'POST', '/api/session', { email: 'bjorn@fleet.test', password: 'fleet-dispatcher-2' });
  const refused = await api(server.url, bjorn.cookie, 'POST', `/api/orders/${target.id}/hold`, { version: 1 });
  assert.equal(refused.status, 403);
  assert.match(refused.body.message, /depot/i);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// F9, the order form. Types into a field and leaves it (a picker or number commits on blur).
async function typeField(selector, value) {
  await page.text(selector, value);
  await page.key('Tab');
}

// Chooses a customer with the server search; the form then fills in the address, the window and
// (for a pharmacy) the delivery code of the customer's latest order.
async function chooseCustomer(search) {
  await page.click('#order-customer');
  await page.wait(`!!document.querySelector('#order-customer-search')`, 'the customer search box');
  await page.text('#order-customer-search', search);
  await page.wait(`!!document.querySelector('#order-customer-opt-0') && document.querySelector('#order-customer-opt-0').textContent.includes(${JSON.stringify(search)})`, `the hit ${search}`);
  await page.click('#order-customer-opt-0');
  await page.wait(`/Oslo/.test(document.querySelector('#order-address').textContent)`, 'the address of the latest order');
}

// The fields every valid order needs, after the customer: a day (the server's clock says 13 Dec), a weight, a reference.
async function fillOrder(reference, day = dayAt(1)) {
  await typeField('#order-due-date', day);
  await typeField('#order-weight', '12');
  await page.text('#order-reference', reference);
}

const orderIdsFor = async (cookie, text) => (await api(server.url, cookie, 'GET', `/api/orders?window=all&pageSize=50&q=${encodeURIComponent(text)}`)).body;
const bodyOf = (detail, patch = {}) => ({
  version: detail.version, customerId: detail.customerId, addressId: detail.address.id, recipientName: detail.recipientName, recipientPhone: detail.recipientPhone,
  language: detail.language, service: detail.service, dueOn: detail.dueOn, windowFromMin: detail.windowFromMin, windowToMin: detail.windowToMin,
  priority: detail.priority, weightG: detail.weightG, volumeL: detail.volumeL, parcels: detail.parcels, cooled: detail.cooled, needsTailLift: detail.needsTailLift,
  podRequired: detail.podRequired, codeRequired: detail.codeRequired, codMinor: detail.codMinor, priceMinor: detail.priceMinor, reference: detail.reference,
  instructions: detail.instructions, ...patch,
});

test('C5 create: an empty form shows the summary, a rule only the server knows lands on its field, success opens the order with a toast', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const before_ = (await orderIdsFor(cookie, 'C5 Nordlys AS')).total;
  await signIn(page, server.url, people.dana, '/orders/new');
  await page.wait('!!document.querySelector("#order-form")', 'the order form');
  await page.click('#form-save');
  await page.wait(`document.querySelector('#order-form').innerText.includes('The form has')`, 'the error summary');
  await see(page, 'Customer: Required');
  await see(page, 'Due date: Required');
  await see(page, 'Weight (kg): Required');

  await chooseCustomer('Alfatorget');
  await fillOrder('C5 Nordlys AS', dayAt(-12));
  await page.click('#form-save');
  // The server's date is 13 Dec; the browser's clock is not asked.
  await page.wait(`document.querySelector('#order-form').innerText.includes('The due date is in the past')`, 'the server message on the due date');
  assert.equal((await orderIdsFor(cookie, 'C5 Nordlys AS')).total, before_, 'a refused save writes nothing');

  await typeField('#order-due-date', dayAt(1));
  await page.click('#form-save');
  await page.wait('/^\\/orders\\/\\d+$/.test(location.pathname)', 'the new order opened');
  await see(page, 'Order created');
  const made = await orderIdsFor(cookie, 'C5 Nordlys AS');
  assert.equal(made.total, before_ + 1);
  const detail = (await api(server.url, cookie, 'GET', `/api/orders/${made.items[0].id}`)).body;
  assert.equal(detail.status, 'new');
  assert.equal(detail.dueOn, dayAt(1));
  assert.equal(detail.weightG, 12000);
  assert.equal(detail.codeRequired, true, 'a pharmacy gets a delivery code');
  await see(page, detail.number);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('C6 conflict: a save over someone else\'s change shows both versions, keeps the draft, and saves the merged value', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const target = (await api(server.url, cookie, 'GET', '/api/orders?window=all&pageSize=1&status=new&depot=1&sort=number&dir=asc')).body.items[0];
  await signIn(page, server.url, people.dana, `/orders/${target.id}/edit`);
  await page.wait(`!!document.querySelector('#order-instructions') && document.querySelector('#order-reference').value !== ''`, 'the loaded form');
  await page.text('#order-instructions', 'C6 mine');
  // Another user changes the same field and a different one.
  const mats = await apiSignIn(server.url, people.mats);
  const current = (await api(server.url, mats, 'GET', `/api/orders/${target.id}`)).body;
  assert.equal((await api(server.url, mats, 'PUT', `/api/orders/${target.id}`, bodyOf(current, { instructions: 'C6 theirs', parcels: current.parcels + 1 }))).status, 200);
  await page.click('#form-save');
  await page.wait(`!!document.querySelector('#order-conflict-view')`, 'the conflict view');
  await see(page, 'C6 theirs');
  await see(page, 'C6 mine');
  assert.equal(await page.evaluate(`document.querySelector('#order-instructions').value`), 'C6 mine', 'the draft is kept');
  await pressMatching('button', /Use all yours/);
  await pressMatching('button', /Apply resolved values/);
  await see(page, 'Your choices are in the form');
  await page.wait('document.activeElement?.id === "form-save"', 'the focus on the next step, not lost with the resolver');
  await page.click('#form-save');
  await page.wait(`location.pathname === "/orders/${target.id}"`, 'the saved order');
  await see(page, 'Order saved');
  const saved = (await api(server.url, cookie, 'GET', `/api/orders/${target.id}`)).body;
  assert.equal(saved.instructions, 'C6 mine');
  assert.equal(saved.parcels, current.parcels + 1, 'their other change is kept');
  assert.equal(saved.version, current.version + 2, 'their save and ours');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('C6 conflict: their new address comes in when the draft never touched it, and the order is not sent to the old one', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const target = (await api(server.url, cookie, 'GET', '/api/orders?window=all&pageSize=2&status=new&depot=1&sort=number&dir=asc')).body.items[1];
  await signIn(page, server.url, people.dana, `/orders/${target.id}/edit`);
  await page.wait(`!!document.querySelector('#order-instructions') && document.querySelector('#order-reference').value !== ''`, 'the loaded form');
  await page.text('#order-instructions', 'C6 address');
  const mats = await apiSignIn(server.url, people.mats);
  const current = (await api(server.url, mats, 'GET', `/api/orders/${target.id}`)).body;
  const moved = bodyOf(current);
  delete moved.addressId;
  moved.newAddress = { street: 'Flytteveien 9', postalCode: current.address.postalCode, label: '' };
  const theirs = await api(server.url, mats, 'PUT', `/api/orders/${target.id}`, moved);
  assert.equal(theirs.status, 200, JSON.stringify(theirs.body));
  assert.notEqual(theirs.body.address.id, current.address.id);
  await page.click('#form-save');
  await see(page, 'The latest version is taken in.');
  // fleet-f2-2: the notice stands above the form, the button that was pressed far below it
  await page.wait('(e => e && document.activeElement === e && e.getBoundingClientRect().top >= 0 && e.getBoundingClientRect().bottom <= innerHeight)(document.querySelector("#order-merged"))', 'the notice in view with the focus');
  await page.wait(`document.querySelector('#order-address').textContent.includes('Flytteveien 9')`, 'their address in the form');
  await page.click('#form-save');
  await page.wait(`location.pathname === "/orders/${target.id}"`, 'the saved order');
  const saved = (await api(server.url, cookie, 'GET', `/api/orders/${target.id}`)).body;
  assert.equal(saved.address.street, 'Flytteveien 9', 'their address is kept');
  assert.equal(saved.instructions, 'C6 address');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('C7 one write: two presses on Save and two submits create one order', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  await signIn(page, server.url, people.dana, '/orders/new');
  await page.wait('!!document.querySelector("#order-form")', 'the order form');
  await chooseCustomer('Alfatorget');
  await fillOrder('C7 once only');
  await page.evaluate(`(() => { const b = document.querySelector('#form-save'); b.click(); b.click(); document.querySelector('#order-form').requestSubmit?.(); })()`);
  await page.wait('/^\\/orders\\/\\d+$/.test(location.pathname)', 'the new order opened');
  await see(page, 'Order created');
  assert.equal((await orderIdsFor(cookie, 'C7 once only')).total, 1);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('F9 order form: the language switches with the draft kept, a postal code outside the depot lands on its field, edit and duplicate, leaving asks first, another depot is refused', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  await signIn(page, server.url, people.dana, '/orders/new');
  await page.wait('!!document.querySelector("#order-form")', 'the order form');
  await page.text('#order-reference', 'F9 Halvferdig');
  await page.text('#order-recipient', 'Kari Nordmann');
  await page.click('#language-toggle');
  await page.wait(`document.querySelector('#order-form').innerText.includes('Referanse') && document.querySelector('#order-form').innerText.includes('Kunde')`, 'Norwegian labels');
  assert.equal(await page.evaluate(`document.querySelector('#order-reference').value`), 'F9 Halvferdig');
  assert.equal(await page.evaluate(`document.querySelector('#order-recipient').value`), 'Kari Nordmann');
  await page.click('#language-toggle');
  await page.wait(`document.querySelector('#order-form').innerText.includes('Reference')`, 'English labels again');

  // A new recipient address outside the depot's areas: the message is on the postal code.
  await chooseCustomer('Alfatorget');
  await fillOrder('F9 Ny adresse');
  await page.click('#order-address');
  await pressMatching('[role=option]', /New recipient address/);
  await page.wait(`!!document.querySelector('#order-postal-code')`, 'the new address fields');
  await page.text('#order-street', 'Utenfor 1');
  await page.text('#order-postal-code', '0100');
  await page.click('#form-save');
  await page.wait(`document.querySelector('#order-form').innerText.includes('does not deliver to 0100')`, 'the postal code message');
  assert.equal((await orderIdsFor(cookie, 'F9 Ny adresse')).total, 0);
  await page.text('#order-postal-code', '0350');
  await page.click('#form-save');
  await page.wait('/^\\/orders\\/\\d+$/.test(location.pathname)', 'the order opened');
  const made = (await orderIdsFor(cookie, 'F9 Ny adresse')).items[0];
  const detail = (await api(server.url, cookie, 'GET', `/api/orders/${made.id}`)).body;
  assert.equal(detail.address.kind, 'recipient');
  assert.equal(detail.address.postalCode, '0350');

  // The order page has Edit and Duplicate; the duplicate opens filled in for a later day.
  await page.wait(`!!document.querySelector('#order-duplicate') && !!document.querySelector('#order-edit')`, 'Edit and Duplicate on the order page');
  await page.click('#order-duplicate');
  await page.wait(`location.pathname === "/orders/${made.id}/duplicate" && document.querySelector('#order-reference')?.value === ${JSON.stringify(detail.reference)}`, 'the duplicate form filled in');
  await see(page, 'Duplicate order ' + detail.number);

  // Leaving a form with unsaved changes asks first; Stay keeps the draft, Leave goes.
  await page.text('#order-reference', 'F9 not saved');
  await pressMatching('a', /^\s*Vehicles\s*$/);
  await see(page, 'Leave without saving');
  await pressMatching('button', /^\s*Stay\s*$/);
  assert.equal(await page.evaluate(`document.querySelector('#order-reference').value`), 'F9 not saved');
  await pressMatching('a', /^\s*Vehicles\s*$/);
  await pressMatching('button', /^\s*Leave\s*$/);
  await page.wait(`location.pathname === "/vehicles"`, 'the vehicles page after Leave');
  assert.equal((await orderIdsFor(cookie, 'F9 not saved')).total, 0);

  // The row menu of the list has Edit and Duplicate.
  await goto(page, server.url + `/orders?search=${detail.number}&window=all`);
  await page.wait(`document.querySelectorAll('tbody button[aria-haspopup]').length === 1`, 'one row with its menu');
  await page.click('tbody button[aria-haspopup]');
  await pressMatching('[role=menuitem]', /^\s*Edit\s*$/);
  await page.wait(`location.pathname === "/orders/${made.id}/edit"`, 'the edit form from the row menu');

  // A dispatcher of another depot, and a viewer, cannot create an order of this depot.
  const bjorn = await api(server.url, '', 'POST', '/api/session', { email: 'bjorn@fleet.test', password: 'fleet-dispatcher-2' });
  const body = bodyOf(detail);
  delete body.version;
  assert.equal((await api(server.url, bjorn.cookie, 'POST', '/api/orders', body)).status, 403);
  const vera = await apiSignIn(server.url, people.vera);
  assert.equal((await api(server.url, vera, 'POST', '/api/orders', body)).status, 403);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// F10, routes: the list filtered to rule violations, the route page with a refused move, and the run sheet.
test('F10 routes: violations filter, a refused move shows the server\'s message and keeps the status, the run sheet lists the stops in reverse', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const bad = await api(server.url, cookie, 'GET', '/api/routes?violations=yes&pageSize=100');
  assert.equal(bad.status, 200);
  assert.ok(bad.body.total > 0 && bad.body.total <= 100, 'the seed has routes with a hard violation');

  // The list: every row of the filtered list carries a violation badge, and the filter is in the address.
  await signIn(page, server.url, people.dana, '/routes?violations=yes');
  await page.wait(`document.querySelectorAll('tbody tr').length > 0`, 'rows of the filtered list');
  await page.wait(`document.querySelectorAll('tbody tr').length === ${bad.body.total}`, 'as many rows as the server counts');
  assert.equal(await page.evaluate(`Array.from(document.querySelectorAll('tbody tr')).every(r => /violation/i.test(r.textContent))`), true, 'every row has a violation badge');
  assert.match(await address(), /violations=yes/);
  const all = await api(server.url, cookie, 'GET', '/api/routes?pageSize=100');
  assert.ok(all.body.total > bad.body.total, 'the unfiltered list has more routes');
  await goto(page, server.url + '/routes?violations=no');
  await page.wait(`document.querySelectorAll('tbody tr').length > 0 && !Array.from(document.querySelectorAll('tbody tr')).some(r => /violation/i.test(r.textContent))`, 'no violation badge when none are asked for');

  // The route page: today's -11 is published and its shift is not confirmed, so loading is refused.
  const code = `OSL-${tagAt(0)}-11`;
  const route = (await api(server.url, cookie, 'GET', `/api/routes?q=${code}&window=all`)).body.items[0];
  assert.equal(route.code, code);
  assert.equal(route.status, 'published');
  await goto(page, server.url + `/routes/${route.id}`);
  await page.wait(`Array.from(document.querySelectorAll("h1")).some(h => h.textContent.includes(${JSON.stringify(code)}))`, 'the route heading');
  await see(page, 'Stops in sequence');
  assert.deepEqual(await checkPage(page), []);
  // The server's own refusal, asked for directly first: the confirm dialog's own text also mentions a bay and a shift,
  // so the case waits for this exact message, not for those words.
  const direct = await api(server.url, cookie, 'POST', `/api/routes/${route.id}/status`, { to: 'loading', version: route.version });
  assert.equal(direct.status, 409);
  await pressMatching('button', /^\s*Start loading\b/);
  await page.wait(`!!document.querySelector('[role=dialog], [role=alertdialog], dialog[open]')`, 'the confirm dialog');
  await pressMatching('[role=dialog] button, [role=alertdialog] button, dialog[open] button', /^\s*Start loading\s*$/);
  await page.wait(`document.querySelector('[role=dialog], [role=alertdialog], dialog[open]').textContent.includes(${JSON.stringify(direct.body.message)})`, 'the server\'s refusal in the dialog');
  assert.equal((await api(server.url, cookie, 'GET', `/api/routes/${route.id}`)).body.status, 'published', 'the status is unchanged');
  await pressMatching('[role=dialog] button, [role=alertdialog] button, dialog[open] button', /^\s*Cancel\s*$/);
  await page.wait('/^\\s*Start loading/.test(document.activeElement?.textContent ?? "") && document.activeElement.matches("#route-states button")', 'the focus back on the pressed move');
  await see(page, 'Published');

  // A viewer sees the route and no move.
  const veraCookie = await apiSignIn(server.url, people.vera);
  assert.equal((await api(server.url, veraCookie, 'GET', `/api/routes/${route.id}`)).status, 200);

  // The run sheet: no navigation, the stops last first, each with recipient and phone.
  const detail = (await api(server.url, cookie, 'GET', `/api/routes/${route.id}`)).body;
  assert.ok(detail.stops.length >= 2, 'the route has stops');
  await goto(page, server.url + `/print/run-sheet/${route.id}`);
  await page.wait(`!!document.querySelector('#run-sheet') && document.querySelector('#run-sheet').textContent.includes(${JSON.stringify(detail.stops[0].orderNumber)})`, 'the run sheet');
  assert.equal(await page.evaluate(`!!document.querySelector('nav, [role=navigation], aside')`), false, 'no navigation on the run sheet');
  await page.send('Emulation.setEmulatedMedia', { media: 'print' });
  assert.equal(await page.evaluate(`getComputedStyle(document.querySelector('#print-now').parentElement).display`), 'none', 'the print button is hidden when printing');
  const text = await page.evaluate(`document.querySelector('#run-sheet').innerText`);
  await page.send('Emulation.setEmulatedMedia', { media: '' });
  const places = detail.stops.map(s => text.indexOf(s.orderNumber));
  assert.ok(places.every(p => p >= 0), 'every stop is on the sheet');
  assert.ok(places.every((p, i) => i === 0 || p < places[i - 1]), 'the stops are in reverse order');
  for (const stop of detail.stops) {
    assert.ok(text.includes(stop.recipientName) && text.includes(stop.recipientPhone), `recipient and phone of ${stop.orderNumber}`);
  }

  // A driver does not see other routes: the list is theirs only and another route is not found.
  const ola = await apiSignIn(server.url, people.ola);
  assert.equal((await api(server.url, ola, 'GET', `/api/routes/${route.id}`)).status, 404);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// F11: the sequence editor (screen 11) on tomorrow's draft OSL-<tomorrow>-03.
const tomorrowTag = tagAt(1);
const tomorrowDay = dayAt(1);

async function openSequence(code) {
  const cookie = await apiSignIn(server.url, people.dana);
  const route = (await api(server.url, cookie, 'GET', `/api/routes?q=${code}&window=all`)).body.items[0];
  assert.equal(route.code, code);
  await signIn(page, server.url, people.dana, `/routes/${route.id}/sequence`);
  await goto(page, server.url + `/routes/${route.id}/sequence`);
  await page.wait(`Array.from(document.querySelectorAll("h1")).some(h => h.textContent.includes(${JSON.stringify('Stop sequence of ' + code)}))`, 'the editor heading');
  await page.wait('document.querySelectorAll("[data-arrival]").length > 0 && !document.querySelector("[aria-busy=true]")', 'the planned arrivals');
  return { cookie, route };
}

// The arrival texts of the stops, in the order of the list.
const arrivals = () => page.evaluate('Array.from(document.querySelectorAll("[data-arrival]")).map(e => e.getAttribute("data-arrival") + " " + e.textContent)');
const settled = () => page.wait('!document.querySelector("[aria-busy=true]") && !document.body.innerText.includes("Calculating")', 'the preview to settle');

// The drag handle of a stop: the button the Sortable names after the item, marked as a sortable item.
const handleOf = number => `Array.from(document.querySelectorAll('[aria-roledescription]')).find(b => (b.getAttribute('aria-label') || b.textContent).startsWith(${JSON.stringify(number)})).focus()`;

async function chooseIn(select, name) {
  await page.click(`#${select}`);
  await page.wait(`Array.from(document.querySelectorAll('#${select}-listbox [role=option]')).some(e => e.textContent.includes(${JSON.stringify(name)}))`, `${name} offered`);
  await pressMatching(`#${select}-listbox [role=option]`, new RegExp(name.replace(/[.*+?^${}()|[\]\\]/g, '\\$&')));
  await page.wait(`document.querySelector('#${select}').textContent.includes(${JSON.stringify(name)})`, `${name} chosen`);
}

async function addFromPool(number) {
  // The pool table's own search box (the only text box of the page while no select is open).
  await page.evaluate(`Array.from(document.querySelectorAll('input')).find(i => /search/i.test((i.getAttribute('aria-label') || '') + (i.getAttribute('placeholder') || ''))).setAttribute('data-pool-search', '1')`);
  await page.text('[data-pool-search="1"]', number);
  await page.wait(`!!document.querySelector('#add-${number}')`, `the Add button of ${number}`);
  await page.click(`#add-${number}`);
  await page.wait(`!!document.querySelector('[data-arrival="${number}"]')`, `${number} on the draft`);
}

test('F11 J3 reorder with keys: arrival times change, undo restores them, the saved sequence is the screen\'s', { timeout: 180000 }, async () => {
  const code = `OSL-${tomorrowTag}-03`;
  const { cookie, route } = await openSequence(code);
  assert.deepEqual(await checkPage(page), []);
  const before = await arrivals();
  assert.ok(before.length >= 3, 'the draft has three stops or more');
  const third = before[2].split(' ')[0];

  // Keys only: the handle of stop 3 takes the focus, Enter picks it up, Up twice, Enter drops it.
  await page.evaluate(handleOf(third));
  await page.key('Enter');
  await page.key('ArrowUp');
  await page.key('ArrowUp');
  await page.key('Enter');
  await page.wait(`document.querySelector("[data-arrival]").getAttribute("data-arrival") === ${JSON.stringify(third)}`, 'stop 3 first');
  await settled();
  const moved = await arrivals();
  assert.notDeepEqual(moved, before, 'the arrival times change');

  // Ctrl+Z (the History shortcut) puts the draft back.
  await page.key('z', 2);
  await page.wait(`document.querySelector("[data-arrival]").getAttribute("data-arrival") === ${JSON.stringify(before[0].split(' ')[0])}`, 'the first stop back');
  await settled();
  assert.deepEqual(await arrivals(), before, 'undo restores the arrival times');

  // Move again and save with the keyboard.
  await page.evaluate(handleOf(third));
  await page.key('Enter');
  await page.key('ArrowUp');
  await page.key('ArrowUp');
  await page.key('Enter');
  await page.wait(`document.querySelector("[data-arrival]").getAttribute("data-arrival") === ${JSON.stringify(third)}`, 'stop 3 first again');
  await page.evaluate('document.querySelector("#sequence-save").focus()');
  await page.key('Enter');
  await see(page, `Route ${code} is saved.`);
  const screen = (await arrivals()).map(a => a.split(' ')[0]);
  const stored = (await api(server.url, cookie, 'GET', `/api/routes/${route.id}`)).body;
  assert.deepEqual(stored.stops.filter(s => s.status !== 'skipped').map(s => s.orderNumber), screen, 'the API\'s sequence equals the screen\'s');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('F11 cold chain: a chilled order on a van that is not cooled is a coldChain violation, the cooled vehicle clears it', { timeout: 180000 }, async () => {
  // OSL-<tomorrow>-04 runs a cooled truck with a cold-chain driver: the chilled NF-100005 fits; on EL 10002 it does not.
  const code = `OSL-${tomorrowTag}-04`;
  const { cookie, route } = await openSequence(code);
  const own = route.plate;
  const day = (await api(server.url, cookie, 'GET', `/api/plan/${tomorrowDay}?depot=${route.depotId}`)).body;
  assert.equal(day.vehicles.find(v => v.name === own).cooled, true, `${own} is cooled`);
  const before = await api(server.url, cookie, 'GET', `/api/routes/${route.id}`);
  await addFromPool('NF-100005');
  await settled();
  assert.equal(await page.evaluate(`(document.querySelector('#sequence-violations') || {}).textContent?.includes('Cold chain') || false`), false, 'no coldChain on the cooled truck');
  await chooseIn('sequence-vehicle', 'EL 10002');
  await page.wait(`!!document.querySelector('#sequence-violations') && document.querySelector('#sequence-violations').textContent.includes('Cold chain')`, 'the coldChain violation');
  await chooseIn('sequence-vehicle', own);
  await page.wait(`!document.querySelector('#sequence-violations') || !document.querySelector('#sequence-violations').textContent.includes('Cold chain')`, 'coldChain gone with the cooled vehicle');
  // Nothing was saved: three undos bring the draft back to what is stored, and the preview wrote nothing.
  await page.evaluate('document.querySelector("#sequence-save").focus()'); // out of the search box: Ctrl+Z there is the field's own
  await page.key('z', 2);
  await page.key('z', 2);
  await page.key('z', 2);
  await page.wait(`!document.querySelector('[data-arrival="NF-100005"]')`, 'NF-100005 off the draft again');
  await gone(page, 'Unsaved changes');
  assert.equal((await api(server.url, cookie, 'GET', `/api/routes/${route.id}`)).body.version, before.body.version, 'the previews wrote nothing');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('F11 J2 capacity refusal: 900 kg on an 800 kg van names capacity, Publish says why, the API answers notFeasible', { timeout: 180000 }, async () => {
  const code = `OSL-${tomorrowTag}-03`;
  const { cookie, route } = await openSequence(code);
  // -03 has no driver: Fredrik Ledig is free tomorrow, so the only refusal left is the load.
  await chooseIn('sequence-driver', 'Fredrik Ledig');
  await chooseIn('sequence-vehicle', 'EL 10002');
  await addFromPool('NF-100004');
  await page.wait(`!!document.querySelector('#sequence-violations') && document.querySelector('#sequence-violations').textContent.includes('Rule violation · Weight')`, 'the capacity violation');
  await page.wait(`document.querySelector('#sequence-publish').getAttribute('aria-disabled') === 'true'`, 'Publish disabled');
  await page.click('#sequence-save');
  await see(page, `Route ${code} is saved.`);
  await page.wait(`(document.querySelector('#publish-reason') || {}).textContent?.includes('breaks hard rules: Weight')`, 'the reason names capacity');
  assert.equal(await page.evaluate(`document.querySelector('#sequence-publish').getAttribute('aria-disabled')`), 'true');
  const stored = (await api(server.url, cookie, 'GET', `/api/routes/${route.id}`)).body;
  assert.equal(stored.plate, 'EL 10002');
  assert.ok(stored.stops.some(s => s.orderNumber === 'NF-100004'), 'NF-100004 is on the saved route');
  const refused = await api(server.url, cookie, 'POST', `/api/routes/${route.id}/status`, { to: 'published', version: stored.version });
  assert.equal(refused.status, 409);
  assert.equal(refused.body.code, 'notFeasible');
  assert.match(refused.body.message, /too heavy for the vehicle/);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('F11 save conflict and leave guard: unsaved changes ask before leaving, a stale save offers theirs or mine, mine wins with their version', { timeout: 180000 }, async () => {
  const code = `OSL-${tomorrowTag}-03`;
  const { cookie, route } = await openSequence(code);
  const first = (await arrivals())[0].split(' ')[0];
  await page.click(`#remove-${first}`);
  await page.wait(`!document.querySelector('[data-arrival="${first}"]')`, `${first} off the draft`);
  await see(page, 'Unsaved changes');

  // Leaving asks first; Stay keeps the draft.
  await pressMatching('a', /^\s*Routes\s*$/);
  await see(page, 'Leave without saving');
  await pressMatching('button', /^\s*Stay\s*$/);
  assert.equal(await page.evaluate(`!!document.querySelector('[data-arrival="${first}"]')`), false, 'the draft is kept');

  // Someone else saves the route meanwhile (the same stops, a new version).
  const theirs = (await api(server.url, cookie, 'GET', `/api/routes/${route.id}`)).body;
  const ids = theirs.stops.filter(s => s.status !== 'skipped').map(s => s.orderId);
  assert.equal((await api(server.url, cookie, 'PUT', `/api/routes/${route.id}/stops`, { version: theirs.version, orderIds: ids })).status, 200);
  await page.click('#sequence-save');
  await see(page, 'Someone else changed the route');
  await pressMatching('button', /^\s*Save mine over theirs\s*$/);
  await see(page, `Route ${code} is saved.`);
  await gone(page, 'Unsaved changes');
  const stored = (await api(server.url, cookie, 'GET', `/api/routes/${route.id}`)).body;
  assert.equal(stored.stops.some(s => s.orderNumber === first && s.status !== 'skipped'), false, `${first} is off the saved route`);
  assert.deepEqual(stored.stops.filter(s => s.status !== 'skipped').map(s => s.orderNumber), (await arrivals()).map(a => a.split(' ')[0]));
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// F12 J4: the proposal on tomorrow's -09 (38 stops in order-number order): the comparison shows
// fewer kilometres, accepting puts the order into the draft, saving makes the API's totals the proposal's.
test('F12 J4 proposal: the comparison shows fewer kilometres, Accept reorders the draft, the saved route has the proposal\'s totals', { timeout: 240000 }, async () => {
  const code = `OSL-${tomorrowTag}-09`;
  const { cookie, route } = await openSequence(code);
  const proposal = (await api(server.url, cookie, 'GET', `/api/routes/${route.id}/proposal`)).body;
  assert.equal(proposal.better, true);
  assert.ok(proposal.proposed.kmX10 < proposal.current.kmX10, 'the proposal has fewer kilometres');
  const before = (await arrivals()).map(a => a.split(' ')[0]);

  await page.click('#sequence-propose');
  await see(page, 'Proposed stop order');
  await page.wait(`!!document.querySelector('#proposal-compare') && document.querySelector('#proposal-compare').closest('[role=dialog]') !== null`, 'the comparison in the dialog');
  const text = await page.evaluate(`document.querySelector('[role=dialog]').innerText`);
  assert.match(text, /Kilometres/);
  assert.match(text, new RegExp(`${(proposal.proposed.kmX10 / 10).toFixed(1).replace('.', '\\.')} km`), 'the proposed kilometres are shown');
  await page.click('#proposal-accept');
  await page.wait(`!document.querySelector('[role=dialog]')`, 'the dialog closed');
  await page.wait(`Array.from(document.querySelectorAll('[data-arrival]')).map(e => e.getAttribute('data-arrival')).join() !== ${JSON.stringify(before.join())}`, 'the draft in the proposed order');
  await settled();
  await see(page, 'Unsaved changes');
  await page.evaluate('document.querySelector("#sequence-save").focus()');
  await page.key('Enter');
  await see(page, `Route ${code} is saved.`);
  const stored = (await api(server.url, cookie, 'GET', `/api/routes/${route.id}`)).body;
  assert.deepEqual(stored.stops.filter(s => s.status !== 'skipped').map(s => s.orderId), proposal.orderIds, 'the saved order is the proposal');
  assert.equal(stored.plan.kmX10, proposal.proposed.kmX10, 'the API\'s kilometres equal the proposal\'s');
  assert.equal(stored.plan.driveMin, proposal.proposed.driveMin, 'the API\'s driving time equals the proposal\'s');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// F12 J16 (from the route page): move two stops of one draft to another with the dialog.
test('F12 J16 move stops: the dialog shows both routes before and after, Move puts the stops on the other route (one stop picked, exactly one moves)', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const day = (await api(server.url, cookie, 'GET', `/api/plan/${tomorrowDay}?depot=1`)).body;
  const orders = day.unplanned.filter(o => o.service === 'delivery' && !o.cooled).slice(0, 3).map(o => o.id);
  assert.equal(orders.length, 3);
  const make = async () => (await api(server.url, cookie, 'POST', '/api/routes', { depotId: 1, plannedOn: tomorrowDay })).body;
  const from = await make();
  const to = await make();
  assert.equal((await api(server.url, cookie, 'PUT', `/api/routes/${from.id}/stops`, { version: from.version, orderIds: orders })).status, 200);

  await signIn(page, server.url, people.dana, `/routes/${from.id}`);
  await goto(page, server.url + `/routes/${from.id}`);
  await page.wait(`Array.from(document.querySelectorAll("h1")).some(h => h.textContent.includes(${JSON.stringify(from.code)}))`, 'the route heading');
  await loseAnswer(page, '/api/plan/');
  await page.click('#route-move-open');
  await see(page, 'Move stops to another route');
  // the first question for the other routes got no answer: "Try again" asks once more
  await pressMatching('[role=dialog] button', /^Try again$/);
  await chooseIn('route-move-target', to.code);
  await page.wait(`Array.from(document.querySelectorAll('[role=dialog] [role=option]')).length >= 3`, 'the stops to choose from');
  await pressMatching('[role=dialog] [role=option]', /./);
  await page.wait(`document.querySelectorAll('[role=dialog] [role=option][aria-selected=true]').length === 1`, 'one stop marked');
  await pressMatching('[role=dialog] button', /Move selected/);
  await page.wait(`!!document.querySelector('#move-compare')`, 'the comparison of both routes');
  assert.notEqual(await page.evaluate(`document.querySelector('#move-confirm').getAttribute('aria-disabled')`), 'true');
  await page.click('#move-confirm');
  await page.wait(`!document.querySelector('[role=dialog]')`, 'the dialog closed');
  const a = (await api(server.url, cookie, 'GET', `/api/routes/${from.id}`)).body;
  const b = (await api(server.url, cookie, 'GET', `/api/routes/${to.id}`)).body;
  assert.equal(a.stops.length + b.stops.length, 3, 'no stop lost');
  assert.equal(b.stops.length, 1, 'exactly the one picked stop moved');
  assert.equal(a.stops.length, 2);
  await page.wait(`!document.body.innerText.includes(${JSON.stringify(b.stops[0].orderNumber)})`, 'the page shows no moved stop');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// F14 J8, the exception queue: a failed delivery is resolved with a new attempt, the count in the
// navigation falls without a reload, and the third failure has no new attempt (with the reason).
test('F14 J8 exception queue: New attempt resolves the failed delivery, the navigation count falls, NF-100006 offers no new attempt', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const list = async (query) => (await api(server.url, cookie, 'GET', `/api/exceptions?${query}`)).body;
  const idOf = async (order) => (await list(`status=open,acknowledged&q=${order}`)).items.find(e => e.orderNumber === order).id;
  // NF-100003 is the demo order, but the F8 case above already gave it a new attempt: take another failed order with its exception.
  let failed = 0;
  let orderId = 0;
  let orderNumber = '';
  for (const e of (await list('status=open,acknowledged&depot=mine&pageSize=50')).items) {
    if (!e.orderNumber || e.orderNumber === 'NF-100006' || !/failedDelivery|refused|damaged|addressProblem/.test(e.kind)) continue;
    const o = (await api(server.url, cookie, 'GET', `/api/orders?window=all&pageSize=1&q=${e.orderNumber}`)).body.items[0];
    if (o.status === 'failed') { failed = e.id; orderId = o.id; orderNumber = o.number; break; }
  }
  assert.ok(failed, 'an open exception of a failed order');
  const attempts = (await api(server.url, cookie, 'GET', `/api/orders/${orderId}`)).body.attempts;
  const before = (await list('status=open,acknowledged&depot=mine&pageSize=1')).total;

  await goto(page, server.url + '/');
  await page.wait('!!document.querySelector("#sign-in-email, h1")', 'the app or the form');
  if (await page.evaluate('!document.querySelector("#sign-in-email")')) await signOut();
  await signIn(page, server.url, people.dana, `/exceptions/${failed}`);
  await page.wait(`Array.from(document.querySelectorAll("h1")).some(h => h.textContent.includes("Exceptions"))`, 'the heading');
  await page.wait(`!!document.querySelector('#exception-resolve') && document.body.innerText.includes('${orderNumber}')`, 'the detail pane of the failed order');
  await page.wait(`Array.from(document.querySelectorAll('nav a, nav [href]')).some(a => a.getAttribute('href') === '/exceptions' && a.textContent.includes('${before}'))`, 'the count in the navigation');
  assert.deepEqual(await checkPage(page), []);
  await page.click('#exception-resolve');
  await page.wait(`Array.from(document.querySelectorAll('nav a, nav [href]')).some(a => a.getAttribute('href') === '/exceptions' && a.textContent.includes('${before - 1}'))`, 'the count one lower, no reload');
  const after_ = (await api(server.url, cookie, 'GET', `/api/orders/${orderId}`)).body;
  assert.equal(after_.status, 'new');
  assert.equal(after_.attempts, attempts + 1);
  assert.equal((await list(`status=resolved&q=${orderNumber}`)).items.some(e => e.id === failed), true);

  // The third failure: New attempt is unavailable and says why; Return to sender is chosen.
  const third = await idOf('NF-100006');
  await goto(page, server.url + `/exceptions/${third}`);
  await page.wait(`!!document.querySelector('#exception-resolve') && document.body.innerText.includes('NF-100006')`, 'the detail pane of NF-100006');
  await page.wait(`Array.from(document.querySelectorAll('input[type=radio][name="exception-resolution"]')).some(r => r.disabled)`, 'a disabled resolution');
  await see(page, 'has had 3 attempts');
  assert.equal(await page.evaluate(`Array.from(document.querySelectorAll('input[type=radio][name="exception-resolution"]')).filter(r => r.checked).length`), 1, 'one resolution is chosen');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// F15 J1 plan and publish: a new order for tomorrow, a new route from the day plan's modal, the order added with the
// "Add selected to" bar, "Publish all feasible"; the API says the route is published and the order planned.
const dayPlan = (day = tomorrowDay, depot = 1) => `/plan/${day}?depot=${depot}`;

test('F15 J1 day plan: New route, add the new order, Publish all feasible; the API says published and planned', { timeout: 300000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const day = (await api(server.url, cookie, 'GET', `/api/plan/${tomorrowDay}?depot=1`)).body;
  const seedOrder = day.unplanned.find(o => o.service === 'delivery' && !o.cooled && !o.needsTailLift && o.weightG < 200000);
  const detail = (await api(server.url, cookie, 'GET', `/api/orders/${seedOrder.id}`)).body;
  const made = await api(server.url, cookie, 'POST', '/api/orders', bodyOf(detail, { reference: 'J1-plan', dueOn: tomorrowDay }));
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const number = made.body.number;
  const van = day.vehicles.find(v => v.free && v.capacityG >= 800000 && !v.regulated && !v.cooled);
  assert.ok(van, 'a free van');
  const driver = day.drivers.find(d => d.free);
  assert.ok(driver, 'a free driver');
  const routesBefore = (await api(server.url, cookie, 'GET', `/api/plan/${tomorrowDay}?depot=1`)).body.routes.length;

  await signIn(page, server.url, people.dana, dayPlan());
  await goto(page, server.url + dayPlan());
  await page.wait('!!document.querySelector("#plan-new-route") && !!document.querySelector("#plan-minutes")', 'the day plan with its chart and New route');
  await page.click('#plan-new-route');
  await see(page, 'Creates an empty draft');
  await chooseIn('plan-new-route-vehicle', van.name);
  await chooseIn('plan-new-route-driver', driver.name);
  await page.click('#plan-new-route-create');
  await page.wait(`!document.querySelector('[role=dialog]') && Array.from(document.querySelectorAll('[id^=plan-card-]')).filter(e => /^plan-card-[A-Z]+-\\d+-\\d+$/.test(e.id)).length === ${routesBefore + 1}`, 'the new card');
  const code = (await api(server.url, cookie, 'GET', `/api/plan/${tomorrowDay}?depot=1`)).body.routes.find(r => r.vehicleId === van.id && r.driverId === driver.id).code;

  // The new order is in the pool: mark its row, choose the route, add.
  await page.wait(`Array.from(document.querySelectorAll('tbody tr')).some(r => r.textContent.includes(${JSON.stringify(number)}))`, 'the new order in the pool');
  await page.evaluate(`(() => { const row = Array.from(document.querySelectorAll('tbody tr')).find(r => r.textContent.includes(${JSON.stringify(number)})); row.querySelector('input[type=checkbox], [role=checkbox]').setAttribute('data-pick', '1'); })()`);
  await page.click('[data-pick="1"]');
  await chooseIn('plan-target', code);
  await page.wait(`document.querySelector('#plan-add-selected').getAttribute('aria-disabled') !== 'true'`, 'Add selected enabled');
  await page.click('#plan-add-selected');
  await page.wait(`/added to/.test(document.body.innerText) || !!document.querySelector('.klar-alert')`, 'a result of adding');
  assert.equal(await page.evaluate(`(document.querySelector('.klar-alert') || {}).textContent || ''`), '', 'no failure shown');
  await see(page, `${number} added to ${code}`);
  await page.click('#plan-publish');
  await page.click("#plan-publish-dialog-confirm");
  await page.wait('!!document.querySelector("#plan-result")', 'the result of publishing');
  const published = (await api(server.url, cookie, 'GET', `/api/plan/${tomorrowDay}?depot=1`)).body.routes.find(r => r.code === code);
  const route = (await api(server.url, cookie, 'GET', `/api/routes/${published.id}`)).body;
  const order = (await api(server.url, cookie, 'GET', `/api/orders/${made.body.id}`)).body;
  assert.equal(route.status, 'published', JSON.stringify(route.hardViolations));
  assert.equal(order.status, 'planned');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// F15: the keys, the calendar with counts, the remembered depot, the empty pool, Bjørn read-only, J16 from the day plan.
test('F15 day plan: [ and ] move the day, the calendar popover shows counts and picks a day, the depot is remembered, an empty day shows the empty pool', { timeout: 240000 }, async () => {
  await goto(page, server.url + '/');
  await page.wait('!!document.querySelector("#sign-in-email, h1")', 'the app or the form');
  if (await page.evaluate('!document.querySelector("#sign-in-email")')) await signOut();
  await signIn(page, server.url, people.dana, dayPlan());
  await goto(page, server.url + dayPlan());
  await page.wait('!!document.querySelector("#plan-calendar-popover-trigger")', 'the day plan');
  await page.evaluate('document.querySelector("main, [role=main]").focus && document.querySelector("#plan-build").focus()');
  await page.key('[');
  await page.wait(`location.pathname === '/plan/${dayAt(0)}'`, 'the day before');
  await page.key(']');
  await page.wait(`location.pathname === '/plan/${tomorrowDay}'`, 'the day after');
  await page.wait('!!document.querySelector("#plan-calendar-popover-trigger")', 'the page again');
  await page.click('#plan-calendar-popover-trigger');
  await page.wait(`!!document.querySelector('[role=dialog] [role=grid], [role=grid]')`, 'the calendar');
  await page.wait(`!!document.querySelector('[role=grid] button[aria-label*="unplanned orders"]')`, 'a count of unplanned orders on a day');
  await page.click(`#plan-calendar-d-${dayAt(2)}`);
  await page.wait(`location.pathname === '/plan/${dayAt(2)}'`, 'the chosen day');
  // The depot is remembered: choose another one, leave, come back without ?depot.
  const cookie = await apiSignIn(server.url, people.dana);
  const depots = (await api(server.url, cookie, 'GET', '/api/depots')).body.items;
  const other = depots.find(d => d.id !== 1);
  await page.wait('!!document.querySelector("#plan-depot")', 'the depot select');
  await chooseIn('plan-depot', other.name);
  await page.wait(`location.search === '?depot=${other.id}'`, 'the depot in the address');
  await page.wait(`(async () => { const r = await fetch('/api/session'); return JSON.parse((await r.json()).ui || '{}').depot === ${other.id}; })()`, 'the depot saved');
  await goto(page, server.url + `/plan/${dayAt(2)}`);
  await page.wait(`document.querySelector('#plan-depot') && document.querySelector('#plan-depot').textContent.includes(${JSON.stringify(other.name)})`, 'the remembered depot chosen');
  // A day with nothing due: the empty pool.
  await goto(page, server.url + dayPlan('2027-03-01', 1));
  await see(page, 'Everything due this day is planned.');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('F15 Bjørn sees Oslo\'s day plan read-only: the cards stay, Build, New route and Move stops are not offered', { timeout: 180000 }, async () => {
  await goto(page, server.url + '/');
  await page.wait('!!document.querySelector("#sign-in-email, h1")', 'the app or the form');
  if (await page.evaluate('!document.querySelector("#sign-in-email")')) await signOut();
  await signIn(page, server.url, people.bjorn, dayPlan());
  await goto(page, server.url + dayPlan());
  await page.wait('!!document.querySelector("[id^=plan-card-]")', 'the cards of Oslo');
  await see(page, 'This day plan is for another depot than yours');
  for (const id of ['plan-build', 'plan-publish', 'plan-new-route', 'plan-add-selected']) assert.equal(await page.evaluate(`!!document.querySelector('#${id}')`), false, `${id} is not offered`);
  assert.equal(await page.evaluate(`document.querySelectorAll('[id^=plan-move-]').length`), 0, 'no Move stops');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// F15 J16 from the day plan: "Move stops" on a card opens the dialog of F12; one picked stop moves.
test('F15 J16 move stops from the day plan: the card\'s button opens the dialog, exactly the one picked stop moves', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const day = (await api(server.url, cookie, 'GET', `/api/plan/${tomorrowDay}?depot=1`)).body;
  const orders = day.unplanned.filter(o => o.service === 'delivery' && !o.cooled).slice(0, 3).map(o => o.id);
  assert.equal(orders.length, 3);
  const make = async () => (await api(server.url, cookie, 'POST', '/api/routes', { depotId: 1, plannedOn: tomorrowDay })).body;
  const from = await make();
  const to = await make();
  assert.equal((await api(server.url, cookie, 'PUT', `/api/routes/${from.id}/stops`, { version: from.version, orderIds: orders })).status, 200);

  await goto(page, server.url + '/');
  await page.wait('!!document.querySelector("#sign-in-email, h1")', 'the app or the form');
  if (await page.evaluate('!document.querySelector("#sign-in-email")')) await signOut();
  await signIn(page, server.url, people.dana, dayPlan());
  await goto(page, server.url + dayPlan());
  await page.wait(`!!document.querySelector('#plan-move-${from.id}')`, 'Move stops on the card');
  await page.click(`#plan-move-${from.id}`);
  await see(page, 'Move stops to another route');
  await chooseIn('plan-move-target', to.code);
  await page.wait(`Array.from(document.querySelectorAll('[role=dialog] [role=option]')).length >= 3`, 'the stops to choose from');
  await pressMatching('[role=dialog] [role=option]', /./);
  await page.wait(`document.querySelectorAll('[role=dialog] [role=option][aria-selected=true]').length === 1`, 'one stop marked');
  await pressMatching('[role=dialog] button', /Move selected/);
  await page.wait(`!!document.querySelector('#move-compare')`, 'the comparison of both routes');
  await page.click('#move-confirm');
  await page.wait(`!document.querySelector('[role=dialog]')`, 'the dialog closed');
  const a = (await api(server.url, cookie, 'GET', `/api/routes/${from.id}`)).body;
  const b = (await api(server.url, cookie, 'GET', `/api/routes/${to.id}`)).body;
  assert.equal(a.stops.length + b.stops.length, 3, 'no stop lost');
  assert.equal(b.stops.length, 1, 'exactly the one picked stop moved');
  assert.deepEqual(problems(page, expectedRefusals), []);
});
