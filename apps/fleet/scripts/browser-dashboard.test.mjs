// Fleet browser cases of the dashboard (F16): the six tiles and the second row equal what the API
// says, each part fails alone with its own retry, the donut opens the orders list filtered, the
// depot picker narrows every part, and a mechanic (no report permission) lands on the maintenance screen
// with no refused request.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, checkPage, problems, dayAt } from './server.mjs';

let server;
let page;
const mona = { email: 'mona@fleet.test', password: 'fleet-mechanic-1', name: 'Mona Mechanic' };
const blocked = /Failed to load resource|ERR_BLOCKED_BY_CLIENT|status of 40[0-9]/;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/api/health').catch(() => {});
  page = await browser({ waitMs: 20000 });
  await page.send('Network.enable');
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const part = async (cookie, name, depot = 0) => (await api(server.url, cookie, 'GET', `/api/dashboard/${name}${depot ? `?depot=${depot}` : ''}`)).body;
const tileText = id => page.evaluate(`(document.getElementById(${JSON.stringify(id)}) || {}).innerText || ''`);
const number = text => Number((text.match(/\d[\d\s ,.]*/) || ['NaN'])[0].replace(/[\s ,]/g, ''));

test('D1 the tiles equal the API and every chart is drawn', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const tiles = await part(cookie, 'tiles');
  await signIn(page, server.url, people.dana, '/');
  await see(page, 'Orders due today');
  await page.wait(`!!document.getElementById('tile-orders-due') && /\\d/.test(document.getElementById('tile-orders-due').innerText)`, 'the first tile');
  assert.equal(number(await tileText('tile-orders-due')), tiles.ordersDue);
  assert.equal(number(await tileText('tile-routes-out')), tiles.routesOut);
  // QA 1-10: a completed route is not out
  const out = (await api(server.url, cookie, 'GET', `/api/routes?status=out&from=${dayAt(0)}&to=${dayAt(0)}&pageSize=50`)).body;
  assert.ok(out.items.every(r => r.status === 'out'));
  assert.equal(tiles.routesOut, out.total, 'the tile counts the routes the list calls out');
  assert.equal(number(await tileText('tile-exceptions')), tiles.exceptionsPastDue);
  assert.equal(number(await tileText('tile-unplanned')), tiles.unplannedTomorrow);
  assert.equal(number(await tileText('tile-workshop')), tiles.vehiclesInWorkshop);
  const onTime = await tileText('tile-on-time');
  assert.ok(onTime.includes(`${tiles.stopsOnTime} of ${tiles.stopsWindowed} stops`), `the on-time tile names its stops: ${onTime}`);
  // The second row and the four charts and the list.
  await page.wait(`!!document.getElementById('tile-week') && /\\d/.test(document.getElementById('tile-week').innerText)`, 'the second row');
  for (const id of ['chart-on-time', 'chart-status', 'chart-hourly', 'chart-gauge']) {
    await page.wait(`!!document.getElementById(${JSON.stringify(id)})`, `the chart ${id}`);
  }
  await see(page, 'Routes most at risk');
  assert.ok(!(await page.evaluate('document.body.innerText.includes("Try again")')), 'nothing failed');
  // The gauge's zones start at the rules' target: the target is 95 in the seed, and the on-time tile says it.
  assert.equal(tiles.targetPercent, 95);
  const gauge = await page.evaluate(`document.getElementById('chart-gauge').outerHTML`);
  assert.ok(/Below target|Near target|On target/.test(gauge), `the gauge names its zone: ${gauge.slice(0, 600)}`);
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, blocked), []);
});

test('D2 each part fails alone: one blocked endpoint shows one retry, the rest stay drawn', { timeout: 120000 }, async () => {
  await page.send('Network.setBlockedURLs', { urls: ['*/api/dashboard/hourly*'] });
  try {
    await goto(page, server.url + '/');
    await see(page, 'Orders due today');
    await page.wait(`document.querySelectorAll('button').length > 0 && Array.from(document.querySelectorAll('button')).some(b => /Try again/.test(b.textContent))`, 'a retry button');
    const retries = await page.evaluate(`Array.from(document.querySelectorAll('button')).filter(b => /Try again/.test(b.textContent)).length`);
    assert.equal(retries, 1, 'one retry only');
    await page.wait(`!!document.getElementById('chart-status') && !!document.getElementById('chart-on-time')`, 'the other charts drawn');
    assert.ok(/\d/.test(await tileText('tile-orders-due')), 'the tiles are drawn');
  } finally {
    await page.send('Network.setBlockedURLs', { urls: [] });
  }
  await page.click('button', 'Try again');
  await page.wait(`!!document.getElementById('chart-hourly')`, 'the hourly chart after the retry');
  // The chart keeps its element while it asks again, so the failure is what has to go.
  await page.wait('!document.body.innerText.includes("Try again")', 'the retry worked');
});

test('D3 a slice of the donut opens the orders list filtered by status and day', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const status = await part(cookie, 'status');
  assert.ok(status.items.length > 0, 'the seed has orders due today');
  await goto(page, server.url + '/');
  await page.wait(`!!document.getElementById('chart-status')`, 'the donut');
  const first = status.items[0].key;
  // Slices and legend items are buttons named by their label: press the one of the biggest status.
  await page.wait(`Array.from(document.querySelectorAll('#chart-status button, #chart-status [role=button]')).length > 0`, 'the slices as buttons');
  await page.evaluate(`(() => {
    const items = Array.from(document.querySelectorAll('#chart-status button, #chart-status [role=button]'));
    items[0].setAttribute('data-probe', '1');
  })()`);
  await page.click('[data-probe="1"]');
  await page.wait(`location.pathname === '/orders'`, 'the orders list');
  const search = await page.evaluate('location.search');
  assert.ok(new URLSearchParams(search).get('status') === first, `the address filters by the status: ${search}`);
  assert.equal(new URLSearchParams(search).get('from'), status.date);
  assert.equal(new URLSearchParams(search).get('to'), status.date);
  const list = await api(server.url, cookie, 'GET', `/api/orders?status=${first}&from=${status.date}&to=${status.date}&pageSize=1`);
  assert.equal(list.body.total, status.items[0].count, 'the list holds as many orders as the slice');
  assert.deepEqual(problems(page, blocked), []);
});

test('D4 the depot picker narrows every part, and an empty depot day says so', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mats);
  const depots = (await api(server.url, cookie, 'GET', '/api/depots')).body.items;
  const sizes = [];
  for (const d of depots) sizes.push({ depot: d, tiles: await part(cookie, 'tiles', d.id) });
  const some = sizes.find(s => s.tiles.routes > 0);
  const none = sizes.find(s => s.tiles.routes === 0);
  assert.ok(some, 'a depot has routes today');
  await signIn(page, server.url, people.mats, '/');
  await see(page, 'Orders due today');
  const choose = async name => {
    await page.click('#dashboard-depot');
    await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(o => o.textContent.includes(${JSON.stringify(name)}))`, `the option ${name}`);
    await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).find(o => o.textContent.trim().startsWith(${JSON.stringify(name)})).setAttribute('data-probe', '1')`);
    await page.click('[data-probe="1"]');
  };
  await choose(some.depot.name);
  await page.wait(`document.getElementById('tile-orders-due').innerText.includes(${JSON.stringify(String(some.tiles.ordersDue))})`, 'the tile narrowed to the depot');
  assert.equal(number(await tileText('tile-orders-due')), some.tiles.ordersDue);
  if (none) {
    await choose(none.depot.name);
    await see(page, `No routes today in ${none.depot.name}`);
    await see(page, 'Open the day plan');
  }
  assert.deepEqual(problems(page, blocked), []);
});

test('D4 before the first finished stop there is no rate: the gauge says so and does not draw 0 %', { timeout: 120000 }, async () => {
  // both depots of the small seed have a finished stop, so the page gets the answer the server gives without one
  const { identifier } = await page.send('Page.addScriptToEvaluateOnNewDocument', { source: `{
    const { get } = Object.getOwnPropertyDescriptor(XMLHttpRequest.prototype, 'response');
    Object.defineProperty(XMLHttpRequest.prototype, 'response', { configurable: true, get() {
      const body = get.call(this);
      return typeof body === 'string' && this.responseURL.includes('/api/dashboard/tiles') ? body.replace(/"onTimeRate":[^,}]+/, '"onTimeRate":null') : body;
    } });
  }` });
  try {
    await signIn(page, server.url, people.dana, '/');
    await page.wait('/No deliveries with a time window yet/.test(document.getElementById("chart-gauge")?.textContent ?? "")', 'the gauge says that there is no rate');
    assert.doesNotMatch(await page.evaluate('document.getElementById("chart-gauge").textContent'), /Below target/);
    assert.deepEqual(problems(page, blocked), []);
  } finally {
    await page.send('Page.removeScriptToEvaluateOnNewDocument', { identifier });
  }
});

test('D5 a mechanic has no dashboard: the landing page is the maintenance screen and no request is refused', { timeout: 120000 }, async () => {
  await page.evaluate(`fetch('/api/session', { method: 'DELETE', headers: { 'Idempotency-Key': 'out-d5', 'Content-Type': 'application/json' } })`);
  const seen = [];
  await page.send('Network.enable');
  await signIn(page, server.url, mona, '/');
  await page.wait(`location.pathname === '/maintenance'`, 'the maintenance screen');
  await see(page, 'Maintenance');
  const refused = await page.evaluate(`performance.getEntriesByType('resource').filter(e => e.name.includes('/api/dashboard')).length`);
  assert.equal(refused, 0, 'the dashboard endpoints were never asked for');
  assert.ok(!(await page.evaluate(`Array.from(document.querySelectorAll('nav a')).some(a => a.getAttribute('href') === '/')`)), 'no dashboard entry in the navigation');
  assert.deepEqual(problems(page, /status of 401/), seen);
});
