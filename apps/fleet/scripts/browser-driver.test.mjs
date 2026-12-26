// Fleet browser cases of the driver's side (F13): J7 the run sheet at 390 x 844 (arrive, photo, cash,
// the delivery code, deliver; a failed stop), and the driver half of C8 (another driver's stop is not found).
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, checkPage, problems, press, switchTo, gone } from './server.mjs';

let server;
let page;
let work;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/api/health').catch(() => {});
  page = await browser({ waitMs: 20000 });
  try { await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US' }); } catch { /* the cases then run in the browser's language */ }
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
  work = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-fleet-proof-'));
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
  try { fs.rmSync(work, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 }); } catch { /* never fail on cleanup */ }
}, { timeout: 120000 });

const refusals = /status of 40[0-9]|Failed to load resource/;

async function pressMatching(selector, pattern) {
  await page.wait(`Array.from(document.querySelectorAll(${JSON.stringify(selector)})).some(e => ${pattern}.test(e.getAttribute('aria-label') || e.textContent))`, `${selector} ${pattern}`);
  await page.evaluate(`(() => { document.querySelectorAll('[data-probe]').forEach(e => e.removeAttribute('data-probe')); Array.from(document.querySelectorAll(${JSON.stringify(selector)})).find(e => ${pattern}.test(e.getAttribute('aria-label') || e.textContent)).setAttribute('data-probe', '1'); })()`);
  await page.click('[data-probe="1"]');
}

const mySheet = async cookie => (await api(server.url, cookie, 'GET', '/api/my/route')).body;
async function shot(name) {
  if (!process.env.FLEET_SHOTS) return;
  const { data } = await page.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: true });
  fs.writeFileSync(path.join(process.env.FLEET_SHOTS, name + '.png'), Buffer.from(data, 'base64'));
}
const noSideways = () => page.evaluate('document.documentElement.scrollWidth <= window.innerWidth + 1');

test('J7 run sheet: arrive, photo, cash and the code, a wrong code is refused on its field, the right one delivers', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ola);
  const before = await mySheet(cookie);
  const next = before.stops.find(s => s.status === 'pending');
  assert.ok(next.codeRequired && next.podRequired && next.codMinor === 125000, 'the next stop is the fixture with proof, cash and a code');

  await signIn(page, server.url, people.ola, '/my-route');
  await page.wait('location.pathname === "/my-route"', 'the run sheet');
  await see(page, 'Next stop');
  await see(page, next.orderNumber);
  assert.ok(await noSideways(), 'no sideways scroll on the run sheet');
  assert.deepEqual(await checkPage(page), []);
  assert.ok(await page.evaluate(`!!document.querySelector('a[href^="tel:"]')`), 'the phone number is a link');

  await page.click('#open-next-stop');
  await page.wait(`location.pathname === "/my-route/stops/${next.id}"`, 'the stop page');
  await see(page, 'Cash on delivery');
  await page.click('#arrive');
  await page.wait('!!document.querySelector("#record-stop")', 'the result form');
  assert.equal((await mySheet(cookie)).stops.find(s => s.id === next.id).status, 'arrived');

  // The photo: the queue's file input; addImmediately sends it on without an add press.
  const picture = path.join(work, 'door.png');
  fs.writeFileSync(picture, Buffer.concat([Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]), Buffer.from('a door in the morning')]));
  await page.setFileInputFiles('input[type=file]', [picture]);
  await page.wait(`!!document.querySelector('[id^="remove-file-"]')`, 'the file to be added as proof');
  assert.equal((await mySheet(cookie)).stops.find(s => s.id === next.id).files.length, 1, 'the server holds the file');

  // QA 1-9: a partial delivery may be paid for, so the cash field stays with a word about it.
  await press(page, 'label', /^Partly delivered$/);
  await see(page, 'Enter what the recipient paid for the parcels delivered.');
  assert.ok(await page.evaluate('!!document.querySelector("#stop-cash")'), 'the cash field on a partial delivery');
  await press(page, 'label', /^Delivered$/);

  // QA 1-8: the way back asks before it drops what was typed, and Stay keeps it.
  await page.text('#stop-cash', '900');
  await press(page, 'main a', /My route$/);
  await see(page, 'Leave without saving?');
  await press(page, 'button', /^Stay$/);
  await page.wait('!document.body.innerText.includes("Leave without saving?")', 'the question to go');
  assert.match(await page.evaluate('document.querySelector("#stop-cash").value'), /^900/);

  // Cash, then a wrong code: refused on the code's own field, the stop is still arrived.
  await page.text('#stop-cash', '1250');
  assert.equal(await page.evaluate(`document.querySelector('#record-stop').disabled`), true, 'Deliver waits for the four digits');
  await page.click('#stop-code');
  await page.send('Input.insertText', { text: '0000' });
  await page.wait('!document.querySelector("#record-stop").disabled', 'Deliver to wake up with four digits');
  await page.click('#record-stop');
  await see(page, 'does not match');
  assert.equal((await mySheet(cookie)).stops.find(s => s.id === next.id).status, 'arrived');
  assert.equal(await page.evaluate('document.activeElement && document.activeElement.id'), 'stop-code', 'focus is back in the first box');
  assert.ok(await noSideways(), 'no sideways scroll on the stop');
  assert.deepEqual(await checkPage(page), []);

  // QA 1-12: a refused amount puts the focus in its field.
  await page.text('#stop-cash', '900');
  await page.click('#stop-code');
  await page.send('Input.insertText', { text: '4821' });
  await page.wait('!document.querySelector("#record-stop").disabled && !document.body.innerText.includes("does not match")', 'the new code to count');
  await page.click('#record-stop');
  await see(page, 'Collect exactly');
  await page.wait('document.activeElement.id === "stop-cash"', 'the focus in the cash field');
  await page.text('#stop-cash', '1250');
  await page.click('#stop-code');
  await page.send('Input.insertText', { text: '4821' });
  await page.wait('!document.querySelector("#record-stop").disabled && !document.body.innerText.includes("does not match")', 'the new code to count');
  await page.click('#record-stop');
  await page.wait('location.pathname === "/my-route"', 'the run sheet after Deliver');
  await see(page, 'delivered');
  const after = await mySheet(cookie);
  assert.equal(after.stops.find(s => s.id === next.id).status, 'delivered');
  assert.equal(after.stops.find(s => s.id === next.id).codCollectedMinor, 125000);
  assert.deepEqual(problems(page, refusals), []);
});

test('J7 offline: arrive and deliver without a network, the recording waits and reaches the server once', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ola);
  const next = (await mySheet(cookie)).stops.find(s => s.status === 'pending');
  await goto(page, server.url + `/my-route/stops/${next.id}`);
  await page.wait('!!document.querySelector("#arrive")', 'the stop page');
  const network = offline => page.send('Network.emulateNetworkConditions', { offline, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });
  await page.send('Network.enable');
  await network(true);
  await page.click('#arrive');
  await page.wait('!!document.querySelector("#record-stop")', 'the result form without a network');
  await pressMatching('label, [role=radio]', /Not delivered/);
  await pressMatching('label, [role=radio]', /Nobody at the address/);
  await page.click('#record-stop');
  await page.wait('location.pathname === "/my-route" && !!document.querySelector("#waiting-to-send")', 'the waiting recording on the run sheet');
  await see(page, 'Kept here and sent when you are online: ' + next.orderNumber);
  assert.ok(await noSideways());
  assert.deepEqual(await checkPage(page), []);
  await shot('d2-waiting-390');
  assert.equal((await mySheet(cookie)).stops.find(s => s.id === next.id).status, 'pending', 'the server has heard nothing');
  await network(false);
  await page.wait('!!document.querySelector("#send-now") && document.querySelector("#send-now").getAttribute("aria-busy") !== "true"', 'Send now to be ready');
  await page.click('#send-now');
  await page.wait('!document.querySelector("#waiting-to-send")', 'the queue to be empty');
  assert.equal((await mySheet(cookie)).stops.find(s => s.id === next.id).status, 'failed');
  const dana = await apiSignIn(server.url, people.dana);
  const trail = (await api(server.url, dana, 'GET', `/api/orders/${next.orderId}`)).body;
  assert.equal(trail.exceptions.filter(e => e.kind === 'failedDelivery').length, 1, 'the stop is recorded once');
  assert.deepEqual(problems(page, refusals), []);
});

test('J7b a stop that fails: the reason is asked, the stop is failed and the dispatcher has the exception', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ola);
  const next = (await mySheet(cookie)).stops.find(s => s.status === 'pending');
  await goto(page, server.url + `/my-route/stops/${next.id}`);
  await page.click('#arrive');
  await page.wait('!!document.querySelector("#record-stop")', 'the result form');
  await pressMatching('label, [role=radio]', /Not delivered/);
  await pressMatching('label, [role=radio]', /Nobody at the address/);
  await page.click('#record-stop');
  await page.wait('location.pathname === "/my-route"', 'the run sheet after the result');
  const sheet = await mySheet(cookie);
  const stop = sheet.stops.find(s => s.id === next.id);
  assert.equal(stop.status, 'failed');
  assert.equal(stop.failureReason, 'nobodyHome');
  const dana = await apiSignIn(server.url, people.dana);
  const queue = await api(server.url, dana, 'GET', `/api/orders/${next.orderId}`);
  assert.ok(queue.body.exceptions.some(e => e.kind === 'failedDelivery' && e.status === 'open'), 'the failure is in the queue');
  assert.deepEqual(problems(page, refusals), []);
});

test('C8 driver half: another driver\'s stop is not found, in the page and in the API', { timeout: 120000 }, async () => {
  const ola = await apiSignIn(server.url, people.ola);
  const stop = (await mySheet(ola)).stops[0];
  const kari = { email: 'kari@fleet.test', password: 'fleet-driver-2', name: 'Kari Olsen' };
  const cookie = await apiSignIn(server.url, kari);
  assert.equal((await api(server.url, cookie, 'GET', `/api/orders/${stop.orderId}`)).status, 404);
  assert.equal((await api(server.url, cookie, 'POST', `/api/stops/${stop.id}/arrive`, { version: stop.version })).status, 404);
  await page.evaluate(`fetch('/api/session', { method: 'DELETE', headers: { 'Idempotency-Key': 'out-1', 'Content-Type': 'application/json' } })`);
  await signIn(page, server.url, kari, `/my-route/stops/${stop.id}`);
  await page.wait(`Array.from(document.querySelectorAll("h1")).some(h => h.textContent.includes("Page not found"))`, 'the Not found page');
  assert.deepEqual(problems(page, refusals), []);
});

test('QA 1-3 a driver reads neither the customer register nor the dispatch board, in the page and in the API', { timeout: 120000 }, async () => {
  const kari = { email: 'kari@fleet.test', password: 'fleet-driver-2', name: 'Kari Olsen' };
  const cookie = await apiSignIn(server.url, kari);
  const day = new Date().toISOString().slice(0, 10);
  for (const path of ['/api/customers', '/api/customers/1', '/api/customers/1/stats', '/api/customers/search?q=a', '/api/board/' + day, '/api/plan/' + day]) {
    assert.equal((await api(server.url, cookie, 'GET', path)).status, 403, path);
  }
  const routes = (await api(server.url, cookie, 'GET', '/api/routes?pageSize=50')).body.items;
  assert.ok(routes.every(r => r.driverName === 'Kari Olsen'), 'only the own routes');
  await switchTo(page, server.url, kari, '/my-route');
  for (const path of ['/customers', '/customers/1', '/dispatch/' + day, '/plan/' + day]) {
    await goto(page, server.url + path);
    await see(page, 'This page is not available for your role.');
  }
  assert.deepEqual(problems(page, refusals), []);
});

test('QA r-1 and r-2: a pickup says so and asks for the parcels collected, and the late risk of the stop closes when the driver is there', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ola);
  const dana = await apiSignIn(server.url, people.dana);
  const sheet = await mySheet(cookie);
  const open = sheet.stops.filter(s => s.status === 'pending');
  const source = (await api(server.url, dana, 'GET', `/api/orders/${open[0].orderId}`)).body;
  // a pickup whose window is over, as the second open stop: recording the first one makes it a late risk
  const made = await api(server.url, dana, 'POST', '/api/orders', {
    customerId: source.customerId, addressId: source.address.id, recipientName: 'Pia Pakke', recipientPhone: '+47 400 00 001',
    language: 'en', service: 'pickup', dueOn: sheet.route.plannedOn, windowFromMin: 420, windowToMin: 540, priority: 'normal', weightG: 3000, volumeL: 10,
    parcels: 3, cooled: false, needsTailLift: false, podRequired: false, codeRequired: false, codMinor: 0, reference: 'QA pickup', instructions: '',
  });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const orderIds = sheet.stops.map(s => s.orderId);
  orderIds.splice(orderIds.indexOf(open[0].orderId) + 1, 0, made.body.id);
  const put = await api(server.url, dana, 'PUT', `/api/routes/${sheet.route.id}/stops`, { version: (await mySheet(cookie)).route.version, orderIds });
  assert.equal(put.status, 200, JSON.stringify(put.body));
  const arrived = await api(server.url, cookie, 'POST', `/api/stops/${open[0].id}/arrive`, { version: (await mySheet(cookie)).stops.find(s => s.id === open[0].id).version });
  assert.equal(arrived.status, 200, JSON.stringify(arrived.body));
  assert.equal((await api(server.url, cookie, 'POST', `/api/stops/${open[0].id}/complete`, { version: arrived.body.version, outcome: 'failed', reason: 'noAccess' })).status, 200);
  const lateRisk = async () => (await api(server.url, dana, 'GET', `/api/orders/${made.body.id}`)).body.exceptions.find(e => e.kind === 'lateRisk');
  assert.equal((await lateRisk()).status, 'open', 'the waiting pickup is a late risk');

  await switchTo(page, server.url, people.ola, '/my-route');
  await see(page, '3 parcels to collect');
  await page.click('#open-next-stop');
  await page.wait('!!document.querySelector("#arrive")', 'the stop page');
  await see(page, 'Pickup');
  await page.click('#arrive');
  await page.wait('!!document.querySelector("#record-stop")', 'the result form');
  assert.equal((await lateRisk()).status, 'resolved', 'the late risk closed itself');
  const form = await page.evaluate('document.querySelector("#stop-record").innerText');
  assert.match(form, /Collected[\s\S]*Not collected[\s\S]*Parcels collected[\s\S]*Handed over by[\s\S]*Record pickup/);
  assert.doesNotMatch(form, /[Dd]eliver/);
  await page.click('#record-stop');
  await see(page, 'Enter the number of parcels.');
  await page.wait('document.activeElement.id === "stop-parcels"', 'the focus in the count');
  assert.ok(await noSideways());
  assert.deepEqual(await checkPage(page), []);
  await page.text('#stop-parcels', '2');
  await press(page, 'label', /^Traffic$/);
  await page.click('#record-stop');
  await page.wait('location.pathname === "/my-route"', 'the run sheet after the pickup');
  await see(page, `${made.body.number}: collected`);
  assert.equal((await mySheet(cookie)).stops.find(s => s.orderId === made.body.id).status, 'delivered');
  // fleet-f1-1: two of three is said to the driver, on the order, on the route and to dispatch
  const counted = '2 of 3 parcels collected';
  await see(page, counted);
  await goto(page, server.url + '/my-route/stops/' + (await mySheet(cookie)).stops.find(s => s.orderId === made.body.id).id);
  await see(page, counted);

  await page.send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 900, deviceScaleFactor: 1, mobile: false });
  await switchTo(page, server.url, people.dana, `/orders/${made.body.id}`);
  await press(page, '[role=tab]', /^Exceptions/);
  await see(page, 'The driver reached the stop');
  await see(page, 'Parcels missing at pickup');
  await press(page, '[role=tab]', /^Tracking/);
  await see(page, counted);
  await press(page, '[role=tab]', /^Attempts/);
  await see(page, counted);
  await goto(page, server.url + '/routes/' + sheet.route.id);
  await page.wait(`/${counted}/.test(document.querySelector("#route-short")?.innerText ?? "")`, 'the missing parcels above the stops');
  const missing = (await api(server.url, dana, 'GET', '/api/exceptions?kind=parcelsMissing&pageSize=10')).body.items.find(e => e.orderNumber === made.body.number);
  await goto(page, server.url + '/exceptions/' + missing.id);
  await see(page, counted);
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
  assert.deepEqual(problems(page, refusals), []);
});

test('fleet-g1-1 a proof photo on its way or failed is named before the stop is recorded, and is not lost', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ola);
  const dana = await apiSignIn(server.url, people.dana);
  const network = (offline, up = -1) => page.send('Network.emulateNetworkConditions', { offline, latency: 0, downloadThroughput: -1, uploadThroughput: up });
  const png = Buffer.from([0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a]);
  const stored = async stop => (await mySheet(cookie)).stops.find(s => s.id === stop.id);
  const question = '!!document.querySelector("#stop-unstored-confirm")';
  await page.send('Network.enable');
  await switchTo(page, server.url, people.ola, '/my-route');
  // opens the next stop, arrives, chooses a photo on the network given and fills in what the stop asks for
  const ready = async (name, bytes, offline, up) => {
    const stop = (await mySheet(cookie)).stops.find(s => s.status === 'pending');
    assert.ok(stop, 'a stop that is not recorded');
    await goto(page, server.url + '/my-route/stops/' + stop.id);
    await page.click('#arrive');
    await page.wait('!!document.querySelector("#record-stop")', 'the result form');
    const file = path.join(work, name);
    fs.writeFileSync(file, Buffer.concat([png, Buffer.alloc(bytes, name)]));
    await network(offline, up);
    await page.setFileInputFiles('input[type=file]', [file]);
    await see(page, name);
    if (stop.codMinor) await page.text('#stop-cash', String(stop.codMinor / 100));
    if (stop.codeRequired) {
      await page.click('#stop-code');
      await page.send('Input.insertText', { text: (await api(server.url, dana, 'GET', '/api/orders/' + stop.orderId)).body.deliveryCode });
    }
    if (await page.evaluate('!!document.querySelector("#stop-parcels")')) await page.text('#stop-parcels', String(stop.parcels));
    if (await page.evaluate('!!document.querySelector("#stop-recipient")')) await page.text('#stop-recipient', 'QA');
    return stop;
  };

  // on its way: the question names the file, and the stop is recorded when it is stored
  const slow = await ready('slow-photo.png', 1500000, false, 100000);
  await page.click('#record-stop');
  await page.wait(question, 'the question');
  await see(page, 'slow-photo.png: still being sent');
  assert.deepEqual(await checkPage(page), []);
  assert.equal((await stored(slow)).status, 'arrived', 'nothing is recorded while the photo is on its way');
  await network(false);
  await page.wait('location.pathname === "/my-route"', 'the stop to be recorded by itself');
  assert.equal((await stored(slow)).status, 'delivered');
  assert.equal((await stored(slow)).files.length, 1, 'with the photo');

  // failed: Go back keeps everything, and the stop can be recorded without the file
  const failed = await ready('failed-photo.png', 1000, true);
  await see(page, 'Failed:');
  await network(false);
  await page.click('#record-stop');
  await page.wait(question, 'the question');
  await see(page, 'failed-photo.png: ');
  await page.click('#stop-unstored-cancel');
  await gone(page, 'One file is not stored');
  assert.equal((await stored(failed)).status, 'arrived', 'Go back records nothing');
  await page.click('#record-stop');
  await page.wait(question, 'the question again');
  await page.click('#stop-unstored-confirm');
  await page.wait('location.pathname === "/my-route"', 'the run sheet');
  assert.equal((await stored(failed)).status, 'delivered');
  assert.deepEqual(problems(page, refusals), []);
});
