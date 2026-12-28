// Two people in one window: what the first one had (the saved views, the inbox, an answer on its way) must be neither
// shown to nor saved by the next.
import test, { after, before, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { DatabaseSync } from 'node:sqlite';
import { browser } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';
import { steps } from './steps.mjs';

let app;
let page;
let s;

before(async () => {
  app = await startPulse();
  page = await browser({ waitMs: 20000 });
  s = steps(app, page);
});

beforeEach(() => { page.errors.length = 0; });

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

const AISHA = { role: 'engineer', email: 'aisha.rahman@brygga.example', password: 'pulse-engineer-1', view: 'Aishas view' };
const MARCUS = { role: 'lead', email: 'marcus.lindqvist@brygga.example', password: 'pulse-lead-1', view: 'Marcus view' };

const viewsOf = async (call) => ((await call('GET', '/saved-views/incidents')).body.views ?? []).map((v) => v.name);
const names = `Array.from(document.querySelectorAll('[id^="incidents-views-item-"]')).map(e => e.innerText).join(' | ')`;

async function settled(count) {
  await page.wait(`location.pathname === '/incidents' && !!document.querySelector('#incidents-views-trigger') && document.querySelectorAll('tbody tr').length > 0`, 'the incidents');
  await page.click('#incidents-views-trigger');
  await page.wait(`document.querySelectorAll('[id^="incidents-views-item-"]').length >= ${count}`, `${count} views in the menu`);
  const all = await page.evaluate(names);
  await page.key('Escape');
  return all;
}

async function saveView(name) {
  await page.click('#incidents-views-trigger');
  await page.click('#incidents-views-save');
  await page.text('#incidents-views-name', name);
  await page.key('Enter');
}

async function until(read, wanted) {
  for (let i = 0; i < 100 && JSON.stringify(await read()) !== JSON.stringify(wanted); i++) await new Promise((r) => setTimeout(r, 100));
  assert.deepEqual(await read(), wanted);
}

// The form of the page itself: nothing is loaded again.
async function signInHere({ email, password }) {
  await page.wait(`!!document.querySelector('#sign-in-email')`, 'the sign-in form');
  await page.text('#sign-in-email', email);
  await page.text('#sign-in-password', password);
  await page.key('Enter');
  await page.wait(`(document.body?.innerText ?? '').includes('Sign out')`, 'the signed-in shell');
}

// One view for each of the two, saved by the page so that it has the form the client writes. Aisha is signed in at the end.
async function oneViewEach() {
  const calls = {};
  for (const who of [MARCUS, AISHA]) {
    const call = await s.other(who.role);
    assert.equal((await call('PUT', '/saved-views/incidents', { views: [] })).status, 200);
    await s.signIn(who.role);
    await s.open('/incidents?q=payments');
    await page.wait(`!!document.querySelector('#incidents-views-trigger')`, 'the views');
    await settled(2);
    await saveView(who.view);
    await until(() => viewsOf(call), [who.view]);
    calls[who.role] = call;
  }
  return calls;
}

async function marcusHasHisOwn(calls, added) {
  const all = await settled(3);
  assert.ok(all.includes(MARCUS.view) && !all.includes(AISHA.view), all);
  await saveView(added);
  await until(() => viewsOf(calls.lead), [MARCUS.view, added]);
  assert.deepEqual(await viewsOf(calls.engineer), [AISHA.view]);
}

test('another person who signs in after a session that ended gets their own saved views, and saves only those', { timeout: 240000 }, async () => {
  const calls = await oneViewEach();
  await s.open('/incidents');
  assert.ok((await settled(3)).includes(AISHA.view));
  await page.send('Network.clearBrowserCookies');
  await s.press('link', 'Services');
  await s.see('Your session has ended. Sign in again.');
  await page.evaluate('window.__same = true');
  await signInHere(MARCUS);
  await page.wait(`location.pathname === '/services' && document.querySelectorAll('tbody tr').length > 0`, 'the page the address names');
  await s.press('link', 'Incidents');
  await marcusHasHisOwn(calls, 'After the end');
  assert.equal(await page.evaluate('window.__same'), true, 'the page was not loaded again');
});

test('an answer that was asked for before the sign-out does not reach the next person', { timeout: 240000 }, async () => {
  const calls = await oneViewEach();
  await s.open('/services');
  await page.wait(`document.querySelectorAll('tbody tr').length > 0`, 'the services');
  // the page hears the first answer about the saved views, and the first about the inbox, only when the test lets it
  await page.evaluate(`(() => {
    window.__held = [];
    const open = XMLHttpRequest.prototype.open, listen = XMLHttpRequest.prototype.addEventListener;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.asked = url; return open.call(this, method, url, ...rest); };
    const first = {};
    XMLHttpRequest.prototype.addEventListener = function (type, heard, ...rest) {
      return listen.call(this, type, type !== 'load' ? heard : event => {
        const what = ['/api/saved-views/incidents', '/api/notifications'].find(path => String(this.asked).endsWith(path));
        if (what && (first[what] ??= this) === this) window.__held.push(() => heard.call(this, event));
        else heard.call(this, event);
      }, ...rest);
    };
  })()`);
  await page.click('#bell-trigger');
  await page.wait('window.__held.length === 1', 'the inbox held back');
  await page.key('Escape');
  await s.press('link', 'Incidents');
  await page.wait('window.__held.length === 2', 'the views held back');
  await page.click('#sign-out');
  await signInHere(MARCUS);
  await s.press('link', 'Incidents');
  assert.ok((await settled(3)).includes(MARCUS.view));
  const bell = `(document.getElementById('bell-unread')?.textContent ?? '').match(/\\d+/)?.[0] ?? '0'`;
  const unread = String((await calls.lead('GET', '/notifications')).body.unread);
  assert.notEqual(unread, String((await calls.engineer('GET', '/notifications')).body.unread), 'the two have not the same count');
  await page.wait(`(${bell}) === ${JSON.stringify(unread)}`, 'the count of Marcus');
  await page.evaluate('window.__held.forEach(hear => hear())');
  await page.evaluate('new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done)))');
  assert.equal(await page.evaluate(bell), unread, 'the inbox of the one before is not shown');
  await marcusHasHisOwn(calls, 'After the sign-out');
});

test('a star that is set again is set, also when the answer to the first press was lost', { timeout: 240000 }, async () => {
  await s.signIn(AISHA.role);
  const starred = async () => (await s.call('GET', '/dashboards')).body.items.find((d) => d.title === 'Queues').starred;
  const star = `document.querySelector('[aria-label="Star Queues"]')`;
  const pressed = (on) => page.wait(`${star}?.getAttribute('aria-pressed') === '${on}'`, `the star is ${on}`);
  await s.open('/dashboards');
  await pressed(false);
  // the server does the first press, and the page is told that the network failed
  await page.evaluate(`(() => {
    const open = XMLHttpRequest.prototype.open, listen = XMLHttpRequest.prototype.addEventListener;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.asked = url; return open.call(this, method, url, ...rest); };
    const heard = new Map();
    let lost = null;
    XMLHttpRequest.prototype.addEventListener = function (type, hear, ...rest) {
      const at = heard.get(this) ?? {};
      at[type] = hear;
      heard.set(this, at);
      return listen.call(this, type, event => {
        if (type === 'load' && String(this.asked).endsWith('/star') && (lost ??= this) === this) { at.error.call(this, event); window.__lost = true; }
        else hear.call(this, event);
      }, ...rest);
    };
  })()`);
  await page.evaluate(`${star}.click()`);
  await page.wait('window.__lost === true', 'the lost answer');
  await until(starred, true);
  await pressed(true);
  await page.evaluate(`${star}.click()`);
  await pressed(false);
  await until(starred, false);
  await page.evaluate(`${star}.click()`);
  await pressed(true);
  await until(starred, true);
});

test('a 401 of a session that ended does not end the next one of the same person', { timeout: 240000 }, async () => {
  await s.signIn(AISHA.role);
  await s.open('/services');
  await page.wait(`document.querySelectorAll('tbody tr').length > 0`, 'the services');
  // the page of the incidents asks for several things: the first answer is held back, and another says that the session ended
  await page.evaluate(`(() => {
    window.__held = [];
    const open = XMLHttpRequest.prototype.open, listen = XMLHttpRequest.prototype.addEventListener;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.asked = url; return open.call(this, method, url, ...rest); };
    let first = null;
    XMLHttpRequest.prototype.addEventListener = function (type, heard, ...rest) {
      return listen.call(this, type, type !== 'load' ? heard : event => {
        if (String(this.asked).endsWith('/api/saved-views/incidents') && (first ??= this) === this) window.__held.push([this.status, () => heard.call(this, event)]);
        else heard.call(this, event);
      }, ...rest);
    };
  })()`);
  await page.send('Network.clearBrowserCookies');
  await s.press('link', 'Incidents');
  await s.see('Your session has ended. Sign in again.');
  await page.wait('window.__held.length === 1', 'the held answer');
  assert.equal(await page.evaluate('window.__held[0][0]'), 401);
  await signInHere(AISHA);
  await settled(2);
  await page.evaluate('window.__held.forEach(([, hear]) => hear())');
  await page.evaluate('new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done)))');
  assert.equal(await page.evaluate(`location.pathname + ' ' + !!document.querySelector('#sign-out')`), '/incidents true', 'still signed in');
  await settled(2);
});

test('the late answer to a sign-out does not throw out the one who has signed in since', { timeout: 240000 }, async () => {
  for (const next of [MARCUS, AISHA]) {
    await s.signIn(AISHA.role);
    await s.open('/services');
    await page.wait(`document.querySelectorAll('tbody tr').length > 0`, 'the services');
    // the server ends the session, and the page hears of it only through the next poll
    await page.evaluate(`(() => {
      window.__held = [];
      const open = XMLHttpRequest.prototype.open, listen = XMLHttpRequest.prototype.addEventListener;
      XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.leaving = method === 'DELETE' && url.endsWith('/api/session'); return open.call(this, method, url, ...rest); };
      XMLHttpRequest.prototype.addEventListener = function (type, heard, ...rest) {
        return listen.call(this, type, event => { if (type === 'load' && this.leaving) window.__held.push(() => heard.call(this, event)); else heard.call(this, event); }, ...rest);
      };
    })()`);
    await page.click('#sign-out');
    await page.wait('window.__held.length === 1', 'the answer to the sign-out held back');
    await page.wait(`location.pathname === '/sign-in'`, 'the page of somebody who has signed out');
    assert.equal(await page.evaluate(`document.body.innerText.includes('Your session has ended')`), false, 'it did not end by itself');
    await signInHere(next);
    await s.press('link', 'Incidents');
    await page.wait(`location.pathname === '/incidents' && document.querySelectorAll('tbody tr').length > 0`, 'the incidents');
    await page.evaluate('window.__held.forEach(hear => hear())');
    await page.evaluate('new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done)))');
    assert.equal(await page.evaluate(`location.pathname + ' ' + !!document.querySelector('#sign-out')`), '/incidents true', `${next.role} is still signed in`);
  }
});

test('a sign-out that does not reach the server says so, and the person is still signed in', { timeout: 120000 }, async () => {
  const signedIn = () => page.evaluate("fetch('/api/session').then(r => r.status)");
  await s.signIn(AISHA.role);
  await s.open('/services');
  await page.wait("document.querySelectorAll('tbody tr').length > 0", 'the services');
  // the first sign-out goes to an address the server does not know
  await page.evaluate(`(() => {
    const open = XMLHttpRequest.prototype.open;
    let first = true;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) {
      const hit = first && method === 'DELETE' && String(url).endsWith('/api/session');
      if (hit) first = false;
      return open.call(this, method, hit ? '/api/nowhere' : url, ...rest);
    };
  })()`);
  await page.click('#sign-out');
  await s.see('You may still be signed in');
  assert.equal(await page.evaluate("location.pathname + ' ' + !!document.querySelector('#sign-out')"), '/services true');
  assert.equal(await signedIn(), 200);
  await page.click('#sign-out');
  await page.wait("!!document.querySelector('#sign-in-email')", 'the sign-in page');
  assert.equal(await signedIn(), 401);
});

test('an answer about one record that comes when another one is open is not shown there', { timeout: 120000 }, async () => {
  await s.signIn(AISHA.role);
  // two with the same star, so the answer about the first would change the second
  const items = (await s.call('GET', '/dashboards')).body.items;
  const first = items.find(one => items.filter(other => other.starred === one.starred).length > 1);
  const second = items.find(other => other.id !== first.id && other.starred === first.starred);
  const star = '[aria-label="Star"], [aria-label="Unstar"], [aria-label^="Star "]';
  const pressed = () => page.evaluate(`document.querySelector('${star}')?.getAttribute('aria-pressed') ?? null`);
  await s.open('/dashboards/' + first.id);
  await page.wait(`!!document.querySelector('${star}')`, 'the star of the first');
  // the server stars the first one, and the page hears of it on the page of the second
  await page.evaluate(`(() => {
    window.__held = [];
    const open = XMLHttpRequest.prototype.open, listen = XMLHttpRequest.prototype.addEventListener;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.asked = url; return open.call(this, method, url, ...rest); };
    XMLHttpRequest.prototype.addEventListener = function (type, heard, ...rest) {
      return listen.call(this, type, event => { if (type === 'load' && String(this.asked).endsWith('/star')) window.__held.push(() => heard.call(this, event)); else heard.call(this, event); }, ...rest);
    };
  })()`);
  await page.click(star);
  await page.wait('window.__held.length === 1', 'the held answer');
  await page.evaluate(`history.pushState({}, '', '/dashboards/${second.id}'); dispatchEvent(new PopStateEvent('popstate'))`);
  await page.wait(`document.querySelector('h1')?.innerText.includes(${JSON.stringify(second.title)}) && !!document.querySelector('${star}')`, 'the second');
  const before = await pressed();
  assert.equal(before, String(second.starred));
  await page.evaluate('window.__held.forEach(hear => hear())');
  await page.evaluate('new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done)))');
  assert.equal(await pressed(), before);
});

// The server answers a person who never chose a language in the browser's, so the page must be in it too.
test('a person who never chose a language gets the one of the browser, not that of the person before', { timeout: 120000 }, async () => {
  const { userAgent } = await page.send('Browser.getVersion');
  await page.send('Network.setUserAgentOverride', { userAgent, acceptLanguage: 'en-GB' });
  const call = await s.other(MARCUS.role);
  assert.equal((await call('PUT', '/preferences', { locale: 'nb' })).status, 200);
  const lang = `document.querySelector('h1')?.closest('[lang]').lang`; // of the shell
  // everybody in the demonstration has chosen; in this server's own temporary database Emma has not
  const db = new DatabaseSync(app.db, { timeout: 5000 });
  assert.equal(db.prepare("DELETE FROM klar_preferences WHERE user_id = (SELECT id FROM users WHERE email = 'emma.nygard@brygga.example')").run().changes, 1);
  db.close();
  await s.signIn(MARCUS.role);
  await s.open('/services');
  await page.wait(`${lang} === 'nb' && !!document.querySelector('#sign-out')`, 'the page in Norwegian');
  await page.click('#sign-out');
  await signInHere({ email: 'emma.nygard@brygga.example', password: 'pulse-comms-1' });
  assert.equal(await page.evaluate(lang), 'en');
  assert.equal((await call('PUT', '/preferences', { locale: 'en' })).status, 200);
});
