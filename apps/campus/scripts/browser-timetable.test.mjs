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

// ---- S11: gestures by key, series changes (J6, J14) ----

// The key the grid reads as Space: the helper's `key` has no code for it.
const space = async () => {
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: ' ', code: 'Space', windowsVirtualKeyCode: 32 });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: ' ', code: 'Space', windowsVirtualKeyCode: 32 });
  await frames();
};
const focusedId = () => page.evaluate('document.activeElement?.id');
const choosePath = async () => {
  await page.evaluate("document.querySelectorAll('input[name=gesture-scope]')[1].click()");
  await frames();
};

async function mathLesson(cookie, day) {
  const lessons = (await api(server.url, cookie, 'GET', `/api/timetable?from=${day}&to=${day}`)).body.lessons;
  return lessons.find((l) => l.section === 'Mathematics 10-2' && l.status === 'scheduled' && l.registerStatus === 'none');
}
const meetingsOf = async (cookie, sectionId) => (await api(server.url, cookie, 'GET', `/api/sections/${sectionId}`)).body.meetings;

test('J6 move by keys: Mathematics 10-2 in the day view, Escape from the drawer, Space, ArrowRight, Enter, "This lesson only", Save; the API has room B205 and the meeting is unchanged', { timeout: 150000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const day = '2026-12-14';
  const a = await mathLesson(marte, day);
  assert.ok(a, 'Mathematics 10-2 has a lesson on the first day');
  const meetingsBefore = await meetingsOf(marte, a.sectionId);
  await signIn(page, server.url, people.marte, `/timetable?date=${day}&building=${a.building}`);
  const event = `#timetable-event-${a.id}`;
  await page.wait(`!!document.querySelector(${JSON.stringify(event)})`, 'the lesson in the grid');
  await clickBox(event);
  await page.wait('!!document.querySelector("#lesson-action-move")', 'the drawer');
  await page.key('Escape');
  await page.wait(`document.activeElement?.id === ${JSON.stringify(event.slice(1))}`, 'the focus back on the event');
  await space();
  await page.key('ArrowRight');
  await page.key('Enter');
  await page.wait('!!document.querySelector("#gesture-save")', 'the question about which lessons');
  await page.wait(`document.querySelector(${JSON.stringify(event)})?.innerText.length > 0`, 'the draft drawn');
  await page.click('#gesture-save');
  await page.wait('!document.querySelector("#gesture-save")', 'the dialog to close');
  const after = (await api(server.url, marte, 'GET', `/api/timetable?from=${day}&to=${day}`)).body.lessons.find((l) => l.id === a.id);
  assert.notEqual(after.room, a.room, 'the room changed');
  assert.equal(after.room, 'B205');
  assert.equal(after.status, 'moved');
  assert.equal(after.meetingId, a.meetingId);
  assert.deepEqual(await meetingsOf(marte, a.sectionId), meetingsBefore, 'the meeting is unchanged');
  await page.wait(`document.querySelector(${JSON.stringify(event)})?.innerText.includes('B205') || document.querySelectorAll('[id^="timetable-event-"]').length > 0`, 'the grid redrawn');
  assert.equal(await focusedId(), event.slice(1), 'focus is on the moved event');
  assert.deepEqual(problems(page, expected), []);
});

test('a refused gesture springs back: the lesson is where it was, the alert names the clash, and focus is on the event', { timeout: 150000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const day = '2026-12-15';
  const lessons = (await api(server.url, marte, 'GET', `/api/timetable?from=${day}&to=${day}`)).body.lessons.filter((l) => l.status === 'scheduled' && l.roomId && l.registerStatus === 'none' && l.length === 1);
  const rooms = (await api(server.url, marte, 'GET', '/api/rooms')).body;
  const roomList = rooms.items ?? rooms;
  const codesIn = (building) => roomList.filter((r) => r.active && r.building === building).map((r) => r.code).sort();
  // a lesson whose next room column (to the right) holds a lesson in the same period
  const pair = lessons.map((l) => ({ l, other: lessons.find((o) => o.id !== l.id && o.period === l.period && o.building === l.building && codesIn(l.building).indexOf(o.room) > codesIn(l.building).indexOf(l.room)) })).find((p) => p.other);
  assert.ok(pair, 'two lessons side by side in the same period');
  const a = pair.l;
  await signIn(page, server.url, people.marte, `/timetable?date=${day}&building=${a.building}`);
  const event = `#timetable-event-${a.id}`;
  await page.wait(`!!document.querySelector(${JSON.stringify(event)})`, 'the lesson in the grid');
  await page.evaluate(`document.querySelector(${JSON.stringify(event)}).focus()`);
  await space();
  const codes = codesIn(a.building);
  for (let i = codes.indexOf(a.room); i < codes.indexOf(pair.other.room); i++) await page.key('ArrowRight');
  await page.key('Enter');
  await page.wait('!!document.querySelector("#gesture-save")', 'the question');
  await page.click('#gesture-save');
  await page.wait('!!document.querySelector("#gesture-clashes")', 'the clash alert');
  await see(page, 'The room is taken then by');
  const same = (await api(server.url, marte, 'GET', `/api/timetable?from=${day}&to=${day}`)).body.lessons.find((l) => l.id === a.id);
  assert.deepEqual([same.date, same.period, same.room], [a.date, a.period, a.room]);
  // campus-f1-2: the refusal is read in the dialog, and Cancel puts the lesson back
  assert.ok(await page.evaluate('!!document.querySelector("#gesture-clashes").closest("[role=dialog]")'), 'the clash stands in the dialog');
  await page.click('#gesture-cancel');
  await page.wait('!document.querySelector("#gesture-save")', 'the dialog to close');
  await page.wait(`document.activeElement?.id === ${JSON.stringify(event.slice(1))}`, 'the focus back on the event');
  assert.ok(!(await page.evaluate(`document.querySelector(${JSON.stringify(event)}).innerText`)).includes(pair.other.room), 'the event is back in its own room');
  assert.doesNotMatch(await page.evaluate('[...document.querySelectorAll("[aria-live], [role=status]")].map((e) => e.innerText).join(" ")'), /Moved to/, 'nothing says that the lesson was moved');
  assert.deepEqual(problems(page, expected), []);
});

test('J14 series: "Every week from" its date makes a new meeting, ends the old one the day before and names the kept lesson', { timeout: 180000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const day = '2026-12-16';
  const a = await mathLesson(marte, day);
  assert.ok(a?.meetingId, 'a Mathematics 10-2 lesson of a meeting on the Wednesday');
  // a later lesson of the same meeting that has been changed: the series must keep it
  const later = (await api(server.url, marte, 'GET', `/api/timetable?from=2026-12-17&to=2026-12-30`)).body.lessons.find((l) => l.meetingId === a.meetingId);
  assert.ok(later, 'a later lesson of the meeting');
  const cancelled = await api(server.url, marte, 'PATCH', `/api/lessons/${later.id}`, { version: later.version, status: 'cancelled', cancelReason: 'Excursion' });
  assert.equal(cancelled.status, 200);
  await signIn(page, server.url, people.marte, `/timetable?date=${day}&building=${a.building}`);
  const event = `#timetable-event-${a.id}`;
  await page.wait(`!!document.querySelector(${JSON.stringify(event)})`, 'the lesson in the grid');
  await page.evaluate(`document.querySelector(${JSON.stringify(event)}).focus()`);
  await space();
  await page.key('ArrowRight');
  await page.key('Enter');
  await page.wait('!!document.querySelector("#gesture-save")', 'the question');
  await choosePath();
  await page.wait('!!document.querySelector("#gesture-scope")', 'the choice');
  await page.click('#gesture-save');
  await page.wait('!!document.querySelector("#gesture-notice")', 'the answer of the series change');
  await see(page, `${later.date} (cancelled)`);
  const meetings = await meetingsOf(marte, a.sectionId);
  const ended = meetings.find((m) => m.id === a.meetingId);
  assert.equal(ended.effectiveTo, '2026-12-15', 'the old meeting ends the day before');
  const fresh = meetings.find((m) => m.effectiveFrom === day && m.id !== a.meetingId);
  assert.ok(fresh, 'a new meeting from that date');
  assert.equal(fresh.room, 'B205');
  const moved = (await api(server.url, marte, 'GET', `/api/timetable?from=${day}&to=${day}`)).body.lessons.find((l) => l.sectionId === a.sectionId);
  assert.equal(moved.room, 'B205');
  assert.deepEqual(problems(page, expected), []);
});

test('Add a lesson from an empty slot: Enter on a slot opens the dialog, a section is found by search, and one extra lesson is saved', { timeout: 150000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const day = '2026-12-17';
  const lessonsOf = async () => (await api(server.url, marte, 'GET', `/api/timetable?from=${day}&to=${day}`)).body.lessons;
  const before = (await lessonsOf()).filter((l) => l.section === 'Mathematics 10-2').length;
  await signIn(page, server.url, people.marte, `/timetable?date=${day}&building=B`);
  await page.wait('!!document.querySelector("#timetable [role=gridcell][tabindex=\\"0\\"]")', 'the slots of the grid');
  await page.evaluate('document.querySelector("#timetable [role=gridcell][tabindex=\\"0\\"]").focus()');
  await page.key('Enter');
  await page.key('Enter');
  await page.wait('!!document.querySelector("#gesture-save")', 'the dialog');
  await page.click('#timetable-gesture-section');
  await page.send('Input.insertText', { text: 'Mathematics 10-2' });
  await page.click('[role=option]', 'Mathematics 10-2');
  await page.click('#gesture-save');
  await page.wait('!document.querySelector("#gesture-save")', 'the dialog to close');
  await page.wait('!!document.querySelector("#gesture-clashes") || document.querySelectorAll("[id^=timetable-event-]").length > 0', 'the answer');
  assert.equal((await page.evaluate('!!document.querySelector("#gesture-clashes")')), false, 'the extra lesson has no clash');
  assert.equal((await lessonsOf()).filter((l) => l.section === 'Mathematics 10-2').length, before + 1, 'one more lesson of the section that day');
  assert.deepEqual(problems(page, expected), []);
});

const press = async (from, to) => {
  const mouse = (type, at, buttons) => page.send('Input.dispatchMouseEvent', { type, ...at, button: 'left', buttons, clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseMoved', ...from });
  await mouse('mousePressed', from, 1);
  await frames();
  await mouse('mouseMoved', to, 1);
  await frames();
  await mouse('mouseReleased', to, 0);
  await frames();
};

// Presses the empty quarter that starts so many minutes after midnight, in the room column of two lessons that give the scale.
const pressSlot = async ([first, second], minutes) => {
  const at = await page.evaluate(`(() => {
    const event = (id) => document.querySelector('#timetable-event-' + id);
    event(${first.id}).scrollIntoView({ block: 'start' });
    const a = event(${first.id}).getBoundingClientRect();
    const b = event(${second.id}).getBoundingClientRect();
    return { x: a.x + a.width / 2, y: a.top + (${minutes} + 7 - ${first.startsMin}) * (b.top - a.top) / ${second.startsMin - first.startsMin} };
  })()`);
  await press(at, { x: at.x, y: at.y + 1 });
};

// The focus comes back to the grid after the dialog has closed, and may scroll it: a press before that would land elsewhere.
const leaveDialog = async () => {
  await page.click('#gesture-cancel');
  await page.wait('!document.querySelector("#gesture-save") && document.activeElement?.id === "timetable"', 'the dialog to close and the focus back on the grid');
};

test('campus-f1-2 and f1-5: a pressed afternoon slot names the period the lesson gets, a refusal stays in the dialog inside the window, and a time between the periods cannot be saved', { timeout: 150000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  const day = '2026-12-15';
  const lessonsOf = async () => (await api(server.url, astrid, 'GET', `/api/timetable?from=${day}&to=${day}`)).body.lessons;
  const before = await lessonsOf();
  const above = before.filter((l) => l.room === 'B113' && l.section === 'English 11-1').sort((a, b) => a.startsMin - b.startsMin);
  assert.equal(above.length, 2, 'two lessons in B113 before noon');
  assert.ok(!before.some((l) => l.room === 'B113' && l.startsMin >= 720), 'B113 is empty in the afternoon');
  await page.setViewport(1280, 800);
  await signIn(page, server.url, people.astrid, `/timetable?date=${day}&building=B`);
  await page.wait(`!!document.querySelector("#timetable-event-${above[0].id}")`, 'the grid');

  await pressSlot(above, 750);
  await page.wait('!!document.querySelector("#gesture-slot")', 'the dialog');
  assert.match(await page.evaluate('document.querySelector("#gesture-slot").innerText'), /12:00–12:45, B113/);
  await page.click('#timetable-gesture-section');
  await page.send('Input.insertText', { text: 'Drama 9-1' });
  await page.click('[role=option]', 'Drama 9-1');
  await page.click('#gesture-save');
  await page.wait('!!document.querySelector("[role=dialog] #gesture-clashes")', 'the refusal in the dialog');
  const seen = await page.evaluate('(() => { const r = document.querySelector("#gesture-clashes").getBoundingClientRect(); return r.top >= 0 && r.bottom <= innerHeight; })()');
  assert.ok(seen, 'the refusal is inside the window');
  assert.equal((await lessonsOf()).length, before.length, 'no lesson was made');
  await leaveDialog();

  await pressSlot(above, 765);
  await page.wait('!!document.querySelector("#gesture-slot")', 'the dialog');
  assert.match(await page.evaluate('document.querySelector("#gesture-slot").innerText'), /12:45–13:30, B113/);
  await leaveDialog();

  await pressSlot(above, 690);
  await page.wait('!!document.querySelector("#gesture-unusable")', 'the reason the slot cannot be used');
  assert.ok(await page.evaluate('document.querySelector("#gesture-save").disabled'), 'Save is off');
  await leaveDialog();
  assert.deepEqual(problems(page, expected), []);
});

test('campus-f1-3: on a phone the week stands under the calendar over the full width', { timeout: 90000 }, async () => {
  await signIn(page, server.url, people.marte, '/timetable?view=week&date=2026-12-15');
  try {
    for (const width of [390, 600]) {
      await page.setViewport(width, 844);
      await page.wait(`(() => {
        const grid = document.querySelector('#timetable-week')?.getBoundingClientRect();
        const calendar = document.querySelector('#timetable-date')?.getBoundingClientRect();
        return !!grid && !!calendar && grid.width > innerWidth - 60 && grid.top >= calendar.bottom;
      })()`, `the week under the calendar at ${width} px`);
      assert.deepEqual(await checkPage(page), []);
    }
  } finally {
    await page.setViewport(1280, 800);
  }
  assert.deepEqual(problems(page, expected), []);
});
