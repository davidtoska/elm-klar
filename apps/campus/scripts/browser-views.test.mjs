// The views of Campus: the timetable by day and week with the clash report (S8, S9), and the guardian portal (S20).
// Split from browser.test.mjs, with the same small seed and the clock Monday 14 December 2026 10:20.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, signOut, checkPage, problems, englishBrowser } from './server.mjs';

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

// What a 401 on the first session check, or a refused sign-in or route, writes to the console.
const expectedRefusals = /status of 40[13]|Failed to load resource/;

const settled = (p, where) => p.wait('!document.querySelector("[aria-busy=true]")', `${where} to finish loading`);

const adminApi = async () => apiSignIn(server.url, people.astrid);
async function firstStudentOf(cookie, query = '') {
  const list = await api(server.url, cookie, 'GET', `/api/students?pageSize=5&sort=name${query}`);
  assert.equal(list.status, 200);
  return list.body.items[0];
}

// An earlier case may leave Norwegian or dark in the browser's storage, and a person with no stored
// preferences takes the browser's: these cases read English. The storage is cleared only while no
// session is alive in the page: a signed-in page writes the preferences it starts with back into the
// storage when its session check answers, which could land after a clear made on a live session.
const freshSignIn = async (path) => {
  await goto(page, server.url + '/');
  await signOut(page);
  await goto(page, server.url + '/');
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form before the storage is cleared');
  await page.evaluate('localStorage.clear()');
  await signIn(page, server.url, people.astrid, path);
};

test('timetable: the day view of building B has Mathematics 10-2 in B204 at 10:00 and the now line is in period 3', { timeout: 120000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  const lessons = (await api(server.url, astrid, 'GET', '/api/timetable?from=2026-12-14&to=2026-12-14&building=B')).body.lessons;
  const maths = lessons.find((l) => l.section === 'Mathematics 10-2' && l.startsMin === 600);
  assert.equal(maths.room, 'B204');
  await signIn(page, server.url, people.marte, '/timetable?date=2026-12-14&building=B');
  await page.wait('!!document.querySelector("h1")', 'the timetable');
  await see(page, 'Monday 14 December');
  const id = `#timetable-event-${maths.id}`;
  await page.wait(`!!document.querySelector(${JSON.stringify(id)})`, 'the lesson in the grid');
  const name = await page.evaluate(`document.querySelector(${JSON.stringify(id)}).getAttribute('aria-label')`);
  for (const part of ['Mathematics 10-2', '10:00 to 10:45', 'B204', 'Ingrid Solberg']) assert.ok(name.includes(part), `${part} in "${name}"`);
  // the now line is the server's clock (10:20), inside period 3, whatever the machine says
  const gridLines = await page.evaluate(`document.querySelector('#timetable').innerText.split('\\n')`);
  assert.ok(gridLines.includes('10:20'), 'the grid draws the time now, 10:20, from the server clock');
  // opening the lesson shows its drawer, read only
  await page.click(id);
  await page.wait('!!document.querySelector("[role=dialog]")', 'the lesson drawer');
  await see(page, 'Ingrid Solberg');
  await see(page, 'Not taken');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('timetable: a day without school says so and the calendar marks it; the address carries the day', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.marte, '/timetable?date=2026-12-24&building=B');
  await page.wait('!!document.querySelector("h1")', 'the timetable');
  await see(page, 'No school');
  await see(page, 'Christmas holiday');
  await page.click('#timetable-next');
  await page.wait('location.search.includes("date=2026-12-25")', 'the next school day in the address');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// S9: the week views, the clash report, the keys and the 390 px layout.
const weekEvents = () => page.evaluate(`Array.from(document.querySelectorAll('[id^="timetable-week-event-"]')).map(e => e.id)`);

test('timetable week: Ingrid Solberg sees her lessons of the clock week, read only, and the drawer offers no change', { timeout: 120000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  const teachers = (await api(server.url, astrid, 'GET', '/api/timetable/teachers')).body;
  const ingrid = teachers.find((t) => t.name === 'Ingrid Solberg');
  const week = (await api(server.url, astrid, 'GET', `/api/timetable?from=2026-12-14&to=2026-12-18&teacher=${ingrid.id}`)).body.lessons;
  assert.ok(week.length >= 8, 'Ingrid has lessons in the week');
  await signIn(page, server.url, people.ingrid, `/timetable?view=week&kind=teacher&who=${ingrid.id}&date=2026-12-14`);
  await page.wait('!!document.querySelector("h1")', 'the timetable');
  await page.wait(`document.querySelectorAll('[id^="timetable-week-event-"]').length === ${week.length}`, `${week.length} lessons drawn in the week`);
  await see(page, 'Ingrid Solberg');
  // with no address the teacher's own week opens
  await goto(page, server.url + '/timetable?view=week&date=2026-12-14');
  await page.wait(`document.querySelectorAll('[id^="timetable-week-event-"]').length === ${week.length}`, 'her own week by default');
  const first = (await weekEvents())[0];
  await page.click('#' + first);
  await page.wait('!!document.querySelector("[role=dialog]")', 'the lesson drawer');
  const buttons = await page.evaluate(`Array.from(document.querySelectorAll('[role=dialog] button')).map(b => b.innerText.trim())`);
  for (const word of ['Move', 'Substitute', 'Cancel', 'Change room']) assert.ok(!buttons.some((b) => b.includes(word)), `no "${word}" in ${JSON.stringify(buttons)}`);
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('timetable week: the group view of 10B shows only its sections with the caption; the week moves with the address', { timeout: 120000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  const groups = (await api(server.url, astrid, 'GET', '/api/groups')).body;
  const g = groups.find((x) => x.name === '10B');
  const lessons = (await api(server.url, astrid, 'GET', `/api/timetable?from=2026-12-14&to=2026-12-18&group=${g.id}`)).body.lessons;
  assert.ok(lessons.length > 0);
  await signIn(page, server.url, people.marte, `/timetable?view=week&kind=group&who=${g.id}&date=2026-12-14`);
  await see(page, 'Core lessons of 10B; electives differ per student');
  await page.wait(`document.querySelectorAll('[id^="timetable-week-event-"]').length === ${lessons.length}`, `${lessons.length} core lessons of 10B`);
  await page.click('#timetable-next');
  await page.wait('location.search.includes("date=2026-12-21")', 'the next week in the address');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('timetable keys: t goes to today, ] and [ step a day and, in the week view, a week', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.marte, '/timetable?date=2026-12-16&building=B');
  await page.wait('!!document.querySelector("#timetable-event-1") || !!document.querySelector("#timetable")', 'the grid');
  await page.evaluate('document.getElementById("app-shell") && document.getElementById("app-shell").focus()');
  await page.key(']');
  await page.wait('location.search.includes("date=2026-12-17")', 'the next day');
  await page.key('[');
  await page.wait('location.search.includes("date=2026-12-16")', 'the day before');
  await page.key('t');
  await page.wait('location.search.includes("date=2026-12-14")', 'today');
  await goto(page, server.url + '/timetable?view=week&date=2026-12-14');
  await page.wait('!!document.querySelector("#timetable-week")', 'the week grid');
  await page.evaluate('document.getElementById("app-shell") && document.getElementById("app-shell").focus()');
  await page.key(']');
  await page.wait('location.search.includes("date=2026-12-21")', 'the next week');
});

test('clash report: three clashes and three over-loaded teachers, each clash with its link', { timeout: 120000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const report = (await api(server.url, marte, 'GET', '/api/timetable/clashes')).body;
  assert.equal(report.clashes.length, 3);
  assert.equal(report.overloaded, 3);
  await signIn(page, server.url, people.marte, '/timetable/clashes');
  await page.wait('!!document.querySelector("h1")', 'the clash report');
  for (const c of report.clashes) await see(page, c.message);
  const links = await page.evaluate(`Array.from(document.querySelectorAll('#clash-table a')).map(a => a.getAttribute('href'))`);
  assert.equal(links.length, 3);
  assert.ok(links.every((h) => h.startsWith('/timetable') || h.startsWith('/sections')), JSON.stringify(links));
  await page.evaluate(`Array.from(document.querySelectorAll('[role=tab]')).find(t => t.innerText.includes('Teacher load')).click()`);
  await page.wait(`Array.from(document.querySelectorAll('[role=tabpanel]')).some(p => p.innerText.split('Over the limit').length - 1 === 3)`, 'three over-loaded teachers');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=tab]')).find(t => t.innerText.includes('Unscheduled')).click()`);
  await see(page, report.unscheduled[0].name);
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('staff, student and rooms: the week of the teacher and of the student, and lessons this week on a room', { timeout: 120000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  const teachers = (await api(server.url, astrid, 'GET', '/api/timetable/teachers')).body;
  const ingrid = teachers.find((t) => t.name === 'Ingrid Solberg');
  await signIn(page, server.url, people.marte, `/staff/${ingrid.id}`);
  await page.wait('!!document.querySelector("[id^=staff-week-event-]")', 'the week on the staff page');
  const student = await firstStudentOf(astrid, '&q=Farah');
  await goto(page, server.url + `/students/${student.id}`);
  await page.wait('!!document.querySelector("[id^=student-week-event-]")', 'the week on the student overview');
  await goto(page, server.url + '/rooms');
  await see(page, 'Lessons this week');
  const rooms = (await api(server.url, astrid, 'GET', '/api/rooms')).body;
  assert.ok(rooms.some((r) => r.lessonsWeek > 0));
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('timetable at 390 px: one day, the lessons as a list, and no sideways scroll, in both views', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.marte, '/timetable?date=2026-12-14&building=B');
  await page.wait('!!document.querySelector("#timetable")', 'the grid');
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: false });
  try {
    await page.wait('!!document.querySelector("#timetable-list")', 'the list of the day');
    await see(page, 'Mathematics 10-2');
    const wide = () => page.evaluate('document.documentElement.scrollWidth > window.innerWidth + 1');
    assert.equal(await wide(), false, 'the day view scrolls sideways');
    await goto(page, server.url + '/timetable?view=week&date=2026-12-14');
    await page.wait('!!document.querySelector("[id^=timetable-week-event-]")', 'the week');
    assert.equal(await wide(), false, 'the week view scrolls sideways');
    await goto(page, server.url + '/timetable/clashes');
    await page.wait('!!document.querySelector("#clash-table")', 'the clash report');
    assert.equal(await wide(), false, 'the clash report scrolls sideways');
  } finally {
    await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
  }
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// S20: the guardian portal.
const kariApi = () => apiSignIn(server.url, people.kari);
const emmaOf = async () => (await api(server.url, await adminApi(), 'GET', '/api/students?q=Haugen')).body.items.find((s) => s.firstName === 'Emma' && s.lastName === 'Haugen');

test('J11 guardian: Kari sees two children, the child page has its four tabs, another child is Not found, and the report for tomorrow excuses the register', { timeout: 180000 }, async () => {
  const emma = await emmaOf();
  const omarKid = (await api(server.url, await apiSignIn(server.url, people.omar), 'GET', '/api/portal/children')).body.items[0];
  await signIn(page, server.url, people.kari);
  await see(page, 'Your children');
  await see(page, 'Emma');
  await see(page, 'Magnus');
  await see(page, 'Absence this term');
  await settled(page, '/portal');
  assert.deepEqual(await checkPage(page), []);

  // the child page and its tabs
  await page.click(`#portal-open-${emma.id}`);
  await see(page, 'Emma Haugen');
  await page.wait('!!document.querySelector("[role=tab]")', 'the tabs');
  await settled(page, 'the child page');
  assert.deepEqual(await checkPage(page), []);
  await page.click('[role=tab]', 'Grades');
  await see(page, 'Final mark');
  await page.click('[role=tab]', 'Attendance');
  await see(page, 'The week');
  await page.click('[role=tab]', 'Report cards');
  await see(page, 'Open and print');

  // the published card prints with the marks of the API, from the guardian's own route
  const cards = (await api(server.url, await kariApi(), 'GET', `/api/portal/children/${emma.id}/report-cards`)).body.items;
  assert.ok(cards.length >= 1, 'a published card for Emma');
  const card = (await api(server.url, await kariApi(), 'GET', `/api/portal/report-cards/${cards[0].id}`)).body;
  assert.equal(card.status, 'published');
  await page.click(`#portal-card-${cards[0].id}`);
  await page.wait('!!document.querySelector("#print-lines")', 'the printed card');
  const rows = await page.evaluate('[...document.querySelectorAll("#print-lines tbody tr")].map((r) => [...r.querySelectorAll("td")].map((c) => c.innerText.trim()))');
  assert.deepEqual(rows.map((r) => [r[0], r[3]]), card.lines.map((l) => [l.courseTitle, l.mark]));

  // another child's address, a staff address, a staff write
  await goto(page, server.url + `/portal/children/${omarKid.id}`);
  await see(page, 'Page not found');
  await goto(page, server.url + '/students');
  await see(page, 'No access');
  const kari = await kariApi();
  assert.equal((await api(server.url, kari, 'GET', `/api/portal/children/${omarKid.id}/grades`)).status, 404);
  assert.equal((await api(server.url, kari, 'PUT', '/api/students/1', { version: 1 })).status, 403);

  // the report for tomorrow
  await goto(page, server.url + '/portal/absence');
  await page.wait('!!document.querySelector("#portal-absence-form")', 'the absence form');
  await settled(page, 'the absence page');
  assert.deepEqual(await checkPage(page), []);
  await page.click('#portal-absence-child');
  await page.click('[role=option]', 'Emma Haugen');
  await page.text('#portal-absence-period-from', '2026-12-15');
  await page.text('#portal-absence-period-to', '2026-12-15');
  await page.click('#portal-absence-reason');
  await page.click('[role=option]', 'Illness');
  await page.click('#portal-absence-save');
  await see(page, 'The school has your report');
  const admin = await adminApi();
  const notice = (await api(server.url, admin, 'GET', '/api/absence-notices?q=Haugen')).body.items.find((n) => n.source === 'guardian');
  assert.ok(notice, 'a notice with source guardian');
  assert.deepEqual([notice.student, notice.from, notice.to, notice.reason, notice.reportedBy], ['Emma Haugen', '2026-12-15', '2026-12-15', 'illness', 'Kari Haugen']);
  const lessons = (await api(server.url, admin, 'GET', `/api/timetable?from=2026-12-15&to=2026-12-15&student=${emma.id}`)).body.lessons;
  assert.ok(lessons.length > 0, 'Emma has lessons tomorrow');
  const register = (await api(server.url, admin, 'GET', `/api/lessons/${lessons[0].id}/register`)).body;
  assert.equal(register.rows.find((r) => r.name === 'Emma Haugen').status, 'excused');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('switch demo user: the user menu changes the session without typing, and a staff address goes to the home page of a guardian', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.astrid, '/students');
  await see(page, 'Students');
  await page.click('button[aria-label="User menu"]');
  await page.click('[role=menuitem]', 'Switch demo user');
  await page.click('[role=menuitemradio]', 'Kari Haugen (Guardian)');
  await page.wait('location.pathname === "/portal"', 'the portal after the switch');
  await see(page, 'Your children');
  await see(page, 'Kari Haugen');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('the portal in Norwegian: Omar Farah starts in the language on record for him', { timeout: 90000 }, async () => {
  await signIn(page, server.url, people.omar);
  await see(page, 'Barna dine');
  await see(page, 'Fravær denne terminen');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('portal at 390 px: the home, the child page and Report absence do not scroll sideways', { timeout: 120000 }, async () => {
  const emma = await emmaOf();
  await signIn(page, server.url, people.kari, '/portal');
  await see(page, 'Your children');
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: false });
  try {
    const wide = () => page.evaluate('document.documentElement.scrollWidth > window.innerWidth + 1');
    await settled(page, '/portal');
    assert.equal(await wide(), false, 'the portal home scrolls sideways');
    await goto(page, server.url + `/portal/children/${emma.id}`);
    await see(page, 'Emma Haugen');
    await settled(page, 'the child page');
    assert.equal(await wide(), false, 'the child page scrolls sideways');
    await page.click('[role=tab]', 'Attendance');
    await see(page, 'The week');
    await settled(page, 'the attendance tab');
    assert.equal(await wide(), false, 'the attendance tab scrolls sideways');
    await goto(page, server.url + '/portal/absence');
    await page.wait('!!document.querySelector("#portal-absence-form")', 'the absence form');
    assert.equal(await wide(), false, 'Report absence scrolls sideways');
  } finally {
    await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
  }
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('campus-1-6, 1-7, 1-8 and 1-20: the form starts with the child you came from and is empty after the report; the same days are refused; the calendar shows the last three months; Home names unread messages', { timeout: 150000 }, async () => {
  const emma = await emmaOf();
  await signIn(page, server.url, people.kari, '/portal');
  await see(page, 'Your children');
  const unread = (await api(server.url, await kariApi(), 'GET', '/api/portal/messages')).body.unread;
  assert.ok(unread > 0, 'an unread message in the seed');
  await page.wait('!!document.querySelector("#portal-unread")', 'the unread messages on Home');
  assert.match(await page.evaluate('document.querySelector("#portal-unread").innerText'), new RegExp(`\\b${unread} unread message`));

  await page.click(`#portal-open-${emma.id}`);
  await page.wait('!!document.querySelector("#portal-report-absence")', 'the child page');
  await page.click('[role=tab]', 'Attendance');
  await see(page, 'October');
  const months = await page.evaluate('document.querySelector("main").innerText');
  assert.match(months, /November/);
  assert.doesNotMatch(months, /(January|February) 2027/);

  await page.click('#portal-report-absence');
  await page.wait('!!document.querySelector("#portal-absence-form")', 'the form');
  await page.wait('document.querySelector("#portal-absence-child").innerText.includes("Emma Haugen")', 'Emma chosen');
  const report = async () => {
    await page.text('#portal-absence-period-from', '2026-12-17');
    await page.text('#portal-absence-period-to', '2026-12-17');
    await page.click('#portal-absence-reason');
    await page.click('[role=option]', 'Family');
    await page.click('#portal-absence-save');
  };
  await report();
  await see(page, 'The school has your report');
  assert.equal(await page.evaluate('document.querySelector("#portal-absence-period-from").value'), '', 'the days are cleared');
  assert.equal(await page.evaluate('document.body.innerText.includes("0 registers")'), false);
  if (!(await page.evaluate('document.querySelector("#portal-absence-child").innerText.includes("Emma Haugen")'))) {
    await page.click('#portal-absence-child');
    await page.click('[role=option]', 'Emma Haugen');
  }
  await report();
  await page.wait('document.querySelector("#portal-absence-period-from").getAttribute("aria-invalid") === "true"', 'the same day to be refused on the field');
  const notices = (await api(server.url, await adminApi(), 'GET', '/api/absence-notices?q=Haugen')).body.items.filter((n) => n.from === '2026-12-17');
  assert.equal(notices.length, 1);
  assert.deepEqual(problems(page, /status of 4(0[13]|22)|Failed to load resource/), []);
});
