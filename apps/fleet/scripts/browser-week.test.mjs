// Fleet browser cases of the planner's schedule (D4): the week with what covers each day, "Copy last
// week" with what a rule stopped, and the day by vehicle where a route that breaks a rule springs back.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, gone, signIn, signOut, press, checkPage, problems } from './server.mjs';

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

const view = name => page.evaluate(`Array.from(document.querySelectorAll('main [role=radio], main label, main button')).find(e => e.textContent.trim() === ${JSON.stringify(name)}).click()`);
const shifts = async (cookie, from, to) => (await api(server.url, cookie, 'GET', `/api/shifts?depot=1&from=${from}&to=${to}`)).body;
const footer = () => page.evaluate(`Array.from(document.querySelectorAll('#schedule-week tfoot td, #schedule-week tfoot th')).map(c => c.innerText.trim())`);
const said = day => day.routes === 0 ? `${day.shifts} ${day.shifts === 1 ? 'shift' : 'shifts'}` : `${day.covered} of ${day.routes} covered`;

test('D4 the week shows each driver, hours against the contract, and under each day what the API says covers it; a shift opens its day', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  await size(1280, 900);
  await signIn(page, server.url, people.dana, '/schedule');
  await see(page, 'Shift schedule');
  await page.wait('!!document.querySelector("#schedule-view")', 'the views');
  await view('Week');
  await see(page, 'Week 50');
  const week = await shifts(cookie, '2026-12-07', '2026-12-13');
  await page.wait(`document.querySelectorAll('#schedule-week tfoot td, #schedule-week tfoot th').length > 6`, 'the footer');
  const cells = await footer();
  assert.deepEqual(cells.slice(1, 8), week.cover.map(said));
  assert.ok(week.cover.some(d => d.routes > 0), 'the week has routes');
  assert.deepEqual(await checkPage(page), []);
  await shot('d4-week-1280');

  await page.click('#schedule-next');
  await see(page, 'Week 51');
  const next = await shifts(cookie, '2026-12-14', '2026-12-20');
  const some = next.items.find(s => s.status !== 'cancelled');
  await page.wait(`!!document.querySelector('#week-shift-${some.id}')`, 'the shift');
  assert.deepEqual((await footer()).slice(1, 8), next.cover.map(said));
  await page.evaluate(`document.querySelector('#week-shift-${some.id}').scrollIntoView({ block: 'center' })`);
  await page.click(`#week-shift-${some.id}`);
  await page.wait(`!!document.querySelector('#schedule-grid-event-s${some.id}')`, 'the shift on the grid of its day');
  await signOut(page);
  assert.deepEqual(problems(page, refusals), []);
});

test('D4 copy last week plans what the rules allow and lists the rest with the rule', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  await size(1280, 900);
  await signIn(page, server.url, people.dana, '/schedule');
  await page.wait('!!document.querySelector("#schedule-view")', 'the views');
  await view('Week');
  await see(page, 'Week 50');
  for (const week of ['Week 51', 'Week 52']) {
    await page.click('#schedule-next');
    await see(page, week);
  }
  const before = (await shifts(cookie, '2026-12-21', '2026-12-27')).items.length;
  // one shift is in the way already, so at least one copy is refused
  const last = (await shifts(cookie, '2026-12-14', '2026-12-20')).items.filter(s => s.status !== 'cancelled');
  const seven = 7 * 86400000;
  let inTheWay = before > 0;
  for (const one of last) {
    if (inTheWay) break;
    inTheWay = (await api(server.url, cookie, 'POST', '/api/shifts', { driverId: one.driverId, vehicleId: null, startsAt: one.startsAt + seven, endsAt: one.endsAt + seven, kind: 'regular', breakMin: 30, note: '' })).status === 201;
  }
  assert.ok(inTheWay, 'a shift in the way');
  const start = (await shifts(cookie, '2026-12-21', '2026-12-27')).items.length;
  await page.click('#week-copy');
  await page.wait('!!document.querySelector("#week-copied")', 'the result');
  const text = await page.evaluate('document.querySelector("#week-copied").innerText');
  const made = Number(/(\d+) shifts? (is|are) planned/.exec(text)?.[1]);
  const skipped = Number(/(\d+) skipped/.exec(text)?.[1]);
  assert.ok(made > 0, text);
  assert.equal(made + skipped, last.length, 'every shift of last week is made or named');
  assert.match(text, /already has a shift|hours of rest/);
  assert.equal((await shifts(cookie, '2026-12-21', '2026-12-27')).items.length, start + made);
  assert.deepEqual(await checkPage(page), []);
  await shot('d4-copied-1280');
  await press(page, 'button', /^Norsk$/);
  await see(page, 'Kopier forrige uke');
  await see(page, 'Man 21. des.');
  await shot('d4-week-nb-1280');
  await press(page, 'button', /^English$/);
  await see(page, 'Copy last week');
  await size(390, 844);
  await new Promise(resolve => setTimeout(resolve, 500));
  assert.deepEqual(await checkPage(page), []);
  await shot('d4-week-390');
  await size(1280, 900);
  await signOut(page);
  assert.deepEqual(problems(page, refusals), []);
});

test('D4 by vehicle: a route with chilled goods moved to a vehicle without cooling springs back with the rule, one that fits is saved', { timeout: 300000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const plan = async day => (await api(server.url, cookie, 'GET', `/api/plan/${day}?depot=1`)).body;
  const put = (r, vehicleId, version) => api(server.url, cookie, 'PUT', `/api/routes/${r.id}`, { version, vehicleId, strict: true });
  // one route a vehicle without cooling cannot take, and one another vehicle can: tried through the API and put back
  let day, cold, good;
  for (day of ['2026-12-13', '2026-12-14', '2026-12-15', '2026-12-16', '2026-12-17', '2026-12-18']) {
    const data = await plan(day);
    const shown = data.vehicles.filter(v => v.reason !== 'retired').slice(0, 8);
    cold = good = undefined;
    for (const r of data.routes.filter(x => ['draft', 'published'].includes(x.status) && x.hardViolations === 0 && shown.some(v => v.id === x.vehicleId))) {
      let version = r.version;
      for (const v of shown.filter(x => x.id !== r.vehicleId && !['workOrder', 'workshop'].includes(x.reason))) {
        const tried = await put(r, v.id, version);
        if (tried.status === 200) {
          good ??= { route: r, to: v.id };
          version = (await put(r, r.vehicleId, tried.body.version)).body.version;
        } else if (/coldChain/.test(JSON.stringify(tried.body))) cold ??= { route: r, to: v.id };
      }
    }
    if (cold && good) break;
  }
  assert.ok(cold && good, 'a day with a route that cannot move and one that can');
  const data = await plan(day);
  const columns = data.vehicles.filter(v => v.reason !== 'retired').slice(0, 8).map(v => v.id);

  await signIn(page, server.url, people.dana, '/schedule');
  await page.wait('!!document.querySelector("#schedule-view")', 'the views');
  await view('By vehicle');
  await page.wait('!!document.querySelector("#vehicle-grid")', 'the grid');
  for (let d = Date.parse('2026-12-13'); d < Date.parse(day); d += 86400000) await page.click('#schedule-next');
  const eventOf = r => `#vehicle-grid-event-r${r.id}`;
  const plate = id => data.vehicles.find(v => v.id === id).name;
  const on = (r, vehicle) => page.wait(`(document.querySelector('${eventOf(r)}')?.getAttribute('aria-label') ?? '').includes(${JSON.stringify(plate(vehicle))})`, `${r.code} on ${plate(vehicle)}`);
  const stored = async r => (await plan(day)).routes.find(x => x.id === r.id).vehicleId;
  const pickUp = async route => {
    await new Promise(resolve => setTimeout(resolve, 800));
    await page.evaluate(`document.querySelector('${eventOf(route)}').focus()`);
    await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: ' ', text: ' ', unmodifiedText: ' ', windowsVirtualKeyCode: 32 });
    await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: ' ', windowsVirtualKeyCode: 32 });
    await page.wait('/--grabbed/.test(document.activeElement.className)', 'the route picked up');
  };
  const move = async ({ route, to }) => {
    const steps = columns.indexOf(to) - columns.indexOf(route.vehicleId);
    await pickUp(route);
    for (let i = 0; i < Math.abs(steps); i++) await page.key(steps > 0 ? 'ArrowRight' : 'ArrowLeft');
    await page.key('Enter');
  };
  await on(cold.route, cold.route.vehicleId);
  await shot('d4-vehicles-1280');
  // the grid offers a new event and a move in time, which this view does not do: it says so and where to go
  const before = await page.evaluate(`document.querySelectorAll('[id^="vehicle-grid-event-"]').length`);
  await page.evaluate(`document.querySelector('#vehicle-grid [role=gridcell][tabindex="0"]').focus()`);
  await page.key('Enter');
  await page.key('ArrowDown');
  await page.key('Enter');
  await see(page, 'No route was made');
  await see(page, 'New routes are made in the day plan.');
  assert.equal(await page.evaluate(`document.querySelectorAll('[id^="vehicle-grid-event-"]').length`), before);
  await pickUp(good.route);
  await page.key('ArrowDown');
  await page.key('Enter');
  await see(page, 'The route keeps its time');
  await gone(page, 'No route was made');
  await on(good.route, good.route.vehicleId);
  // fleet-g1-3: past the last column is the next day, and a route keeps its day
  await pickUp(good.route);
  for (let i = 0; i < columns.length; i++) { await page.key('ArrowRight'); await new Promise(resolve => setTimeout(resolve, 100)); }
  await page.key('Enter');
  await see(page, 'The route keeps its day');
  await on(good.route, good.route.vehicleId);
  await page.wait(`document.activeElement.id === 'vehicle-grid-event-r${good.route.id}'`, 'the focus on the route');
  await move(cold);
  await see(page, 'The route was not moved');
  await see(page, 'chilled goods');
  await on(cold.route, cold.route.vehicleId);
  assert.equal(await stored(cold.route), cold.route.vehicleId, 'nothing was saved');
  assert.deepEqual(await checkPage(page), []);
  await shot('d4-refused-1280');
  await move(good);
  await on(good.route, good.to);
  for (let i = 0; i < 40 && (await stored(good.route)) !== good.to; i++) await new Promise(resolve => setTimeout(resolve, 250));
  assert.equal(await stored(good.route), good.to, 'saved');
  await signOut(page);
  assert.deepEqual(problems(page, refusals), []);
});

test('D4 a viewer reads the week without "Copy last week", a mechanic has no routes by vehicle', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.vera, '/schedule');
  await page.wait('!!document.querySelector("#schedule-view")', 'the views');
  await view('Week');
  await see(page, 'Week 50');
  assert.equal(await page.evaluate('document.querySelectorAll("#week-copy, #schedule-confirm").length'), 0);
  await signOut(page);
  await signIn(page, server.url, people.mona, '/schedule');
  await page.wait('!!document.querySelector("#schedule-view")', 'the views');
  assert.ok(!(await page.evaluate('document.querySelector("main").innerText')).includes('By vehicle'));
  await signOut(page);
  assert.deepEqual(problems(page, refusals), []);
});
