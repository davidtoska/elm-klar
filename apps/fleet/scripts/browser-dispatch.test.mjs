// Fleet browser cases of the dispatch board (F17): J5 board A (a move is a status change, the bays
// limit Loading, a refusal puts the card back with the server's words) and J6 board B (an unassigned
// order goes onto a route with one request, the toast names the position and Undo takes it off; a
// refusal names the rule), the card drawer and the board read-only for another depot.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, checkPage, problems, dayAt, tagAt } from './server.mjs';

let server;
let page;
const today = dayAt(0);
const board = `/dispatch/${today}?depot=1`;
const refusals = /Failed to load resource|status of 40[0-9]/;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/api/health').catch(() => {});
  page = await browser({ waitMs: 20000 });
  try { await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US' }); } catch { /* an old browser */ }
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const routeOf = async (cookie, code) => (await api(server.url, cookie, 'GET', `/api/routes?q=${code}&window=all&pageSize=5`)).body.items.find(r => r.code === code);
const statusOf = async (cookie, id) => (await api(server.url, cookie, 'GET', `/api/routes/${id}`)).body.status;
const code = n => `OSL-${tagAt(0)}-${String(n).padStart(2, '0')}`;
const openBoard = async person => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, person, board);
  await goto(page, server.url + board);
  await page.wait('!!document.querySelector("[id^=dispatch-routes-move-]")', 'the cards of board A');
};
// Opens a card's "Move to" panel, picks the stage by its name in the destination list and confirms.
const moveTo = async (button, stage, lane = 'routes') => {
  await page.click(`#${button}`);
  await page.wait('!!document.querySelector("select")', 'the destination list');
  await page.evaluate(`(() => {
    const select = Array.from(document.querySelectorAll('select')).find(s => Array.from(s.options).some(o => o.textContent.startsWith(${JSON.stringify(stage)})));
    const option = Array.from(select.options).find(o => o.textContent.startsWith(${JSON.stringify(stage)}));
    select.value = option.value;
    select.dispatchEvent(new Event('input', { bubbles: true }));
    select.dispatchEvent(new Event('change', { bubbles: true }));
  })()`);
  await page.click('button', 'Move here');
};
const openOrders = () => page.evaluate(`Array.from(document.querySelectorAll('[role=tab]')).find(t => /unassigned/i.test(t.textContent)).click()`);

test('J5 dispatch board: Loading is limited by the bays, a refused move puts the card back with the server\'s message', { timeout: 300000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const publishedA = await routeOf(cookie, code(8));
  const publishedB = await routeOf(cookie, code(11));
  const loadingA = await routeOf(cookie, code(6));
  assert.equal(publishedA.status, 'published');
  await openBoard(people.dana);
  await see(page, 'Routes by status');
  assert.ok(/2 \/ 3/.test(await page.evaluate('document.getElementById("dispatch-routes-stage-loading").parentElement.innerText')), 'the Loading column shows two of three bays');
  assert.deepEqual(await checkPage(page), []);

  // published -> loading with "Move to"
  await moveTo(`dispatch-routes-move-${publishedA.id}`, 'Loading');
  await page.wait(`!!document.querySelector('#dispatch-routes-stage-loading').textContent.includes(${JSON.stringify(code(8))})`, 'the card in Loading');
  assert.equal(await statusOf(cookie, publishedA.id), 'loading');
  await page.wait(`document.activeElement && document.activeElement.id === 'dispatch-routes-move-${publishedA.id}'`, 'focus back on the moved card');

  // three routes in Loading: the panel no longer offers Loading, and the API refuses with baysFull
  await page.click(`#dispatch-routes-move-${publishedB.id}`);
  await page.wait('!!document.querySelector("select")', 'the destination list');
  const offered = await page.evaluate(`Array.from(document.querySelectorAll('select option')).filter(o => /^Loading/.test(o.textContent) && !o.disabled).map(o => o.textContent)`);
  assert.ok(offered.every(text => /full|limit/i.test(text)), `Loading is offered only as full: ${offered}`);
  await page.key('Escape');
  const direct = await api(server.url, cookie, 'POST', `/api/routes/${publishedB.id}/status`, { to: 'loading', version: publishedB.version });
  assert.equal(direct.status, 409);
  assert.equal(direct.body.code, 'baysFull');
  assert.equal(await statusOf(cookie, publishedB.id), 'published', 'a refused move leaves the server state unchanged');

  // loading -> out needs today's vehicle check (D1): refused, then allowed once it is made
  await moveTo(`dispatch-routes-move-${loadingA.id}`, 'Out');
  await page.wait('document.body.innerText.includes("the vehicle has not been checked today")', 'the checkMissing text');
  assert.equal(await statusOf(cookie, loadingA.id), 'loading');
  const form = (await api(server.url, cookie, 'GET', `/api/routes/${loadingA.id}/check`)).body;
  assert.equal((await api(server.url, cookie, 'POST', `/api/routes/${loadingA.id}/check`, { odometerKm: form.odometerKm, items: form.items })).status, 201);

  // loading -> out frees a bay; then OSL-11 (its shift is only planned) goes to Loading and comes back
  await moveTo(`dispatch-routes-move-${loadingA.id}`, 'Out');
  await page.wait(`!!document.querySelector('#dispatch-routes-stage-out').textContent.includes(${JSON.stringify(code(6))})`, 'the card in Out');
  assert.equal(await statusOf(cookie, loadingA.id), 'out');
  await moveTo(`dispatch-routes-move-${publishedB.id}`, 'Loading');
  await page.wait(`document.body.innerText.includes("shift for this day is not confirmed")`, 'the shiftNotConfirmed text');
  await page.wait(`!!document.querySelector('#dispatch-routes-stage-published').textContent.includes(${JSON.stringify(code(11))})`, 'the card back in Published');
  assert.equal(await statusOf(cookie, publishedB.id), 'published');
  await page.wait(`document.activeElement && document.activeElement.id === 'dispatch-routes-move-${publishedB.id}'`, 'focus back on the card after a refusal');
  assert.deepEqual(problems(page, refusals), []);
});

test('J5 card drawer: a route card opens its summary and actions, the right-click menu offers open, sequence and print', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const route = await routeOf(cookie, code(2));
  await openBoard(people.dana);
  await page.click('button', code(2));
  await page.wait(`!!document.querySelector('[role=dialog]') && document.querySelector('[role=dialog]').innerText.includes('Jonas Lie')`, 'the drawer with the driver');
  const links = await page.evaluate(`Array.from(document.querySelectorAll('[role=dialog] a')).map(a => a.getAttribute('href'))`);
  assert.deepEqual(links, [`/routes/${route.id}`, `/routes/${route.id}/sequence`, `/print/run-sheet/${route.id}`]);
  await page.click('#dispatch-drawer-close');
  await page.wait(`!document.querySelector('[role=dialog]')`, 'the drawer closed');
  const at = await page.evaluate(`(() => { const r = document.getElementById('dispatch-card-${route.id}').getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...at, button: 'right', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...at, button: 'right', clickCount: 1 });
  await page.wait(`!!document.querySelector('[role=menu]') && /Print run sheet/.test(document.querySelector('[role=menu]').innerText)`, 'the card menu');
  const items = await page.evaluate(`Array.from(document.querySelectorAll('[role=menu] [role=menuitem]')).map(e => e.textContent.trim())`);
  assert.deepEqual(items, ['Open', 'Sequence', 'Print run sheet']);
  await page.key('Escape');
});

test('J6 today\'s unassigned: an order goes onto a route with the position in the toast, Undo takes it off, a refusal names the rule', { timeout: 300000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const data = (await api(server.url, cookie, 'GET', `/api/board/${today}?depot=1`)).body;
  const order = data.unassigned.find(o => o.service === 'delivery' && !o.cooled && !o.needsTailLift && o.weightG < 30000);
  const target = await routeOf(cookie, code(8));
  const stopsOf = async id => (await api(server.url, cookie, 'GET', `/api/routes/${id}`)).body.stops.length;
  const before = await stopsOf(target.id);
  await openBoard(people.dana);
  await openOrders();
  await page.wait(`!!document.getElementById('dispatch-orders-move-${order.id}')`, 'the unassigned cards');
  assert.ok(await page.evaluate(`document.body.innerText.includes('A stop is placed where it adds least lateness')`), 'the help line');
  assert.ok(await page.evaluate(`/OSL-${tagAt(0)}-08 - [\\d\\s]+ kg free - \\d+ min slack/.test(document.body.innerText)`), 'the column title carries free capacity and slack');

  await moveTo(`dispatch-orders-move-${order.id}`, code(8));
  await page.wait(`/Inserted ${order.number} on ${code(8)} as stop \\d+, \\+?-?\\d+ min, \\d+ late/.test(document.body.innerText)`, 'the toast with the position');
  assert.equal(await stopsOf(target.id), before + 1, 'the route has one more stop');
  assert.notEqual((await api(server.url, cookie, 'GET', `/api/orders/${order.id}`)).body.status, 'new', 'the order is on the route');

  await page.click('button', 'Undo');
  await page.wait(`document.body.innerText.includes('Undid the move of ${order.number}')`, 'the undo toast');
  assert.equal(await stopsOf(target.id), before, 'Undo took the stop off');
  assert.equal((await api(server.url, cookie, 'GET', `/api/orders/${order.id}`)).body.status, 'new');

  // a delivery onto a route that has left the depot is refused with the rule; the card goes back
  const left = await routeOf(cookie, code(1));
  const outBefore = await stopsOf(left.id);
  await page.wait(`!!document.getElementById('dispatch-orders-move-${order.id}')`, 'the card back in Unassigned');
  await moveTo(`dispatch-orders-move-${order.id}`, code(1));
  await page.wait(`document.body.innerText.includes('has left the depot')`, 'the refusal naming the rule');
  assert.equal(await stopsOf(left.id), outBefore, 'a refused move leaves the route unchanged');
  assert.equal((await api(server.url, cookie, 'GET', `/api/orders/${order.id}`)).body.status, 'new');
  assert.deepEqual(problems(page, refusals), []);
});

test('J6 chilled order: a cooled order on a van that is not cooled is refused with the rule and the route is unchanged', { timeout: 300000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const source = (await api(server.url, cookie, 'GET', '/api/orders?q=NF-100563&window=all&pageSize=1')).body.items[0];
  const detail = (await api(server.url, cookie, 'GET', `/api/orders/${source.id}`)).body;
  const made = await api(server.url, cookie, 'POST', '/api/orders', {
    customerId: detail.customerId, addressId: detail.address.id, recipientName: detail.recipientName, recipientPhone: detail.recipientPhone,
    language: detail.language, service: 'delivery', dueOn: today, windowFromMin: detail.windowFromMin, windowToMin: detail.windowToMin,
    priority: 'normal', weightG: 5000, volumeL: 20, parcels: 1, cooled: true, needsTailLift: false, podRequired: false, codeRequired: false,
    codMinor: 0, priceMinor: detail.priceMinor, reference: 'J6-cold', instructions: '',
  });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const target = await routeOf(cookie, code(8));
  const stops = async () => (await api(server.url, cookie, 'GET', `/api/routes/${target.id}`)).body.stops.length;
  const before = await stops();
  await openBoard(people.dana);
  await openOrders();
  await page.wait(`!!document.getElementById('dispatch-orders-move-${made.body.id}')`, 'the new cooled card');
  await moveTo(`dispatch-orders-move-${made.body.id}`, code(8));
  await page.wait(`/breaks hard rules/.test(document.body.innerText) && /chilled goods need a refrigerated vehicle/.test(document.body.innerText)`, 'the cold chain rule in the refusal');
  assert.equal(await stops(), before, 'the route is unchanged');
  assert.equal((await api(server.url, cookie, 'GET', `/api/orders/${made.body.id}`)).body.status, 'new');
});

test('J5 Bjørn reads Oslo\'s board: the cards show, moving is disabled', { timeout: 180000 }, async () => {
  await openBoard(people.bjorn);
  assert.ok(await page.evaluate(`document.body.innerText.includes('You can read the board but not move anything on it.')`), 'the read-only note');
  const disabled = await page.evaluate(`Array.from(document.querySelectorAll('[id^=dispatch-routes-move-]')).every(b => b.disabled || b.getAttribute('aria-disabled') === 'true')`);
  assert.ok(disabled, 'the move buttons are disabled');
});

test('Norwegian and a phone width: the board reads in Norwegian and does not scroll sideways at 390 px', { timeout: 180000 }, async () => {
  await openBoard(people.dana);
  await page.click('button', 'Norsk');
  await see(page, 'Ruter etter status');
  // the column titles are rebuilt on the switch, not at the next load
  await page.wait('document.getElementById("dispatch-routes-stage-loading").parentElement.innerText.includes("Lasting")', 'the Loading column titled in Norwegian');
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: false });
  try {
    await page.wait('!!document.querySelector("[id^=dispatch-routes-move-]")', 'the cards at 390 px');
    const wide = await page.evaluate('document.documentElement.scrollWidth > window.innerWidth + 1');
    assert.ok(!wide, 'no sideways scroll of the page');
  } finally {
    await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
    await page.click('button', 'English');
    await page.wait('document.getElementById("dispatch-routes-stage-loading").parentElement.innerText.includes("Loading")', 'the Loading column titled in English again');
  }
});
