// Fleet browser cases of the vehicles (F25): the list agrees with the API and its kind buttons filter
// it, the vehicle page shows its facts, the plan with what it asks for and the use per week as a
// chart, the vehicle form saves an edit and refuses an odometer lower than the stored one on its
// field, Mona may edit and Vera may not, and retiring is refused while a route needs the vehicle.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, api, apiSignIn, see, signIn, checkPage, problems, dayAt, press, switchTo } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/api/health').catch(() => {});
  page = await browser({ waitMs: 30000 });
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const tab = name => page.evaluate(`Array.from(document.querySelectorAll('[role=tab]')).find(e => e.textContent.trim().startsWith(${JSON.stringify(name)})).click()`);

const vehicleBody = plate => ({
  plate, depotId: 1, kind: 'van', model: 'F25 test', capacityG: 1200000, capacityL: 9000, minLicence: 'B',
  cooled: false, tailLift: false, rangeKm: null, odometerKm: 5000, kmMinor: 450, dayMinor: 90000,
});

test('F25 the vehicles list shows what the API holds and the kind buttons filter it', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mona);
  const all = (await api(server.url, cookie, 'GET', '/api/vehicles?pageSize=100')).body;
  const reefers = (await api(server.url, cookie, 'GET', '/api/vehicles?kind=reefer_van&pageSize=100')).body;
  assert.ok(all.total > 5 && reefers.total > 0 && reefers.total < all.total, 'the small seed has vehicles of several kinds');
  await signIn(page, server.url, people.mona, '/vehicles');
  await see(page, 'Vehicles');
  await see(page, all.items[0].plate);
  await page.click('#vehicle-kind-reefer_van');
  await page.wait(`location.search.includes('kind=reefer_van')`, 'the kind in the address');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(reefers.items[0].plate)})`, 'a refrigerated van');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('F25 the vehicle page shows its facts, the plan with its reason and the use chart', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mona);
  const el = (await api(server.url, cookie, 'GET', '/api/vehicles?q=EL%2010001&pageSize=5')).body.items[0];
  assert.equal(el.plate, 'EL 10001');
  const detail = (await api(server.url, cookie, 'GET', `/api/vehicles/${el.id}`)).body;
  assert.ok(detail.plans.length > 0, 'EL 10001 has a plan');
  await signIn(page, server.url, people.mona, `/vehicles/${el.id}`);
  await page.wait('!!document.querySelector("#tile-odometer")', 'the tiles');
  await see(page, detail.odometerKm.toLocaleString('en-US'));
  await tab('Maintenance');
  await see(page, detail.plans[0].title);
  await see(page, 'Every ');
  await tab('Use');
  await page.wait('!!document.querySelector("#chart-use")', 'the use chart');
  await tab('History');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('F25 the vehicle form saves an edit and refuses a lower odometer on its field', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mats);
  const made = await api(server.url, cookie, 'POST', '/api/vehicles', vehicleBody('F25 00001'));
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const id = made.body.id;
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.mona, `/vehicles/${id}/edit`);
  await page.wait('!!document.querySelector("#vehicle-form") && document.querySelector("#vehicle-plate")?.value === "F25 00001"', 'the loaded form');
  await page.text('#vehicle-odometer', '4000');
  await page.click('#form-save');
  await see(page, 'The odometer cannot go down');
  assert.equal((await api(server.url, cookie, 'GET', `/api/vehicles/${id}`)).body.odometerKm, 5000, 'nothing was saved');
  await page.text('#vehicle-odometer', '5200');
  await page.text('#vehicle-model', 'F25 edited');
  await page.click('#form-save');
  await page.wait(`location.pathname === '/vehicles/${id}'`, 'the vehicle page after the save');
  const saved = (await api(server.url, cookie, 'GET', `/api/vehicles/${id}`)).body;
  assert.equal(saved.odometerKm, 5200);
  assert.equal(saved.model, 'F25 edited');
  await see(page, 'is saved');
  assert.deepEqual(problems(page, /status of 401|status of 422/), []);
});

test('F25 Mona may create and edit vehicles, Vera may only read them', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mats);
  const made = await api(server.url, cookie, 'POST', '/api/vehicles', vehicleBody('F25 00002'));
  const id = made.body.id;
  await page.send('Network.clearBrowserCookies');
  // Mona's landing page is /maintenance (plan 2.x, F26); the vehicles list is opened by address
  await signIn(page, server.url, people.mona, '/vehicles');
  await page.wait(`location.pathname === '/vehicles'`, 'Mona opens the vehicles');
  await page.wait('!!document.querySelector("#vehicles-new")', 'the New button');
  await page.click('#vehicles-new');
  await page.wait('!!document.querySelector("#vehicle-form") && !!document.querySelector("#vehicle-plate")', 'the empty form');
  await page.click('#form-save');
  await see(page, 'Required');
  assert.equal((await api(server.url, cookie, 'GET', '/api/vehicles?q=F25%2000003&pageSize=5')).body.total, 0);
  await page.evaluate(`document.querySelector('#user-menu')?.click()`);
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.vera, `/vehicles/${id}`);
  await page.wait('!!document.querySelector("#tile-odometer")', 'the page for Vera');
  assert.ok(!(await page.evaluate('!!document.querySelector("#vehicle-edit") || !!document.querySelector("#vehicle-retire")')), 'no edit or retire for Vera');
  await signIn(page, server.url, people.vera, '/vehicles');
  await page.wait('!!document.querySelector("table")', 'the list for Vera');
  assert.ok(!(await page.evaluate('!!document.querySelector("#vehicles-new")')), 'no New button for Vera');
  await signIn(page, server.url, people.vera, `/vehicles/${id}/edit`);
  await see(page, 'not available');
  assert.deepEqual(problems(page, /status of 401|status of 403|status of 422/), []);
});

test('F25 retiring is refused while a route needs the vehicle, and works once it does not', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mats);
  const made = await api(server.url, cookie, 'POST', '/api/vehicles', vehicleBody('F25 00004'));
  const id = made.body.id;
  const route = await api(server.url, cookie, 'POST', '/api/routes', { depotId: 1, plannedOn: dayAt(1), vehicleId: id });
  assert.equal(route.status, 201, JSON.stringify(route.body));
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.mona, `/vehicles/${id}`);
  await page.wait('!!document.querySelector("#vehicle-retire")', 'the Retire button');
  await page.click('#vehicle-retire');
  await page.wait('!!document.querySelector("#vehicle-dialog-confirm")', 'the question');
  await page.click('#vehicle-dialog-confirm');
  await see(page, 'on 1 route that is not completed');
  assert.equal((await api(server.url, cookie, 'GET', `/api/vehicles/${id}`)).body.status, 'in_service');
  const free = await api(server.url, cookie, 'PUT', `/api/routes/${route.body.id}`, { version: route.body.version, vehicleId: null });
  assert.equal(free.status, 200, JSON.stringify(free.body));
  // the question stays open with the refusal: Retire there asks again
  await page.click('#vehicle-dialog-confirm');
  await see(page, 'is retired');
  assert.equal((await api(server.url, cookie, 'GET', `/api/vehicles/${id}`)).body.status, 'retired');
  assert.deepEqual(problems(page, /status of 401|status of 409|status of 422/), []);
});

test('QA 2-9, 2-5 the mechanic is told that the history is hidden, and makes a work order from the vehicle', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mona);
  const id = (await api(server.url, cookie, 'GET', '/api/vehicles?q=EL%2010001&pageSize=5')).body.items[0].id;
  await switchTo(page, server.url, people.mona, `/vehicles/${id}`);
  await press(page, '[role=tab]', /^History/);
  await see(page, 'Your role cannot see the history of changes.');
  assert.ok(!(await page.evaluate('document.body.innerText.includes("No activity yet")')));
  await page.click('#workorder-new');
  await page.wait('location.pathname === "/work-orders/new" && !!document.querySelector("#workorder-form")', 'the work order form');
  await page.wait('document.querySelector("#workorder-vehicle").innerText.includes("EL 10001") || document.querySelector("#workorder-vehicle").value === "EL 10001"', 'the vehicle filled in');
  assert.deepEqual(await checkPage(page), []);
});
