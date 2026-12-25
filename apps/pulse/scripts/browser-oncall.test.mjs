// Pulse browser file, slice S20: on call in the client.
// J8 (a new override on the Payments schedule, named under Next on /oncall; an overlapping second one is
// refused with the server's text and leaves no event), an override moved one slot with the grid's keys,
// layer shifts that cannot be moved, and the gap event and alert of the business-hours schedule.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';

let app;
let page;

before(async () => {
  app = await startPulse();
  page = await browser({ waitMs: 20000 });
});

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

const see = (words) => page.wait(`(document.body ? document.body.innerText : "").includes(${JSON.stringify(words)})`, `text "${words}"`);
// a refused override answers 422 in the console; that is the case under test
const noise = () => page.errors.filter(e => !/favicon|api\/session|status of 422/.test(JSON.stringify(e)));

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.send('Page.bringToFront');
  await page.wait('!window.__old && document.readyState === "complete"', `the page at ${path} to load`);
}

const call = (method, path, body) => page.evaluate(`fetch(${JSON.stringify('/api' + path)}, { method: ${JSON.stringify(method)}, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 's20-' + Math.random() }, body: ${body === undefined ? 'undefined' : JSON.stringify(JSON.stringify(body))} }).then(async r => ({ status: r.status, body: await r.json().catch(() => ({})) }))`);

async function marcus() {
  await open('/sign-in');
  assert.equal((await call('POST', '/session', { email: 'marcus.lindqvist@brygga.example', password: 'pulse-lead-1' })).status, 200);
}

const scheduleId = async (name) => (await call('GET', '/schedules')).body.items.find(s => s.name === name).id;
const overrideEvents = () => page.evaluate('document.querySelectorAll("[id^=schedule-grid-event-o-]").length');

async function newOverride(person) {
  await page.click('#new-override');
  await page.wait('!!document.getElementById("override-form")', 'the override form');
  const field = await page.evaluate(`CSS.escape(Array.from(document.querySelectorAll('label')).find(l => l.innerText.trim().startsWith('Person on call')).htmlFor)`);
  await page.click('#' + field);
  await page.wait(`Array.from(document.querySelectorAll("[role=option]")).some(o => o.innerText.includes(${JSON.stringify(person)}))`, 'the people');
  await page.evaluate(`Array.from(document.querySelectorAll("[role=option]")).find(o => o.innerText.includes(${JSON.stringify(person)})).click()`);
  await page.click('#override-save');
}

let payments;

test('J8 override: saved for Jonas, named under Next on /oncall, an overlapping one refused and no event stays', { timeout: 180000 }, async () => {
  await marcus();
  payments = await scheduleId('Payments primary');
  await open(`/oncall/schedules/${payments}`);
  await page.wait('!!document.getElementById("schedule-grid")', 'the grid');
  await see('Weekly rotation');
  // the seed has overrides of its own: count from what is there
  await page.wait('document.querySelectorAll("[id^=schedule-grid-event-o-]").length > 0', 'the seeded overrides');
  const seeded = await overrideEvents();
  await newOverride('Jonas Økland');
  await see('Override saved for Jonas Økland');
  await page.wait(`document.querySelectorAll("[id^=schedule-grid-event-o-]").length === ${seeded + 1}`, 'the new override event');
  const now = (await call('GET', '/oncall/now')).body.items.find(i => i.scheduleId === payments);
  assert.equal(now.next.user.name, 'Jonas Økland', 'the API names Jonas next');
  await open('/oncall');
  await page.wait('!!document.getElementById("oncall-now")', 'the cards');
  await page.wait(`(() => { const t = document.getElementById("oncall-now").innerText; const i = t.indexOf("Payments primary"); return i >= 0 && t.slice(i, i + 400).includes("Jonas Økland"); })()`, 'Jonas under Payments primary');
  // the second override covers the same hours: the server refuses it with its own text
  await open(`/oncall/schedules/${payments}`);
  await page.wait(`document.querySelectorAll("[id^=schedule-grid-event-o-]").length === ${seeded + 1}`, 'the new override event');
  await newOverride('Aisha Rahman');
  await see('Another override already covers part of this time.');
  assert.equal(await overrideEvents(), seeded + 1, 'no event for the refused override');
  assert.equal(noise().length, 0, JSON.stringify(noise()));
});

test('S20 grid keys: an override moves one slot and the API has the new time; a layer shift cannot be moved', { timeout: 120000 }, async () => {
  await marcus();
  assert.ok(payments, 'J8 ran first');
  const before = (await call('GET', `/schedules/${payments}`)).body.overrides[0];
  await open(`/oncall/schedules/${payments}`);
  const id = `schedule-grid-event-o-${before.id}`;
  await page.wait(`!!document.getElementById(${JSON.stringify(id)})`, 'the override event');
  await page.evaluate(`document.getElementById(${JSON.stringify(id)}).focus()`);
  await page.key(' ');
  await page.key('ArrowDown');
  await page.key('Enter');
  await see('Override moved.');
  const after = (await call('GET', `/schedules/${payments}`)).body.overrides[0];
  assert.equal(after.startsAt - before.startsAt, 15 * 60000, 'the start is one slot later');
  assert.equal(after.endsAt - before.endsAt, 15 * 60000, 'the end is one slot later');
  // a layer shift is read only
  const label = await page.evaluate('document.querySelector("[id^=schedule-grid-event-l]").getAttribute("aria-label")');
  assert.match(label, /read only/);
});

test('QA: an override opens with Enter and with a click, is changed, and is deleted after a question; the hours are free again', { timeout: 150000 }, async () => {
  await marcus();
  const made = await call('POST', `/schedules/${payments}/overrides`, { userId: 5, startsAt: Date.parse('2026-12-16T18:00:00Z'), endsAt: Date.parse('2026-12-16T20:00:00Z'), reason: 'Wrong person' });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const id = `schedule-grid-event-o-${made.body.id}`;
  const mine = async () => (await call('GET', `/schedules/${payments}`)).body.overrides.find(o => o.id === made.body.id);
  const text = (sel) => page.evaluate(`document.querySelector(${JSON.stringify(sel)})?.innerText ?? ''`);
  await open(`/oncall/schedules/${payments}`);
  await page.wait(`!!document.getElementById("${id}")`, 'the override event');
  await page.evaluate(`document.getElementById("${id}").focus()`);
  await page.key('Enter');
  await page.wait('!!document.getElementById("override-form")', 'the override');
  assert.match(await text('[role=dialog]'), /Jonas Økland/);
  assert.deepEqual(await page.evaluate('[...document.querySelectorAll("[role=dialog] input, [role=dialog] textarea")].map(e => e.value).filter(Boolean)'), ['2026-12-16', '19:00', '2026-12-16', '21:00', 'Wrong person']);
  await page.text('#override-ends-time', '20:00');
  await page.key('Tab');
  await page.click('#override-save');
  await page.wait('!document.getElementById("override-form")', 'the dialog to close');
  assert.equal(new Date((await mine()).endsAt).toISOString(), '2026-12-16T19:00:00.000Z');
  await page.evaluate(`document.getElementById("${id}").scrollIntoView({ block: 'center', inline: 'center' })`);
  await page.click(`#${id}`);
  await page.click('#override-delete-open');
  await see('Delete the override?');
  assert.ok(await mine(), 'nothing is deleted before the answer');
  await page.evaluate('[...document.querySelectorAll("[role=alertdialog] button")].find(b => b.innerText.trim() === "Delete override").setAttribute("data-delete", "1")');
  await page.click('[data-delete="1"]');
  await see('Override deleted.');
  await page.wait(`!document.getElementById("${id}")`, 'the event to leave the grid');
  assert.equal(await mine(), undefined);
  await page.wait('document.activeElement?.id === "new-override"', 'the focus on New override');
  // a shift of a layer opens as facts, without anything to change
  await page.evaluate('(() => { const e = document.querySelector("[id^=schedule-grid-event-l]"); e.focus(); })()');
  await page.key('Enter');
  await page.wait('/Weekly rotation/.test(document.querySelector("[role=dialog]")?.innerText ?? "")', 'the shift');
  assert.equal(await page.evaluate('!!document.getElementById("override-delete-open") || !!document.getElementById("override-save")'), false);
  await page.key('Escape');
  assert.equal(noise().length, 0, JSON.stringify(noise()));
});

test('S20 gaps: the business-hours schedule shows the gap events and the alert', { timeout: 90000 }, async () => {
  await marcus();
  const id = await scheduleId('Fulfilment business hours');
  await open(`/oncall/schedules/${id}`);
  await see('Nobody is on call for part of this period');
  await page.wait('document.querySelectorAll("[id^=schedule-grid-event-g-]").length > 0', 'gap events');
  // the month shows the final schedule alone
  await page.evaluate('Array.from(document.querySelectorAll("[role=radio], [role=tab], button, label")).find(b => b.textContent.trim().startsWith("Month")).click()');
  await page.wait('document.querySelectorAll("[id^=schedule-grid-event-l]").length === 0 && document.querySelectorAll("[id^=schedule-grid-event-f-]").length > 0', 'the month of the final schedule');
});

test('QA 1-20, 2-10, 2-17: a schedule opens with today first, and a shift is shown whole', { timeout: 120000 }, async () => {
  await marcus();
  for (const width of [1280, 390]) {
    await page.setViewport(width, 900);
    await open(`/oncall/schedules/${payments}`);
    await page.wait('!!document.getElementById("schedule-grid")', 'the grid');
    const today = 'Array.from(document.querySelectorAll("#schedule-grid *")).find(e => e.children.length === 0 && e.textContent.trim() === "13" && e.getClientRects().length > 0)?.getBoundingClientRect()';
    await page.wait(`(() => { const r = ${today}; return !!r && r.left >= 0 && r.right <= innerWidth; })()`, `today in view at ${width}`);
  }
  await page.setViewport(1280, 900);
  await open('/oncall');
  await see('My shifts');
  const from = Date.parse('2026-12-13T12:00:00Z');
  const mine = (await call('GET', `/oncall/mine?from=${from}&to=${from + 30 * 86400000}`)).body.items;
  assert.ok(mine.length > 0 && mine.every(m => new Date(m.startsAt).getUTCMinutes() === 0 && m.startsAt !== from), JSON.stringify(mine.slice(0, 2)));
});
