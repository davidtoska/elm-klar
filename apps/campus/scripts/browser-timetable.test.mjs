// Campus browser cases for timetable changes (S10): J5 clash, the week grid after a save, the clash
// report's links. One server and one browser for the file, the small seed and the fixed clock.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, signIn, problems, checkPage, englishBrowser } from './server.mjs';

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

const expected = /status of 40[139]|status of 422|Failed to load resource/;

const frames = () => page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
const clickBox = async (selector) => { await page.evaluate(`document.querySelector(${JSON.stringify(selector)}).click()`); await frames(); };
const choose = async (selector, label) => { await page.click(selector); await page.click('[role=option]', label); };

test('J5 timetable clash: moving a lesson into a taken room and period lists the room clash and leaves the API alone; the first suggestion saves', { timeout: 150000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const day = '2026-12-16';
  const lessons = (await api(server.url, marte, 'GET', `/api/timetable?from=${day}&to=${day}`)).body.lessons.filter((l) => l.status === 'scheduled' && l.roomId && l.registerStatus === 'none' && l.length === 1);
  const a = lessons[0];
  const b = lessons.find((l) => l.period !== a.period && l.room !== a.room && l.building === a.building);
  const lessonOf = async (id) => (await api(server.url, marte, 'GET', `/api/timetable?from=${day}&to=${day}`)).body.lessons.find((l) => l.id === id);
  await signIn(page, server.url, people.marte, `/timetable?date=${day}&building=${a.building}`);
  await page.wait(`!!document.querySelector("#timetable-event-${a.id}")`, 'the lesson in the grid');
  await clickBox(`#timetable-event-${a.id}`);
  await page.wait('!!document.querySelector("#lesson-action-move")', 'the Move action');
  await page.click('#lesson-action-move');
  await page.wait('!!document.querySelector("#lesson-period")', 'the Move form');
  await choose('#lesson-period', `Period ${b.period}`);
  const roomList = (await api(server.url, marte, 'GET', '/api/rooms')).body;
  const cap = (roomList.items ?? roomList).find((r) => r.code === b.room).capacity;
  await choose('#lesson-room', `${b.room} (${cap})`);
  await page.click('#lesson-save');
  await see(page, 'The room is taken then by');
  const same = await lessonOf(a.id);
  assert.deepEqual([same.date, same.period, same.room], [a.date, a.period, a.room], 'a refused change leaves the lesson as it was');
  await page.wait('!!document.querySelector("#lesson-suggestion-0")', 'a suggestion');
  await page.click('#lesson-suggestion-0');
  await page.wait('!document.querySelector("#lesson-suggestion-0")', 'the suggestion to be used');
  const moved = await lessonOf(a.id);
  assert.ok(moved.date !== a.date || moved.period !== a.period || moved.room !== a.room, 'the suggestion was saved');
  assert.equal(moved.status, 'moved');
  const ingrid = await apiSignIn(server.url, people.ingrid);
  assert.equal((await api(server.url, ingrid, 'PATCH', `/api/lessons/${a.id}`, { version: moved.version, note: 'x' })).status, 403);
  assert.deepEqual(problems(page, expected), []);
});

test('the week grid shows a saved change at once: Change room in the drawer puts the new room on the lesson in the grid, with no reload', { timeout: 150000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const day = '2026-12-16';
  const lessonsOf = async () => (await api(server.url, marte, 'GET', `/api/timetable?from=${day}&to=${day}`)).body.lessons;
  const a = (await lessonsOf()).find((l) => l.status === 'scheduled' && l.roomId && l.registerStatus === 'none' && l.length === 1 && l.enrolled > 0);
  const teachers = (await api(server.url, marte, 'GET', '/api/timetable/teachers')).body;
  const who = teachers.find((t) => t.name === a.teacher).id;
  const roomList = (await api(server.url, marte, 'GET', '/api/rooms')).body;
  let free = null;
  for (const r of (roomList.items ?? roomList).filter((x) => x.active && x.id !== a.roomId && x.building === a.building)) {
    const verdict = (await api(server.url, marte, 'POST', '/api/timetable/check', { lessonId: a.id, roomId: r.id })).body;
    if (verdict.clashes.length === 0) { free = r; break; }
  }
  assert.ok(free, 'a room with no clash for that lesson');
  await signIn(page, server.url, people.marte, `/timetable?view=week&kind=teacher&who=${who}&date=${day}`);
  const event = `#timetable-week-event-${a.id}`;
  await page.wait(`!!document.querySelector(${JSON.stringify(event)})`, 'the lesson in the week grid');
  assert.ok(!(await page.evaluate(`document.querySelector(${JSON.stringify(event)}).innerText`)).includes(free.code), 'the new room is not shown yet');
  await clickBox(event);
  await page.wait('!!document.querySelector("#lesson-action-room")', 'the Change room action');
  await page.click('#lesson-action-room');
  await page.wait('!!document.querySelector("#lesson-room")', 'the room form');
  await choose('#lesson-room', `${free.code} (${free.capacity})`);
  await page.click('#lesson-save');
  // the text the grid did not have before: the new room code on the same lesson, without a reload
  await page.wait(`document.querySelector(${JSON.stringify(event)})?.innerText.includes(${JSON.stringify(free.code)})`, `${free.code} on the lesson in the grid`);
  assert.equal((await lessonsOf()).find((l) => l.id === a.id).room, free.code);
  assert.deepEqual(problems(page, expected), []);
});

test('the clash report links each clash to the day view at its slot, and the lessons of that day are drawn', { timeout: 120000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const report = (await api(server.url, marte, 'GET', '/api/timetable/clashes')).body;
  const room = report.clashes.find((c) => c.kind === 'room');
  assert.ok(room.date && room.building && room.period, `the clash says where: ${JSON.stringify(room)}`);
  await signIn(page, server.url, people.marte, '/timetable/clashes');
  await see(page, room.message);
  const href = await page.evaluate(`Array.from(document.querySelectorAll('#clash-table a')).find(a => a.innerText.includes(${JSON.stringify(room.message)})).getAttribute('href')`);
  assert.ok(href.includes(`date=${room.date}`) && href.includes(`building=${encodeURIComponent(room.building)}`), href);
  await clickBox(`#clash-table a[href=${JSON.stringify(href)}]`);
  await page.wait(`location.pathname === '/timetable' && location.search.includes('date=${room.date}')`, 'the day view of the clash');
  await page.wait('document.querySelectorAll(\'[id^="timetable-event-"]\').length > 0', 'the lessons of that day drawn');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, expected), []);
});
