// Campus browser cases for registers (S12): J1 the register by keyboard, J13 a substitute's register.
// One server and one browser for the file, the small seed and the stopped clock (Monday 14 Dec 10:20).
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, signIn, problems, checkPage, englishBrowser } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp({ args: ['--clock-stopped'] });
  page = await browser({ waitMs: 20000 });
  await englishBrowser(page);
});

after(async () => {
  await page?.close();
  await server?.close();
});

const expected = /status of 40[139]|status of 422|Failed to load resource/;
const ctrl = process.platform === 'darwin' ? 4 : 2;
const today = '2026-12-14';

// A printable key as the grid reads it: a key event that carries its text.
const typeKey = async (character) => {
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: character, text: character, unmodifiedText: character, windowsVirtualKeyCode: character.toUpperCase().charCodeAt(0) });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: character, windowsVirtualKeyCode: character.toUpperCase().charCodeAt(0) });
  await page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
};

const cellOf = (row, column) => `document.querySelectorAll('#register-grid [role=row]')[${row}].querySelectorAll('[role=gridcell]')[${column}]`;

// A real mouse press in the middle of a cell, as a person would.
const clickCell = async (row, column) => {
  const spot = await page.evaluate(`(() => { const r = ${cellOf(row, column)}.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...spot, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...spot, button: 'left', clickCount: 1 });
  await page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
};

const dueLesson = async (cookie) => {
  const day = (await api(server.url, cookie, 'GET', `/api/attendance/day?date=${today}`)).body;
  return day.items.filter((l) => l.section === 'Mathematics 10-2' && l.state === 'missing');
};

test('J1 register by keyboard: from My day, A Enter ArrowDown L Tab 10 Enter, Ctrl+S; the API holds one absent, one late with 10 minutes, the noticed student excused, the rest present', { timeout: 150000 }, async () => {
  const ingridCookie = await apiSignIn(server.url, people.ingrid);
  const due = (await dueLesson(ingridCookie))[0];
  assert.ok(due, 'Mathematics 10-2 has a register due');
  await signIn(page, server.url, people.ingrid, '/');
  await see(page, 'Register not taken');
  await page.click(`a[href="/attendance/lessons/${due.id}"]`);
  await page.wait('!!document.querySelector("#register-grid [role=gridcell]")', 'the register grid');
  await see(page, 'Not taken yet');
  const before = (await api(server.url, ingridCookie, 'GET', `/api/lessons/${due.id}/register`)).body;
  assert.ok(before.rows.length >= 4, 'a register of at least four students');
  const noticed = before.rows.findIndex((r) => r.noticeId);
  assert.ok(noticed > 2, 'the noticed student is not among the first three');
  assert.equal(await page.evaluate('document.querySelector("#register-save").disabled'), false, 'Save is enabled on an untaken register');

  // the Status cell of row 1, then the demo sequence
  await clickCell(1, 1);
  await typeKey('A');
  await page.key('Enter');
  await page.key('ArrowDown');
  await typeKey('L');
  await page.key('Tab');
  await typeKey('1');
  await typeKey('0');
  await page.key('Enter');
  await page.key('s', ctrl);
  await see(page, 'Register saved');
  await page.wait('!!document.querySelector("#register-grid")', 'the grid after the save');

  const after = (await api(server.url, ingridCookie, 'GET', `/api/lessons/${due.id}/register`)).body;
  assert.equal(after.lesson.registerStatus, 'taken');
  assert.equal(after.rows[0].status, 'absent');
  assert.equal(after.rows[2].status, 'late');
  assert.equal(after.rows[2].minutesLate, 10);
  assert.equal(after.rows[noticed].status, 'excused');
  after.rows.forEach((r, i) => { if (![0, 2, noticed].includes(i)) assert.equal(r.status, 'present', `row ${i}`); });
  const list = (await api(server.url, ingridCookie, 'GET', `/api/attendance/day?date=${today}`)).body.items.find((l) => l.id === due.id);
  assert.equal(list.state, 'taken');
  assert.deepEqual([list.absent, list.late, list.excused], [1, 1, 1]);
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, expected), []);
});

test('J13 substitute: Jonas, set as substitute through the API, sees the lesson under My day, saves its register, and does not see another of Ingrid\'s lessons', { timeout: 150000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const ingridCookie = await apiSignIn(server.url, people.ingrid);
  const mine = (await api(server.url, ingridCookie, 'GET', `/api/attendance/day?date=${today}`)).body.items.filter((l) => l.state === 'missing');
  const staff = (await api(server.url, marte, 'GET', '/api/staff?pageSize=50')).body.items;
  const jonas = staff.find((s) => s.lastName === 'Berg' && s.firstName === 'Jonas');
  assert.ok(jonas, 'Jonas Berg is staff');
  let cover;
  for (const lesson of mine) {
    const current = (await api(server.url, marte, 'GET', `/api/timetable?from=${today}&to=${today}`)).body.lessons.find((l) => l.id === lesson.id);
    const patched = await api(server.url, marte, 'PATCH', `/api/lessons/${lesson.id}`, { version: current.version, substituteId: jonas.id });
    if (patched.status === 200) { cover = lesson; break; }
  }
  assert.ok(cover, 'one of Ingrid\'s lessons can be covered by Jonas');
  const others = mine.filter((l) => l.id !== cover.id && l.section !== cover.section && !l.section.startsWith('Science'));
  await signIn(page, server.url, people.jonas, '/');
  await see(page, 'My day');
  await page.wait(`!!document.querySelector('a[href="/attendance/lessons/${cover.id}"]')`, 'the covered lesson on My day');
  for (const l of others) assert.ok(!(await page.evaluate(`!!document.querySelector('a[href="/attendance/lessons/${l.id}"]')`)), `${l.section} is not on Jonas's day`);
  await page.click(`a[href="/attendance/lessons/${cover.id}"]`);
  await page.wait('!!document.querySelector("#register-all-present")', 'the register of the covered lesson');
  await page.click('#register-all-present');
  await page.click('#register-save');
  await see(page, 'Register saved');
  const jonasCookie = await apiSignIn(server.url, people.jonas);
  const saved = (await api(server.url, jonasCookie, 'GET', `/api/lessons/${cover.id}/register`)).body;
  assert.equal(saved.lesson.registerStatus, 'taken');
  assert.equal((await api(server.url, jonasCookie, 'GET', `/api/lessons/${others[0]?.id ?? 0}/register`)).status, others.length ? 403 : 404);
  assert.deepEqual(problems(page, expected), []);
});

test('a series change keeps a lesson whose register is taken (after J1, which takes the register of Mathematics 10-2 today)', { timeout: 150000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const lessons = (await api(server.url, marte, 'GET', `/api/timetable?from=${today}&to=${today}`)).body.lessons;
  const taken = lessons.find((l) => l.section === 'Mathematics 10-2' && l.registerStatus === 'taken');
  assert.ok(taken?.meetingId, 'the lesson with a register belongs to a meeting');
  const rooms = (await api(server.url, marte, 'GET', '/api/rooms')).body;
  const b205 = (rooms.items ?? rooms).find((r) => r.code === 'B205');
  const moved = await api(server.url, marte, 'PATCH', `/api/meetings/${taken.meetingId}`, { version: taken.meetingVersion, effectiveFrom: today, roomId: b205.id });
  assert.equal(moved.status, 200, JSON.stringify(moved.body));
  const kept = (moved.body.kept ?? moved.body.series?.kept ?? []).find((k) => k.date === today);
  assert.ok(kept, `the lesson with a register is named in kept: ${JSON.stringify(moved.body)}`);
  assert.match(kept.reason, /register taken/);
  const after = (await api(server.url, marte, 'GET', `/api/timetable?from=${today}&to=${today}`)).body.lessons.find((l) => l.id === taken.id);
  assert.equal(after.room, taken.room, 'the lesson with a register stays where it was');
  assert.equal(after.registerStatus, 'taken');
});
