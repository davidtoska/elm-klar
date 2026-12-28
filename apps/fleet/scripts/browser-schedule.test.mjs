// Fleet browser cases of the shift schedule (F24, plan J9): a shift made on the grid with keys and
// saved from the drawer, a stray click that is cancelled, a move to another driver that is saved,
// and a move that the rest rule refuses (the event springs back, no draft stays).
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, api, apiSignIn, see, signIn, checkPage, problems, dayAt, press, switchTo, loseAnswer } from './server.mjs';

let server;
let page;
let cookie;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/api/health').catch(() => {});
  page = await browser({ waitMs: 30000 });
  cookie = await apiSignIn(server.url, people.dana);
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const shift = 8; // Shift modifier of the CDP key events
const space = async () => {
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: ' ', text: ' ', unmodifiedText: ' ', modifiers: 0, windowsVirtualKeyCode: 32 });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: ' ', modifiers: 0, windowsVirtualKeyCode: 32 });
};
const shiftsOf = async (driver, from, to) => (await api(server.url, cookie, 'GET', `/api/shifts?depot=1&driver=${driver}&from=${from}&to=${to}`)).body.items;
const drivers = async () => (await api(server.url, cookie, 'GET', '/api/drivers?depot=1&status=active&pageSize=100')).body.items;
const grab = async (id) => {
  await page.evaluate(`document.querySelector("#schedule-grid-event-s${id}").focus()`);
  await page.wait(`document.activeElement.id === "schedule-grid-event-s${id}"`, 'the event focused');
  await space();
  await page.wait('/--grabbed/.test(document.activeElement.className)', 'the event picked up');
};
const gridReady = async () => {
  await page.wait('!!document.querySelector("#schedule-grid") && !!document.querySelector("[id^=schedule-grid-cell-]") && !!document.querySelector("[id^=schedule-grid-event-]")', 'the grid with its events');
  await page.wait('!document.querySelector("[aria-busy=true]")', 'the grid to settle');
  // the shifts, the absences and the markers arrive one after the other and each redraws the grid
  await new Promise(resolve => setTimeout(resolve, 1500));
};
const eventLabels = () => page.evaluate('Array.from(document.querySelectorAll("[id^=schedule-grid-event-]")).map(e => e.getAttribute("aria-label"))');
const column = async (driverId) => {
  const list = (await drivers()).slice(0, 8);
  return list.findIndex(d => d.id === driverId);
};

test('F24 a marked day of the calendar says how many shifts are not confirmed', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.dana, '/schedule');
  await page.wait('Array.from(document.querySelectorAll("[role=gridcell], [role=gridcell] *")).some(e => /\\b\\d+ unconfirmed shifts?\\b/.test(e.getAttribute("aria-label") ?? ""))', 'a day read out with the number');
});

test('J9 a shift made with the keys is saved from the drawer, then moved to another driver', { timeout: 240000 }, async () => {
  // a driver of the depot who sorts first and has no shift: the free column to move to
  const free = await api(server.url, await apiSignIn(server.url, people.mats), 'POST', '/api/drivers', {
    employeeNo: 'F24-1', name: 'Aaa Free Driver', phone: '912 34 567', depotId: 1, licence: 'B', licenceExpiresOn: '2030-01-01', coldChain: false, contractMinWeek: 2250, hourlyMinor: 22000,
  });
  assert.equal(free.status, 201, JSON.stringify(free.body));
  const list = await drivers();
  const fredrik = list.find(d => d.employeeNo === '9001');
  assert.ok(fredrik && (await column(fredrik.id)) >= 0, 'Fredrik is on the first page');
  assert.equal((await shiftsOf(fredrik.id, dayAt(0), dayAt(7))).length, 0, 'Fredrik has no shift in the week');
  await signIn(page, server.url, people.dana, '/schedule');
  await see(page, 'Shift schedule');
  await gridReady();
  // Enter, Shift+Down three times, Enter: a new shift of four slots from the focused slot
  await page.evaluate(`document.querySelector("[id^=schedule-grid-cell-][id$='-${fredrik.id}-480']").focus()`);
  await page.key('Enter');
  for (let i = 0; i < 3; i++) await page.key('ArrowDown', shift);
  await page.key('Enter');
  await page.wait('!!document.querySelector("#shift-save")', 'the shift drawer');
  assert.ok((await eventLabels()).some(label => /saving/.test(label)), 'the draft is drawn as pending while the drawer is open');
  await page.click('#shift-save');
  await page.wait('!document.querySelector("#shift-save")', 'the drawer to close');
  const made = await shiftsOf(fredrik.id, dayAt(0), dayAt(7));
  assert.equal(made.length, 1, 'one new shift in the API');
  assert.equal(made[0].status, 'planned');
  assert.equal(made[0].endsAt - made[0].startsAt, 8 * 3600000, 'a short gesture gets eight hours');
  await page.wait(`!!document.querySelector("#schedule-grid-event-s${made[0].id}")`, 'the saved shift on the grid');
  assert.ok(!(await eventLabels()).some(label => /saving/.test(label)), 'no pending event stays');
  // move it to a driver with no shift around that day: saved with the new driverId
  const target = list.find(d => d.id === free.body.id);
  const steps = (await column(target.id)) - (await column(fredrik.id));
  assert.ok(steps < 0, 'the free driver is a column to the left');
  await grab(made[0].id);
  for (let i = 0; i < -steps; i++) await page.key('ArrowLeft');
  await page.key('Enter');
  let moved;
  for (let i = 0; i < 40; i++) {
    moved = (await shiftsOf(target.id, dayAt(0), dayAt(7)));
    if (moved.length) break;
    await new Promise(r => setTimeout(r, 250));
  }
  assert.equal(moved.length, 1, 'the shift is now the other driver\'s');
  assert.equal(moved[0].id, made[0].id);
  assert.equal(moved[0].driverId, target.id);
  assert.equal((await shiftsOf(fredrik.id, dayAt(0), dayAt(7))).length, 0);
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('fleet-f1-5, f1-6 a refused shift puts the focus in its field, and a shift is deleted only after a question', { timeout: 240000 }, async () => {
  const fredrik = (await drivers()).find(d => d.name === 'Fredrik Ledig');
  const start = Date.parse(dayAt(1) + 'T09:00:00Z');
  const made = await api(server.url, cookie, 'POST', '/api/shifts', { driverId: fredrik.id, vehicleId: null, startsAt: start, endsAt: start + 4 * 3600000, kind: 'regular', breakMin: 0, note: '' });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const still = async () => (await shiftsOf(fredrik.id, dayAt(0), dayAt(7))).some(s => s.id === made.body.id);
  await signIn(page, server.url, people.dana, '/schedule');
  await gridReady();
  await page.click('#schedule-next');
  const event = '[id="schedule-grid-event-s' + made.body.id + '"]';
  await page.wait('!!document.querySelector(' + JSON.stringify(event) + ')', 'the shift on its day');
  await page.click(event);
  await page.wait('!!document.querySelector("#shift-end-time")', 'the drawer');
  await page.text('#shift-end-time', '25:99');
  await page.key('Tab');
  await page.click('#shift-save');
  await page.wait('document.activeElement.id === "shift-end-time"', 'the focus in the time that is wrong');
  await page.click('#shift-delete');
  await see(page, 'Delete the shift?');
  await page.click('#shift-delete-question-cancel');
  await page.wait('document.activeElement.id === "shift-delete"', 'the focus back on the button');
  assert.ok(await still(), 'Cancel deletes nothing');
  await page.click('#shift-delete');
  await page.click('#shift-delete-question-confirm');
  await page.wait('!document.querySelector("#shift-delete")', 'the drawer to close');
  assert.ok(!(await still()), 'the shift is gone');
});

test('J9 a stray click on an empty slot followed by Cancel creates nothing', { timeout: 180000 }, async () => {
  await signIn(page, server.url, people.dana, '/schedule');
  await gridReady();
  const before = (await api(server.url, cookie, 'GET', `/api/shifts?depot=1&from=${dayAt(0)}&to=${dayAt(7)}`)).body.total;
  const cell = await page.evaluate(`(() => { const c = Array.from(document.querySelectorAll("[id^=schedule-grid-cell-]")).find(e => /-(1380|1320)$/.test(e.id)); return c ? c.id : null; })()`);
  assert.ok(cell, 'an empty late slot');
  // a person holds the button longer than one frame: the grid installs its mouse-up listener after the press render
  await page.click(`[id="${cell}"]`, undefined, { hold: 120 });
  await page.wait('!!document.querySelector("#shift-cancel")', 'the drawer');
  await page.click('#shift-cancel');
  await page.wait('!document.querySelector("#shift-cancel")', 'the drawer to close');
  assert.ok(!(await eventLabels()).some(label => /saving/.test(label)), 'the draft is gone');
  const after = (await api(server.url, cookie, 'GET', `/api/shifts?depot=1&from=${dayAt(0)}&to=${dayAt(7)}`)).body.total;
  assert.equal(after, before, 'nothing was created');
  assert.equal(await page.evaluate(`document.querySelectorAll('[id^=schedule-grid-cell-][id$="-480"]').length`), 8, 'the grid draws eight drivers of the depot, not all of them');
});

test('J9 moving the 06:00 shift of tomorrow to Jonas Lie is refused with the rest rule and springs back', { timeout: 240000 }, async () => {
  const list = await drivers();
  const jonas = list.find(d => d.name === 'Jonas Lie');
  const four = list.find(d => d.id === 4);
  const steps = (await column(jonas.id)) - (await column(four.id));
  assert.ok(steps !== 0, 'two different columns');
  const mine = (await shiftsOf(4, dayAt(1), dayAt(1)))[0];
  assert.ok(mine, 'driver 4 has a shift tomorrow');
  await signIn(page, server.url, people.dana, '/schedule');
  await gridReady();
  await page.click('#schedule-next');
  await page.wait(`!!document.querySelector("#schedule-grid-event-s${mine.id}")`, 'the shift of tomorrow');
  await grab(mine.id);
  for (let i = 0; i < Math.abs(steps); i++) await page.key(steps > 0 ? 'ArrowRight' : 'ArrowLeft');
  await page.key('Enter');
  await see(page, 'hours of rest');
  await page.wait(`!!document.querySelector("#schedule-grid-event-s${mine.id}") && !Array.from(document.querySelectorAll("[id^=schedule-grid-event-]")).some(e => /saving/.test(e.getAttribute("aria-label")))`, 'the event back with no draft');
  const now = (await shiftsOf(4, dayAt(1), dayAt(1)))[0];
  assert.equal(now.driverId, 4, 'the shift stays with driver 4');
  assert.equal(now.version, mine.version, 'and was not written');
  assert.deepEqual(await checkPage(page), []);
});

test('QA 1-6 the schedule opens on the dispatcher\'s own depot, and another depot\'s is read only', { timeout: 150000 }, async () => {
  await switchTo(page, server.url, people.bjorn, '/schedule');
  await see(page, 'Bergen Harbour');
  await page.wait('!!document.querySelector("#schedule-confirm")', 'Confirm shifts on the own depot');
  await press(page, 'button, [role=combobox]', /Bergen Harbour|^Depot$/);
  await press(page, '[role=option]', /^Oslo Central/);
  await page.wait('!!document.querySelector("#other-depot")', 'the reason on another depot');
  assert.ok(!(await page.evaluate('!!document.querySelector("#schedule-confirm")')), 'no Confirm shifts there');
  assert.deepEqual(problems(page, /status of 401|status of 422/), []); // the 422 is J9's refused move
});

test('fleet-g1-2, g1-5 a shift is not moved away from its published route, and the refusal gives the focus back', { timeout: 240000 }, async () => {
  const day = (await api(server.url, cookie, 'GET', `/api/plan/${dayAt(1)}?depot=1`)).body;
  const listed = (await api(server.url, cookie, 'GET', `/api/shifts?depot=1&from=${dayAt(1)}&to=${dayAt(1)}`)).body.items;
  const mine = listed.find(s => day.routes.some(r => r.code === s.routeCode && r.status === 'published'));
  assert.ok(mine, 'a shift with a published route');
  const now = async () => (await shiftsOf(mine.driverId, dayAt(1), dayAt(1))).find(s => s.id === mine.id);
  const event = `#schedule-grid-event-s${mine.id}`;
  await switchTo(page, server.url, people.mats, '/schedule');
  await gridReady();
  await page.click('#schedule-next');
  await page.wait(`!!document.querySelector("${event}")`, 'the shift');
  await gridReady();
  // the drawer: the times, and the driver
  await page.click(event);
  await page.wait('!!document.querySelector("#shift-start-time")', 'the drawer');
  for (const [field, time] of [['#shift-start-time', '20:00'], ['#shift-end-time', '23:00']]) { await page.text(field, time); await page.key('Tab'); }
  await page.click('#shift-save');
  await see(page, `Route ${mine.routeCode} leaves at`);
  assert.equal((await now()).version, mine.version, 'nothing is saved');
  await page.click('#shift-cancel');
  await press(page, 'button', /^Discard$/);
  await page.wait('!document.querySelector("#shift-cancel")', 'the drawer to close');
  // the grid with the keys, twelve steps later on the same day
  await grab(mine.id);
  for (let i = 0; i < 12; i++) await page.key('ArrowDown');
  await page.key('Enter');
  await see(page, 'The shift was not saved');
  await see(page, `Route ${mine.routeCode} leaves at`);
  await page.wait(`document.activeElement.id === "schedule-grid-event-s${mine.id}"`, 'the focus back on the shift');
  assert.equal((await now()).startsAt, mine.startsAt);
  assert.deepEqual(problems(page, /status of 401|status of 422/), []);
});

test('fleet-g1-3 a shift moved with the keys past the first column is saved on the day before', { timeout: 240000 }, async () => {
  const list = await drivers();
  const free = [];
  for (const d of list.slice(0, 8)) if (!(await shiftsOf(d.id, dayAt(4), dayAt(8))).length) free.push(d);
  assert.ok(free.length, 'a driver with no shift late in the week');
  const start = Date.parse(dayAt(6) + 'T09:00:00Z');
  const made = await api(server.url, cookie, 'POST', '/api/shifts', { driverId: free[0].id, vehicleId: null, startsAt: start, endsAt: start + 4 * 3600000, kind: 'regular', breakMin: 0, note: '' });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  await switchTo(page, server.url, people.dana, '/schedule');
  await gridReady();
  for (let i = 0; i < 6; i++) await page.click('#schedule-next');
  await page.wait(`!!document.querySelector("#schedule-grid-event-s${made.body.id}")`, 'the shift on its day');
  await new Promise(resolve => setTimeout(resolve, 1500));
  const steps = (await page.evaluate('document.querySelectorAll(\'[id^=schedule-grid-cell-][id$="-480"]\').length'));
  await grab(made.body.id);
  // a whole row of columns to the left is the same driver, the day before
  for (let i = 0; i < steps; i++) { await page.key('ArrowLeft'); await new Promise(resolve => setTimeout(resolve, 100)); }
  await page.key('Enter');
  let moved;
  for (let i = 0; i < 40; i++) {
    moved = (await shiftsOf(free[0].id, dayAt(4), dayAt(8)))[0];
    if (moved?.startsAt !== start) break;
    await new Promise(resolve => setTimeout(resolve, 250));
  }
  assert.equal(moved.startsAt, start - 86400000, 'the shift is a day earlier in the API');
  await page.wait(`document.activeElement.id === "schedule-grid-event-s${made.body.id}"`, 'the shift drawn on that day, with the focus');
  assert.deepEqual(problems(page, /status of 401|status of 422/), []);
});

test('Confirm shifts confirms a shift that was planned after a press whose answer was lost', { timeout: 240000 }, async () => {
  const made = await api(server.url, await apiSignIn(server.url, people.mats), 'POST', '/api/drivers', {
    employeeNo: 'F24-2', name: 'Zoe Later Shifts', phone: '912 34 568', depotId: 1, licence: 'B', licenceExpiresOn: '2030-01-01', coldChain: false, contractMinWeek: 2250, hourlyMinor: 22000,
  });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const plan = async after => {
    const start = Date.parse(dayAt(after) + 'T09:00:00Z');
    const shift = await api(server.url, cookie, 'POST', '/api/shifts', { driverId: made.body.id, vehicleId: null, startsAt: start, endsAt: start + 4 * 3600000, kind: 'regular', breakMin: 0, note: '' });
    assert.equal(shift.status, 201, JSON.stringify(shift.body));
  };
  const states = async () => (await shiftsOf(made.body.id, dayAt(0), dayAt(7))).map(s => s.status);
  await plan(2);
  await switchTo(page, server.url, people.dana, '/schedule');
  await gridReady();
  await loseAnswer(page, '/api/shifts/confirm');
  await page.click('#schedule-confirm');
  await see(page, 'The shifts were not confirmed');
  assert.deepEqual(await states(), ['confirmed'], 'the server had done it');
  await plan(4);
  await page.click('#schedule-confirm');
  await see(page, 'Shifts confirmed');
  assert.deepEqual(await states(), ['confirmed', 'confirmed']);
});
