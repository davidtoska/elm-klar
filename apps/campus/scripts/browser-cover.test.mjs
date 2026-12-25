// Campus browser case J17 (S27, cover planning): record an absence for Ingrid today in the drawer; her
// lessons are listed; assign the first free teacher; the API has the substitute. One server and one
// browser for the file.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, signIn, checkPage, problems, englishBrowser } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  await englishBrowser(page);
});

after(async () => {
  await page?.close();
  await server?.close();
});

const expected = /status of 40[149]|status of 422|Failed to load resource/;
const choose = async (selector, label) => { await page.click(selector); await page.click('[role=option]', label); };

test('J17 cover: record an absence for Ingrid, her lessons are listed, assign the first free teacher', { timeout: 150000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const before = (await api(server.url, marte, 'GET', '/api/cover?date=2026-12-14')).body;
  assert.equal(before.uncovered, 1, 'the seed leaves one lesson without cover');

  await signIn(page, server.url, people.marte, '/timetable/cover');
  await see(page, 'Teachers away');
  assert.deepEqual(await checkPage(page), []);

  await page.click('#cover-record');
  await page.wait('!!document.querySelector("#cover-form")', 'the absence form');
  await choose('#absence-teacher', 'Ingrid Solberg');
  await choose('#absence-reason', 'Illness');
  await page.click('#cover-save');
  await page.wait('!document.querySelector("#cover-form")', 'the drawer to close');
  await see(page, 'Ingrid Solberg');

  const after = (await api(server.url, marte, 'GET', '/api/cover?date=2026-12-14')).body;
  const hers = after.lessons.filter((l) => l.teacher === 'Ingrid Solberg' && !l.covered && l.free.length > 0);
  assert.ok(hers.length > 0, 'Ingrid has lessons today that can be covered');
  const lesson = hers[0];
  await page.wait(`!!document.querySelector("#cover-assign-${lesson.lessonId}")`, 'the Assign button of her lesson');
  await page.click(`#cover-pick-${lesson.lessonId}`);
  await page.click('[role=option]');
  await page.click(`#cover-assign-${lesson.lessonId}`);
  await see(page, 'Cover assigned');

  const lessons = (await api(server.url, marte, 'GET', '/api/cover?date=2026-12-14')).body.lessons;
  const done = lessons.find((l) => l.lessonId === lesson.lessonId);
  assert.equal(done.substitute, lesson.free[0].name);
  assert.equal(done.covered, true);
  assert.deepEqual(problems(page, expected), []);
});

test('campus-2-6 and 2-7: the choice of a teacher shows without sideways scrolling at 1280, a teacher at the weekly maximum cannot be chosen and says why', { timeout: 120000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  await page.send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 900, deviceScaleFactor: 1, mobile: false });
  try {
    await signIn(page, server.url, people.marte, '/timetable/cover');
    const open = (await api(server.url, marte, 'GET', '/api/cover?date=2026-12-14')).body.lessons.find((l) => !l.covered && l.free.some((f) => f.full));
    assert.ok(open, 'a lesson with a full teacher among the free ones');
    await page.wait(`!!document.querySelector("#cover-assign-${open.lessonId}")`, 'the row');
    const right = await page.evaluate(`document.querySelector("#cover-assign-${open.lessonId}").getBoundingClientRect().right`);
    const edge = await page.evaluate('(() => { let e = document.querySelector("#cover-table table, table"); while (e && getComputedStyle(e).overflowX === "visible") e = e.parentElement; return e ? e.getBoundingClientRect().right : innerWidth; })()');
    assert.ok(right <= edge + 1 && right <= 1280, `Assign ends at ${right}, the table's visible part at ${edge}`);
    const full = open.free.find((f) => f.full);
    await page.click(`#cover-pick-${open.lessonId}`);
    await page.wait(`[...document.querySelectorAll('[role=option]')].some((o) => o.innerText.includes(${JSON.stringify(full.name)}))`, 'the full teacher in the list');
    const option = await page.evaluate(`(() => { const o = [...document.querySelectorAll('[role=option]')].find((e) => e.innerText.includes(${JSON.stringify(full.name)})); return { text: o.innerText, disabled: o.getAttribute('aria-disabled') }; })()`);
    assert.equal(option.disabled, 'true');
    assert.match(option.text, /already at the weekly maximum/);
    await page.key('Escape');
  } finally {
    await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
  }
  assert.deepEqual(problems(page, expected), []);
});

test('campus-2-8 "Remind teachers" says the true reason of each lesson that was skipped', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.marte, '/attendance');
  await page.click('button', 'Remind teachers');
  await page.wait('!!document.querySelector("#remind-result")', 'the answer');
  const first = await page.evaluate('document.querySelector("#remind-result").innerText');
  assert.match(first, /reminders? sent/);
  assert.match(first, /no user account/);
  assert.doesNotMatch(first, /30 minutes/, 'nobody was reminded before: ' + first);
  assert.deepEqual(problems(page, expected), []);
});

test('campus-2-5 and 2-19: a lesson does not move to a day that has passed, and a taken register locks Move and Cancel with the reason', { timeout: 150000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const lessons = async (day) => (await api(server.url, marte, 'GET', `/api/timetable?from=${day}&to=${day}`)).body.lessons;
  const lesson = (await lessons('2026-12-15')).find((l) => l.section === 'English 11-1') ?? (await lessons('2026-12-15')).find((l) => l.status === 'scheduled');
  // the drawer opens from the grid: clicked in the page, since the lesson may be outside the window
  const open = async (l) => {
    await signIn(page, server.url, people.marte, `/timetable?date=${l.date}&building=${l.building}`);
    await page.wait(`!!document.querySelector('#timetable-event-${l.id}')`, 'the lesson in the grid');
    await page.evaluate(`document.querySelector('#timetable-event-${l.id}').click()`);
    await page.wait('!!document.querySelector("#lesson-actions")', 'the drawer of the lesson');
  };
  await open(lesson);
  await page.click('#lesson-action-move');
  await page.text('#lesson-date', '2026-12-01');
  await page.click('#lesson-save');
  await page.wait('!!document.querySelector("#lesson-clashes")', 'the refusal');
  assert.match(await page.evaluate('document.querySelector("#lesson-clashes").innerText'), /has passed/);
  assert.ok((await lessons('2026-12-15')).some((l) => l.id === lesson.id), 'the lesson stays on its day');

  const taken = (await lessons('2026-12-07')).find((l) => l.registerStatus === 'taken');
  await open(taken);
  await page.wait('!!document.querySelector("#lesson-locked")', 'the reason');
  const off = (id) => page.evaluate(`(() => { const b = document.querySelector('${id}'); return b.disabled || b.getAttribute('aria-disabled') === 'true'; })()`);
  assert.equal(await off('#lesson-action-move'), true);
  assert.equal(await off('#lesson-action-cancel'), true);
  assert.equal(await off('#lesson-action-room'), false);
  assert.deepEqual(problems(page, expected), []);
});

test('campus-2-27 a notice opened by its address: after closing the form the address is the list', { timeout: 90000 }, async () => {
  await signIn(page, server.url, people.marte, '/attendance/notices/new');
  await page.wait('!!document.querySelector("#notice-form")', 'the form');
  await page.click('#notice-cancel');
  await page.wait('location.pathname === "/attendance/notices" && !document.querySelector("#notice-form")', 'the address of the list');
  assert.deepEqual(problems(page, expected), []);
});
