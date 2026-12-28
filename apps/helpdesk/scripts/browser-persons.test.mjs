import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, api, sessionCookie, problems } from './server.mjs';

// One page that two people use, one after the other: the second sees nothing of the first, also when
// an answer to the first comes late, and a late answer never ends the session of the one who is here.
let server;
let page;

const ADA = { email: 'agent@helpdesk.test', password: 'helpdesk-agent-1', name: 'Ada Lindqvist', view: 'Adas own view' };
const LEON = { email: 'lead@helpdesk.test', password: 'helpdesk-lead-1', name: 'Leon Berg', view: 'Leons own view' };
const ENDED = 'document.body.innerText.includes("You are signed out")';
const FORM = '!!document.querySelector("#sign-in-submit")';

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 30000 });
  await page.send('Network.enable');
  for (const person of [ADA, LEON]) {
    const cookie = await sessionCookie(server.url, person.email, person.password);
    assert.equal((await api(server.url, cookie, 'POST', '/api/views', { name: person.view, json: '', params: 'status=open', shared: false, pinned: false, version: 0 })).status, 201);
  }
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

// The form as it stands, without loading the page again.
async function signInHere(person) {
  await page.wait(FORM, 'the sign-in form');
  for (const [id, value] of [['sign-in-email', person.email], ['sign-in-password', person.password]]) {
    await page.evaluate(`(() => { const c = document.getElementById('${id}'); c.focus(); c.select(); })()`);
    await page.send('Input.insertText', { text: value });
  }
  await page.click('#sign-in-submit');
  await page.wait(`!document.querySelector("#sign-in-submit") && document.body.innerText.includes(${JSON.stringify(person.name)})`, `${person.name} signed in`);
}

async function start(person) {
  page.errors.length = 0;
  await page.send('Network.clearBrowserCookies');
  await page.send('Page.navigate', { url: server.url + '/customers' });
  await page.wait('document.readyState === "complete"', 'the page to load');
  await signInHere(person);
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'the customers');
}

const follow = async path => assert.ok(await page.evaluate(`(() => { const a = document.querySelector('nav a[href="${path}"]'); if (a) a.click(); return !!a; })()`), `the link to ${path}`);

async function signOut() {
  await page.click('button[aria-label="User menu"], #user-menu-button, #user-menu');
  await page.wait(`!!Array.from(document.querySelectorAll('[role=menuitem]')).find(x => x.textContent.includes('Sign out'))`, 'the sign-out entry');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=menuitem]')).find(x => x.textContent.includes('Sign out')).click()`);
}

// The page of saved views shows this person's own and nothing of the other's.
async function viewsOf(person, other) {
  await page.wait(`location.pathname === "/views" && document.querySelector("main").innerText.includes(${JSON.stringify(person.view)})`, `the views of ${person.name}`);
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
  await start(ADA);
  await follow('/views');
  await viewsOf(ADA, LEON);
  await page.send('Network.clearBrowserCookies');
  await follow('/organisations');
  await page.wait(ENDED, 'the page says that the session is over');
  await signInHere(LEON);
  await follow('/views');
  await viewsOf(LEON, ADA);
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('an answer that was asked for before the sign-out does not reach the next person', { timeout: 120000 }, async () => {
  await start(ADA);
  await holdFirst('GET', '/api/views');
  await follow('/views');
  await page.wait('window.__held.length === 1', 'the held answer');
  await signOut();
  await signInHere(LEON);
  await follow('/views');
  await viewsOf(LEON, ADA);
  await letGo();
  await viewsOf(LEON, ADA);
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('a 401 of a session that ended does not end the next one of the same person', { timeout: 120000 }, async () => {
  await start(ADA);
  await holdFirst('GET', '/api/views');
  await page.send('Network.clearBrowserCookies');
  await follow('/views');
  await page.wait('window.__held.length === 1', 'the held 401');
  // the page hears it from another request: its own next one, or this one
  await page.evaluate(`document.querySelector('nav a[href="/organisations"]')?.click()`);
  await page.wait(ENDED, 'the page says that the session is over');
  await signInHere(ADA);
  await follow('/views');
  await viewsOf(ADA, LEON);
  await letGo();
  assert.equal(await page.evaluate(FORM), false, 'the new session goes on');
  await viewsOf(ADA, LEON);
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('the late answer to a sign-out does not throw out the one who has signed in since', { timeout: 180000 }, async () => {
  for (const [next, other] of [[ADA, LEON], [LEON, ADA]]) {
    await start(ADA);
    await holdFirst('DELETE', '/api/session');
    await signOut();
    await page.wait('window.__held.length === 1', 'the held answer to the sign-out');
    // the page hears that the session is over from another request first: that is a sign-out too, without the notice
    await follow('/organisations');
    await page.wait(FORM, 'the sign-in form');
    assert.equal(await page.evaluate(ENDED), false, 'the person asked for it: no notice');
    await signInHere(next);
    await follow('/views');
    await viewsOf(next, other);
    await letGo();
    assert.equal(await page.evaluate(FORM), false, `${next.name} is still signed in`);
    await viewsOf(next, other);
  }
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('somebody who never chose gets the language of the browser, also after another who chose Norwegian', { timeout: 180000 }, async () => {
  const { userAgent } = await page.send('Browser.getVersion');
  const speaks = acceptLanguage => page.send('Network.setUserAgentOverride', { userAgent, acceptLanguage });
  const cookies = {};
  for (const person of [ADA, LEON]) cookies[person.name] = await sessionCookie(server.url, person.email, person.password);
  assert.equal((await api(server.url, cookies[ADA.name], 'PUT', '/api/preferences', { locale: 'nb', mode: 'dark', density: 'normal' })).status, 200);
  assert.equal((await api(server.url, cookies[LEON.name], 'GET', '/api/session')).body.preferences, null, 'Leon never chose');
  const heading = text => page.wait(`document.querySelector("h1")?.textContent.includes(${JSON.stringify(text)})`, `the heading ${text}`);
  const kept = () => page.evaluate(`(({ locale, mode }) => [locale, mode])(JSON.parse(localStorage.getItem('helpdesk.preferences')))`);
  const refusal = () => page.evaluate(`fetch('/api/tickets/999999').then(r => r.json()).then(b => b.message)`);
  try {
    await speaks('en-GB');
    await start(ADA);
    await heading('Kunder');
    assert.deepEqual(await kept(), ['nb', 'dark']);
    const norwegian = await refusal();
    await start(LEON);
    await heading('Customers');
    assert.deepEqual(await kept(), ['en', 'system'], 'and so has the next sign-in page');
    const english = await refusal();
    assert.notEqual(norwegian, english, 'the server speaks the language of the page to both');
    // and the other way: a Norwegian browser that was left in English
    await speaks('nb-NO');
    await page.send('Page.navigate', { url: server.url + '/customers' });
    await heading('Kunder');
    assert.equal(await refusal(), norwegian);
  } finally {
    await speaks('en-GB');
  }
  assert.deepEqual(problems(page, /status of (401|404)/), []);
});

// Another address of the same page, without loading it again.
const goHere = path => page.evaluate(`history.pushState(null, '', ${JSON.stringify(path)}); dispatchEvent(new PopStateEvent('popstate'))`);

test('a save that is answered after its form was left leaves the next form as it is', { timeout: 240000 }, async () => {
  await start(LEON);
  const [first, second] = [{ path: '/customers/1/edit' }, { path: '/customers/2/edit' }];
  const form = async path => {
    await goHere(path);
    await page.wait(`location.pathname === ${JSON.stringify(path)} && !!document.querySelector('#customer-name')?.value`, `the form at ${path}`);
  };
  const save = () => page.evaluate(`Array.from(document.querySelectorAll('main button')).find(b => /^Save/.test(b.innerText.trim())).click()`);
  await form(first.path);
  await page.text('#customer-name', 'Saved late');
  await page.key('Tab');
  await holdFirst('PUT', '/api/customers/1');
  await save();
  await page.wait('window.__held.length === 1', 'the held answer to the save');
  await goHere('/customers');
  await page.click('button', 'Leave');
  await page.wait(`!document.querySelector('#customer-name')`, 'the page after Leave');
  await form(second.path);
  await page.text('#customer-name', 'Typed meanwhile');
  await page.key('Tab');
  await letGo();
  assert.equal(await page.evaluate('location.pathname'), second.path, 'the person stays');
  assert.equal(await page.evaluate(`document.querySelector('#customer-name').value`), 'Typed meanwhile');
  await goHere('/customers');
  await page.wait(`document.body.innerText.includes('Leave without saving?')`, 'the new form is still unsaved');
  await page.click('button', 'Stay');
  await page.wait(`!document.body.innerText.includes('Leave without saving?')`, 'the question to go');
  await save();
  await page.wait(`location.pathname !== ${JSON.stringify(second.path)}`, 'the second save');
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('a sign-out that fails says that the person is still signed in, and the page stays', { timeout: 120000 }, async () => {
  await start(LEON);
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
  assert.deepEqual(problems(page, /status of 401|ERR_BLOCKED_BY_CLIENT/), []);
});
