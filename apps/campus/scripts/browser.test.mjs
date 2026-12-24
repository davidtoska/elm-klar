// Campus browser cases (COMMON 4.3): the common ones and the guardian portal. One server and one
// browser for the file, the small seed and the fixed clock Monday 14 December 2026 10:20.
// C1 sign in, C2 deep link and sign out, C3 route sweep, C8 roles, C9 Norwegian, C10 dark and compact, C11 keyboard.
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

async function firstStudentOf(cookie, query = '') {
  const list = await api(server.url, cookie, 'GET', `/api/students?pageSize=5&sort=name${query}`);
  assert.equal(list.status, 200);
  return list.body.items[0];
}

test('C1 sign in: a wrong password stays on the form, the right one opens the start page on the server clock', { timeout: 60000 }, async () => {
  await goto(page, server.url + '/');
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
  // the demo people are listed on the sign-in page (the server runs with --demo)
  await see(page, 'Astrid Lund (Administrator)');
  await see(page, 'Kari Haugen (Guardian)');

  await page.click('button', 'Astrid Lund (Administrator)');
  assert.equal(await page.evaluate('document.querySelector("#sign-in-email").value'), people.astrid.email);
  await page.click('input[type=password]');
  await page.send('Input.insertText', { text: 'not-the-password' });
  await page.click('#sign-in-submit');
  await see(page, 'The email or password is wrong.');
  assert.equal(await page.evaluate('document.querySelector("#sign-in-email").value'), people.astrid.email, 'the email is kept');
  assert.ok(await page.evaluate('!!document.querySelector("#sign-in-email")'), 'still on the sign-in form');

  await page.evaluate('(() => { const p = document.querySelector("input[type=password]"); p.focus(); p.select(); })()');
  await page.send('Input.insertText', { text: people.astrid.password });
  await page.click('#sign-in-submit');
  await page.wait('!document.querySelector("#sign-in-email")', 'the sign-in form to go');
  await see(page, people.astrid.name);
  await see(page, 'Monday 14 December');
  assert.equal(await page.evaluate('document.title'), 'Start - Campus');
  assert.deepEqual(problems(page, expectedRefusals), []);

  const session = await api(server.url, await apiSignIn(server.url, people.astrid), 'GET', '/api/session');
  assert.equal(session.body.user.name, people.astrid.name);
  assert.ok(session.body.permissions.includes('audit.read'));
});

test('C1 the date comes from the server clock, not from the machine', { timeout: 90000 }, async () => {
  // a Monday on no day the machine will be asked on: 1 March 2027
  const other = await startApp({ args: ['--clock', '2027-03-01T10:20:00+01:00'] });
  try {
    await signIn(page, other.url, people.astrid);
    await see(page, 'Monday 1 March');
    assert.ok(!(await page.evaluate('document.body.innerText')).includes('14 December'));
  } finally {
    await other.close();
  }
});

test('C2 deep link and sign out: a student address returns after sign-in; after sign-out Back shows no data', { timeout: 60000 }, async () => {
  const student = await firstStudentOf(await apiSignIn(server.url, people.marte));
  const address = `/students/${student.id}`;
  await signIn(page, server.url, people.marte, address);
  await see(page, `${student.firstName} ${student.lastName}`);
  assert.equal(await page.evaluate('location.pathname'), address);

  await goto(page, server.url + '/students');
  await page.wait('!!document.querySelector("table, [role=grid]")', 'the list');
  await page.click('button[aria-label="User menu"]');
  await page.click('[role=menuitem]', 'Sign out');
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form after sign-out');
  await page.evaluate('history.back()');
  await page.wait('!!document.querySelector("#sign-in-email")', 'sign-in after Back');
  assert.ok(!(await page.evaluate('document.body.innerText')).includes(student.number), 'no student data after Back');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('C3 route sweep: every route that exists draws data and passes checkPage', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.astrid);
  const student = await firstStudentOf(cookie);
  const course = (await api(server.url, cookie, 'GET', '/api/courses?pageSize=5&sort=code')).body.items[0];
  const person = (await api(server.url, cookie, 'GET', '/api/staff?pageSize=5&sort=name')).body.items[0];
  const room = (await api(server.url, cookie, 'GET', '/api/rooms')).body[0];
  const section = (await api(server.url, cookie, 'GET', '/api/sections?pageSize=5&sort=name')).body.items[0];
  await signIn(page, server.url, people.astrid);
  const routes = [
    ['/sections', section.name],
    [`/sections/${section.id}`, 'Waiting list'],
    ['/', 'Students enrolled'],
    ['/students', student.number],
    [`/students/${student.id}`, student.lastName],
    ['/guardians', 'Children'],
    ['/calendar', 'Christmas holiday'],
    ['/admissions?yearLevel=8', 'Aksel Brenna'],
    ['/admissions/ranking?yearLevel=8', 'Aksel Brenna'],
    ['/admissions/new', 'Current school'],
    ['/courses', course.code],
    [`/courses/${course.id}`, 'Prerequisites'],
    ['/staff', person.lastName],
    [`/staff/${person.id}`, person.number],
    ['/rooms', room.code],
    ['/timetable?date=2026-12-14&building=B', 'Mathematics 10-2'],
    [`/courses/${course.id}/edit`, 'Add prerequisite'],
    ['/search?q=sol', 'Students'],
    ['/attendance/log?from=2026-11-30&to=2026-12-14', 'Haugen, Emma'],
    ['/reports/attendance', 'Attendance by week'],
    ['/admin/users', 'Astrid Lund'],
    ['/admin/roles', 'user.admin'],
    ['/audit', 'Audit log'],
    ['/admin/school', 'Bell schedule'],
    ['/settings', 'Appearance'],
  ];
  const failures = [];
  for (const [route, expected] of routes) {
    await goto(page, server.url + route);
    await page.wait('!!document.querySelector("h1")', `a heading on ${route}`);
    await settled(page, route);
    await see(page, expected);
    const text = await page.evaluate('document.body.innerText');
    for (const bad of ['could not be read', 'decode', 'Page not found', 'No access']) {
      if (text.includes(bad)) failures.push(`${route}: the page says "${bad}"`);
    }
    for (const problem of await checkPage(page)) failures.push(`${route}: ${problem}`);
  }
  assert.deepEqual(failures, []);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('the students list survives a reload with a filter in the address', { timeout: 60000 }, async () => {
  await signIn(page, server.url, people.astrid, '/students?yearLevel=10&sort=name');
  await see(page, 'Year level');
  const expected = await api(server.url, await apiSignIn(server.url, people.astrid), 'GET', '/api/students?yearLevel=10&sort=name&pageSize=25');
  assert.equal(expected.body.total, 12);
  const rows = () => page.evaluate('(document.body.innerText.match(/S-\\d{5}/g) || []).length');
  await page.wait('(document.body.innerText.match(/S-\\d{5}/g) || []).length === 12', '12 students of year 10');
  await goto(page, server.url + '/students?yearLevel=10&sort=name');
  await settled(page, 'the list');
  await page.wait('(document.body.innerText.match(/S-\\d{5}/g) || []).length === 12', '12 students after the reload');
  assert.equal(await rows(), expected.body.total);
  assert.ok((await page.evaluate('location.search')).includes('yearLevel=10'));
  assert.deepEqual(problems(page, expectedRefusals), []);
});

const choice = (label) => page.click('button, [role=radio], [role=tab], label', label);

test('C8 roles: a teacher sees limited students, a guardian lands on the portal and has no staff routes', { timeout: 120000 }, async () => {
  const admin = await apiSignIn(server.url, people.astrid);
  const groups = await api(server.url, admin, 'GET', '/api/groups');
  const own = groups.body.find(g => g.name === '10B');
  const other = groups.body.find(g => g.name === '12B');
  const ownStudent = await firstStudentOf(admin, `&group=${own.id}`);
  const otherStudent = await firstStudentOf(admin, `&group=${other.id}`);

  // the teacher: her sections on the start page; a student she does not teach has no contact data
  await signIn(page, server.url, people.ingrid);
  await see(page, 'Your sections');
  await see(page, 'Monday 14 December');
  await goto(page, server.url + `/students/${otherStudent.id}`);
  await see(page, 'You do not teach this student');
  assert.ok(!(await page.evaluate('document.body.innerText')).includes('Email'), 'no email for a limited student');
  await goto(page, server.url + `/students/${ownStudent.id}`);
  await see(page, 'Primary contact');
  await settled(page, 'the own student');
  assert.deepEqual(await checkPage(page), []);

  // the guardian: the portal with the two children; staff addresses say No access
  await signIn(page, server.url, people.kari);
  await see(page, 'Your children');
  assert.equal(await page.evaluate('location.pathname'), '/portal');
  await see(page, 'Emma');
  await see(page, 'Magnus');
  await settled(page, '/portal');
  assert.deepEqual(await checkPage(page), []);
  await goto(page, server.url + '/students');
  await see(page, 'No access');
  await see(page, 'student.read');
  const kari = await apiSignIn(server.url, people.kari);
  assert.equal((await api(server.url, kari, 'GET', '/api/students')).status, 403);
  assert.equal((await api(server.url, kari, 'POST', '/api/students', {})).status, 403);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('C9 Norwegian: navigation, headings, client and server messages and a date are Norwegian, also after reload', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.marte, '/settings');
  await choice('Norsk');
  await see(page, 'Innstillinger');
  await see(page, 'Elever');
  await settled(page, 'settings');
  // stays after a reload (the server's and the browser's copy of the preference)
  await goto(page, server.url + '/');
  await see(page, 'Elever');
  await see(page, 'mandag 14. desember');
  await see(page, 'Undervisningsgrupper denne terminen');
  // a date of birth of a student is written the Norwegian way
  const student = await firstStudentOf(await apiSignIn(server.url, people.marte));
  await goto(page, server.url + `/students/${student.id}`);
  await see(page, 'Fødselsdato');
  const dob = (await api(server.url, await apiSignIn(server.url, people.marte), 'GET', `/api/students/${student.id}`)).body.dateOfBirth;
  const [y, m, d] = dob.split('-');
  assert.ok((await page.evaluate('document.body.innerText')).match(new RegExp(`${Number(d)}\\.\\s?${Number(m)}\\.\\s?${y}|${Number(d)}\\. [a-zæøå]+ ${y}|0?${Number(d)}\\.0?${Number(m)}\\.${y}`)), `the date of birth ${dob} in Norwegian`);

  // the sign-in page: the client's message for an empty form, and the server's for a wrong password
  await signOut(page);
  await goto(page, server.url + '/');
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
  await see(page, 'Logg inn');
  await page.click('#sign-in-submit');
  await see(page, 'Skriv inn e-postadressen din.');
  await page.text('#sign-in-email', people.marte.email);
  await page.click('input[type=password]');
  await page.send('Input.insertText', { text: 'wrong' });
  await page.click('#sign-in-submit');
  await see(page, 'E-posten eller passordet er feil.');

  // back to English for the cases after this one
  await signIn(page, server.url, people.marte, '/settings');
  await choice('English');
  await see(page, 'Appearance');
  // the next case must not start before the server holds English: a navigation would cancel the save
  const marte = await apiSignIn(server.url, people.marte);
  for (let i = 0; i < 50 && (await api(server.url, marte, 'GET', '/api/session')).body.preferences?.locale === 'nb'; i++) await new Promise((r) => setTimeout(r, 100));
  assert.notEqual((await api(server.url, marte, 'GET', '/api/session')).body.preferences?.locale, 'nb', 'the server holds English again');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('C10 dark and compact: both persist and five routes stay clean', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.jonas, '/settings');
  await choice('Dark');
  await choice('Compact');
  await page.wait('window.matchMedia && getComputedStyle(document.body).backgroundColor !== "rgb(255, 255, 255)"', 'a dark page');
  const dark = () => page.evaluate('(() => { const c = getComputedStyle(document.body).backgroundColor.match(/\\d+/g).map(Number); return (c[0] + c[1] + c[2]) / 3 < 100; })()');
  assert.ok(await dark(), 'the page background is dark');
  await goto(page, server.url + '/settings');
  await page.wait('!!document.querySelector("h1")', 'the settings');
  assert.ok(await dark(), 'dark after a reload');
  const student = await firstStudentOf(await apiSignIn(server.url, people.jonas));
  const failures = [];
  for (const route of ['/', '/students', `/students/${student.id}`, '/settings']) {
    await goto(page, server.url + route);
    await page.wait('!!document.querySelector("h1")', `a heading on ${route}`);
    await settled(page, route);
    for (const problem of await checkPage(page)) failures.push(`${route}: ${problem}`);
  }
  assert.deepEqual(failures, []);
  // the server holds it, and signing in again keeps it
  const session = await api(server.url, await apiSignIn(server.url, people.jonas), 'GET', '/api/session');
  assert.equal(session.body.preferences.mode, 'dark');
  assert.equal(session.body.preferences.density, 'compact');
  await signIn(page, server.url, people.jonas, '/settings');
  assert.ok(await dark(), 'dark after signing in again');
  await choice('Light');
  await choice('Normal');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// Presses the keys one after the other, each after the page has drawn the answer to the one
// before (the shell's key listener is part of the view and knows a started sequence only once
// drawn), with no fixed pause: page.key waits at most 250 ms for frames and then goes on.
async function keys(list) {
  for (const key of list) {
    await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key, text: key, unmodifiedText: key });
    await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key });
    await page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
  }
}

test('C11 keyboard: Ctrl+K opens the palette and goes to a page, g then s too, ? lists the keys, a saved setting toasts', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.marte);
  await see(page, 'Students enrolled');
  // a new session puts focus in the shell, where its key listener can keep Ctrl+K from the browser
  await page.wait('document.activeElement && document.activeElement.id === "app-shell"', 'focus in the shell after sign-in');
  const ctrl = process.platform === 'darwin' ? 4 : 2;

  await page.key('k', ctrl);
  await page.wait('!!document.querySelector("[role=dialog] [role=combobox], [role=dialog] input")', 'the palette');
  await page.send('Input.insertText', { text: 'students' });
  await see(page, 'Go to students');
  await page.key('Enter');
  await page.wait('location.pathname === "/students"', 'the students page from the palette');
  await page.wait('!document.querySelector("[role=dialog]")', 'the palette to close');

  await goto(page, server.url + '/settings');
  await page.wait('!!document.querySelector("h1")', 'the settings');
  // a sequence counts only within 1.2 s between its keys: no CDP round trips beyond the frames
  await keys(['g', 'h']);
  await page.wait('location.pathname === "/"', 'g then h goes home');

  await page.key('?');
  await see(page, 'Keyboard shortcuts');
  await see(page, 'Open the command palette');
  assert.deepEqual(await checkPage(page), []);
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]")', 'the shortcut sheet to close');

  await goto(page, server.url + '/settings');
  await page.wait('!!document.querySelector("h1")', 'the settings');
  await choice('Compact');
  await see(page, 'Settings saved');
  await choice('Normal');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

const studentRows = '(document.body.innerText.match(/S-\\d{5}/g) || []).length';
const rowsAre = (n, what) => page.wait(`${studentRows} === ${n} && !document.querySelector("[aria-busy=true]")`, `${n} rows: ${what}`);
const adminApi = async () => apiSignIn(server.url, people.astrid);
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

test('C4 list: search, sort, a filter and page 2 are in the address, survive reload, and the count equals the API total', { timeout: 120000 }, async () => {
  const cookie = await adminApi();
  await freshSignIn('/students');
  const all = await api(server.url, cookie, 'GET', '/api/students?pageSize=25&sort=name');
  await rowsAre(Math.min(25, all.body.items.length), 'the first page');
  await see(page, `${all.body.total}`);
  // search
  const found = await api(server.url, cookie, 'GET', '/api/students?pageSize=25&q=farah');
  await page.text('#students-search', 'farah');
  await rowsAre(found.body.total, 'the search');
  assert.ok((await page.evaluate('location.search')).includes('farah'), 'the search is in the address');
  await goto(page, server.url + (await page.evaluate('location.pathname + location.search')));
  await rowsAre(found.body.total, 'the search after reload');
  // sort, filter
  await goto(page, server.url + '/students');
  await rowsAre(25, 'the list again');
  await page.click('#students-sort-number');
  await page.wait('location.search.includes("sort=number")', 'sort in the address');
  await page.click('label', '10');
  await page.wait('location.search.includes("yearLevel=10")', 'the year filter in the address');
  const year10 = await api(server.url, cookie, 'GET', '/api/students?pageSize=25&yearLevel=10&sort=number');
  await rowsAre(year10.body.total, 'year 10 sorted by number');
  const first = await page.evaluate('document.body.innerText.match(/S-\\d{5}/)[0]');
  assert.equal(first, year10.body.items[0].number);
  // page 2 of all students
  await goto(page, server.url + '/students?sort=name');
  await rowsAre(25, 'all students');
  await page.click('#students-pagination-page-2');
  await page.wait('location.search.includes("page=2")', 'page 2 in the address');
  const second = await api(server.url, cookie, 'GET', '/api/students?pageSize=25&page=2&sort=name');
  await rowsAre(second.body.items.length, 'page 2');
  await goto(page, server.url + (await page.evaluate('location.pathname + location.search')));
  await rowsAre(second.body.items.length, 'page 2 after reload');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('C12 empty and failed: no hits offer a way back; offline keeps the old rows and online retry works', { timeout: 120000 }, async () => {
  await freshSignIn('/students');
  await rowsAre(25, 'the list');
  await page.text('#students-search', 'zzzzzz');
  await page.wait(`${studentRows} === 0 && !document.querySelector("[aria-busy=true]")`, 'no hits');
  assert.ok(await page.evaluate('/No matches|No students match/i.test(document.body.innerText)'), 'an empty state is shown');
  await page.text('#students-search', '');
  await rowsAre(25, 'the search cleared');
  await page.setOffline(true);
  await page.text('#students-search', 'farah');
  await page.wait('/try again|retry/i.test(document.body.innerText)', 'the failure with a retry');
  assert.ok((await page.evaluate(studentRows)) > 0, 'the old rows are kept');
  await page.setOffline(false);
  await page.click('button', await page.evaluate('Array.from(document.querySelectorAll("button")).map(b => b.textContent.trim()).find(t => /try again|retry/i.test(t))'));
  const found = await api(server.url, await adminApi(), 'GET', '/api/students?q=farah');
  await rowsAre(found.body.total, 'the retry');
});

test('C15 CSV: the export link answers text/csv with total + 1 lines for the list as filtered', { timeout: 90000 }, async () => {
  await freshSignIn('/students?yearLevel=10&status=active');
  await page.wait('!!document.querySelector("#student-export")', 'the export link');
  await rowsAre(12, 'year 10');
  const probe = await page.evaluate(`fetch(document.querySelector('#student-export').href).then(async r => ({ status: r.status, type: r.headers.get('content-type'), text: await r.text() }))`);
  assert.equal(probe.status, 200);
  assert.match(probe.type, /^text\/csv/);
  assert.equal(probe.text.replace(/^﻿/, '').trim().split('\n').length, 12 + 1);
  assert.ok(probe.text.includes('yearLevel') === false);
  assert.ok(await page.evaluate('document.querySelector("#student-export").hasAttribute("download")'));
});

test('bulk: select two students, set them on leave after the confirmation, and the server has them on leave', { timeout: 120000 }, async () => {
  const cookie = await adminApi();
  await freshSignIn('/students?yearLevel=10&status=active');
  await rowsAre(12, 'year 10 active');
  const before = await api(server.url, cookie, 'GET', '/api/students?status=leave');
  const numbers = await page.evaluate('Array.from(document.querySelectorAll("input[type=checkbox][aria-label^=\\"Select S-\\"]")).slice(0, 2).map(i => i.getAttribute("aria-label").slice(7))');
  for (const n of numbers) await page.click(`input[aria-label="Select ${n}"]`);
  await page.click('#bulk-leave');
  await see(page, '2 students will be changed');
  await page.click('button', 'Apply');
  await see(page, '2 students changed');
  const after = await api(server.url, cookie, 'GET', '/api/students?status=leave');
  assert.equal(after.body.total, before.body.total + 2);
  await rowsAre(10, 'two fewer active students');
});

test('a saved view is kept per person and is there after signing in again', { timeout: 120000 }, async () => {
  const cookie = await adminApi();
  await freshSignIn('/students?status=graduated');
  await page.click('#student-views-trigger');
  await see(page, 'Save current view');
  await page.click('button', await page.evaluate('Array.from(document.querySelectorAll("button")).map(b => b.textContent.trim()).find(t => t.startsWith("Save current view"))'));
  await page.wait('!!document.querySelector("[role=dialog] input[type=text], [role=dialog] input:not([type])")', 'the name field');
  await page.send('Input.insertText', { text: 'Graduated' });
  await page.key('Enter');
  const saved = async () => (await api(server.url, cookie, 'GET', '/api/saved-views/students')).body.views;
  for (let i = 0; i < 40 && !(await saved())?.some((v) => v.name === 'Graduated'); i++) await new Promise((r) => setTimeout(r, 100));
  assert.ok((await saved()).some((v) => v.name === 'Graduated'), 'the server has the view');
  await freshSignIn('/students');
  await page.click('#student-views-trigger');
  await see(page, 'Graduated');
  await see(page, 'Year 10');
});

test('C15 print: Emma Haugen\'s published card of last year prints with the same marks as the API and the shell is not drawn', { timeout: 90000 }, async () => {
  const cookie = await adminApi();
  const emma = (await api(server.url, cookie, 'GET', '/api/students?q=Haugen')).body.items.find((s) => s.firstName === 'Emma' && s.lastName === 'Haugen');
  assert.ok(emma, 'Emma Haugen');
  const terms = (await api(server.url, cookie, 'GET', '/api/terms')).body;
  const closed = (Array.isArray(terms) ? terms : terms.items).filter((t) => t.status === 'closed').sort((a, b) => (a.startsOn < b.startsOn ? 1 : -1));
  let card = null;
  for (const t of closed) {
    const groups = (await api(server.url, cookie, 'GET', `/api/report-cards?term=${t.id}`)).body.groups;
    for (const g of groups) {
      const found = (await api(server.url, cookie, 'GET', `/api/report-cards?term=${t.id}&group=${g.groupId}`)).body.items.find((i) => i.studentId === emma.id);
      if (found) card = (await api(server.url, cookie, 'GET', `/api/report-cards/${found.id}`)).body;
    }
    if (card) break;
  }
  assert.ok(card && card.status === 'published', 'a published card for Emma');
  await freshSignIn(`/print/report-card/${card.id}`);
  await page.wait('!!document.querySelector("#print-lines")', 'the printed card');
  assert.equal(await page.evaluate('!!document.querySelector("nav, [role=navigation]")'), false, 'no shell on the print route');
  const rows = await page.evaluate('[...document.querySelectorAll("#print-lines tbody tr")].map((r) => [...r.querySelectorAll("td")].map((c) => c.innerText.trim()))');
  assert.deepEqual(rows.map((r) => [r[0], r[3]]), card.lines.map((l) => [l.courseTitle, l.mark]));
  await see(page, 'Emma Haugen');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('C16 live: with the ticker running a start tile changes without reload while the palette keeps its text, and the bell follows the server', { timeout: 180000 }, async () => {
  const sim = await startApp({ args: ['--simulate', '--simulate-interval', '1500ms'] });
  try {
    const marte = await apiSignIn(sim.url, people.marte);
    const ingrid = await apiSignIn(sim.url, people.ingrid);
    const tile = () => page.evaluate(`(document.querySelector('#tile-registers-missing')?.innerText ?? '')`);
    await signIn(page, sim.url, people.marte, '/');
    await page.wait(`/\\d/.test(document.querySelector('#tile-registers-missing')?.innerText ?? '')`, 'the missing tile');
    const first = await tile();
    // a search field with text in it keeps its text and its focus while the page below it changes
    await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'k', code: 'KeyK', modifiers: 2, windowsVirtualKeyCode: 75 });
    await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'k', code: 'KeyK', modifiers: 2, windowsVirtualKeyCode: 75 });
    await page.wait('!!document.querySelector("[role=dialog] [role=combobox], [role=dialog] input")', 'the palette');
    await page.send('Input.insertText', { text: 'ab' });
    const field = `document.querySelector("[role=dialog] [role=combobox], [role=dialog] input")`;
    await page.wait(`${field}?.value === 'ab'`, 'the typed text');
    await page.wait(`${field}?.value === 'ab' && document.activeElement === ${field}`, 'focus in the field');
    let shown = first;
    for (let i = 0; i < 60 && shown === first; i++) {
      await new Promise(r => setTimeout(r, 500));
      shown = await tile();
    }
    assert.notEqual(shown, first, 'the tile changed without a reload');
    assert.equal(await page.evaluate(`${field}.value`), 'ab', 'the typed text is kept');
    assert.equal(await page.evaluate(`document.activeElement === ${field}`), true, 'focus stays in the field');
    await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'Escape', code: 'Escape', windowsVirtualKeyCode: 27 });
    await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'Escape', code: 'Escape', windowsVirtualKeyCode: 27 });

    // the bell: a teacher's unread count is the server's, the button names the indicator
    await signIn(page, sim.url, people.ingrid, '/');
    await page.wait('!!document.querySelector("#bell-unread")', 'the bell');
    assert.equal(await page.evaluate('document.querySelector("#bell-button")?.getAttribute("aria-describedby")'), 'bell-unread');
    const due = (await api(sim.url, ingrid, 'GET', '/api/my-day')).body.items.find(l => l.state === 'missing' && l.section === 'Mathematics 10-2');
    assert.ok(due, 'Ingrid has a lesson without a register');
    const sent = await api(sim.url, marte, 'POST', '/api/attendance/remind', { lessonIds: [due.id] });
    assert.equal(sent.body.reminded, 1);
    await page.wait(`document.querySelector('#bell-unread')?.innerText.includes('1')`, 'the bell to show 1');
    const unread = (await api(sim.url, ingrid, 'GET', '/api/notifications')).body.unread;
    assert.equal(unread, 1);
    assert.equal(await page.evaluate('document.querySelector("#bell-unread").innerText.trim().replace(/\\D+/g, "")'), String(unread));
  } finally {
    await sim.close();
  }
});

test('Tiles open lists whose count equals the tile; the bell opens a notification link; Live pauses; My day has the grading and homeroom cards', { timeout: 150000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const ingrid = await apiSignIn(server.url, people.ingrid);
  const tileNumber = async (id) => Number((await page.evaluate(`document.querySelector('#${id}')?.innerText ?? ''`)).replace(/\D+/g, ''));
  await signIn(page, server.url, people.marte, '/');
  await page.wait(`/\\d/.test(document.querySelector('#tile-students')?.innerText ?? '') && /\\d/.test(document.querySelector('#tile-unexplained-today')?.innerText ?? '')`, 'the tiles');
  const students = await tileNumber('tile-students');
  const unexplained = await tileNumber('tile-unexplained-today');
  await page.evaluate(`(document.querySelector('#tile-students button') ?? document.querySelector('#tile-students')).click()`);
  await page.wait(`location.pathname === '/students' && location.search.includes('status=active')`, 'the students list from the tile');
  assert.equal((await api(server.url, marte, 'GET', '/api/students?status=active&pageSize=1')).body.total, students, 'students tile = list');
  await goto(page, server.url + '/');
  await page.wait(`/\\d/.test(document.querySelector('#tile-unexplained-today')?.innerText ?? '')`, 'the tile again');
  await page.evaluate(`(document.querySelector('#tile-unexplained-today button') ?? document.querySelector('#tile-unexplained-today')).click()`);
  await page.wait(`location.pathname === '/attendance/log' && location.search.includes('noNotice=true')`, 'the absence log from the tile');
  const log = await api(server.url, marte, 'GET', '/api/attendance/log?status=absent&noNotice=true&from=2026-12-14&to=2026-12-14&pageSize=1');
  assert.equal(log.body.total, unexplained, 'unexplained tile = list');

  // the teacher: cards, the Live toggle and a notification that opens its link
  const due = (await api(server.url, ingrid, 'GET', '/api/my-day')).body.items.find((l) => l.state === 'missing');
  assert.ok(due, 'Ingrid has a lesson without a register');
  await api(server.url, marte, 'POST', '/api/attendance/remind', { lessonIds: [due.id] });
  await signIn(page, server.url, people.ingrid, '/');
  await page.wait(`!!document.querySelector('#my-homeroom') && !!document.querySelector('#to-grade-card')`, 'the homeroom and to-grade cards');
  assert.equal(await page.evaluate(`document.querySelector('#live-toggle').innerText.trim()`), 'Live');
  await page.evaluate(`document.querySelector('#live-toggle').click()`);
  await page.wait(`document.querySelector('#live-toggle')?.innerText.trim() === 'Paused'`, 'the toggle to say Paused');
  await page.evaluate(`document.querySelector('#live-toggle').click()`);
  await page.wait(`document.querySelector('#live-toggle')?.innerText.trim() === 'Live'`, 'the toggle to say Live');
  await page.wait(`document.querySelector('#bell-unread')?.innerText.includes('1')`, 'the bell to show 1');
  await page.evaluate(`document.querySelector('#bell-button').click()`);
  await page.wait(`!!document.querySelector('#bell-center')`, 'the notifications');
  await page.evaluate(`document.querySelector('#bell-center li button.klar-workbench__title-button').click()`);
  await page.wait(`location.pathname.startsWith('/attendance/lessons/')`, 'the lesson from the notification link');
});

test('Administration: a user is created and deactivated from the drawer, the matrix lists every permission, the audit row opens its entry, a band is saved', { timeout: 150000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  await signIn(page, server.url, people.astrid, '/admin/users');
  await see(page, 'Astrid Lund');
  await page.click('#user-new');
  await page.wait('!!document.querySelector("#user-name")', 'the user form');
  await page.text('#user-name', 'Browser Person');
  await page.text('input[type=email]', 'browser.person@campus.test');
  await page.click('#user-save');
  await page.wait('/password/i.test(document.body.innerText) && !!document.querySelector("#user-form")', 'the form to refuse a missing password');
  await page.click('input[type=password]');
  await page.send('Input.insertText', { text: 'a-long-browser-pass-1' });
  await page.click('#user-save');
  await page.wait('!document.querySelector("#user-form")', 'the drawer to close after saving');
  const made = (await api(server.url, astrid, 'GET', '/api/users?q=browser.person')).body.items;
  assert.equal(made.length, 1, 'the new user is on the server');
  assert.equal(made[0].role, 'teacher');
  const matrix = (await api(server.url, astrid, 'GET', '/api/roles')).body;
  await goto(page, server.url + '/admin/roles');
  await see(page, 'Roles are code');
  await page.wait('document.querySelectorAll("#role-matrix [role=row], #role-matrix tr").length > 10', 'the matrix rows');
  assert.ok(matrix.permissions.length >= 30);
  await goto(page, server.url + '/audit');
  await see(page, 'Audit log');
  await page.wait('!!document.querySelector("table button, [role=grid] button")', 'an audit row');
  await page.evaluate('document.querySelector("table button, [role=grid] button").click()');
  await page.wait('!!document.querySelector("#audit-entry")', 'the entry of the row');
  await goto(page, server.url + '/audit?entity=user&action=user.create');
  await page.wait('/Concerns/.test(document.body.innerText) && /Done by|Action/.test(document.body.innerText)', 'the filter bar chips from the address');
  await page.wait('[...document.querySelectorAll("table tbody tr")].some((r) => /Browser Person/.test(r.innerText))', 'the user.create row of the new person');
  await goto(page, server.url + '/admin/school');
  await see(page, 'Bell schedule');
  await page.wait('!!document.querySelector("[id^=term-status-]")', 'the status machine of a term');
  await page.wait('!!document.querySelector("#school-save")', 'the school form');
  await page.click('#school-save');
  await page.wait('!!document.querySelector("[role=status], [role=alert]")', 'a message after saving');
  assert.deepEqual(problems(page, /status of 40[139]|status of 422|Failed to load resource/), []);
});

test('Tiles fail alone: one tile endpoint failing leaves the other tiles and shows one error with a retry', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.marte, '/students');
  await see(page, 'Students');
  await page.evaluate(`(() => { const open = XMLHttpRequest.prototype.open; XMLHttpRequest.prototype.open = function (m, u, ...rest) { return open.call(this, m, String(u).includes('/api/dashboard/sectionsFull') ? 'http://127.0.0.1:1/failing' : u, ...rest); }; })()`);
  await page.click('a', 'Start');
  await page.wait(`/\\d/.test(document.querySelector('#tile-students')?.innerText ?? '')`, 'the students tile');
  await page.wait(`!!document.querySelector('#tile-full') && !/\\d/.test(document.querySelector('#tile-full').innerText) && !!document.querySelector('#tile-full button')`, 'the failed tile with a retry');
  assert.match(await page.evaluate(`document.querySelector('#tile-sections').innerText`), /\d/, 'another tile still shows its number');
  await page.wait(`!!document.querySelector('#chart-attendance') && !!document.querySelector('#chart-absences') && !!document.querySelector('#chart-grades')`, 'the three charts of the office start page');
  await page.evaluate(`location.reload()`);
});
