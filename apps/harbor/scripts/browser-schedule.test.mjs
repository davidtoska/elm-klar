import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// The schedule (H29): J19 with the keyboard, the dialog's clock-change rule, a holiday that needs a
// manager's reason, a cancelled booking back in the backlog, and the plan for a reader on a phone.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const alex = { email: 'alex@harborsupply.example', password: 'harbor-planner-1', name: 'Alex' };
const taylor = { email: 'taylor@harborsupply.example', password: 'harbor-manager-1', name: 'Taylor' };
const allowed = /status of (401|409|422)/;
const iso = d => d.toISOString().slice(0, 10);
const plus = (day, n) => iso(new Date(Date.parse(day) + n * 86400000));

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

const plan = async (session, from, to) => (await getApi(server.url, session, `schedule?from=${from}&to=${to}`)).body;
const backlog = async session => (await getApi(server.url, session, 'schedule/backlog')).body.items;

// The first work week from ten weeks ahead without a holiday and without bookings.
async function freeWeek(session) {
  let monday = iso(new Date(Date.now() + 70 * 86400000));
  while (new Date(monday).getUTCDay() !== 1) monday = plus(monday, 1);
  for (;; monday = plus(monday, 7)) {
    const p = await plan(session, monday, plus(monday, 4));
    if (!p.items.length && !p.holidays.length) return monday;
  }
}

// The last Sunday of the next March: the clock goes from 02:00 to 03:00.
function springChange() {
  const now = new Date();
  const year = now.getUTCMonth() > 1 ? now.getUTCFullYear() + 1 : now.getUTCFullYear();
  let day = `${year}-03-31`;
  while (new Date(day).getUTCDay() !== 0) day = plus(day, -1);
  return day;
}

async function choose(page, id, text) {
  await page.click(id);
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.innerText.includes(${JSON.stringify(text)}))`, `the choice ${text}`);
  await page.evaluate(`[...document.querySelectorAll('[role=option]')].find(o => o.innerText.includes(${JSON.stringify(text)})).id = 'choice-under-test'`);
  await page.click('#choice-under-test');
}

async function fill(page, id, text) {
  await page.click(id);
  await page.evaluate(`document.querySelector(${JSON.stringify(id)}).select()`);
  await page.send('Input.insertText', { text });
  await page.key('Tab');
}

// Opens the plan at a day by its address.
async function openAt(page, day, span = 'week', more = '') {
  await page.evaluate(`location.hash = "#/harbor/schedule?date=${day}&span=${span}${more}"`);
  await page.wait(`location.hash.includes("date=${day}") && document.querySelector("#schedule-grid") && document.querySelector("#utilisation-installation-a")`, `the plan at ${day}`);
}

const eventOf = id => `document.getElementById("schedule-grid-event-${id}")`;
const label = (page, id) => page.evaluate(`${eventOf(id)}?.getAttribute("aria-label") || ""`);

async function book(session, job, resource, day, from, to, offset = '+01:00') {
  const answer = await command(server.url, session, 'work-items', job.id, 'book', { resource, start: `${day}T${from}:00${offset}`, end: `${day}T${to}:00${offset}`, zone: 'Europe/Oslo' });
  assert.equal(answer.status, 200, JSON.stringify(answer.body));
}

test('J19: a job is booked from the backlog, moved with the keyboard, and a taken time is refused', { timeout: 240000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, alex);
  const monday = await freeWeek(session);
  const offset = new Date(monday) > new Date(springChange()) && new Date(monday).getUTCMonth() < 10 ? '+02:00' : '+01:00';
  const waiting = await backlog(session);
  assert.ok(waiting.length >= 2);
  const job = waiting[0];
  await harborSignIn(page, server.url, alex, '/#/harbor/schedule');
  await openAt(page, monday);
  await page.wait(`document.querySelectorAll("#schedule-backlog button[id^=schedule-]").length === ${waiting.length}`, 'the backlog');
  const shown = () => page.evaluate('document.querySelector("#utilisation-installation-a").innerText');
  assert.match(await shown(), /\b0\b/);
  // The empty form says what is missing, then the job is booked on Monday from ten.
  await page.click(`#schedule-${job.id}`);
  await page.wait('document.querySelector("#booking-save")', 'the dialog');
  await page.click('#booking-save');
  await page.wait('document.body.innerText.includes("Choose a team or a van.") && document.body.innerText.includes("Give a date and a time.")', 'the errors');
  await page.wait('document.activeElement?.id === "booking-resource"', 'harbor-f3-5: the focus on the first field that is wrong');
  await choose(page, '#booking-resource', 'Team A');
  await page.click('#booking-save');
  await page.wait('document.activeElement?.id === "booking-start-date"', 'the focus on the day');
  await fill(page, '#booking-start-date', monday);
  await fill(page, '#booking-start-time', '10:00');
  await page.click('#booking-save');
  await page.wait(`document.querySelectorAll("#schedule-backlog button[id^=schedule-]").length === ${waiting.length - 1}`, 'one job less');
  let slot = (await plan(session, monday, plus(monday, 4))).items[0];
  assert.equal(slot.workItem, job.id);
  assert.equal(slot.start, Date.parse(`${monday}T10:00:00${offset}`));
  await page.wait(`document.activeElement?.id === "schedule-grid-event-${slot.id}"`, 'the focus on the new booking');
  assert.match(await label(page, slot.id), /10:00 to/);
  await page.wait(`/\\b${job.hours}\\b/.test(document.querySelector("#utilisation-installation-a").innerText)`, 'the booked hours');
  // Another job stands at ten on Tuesday for the same team.
  await book(session, waiting[1], 'installation-a', plus(monday, 1), '10:00', '12:00', offset);
  await page.evaluate('document.querySelector("#schedule-next").click()');
  await page.wait(`location.hash.includes("date=${plus(monday, 7)}")`, 'the next week');
  await page.evaluate('document.querySelector("#schedule-previous").click()');
  await page.wait(`document.querySelectorAll("[id^=schedule-grid-event-]").length === 2`, 'both bookings');
  // Held with Space, one slot down, dropped with Enter.
  await page.evaluate(`${eventOf(slot.id)}.focus()`);
  await page.key(' ');
  await page.key('ArrowDown');
  await page.key('Enter');
  await page.wait('document.body.innerText.includes("is moved.")', 'the move');
  slot = (await plan(session, monday, monday)).items[0];
  assert.equal(slot.start, Date.parse(`${monday}T10:30:00${offset}`));
  await page.wait(`document.activeElement?.id === "schedule-grid-event-${slot.id}"`, 'the focus on the moved booking');
  // To the right is Team B on Monday, then Team A on Tuesday, where another job stands.
  await page.key(' ');
  await page.key('ArrowRight');
  await page.key('ArrowRight');
  await page.key('Enter');
  await page.wait('document.body.innerText.includes("Team A is already booked")', 'the reason');
  const after = (await plan(session, monday, monday)).items[0];
  assert.deepEqual([after.id, after.start], [slot.id, slot.start]);
  await page.wait(`/Monday/.test(${eventOf(slot.id)}?.getAttribute("aria-label") || "") && !/saving/.test(${eventOf(slot.id)}.getAttribute("aria-label"))`, 'the booking back in its place');
  assert.match(await label(page, slot.id), /10:30 to/);
  assert.deepEqual(problems(page, allowed), []);
}));

test('The dialog refuses the hour the spring change skips, and nine is nine on both sides of it', { timeout: 180000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, alex);
  const sunday = springChange();
  const works = (await getApi(server.url, session, 'work-items?q=Confirm%20delivery%20access&pageSize=50')).body.items.filter(w => ['ready', 'backlog'].includes(w.status));
  assert.ok(works.length >= 2);
  const holidays = (await plan(session, plus(sunday, -7), plus(sunday, 7))).holidays.map(h => h.date);
  const near = (from, step) => { let d = from; while (holidays.includes(d) || [0, 6].includes(new Date(d).getUTCDay())) d = plus(d, step); return d; };
  const [before, later] = [near(plus(sunday, -2), -1), near(plus(sunday, 1), 1)];
  await book(session, works[0], 'installation-b', before, '09:00', '11:00', '+01:00');
  await book(session, works[1], 'installation-b', later, '09:00', '11:00', '+02:00');
  await harborSignIn(page, server.url, alex, '/#/harbor/schedule');
  let last;
  for (const [day, work] of [[before, works[0]], [later, works[1]]]) {
    await openAt(page, day, 'day');
    const slot = (await plan(session, day, day)).items.find(x => x.workItem === work.id);
    await page.wait(`/09:00 to 11:00/.test(${eventOf(slot.id)}?.getAttribute("aria-label") || "")`, `nine o'clock on ${day}`);
    last = slot.id;
  }
  await page.click(`#schedule-grid-event-${last}`);
  await page.wait('document.querySelector("#booking-save")', 'the dialog of the booking');
  await fill(page, '#booking-start-date', sunday);
  await fill(page, '#booking-start-time', '02:30');
  await page.click('#booking-save');
  await page.wait('document.body.innerText.includes("This time does not exist")', 'the missing hour');
  assert.deepEqual(problems(page, allowed), []);
}));

test('A holiday needs the manager and a reason; a cancelled booking waits again; an auditor reads', { timeout: 240000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, taylor);
  const year = new Date().getUTCFullYear() + 1;
  const day = `${year}-05-17`;
  const jobs = await backlog(session);
  await harborSignIn(page, server.url, taylor, '/#/harbor/schedule');
  const works = (await getApi(server.url, session, 'work-items?q=Check%20incoming&pageSize=50')).body.items.filter(w => ['in progress', 'ready'].includes(w.status));
  const job = works[0];
  const refused = await command(server.url, session, 'work-items', job.id, 'book', { resource: 'van-1', start: `${day}T08:00:00Z`, end: `${day}T10:00:00Z`, zone: 'Europe/Oslo' });
  assert.equal(refused.status, 422);
  assert.equal((await command(server.url, session, 'work-items', job.id, 'book', { resource: 'van-1', start: `${day}T08:00:00Z`, end: `${day}T10:00:00Z`, zone: 'Europe/Oslo', reason: 'Agreed with the customer' })).status, 200);
  // In some years the 17th of May is also Whit Monday.
  const { items: [slot], holidays: [{ name: holiday }] } = await plan(session, day, day);
  await openAtVan(page, day);
  await page.wait(`${eventOf(slot.id)}`, 'the booking of the van');
  assert.ok(await page.evaluate(`document.body.innerText.includes(${JSON.stringify(holiday)})`), 'the holiday has its name in the plan');
  await page.click(`#schedule-grid-event-${slot.id}`);
  await page.wait('document.querySelector("#booking-cancel")', 'the dialog of the booking');
  // Two hours later is still a holiday: without a reason the server says who can and how.
  await fill(page, '#booking-start-time', '12:00');
  await page.click('#booking-save');
  await page.wait('document.body.innerText.includes("A manager can book it with a reason.")', 'the refusal at the field');
  await page.wait('!!document.activeElement?.closest("[role=dialog]") && /^booking-(start-date|reason|resource|hours)$/.test(document.activeElement.id)', 'the focus on the field that was refused');
  await page.click('#booking-cancel');
  await page.wait('document.body.innerText.includes("Say why the booking is cancelled.")', 'the reason is needed');
  await page.wait('document.activeElement?.id === "booking-reason"', 'the focus on the reason');
  await page.click('#booking-reason');
  await page.send('Input.insertText', { text: 'The customer asked to wait' });
  await page.click('#booking-cancel');
  await page.wait(`!${eventOf(slot.id)} && document.body.innerText.includes("is cancelled.")`, 'the booking gone');
  assert.equal((await backlog(session)).length, jobs.length + 1);
  await page.wait(`!!document.getElementById("schedule-${job.id}")`, 'the job in the backlog');
  // Chosen in the backlog, it is booked for its two hours by one new slot in the plan (Enter, Enter).
  let free = plus(day, 7);
  while ([0, 6].includes(new Date(free).getUTCDay()) || (await plan(session, free, free)).holidays.length) free = plus(free, 1);
  await openAtVan(page, free);
  await page.evaluate(`document.getElementById("schedule-${job.id}").closest("li,[role=listitem]").querySelector("button:not(#schedule-${job.id})").click()`);
  await page.evaluate('[...document.querySelectorAll("#schedule-grid [tabindex=\\"0\\"]")].pop().focus()');
  await page.key('Home');
  for (let i = 0; i < 4; i++) await page.key('ArrowDown');
  await page.key('Enter');
  await page.key('Enter');
  await page.wait('document.body.innerText.includes("is booked.")', 'the booking by a gesture');
  const [made] = (await plan(session, free, free)).items;
  assert.deepEqual([made.workItem, made.resource, made.end - made.start], [job.id, 'van-1', 7200000]);
  assert.deepEqual(problems(page, allowed), []);

  // The auditor reads the plan in Norwegian on a phone and has nothing to press that changes it.
  const reader = await browser({ waitMs: 20000 });
  try {
    await reader.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: false });
    await harborSignIn(reader, server.url, users.ellis, '/#/harbor/schedule');
    await reader.wait('document.querySelector("#schedule-grid")', 'the plan');
    assert.equal(await reader.evaluate('document.querySelectorAll("#schedule-backlog button").length'), 0);
    await reader.click('button', 'Norsk');
    await reader.wait('document.body.innerText.includes("Skal planlegges")', 'Norwegian');
    assert.ok(await reader.evaluate('document.body.innerText.includes("Arbeidsuke")'));
    assert.ok(await reader.evaluate('document.documentElement.scrollWidth <= innerWidth'), 'no sideways scroll');
    assert.deepEqual(problems(reader, allowed), []);
  } finally { await reader.close(); }
}));

// A day with the van as the only column.
async function openAtVan(page, day) {
  await page.evaluate(`location.hash = "#/harbor/schedule?date=${day}&span=day&resources=van-1"`);
  await page.wait('document.querySelector("#utilisation-van-1") && !document.querySelector("#utilisation-installation-a")', 'the van alone');
}
