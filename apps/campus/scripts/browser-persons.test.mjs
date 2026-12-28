// One page that two people use, one after the other: the second gets their own saved views and saves only those,
// also when an answer to the first comes late. And the bell: what is marked and removed is so on the server.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, api, apiSignIn, see, signIn, problems, englishBrowser } from './server.mjs';

let server, page;
before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 30000 });
  await englishBrowser(page);
}, { timeout: 300000 });
after(async () => {
  await page?.close();
  await server?.close();
});

const clean = () => assert.deepEqual(problems(page, /status of 401|status of 503|Failed to load resource/), []);
const names = async (cookie) => (await api(server.url, cookie, 'GET', '/api/saved-views/students')).body.views.map((v) => v.name);

// One saved view of the students each, by name.
async function oneViewEach() {
  const astrid = await apiSignIn(server.url, people.astrid);
  const marte = await apiSignIn(server.url, people.marte);
  const made = { v: 1, name: '', rule: { type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field: 'status', operator: 'is', values: ['active'] }] }, note: '', default: false, shared: false, query: { v: 1, search: '', sort: [], filters: [], page: 1, pageSize: 25 }, key: null, locked: false, layout: null };
  for (const [cookie, name] of [[astrid, 'Astrids view'], [marte, 'Martes view']]) {
    assert.equal((await api(server.url, cookie, 'PUT', '/api/saved-views/students', { views: [{ ...made, name }], default: null })).status, 200);
  }
  return { astrid, marte };
}

const follow = async (path) => assert.ok(await page.evaluate(`(() => { const a = document.querySelector('nav a[href="${path}"]'); if (a) a.click(); return !!a; })()`), `the link to ${path}`);

async function pressSignOut() {
  await page.click('button[aria-label="User menu"]');
  await page.click('[role=menuitem]', 'Sign out');
}

// The sign-in form of the page as it stands, without loading it again.
async function signInHere(person) {
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
  await page.text('#sign-in-email', person.email);
  await page.click('input[type=password]');
  await page.evaluate('document.activeElement.select()');
  await page.send('Input.insertText', { text: person.password });
  await page.click('#sign-in-submit');
  await page.wait('!document.querySelector("#sign-in-email")', 'the sign-in form to go');
}

async function openViews() {
  await page.wait('location.pathname === "/students" && !!document.querySelector("#student-views-trigger")', 'the views button');
  await page.click('#student-views-trigger');
  await page.wait('!!document.querySelector("#student-views-item-0")', 'the saved views');
  return page.evaluate(`document.querySelector('[role=dialog]').innerText`);
}

// Marte sees her own view only, saves one more, and Astrid's are as they were.
async function martesViewsAreHerOwn(cookies, name) {
  const text = await openViews();
  assert.ok(text.includes('Martes view') && !text.includes('Astrids view'), text);
  assert.ok(await page.evaluate(`(() => { const b = Array.from(document.querySelectorAll('[role=dialog] button')).find(e => /Save current view/.test(e.innerText)); if (b) b.click(); return !!b; })()`), 'the save form');
  await page.wait(`document.activeElement && document.activeElement.id === 'student-views-name'`, 'the focused name field');
  await page.send('Input.insertText', { text: name });
  await page.wait(`document.getElementById('student-views-name').value === ${JSON.stringify(name)}`, 'the typed name');
  await page.key('Enter');
  for (let i = 0; !(await names(cookies.marte)).includes(name); i++) { assert.ok(i < 60, 'the view is saved'); await new Promise((r) => setTimeout(r, 250)); }
  assert.deepEqual((await names(cookies.marte)).sort(), ['Martes view', name].sort());
  assert.deepEqual(await names(cookies.astrid), ['Astrids view']);
}

// The page hears the first answer to this only when the test lets it go.
const holdFirst = (verb, path) => page.evaluate(`(() => {
    window.__held = [];
    const open = XMLHttpRequest.prototype.open, listen = XMLHttpRequest.prototype.addEventListener;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.asked = method + ' ' + url; return open.call(this, method, url, ...rest); };
    let first = null;
    XMLHttpRequest.prototype.addEventListener = function (type, heard, ...rest) {
      return listen.call(this, type, type !== 'load' ? heard : event => {
        if (String(this.asked).startsWith('${verb} ${path}') && (first ??= this) === this) window.__held.push(() => heard.call(this, event));
        else heard.call(this, event);
      }, ...rest);
    };
  })()`);
const holdViews = () => holdFirst('GET', '/api/saved-views/students');
const letGo = async () => {
  await page.evaluate('window.__held.forEach(hear => hear())');
  await page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
};
const isSignedIn = async (who) => assert.equal(await page.evaluate('!!document.querySelector("#sign-in-email")'), false, `${who} is still signed in`);

test('another person who signs in after a session that ended gets their own saved views, and saves only those', { timeout: 240000 }, async () => {
  const cookies = await oneViewEach();
  await signIn(page, server.url, people.astrid, '/students');
  assert.match(await openViews(), /Astrids view/);
  await page.key('Escape');
  await page.send('Network.clearBrowserCookies');
  await follow('/courses');
  await see(page, 'Your session has ended. Sign in again.');
  await signInHere(people.marte);
  await follow('/students');
  await martesViewsAreHerOwn(cookies, 'After the end');
  clean();
});

test('an answer that was asked for before the sign-out does not reach the next person', { timeout: 240000 }, async () => {
  const cookies = await oneViewEach();
  await signIn(page, server.url, people.astrid, '/courses');
  await page.wait('!!document.querySelector("h1")', 'the courses');
  await holdViews();
  await follow('/students');
  await page.wait('window.__held.length === 1', 'the held answer');
  await pressSignOut();
  await signInHere(people.marte);
  assert.match(await openViews(), /Martes view/);
  await page.key('Escape');
  await letGo();
  await martesViewsAreHerOwn(cookies, 'After the sign-out');
  clean();
});

test('a 401 of a session that ended does not end the next one of the same person', { timeout: 240000 }, async () => {
  await oneViewEach();
  await signIn(page, server.url, people.astrid, '/courses');
  await page.wait('!!document.querySelector("h1")', 'the courses');
  await holdViews();
  await page.send('Network.clearBrowserCookies');
  await follow('/students');
  await see(page, 'Your session has ended. Sign in again.');
  await page.wait('window.__held.length === 1', 'the held 401');
  await signInHere(people.astrid);
  await page.wait('!!document.querySelector("#student-views-trigger")', 'the students of the new session');
  await letGo();
  await isSignedIn('Astrid');
  assert.match(await openViews(), /Astrids view/);
  clean();
});

test('the late answer to a sign-out does not throw out the one who has signed in since', { timeout: 240000 }, async () => {
  for (const next of [people.astrid, people.marte]) {
    await signIn(page, server.url, people.astrid, '/courses');
    await page.wait('!!document.querySelector("h1")', 'the courses');
    await holdFirst('DELETE', '/api/session');
    await pressSignOut();
    await page.wait('window.__held.length === 1', 'the held answer to the sign-out');
    // the page hears that the session is over from another request first, which is what was asked for: no "has ended"
    await follow('/students');
    await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
    assert.equal(await page.evaluate('document.body.innerText.includes("Your session has ended")'), false);
    await signInHere(next);
    await page.wait('!!document.querySelector("#student-views-trigger")', 'the students of the new session');
    await letGo();
    await isSignedIn(next.name);
  }
  clean();
});

test('the draft of a student form is there for the same person after the session ended, and not for another', { timeout: 240000 }, async () => {
  for (const [next, kept] of [[people.astrid, true], [people.marte, false]]) {
    await signIn(page, server.url, people.astrid, '/students/new');
    await page.wait('!!document.querySelector("#student-firstname")', 'the student form');
    await page.text('#student-firstname', 'Unsaved');
    await page.text('#student-lastname', 'Draft');
    await page.send('Network.clearBrowserCookies');
    await page.click('#student-save');
    // the form may refuse the missing fields first: the bell's poll hears the end of the session at the latest
    await see(page, 'Your session has ended. Sign in again.');
    await signInHere(next);
    await page.wait('!!document.querySelector("#student-firstname")', 'the student form again');
    assert.equal(await page.evaluate('document.querySelector("#student-firstname").value'), kept ? 'Unsaved' : '');
  }
  clean();
});

test('the bell: read and removed is so on the server, and a removal that failed is not', { timeout: 240000 }, async () => {
  const ingrid = await apiSignIn(server.url, people.ingrid);
  const marte = await apiSignIn(server.url, people.marte);
  const bell = async () => (await api(server.url, ingrid, 'GET', '/api/notifications')).body;
  const due = (await api(server.url, ingrid, 'GET', '/api/my-day')).body.items.filter((l) => l.state === 'missing').slice(0, 1);
  assert.equal(due.length, 1, 'a lesson without a register');
  await signIn(page, server.url, people.ingrid, '/');
  await page.wait('!!document.querySelector("#bell-button")', 'the bell');
  assert.equal((await api(server.url, marte, 'POST', '/api/attendance/remind', { lessonIds: due.map((l) => l.id) })).body.reminded, 1);
  await page.wait(`document.querySelector('#bell-unread')?.innerText.includes('1')`, 'the bell to show 1');
  await page.click('#bell-button');
  await page.wait(`document.querySelector('#bell-center')?.innerText.includes('Register missing: ${due[0].section}')`, 'the words of the reminder');
  const button = (label) => page.evaluate(`(() => { const b = [...document.querySelectorAll('#bell-center button')].find(e => (e.getAttribute('aria-label') ?? e.innerText).includes(${JSON.stringify(label)})); if (b) b.click(); return !!b; })()`);
  assert.ok(await button('Mark loaded as read'), 'Mark loaded as read');
  await page.wait(`!/[1-9]/.test(document.querySelector('#bell-unread')?.innerText ?? '')`, 'nothing unread');
  assert.deepEqual([(await bell()).unread, (await bell()).items.length], [0, 1]);
  // one removal is lost on the way: the reminder stays, the list is not called old, and the bell says that it is not certain
  await page.evaluate(`(() => { const send = XMLHttpRequest.prototype.send, open = XMLHttpRequest.prototype.open; let lost = false;
    XMLHttpRequest.prototype.open = function (m, u, ...rest) { this.to = u; return open.call(this, m, u, ...rest); };
    XMLHttpRequest.prototype.send = function (...args) { if (!lost && String(this.to).includes('/notifications/dismiss')) { lost = true; setTimeout(() => this.dispatchEvent(new Event('error')), 0); return; } return send.apply(this, args); }; })()`);
  assert.ok(await button('Dismiss'), 'the button that removes');
  const told = `[...document.querySelectorAll('[role=alert]')].some(e => e.innerText.includes('It is not certain that the notifications were changed') && e.innerText.includes('could not be reached'))`;
  await page.wait(told, 'the words of the failure');
  assert.equal(await page.evaluate(`document.querySelectorAll('#bell-center li').length`), 1, 'the reminder is still shown');
  assert.doesNotMatch(await page.evaluate(`document.querySelector('#bell-center').innerText`), /Refresh failed|Old data|Can't reach/);
  assert.equal((await bell()).items.length, 1);
  assert.ok(await button('Dismiss'), 'the button again');
  for (let i = 0; (await bell()).items.length; i++) { assert.ok(i < 60, 'the reminder is gone'); await new Promise((r) => setTimeout(r, 250)); }
  await page.wait(`!document.querySelector('#bell-center li') && !${told}`, 'the empty list, and no alert');
  clean();
});

test('somebody who never chose gets the language of the browser, also after another who chose Norwegian', { timeout: 240000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  assert.equal((await api(server.url, astrid, 'PUT', '/api/preferences', { locale: 'nb', mode: 'dark', density: 'normal' })).status, 200);
  assert.equal((await api(server.url, await apiSignIn(server.url, people.marte), 'GET', '/api/session')).body.preferences, null, 'Marte never chose');
  // what the page shows, what it keeps for the next visit, and what the server says to what the page asks
  const look = () => page.evaluate(`({ lang: document.documentElement.lang, kept: JSON.parse(localStorage.getItem('campus.preferences')) })`);
  const signOutLink = () => page.wait('!!document.querySelector("nav a[href=\\"/students\\"]")', 'the signed-in page');
  await page.send('Network.clearBrowserCookies');
  await page.navigate(server.url + '/');
  await signInHere(people.astrid);
  await signOutLink();
  await see(page, 'Elever');
  assert.equal((await look()).lang, 'nb');
  await page.send('Network.clearBrowserCookies');
  await page.navigate(server.url + '/');
  await signInHere(people.marte);
  await signOutLink();
  await page.wait(`document.querySelector('nav').innerText.includes('Students')`, 'the page in English');
  const now = await look();
  assert.deepEqual([now.lang, now.kept.locale, now.kept.mode], ['en', 'en', 'light']);
  // and the other way: a Norwegian browser that was left in English
  const { userAgent } = await page.send('Browser.getVersion');
  await page.send('Network.setUserAgentOverride', { userAgent, acceptLanguage: 'nb-NO' });
  try {
    await page.navigate(server.url + '/');
    await signOutLink();
    await page.wait(`document.querySelector('nav').innerText.includes('Elever')`, 'the page in Norwegian');
    const said = await page.evaluate(`fetch('/api/students/999999').then(r => r.json()).then(b => b.message)`);
    assert.match(said, /ikke/, 'as the server says it');
  } finally {
    await englishBrowser(page);
  }
  clean();
});

// Another address of the same page, without loading it again.
const goHere = path => page.evaluate(`history.pushState(null, '', ${JSON.stringify(path)}); dispatchEvent(new PopStateEvent('popstate'))`);

// An earlier case left Astrid in Norwegian.
const astridInEnglish = async () => {
  const cookie = await apiSignIn(server.url, people.astrid);
  assert.equal((await api(server.url, cookie, 'PUT', '/api/preferences', { locale: 'en', mode: 'light', density: 'normal' })).status, 200);
  return cookie;
};

test('a save that is answered after its form was left leaves the next form as it is', { timeout: 240000 }, async () => {
  const courses = (await api(server.url, await astridInEnglish(), 'GET', '/api/courses?pageSize=5')).body.items;
  const [first, second] = courses.map((c) => ({ id: c.id, path: `/courses/${c.id}/edit` }));
  await signIn(page, server.url, people.astrid, '/courses');
  const form = async path => {
    await goHere(path);
    await page.wait(`location.pathname === ${JSON.stringify(path)} && !!document.querySelector('#course-title')?.value`, `the form at ${path}`);
  };
  const save = () => page.evaluate(`document.querySelector('#course-save').click()`);
  await form(first.path);
  const before = await page.evaluate(`document.querySelector('#course-title').value`);
  await page.text('#course-title', before + ' A');
  await page.key('Tab');
  await holdFirst('PUT', `/api/courses/${first.id}`);
  await save();
  await page.wait('window.__held.length === 1', 'the held answer to the save');
  await goHere('/courses');
  await page.click('button', 'Leave');
  await page.wait(`!document.querySelector('#course-title')`, 'the page after Leave');
  await form(second.path);
  await page.text('#course-title', 'Typed meanwhile');
  await page.key('Tab');
  await letGo();
  assert.equal(await page.evaluate('location.pathname'), second.path, 'the person stays');
  assert.equal(await page.evaluate(`document.querySelector('#course-title').value`), 'Typed meanwhile');
  await goHere('/courses');
  await page.wait(`document.body.innerText.includes('Leave without saving?')`, 'the new form is still unsaved');
  await page.click('button', 'Stay');
  await page.wait(`!document.body.innerText.includes('Leave without saving?')`, 'the question to go');
  await save();
  await page.wait(`location.pathname !== ${JSON.stringify(second.path)}`, 'the second save');
  clean();
});

test('a sign-out that fails says that the person is still signed in, and the page stays', { timeout: 120000 }, async () => {
  await astridInEnglish();
  await signIn(page, server.url, people.astrid, '/courses');
  await page.wait('!!document.querySelector("h1")', 'the courses');
  await page.send('Network.enable');
  await page.send('Network.setBlockedURLs', { urls: ['*/api/session*'] });
  try {
    await pressSignOut();
    await see(page, 'You are still signed in');
    await isSignedIn('Astrid');
  } finally {
    await page.send('Network.setBlockedURLs', { urls: [] });
  }
  await pressSignOut();
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
  clean();
});
