// Campus browser cases for the office screens (students first): C5 create, C6 conflict, C7 one write,
// C13 session ended. One server and one browser for the file, the small seed and the fixed clock.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, signOut, checkPage, problems, englishBrowser } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  // the machine's own language (Norwegian here) must not decide the language of these cases
  await englishBrowser(page);
});

after(async () => {
  await page?.close();
  await server?.close();
});

// What a refused request (a 409, a 422, a 401 after the cookie was cleared) writes to the console.
const expected = /status of 40[19]|status of 422|Failed to load resource/;

const frames = () => page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
const clickBox = async (selector) => { await page.evaluate(`document.querySelector(${JSON.stringify(selector)}).click()`); await frames(); };
const choose = async (selector, label) => { await page.click(selector); await page.click('[role=option]', label); };
const totalOf = async (cookie, name) => (await api(server.url, cookie, 'GET', `/api/students?q=${name}&pageSize=5`)).body;

// Fills the required fields of the student form: a name, a date of birth and the year.
async function fillRequired(first) {
  await page.wait('!!document.querySelector("#student-firstname")', 'the student form');
  await page.text('#student-firstname', first);
  await page.text('#student-lastname', 'Office');
  await page.text('#student-dateofbirth', '2011-05-02');
  await choose('#student-yearlevel', 'Year 10');
}

const base = { number: '', firstName: 'C6Conflict', lastName: 'Office', dateOfBirth: '2011-05-02', yearLevel: 10, groupId: null, status: 'active',
  enrolledOn: '2026-08-17', leftOn: null, email: '', phone: '', address: '', postalCode: '', city: 'Bergen', notes: '', medicalNote: '', guardians: [] };

test('C5 create: the empty form lists its problems, a duplicate guardian email lands on its row, a good form saves', { timeout: 90000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const taken = (await api(server.url, marte, 'GET', '/api/guardians?pageSize=1')).body.items[0].email;
  const before = (await totalOf(marte, 'C5Nordlys')).total;
  await signIn(page, server.url, people.marte, '/students/new');
  await see(page, 'New student');
  await page.wait('!!document.querySelector("#student-save")', 'the form');
  assert.deepEqual(await checkPage(page), []);

  // an empty form: the summary and the message on every required field
  await page.click('#student-save');
  await see(page, 'The form has 4 errors');
  await see(page, 'First name: Required');
  await see(page, 'Date of birth: Required');

  // a guardian whose email another guardian already uses: the server's message lands on the row's field
  await fillRequired('C5Nordlys');
  await page.click('#student-guardians');
  await choose('#student-guardians-1-relation', 'Mother');
  await page.text('#student-guardians-1-firstname', 'Dup');
  await page.text('#student-guardians-1-lastname', 'Guardian');
  await page.text('#student-guardians-1-email', taken);
  await clickBox('#student-guardians-1-primary');
  await clickBox('#student-guardians-1-billing');
  await page.click('#student-save');
  await see(page, 'Another guardian has this email');
  assert.equal(await page.evaluate('document.querySelector("#student-guardians-1-email").getAttribute("aria-invalid")'), 'true');
  assert.equal((await totalOf(marte, 'C5Nordlys')).total, before, 'nothing was saved');

  // a fresh address: saved, the toast, the record in the list and in the API with its guardian
  await page.text('#student-guardians-1-email', 'c5.nordlys@example.test');
  await page.click('#student-save');
  await page.wait('/^\\/students\\/\\d+$/.test(location.pathname)', 'the student page');
  await see(page, 'Student saved');
  await see(page, 'C5Nordlys Office');
  const found = await totalOf(marte, 'C5Nordlys');
  assert.equal(found.total, before + 1);
  const saved = (await api(server.url, marte, 'GET', `/api/students/${found.items[0].id}`)).body;
  assert.equal(saved.guardians.length, 1);
  assert.equal(saved.guardians[0].email, 'c5.nordlys@example.test');
  assert.deepEqual(problems(page, expected), []);
});

test('C6 conflict: the draft is kept, both versions are shown, the merged value is saved', { timeout: 90000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const astrid = await apiSignIn(server.url, people.astrid);
  const made = await api(server.url, marte, 'POST', '/api/students', base);
  assert.equal(made.status, 201);
  const id = made.body.id;
  await signIn(page, server.url, people.marte, `/students/${id}/edit`);
  await page.wait('document.querySelector("#student-firstname") && document.querySelector("#student-firstname").value === "C6Conflict"', 'the edit form');

  // someone else changes the city and the notes while this form is open
  const theirs = await api(server.url, astrid, 'PUT', `/api/students/${id}`, { ...base, version: made.body.version, city: 'TheirCity', notes: 'their note' });
  assert.equal(theirs.status, 200);

  await page.text('#student-city', 'MyCity');
  await page.text('#student-phone', '11112222');
  await page.click('#student-save');
  await see(page, 'Someone else changed this student');
  await see(page, 'Choose a version to resolve this field');
  assert.equal(await page.evaluate('document.querySelector("#student-phone").value'), '11112222', 'the draft is kept');
  assert.equal(await page.evaluate('document.querySelector("#student-city").value'), 'MyCity', 'the draft is kept');
  assert.equal((await api(server.url, marte, 'GET', `/api/students/${id}`)).body.city, 'TheirCity', 'nothing was overwritten');

  // the city is the one conflict: take theirs; the phone (only mine) and the notes (only theirs) merge by themselves
  await page.click('button', 'Use all theirs');
  await page.click('button', 'Apply resolved values');
  await page.wait('/^\\/students\\/\\d+$/.test(location.pathname)', 'the saved student');
  const now = (await api(server.url, marte, 'GET', `/api/students/${id}`)).body;
  assert.deepEqual({ city: now.city, phone: now.phone, notes: now.notes, version: now.version }, { city: 'TheirCity', phone: '11112222', notes: 'their note', version: 3 });
  assert.deepEqual(problems(page, expected), []);
});

test('C6 conflict on guardian rows: their change to a guardian is kept when the merged draft is saved', { timeout: 90000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const astrid = await apiSignIn(server.url, people.astrid);
  const guardian = (await api(server.url, marte, 'GET', '/api/guardians?pageSize=1')).body.items[0];
  const row = (relation) => ({ guardianId: guardian.id, firstName: '', lastName: '', email: '', phone: '', relation, isPrimary: true, isBilling: true, receivesMessages: true, portalAccess: false });
  const own = { ...base, firstName: 'C6Rows', guardians: [row('mother')] };
  const made = await api(server.url, marte, 'POST', '/api/students', own);
  assert.equal(made.status, 201);
  const id = made.body.id;
  await signIn(page, server.url, people.marte, `/students/${id}/edit`);
  await page.wait('document.querySelector("#student-firstname") && document.querySelector("#student-firstname").value === "C6Rows"', 'the edit form');

  // someone else makes the guardian a father and changes the city; this draft changes the city too
  const theirs = await api(server.url, astrid, 'PUT', `/api/students/${id}`, { ...own, version: made.body.version, city: 'TheirCity', guardians: [row('father')] });
  assert.equal(theirs.status, 200);
  await page.text('#student-city', 'MyCity');
  await page.click('#student-save');
  await see(page, 'Someone else changed this student');
  await see(page, 'Guardians');
  await see(page, 'father');

  await page.click('button', 'Use all theirs');
  await page.click('button', 'Apply resolved values');
  await page.wait('/^\\/students\\/\\d+$/.test(location.pathname)', 'the saved student');
  const now = (await api(server.url, marte, 'GET', `/api/students/${id}`)).body;
  assert.equal(now.city, 'TheirCity');
  assert.deepEqual(now.guardians.map((g) => g.relation), ['father'], 'their guardian change was not overwritten by the draft');
  assert.deepEqual(problems(page, expected), []);
});

test('C7 one write: two fast presses on Save and two Enters create one record', { timeout: 90000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  await signIn(page, server.url, people.marte, '/students/new');
  await fillRequired('C7Press');
  await page.evaluate('(() => { const b = document.querySelector("#student-save"); b.click(); b.click(); })()');
  await page.wait('/^\\/students\\/\\d+$/.test(location.pathname)', 'the saved student');
  assert.equal((await totalOf(marte, 'C7Press')).total, 1);

  await goto(page, server.url + '/students/new');
  await fillRequired('C7Enter');
  // Enter in a field submits the form; two submits in the same moment are what a fast double press is
  await page.evaluate('(() => { const f = document.querySelector("#student-form"); f.requestSubmit(); f.requestSubmit(); })()');
  await page.wait('/^\\/students\\/\\d+$/.test(location.pathname)', 'the saved student');
  await page.evaluate('new Promise(r => setTimeout(r, 400))');
  assert.equal((await totalOf(marte, 'C7Enter')).total, 1);
  assert.deepEqual(problems(page, expected), []);
});

test('keys and the guard: leaving a dirty form by a link asks first, Ctrl+S saves it', { timeout: 90000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  await signIn(page, server.url, people.marte, '/students');
  await see(page, 'New student');
  await page.click('#student-new');
  await page.wait('!!document.querySelector("#student-firstname")', 'the form');
  await fillRequired('KeysGuard');
  // a link away from a dirty form asks first; staying keeps the draft
  await page.click('a', 'Cancel');
  await see(page, 'Leave without saving?');
  await page.click('button', 'Stay');
  assert.equal(await page.evaluate('location.pathname'), '/students/new');
  assert.equal(await page.evaluate('document.querySelector("#student-firstname").value'), 'KeysGuard');
  // Ctrl+S from a field saves
  await page.click('#student-city');
  await page.key('s', 2);
  await page.wait('/^\\/students\\/\\d+$/.test(location.pathname)', 'the saved student');
  assert.equal((await totalOf(marte, 'KeysGuard')).total, 1);
});

test('the leave dialog: the side menu asks, Escape stays, n opens the form, "Leave" goes and drops the draft', { timeout: 90000 }, async () => {
  await signIn(page, server.url, people.marte, '/students');
  await see(page, 'New student');
  // n on the list opens the new-student form
  await page.key('n');
  await page.wait('!!document.querySelector("#student-firstname")', 'the form opened by n');
  assert.equal(await page.evaluate('location.pathname'), '/students/new');
  await fillRequired('LeaveMenu');
  // the side menu asks like any other link; Escape means stay
  await page.click('nav a', 'Start');
  await see(page, 'Leave without saving?');
  assert.equal(await page.evaluate('location.pathname'), '/students/new');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]")', 'the dialog to close');
  assert.equal(await page.evaluate('location.pathname'), '/students/new');
  assert.equal(await page.evaluate('document.querySelector("#student-firstname").value'), 'LeaveMenu');
  // the same link again, and this time Leave
  await page.click('nav a', 'Start');
  await see(page, 'Leave without saving?');
  await page.click('button', 'Leave');
  await page.wait('location.pathname === "/" || location.pathname === "/start"', 'the start page');
  assert.deepEqual(problems(page, expected), []);
});

test('C13 session ended: the next save shows sign-in with a message, and the draft is still there after signing in', { timeout: 90000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  await signIn(page, server.url, people.marte, '/students/new');
  await fillRequired('C13Draft');
  await signOut(page); // the cookie is gone
  await page.click('#student-save');
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
  await see(page, 'Your session has ended. Sign in again.');
  assert.equal(await page.evaluate('location.pathname'), '/students/new');
  assert.equal((await totalOf(marte, 'C13Draft')).total, 0);

  // signing in again, without a reload: the same page with the same draft
  await page.text('#sign-in-email', people.marte.email);
  await page.click('input[type=password]');
  await page.send('Input.insertText', { text: people.marte.password });
  await page.click('#sign-in-submit');
  await page.wait('!document.querySelector("#sign-in-email")', 'the sign-in form to go');
  await page.wait('!!document.querySelector("#student-firstname")', 'the form');
  assert.equal(await page.evaluate('document.querySelector("#student-firstname").value'), 'C13Draft');
  await page.click('#student-save');
  await page.wait('/^\\/students\\/\\d+$/.test(location.pathname)', 'the saved student');
  assert.equal((await totalOf(marte, 'C13Draft')).total, 1);
  assert.deepEqual(problems(page, expected), []);
});

test('guardian edit: the list opens a guardian, the drawer saves a change, a 409 keeps the draft and merges', { timeout: 120000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const astrid = await apiSignIn(server.url, people.astrid);
  const list = (await api(server.url, marte, 'GET', '/api/guardians?q=haugen&pageSize=5')).body;
  const kari = list.items.find((g) => g.firstName === 'Kari');
  await signIn(page, server.url, people.marte, '/guardians');
  await see(page, 'Haugen, Kari');
  await see(page, 'Children');
  await page.click('a', 'Haugen, Kari');
  await page.wait(`location.pathname === "/guardians/${kari.id}"`, 'the guardian page');
  await see(page, 'Emma');

  await page.click('#guardian-edit');
  await page.wait('!!document.querySelector("#guardian-phone")', 'the drawer');
  await page.text('#guardian-phone', '99887766');
  await page.click('#guardian-save');
  await page.wait('!document.querySelector("#guardian-phone")', 'the drawer to close');
  await see(page, '99887766');
  assert.equal((await api(server.url, marte, 'GET', `/api/guardians/${kari.id}`)).body.phone, '99887766');

  // someone else changes the city and the phone while the drawer is open; the draft changes the phone and the address
  await page.click('#guardian-edit');
  await page.wait('!!document.querySelector("#guardian-phone")', 'the drawer again');
  const current = (await api(server.url, astrid, 'GET', `/api/guardians/${kari.id}`)).body;
  const theirs = await api(server.url, astrid, 'PUT', `/api/guardians/${kari.id}`, { version: current.version, firstName: current.firstName, lastName: current.lastName, email: current.email, phone: '11110000', address: current.address, postalCode: current.postalCode, city: 'TheirCity', language: current.language });
  assert.equal(theirs.status, 200);
  await page.text('#guardian-phone', '22223333');
  await page.text('#guardian-address', 'My Street 1');
  await page.click('#guardian-save');
  await see(page, 'Someone else changed this guardian');
  assert.equal(await page.evaluate('document.querySelector("#guardian-address").value'), 'My Street 1', 'the draft is kept');
  assert.equal((await api(server.url, marte, 'GET', `/api/guardians/${kari.id}`)).body.city, 'TheirCity', 'nothing was overwritten');

  // the phone is the one conflict: keep mine; the address (only mine) and the city (only theirs) merge by themselves
  await page.click('button', 'Use all yours');
  await page.click('button', 'Apply resolved values');
  await page.wait('!document.querySelector("#guardian-phone")', 'the drawer to close after the merge');
  const now = (await api(server.url, marte, 'GET', `/api/guardians/${kari.id}`)).body;
  assert.deepEqual({ phone: now.phone, city: now.city, address: now.address }, { phone: '22223333', city: 'TheirCity', address: 'My Street 1' });

  await page.click('[role=tab]', 'History');
  await see(page, 'Guardian changed');
  assert.deepEqual(problems(page, expected), []);
});

test('Search: sol finds staff for the office, a teacher gets no guardians, the palette searches too', { timeout: 120000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const ingrid = await apiSignIn(server.url, people.ingrid);
  const kinds = async (cookie, q) => (await api(server.url, cookie, 'GET', `/api/search?q=${q}`)).body.groups.map((g) => g.kind);
  assert.ok((await kinds(marte, 'haugen')).includes('guardians'), 'the registrar finds guardians');
  assert.ok(!(await kinds(ingrid, 'haugen')).includes('guardians'), 'the API gives a teacher no guardians');

  await signIn(page, server.url, people.marte, '/search');
  await see(page, 'Type in the box');
  await page.text('#search-input', 'sol');
  await page.key('Enter');
  await page.wait('location.search === "?q=sol"', 'the query in the address');
  await see(page, 'Solberg');
  assert.ok(await page.evaluate('!!document.querySelector("#search-staff")'), 'a group of staff');
  assert.deepEqual(await checkPage(page), []);

  await goto(page, server.url + '/search?q=haugen');
  await page.wait('!!document.querySelector("#search-guardians")', 'guardians for the registrar');
  await signIn(page, server.url, people.ingrid, '/search?q=haugen');
  await page.wait('!!document.querySelector("#search-students")', 'students for the teacher');
  assert.ok(!(await page.evaluate('!!document.querySelector("#search-guardians")')), 'no guardians for the teacher');
  assert.deepEqual(problems(page, expected), []);

  // the palette's server section
  const ctrl = process.platform === 'darwin' ? 4 : 2;
  await page.wait('document.activeElement && document.activeElement.id === "app-shell"', 'focus in the shell');
  await page.key('k', ctrl);
  await page.wait('!!document.querySelector("[role=dialog] [role=combobox], [role=dialog] input")', 'the palette');
  await page.send('Input.insertText', { text: 'solberg' });
  await see(page, 'Staff - E-');
  await page.key('ArrowDown');
  await page.key('Enter');
  await page.wait('/^\\/staff\\/\\d+$/.test(location.pathname)', 'the staff page from the palette');
  assert.deepEqual(problems(page, expected), []);
});

test('courses: a prerequisite cycle is refused on its row, a good course saves', { timeout: 120000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const department = (await api(server.url, marte, 'GET', '/api/departments')).body[0];
  const body = (code, prerequisites) => ({ code, title: `${code} course`, departmentId: department.id, yearLevel: 10, kind: 'core', credits: 3, weeklyLessons: 3, doubleLesson: false, requiresRoomType: '', description: '', prerequisites });
  const a = await api(server.url, marte, 'POST', '/api/courses', body('AA1', []));
  assert.equal(a.status, 201);
  const b = await api(server.url, marte, 'POST', '/api/courses', body('AA2', [{ courseId: a.body.id, minMark: 3, allowConcurrent: false }]));
  assert.equal(b.status, 201);
  assert.equal(a.body.code, 'AA1');

  await signIn(page, server.url, people.marte, `/courses/${a.body.id}`);
  await see(page, 'AA1 AA1 course');
  await page.click('#course-edit');
  await page.wait('!!document.querySelector("#course-save")', 'the course form');
  await page.click('#course-prerequisites');
  await choose('#course-prerequisites-1-course', 'AA2 AA2 course');
  await choose('#course-prerequisites-1-minmark', '3');
  await page.click('#course-save');
  await see(page, 'This would make a cycle');
  assert.equal(await page.evaluate('document.querySelector("#course-prerequisites-1-course") && document.querySelector("#course-prerequisites-1-course").getAttribute("aria-invalid")'), 'true', 'the message sits on the row');
  assert.equal((await api(server.url, marte, 'GET', `/api/courses/${a.body.id}`)).body.prerequisites.length, 0, 'nothing was saved');

  // a new course through the form
  await goto(page, server.url + '/courses/new');
  await page.wait('!!document.querySelector("#course-code")', 'the empty form');
  await page.click('#course-save');
  await see(page, 'Required');
  await page.text('#course-code', 'zz9');
  await page.text('#course-title', 'Browser course');
  await choose('#course-department', department.name);
  await choose('#course-yearlevel', '10');
  await page.click('#course-save');
  await page.wait('/^\\/courses\\/\\d+$/.test(location.pathname)', 'the course page');
  await see(page, 'Course saved');
  await see(page, 'ZZ9');
  assert.deepEqual(problems(page, expected), []);
});

test('staff and rooms: the drawer saves a change and a new room', { timeout: 120000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  const person = (await api(server.url, astrid, 'GET', '/api/staff?pageSize=5&sort=name')).body.items[0];
  await signIn(page, server.url, people.astrid, `/staff/${person.id}`);
  await see(page, person.number);
  await page.click('#staff-edit');
  await page.wait('!!document.querySelector("#staff-phone")', 'the drawer');
  await page.text('#staff-phone', '90001111');
  await page.click('#staff-save');
  await page.wait('!document.querySelector("#staff-phone")', 'the drawer to close');
  assert.equal((await api(server.url, astrid, 'GET', `/api/staff/${person.id}`)).body.phone, '90001111');

  await goto(page, server.url + '/rooms');
  await page.wait('!!document.querySelector("#room-new")', 'the rooms page');
  assert.deepEqual(await checkPage(page), []);
  await page.click('#room-new');
  await page.wait('!!document.querySelector("#room-code")', 'the drawer');
  await page.click('#room-save');
  await see(page, 'Required');
  await page.text('#room-code', 'zr1');
  await page.text('#room-building', 'Annex');
  await page.text('#room-capacity', '18');
  await page.click('#room-save');
  await page.wait('!document.querySelector("#room-code")', 'the drawer to close');
  await see(page, 'ZR1');
  const rooms = (await api(server.url, astrid, 'GET', '/api/rooms')).body;
  assert.equal(rooms.find((r) => r.code === 'ZR1').capacity, 18);
  assert.deepEqual(problems(page, expected), []);
});

test('course form: a 409 keeps the draft and merges, and a dirty form asks before it is left', { timeout: 120000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const astrid = await apiSignIn(server.url, people.astrid);
  const department = (await api(server.url, marte, 'GET', '/api/departments')).body[0];
  const own = { code: 'CF1', title: 'Merge course', departmentId: department.id, yearLevel: 10, kind: 'core', credits: 3, weeklyLessons: 3, doubleLesson: false, requiresRoomType: '', description: '', active: true, prerequisites: [] };
  const made = await api(server.url, marte, 'POST', '/api/courses', own);
  assert.equal(made.status, 201);
  const id = made.body.id;
  await signIn(page, server.url, people.marte, `/courses/${id}/edit`);
  await page.wait('document.querySelector("#course-title") && document.querySelector("#course-title").value === "Merge course"', 'the edit form');

  // someone else changes the title and the credits while this form is open
  const theirs = await api(server.url, astrid, 'PUT', `/api/courses/${id}`, { ...own, version: made.body.version, title: 'Their title', credits: 5 });
  assert.equal(theirs.status, 200);
  await page.text('#course-title', 'My title');
  await page.text('#course-description', 'my words');
  await page.click('#course-save');
  await see(page, 'Someone else changed this course');
  assert.equal(await page.evaluate('document.querySelector("#course-title").value'), 'My title', 'the draft is kept');
  assert.equal((await api(server.url, marte, 'GET', `/api/courses/${id}`)).body.title, 'Their title', 'nothing was overwritten');
  await page.click('button', 'Use all theirs');
  await page.click('button', 'Apply resolved values');
  await page.wait('/^\\/courses\\/\\d+$/.test(location.pathname)', 'the saved course');
  const now = (await api(server.url, marte, 'GET', `/api/courses/${id}`)).body;
  assert.deepEqual({ title: now.title, credits: now.credits, description: now.description }, { title: 'Their title', credits: 5, description: 'my words' });

  // the leave guard: a link away from a dirty course form asks, Stay keeps the draft, Leave drops it
  await goto(page, server.url + `/courses/${id}/edit`);
  await page.wait('document.querySelector("#course-title") && document.querySelector("#course-title").value === "Their title"', 'the edit form again');
  await page.text('#course-description', 'unsaved');
  await page.click('nav a', 'Start');
  await see(page, 'Leave without saving?');
  await page.click('button', 'Stay');
  assert.equal(await page.evaluate('document.querySelector("#course-description").value'), 'unsaved');
  await page.click('nav a', 'Start');
  await see(page, 'Leave without saving?');
  await page.click('button', 'Leave');
  await page.wait('location.pathname === "/" || location.pathname === "/start"', 'the start page');
  assert.deepEqual(problems(page, expected), []);
});

test('staff: a new member from the list drawer, and a 409 on the edit drawer merges', { timeout: 120000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  await signIn(page, server.url, people.astrid, '/staff');
  await page.wait('!!document.querySelector("#staff-new")', 'the staff list');
  await page.click('#staff-new');
  await page.wait('!!document.querySelector("#staff-firstname")', 'the drawer');
  await page.click('#staff-save');
  await see(page, 'Required');
  await page.text('#staff-firstname', 'Nina');
  await page.text('#staff-lastname', 'Drawer');
  await page.text('#staff-number', 'T-8801');
  await page.click('#staff-save');
  await page.wait('/^\\/staff\\/\\d+$/.test(location.pathname)', 'the new member');
  await see(page, 'T-8801');
  const id = Number(await page.evaluate('location.pathname.split("/").pop()'));
  const made = (await api(server.url, astrid, 'GET', `/api/staff/${id}`)).body;
  assert.equal(made.lastName, 'Drawer');

  const body = { number: made.number, firstName: made.firstName, lastName: made.lastName, kind: made.kind, departmentId: made.departmentId || 0, email: '', phone: '', maxWeeklyLessons: made.maxWeeklyLessons, active: true };
  await page.click('#staff-edit');
  await page.wait('!!document.querySelector("#staff-phone")', 'the edit drawer');
  const theirs = await api(server.url, astrid, 'PUT', `/api/staff/${id}`, { ...body, version: made.version, phone: '44445555' });
  assert.equal(theirs.status, 200);
  await page.text('#staff-phone', '99998888');
  await page.text('#staff-email', 'nina@example.test');
  await page.click('#staff-save');
  await see(page, 'Someone else changed this staff member');
  assert.equal(await page.evaluate('document.querySelector("#staff-phone").value'), '99998888', 'the draft is kept');
  await page.click('button', 'Use all theirs');
  await page.click('button', 'Apply resolved values');
  await page.wait('!document.querySelector("#staff-phone")', 'the drawer to close');
  const now = (await api(server.url, astrid, 'GET', `/api/staff/${id}`)).body;
  assert.deepEqual({ phone: now.phone, email: now.email }, { phone: '44445555', email: 'nina@example.test' });
  assert.deepEqual(problems(page, expected), []);
});

test('rooms: a 409 on the edit drawer keeps the draft and merges', { timeout: 120000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  const room = { code: 'RM409', building: 'Merge', floor: 1, capacity: 20, type: 'classroom', active: true };
  const made = await api(server.url, astrid, 'POST', '/api/rooms', room);
  assert.equal(made.status, 201);
  await signIn(page, server.url, people.astrid, '/rooms');
  await page.wait(`!!document.querySelector("#room-edit-${made.body.id}")`, 'the room row');
  await page.click(`#room-edit-${made.body.id}`);
  await page.wait('document.querySelector("#room-capacity") && document.querySelector("#room-capacity").value === "20"', 'the drawer');
  const theirs = await api(server.url, astrid, 'PUT', `/api/rooms/${made.body.id}`, { ...room, version: made.body.version, capacity: 30 });
  assert.equal(theirs.status, 200);
  await page.text('#room-capacity', '25');
  await page.text('#room-building', 'Merged');
  await page.click('#room-save');
  await see(page, 'Someone else changed this room');
  assert.equal(await page.evaluate('document.querySelector("#room-capacity").value'), '25', 'the draft is kept');
  await page.click('button', 'Use all theirs');
  await page.click('button', 'Apply resolved values');
  await page.wait('!document.querySelector("#room-code")', 'the drawer to close');
  const now = (await api(server.url, astrid, 'GET', '/api/rooms')).body.find((r) => r.id === made.body.id);
  assert.deepEqual({ capacity: now.capacity, building: now.building }, { capacity: 30, building: 'Merged' });
  assert.deepEqual(problems(page, expected), []);
});

// F3 is read here and never changed (J8 of S7 drops from it).
test('sections: on Term 2 Chemistry 11-1 is full with three waiting, Jonas Lie first; the term survives a reload', { timeout: 120000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const term2 = (await api(server.url, marte, 'GET', '/api/terms')).body.find((t) => t.status === 'open');
  const chem = (await api(server.url, marte, 'GET', `/api/sections?term=${term2.id}&q=Chemistry%2011-1`)).body.items[0];
  assert.equal(chem.enrolled, chem.capacity, 'F3 is full');
  assert.equal(chem.waiting, 3);
  await signIn(page, server.url, people.marte, '/sections');
  await page.wait('!!document.querySelector("#section-term")', 'the sections list');
  await choose('#section-term', `${term2.name} (open for enrolment)`);
  await page.wait(`location.search.includes("term=${term2.id}")`, 'the term in the address');
  const bar = `[role=progressbar][aria-label="Filled: Chemistry 11-1"]`;
  await page.wait(`!!document.querySelector(${JSON.stringify(bar)})`, 'the fill bar of Chemistry 11-1');
  assert.equal(await page.evaluate(`document.querySelector(${JSON.stringify(bar)}).getAttribute("aria-valuetext")`), `${chem.enrolled} / ${chem.capacity}`);

  await goto(page, server.url + `/sections?term=${term2.id}`);
  await page.wait(`!!document.querySelector(${JSON.stringify(bar)})`, 'the bar after the reload');
  assert.ok((await page.evaluate('location.search')).includes(`term=${term2.id}`));
  assert.ok((await checkPage(page)).length === 0, (await checkPage(page)).join('; '));

  await page.click('a', 'Chemistry 11-1');
  await page.wait(`location.pathname === "/sections/${chem.id}"`, 'the section');
  await page.click('[role=tab]', `Waiting list, ${chem.waiting}`); // the tab's text ends in ", " (for screen readers) and its count
  await page.wait('!!document.querySelector("[aria-label=\\"Waiting list\\"] tbody tr")', 'the waiting list');
  const first = await page.evaluate('document.querySelector("[aria-label=\\"Waiting list\\"] tbody tr").innerText');
  assert.ok(first.includes('Jonas Lie'), first);

  // the capacity drawer refuses a capacity under the enrolled count, on its field, and saves nothing
  await page.click('#section-capacity-edit');
  await page.wait('!!document.querySelector("#section-capacity")', 'the capacity drawer');
  await page.text('#section-capacity', '1');
  await page.click('#section-save');
  await see(page, 'the capacity cannot be lower');
  await page.click('#section-cancel');
  assert.equal((await api(server.url, marte, 'GET', `/api/sections/${chem.id}`)).body.capacity, chem.capacity);
  assert.deepEqual(problems(page, expected), []);
});

// ---- S7: the roster editor and the enrolment actions (J7, J8, J9) ----

const term2 = async (cookie) => (await api(server.url, cookie, 'GET', '/api/terms')).body.find((t) => t.status === 'open');
const sectionNamed = async (cookie, name) => (await api(server.url, cookie, 'GET', `/api/sections?term=${(await term2(cookie)).id}&q=${encodeURIComponent(name)}`)).body.items.find((s) => s.name === name);

// Finds a student in "Eligible students" with the filter box (the lists are windowed) and returns the option's state.
async function optionOf(name) {
  await page.text('#roster-transfer', name);
  await page.wait(`Array.from(document.querySelectorAll('#roster-transfer-available [role=option]')).some(e => e.textContent.includes(${JSON.stringify(name)}))`, `${name} in the available list`);
  return page.evaluate(`(() => { const o = Array.from(document.querySelectorAll('#roster-transfer-available [role=option]')).find(e => e.textContent.includes(${JSON.stringify(name)})); return { disabled: o.getAttribute('aria-disabled') === 'true', text: o.textContent }; })()`);
}

// Marks the first match and presses the move button of the transfer.
async function moveIn(name) {
  const option = await optionOf(name);
  assert.equal(option.disabled, false, `${name} can be moved: ${option.text}`);
  await page.evaluate(`Array.from(document.querySelectorAll('#roster-transfer-available [role=option]')).find(e => e.textContent.includes(${JSON.stringify(name)})).click()`);
  await frames();
  await page.evaluate(`Array.from(document.querySelectorAll('button')).find(b => (b.getAttribute('aria-label') || '').startsWith('Move selected to') && (b.getAttribute('aria-label') || '').includes('In the section')).click()`);
  await frames();
  await page.wait(`Array.from(document.querySelectorAll('#roster-transfer-chosen [role=option]')).some(e => e.textContent.includes(${JSON.stringify(name)}))`, `${name} in the section`);
}

test('J7 enrolment: the roster editor of Drama 9-1 checks one enrol and one wait at 1, and Apply saves; leaving with unapplied moves asks', { timeout: 150000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const drama = await sectionNamed(marte, 'Drama 9-1');
  assert.equal(drama.capacity - drama.enrolled, 1, 'F4: one free place');
  await signIn(page, server.url, people.marte, `/sections/${drama.id}/roster`);
  await page.wait('!!document.querySelector("#roster-transfer")', 'the roster editor');
  await see(page, 'Roster editor');
  assert.deepEqual(await checkPage(page), []);
  await moveIn('Nora Vik');
  await moveIn('Elias Moe');
  await page.click('#roster-check');
  await see(page, 'Wait at 1');
  await see(page, 'Enrol');

  // leaving with unapplied moves asks; Stay keeps the draft
  await page.click('nav a', 'Start');
  await see(page, 'Leave without saving?');
  await page.click('button', 'Stay');
  await page.click('#roster-apply');
  await page.wait(`location.pathname === "/sections/${drama.id}"`, 'the section page');
  const roster = (await api(server.url, marte, 'GET', `/api/sections/${drama.id}/roster`)).body;
  assert.ok(roster.enrolled.some((r) => r.lastName === 'Vik' || r.lastName === 'Moe'), 'one of them is enrolled');
  assert.equal(roster.waiting.length >= 1, true, 'one waits');
  assert.equal(roster.waiting[0].position, 1);
  assert.deepEqual(problems(page, expected), []);
});

test('J8 promotion: dropping an enrolled student of Chemistry 11-1 names Jonas Lie, who is then enrolled with a promoted event', { timeout: 120000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const chem = await sectionNamed(marte, 'Chemistry 11-1');
  await signIn(page, server.url, people.marte, `/sections/${chem.id}`);
  await page.wait('!!document.querySelector("[id^=section-drop-]")', 'the drop buttons');
  assert.deepEqual(await checkPage(page), []);
  await page.evaluate('document.querySelector("[id^=section-drop-]").click()');
  await see(page, 'Next on the waiting list: Jonas Lie');
  await page.click('[role=alertdialog] button', 'Drop');
  await see(page, 'Jonas Lie moved up from the waiting list');
  const roster = (await api(server.url, marte, 'GET', `/api/sections/${chem.id}/roster`)).body;
  assert.ok(roster.enrolled.some((r) => r.firstName === 'Jonas' && r.lastName === 'Lie'), 'Jonas is enrolled');
  assert.ok(roster.events.some((e) => e.kind === 'promoted' && e.student === 'Jonas Lie'), 'with a promoted event');
  assert.deepEqual(problems(page, expected), []);
});

test('J9 prerequisite: the registrar sees Selma Aas disabled with the reason; the administrator checks "blocked" and applies with a reason', { timeout: 150000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  const maths = await sectionNamed(astrid, 'Mathematics R 11-1');
  await signIn(page, server.url, people.marte, `/sections/${maths.id}/roster`);
  await page.wait('!!document.querySelector("#roster-transfer")', 'the roster editor');
  const disabled = await optionOf('Selma Aas');
  assert.equal(disabled.disabled, true, disabled.text);
  assert.ok(disabled.text.includes('Needs'), disabled.text);

  await signIn(page, server.url, people.astrid, `/sections/${maths.id}/roster`);
  await page.wait('!!document.querySelector("#roster-transfer")', 'the roster editor as administrator');
  await moveIn('Selma Aas');
  await page.click('#roster-check');
  await see(page, 'Blocked: Needs');
  await page.wait('!!document.querySelector("[id^=roster-reason-]")', 'the reason field');
  assert.equal(await page.evaluate('document.querySelector("#roster-apply").getAttribute("aria-disabled")'), 'true', 'Apply waits for the reason');
  await page.evaluate('document.querySelector("[id^=roster-reason-]").focus()');
  await page.send('Input.insertText', { text: 'Took the course abroad' });
  await page.wait('document.querySelector("#roster-apply").getAttribute("aria-disabled") !== "true"', 'Apply to be ready');
  await page.click('#roster-apply');
  await page.wait(`location.pathname === "/sections/${maths.id}"`, 'the section page');
  const roster = (await api(server.url, astrid, 'GET', `/api/sections/${maths.id}/roster`)).body;
  const selma = [...roster.enrolled, ...roster.waiting].find((r) => r.lastName === 'Aas' && r.firstName === 'Selma');
  assert.equal(selma.overrideReason, 'Took the course abroad');
  assert.deepEqual(problems(page, expected), []);
});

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
