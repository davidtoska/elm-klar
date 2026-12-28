// One page that two people use, one after the other: the second sees nothing of the first, also when
// an answer to the first comes late, and a late answer never ends the session of the one who is here.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, goto, problems } from './server.mjs';

let server;
let page;

const MIA = { ...people.mia, view: 'Only Mia wants this' };
const IVAR = { ...people.ivar, view: 'Only Ivar wants this' };
const FORM = '!!document.querySelector("#login-email")';
const refusals = /status of 401|Failed to load resource/;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 30000 });
  await page.send('Network.enable');
  for (const person of [MIA, IVAR]) {
    const cookie = await apiSignIn(server.url, person);
    assert.equal((await api(server.url, cookie, 'POST', '/api/views', { name: person.view, json: { type: 'task' } })).status, 201);
  }
}, { timeout: 560000 });

after(async () => {
  await page?.close();
  await server?.close();
}, { timeout: 120000 });

// The form as it stands, without loading the page again.
async function signInHere(person) {
  await page.wait(FORM, 'the sign-in form');
  await page.text('#login-email', person.email);
  await page.evaluate(`(() => { const c = document.querySelector('input[type=password]'); c.focus(); c.select(); })()`);
  await page.send('Input.insertText', { text: person.password });
  await page.click('#sign-in');
  await page.wait('!document.querySelector("#login-email") && !!document.querySelector("nav")', `${person.name} signed in`);
}

async function start(person) {
  page.errors.length = 0;
  await page.send('Network.clearBrowserCookies');
  await goto(page, server.url + '/issues');
  await signInHere(person);
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'the issues');
}

const follow = async path => assert.ok(await page.evaluate(`(() => { const a = document.querySelector('nav a[href="${path}"]'); if (a) a.click(); return !!a; })()`), `the link to ${path}`);
const signOut = () => page.click('button', 'Sign out');

// The page of saved views shows this person's own and nothing of the other's, and so does the navigation.
async function viewsOf(person, other) {
  await page.wait(`location.pathname === "/views" && document.querySelector("main").innerText.includes(${JSON.stringify(person.view)})`, `the views of ${person.name}`);
  await page.wait(`document.querySelector("nav").innerText.includes(${JSON.stringify(person.view)})`, `the views of ${person.name} in the navigation`);
  assert.ok(!(await page.evaluate('document.body.innerText')).includes(other.view), `nothing of ${other.name}`);
}

// The page hears the first answer to this only when the test lets it go.
const holdFirst = (verb, path) => page.evaluate(`(() => {
    window.__held = [];
    const open = XMLHttpRequest.prototype.open, listen = XMLHttpRequest.prototype.addEventListener;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.asked = method + ' ' + url; return open.call(this, method, url, ...rest); };
    let first = null;
    XMLHttpRequest.prototype.addEventListener = function (type, heard, ...rest) {
      return listen.call(this, type, type !== 'load' ? heard : event => {
        if (this.asked === '${verb} ${path}' && (first ??= this) === this) window.__held.push(() => heard.call(this, event));
        else heard.call(this, event);
      }, ...rest);
    };
  })()`);

const letGo = async () => {
  await page.evaluate('window.__held.forEach(hear => hear())');
  await page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
};

test('another person who signs in after a session that ended sees nothing of the one before', { timeout: 120000 }, async () => {
  await start(MIA);
  await follow('/views');
  await viewsOf(MIA, IVAR);
  await page.send('Network.clearBrowserCookies');
  await follow('/projects');
  await signInHere(IVAR);
  await follow('/views');
  await viewsOf(IVAR, MIA);
  assert.deepEqual(problems(page, refusals), []);
});

test('an answer that was asked for before the sign-out does not reach the next person', { timeout: 120000 }, async () => {
  await start(MIA);
  await holdFirst('GET', '/api/views');
  await follow('/views');
  await page.wait('window.__held.length === 1', 'the held answer');
  await signOut();
  await signInHere(IVAR);
  await viewsOf(IVAR, MIA);
  await letGo();
  await viewsOf(IVAR, MIA);
  assert.deepEqual(problems(page, refusals), []);
});

test('a 401 of a session that ended does not end the next one of the same person', { timeout: 120000 }, async () => {
  await start(MIA);
  await holdFirst('GET', '/api/views');
  await page.send('Network.clearBrowserCookies');
  await follow('/views');
  await page.wait('window.__held.length === 1', 'the held 401');
  // the page hears it from another request
  await page.evaluate(`document.querySelector('nav a[href="/projects"]')?.click()`);
  await signInHere(MIA);
  await follow('/views');
  await viewsOf(MIA, IVAR);
  await letGo();
  assert.equal(await page.evaluate(FORM), false, 'the new session goes on');
  await viewsOf(MIA, IVAR);
  assert.deepEqual(problems(page, refusals), []);
});

test('the late answer to a sign-out does not throw out the one who has signed in since', { timeout: 180000 }, async () => {
  for (const [next, other] of [[MIA, IVAR], [IVAR, MIA]]) {
    await start(MIA);
    await holdFirst('DELETE', '/api/session');
    await signOut();
    await page.wait('window.__held.length === 1', 'the held answer to the sign-out');
    // the page hears that the session is over from another request first
    await follow('/projects');
    await signInHere(next);
    await follow('/views');
    await viewsOf(next, other);
    await letGo();
    assert.equal(await page.evaluate(FORM), false, `${next.name} is still signed in`);
    await viewsOf(next, other);
  }
  assert.deepEqual(problems(page, refusals), []);
});

// The server answers a person who never chose a language in the browser's, so the page must be in it too.
test('a person who never chose a language gets the one of the browser, not that of the person before', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, MIA);
  assert.equal((await api(server.url, cookie, 'PUT', '/api/preferences', { locale: 'nb' })).status, 200);
  const lang = 'document.documentElement.lang';
  await start(MIA);
  assert.equal(await page.evaluate(lang), 'nb');
  await page.click('button', 'Logg ut');
  await signInHere(people.ada);
  assert.equal(await page.evaluate(lang), 'en');
  await follow('/projects');
  await page.wait('location.pathname === "/projects"', 'the projects');
  assert.equal((await api(server.url, cookie, 'PUT', '/api/preferences', { locale: 'en' })).status, 200);
  assert.deepEqual(problems(page, refusals), []);
});

// `navigator.language` is the first of the browser's languages, and the server reads the first of Accept-Language.
test('the page and the server read the same language out of the list of a browser', { timeout: 180000 }, async () => {
  const { userAgent } = await page.send('Browser.getVersion');
  const use = acceptLanguage => page.send('Network.setUserAgentOverride', { userAgent, acceptLanguage });
  const lists = [];
  try {
    for (const list of ['fr-FR,nb-NO,en', 'nb-NO,fr-FR,en', 'nn-NO,en', 'en-GB,nb-NO']) {
      await use(list);
      await page.evaluate('localStorage.clear()');
      await start(IVAR); // who never chose a language
      const [shown, refusal] = await page.evaluate(`fetch('/api/issue-keys/NONE-1').then(r => Promise.all([document.documentElement.lang, r.json().then(b => b.message)]))`);
      lists.push([list, shown, /finnes ikke|Fant ikke/.test(refusal) ? 'nb' : refusal]);
    }
  } finally { await use('en-GB'); }
  assert.deepEqual(lists.map(([list, shown]) => [list, shown]), [['fr-FR,nb-NO,en', 'en'], ['nb-NO,fr-FR,en', 'nb'], ['nn-NO,en', 'nb'], ['en-GB,nb-NO', 'en']]);
  for (const [list, shown, said] of lists) assert.equal(said === 'nb', shown === 'nb', `${list}: the page is ${shown} and the server says ${said}`);
  assert.deepEqual(problems(page, refusals), []);
});

// Another address of the same page, without loading it again.
const goHere = path => page.evaluate(`history.pushState(null, '', ${JSON.stringify(path)}); dispatchEvent(new PopStateEvent('popstate'))`);

test('a save that is answered after its form was left leaves the next form as it is', { timeout: 240000 }, async () => {
  await start(MIA);
  const issues = (await api(server.url, await apiSignIn(server.url, MIA), 'GET', '/api/issues?pageSize=5')).body.items;
  const [first, second] = issues.map(i => ({ id: i.id, path: `/issues/${i.key}/edit` }));
  const form = async path => {
    await goHere(path);
    await page.wait(`location.pathname === ${JSON.stringify(path)} && !!document.querySelector('#issue-title')?.value`, `the form at ${path}`);
  };
  const save = () => page.evaluate(`document.querySelector('#issue-save').click()`);
  await form(first.path);
  const before = await page.evaluate(`document.querySelector('#issue-title').value`);
  await page.text('#issue-title', before + ' A');
  await page.key('Tab');
  await holdFirst('PUT', `/api/issues/${first.id}`);
  await save();
  await page.wait('window.__held.length === 1', 'the held answer to the save');
  await goHere('/projects');
  await page.click('button', 'Leave');
  await page.wait(`!document.querySelector('#issue-title')`, 'the page after Leave');
  await form(second.path);
  await page.text('#issue-title', 'Typed meanwhile');
  await page.key('Tab');
  await letGo();
  assert.equal(await page.evaluate('location.pathname'), second.path, 'the person stays');
  assert.equal(await page.evaluate(`document.querySelector('#issue-title').value`), 'Typed meanwhile');
  await goHere('/projects');
  await page.wait(`document.body.innerText.includes('Leave without saving?')`, 'the new form is still unsaved');
  await page.click('button', 'Stay');
  await page.wait(`!document.body.innerText.includes('Leave without saving?')`, 'the question to go');
  await save();
  await page.wait(`location.pathname !== ${JSON.stringify(second.path)}`, 'the second save');
  assert.deepEqual(problems(page, refusals), []);
});

test('a sign-out that fails says that the person is still signed in, and the page stays', { timeout: 120000 }, async () => {
  await start(MIA);
  await page.send('Network.setBlockedURLs', { urls: ['*/api/session*'] });
  try {
    await signOut();
    await page.wait('document.body.innerText.includes("You are still signed in.")', 'the reason');
    assert.equal(await page.evaluate(FORM), false, 'the page stays');
  } finally {
    await page.send('Network.setBlockedURLs', { urls: [] });
  }
  await signOut();
  await page.wait(FORM, 'the sign-in form');
  assert.deepEqual(problems(page, refusals), []);
});

test('choices that the server did not take are told, and so is a switch that goes back', { timeout: 120000 }, async () => {
  await start(MIA);
  await goHere('/settings/notifications');
  const kind = 'document.querySelector("#kind-comment")';
  const on = `(${kind}.getAttribute('aria-checked') ?? String(${kind}.checked))`;
  await page.wait(`!!${kind}`, 'the kinds of notification');
  const was = await page.evaluate(on);
  await page.send('Network.setBlockedURLs', { urls: ['*/api/notification-settings*', '*/api/preferences*'] });
  try {
    await page.click('#kind-comment');
    await page.wait('/was not changed\\./.test(document.body.innerText)', 'why the switch went back');
    assert.equal(await page.evaluate(on), was);
    await goHere('/settings');
    await page.click('label, button, span', 'Dark');
    await page.wait('document.body.innerText.includes("Your choices were not saved.")', 'why the choice is not kept');
  } finally {
    await page.send('Network.setBlockedURLs', { urls: [] });
  }
  assert.deepEqual(problems(page, refusals), []);
});
