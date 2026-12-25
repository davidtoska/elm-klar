// Fleet browser cases of the drivers (F23): the list agrees with the API, the driver page shows the
// hours and the "not subject" text for a licence without C1, registering an absence for a driver with a
// published route tomorrow shows that route in the consequences and puts a driverAbsent exception in
// the queue, and the driver form saves a driver.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, api, apiSignIn, see, signIn, checkPage, problems, dayAt } from './server.mjs';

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

test('F23 the drivers list shows what the API holds and the licence buttons filter it', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const all = (await api(server.url, cookie, 'GET', '/api/drivers?pageSize=100')).body;
  const c1 = (await api(server.url, cookie, 'GET', '/api/drivers?licence=C1&pageSize=100')).body;
  assert.ok(all.total > 5 && c1.total > 0 && c1.total < all.total, 'the small seed has drivers of several licences');
  await signIn(page, server.url, people.dana, '/drivers');
  await see(page, 'Drivers');
  await see(page, all.items[0].employeeNo);
  await page.click('#licence-C1');
  await page.wait(`location.search.includes('licence=C1')`, 'the licence in the address');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(c1.items[0].name)})`, 'a C1 driver');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('F23 a driver without C1 shows the "not subject" text, a C1 driver shows the driving meter', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const b = (await api(server.url, cookie, 'GET', '/api/drivers?licence=B&status=active&pageSize=5')).body.items[0];
  const c1 = (await api(server.url, cookie, 'GET', '/api/drivers?licence=C1&status=active&pageSize=5')).body.items[0];
  await signIn(page, server.url, people.dana, `/drivers/${b.id}`);
  await see(page, 'Not subject to driving-time rules');
  assert.ok(await page.evaluate(`!!document.querySelector('#meter-week')`), 'the week meter is there');
  await signIn(page, server.url, people.dana, `/drivers/${c1.id}`);
  await page.wait(`!!document.querySelector('#meter-drive')`, 'the driving meter');
  assert.ok(!(await page.evaluate(`document.body.innerText.includes('Not subject to driving-time rules')`)));
  assert.deepEqual(await checkPage(page), []);
});

test('F23 an absence for a driver with a published route tomorrow lists the route in the consequences and opens a driverAbsent exception', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const routes = (await api(server.url, cookie, 'GET', `/api/routes?from=${dayAt(1)}&to=${dayAt(1)}&status=published&pageSize=100`)).body.items.filter(r => r.driverId);
  assert.ok(routes.length > 0, 'the small seed has a published route tomorrow with a driver');
  const route = routes[0];
  const before = (await api(server.url, cookie, 'GET', '/api/exceptions?kind=driverAbsent&pageSize=100')).body.total;
  await signIn(page, server.url, people.dana, `/drivers/${route.driverId}`);
  await page.wait('!!document.querySelector("#driver-absence")', 'the Register absence button');
  await page.click('#driver-absence');
  await page.wait(`!!document.querySelector("#driver-absence-calendar-d-${dayAt(1)}")`, 'the calendar in the modal');
  await page.click(`#driver-absence-calendar-d-${dayAt(1)}`);
  await page.click(`#driver-absence-calendar-d-${dayAt(1)}`);
  await page.click('#driver-absence-continue');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(route.code)}) && document.body.innerText.includes('loses its driver')`, 'the route in the consequences');
  assert.ok(await page.evaluate(`document.body.innerText.includes('exception is opened')`), 'the consequence says an exception opens');
  await page.click('[role=alertdialog] button.klar-button--primary, [role=dialog] button.klar-button--primary');
  await page.wait('!!document.querySelector("#driver-flash")', 'the saved notice');
  const after = (await api(server.url, cookie, 'GET', '/api/exceptions?kind=driverAbsent&pageSize=100')).body;
  assert.equal(after.total, before + 1, 'one more driverAbsent exception is in the queue');
  await see(page, 'Exceptions opened');
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('F23 the driver form saves an edit, and a stale save offers the latest version', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mats);
  const made = await api(server.url, cookie, 'POST', '/api/drivers', {
    employeeNo: 'F23-1', name: 'F23 Test Sjafor', phone: '912 34 567', depotId: 1, licence: 'C1', licenceExpiresOn: '2029-01-01', coldChain: false, contractMinWeek: 2250, hourlyMinor: 22000,
  });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const id = made.body.id;
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.mats, `/drivers/${id}/edit`);
  await page.wait('!!document.querySelector("#driver-form") && document.querySelector("#driver-name")?.value === "F23 Test Sjafor"', 'the loaded form');
  await page.text('#driver-name', 'F23 Endret Sjafor');
  await page.click('#form-save');
  await page.wait(`location.pathname === '/drivers/${id}'`, 'the driver page after the save');
  assert.equal((await api(server.url, cookie, 'GET', `/api/drivers/${id}`)).body.name, 'F23 Endret Sjafor');
  // someone else saves first: the save is a 409 and the form offers the latest version
  await page.click('#driver-edit');
  await page.wait('!!document.querySelector("#driver-form") && document.querySelector("#driver-name")?.value === "F23 Endret Sjafor"', 'the form again');
  const current = (await api(server.url, cookie, 'GET', `/api/drivers/${id}`)).body;
  const other = await api(server.url, cookie, 'PUT', `/api/drivers/${id}`, { version: current.version, employeeNo: current.employeeNo, name: 'F23 Annen Sjafor', phone: current.phone, depotId: current.depotId, licence: current.licence, licenceExpiresOn: current.licenceExpiresOn, coldChain: current.coldChain, contractMinWeek: current.contractMinWeek, hourlyMinor: current.hourlyMinor });
  assert.equal(other.status, 200, JSON.stringify(other.body));
  await page.text('#driver-phone', '900 11 222');
  await page.click('#form-save');
  await page.wait('!!document.querySelector("#driver-take-latest")', 'the conflict notice');
  await page.wait('document.activeElement?.id === "driver-conflict-alert"', 'the focus on the notice above the form');
  await page.click('#driver-take-latest');
  await page.wait('document.querySelector("#driver-name")?.value === "F23 Annen Sjafor"', 'the latest version in the form');
  assert.deepEqual(problems(page, /status of 401|status of 409/), []);
});
