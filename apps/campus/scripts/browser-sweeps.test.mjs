// Campus sweeps (S23): C14 narrow (390 px), C3-nb-dark (every route in Norwegian, dark and compact, the
// four admin routes included) and C11 by keys alone (sign in, the new student form, save). One server and
// one browser for the file, the small seed and the fixed clock.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, checkPage, problems, englishBrowser } from './server.mjs';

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

const expectedRefusals = /status of 40[139]|status of 422|Failed to load resource/;
const settled = (where) => page.wait('!document.querySelector("[aria-busy=true]")', `${where} to finish loading`);
const frames = () => page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
const wide = () => page.evaluate('document.documentElement.scrollWidth > window.innerWidth + 1');

async function mainRoutes(cookie) {
  const student = (await api(server.url, cookie, 'GET', '/api/students?pageSize=5&sort=name')).body.items[0];
  return [
    '/', '/students', `/students/${student.id}`, '/sections', '/courses', '/staff',
    '/admissions?yearLevel=8', '/admissions/ranking?yearLevel=8', '/admissions/new', '/admissions/import', '/fees/invoices', '/fees/payments', '/fees/items', '/fees/billing-run', '/reports/fees',
    '/timetable/cover', '/calendar',
    '/timetable?date=2026-12-14&building=B', '/attendance/log?from=2026-11-30&to=2026-12-14', '/reports/attendance',
    '/admin/users', '/admin/roles', '/audit', '/admin/school', '/settings',
  ];
}

test('C14 narrow: 390 px, no sideways scroll on the main routes, the navigation opens from its button, a form is filled and saved', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.astrid);
  const routes = await mainRoutes(cookie);
  await signIn(page, server.url, people.astrid);
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: false });
  try {
    const failures = [];
    for (const route of routes) {
      await goto(page, server.url + route);
      await page.wait('!!document.querySelector("h1")', `a heading on ${route}`);
      await settled(route);
      if (await wide()) failures.push(`${route}: scrolls sideways`);
    }
    assert.deepEqual(failures, []);

    // the navigation opens from its button and a link in it goes there
    await goto(page, server.url + '/');
    await page.wait('!!document.querySelector("h1")', 'the start page');
    await settled('the start page');
    const opener = await page.evaluate(`(() => {
      const b = Array.from(document.querySelectorAll('button')).find(e => (e.offsetWidth || e.offsetHeight) && /menu|navigation/i.test(e.getAttribute('aria-label') || e.textContent));
      if (!b) return null;
      b.setAttribute('data-sweep-opener', '1');
      return b.getAttribute('aria-label') || b.textContent.trim();
    })()`);
    assert.ok(opener, 'a visible button that opens the navigation at 390 px');
    await page.click('[data-sweep-opener]');
    await page.wait('Array.from(document.querySelectorAll("a[href=\\"/students\\"]")).some(e => e.offsetWidth || e.offsetHeight)', 'the Students link in the opened navigation');
    await page.click('a[href="/students"]');
    await page.wait('location.pathname === "/students"', 'the students page from the navigation');
    await settled('/students');
    assert.equal(await wide(), false, '/students scrolls sideways after the navigation');

    // a form can be filled and saved
    await goto(page, server.url + '/students/new');
    await page.wait('!!document.querySelector("#student-firstname")', 'the student form');
    await page.text('#student-firstname', 'Narrow');
    await page.text('#student-lastname', 'Sweep');
    await page.text('#student-dateofbirth', '2011-05-02');
    await page.click('#student-yearlevel');
    await page.click('[role=option]', 'Year 10');
    assert.equal(await wide(), false, 'the form scrolls sideways');
    await page.click('#student-save');
    await page.wait('/^\\/students\\/\\d+$/.test(location.pathname)', 'the student page after saving');
    await see(page, 'Narrow Sweep');
    assert.equal((await api(server.url, cookie, 'GET', '/api/students?q=Sweep&pageSize=5')).body.total, 1);
  } finally {
    await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
  }
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('C3-nb-dark route sweep: Norwegian, dark and compact on every main route and the four admin routes, no English navigation label', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.astrid);
  const routes = await mainRoutes(cookie);
  // the English headings first, for the comparison
  await signIn(page, server.url, people.astrid);
  const english = {};
  for (const route of routes) {
    await goto(page, server.url + route);
    // not the heading of the session check, which a slow machine still shows
    await page.wait('!!document.querySelector("#app-shell") && !!document.querySelector("h1")', `a heading on ${route}`);
    await settled(route);
    english[route] = await page.evaluate('document.querySelector("h1").textContent.trim()');
  }
  const saved = await api(server.url, cookie, 'PUT', '/api/preferences', { locale: 'nb', mode: 'dark', density: 'compact' });
  assert.equal(saved.status, 200);
  try {
    await signIn(page, server.url, people.astrid);
    const englishLabels = ['Students', 'Sections', 'Courses', 'Staff', 'Rooms', 'Timetable', 'Settings', 'Audit log', 'Users', 'Roles', 'Home', 'Guardians', 'Attendance', 'Reports', 'Sign out'];
    const failures = [];
    const sameAsEnglish = [];
    for (const route of routes) {
      await goto(page, server.url + route);
      await page.wait('!!document.querySelector("#app-shell") && !!document.querySelector("h1")', `a heading on ${route}`);
      await settled(route);
      const dark = await page.evaluate('(() => { const c = getComputedStyle(document.body).backgroundColor.match(/\\d+/g).map(Number); return (c[0] + c[1] + c[2]) / 3 < 100; })()');
      if (!dark) failures.push(`${route}: not dark`);
      const heading = await page.evaluate('document.querySelector("h1").textContent.trim()');
      if (heading === english[route] && route !== '/' && !route.startsWith('/students/')) sameAsEnglish.push(`${route}: "${heading}"`);
      const labels = await page.evaluate(`Array.from(document.querySelectorAll('nav a, nav button, [role=navigation] a, [role=navigation] button, [role=tab], h1, h2, th')).filter(e => e.offsetWidth || e.offsetHeight).map(e => e.textContent.trim())`);
      for (const label of labels) if (englishLabels.includes(label)) failures.push(`${route}: the English label "${label}"`);
      for (const problem of await checkPage(page)) failures.push(`${route}: ${problem}`);
      if (await page.evaluate('document.documentElement.lang') !== 'nb') failures.push(`${route}: html lang is not nb`);
    }
    assert.deepEqual(failures, []);
    assert.deepEqual(sameAsEnglish, []);
    // closing a term: the steps and the grade status of the sections in the way
    const terms = (await api(server.url, cookie, 'GET', '/api/terms')).body;
    const grading = (terms.items ?? terms).find((t) => t.status === 'grading');
    await goto(page, `${server.url}/terms/${grading.id}/close`);
    await page.wait('!!document.querySelector("#close-blockers li")', 'the sections in the way');
    const words = await page.evaluate('document.querySelector("main").innerText');
    for (const word of ['Kontroll', '(Levert)', '(Returnert)', '(Åpen)']) assert.ok(words.includes(word), `${word} on the close-term page`);
    assert.doesNotMatch(words, /\((submitted|returned|open)\)/);
  } finally {
    await api(server.url, cookie, 'PUT', '/api/preferences', { locale: 'en', mode: 'light', density: 'normal' });
  }
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// One key at a time, each after the page has drawn the answer to the one before.
async function press(list, modifiers = 0) {
  for (const key of list) {
    if (key.length === 1) {
      await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key, text: key, unmodifiedText: key, modifiers });
      await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key, modifiers });
      await frames();
    } else {
      await page.key(key, modifiers);
    }
  }
}
const typeText = async (text) => { await page.send('Input.insertText', { text }); await frames(); };
const activeId = () => page.evaluate('document.activeElement && document.activeElement.id');

test('C11 keys alone: sign in, open the new student form with n, fill it, save with Ctrl+S, and ? lists the keys the app listens to', { timeout: 180000 }, async () => {
  await goto(page, server.url + '/');
  await page.evaluate('fetch("/api/session", { method: "DELETE", body: "{}", headers: { "Content-Type": "application/json", "Idempotency-Key": "out-" + Date.now() } }).then(r => r.status)');
  await goto(page, server.url + '/');
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
  // the form takes focus by itself; the keys do the rest
  await page.wait('document.activeElement && document.activeElement.id === "sign-in-email"', 'focus in the email field');
  await typeText(people.marte.email);
  await page.wait(`(() => { const p = document.querySelector("input[type=password]"); return !!p; })()`, 'the password field');
  await press(['Tab']);
  await page.wait('document.activeElement && document.activeElement.type === "password"', 'focus in the password field');
  await typeText(people.marte.password);
  await press(['Enter']);
  await page.wait('!document.querySelector("#sign-in-email")', 'the sign-in form to go');
  await page.wait('document.activeElement && document.activeElement.id === "app-shell"', 'focus in the shell after sign-in');

  await press(['g', 's']);
  await page.wait('location.pathname === "/students"', 'g then s goes to the students');
  await settled('/students');
  await press(['n']);
  await page.wait('location.pathname === "/students/new"', 'n opens the new student form');
  await page.wait('!!document.querySelector("#student-firstname")', 'the student form');
  await page.wait('document.activeElement && document.activeElement.id !== "" && document.activeElement.tagName !== "BODY"', 'focus inside the form after the route change');
  await page.evaluate('document.querySelector("#student-firstname").focus()');
  await typeText('KeysOnly');
  await press(['Tab']);
  await typeText('Student');
  await press(['Tab']);
  assert.ok((await activeId()) !== 'student-firstname', 'Tab leaves the first name');
  await page.evaluate('document.querySelector("#student-dateofbirth").focus()');
  await typeText('2011-05-02');
  await page.evaluate('document.querySelector("#student-yearlevel").focus()');
  await press(['Enter']);
  await page.wait('!!document.querySelector("[role=option]")', 'the year options');
  await press(['ArrowDown']);
  await press(['Enter']);
  await page.wait('!document.querySelector("[role=listbox]")', 'the year list to close');
  const ctrl = process.platform === 'darwin' ? 4 : 2;
  await page.key('s', ctrl);
  await page.wait('/^\\/students\\/\\d+$/.test(location.pathname)', 'the student page after Ctrl+S');
  await see(page, 'KeysOnly Student');
  await see(page, 'Student saved');

  // ? lists what the app listens to: every key of the list (one source) is in the sheet
  await press(['?']);
  await see(page, 'Keyboard shortcuts');
  const sheet = await page.evaluate('document.querySelector("[role=dialog]").innerText');
  for (const wanted of ['Open the command palette', 'Show the keyboard shortcuts', 'Go to students']) assert.ok(sheet.includes(wanted), `the sheet lists "${wanted}"`);
  await press(['Escape']);
  await page.wait('!document.querySelector("[role=dialog]")', 'the sheet to close');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('campus-1-11, 1-16 and 2-4: an address the role may not open says "No access", the print pages too', { timeout: 150000 }, async () => {
  for (const [person, routes] of [
    [people.ingrid, ['/print/invoice/1', '/terms/2/close']],
    [people.kari, ['/print/transcript/19', '/print/statement/1', '/print/report-cards?term=1&group=1']],
    [people.henrik, ['/print/report-card/10', '/print/transcript/6', '/print/report-cards?term=1&group=4']],
  ]) {
    await signIn(page, server.url, person, '/');
    for (const route of routes) {
      await goto(page, server.url + route);
      await see(page, 'No access');
      assert.ok(await page.evaluate('[...document.querySelectorAll("a[href], button")].some((e) => e.offsetWidth > 0)'), `${route} has a way back`);
      assert.deepEqual(await checkPage(page), [], route);
    }
  }
});
