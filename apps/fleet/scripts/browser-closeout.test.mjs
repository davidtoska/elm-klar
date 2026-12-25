// Fleet browser cases of the start and the end of a route (D1): J15 the vehicle check at 390 x 844
// (a clean check lets the route start, an unsafe defect stops it, the mechanic has the repair order),
// and the close-out with a cash difference, a missing tick that needs a note, and the exception.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, gone, goto, signIn, signOut, press, checkPage, problems, dayAt } from './server.mjs';

const kari = { email: 'kari@fleet.test', password: 'fleet-driver-2', name: 'Kari Olsen' };
const refusals = /status of 40[0-9]|status of 422|Failed to load resource/;
let server;
let page;

const size = (width, height) => page.send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 600 });

// FLEET_SHOTS=<directory> keeps a picture of each step for a person to look at.
async function shot(name) {
  if (!process.env.FLEET_SHOTS) return;
  const { data } = await page.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: true });
  fs.writeFileSync(path.join(process.env.FLEET_SHOTS, name + '.png'), Buffer.from(data, 'base64'));
}

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  try { await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US' }); } catch { /* the cases then run in the browser's language */ }
  await size(390, 844);
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const myRoute = async cookie => (await api(server.url, cookie, 'GET', '/api/my/route')).body;

async function onlyOdometer(field, save, cases) {
  for (const [typed, text] of Object.entries(cases)) {
    await page.text(field, typed);
    await page.click(save);
    await page.wait('document.activeElement.matches(' + JSON.stringify(field) + ') && document.activeElement.getAttribute("aria-invalid") === "true"', 'the focus in the marked odometer');
    await new Promise(done => setTimeout(done, 300));
    await see(page, text);
  }
}

test('J15 the vehicle check: a clean one lets the route start, an unsafe defect stops it and reaches dispatch and the workshop', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, kari);
  const dana = await apiSignIn(server.url, people.dana);
  const mona = await apiSignIn(server.url, people.mona);
  const { route } = await myRoute(cookie);
  assert.equal(route.status, 'published');
  assert.equal((await api(server.url, dana, 'POST', `/api/routes/${route.id}/status`, { to: 'loading', version: route.version })).status, 200);

  await signIn(page, server.url, kari, '/my-route');
  await see(page, 'Before you leave');
  assert.deepEqual(await checkPage(page), []);
  await shot('d1-run-sheet-390');
  await page.click('#open-check');
  await page.wait('location.pathname === "/my-route/check" && !!document.querySelector("#save-check")', 'the check form');
  const km = (await api(server.url, cookie, 'GET', '/api/my/route/check')).body.odometerKm;

  // Nothing is filled in: each rule answers on its own field.
  await page.click('#save-check');
  await see(page, 'Enter the odometer.');
  await see(page, 'Tick all the items, or describe the defect.');
  await page.wait('document.activeElement.id === "check-items"', 'the focus in the first field with an error');
  assert.deepEqual(await checkPage(page), []);
  await shot('d1-check-errors-390');
  await press(page, 'label', /^All of it$/);
  // fleet-f2-1: only the odometer is wrong; the focus that goes there leaves the message until the number is another
  await onlyOdometer('#check-odometer', '#save-check', { 5: 'The odometer cannot be below', '': 'Enter the odometer.' });
  await page.text('#check-odometer', String(km + 2));
  await gone(page, 'Enter the odometer.');
  await page.click('#save-check');
  await page.wait('location.pathname === "/my-route" && !!document.querySelector("#route-out")', 'the start button after a clean check');
  await see(page, 'The check is saved.');
  await shot('d1-ready-390');

  // A second look finds the brakes: the start goes away, in the page and in the API.
  await goto(page, server.url + '/my-route/check');
  await page.text('#check-odometer', String(km + 2));
  await press(page, 'label', /not safe to drive/);
  await page.text('#check-defects', 'J15 Brakes pull to the left');
  await shot('d1-check-unsafe-390');
  await page.click('#save-check');
  await page.wait('location.pathname === "/my-route" && !document.querySelector("#route-out")', 'the run sheet without a start button');
  await see(page, 'not safe to drive');
  const now = (await myRoute(cookie)).route;
  assert.equal(now.checkState, 'unsafe');
  const refused = await api(server.url, cookie, 'POST', `/api/routes/${route.id}/status`, { to: 'out', version: now.version });
  assert.equal(refused.status, 409);
  assert.equal(refused.body.code, 'checkMissing');
  const queue = (await api(server.url, dana, 'GET', '/api/exceptions?q=' + route.code)).body.items;
  assert.ok(queue.some(e => e.kind === 'vehicleBreakdown' && e.status === 'open'), 'dispatch has the breakdown');
  assert.deepEqual(problems(page, refusals), []);

  // Mona sees the repair order; when the work is done, a new check lets the route go.
  await signOut(page);
  await size(1280, 900);
  await signIn(page, server.url, people.mona, '/maintenance');
  const order = (await api(server.url, mona, 'GET', '/api/work-orders?q=J15')).body.items[0];
  assert.equal(order.kind, 'repair');
  await goto(page, server.url + '/work-orders/' + order.id);
  await see(page, 'J15 Brakes pull to the left');
  assert.deepEqual(await checkPage(page), []);
  let version = order.version;
  for (const body of [{ status: 'scheduled', fromOn: dayAt(-1), toOn: dayAt(-1) }, { status: 'in_progress' }, { status: 'done', odometerKm: km + 2 }]) {
    const answer = await api(server.url, mona, 'POST', `/api/work-orders/${order.id}/status`, { ...body, version });
    assert.equal(answer.status, 200, JSON.stringify(answer.body));
    version = answer.body.version;
  }
  await signOut(page);
  await size(390, 844);
  await signIn(page, server.url, kari, '/my-route/check');
  await press(page, 'label', /^All of it$/);
  await page.text('#check-odometer', String(km + 2));
  await page.click('#save-check');
  await page.wait('!!document.querySelector("#route-out")', 'the start button');
  await page.click('#route-out');
  await see(page, 'The route has started.');
  await see(page, 'Next stop');
  assert.equal((await myRoute(cookie)).route.status, 'out');
  assert.deepEqual(problems(page, refusals), []);
});

test('D1 close-out: the cash differs, a parcel is missing, the note explains and the route is completed', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ola);
  const dana = await apiSignIn(server.url, people.dana);
  const { route, stops } = await myRoute(cookie);
  for (const stop of stops.filter(s => s.status === 'pending')) {
    const there = await api(server.url, cookie, 'POST', `/api/stops/${stop.id}/arrive`, { version: stop.version });
    assert.equal(there.status, 200);
    assert.equal((await api(server.url, cookie, 'POST', `/api/stops/${stop.id}/complete`, { version: there.body.version, outcome: 'failed', reason: 'nobodyHome' })).status, 200);
  }
  const sheet = (await api(server.url, cookie, 'GET', `/api/routes/${route.id}/closeout`)).body;
  assert.ok(sheet.returns.length > 1, 'failed parcels to bring back');

  await signOut(page);
  await signIn(page, server.url, people.ola, '/my-route');
  await page.click('#open-close-out');
  await page.wait('location.pathname === "/my-route/close-out" && !!document.querySelector("#save-close-out")', 'the close-out form');
  assert.deepEqual(await checkPage(page), []);
  for (const back of sheet.returns) await press(page, 'label', new RegExp(back.orderNumber));
  if (sheet.codExpectedMinor > 0) await page.text('#close-cash', String(sheet.codExpectedMinor / 100));
  await onlyOdometer('#close-odometer', '#save-close-out', { '': 'Enter the odometer.', 1: 'The odometer cannot be below' });
  for (const back of sheet.returns) await press(page, 'label', new RegExp(back.orderNumber));
  await page.text('#close-odometer', String(sheet.startKm + 48));
  if (sheet.codExpectedMinor > 0) await page.text('#close-cash', String(sheet.codExpectedMinor / 100));
  await shot('d1-close-out-390');
  await page.click('#save-close-out');
  await see(page, 'Write why the cash differs or where the missing parcels are.');
  await page.text('#close-note', 'D1 left at the terminal in Drammen');
  await press(page, 'label', new RegExp(sheet.returns[0].orderNumber));
  await page.click('#save-close-out');
  await page.wait('location.pathname === "/my-route"', 'the run sheet after the close-out');
  await see(page, 'The route is completed.');
  const after = (await api(server.url, cookie, 'GET', `/api/routes/${route.id}/closeout`)).body;
  assert.equal(after.status, 'completed');
  assert.equal(after.closeout.returnedParcels, sheet.returns[0].parcels);
  assert.ok(after.closeout.missingParcels > 0);
  assert.deepEqual(problems(page, refusals), []);

  // The dispatcher reads the check and the close-out on the route page.
  await signOut(page);
  await size(1280, 900);
  await signIn(page, server.url, people.dana, `/routes/${route.id}`);
  await see(page, 'Check and close-out');
  await see(page, 'D1 left at the terminal in Drammen');
  assert.deepEqual(await checkPage(page), []);
  await page.evaluate('document.querySelector("#route-closeout, [id^=route-closeout]")?.scrollIntoView({ block: "center" })');
  await shot('d1-route-page-1280');
  assert.equal((await api(server.url, dana, 'GET', `/api/routes/${route.id}`)).body.actualKmX10, 480);
  assert.deepEqual(problems(page, refusals), []);
});

test('D1 a dispatcher checks the vehicle for a driver without a phone, in Norwegian', { timeout: 120000 }, async () => {
  const dana = await apiSignIn(server.url, people.dana);
  const list = (await api(server.url, dana, 'GET', `/api/routes?status=loading&from=${dayAt(0)}&to=${dayAt(0)}`)).body.items;
  const route = list.find(r => /-06$/.test(r.code) && r.code.startsWith('OSL'));
  await goto(page, server.url + `/routes/${route.id}`);
  await press(page, 'button', /^Norsk$/);
  await see(page, 'Kontroll og oppgjør');
  await page.click('#route-check');
  await page.wait('!!document.querySelector("#save-check")', 'the check form');
  await see(page, 'Fant du en feil?');
  assert.deepEqual(await checkPage(page), []);
  await shot('d1-check-nb-1280');
  await press(page, 'label', /^Alt$/);
  await page.text('#check-odometer', String((await api(server.url, dana, 'GET', `/api/routes/${route.id}/check`)).body.odometerKm + 1));
  await page.click('#save-check');
  await page.wait(`location.pathname === "/routes/${route.id}"`, 'the route page');
  await see(page, 'Ingen feil');
  assert.equal((await api(server.url, dana, 'GET', `/api/routes/${route.id}/check`)).body.state, 'ok');
  await press(page, 'button', /^English$/);
  await see(page, 'Check and close-out');
  assert.deepEqual(problems(page, refusals), []);
});

test('D1 a dispatcher closes out a route whose driver could not, from the route page', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mats);
  const list = (await api(server.url, cookie, 'GET', `/api/routes?status=out&pageSize=50&from=${dayAt(0)}&to=${dayAt(0)}`)).body.items;
  const route = list.find(r => /-02$/.test(r.code) && r.code.startsWith('OSL'));
  const detail = (await api(server.url, cookie, 'GET', `/api/routes/${route.id}`)).body;
  for (const stop of detail.stops.filter(s => s.status === 'pending' || s.status === 'arrived')) {
    const there = await api(server.url, cookie, 'POST', `/api/stops/${stop.id}/arrive`, { version: 1 });
    let version = there.status === 200 ? there.body.version : undefined;
    if (version === undefined) version = (await api(server.url, cookie, 'POST', `/api/stops/${stop.id}/arrive`, { version: there.body.current.version })).body.version;
    assert.equal((await api(server.url, cookie, 'POST', `/api/stops/${stop.id}/complete`, { version, outcome: 'failed', reason: 'noAccess' })).status, 200);
  }
  const sheet = (await api(server.url, cookie, 'GET', `/api/routes/${route.id}/closeout`)).body;
  await goto(page, server.url + `/routes/${route.id}`);
  await page.click('#route-close-out');
  await page.wait(`location.pathname === "/routes/${route.id}/close-out" && !!document.querySelector("#save-close-out")`, 'the close-out form');
  assert.deepEqual(await checkPage(page), []);
  await page.text('#close-odometer', String(sheet.startKm + 30));
  if (sheet.codExpectedMinor > 0) await page.text('#close-cash', String(sheet.codExpectedMinor / 100 - 50));
  for (const line of sheet.returns) await press(page, 'label', new RegExp(line.orderNumber));
  await page.text('#close-note', 'D1 the driver went home ill');
  await shot('d1-dispatcher-close-out-1280');
  await page.click('#save-close-out');
  await page.wait(`location.pathname === "/routes/${route.id}"`, 'the route page');
  assert.equal((await api(server.url, cookie, 'GET', `/api/routes/${route.id}`)).body.status, 'completed');
  if (sheet.codExpectedMinor > 0) {
    const cash = (await api(server.url, cookie, 'GET', '/api/exceptions?q=' + route.code)).body.items;
    assert.ok(cash.some(e => e.kind === 'cashDifference'), 'the missing cash is in the queue');
  }
  assert.deepEqual(problems(page, refusals), []);
});
