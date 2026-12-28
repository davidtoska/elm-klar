// Fleet browser cases of one page that two people use, one after the other: the second gets their own saved
// views and saves only those, also when an answer to the first comes late.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, api, apiSignIn, see, signIn, problems } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/api/health').catch(() => {});
  page = await browser({ waitMs: 30000 });
  await page.send('Network.enable');
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const viewsOf = async cookie => (await api(server.url, cookie, 'GET', '/api/saved-views/orders')).body.views;
const names = async cookie => (await viewsOf(cookie)).map(v => v.name);

// One saved view of the orders each, by name.
async function oneViewEach() {
  const dana = await apiSignIn(server.url, people.dana);
  const bjorn = await apiSignIn(server.url, people.bjorn);
  const made = { v: 1, name: '', rule: { type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field: 'status', operator: 'is', values: ['new'] }] }, note: '', default: false, shared: false, query: { v: 1, search: '', sort: [{ column: 'dueOn', descending: false }], filters: [], page: 1, pageSize: 25 }, key: null, locked: false, layout: null };
  for (const [cookie, name] of [[dana, 'Danas view'], [bjorn, 'Bjorns view']]) {
    assert.equal((await api(server.url, cookie, 'PUT', '/api/saved-views/orders', { views: [{ ...made, name }], default: null })).status, 200);
  }
  return { dana, bjorn };
}

const follow = async path => {
  assert.ok(await page.evaluate(`(() => { const a = document.querySelector('nav a[href="${path}"]'); if (a) a.click(); return !!a; })()`), `the link to ${path}`);
};

// The sign-in form of the page as it stands, without loading it again.
async function signInHere(person) {
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
  await page.text('#sign-in-email', person.email);
  await page.click('input[type=password]');
  await page.evaluate('document.activeElement.select()');
  await page.send('Input.insertText', { text: person.password });
  await page.click('#sign-in');
  await page.wait('!document.querySelector("#sign-in-email")', 'the sign-in form to go');
}

async function openViews() {
  await page.wait('location.pathname === "/orders" && !!document.querySelector("#orders-views-trigger")', 'the views button');
  await page.click('#orders-views-trigger');
  await page.wait('!!document.querySelector("#orders-views-item-0")', 'the saved views');
  return page.evaluate(`document.querySelector('[role=dialog]').innerText`);
}

// Bjorn sees his own view only, saves one more, and Dana's are as they were.
async function bjornsViewsAreHisOwn(cookies, name) {
  const text = await openViews();
  assert.ok(text.includes('Bjorns view') && !text.includes('Danas view'), text);
  assert.ok(await page.evaluate(`(() => { const b = Array.from(document.querySelectorAll('[role=dialog] button')).find(e => /Save current view/.test(e.innerText)); if (b) b.click(); return !!b; })()`), 'the save form');
  await page.wait(`document.activeElement && document.activeElement.id === 'orders-views-name'`, 'the focused name field');
  await page.send('Input.insertText', { text: name });
  await page.wait(`document.getElementById('orders-views-name').value === ${JSON.stringify(name)}`, 'the typed name');
  assert.ok(await page.evaluate(`(() => { const b = Array.from(document.querySelectorAll('[role=dialog] button')).find(e => e.innerText.trim() === 'Save'); if (b) b.click(); return !!b; })()`), 'the Save button');
  for (let i = 0; !(await names(cookies.bjorn)).includes(name); i++) { assert.ok(i < 60, 'the view is saved'); await new Promise(r => setTimeout(r, 250)); }
  assert.deepEqual((await names(cookies.bjorn)).sort(), ['Bjorns view', name].sort());
  assert.deepEqual(await names(cookies.dana), ['Danas view']);
}

// The page hears the first answer to this only when the test lets it go.
const holdFirst = (verb, path) => page.evaluate(`(() => {
    window.__held = [];
    const open = XMLHttpRequest.prototype.open, listen = XMLHttpRequest.prototype.addEventListener;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.asked = method + ' ' + url; return open.call(this, method, url, ...rest); };
    let first = null;
    XMLHttpRequest.prototype.addEventListener = function (type, heard, ...rest) {
      return listen.call(this, type, type !== 'load' ? heard : event => {
        if (String(this.asked) === '${verb} ${path}' && (first ??= this) === this) window.__held.push(() => heard.call(this, event));
        else heard.call(this, event);
      }, ...rest);
    };
  })()`);
const holdViews = () => holdFirst('GET', '/api/saved-views/orders');
const letGo = async () => {
  await page.evaluate('window.__held.forEach(hear => hear())');
  await page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
};

test('another person who signs in after a session that ended gets their own saved views, and saves only those', { timeout: 240000 }, async () => {
  const cookies = await oneViewEach();
  await signIn(page, server.url, people.dana, '/');
  await see(page, 'Orders due today');
  await follow('/orders');
  assert.match(await openViews(), /Danas view/);
  await page.key('Escape');
  await page.send('Network.clearBrowserCookies');
  await follow('/customers');
  await see(page, 'Your session has ended. Sign in again.');
  await signInHere(people.bjorn);
  await follow('/orders');
  await bjornsViewsAreHisOwn(cookies, 'After the end');
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('an answer that was asked for before the sign-out does not reach the next person', { timeout: 240000 }, async () => {
  const cookies = await oneViewEach();
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.dana, '/');
  await see(page, 'Orders due today');
  await holdViews();
  await follow('/orders');
  await page.wait('window.__held.length === 1', 'the held answer');
  await page.click('button[aria-label="Sign out"]');
  await signInHere(people.bjorn);
  assert.match(await openViews(), /Bjorns view/);
  await page.key('Escape');
  await letGo();
  await bjornsViewsAreHisOwn(cookies, 'After the sign-out');
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('a 401 of a session that ended does not end the next one of the same person', { timeout: 240000 }, async () => {
  await oneViewEach();
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.dana, '/');
  await see(page, 'Orders due today');
  await holdViews();
  await page.send('Network.clearBrowserCookies');
  await follow('/orders');
  await see(page, 'Your session has ended. Sign in again.');
  await page.wait('window.__held.length === 1', 'the held 401');
  await signInHere(people.dana);
  await page.wait('!!document.querySelector("#orders-views-trigger")', 'the orders of the new session');
  await letGo();
  assert.equal(await page.evaluate('!!document.querySelector("#sign-in-email")'), false, 'the new session goes on');
  assert.match(await openViews(), /Danas view/); // they were waiting for that answer, and are asked for again
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('the late answer to a sign-out does not throw out the one who has signed in since', { timeout: 240000 }, async () => {
  for (const next of [people.dana, people.bjorn]) {
    await page.send('Network.clearBrowserCookies');
    await signIn(page, server.url, people.dana, '/');
    await see(page, 'Orders due today');
    await holdFirst('DELETE', '/api/session');
    await page.click('button[aria-label="Sign out"]');
    await page.wait('window.__held.length === 1', 'the held answer to the sign-out');
    // the page hears that the session is over from another request first
    await follow('/orders');
    await see(page, 'Your session has ended. Sign in again.');
    await signInHere(next);
    await page.wait('!!document.querySelector("#orders-views-trigger")', 'the orders of the new session');
    await letGo();
    assert.equal(await page.evaluate('!!document.querySelector("#sign-in-email")'), false, `${next.email} is still signed in`);
  }
  assert.deepEqual(problems(page, /status of 401/), []);
});

// The first request of this kind goes to an address the server does not know, so nothing is done.
const refuseFirst = (verb, path) => page.evaluate(`(() => {
    const open = XMLHttpRequest.prototype.open;
    let first = true;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) {
      const hit = first && method === '${verb}' && String(url).endsWith('${path}');
      if (hit) first = false;
      return open.call(this, method, hit ? '/api/nowhere' : url, ...rest);
    };
  })()`);

test('a sign-out or a switch that does not reach the server says so, and the person is still signed in', { timeout: 240000 }, async () => {
  const signedIn = () => page.evaluate("fetch('/api/session').then(r => r.status)");
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.dana, '/');
  await see(page, 'Orders due today');
  await refuseFirst('POST', '/api/demo-session');
  await page.click('button[aria-label="Switch demo user"]');
  await page.evaluate("[...document.querySelectorAll('[role=menuitem]')].find(e => /Ola Hansen/.test(e.innerText)).click()");
  await see(page, 'Could not switch user');
  await refuseFirst('DELETE', '/api/session');
  await page.click('button[aria-label="Sign out"]');
  await see(page, 'You may still be signed in');
  assert.equal(await page.evaluate("document.body.innerText.includes('Could not switch user')"), false, 'one message at a time');
  assert.equal(await page.evaluate("!!document.querySelector('#sign-in-email')"), false);
  assert.equal(await signedIn(), 200);
  await page.click('button[aria-label="Sign out"]');
  await page.wait("!!document.querySelector('#sign-in-email')", 'the sign-in page');
  assert.equal(await signedIn(), 401);
  assert.deepEqual(problems(page, /status of (401|404)/), []);
});

// Another page of the application, without loading it again.
const goTo = path => page.evaluate(`history.pushState({}, '', '${path}'); dispatchEvent(new PopStateEvent('popstate'))`);

test('an answer about one record that comes when another one is open is not shown there', { timeout: 240000 }, async () => {
  const [first, second] = (await api(server.url, await apiSignIn(server.url, people.dana), 'GET', '/api/customers')).body.items;
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.dana, '/');
  await see(page, 'Orders due today');
  await holdFirst('GET', '/api/customers/' + first.id);
  await goTo('/customers/' + first.id);
  await page.wait('window.__held.length === 1', 'the held answer');
  await goTo('/customers/' + second.id);
  await page.wait(`document.querySelector('h1')?.innerText.includes(${JSON.stringify(second.name)})`, 'the second customer');
  await letGo();
  assert.ok((await page.evaluate("document.querySelector('h1').innerText")).includes(second.name), 'the second customer is still shown');
  assert.deepEqual(problems(page, /status of (401|404)/), []);
});

// The server answers a person who never chose a language in the browser's, so the page must be in it too.
test('a person who never chose a language gets the one of the browser, not that of the person before', { timeout: 240000 }, async () => {
  const { userAgent } = await page.send('Browser.getVersion');
  await page.send('Network.setUserAgentOverride', { userAgent, acceptLanguage: 'en-GB' });
  const bjorn = await apiSignIn(server.url, people.bjorn);
  assert.equal((await api(server.url, bjorn, 'PUT', '/api/preferences', { locale: 'nb' })).status, 200);
  const lang = `document.querySelector('h1')?.closest('[lang]').lang`; // of the shell
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.bjorn, '/');
  await page.wait(`${lang} === 'nb'`, 'the page in Norwegian');
  await page.click('button[aria-label="Logg ut"]');
  await signInHere(people.mats);
  assert.equal(await page.evaluate(lang), 'en');
  const mats = await apiSignIn(server.url, people.mats);
  assert.equal((await api(server.url, mats, 'GET', '/api/session')).body.preferences?.locale ?? '', '', 'and nothing was chosen for them');
  assert.equal((await api(server.url, bjorn, 'PUT', '/api/preferences', { locale: 'en' })).status, 200);
});
