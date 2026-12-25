// Campus browser cases for enrolment (S7): J7 roster editor, J8 promotion, J9 prerequisite. One server and one browser for
// the file, the small seed and the fixed clock. Moved out of browser-office.test.mjs, which had passed 600 lines.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, toast, goto, signIn, signOut, checkPage, problems, englishBrowser } from './server.mjs';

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

const expected = /status of 40[19]|status of 422|Failed to load resource/;

const frames = () => page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
const clickBox = async (selector) => { await page.evaluate(`document.querySelector(${JSON.stringify(selector)}).click()`); await frames(); };
const choose = async (selector, label) => { await page.click(selector); await page.click('[role=option]', label); };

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

test('campus-1-4, 1-12 and 1-17: a teacher sees no marks of a student she does not teach, the tab stays in the address, and a staff page counts sections as sections', { timeout: 150000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  const emma = (await api(server.url, astrid, 'GET', '/api/students?q=Emma%20Haugen')).body.items[0];
  await signIn(page, server.url, people.astrid, `/students/${emma.id}?tab=enrolment`);
  await page.wait('[...document.querySelectorAll("th")].some((h) => h.innerText.includes("Mark"))', 'the marks for the administrator');

  await signIn(page, server.url, people.ingrid, `/students/${emma.id}`);
  await page.click('[role=tab]', 'Enrolment');
  await page.wait('location.search === "?tab=enrolment"', 'the tab in the address');
  await page.wait('document.querySelectorAll("tbody tr").length > 0 && !document.querySelector("[aria-busy=true]")', 'the sections');
  const headers = await page.evaluate('[...document.querySelectorAll("th")].map((h) => h.innerText.trim())');
  assert.ok(!headers.some((h) => h.includes('Mark')), headers.join(', '));
  await page.send('Page.reload');
  await page.wait('document.querySelector("[role=tab][aria-selected=true]")?.innerText.includes("Enrolment")', 'the same tab after a reload');

  const staff = (await api(server.url, astrid, 'GET', '/api/staff?pageSize=50')).body.items.find((s) => s.lastName === 'Solberg');
  await goto(page, `${server.url}/staff/${staff.id}`);
  await see(page, 'Sections this term');
  const text = await page.evaluate('document.querySelector("main").innerText');
  assert.doesNotMatch(text, /Lessons this term/);
  assert.doesNotMatch(text, /\bprimary\b/, 'the role in words');
  assert.deepEqual(problems(page, expected), []);
});

test('campus-2-2, 2-20 and 2-28: the bursar has no chronic-absence filter and a reason that fits the role; a student who does not exist has no tabs', { timeout: 120000 }, async () => {
  const henrik = await apiSignIn(server.url, people.henrik);
  assert.equal((await api(server.url, henrik, 'GET', '/api/students?chronic=true')).status, 403);
  await signIn(page, server.url, people.henrik, '/students?chronic=true');
  await page.wait('document.querySelectorAll("tbody tr").length > 5', 'the students');
  assert.equal(await page.evaluate('!!document.querySelector("#student-chronic")'), false);
  assert.equal(await page.evaluate('document.body.innerText.includes("Chronic absence")'), false, 'nor as a saved view');
  const first = (await api(server.url, henrik, 'GET', '/api/students')).body.items[0];
  await goto(page, `${server.url}/students/${first.id}`);
  await see(page, 'Your role does not');
  assert.equal(await page.evaluate('document.body.innerText.includes("You do not teach")'), false);

  await goto(page, `${server.url}/students/99999`);
  await see(page, 'does not exist');
  assert.equal(await page.evaluate('!!document.querySelector("[role=tab]")'), false);
  assert.equal(await page.evaluate('document.querySelector("main").innerText.includes("notFound")'), false);
  assert.deepEqual(problems(page, expected), []);
});

test('campus-f1-1: cancelling a running section asks with its numbers, Keep leaves it alone, and cancelling frees the students and the timetable', { timeout: 150000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const day = '2026-12-15';
  const lesson = (await api(server.url, marte, 'GET', `/api/timetable?from=${day}&to=${day}`)).body.lessons.find((l) => l.section === 'English 11-1');
  const sectionOf = async () => (await api(server.url, marte, 'GET', `/api/sections/${lesson.sectionId}`)).body;
  const before = await sectionOf();
  assert.ok(before.enrolled > 1 && before.openLessons > 1, 'a section with students and lessons');
  const cancelButton = () => page.click('#section-status-event-3');
  await signIn(page, server.url, people.marte, `/sections/${lesson.sectionId}`);
  await see(page, 'Change capacity');
  await cancelButton();
  await page.wait('document.activeElement?.id === "section-status-dialog-cancel"', 'the question');
  const question = await page.evaluate('document.querySelector("#section-status-dialog").innerText');
  assert.match(question, /Cancel English 11-1\?/);
  assert.match(question, new RegExp(`${before.enrolled} students are taken off the roster`));
  assert.match(question, new RegExp(`${before.openLessons} lessons without a register are cancelled`));
  assert.match(question, /cannot be opened again/);
  await page.click('#section-status-dialog-cancel');
  await page.wait('!document.querySelector("#section-status-dialog-cancel")?.getClientRects().length', 'the question to close');
  assert.equal((await sectionOf()).status, 'open');

  await cancelButton();
  await page.wait('document.activeElement?.id === "section-status-dialog-cancel"', 'the question again');
  await page.click('#section-status-dialog button', 'Cancel section');
  await toast(page, 'Section cancelled');
  await see(page, 'Nobody is enrolled');
  assert.equal(await page.evaluate('!!document.querySelector("#section-roster-edit, #section-capacity-edit")'), false, 'nothing offers a change of a cancelled section');
  const after = await sectionOf();
  assert.deepEqual([after.status, after.enrolled, after.openLessons], ['cancelled', 0, 0]);
  assert.deepEqual(await checkPage(page), []);

  await goto(page, `${server.url}/timetable?date=${day}&building=${lesson.building}`);
  await page.wait(`document.querySelector('#timetable-event-${lesson.id}')?.getAttribute('aria-label')?.includes('cancelled')`, 'the lesson cancelled in the timetable');
  assert.deepEqual(problems(page, expected), []);
});

test('campus-f2-1: a drop from a section nobody waits for closes the dialog and says so', { timeout: 120000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const rosterOf = async (id) => (await api(server.url, marte, 'GET', `/api/sections/${id}/roster`)).body;
  const english = (await api(server.url, marte, 'GET', '/api/sections?q=English&pageSize=100')).body.items;
  let id;
  let before;
  for (const section of english) {
    before = await rosterOf(section.id);
    if (section.status === 'open' && before.waiting.length === 0 && before.enrolled.length > 1) { id = section.id; break; }
  }
  assert.ok(id, 'an open section with students and nobody waiting');
  await signIn(page, server.url, people.marte, `/sections/${id}`);
  const student = before.enrolled[0];
  await page.click(`#section-drop-${student.id}`);
  await page.click('[role=alertdialog] button', 'Drop');
  await see(page, `Dropped: ${student.firstName} ${student.lastName}`);
  await page.wait('!document.querySelector("[role=alertdialog]")', 'the dialog to close');
  assert.equal((await rosterOf(id)).enrolled.length, before.enrolled.length - 1);
  assert.deepEqual(problems(page, expected), []);
});
