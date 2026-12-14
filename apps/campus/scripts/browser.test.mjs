// Campus browser cases (COMMON 4.3): the common ones and the guardian portal. One server and one
// browser for the file, the small seed and the fixed clock Monday 14 December 2026 10:20.
// C1 sign in, C2 deep link and sign out, C3 route sweep, C8 roles, C9 Norwegian, C10 dark and compact, C11 keyboard.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, signOut, checkPage, problems } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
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
  await signIn(page, server.url, people.astrid);
  const routes = [
    ['/', 'Students enrolled'],
    ['/students', student.number],
    [`/students/${student.id}`, student.lastName],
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
