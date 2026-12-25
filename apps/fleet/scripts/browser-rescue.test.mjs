// Fleet browser cases of a route that cannot go on (D2): J14 Ola reports a breakdown at 390 x 844,
// Dana hands the remaining stops over to another route, and a driver is told when dispatch changes
// the route until "Seen" is pressed.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, signOut, press, choose, checkPage, problems, dayAt, switchTo } from './server.mjs';

const refusals = /status of 40[0-9]|status of 422|Failed to load resource/;
let server;
let page;
const size = (width, height) => page.send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 600 });

async function shot(name) {
  if (!process.env.FLEET_SHOTS) return;
  const { data } = await page.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: true });
  fs.writeFileSync(path.join(process.env.FLEET_SHOTS, name + '.png'), Buffer.from(data, 'base64'));
}

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  try { await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US' }); } catch { /* the cases then run in the browser's language */ }
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const mySheet = async cookie => (await api(server.url, cookie, 'GET', '/api/my/route')).body;
const routeOf = async (cookie, tail) => (await api(server.url, cookie, 'GET', `/api/routes?from=${dayAt(0)}&to=${dayAt(0)}&pageSize=50`)).body.items.find(r => r.code.startsWith('OSL') && r.code.endsWith(tail));

test('QA 1-2, 2-1 the rest of a partly delivered order gets a new attempt from its exception', { timeout: 150000 }, async () => {
  const dana = await apiSignIn(server.url, people.dana);
  // the seed's partly delivered stop on OSL -02; its order number depends on the day
  const open = (await api(server.url, dana, 'GET', '/api/exceptions?kind=damaged&status=open,acknowledged&depot=mine&pageSize=50')).body.items;
  const order = (await Promise.all(open.map(async e => (await api(server.url, dana, 'GET', '/api/orders?window=all&pageSize=1&q=' + e.orderNumber)).body.items[0]))).find(o => o.status === 'out');
  assert.ok(order, 'an open exception of a partly delivered order');
  const detail = async () => (await api(server.url, dana, 'GET', `/api/orders/${order.id}`)).body;
  const exception = (await detail()).exceptions.find(e => e.kind === 'damaged' && e.status !== 'resolved');
  await size(1280, 900);
  await switchTo(page, server.url, people.dana, `/exceptions/${exception.id}`);
  await see(page, order.number);
  for (const name of ['New attempt', 'Return to sender', 'Put on hold']) {
    await page.wait(`Array.from(document.querySelectorAll('label')).some(l => l.textContent.trim().startsWith(${JSON.stringify(name)}) && !l.querySelector('input:disabled'))`, `${name} to be open`);
  }
  await press(page, 'label', /^New attempt/);
  assert.deepEqual(await checkPage(page), []);
  await page.click('#exception-resolve');
  for (let i = 0; (await detail()).status !== 'new'; i++) { assert.ok(i < 60, 'the order waits for its new attempt'); await new Promise(r => setTimeout(r, 100)); }
  assert.ok((await detail()).exceptions.every(e => e.id !== exception.id || e.status === 'resolved'));
  assert.deepEqual(problems(page, refusals), []);
});

test('QA 2-7 Change crew says in words why a driver or a vehicle cannot be chosen', { timeout: 150000 }, async () => {
  const mats = await apiSignIn(server.url, people.mats);
  const absent = (await api(server.url, mats, 'GET', '/api/exceptions?kind=driverAbsent&pageSize=20')).body.items.find(e => e.status !== 'resolved');
  await switchTo(page, server.url, people.mats, `/exceptions/${absent.id}`);
  await press(page, 'label', /^Change crew/);
  const reasons = [];
  for (const id of ['exception-driver', 'exception-vehicle']) {
    await page.click('#' + id);
    await page.wait('document.querySelectorAll("[role=option]").length > 0', 'the options');
    reasons.push(...await page.evaluate('Array.from(document.querySelectorAll("[role=option][aria-disabled=true]")).map(e => e.innerText)'));
    await page.key('Escape');
  }
  assert.ok(reasons.length > 0, 'some of the crew is taken');
  assert.ok(reasons.some(text => /on route [A-Z]{3}-/.test(text)), reasons.join(' | '));
  assert.ok(!reasons.some(text => /onRoute|workOrder|\nworkshop$/.test(text)), reasons.join(' | '));
  await signOut(page);
});

test('D2 dispatch changes a route that is out: the route page says not seen, the driver reads what changed and presses Seen', { timeout: 180000 }, async () => {
  const ola = await apiSignIn(server.url, people.ola);
  const dana = await apiSignIn(server.url, people.dana);
  const { route, stops } = await mySheet(ola);
  const ids = stops.map(s => s.orderId);
  const swapped = [...ids.slice(0, -2), ids.at(-1), ids.at(-2)];
  const put = await api(server.url, dana, 'PUT', `/api/routes/${route.id}/stops`, { version: route.version, orderIds: swapped });
  assert.equal(put.status, 200, JSON.stringify(put.body));

  await size(1280, 900);
  await signIn(page, server.url, people.dana, `/routes/${route.id}`);
  await see(page, 'Not yet seen by the driver');
  assert.deepEqual(await checkPage(page), []);
  await shot('d2-unseen-1280');
  await signOut(page);

  await size(390, 844);
  await signIn(page, server.url, people.ola, '/my-route');
  await see(page, 'Your route changed');
  await page.wait(`/is now stop \\d, it was stop \\d\\./.test(document.body.innerText)`, 'the moved stop');
  assert.deepEqual(await checkPage(page), []);
  await shot('d2-changed-390');
  await page.click('#route-seen');
  await page.wait('!document.querySelector("#route-changed")', 'the notice to go away');
  assert.deepEqual((await mySheet(ola)).route.changes, []);
  assert.deepEqual((await api(server.url, dana, 'GET', `/api/routes/${route.id}`)).body.unseen, []);
  assert.deepEqual(problems(page, refusals), []);
});

test('J14 breakdown: Ola reports it from the run sheet, Dana hands the remaining stops over, they are on the target route', { timeout: 240000 }, async () => {
  const ola = await apiSignIn(server.url, people.ola);
  const dana = await apiSignIn(server.url, people.dana);
  const { route, stops } = await mySheet(ola);
  const left = stops.filter(s => s.status === 'pending').map(s => s.orderId);
  assert.ok(left.length > 2);

  await page.click('#problem-open');
  await page.click('#problem-send');
  await see(page, 'Choose what has happened.');
  await page.wait('document.activeElement.id === "problem-kind"', 'the focus in the choice that is missing');
  await press(page, 'label', /^The vehicle broke down$/);
  await page.text('#problem-note', 'J14 at Sinsen, the engine stopped');
  assert.deepEqual(await checkPage(page), []);
  await shot('d2-report-390');
  await page.click('#problem-send');
  await page.wait('!!document.querySelector("#problem-reported")', 'the reported problem on the run sheet');
  await page.wait('document.activeElement.id === "problem-reported"', 'the focus on the notice: the form is gone');
  const number = (await mySheet(ola)).route.problem;
  assert.match(number, /^EX-/);
  assert.deepEqual(problems(page, refusals), []);
  await signOut(page);

  await size(1280, 900);
  const exception = (await api(server.url, dana, 'GET', '/api/exceptions?q=' + number)).body.items[0];
  await signIn(page, server.url, people.dana, `/exceptions/${exception.id}`);
  await see(page, 'J14 at Sinsen, the engine stopped');
  await press(page, 'label', /^Hand over the stops/);
  await see(page, 'Route that takes all the stops');
  // The engine has suggested a route for every stop.
  const facts = (await api(server.url, dana, 'GET', `/api/exceptions/${exception.id}`)).body;
  assert.deepEqual(facts.remaining.map(s => s.orderId), left);
  assert.ok(facts.remaining[0].routeId, 'the engine has a route for the first stop');
  const codeOf = id => facts.targets.find(r => r.id === id).code;
  await page.wait(`document.querySelector("#rescue-${left[0]}")?.closest("div")?.parentElement.innerText.includes("${codeOf(facts.remaining[0].routeId)}")`, 'the suggestion in the first field');
  assert.deepEqual(await checkPage(page), []);
  await shot('d2-rescue-1280');
  // All of them to a van that is not refrigerated is refused with the rule, and nothing moves.
  const warm = await routeOf(dana, '-02');
  await choose(page, 'rescue-all', new RegExp(warm.code));
  await page.click('#exception-resolve');
  await see(page, 'chilled goods need a refrigerated vehicle');
  assert.equal((await mySheet(ola)).stops.filter(s => s.status === 'pending').length, left.length);
  for (const s of facts.remaining) if (s.routeId !== warm.id) await choose(page, 'rescue-' + s.orderId, s.routeId ? new RegExp(codeOf(s.routeId)) : /^Back to the depot/);
  await page.click('#exception-resolve');
  await page.wait(`!location.pathname.endsWith("/${exception.id}")`, 'the queue to move on');
  const pending = async id => (await api(server.url, dana, 'GET', `/api/routes/${id}`)).body.stops.filter(s => s.status === 'pending').map(s => s.orderId);
  for (const s of facts.remaining) {
    if (s.routeId) assert.ok((await pending(s.routeId)).includes(s.orderId), s.orderNumber + ' is on the route it was given to');
    else assert.equal((await api(server.url, dana, 'GET', `/api/orders/${s.orderId}`)).body.status, 'new');
  }
  assert.equal((await api(server.url, dana, 'GET', `/api/exceptions/${exception.id}`)).body.resolution, 'rescue');
  assert.deepEqual(problems(page, refusals), []);
  await signOut(page);

  // Ola's route has nothing left: the run sheet leads to the close-out.
  await size(390, 844);
  await signIn(page, server.url, people.ola, '/my-route');
  await page.wait('!!document.querySelector("#open-close-out")', 'the close-out');
  assert.deepEqual(problems(page, refusals), []);
});
