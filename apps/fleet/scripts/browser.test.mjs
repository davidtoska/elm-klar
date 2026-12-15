// Fleet browser cases (COMMON 4.3). One server (small seed, fixed clock) and one browser for the file.
// F5: C1 sign in, C2 deep link and sign out, C3 route sweep (the app signs in and shows orders and
// vehicles), C4 lists, C1b the "Switch demo user" menu (COMMON 1.5), C12 empty and failed, C13a a typed
// search survives a 401 and a new sign-in.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, gone, goto, signIn, checkPage, problems } from './server.mjs';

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
  await page.click('button', 'Sign out');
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
  const routes = [
    ['/', 'Dashboard', null],
    ['/orders', 'Orders', firstOrder],
    ['/vehicles', 'Vehicles', firstPlate],
    ['/settings', 'Settings', null],
    ['/no-such-page', 'Page not found', null],
  ];
  const failures = [];
  for (const [route, heading, expected] of routes) {
    await goto(page, server.url + route);
    await page.wait(`Array.from(document.querySelectorAll("h1")).some(h => h.textContent.includes(${JSON.stringify(heading)}))`, `the heading ${heading} on ${route}`);
    if (expected) await see(page, expected);
    // Data drawn, no error state.
    await page.wait('!document.body.innerText.includes("Loading")', `${route} to finish loading`);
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
  await page.wait('location.pathname === "/orders"', 'the driver landing on orders');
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
  await pressMatching('[role=menuitem]', /^\s*Open\s*$/);
  await page.wait(`location.pathname === "/orders/${delivered.id}"`, 'the order opened from the row menu');

  // A dispatcher of another depot (Bjørn: Bergen, Stavanger) is refused with the depot message.
  const bjorn = await api(server.url, '', 'POST', '/api/session', { email: 'bjorn@fleet.test', password: 'fleet-dispatcher-2' });
  const refused = await api(server.url, bjorn.cookie, 'POST', `/api/orders/${target.id}/hold`, { version: 1 });
  assert.equal(refused.status, 403);
  assert.match(refused.body.message, /depot/i);
  assert.deepEqual(problems(page, expectedRefusals), []);
});
