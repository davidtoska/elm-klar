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

  // the register opens with the focus on the Status of row 1: the demo sequence needs no click
  await page.wait(`document.activeElement?.closest('[role=gridcell]') === ${cellOf(1, 1)}`, 'the focus on the first Status cell');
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
  if (!cover) {
    // after J1 the lessons left are those Jonas has his own class in: his class is cancelled first
    const day = async () => (await api(server.url, marte, 'GET', `/api/timetable?from=${today}&to=${today}`)).body.lessons;
    const refused = await api(server.url, marte, 'PATCH', `/api/lessons/${mine[0].id}`, { version: (await day()).find((l) => l.id === mine[0].id).version, substituteId: jonas.id });
    const busy = /has (.+) then/.exec(refused.body.current.clashes[0].message)[1];
    const own = (await day()).find((l) => l.period === mine[0].period && l.section === busy);
    const freed = await api(server.url, marte, 'PATCH', `/api/lessons/${own.id}`, { version: own.version, status: 'cancelled', cancelReason: 'Jonas covers another class' });
    assert.equal(freed.status, 200, JSON.stringify(freed.body));
    const current = (await day()).find((l) => l.id === mine[0].id);
    const patched = await api(server.url, marte, 'PATCH', `/api/lessons/${current.id}`, { version: current.version, substituteId: jonas.id });
    assert.equal(patched.status, 200, JSON.stringify(patched.body));
    cover = mine[0];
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

// S13 -------------------------------------------------------------------------------------------

const frames = () => page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
const absentOn = async (cookie) => (await api(server.url, cookie, 'GET', `/api/attendance/day?date=${today}`)).body.items.find((l) => l.absent > 0);

test('J2 absence notice: the office records one for Emma, the register already taken changes (1 mark) and its counters agree; deleting the notice gives the mark back', { timeout: 150000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const lesson = await absentOn(marte);
  assert.ok(lesson, 'Emma is absent in a register taken today');
  await signIn(page, server.url, people.marte, '/attendance/notices');
  await see(page, 'Absence notices');
  await page.click('#notice-new');
  await page.wait('!!document.querySelector("#notice-form")', 'the notice drawer');

  // the student by server search, the day, the reason
  await page.click('#notice-student');
  await page.paste('Haugen');
  await see(page, 'Emma Haugen');
  await page.click('[role=option]');
  await page.text('#notice-period-from', today);
  await page.text('#notice-period-to', today);
  await page.click('#notice-reason');
  await page.click('[role=option]', 'Illness');
  await see(page, '1 mark in a register already taken will change');
  await page.click('#notice-save');
  await see(page, '1 mark in a register already taken changed');

  const notices = (await api(server.url, marte, 'GET', '/api/absence-notices?q=Haugen')).body.items;
  const mine = notices.find((n) => n.student === 'Emma Haugen');
  assert.ok(mine, 'the notice is in the list');
  const register = (await api(server.url, marte, 'GET', `/api/lessons/${lesson.id}/register`)).body;
  const emma = register.rows.find((r) => r.name === 'Emma Haugen');
  assert.equal(emma.status, 'excused');
  assert.equal(emma.noticeId, mine.id);
  const counted = (await api(server.url, marte, 'GET', `/api/attendance/day?date=${today}`)).body.items.find((l) => l.id === lesson.id);
  const byRows = (status) => register.rows.filter((r) => r.status === status).length;
  assert.deepEqual([counted.absent, counted.excused], [byRows('absent'), byRows('excused')], 'the lesson counters agree with its marks');
  assert.equal(counted.excused, lesson.excused + 1);

  // deleting it gives the mark back
  await page.click(`#notice-delete-${mine.id}`);
  await page.click('[role=alertdialog] button, [role=dialog] button', 'Delete');
  await see(page, 'changed');
  const again = (await api(server.url, marte, 'GET', `/api/lessons/${lesson.id}/register`)).body.rows.find((r) => r.name === 'Emma Haugen');
  assert.equal(again.status, 'absent');
  assert.deepEqual(problems(page, expected), []);
});

test('the palette action "Record absence notice" opens the same drawer from any screen', { timeout: 90000 }, async () => {
  await signIn(page, server.url, people.marte, '/students');
  await see(page, 'Students');
  await page.key('k', ctrl);
  await page.paste('absence notice');
  await page.wait('!!document.querySelector("[role=option]")', 'the palette options');
  await page.click('[role=option]', 'Record absence notice');
  await page.wait('!!document.querySelector("#notice-form")', 'the notice drawer');
  await see(page, 'Record absence notice');
  assert.deepEqual(problems(page, expected), []);
});

test('the student Attendance tab: Yusuf Farah is over the limit in Physics, under it in English, and a missed period is not a whole day away', { timeout: 120000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const yusuf = (await api(server.url, marte, 'GET', '/api/students?q=S-20006')).body.items[0];
  await signIn(page, server.url, people.marte, `/students/${yusuf.id}`);
  await see(page, 'Student');
  await page.click('[role=tab]', 'Attendance');
  await see(page, 'Over the limit');
  assert.equal(await page.evaluate(`[...document.querySelectorAll('tr, [role=row]')].filter((r) => /Physics 11/.test(r.innerText) && /Over the limit/.test(r.innerText)).length`), 1);
  assert.equal(await page.evaluate(`[...document.querySelectorAll('tr, [role=row]')].filter((r) => /English 11/.test(r.innerText) && /Over the limit/.test(r.innerText)).length`), 0);
  // the week with his absent period
  const data = (await api(server.url, marte, 'GET', `/api/students/${yusuf.id}/attendance?week=2026-12-11`)).body;
  const missed = data.week.marks.find((m) => m.status === 'absent');
  assert.ok(missed, 'he missed a period in the week before');
  await page.click('#attendance-week-previous');
  await page.wait(`!!document.querySelector('[title="${missed.course}: absent"]')`, 'the missed period in the week table');
  assert.ok(await page.evaluate('document.body.innerText.includes("Part of the day")'), 'a part of the day, not the whole day');
  assert.ok(!(await page.evaluate('document.body.innerText.includes("Whole day")')), 'no day is marked whole');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, expected), []);
});

test('the students list: the chronic absence filter lists Yusuf Farah and the column shows the 30-day rate', { timeout: 90000 }, async () => {
  await signIn(page, server.url, people.marte, '/students');
  await see(page, 'Attendance 30 days');
  await page.click('#student-chronic');
  await see(page, 'S-20006');
  await page.wait('location.search.includes("chronic=true")', 'the filter in the address');
  const marte = await apiSignIn(server.url, people.marte);
  const chronic = (await api(server.url, marte, 'GET', '/api/students?chronic=true&pageSize=200')).body;
  assert.ok(chronic.items.some((s) => s.number === 'S-20006'));
  assert.ok(await page.evaluate('document.body.innerText.includes("Farah")'));
  assert.deepEqual(problems(page, expected), []);
});

test('a register older than 7 days is locked for the teacher, with the reason on the page', { timeout: 90000 }, async () => {
  const ingrid = await apiSignIn(server.url, people.ingrid);
  const old = (await api(server.url, ingrid, 'GET', '/api/attendance/day?date=2026-12-04')).body.items.find((l) => l.state === 'taken');
  assert.ok(old, 'Ingrid has a register from 4 December');
  await signIn(page, server.url, people.ingrid, `/attendance/lessons/${old.id}`);
  await see(page, 'locked after 7 days');
  assert.equal(await page.evaluate('document.querySelector("#register-save")?.disabled ?? true'), true);
  assert.deepEqual(problems(page, expected), []);
});

test('J12 absence log: the rows on screen equal the API total; "Mark excused" on the whole page shows the same count, and afterwards no absent row is left in the filter and the counters agree', { timeout: 150000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const filter = 'from=2026-12-01&to=2026-12-14&status=absent';
  const total = (await api(server.url, marte, 'GET', `/api/attendance/log?${filter}`)).body.total;
  assert.ok(total > 0 && total <= 25, `the small seed has ${total} absent marks in the range`);
  assert.equal((await api(server.url, marte, 'GET', '/api/attendance/log')).status, 422, 'a request without from answers 422');
  await signIn(page, server.url, people.marte, `/attendance/log?${filter}`);
  await see(page, 'Absence log');
  const rows = () => page.evaluate(`document.querySelectorAll('input[type=checkbox][aria-label^="Select S-"], input[type=checkbox][aria-label^="Select "]:not([aria-label*="all" i])').length`);
  await page.wait(`document.querySelectorAll('input[type=checkbox][aria-label^="Select "]').length > 1`, 'the rows');
  assert.equal((await rows()), total, 'one selectable row per absent mark');
  assert.deepEqual(await checkPage(page), []);

  // without a reason nothing is asked
  await page.evaluate(`document.querySelector('input[type=checkbox][aria-label*="all" i]').click()`);
  await page.click('#log-excuse');
  await see(page, 'Write a reason');
  assert.deepEqual(await page.evaluate('[document.activeElement?.id, document.activeElement?.getAttribute("aria-invalid"), !!document.querySelector(".klar-toast--success")]'), ['log-reason', 'true', false], 'the error stands on the field, which has the focus, and nothing is told as a success');
  await page.text('#log-reason', 'Office decision');
  await page.click('#log-excuse');
  await see(page, `Mark ${total} as excused?`);
  await page.click('[role=alertdialog] button, [role=dialog] button', 'Mark excused');
  await see(page, 'marked as excused');
  assert.equal((await api(server.url, marte, 'GET', `/api/attendance/log?${filter}`)).body.total, 0, 'no absent row is left in the filter');
  const excused = (await api(server.url, marte, 'GET', '/api/attendance/log?from=2026-12-01&to=2026-12-14&status=excused')).body.items;
  assert.ok(excused.length >= total && excused.some((r) => r.note === 'Office decision'));
  const day = (await api(server.url, marte, 'GET', `/api/attendance/day?date=${today}`)).body.items.find((l) => l.excused > 0);
  const register = (await api(server.url, marte, 'GET', `/api/lessons/${day.id}/register`)).body.rows;
  assert.equal(day.excused, register.filter((r) => r.status === 'excused').length, 'the lesson counters agree with its marks');
  assert.equal(day.absent, 0);
  assert.deepEqual(problems(page, expected), []);
});

test('the attendance report draws three charts and a table from one request', { timeout: 90000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  await signIn(page, server.url, people.marte, '/reports/attendance');
  await see(page, 'Attendance report');
  await see(page, 'Attendance by week');
  await see(page, 'Attendance by year level');
  await see(page, 'Year level');
  const report = (await api(server.url, marte, 'GET', '/api/reports/attendance?from=2026-10-19&to=2026-12-14')).body;
  assert.ok(report.weeks.length > 0);
  assert.equal(await page.evaluate('document.querySelector("#report-export").hasAttribute("download")'), true);
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, expected), []);
});

test('the start page shows the attendance rate and the unexplained absence of today, and the absence log filters by section', { timeout: 120000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  await signIn(page, server.url, people.marte, '/');
  await see(page, 'Attendance, last 30 days');
  await see(page, 'Unexplained absence today');
  const rate = (await api(server.url, marte, 'GET', '/api/dashboard/attendanceRate')).body.value;
  const unexplained = (await api(server.url, marte, 'GET', '/api/dashboard/unexplainedToday')).body.value;
  const text = (id) => page.evaluate(`document.querySelector('#${id}')?.innerText ?? ''`);
  await page.wait(`(document.querySelector('#tile-attendance-rate')?.innerText ?? '').includes('%')`, 'the rate tile shows a percentage');
  assert.ok((await text('tile-attendance-rate')).includes('%'), 'the rate is a percentage');
  assert.ok(rate > 0 && rate <= 10000);
  assert.ok((await text('tile-unexplained-today')).includes(String(unexplained)), 'the tile shows the API number');
  await page.click('#tile-unexplained-today');
  await see(page, 'Absence log');

  // the section filter: the address names a section, the select shows its name, the list is that section's marks
  const section = (await api(server.url, marte, 'GET', '/api/sections?q=Mathematics%2010-2')).body.items[0];
  const range = 'from=2026-11-16&to=2026-12-14';
  const all = (await api(server.url, marte, 'GET', `/api/attendance/log?${range}`)).body.total;
  const one = (await api(server.url, marte, 'GET', `/api/attendance/log?${range}&section=${section.id}`)).body.total;
  assert.ok(one > 0 && one < all, `the section holds ${one} of ${all} marks`);
  await signIn(page, server.url, people.marte, `/attendance/log?${range}&section=${section.id}`);
  await see(page, 'Absence log');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(section.name)})`, 'the section name in the filter');
  await page.wait(`document.body.innerText.includes('${one} ') || document.body.innerText.includes('${one}\\n')`, 'the count of the section');
  await page.click('#log-clear');
  await page.wait('!location.search.includes("section=")', 'the section leaves the address');
  assert.deepEqual(problems(page, expected), []);
});

test('gradebooks: the list has Mathematics 10-2, the setup shows the weight sum and saves, the student tab shows the running mark', { timeout: 120000 }, async () => {
  const ingrid = await apiSignIn(server.url, people.ingrid);
  const row = (await api(server.url, ingrid, 'GET', '/api/gradebooks')).body.items.find((r) => r.name === 'Mathematics 10-2');
  assert.ok(row && row.categories === 3, 'Mathematics 10-2 has three categories');
  await signIn(page, server.url, people.ingrid, '/gradebook');
  await see(page, 'Mathematics 10-2');
  await see(page, 'Open');
  await page.click(`a[href="/gradebook/${row.id}"]`);
  await see(page, 'Scores: Mathematics 10-2');
  await page.click('#gradebook-setup');
  await see(page, 'Sum of weights');
  await page.wait(`document.body.innerText.includes('100 %')`, 'the weight sum of 100');
  const before = (await api(server.url, ingrid, 'GET', `/api/sections/${row.id}/gradebook`)).body;
  await page.click('#setup-save');
  await see(page, 'Setup saved');
  const after = (await api(server.url, ingrid, 'GET', `/api/sections/${row.id}/gradebook`)).body;
  assert.equal(after.categories.length, before.categories.length);
  assert.equal(after.categories[0].version, before.categories[0].version + 1, 'the save wrote the categories');
  const first = after.students[0];
  await signIn(page, server.url, people.ingrid, `/students/${first.studentId}`);
  await page.click('[role=tab]', 'Grades');
  await see(page, 'Running percent');
  await see(page, 'Mathematics 10-2');
  assert.deepEqual(problems(page, expected), []);
});

// ---- J3 the gradebook grid (S16)

const gridCell = (row, column) => `document.querySelectorAll('#gradebook-grid [role=row]')[${row}].querySelectorAll('[role=gridcell]')[${column}]`;
const columnOfHeader = (title) => page.evaluate(`[...document.querySelectorAll('#gradebook-grid [role=columnheader]')].findIndex((h) => h.innerText.includes(${JSON.stringify(title)}))`);

const clickGradeCell = async (row, column) => {
  const spot = await page.evaluate(`(() => { ${gridCell(row, column)}.scrollIntoView({ block: 'center', inline: 'center' }); const r = ${gridCell(row, column)}.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...spot, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...spot, button: 'left', clickCount: 1 });
  await page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
};

test('J3 gradebook: type three scores, paste five whole numbers into Test 4, 8 unsaved, Save; Average and Mark equal the API; a score over the maximum disables Save', { timeout: 150000 }, async () => {
  const ingrid = await apiSignIn(server.url, people.ingrid);
  const row = (await api(server.url, ingrid, 'GET', '/api/gradebooks')).body.items.find((r) => r.name === 'Mathematics 10-2');
  await signIn(page, server.url, people.ingrid, `/gradebook/${row.id}`);
  await see(page, 'Scores: Mathematics 10-2');
  await page.wait('document.querySelectorAll("#gradebook-grid [role=gridcell]").length > 20', 'the grid rows');
  assert.equal(await page.evaluate('document.querySelector("#gradebook-save").disabled'), true, 'Save is disabled with nothing typed');
  const test3 = await columnOfHeader('Test 3');
  const test4 = await columnOfHeader('Test 4');
  assert.ok(test3 > 0 && test4 > 0, 'columns for Test 3 and Test 4');

  // three typed scores in Test 3, rows 1 to 3
  await clickGradeCell(1, test3);
  for (const digit of ['1', '2', '3']) {
    await typeKey(digit);
    await page.key('Enter');
  }
  await page.wait(`document.querySelector('#gradebook-status').innerText.includes('3 unsaved cells')`, 'three unsaved cells');

  // the paste of five whole numbers into Test 4 from its first cell
  await clickGradeCell(1, test4);
  await page.evaluate(`(() => { const t = document.activeElement; t.value = '12\\n14\\n16\\n18\\n20'; t.dispatchEvent(new InputEvent('input', { inputType: 'insertFromPaste', bubbles: true })); })()`);
  await see(page, 'Pasted 5 cells');
  await page.wait(`document.querySelector('#gradebook-status').innerText.includes('8 unsaved cells')`, 'eight unsaved cells');
  assert.ok((await page.evaluate(`document.querySelector('#gradebook-status').innerText`)).includes('Class average after save'), 'the status line carries the class preview');

  // a score over the maximum: the grid's own problem, Save disabled
  await clickGradeCell(6, test4);
  await typeKey('9');
  await typeKey('9');
  await typeKey('9');
  await page.key('Enter');
  await page.wait('document.querySelector("#gradebook-save").disabled === true', 'Save disabled for 999');
  await page.key('z', ctrl);
  await page.wait('document.querySelector("#gradebook-save").disabled === false', 'Save enabled after undo');

  await page.key('s', ctrl);
  await see(page, 'Scores saved');
  await page.wait(`document.querySelector('#gradebook-status').innerText.includes('No unsaved cells')`, 'nothing unsaved after the save');
  const gb = (await api(server.url, ingrid, 'GET', `/api/sections/${row.id}/gradebook`)).body;
  const test4id = gb.assessments.find((a) => a.title === 'Test 4').id;
  const scored = gb.students.filter((s) => s.scores.some((c) => c.assessmentId === test4id && c.pointsX10 !== null));
  assert.equal(scored.length, 5, 'five Test 4 scores on the server');
  assert.equal(scored[0].scores.find((c) => c.assessmentId === test4id).pointsX10, 120);

  // Average and Mark on screen equal the server's values for every row
  const average = await columnOfHeader('Average');
  const mark = await columnOfHeader('Mark');
  const shown = await page.evaluate(`[...document.querySelectorAll('#gradebook-grid [role=row]')].slice(1).map((r) => { const c = r.querySelectorAll('[role=gridcell]'); return [c[${average}].innerText.trim(), c[${mark}].innerText.trim()]; })`);
  assert.equal(shown.length, gb.students.length);
  gb.students.forEach((s, i) => {
    const percent = s.percentBp === null ? '' : `${(s.shownTenths / 10).toFixed(1)} %`;
    assert.deepEqual(shown[i], [percent, s.mark], `row ${i}: ${s.firstName} ${s.lastName}`);
  });
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, expected), []);
});

test('campus-1-3 "All present" keeps the noticed student excused also after the register is stored and opened again', { timeout: 150000 }, async () => {
  const ingrid = await apiSignIn(server.url, people.ingrid);
  const lessons = (await api(server.url, ingrid, 'GET', `/api/attendance/day?date=${today}`)).body.items.filter((l) => l.state === 'taken' || l.state === 'missing');
  let lesson, noticed;
  for (const l of lessons) {
    const register = (await api(server.url, ingrid, 'GET', `/api/lessons/${l.id}/register`)).body;
    const row = register.rows.find((r) => r.noticeId);
    if (row) { lesson = l; noticed = row; break; }
  }
  assert.ok(lesson, 'a register with a noticed student');
  await signIn(page, server.url, people.ingrid, `/attendance/lessons/${lesson.id}`);
  const save = async () => {
    await page.click('#register-all-present');
    await page.wait('!document.querySelector("#register-save").disabled', 'something to save').catch(() => {});
    if (!(await page.evaluate('document.querySelector("#register-save").disabled'))) {
      await page.click('#register-save');
      await see(page, 'Register saved');
    }
  };
  await page.wait('!!document.querySelector("#register-all-present")', 'the register');
  await save();
  await page.send('Page.reload');
  await page.wait('!!document.querySelector("#register-all-present")', 'the stored register');
  await page.click('#register-all-present');
  await frames();
  const text = await page.evaluate(`[...document.querySelectorAll('#register-grid [role=row]')].find((r) => r.innerText.includes(${JSON.stringify(noticed.name)})).innerText`);
  assert.doesNotMatch(text, /Present/, 'the noticed row on the page: ' + text);
  const stored = (await api(server.url, ingrid, 'GET', `/api/lessons/${lesson.id}/register`)).body.rows.find((r) => r.studentId === noticed.studentId);
  assert.equal(stored.status, 'excused');
  assert.equal(stored.note, noticed.note);
  assert.deepEqual(problems(page, expected), []);
});

test('campus-1-1 two teachers save one register: the later one sees both versions, chooses, and both marks are stored', { timeout: 180000 }, async () => {
  const ingrid = await apiSignIn(server.url, people.ingrid);
  const jonas = await apiSignIn(server.url, people.jonas);
  const mine = (await api(server.url, jonas, 'GET', `/api/attendance/day?date=${today}`)).body.items;
  const shared = (await api(server.url, ingrid, 'GET', `/api/attendance/day?date=${today}`)).body.items.filter((l) => mine.some((m) => m.id === l.id));
  let lesson;
  for (const day of [today, '2026-12-11', '2026-12-10', '2026-12-09', '2026-12-08', '2026-12-07']) {
    const his = (await api(server.url, jonas, 'GET', `/api/attendance/day?date=${day}`)).body.items.filter((l) => l.section === 'Science 9-2' && (l.state === 'taken' || l.state === 'missing'));
    if (his.length) { lesson = his[0]; break; }
  }
  lesson ??= shared[0];
  assert.ok(lesson, 'a register of Science 9-2, which Ingrid and Jonas teach together');
  const before = (await api(server.url, ingrid, 'GET', `/api/lessons/${lesson.id}/register`)).body;
  const free = before.rows.map((r, i) => ({ ...r, i })).filter((r) => !r.noticeId);
  const [one, two] = free;

  await signIn(page, server.url, people.jonas, `/attendance/lessons/${lesson.id}`);
  await page.wait('!!document.querySelector("#register-grid [role=gridcell]")', 'the register');
  const spot = await page.evaluate(`(() => { const c = ${cellOf(one.i + 1, 1)}; c.scrollIntoView({ block: 'center' }); const r = c.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...spot, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...spot, button: 'left', clickCount: 1 });
  await frames();
  await typeKey('A');
  await page.key('Enter');

  // Ingrid saves first: the first student late with a note (they disagree), the second one absent (only she has said so)
  const marks = before.rows.map((r) => ({ studentId: r.studentId, status: r.status, minutesLate: r.minutesLate ?? null, note: r.note ?? '' }));
  Object.assign(marks.find((m) => m.studentId === one.studentId), { status: 'late', minutesLate: 7 });
  Object.assign(marks.find((m) => m.studentId === two.studentId), { status: 'absent' });
  const hers = await api(server.url, ingrid, 'PUT', `/api/lessons/${lesson.id}/register`, { version: before.lesson.version, marks });
  assert.equal(hers.status, 200, JSON.stringify(hers.body));

  await page.click('#register-save');
  await page.wait('!!document.querySelector("#register-conflict-alert")', 'the conflict');
  const shown = await page.evaluate('document.querySelector("main").innerText');
  assert.match(shown, /Late, 7 min/, 'her version');
  assert.match(shown, /Absent/, 'his version');
  await page.evaluate(`[...document.querySelectorAll('label')].filter((l) => l.innerText.includes('Yours')).slice(0, 1).forEach((l) => l.setAttribute('data-yours', ''))`);
  await page.click('[data-yours]');
  await page.click('button', 'Apply resolved values');
  await see(page, 'Register saved');
  const after = (await api(server.url, ingrid, 'GET', `/api/lessons/${lesson.id}/register`)).body.rows;
  assert.equal(after.find((r) => r.studentId === one.studentId).status, 'absent', 'his mark, chosen');
  assert.equal(after.find((r) => r.studentId === two.studentId).status, 'absent', 'her mark, kept');
  assert.equal(await page.evaluate('!!document.querySelector("#register-conflict-alert")'), false);
  assert.deepEqual(problems(page, expected), []);
});
