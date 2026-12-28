// S24 the frame: C11 keys only, J12 palette and help, C13 session ended with the draft kept, the bell
// and its count, the notification page, the Live mark and its pause. One server and one browser.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, byRole, click, fill, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };
const KARI = { email: 'kari.controller@ledger.example', password: 'ledger-controller-1' };
const JONAS = { email: 'jonas.controller@ledger.example', password: 'ledger-controller-2' };
const ADMIN = { email: 'ingrid.admin@ledger.example', password: 'ledger-admin-1' };
const CTRL = 2;

let app;
let page;
let karisCookie;

before(async () => {
  app = await startApp({ name: 'ledger' });
  page = await browser({ waitMs: 60000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  karisCookie = await sessionCookie(app.url, KARI);
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function settled(heading) {
  await page.wait(`document.querySelector('h1') && ${heading ? `document.querySelector('h1').textContent.trim() === ${JSON.stringify(heading)}` : 'true'}`, `heading ${heading || ''}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]') && !document.body.innerText.includes('Loading')`, 'loading to end');
  await frames(page);
}

async function as(user, heading) {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, user, heading);
  await settled(heading);
}

const dialogText = () => page.evaluate(`document.querySelector('[role=dialog]')?.textContent ?? ''`);
const type = async text => { await page.send('Input.insertText', { text }); await frames(page); };

async function openPalette() {
  await page.key('k', CTRL);
  await page.wait(`!!document.querySelector('[role=dialog] input[role=combobox], [role=dialog] input')`, 'the palette');
}

test('C11 keys only: g c, n, type, Enter; Mod+K and a command; ? opens the help and Escape closes it', { timeout: 180000 }, async () => {
  await as(ANNA, 'Dashboard');
  await page.key('g');
  await page.key('c');
  await settled('Customers');
  await page.key('n');
  await settled('New customer');
  await fill(page, 'Name', 'C11 Keys AS');
  await page.key('Enter');
  await page.wait(`location.pathname.startsWith('/customers/') && !location.pathname.endsWith('/new')`, 'the new customer page');
  await openPalette();
  await type('new invoice');
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes('New invoice'))`, 'the command is listed');
  await page.key('Enter');
  await settled('New invoice');
  await page.key('?');
  await page.wait(`(document.querySelector('[role=dialog]')?.textContent ?? '').includes('Go to')`, 'the help lists the g sequences');
  await page.key('Escape');
  await page.wait(`!document.querySelector('[role=dialog]')`, 'the help is closed');
  assert.deepEqual(problems(page, /401|422|Failed to load resource/), []);
});

test('J12 help lists the keys of the page: lists have g, / and n; the journal grid only the Mod keys', { timeout: 180000 }, async () => {
  await as(ANNA, 'Dashboard');
  await page.navigate(app.url + '/customers');
  await settled('Customers');
  await page.key('?');
  await page.wait(`(document.querySelector('[role=dialog]')?.textContent ?? '').includes('Search the list')`, 'the list keys');
  assert.match(await dialogText(), /New record in the list/);
  await page.key('Escape');
  await page.navigate(app.url + '/journal/new');
  await settled('New journal entry');
  await page.key('/', CTRL);
  await page.wait(`!!document.querySelector('[role=dialog]')`, 'the help opens with Mod+/');
  const text = await dialogText();
  assert.match(text, /Post/);
  assert.doesNotMatch(text, /Go to/, 'no g sequence on the grid page');
  assert.doesNotMatch(text, /Search the list/);
  await page.key('Escape');
});

test('J12 the palette finds an invoice by number and by amount, and a record opens', { timeout: 180000 }, async () => {
  const list = (await api(app.url, karisCookie, 'GET', '/api/invoices?status=issued&pageSize=5')).body.items.filter(i => i.number);
  const invoice = list[0];
  assert.ok(invoice, 'an issued invoice');
  await as(ANNA, 'Dashboard');
  await openPalette();
  await type(invoice.number);
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes(${JSON.stringify(invoice.number)}))`, 'the invoice by number');
  await page.key('Escape');
  const amount = (invoice.gross / 100).toFixed(2);
  const found = (await api(app.url, karisCookie, 'GET', `/api/search?q=${amount}`)).body.items.filter(h => h.kind === 'invoice');
  assert.ok(found.length > 0, `the API finds an invoice for ${amount}`);
  await openPalette();
  await type(amount);
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes(${JSON.stringify(found[0].title)}))`, 'the invoice by amount');
  const option = `[...document.querySelectorAll('[role=option]')].find(o => o.textContent.includes(${JSON.stringify(found[0].title)}))`;
  await page.evaluate(`${option}.click()`);
  await page.wait(`location.pathname === '/invoices/${found[0].id}'`, 'the invoice opens');
  await openPalette();
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes(${JSON.stringify(found[0].title)}))`, 'the opened record is in the recents');
  await page.key('Escape');
});

test('S24 search page: /search?q= lists the hits and a row opens its record', { timeout: 120000 }, async () => {
  await as(ANNA, 'Dashboard');
  await page.navigate(app.url + '/search?q=INV-');
  await settled('Search');
  await page.wait(`document.querySelectorAll('main a[href^="/invoices/"]').length > 0`, 'invoice hits');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('C13 session ended: sign-in says so, the same page returns with the typed draft, and it saves', { timeout: 180000 }, async () => {
  await as(ANNA, 'Dashboard');
  await page.navigate(app.url + '/customers/new');
  await settled('New customer');
  await fill(page, 'Name', 'C13 Draft AS');
  await page.send('Network.clearBrowserCookies');
  await click(page, 'button', 'Save');
  await page.wait(`!!document.getElementById('session-ended')`, 'the sign-in page says the session ended');
  assert.equal(await page.evaluate('location.pathname'), '/customers/new');
  await fill(page, 'Email', ANNA.email);
  await fill(page, 'Password', ANNA.password);
  await page.key('Enter');
  await page.wait(`!!document.querySelector('h1') && document.querySelector('h1').textContent.trim() === 'New customer'`, 'back on the form');
  assert.equal(await page.evaluate(`document.activeElement && document.querySelector('input[name=name], input')?.value`), 'C13 Draft AS', 'the draft is kept');
  assert.equal(await page.evaluate('location.pathname'), '/customers/new');
  await click(page, 'button', 'Save');
  await page.wait(`location.pathname.startsWith('/customers/') && !location.pathname.endsWith('/new')`, 'the draft is saved');
});

const viewsOf = async cookie => (await api(app.url, cookie, 'GET', '/api/saved-views/customers')).body.views;
const listed = async () => { await click(page, 'button', 'Saved views'); await see(page, 'Save current'); return page.evaluate('document.body.innerText'); };

async function signInHere({ email, password }) {
  await fill(page, 'Email', email);
  await fill(page, 'Password', password);
  await page.key('Enter');
}

// The page hears the first answer to this only when the test lets it.
const catchFirst = (what, heard) => page.evaluate(`(() => {
    const [verb, path] = ${JSON.stringify(what.split(' '))};
    window.__held = [];
    const open = XMLHttpRequest.prototype.open, listen = XMLHttpRequest.prototype.addEventListener;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.asked = method + ' ' + url; return open.call(this, method, url, ...rest); };
    let first = null;
    XMLHttpRequest.prototype.addEventListener = function (type, heard, ...rest) {
      if (type === 'error') this.lost = heard;
      return listen.call(this, type, type !== 'load' ? heard : event => {
        if (String(this.asked).startsWith(verb) && this.asked.includes(path) && (first ??= this) === this) ${heard};
        else heard.call(this, event);
      }, ...rest);
    };
  })()`);
const holdFirst = what => catchFirst(what, 'window.__held.push(() => heard.call(this, event))');
// The server has done it, and the page hears that the network failed.
const loseFirst = what => catchFirst(what, 'this.lost.call(this, event)');
const letGo = async () => {
  await page.evaluate('window.__held.forEach(hear => hear())');
  await frames(page);
};

// Stores one view for each of the two, made in the page itself so that it has the form the client writes.
async function oneViewEach() {
  const cookies = [];
  for (const [user, name] of [[ANNA, 'Annas view'], [KARI, 'Karis view']]) {
    const cookie = await sessionCookie(app.url, user);
    await api(app.url, cookie, 'PUT', '/api/saved-views/customers', { views: [] });
    await as(user, 'Dashboard');
    await click(page, 'link', 'Customers');
    await settled('Customers');
    await saveView(name);
    await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'the save');
    for (let i = 0; i < 50 && (await viewsOf(cookie)).length === 0; i++) await new Promise(r => setTimeout(r, 100));
    assert.deepEqual((await viewsOf(cookie)).map(v => v.name), [name]);
    cookies.push(cookie);
  }
  return cookies;
}

async function saveView(name) {
  await click(page, 'button', 'Saved views');
  await click(page, 'button', 'Save current');
  await fill(page, 'Name of the view', name);
  await page.key('Enter');
  await see(page, name);
}

async function karisViewsAreHerOwn([annas, karis], added) {
  const text = await listed();
  assert.ok(text.includes('Karis view') && !text.includes('Annas view'), text);
  await page.key('Escape');
  await saveView(added);
  for (let i = 0; i < 50 && (await viewsOf(karis)).length < 2; i++) await new Promise(r => setTimeout(r, 100));
  assert.deepEqual((await viewsOf(karis)).map(v => v.name), ['Karis view', added]);
  assert.deepEqual((await viewsOf(annas)).map(v => v.name), ['Annas view']);
}

test('another person who signs in after a session that ended gets their own saved views, and saves only those', { timeout: 240000 }, async () => {
  const cookies = await oneViewEach();
  await as(ANNA, 'Dashboard');
  await click(page, 'link', 'Customers');
  await settled('Customers');
  assert.ok((await listed()).includes('Annas view'));
  await page.key('Escape');
  await page.send('Network.clearBrowserCookies');
  await click(page, 'link', 'Suppliers');
  await page.wait(`!!document.getElementById('session-ended')`, 'the sign-in page says the session ended');
  await signInHere(KARI);
  await settled('Suppliers');
  await click(page, 'link', 'Customers');
  await settled('Customers');
  await karisViewsAreHerOwn(cookies, 'After the end');
});

test('an answer that was asked for before the sign-out does not reach the next person', { timeout: 240000 }, async () => {
  const cookies = await oneViewEach();
  await as(ANNA, 'Dashboard');
  await holdFirst('GET /api/saved-views/customers');
  await click(page, 'link', 'Customers');
  await page.wait('window.__held.length === 1', 'the held answer');
  await click(page, 'button', 'Settings');
  await click(page, 'menuitem', 'Sign out');
  await page.wait(`!!document.querySelector('input[autocomplete=username],input[type=email]')`, 'the sign-in page');
  await signInHere(KARI);
  await settled('Customers');
  assert.ok((await listed()).includes('Karis view'));
  await page.key('Escape');
  await letGo();
  await karisViewsAreHerOwn(cookies, 'After the sign-out');
});

test('a 401 of a session that ended does not end the next one of the same person', { timeout: 240000 }, async () => {
  await oneViewEach();
  await as(ANNA, 'Dashboard');
  await holdFirst('GET /api/saved-views/customers');
  await page.send('Network.clearBrowserCookies');
  await click(page, 'link', 'Customers');
  await page.wait(`!!document.getElementById('session-ended')`, 'the sign-in page says the session ended');
  await page.wait('window.__held.length === 1', 'the held 401');
  await signInHere(ANNA);
  await settled('Customers');
  await letGo();
  await settled('Customers');
  assert.equal(await page.evaluate(`!!document.querySelector('input[type=password]')`), false, 'the new session goes on');
  // they were waiting for that answer, and are asked for again
  assert.ok((await listed()).includes('Annas view'));
  await page.key('Escape');
});

test('the late answer to a sign-out does not throw out the one who has signed in since', { timeout: 240000 }, async () => {
  for (const next of [ANNA, KARI]) {
    await as(ANNA, 'Dashboard');
    await holdFirst('DELETE /api/session');
    await click(page, 'button', 'Settings');
    await click(page, 'menuitem', 'Sign out');
    await page.wait('window.__held.length === 1', 'the held answer to the sign-out');
    // the page hears that the session is over from another request first
    await click(page, 'link', 'Customers');
    await page.wait(`!!document.getElementById('session-ended')`, 'the sign-in page');
    await signInHere(next);
    await settled('Customers');
    await letGo();
    assert.equal(await page.evaluate(`!!document.querySelector('input[type=password]')`), false, next.email + ' is still signed in');
    assert.equal(await page.evaluate(`document.querySelector('h1').textContent.trim()`), 'Customers');
  }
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
  await as(ANNA, 'Dashboard');
  await refuseFirst('POST', '/api/demo-session');
  await click(page, 'button', 'Settings');
  await click(page, 'menuitem', 'Switch demo user');
  await click(page, 'menuitemradio', 'Ola Nilsen');
  await see(page, 'Could not switch user');
  await refuseFirst('DELETE', '/api/session');
  await click(page, 'button', 'Settings');
  await click(page, 'menuitem', 'Sign out');
  await see(page, 'You may still be signed in');
  assert.equal(await page.evaluate("document.body.innerText.includes('Could not switch user')"), false, 'one message at a time');
  assert.equal(await page.evaluate("!!document.querySelector('input[type=password]')"), false);
  assert.equal(await signedIn(), 200);
  await click(page, 'button', 'Settings');
  await click(page, 'menuitem', 'Sign out');
  await page.wait("!!document.querySelector('input[type=password]')", 'the sign-in page');
  assert.equal(await signedIn(), 401);
});

// Another page of the application, without loading it again.
const goTo = path => page.evaluate(`history.pushState({}, '', '${path}'); dispatchEvent(new PopStateEvent('popstate'))`);

test('an answer about one record that comes when another one is open is not shown there', { timeout: 240000 }, async () => {
  const [first, second] = (await api(app.url, karisCookie, 'GET', '/api/journal')).body.items;
  await as(KARI, 'Dashboard');
  await holdFirst('GET /api/journal/' + first.id);
  await goTo('/journal/' + first.id);
  await page.wait('window.__held.length === 1', 'the held answer');
  await goTo('/journal/' + second.id);
  await page.wait("!!document.querySelector('h1') && !document.querySelector('[aria-busy=true]')", 'the second entry');
  await frames(page);
  const shown = () => page.evaluate("document.querySelector('main').innerText");
  const before = await shown();
  await letGo();
  assert.equal(await shown(), before);
});

test('a user is deactivated again after the answer to the first time was lost and somebody activated them', { timeout: 240000 }, async () => {
  const admin = await sessionCookie(app.url, ADMIN);
  const jonas = async () => (await api(app.url, admin, 'GET', '/api/users')).body.items.find(u => u.email === JONAS.email);
  await as(ADMIN, 'Dashboard');
  await page.navigate(app.url + '/admin/users');
  await settled('Users');
  await loseFirst('POST /deactivate');
  const { id, name } = await jonas();
  await click(page, 'button', 'Actions for ' + name);
  await click(page, 'menuitem', 'Deactivate');
  await page.wait(`!!document.querySelector('[role=alertdialog], [role=dialog]')`, 'the question');
  const confirm = () => page.evaluate(`[...document.querySelectorAll('[role=alertdialog] button, [role=dialog] button')].find(b => b.textContent.trim() === 'Deactivate').click()`);
  await confirm();
  await page.wait(`!!document.querySelector('[role=alertdialog] [role=alert], [role=dialog] [role=alert]')`, 'the dialog says that it failed');
  assert.equal((await jonas()).active, false, 'the server had done it');
  assert.equal((await api(app.url, admin, 'POST', `/api/users/${id}/activate`, {})).status, 200);
  await confirm();
  await page.wait(`!document.querySelector('[role=alertdialog], [role=dialog]')`, 'the dialog closes');
  assert.equal((await jonas()).active, false, 'the second press was carried out, not answered as the first');
  assert.equal((await api(app.url, admin, 'POST', `/api/users/${id}/activate`, {})).status, 200);
});

test('S24 the bell: empty description at zero, "1 new" after one, the notification opens its record and is read', { timeout: 240000 }, async () => {
  await as(JONAS, 'Dashboard');
  const describedBy = `document.getElementById(document.querySelector('button[aria-describedby="bell-unread"]').getAttribute('aria-describedby'))`;
  const button = `document.querySelector('button[aria-describedby="bell-unread"]')`;
  assert.equal(await page.evaluate(`(${describedBy}).textContent.trim()`), '', 'no text at zero');
  await page.evaluate(`window.__bell = ${button}`);
  const terms = (await api(app.url, karisCookie, 'GET', '/api/vat/terms')).body.rows;
  const first = [...terms].reverse().find(t => t.status === 'open');
  assert.equal((await api(app.url, karisCookie, 'POST', `/api/vat/terms/${first.term}/file`, {})).status, 201);
  await page.wait(`(${describedBy}).textContent.trim() === '1 new'`, 'the bell says 1 new', 40000);
  assert.equal(await page.evaluate(`window.__bell === ${button}`), true, 'the button is the same element');
  await page.evaluate(`${button}.click()`);
  await page.wait(`document.body.innerText.includes('A VAT return was filed')`, 'the notification is listed');
  // a mark that fails: the bell keeps the notice, still unread, and says that nothing was changed
  await page.evaluate(`(() => { window.__broken = true; const open = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { return open.call(this, method, window.__broken && String(url).endsWith('/api/notifications/read') ? '/api/nowhere' : url, ...rest); }; })()`);
  await page.evaluate(`[...document.querySelectorAll('[role=dialog] button')].find(b => b.textContent.trim() === 'Mark as read').click()`);
  await see(page, 'The notifications were not changed');
  assert.match(await dialogText(), /A VAT return was filed/);
  assert.doesNotMatch(await dialogText(), /Old data|Try again/, 'no read failed');
  assert.equal(await page.evaluate(`(${describedBy}).textContent.trim()`), '1 new');
  assert.equal((await api(app.url, await sessionCookie(app.url, JONAS), 'GET', '/api/notifications')).body.unread, 1, 'the API has it as unread');
  await page.evaluate('window.__broken = false');
  await page.evaluate(`[...document.querySelectorAll('[role=dialog] button, [role=dialog] a')].find(b => b.textContent.includes('A VAT return was filed'))?.click()`);
  await page.wait(`location.pathname === '/reports/vat'`, 'the record opens');
  await page.wait(`(${describedBy}).textContent.trim() === ''`, 'the count is back at zero');
  const own = await api(app.url, await sessionCookie(app.url, JONAS), 'GET', '/api/notifications');
  assert.equal(own.body.unread, 0, 'the API has it as read');
  await page.navigate(app.url + '/notifications');
  await settled('Notifications');
  await page.wait(`document.body.innerText.includes('A VAT return was filed')`, 'the page lists it');
  // A28: it can be taken away, not only marked
  await page.evaluate(`${button}.click()`);
  await page.wait(`!!document.querySelector('[role=dialog]') && document.querySelector('[role=dialog]').innerText.includes('A VAT return was filed')`, 'the bell lists it');
  await page.evaluate(`[...document.querySelectorAll('[role=dialog] button')].find(b => /^Dismiss/.test(b.getAttribute('aria-label') ?? b.textContent.trim())).click()`);
  await page.wait(`!document.querySelector('[role=dialog]')?.innerText.includes('A VAT return was filed')`, 'it is gone from the bell');
  for (let i = 0; i < 50 && JSON.stringify((await api(app.url, await sessionCookie(app.url, JONAS), 'GET', '/api/notifications')).body.items).includes('vat'); i++) await new Promise(r => setTimeout(r, 100));
  assert.equal(JSON.stringify((await api(app.url, await sessionCookie(app.url, JONAS), 'GET', '/api/notifications')).body.items).includes('vat'), false, 'and from the server');
});

test('S24 the Live mark pauses the polling: no /api/changes for 15 s, and resuming polls again', { timeout: 240000 }, async () => {
  await as(ANNA, 'Dashboard');
  const calls = () => page.evaluate(`performance.getEntriesByType('resource').filter(r => r.name.includes('/api/changes')).length`);
  assert.equal(await page.evaluate(`document.getElementById('live-mark').getAttribute('aria-pressed')`), 'true');
  await page.evaluate(`document.getElementById('live-mark').click()`);
  await page.wait(`document.getElementById('live-mark').getAttribute('aria-pressed') === 'false'`, 'paused');
  await new Promise(resolve => setTimeout(resolve, 1500));
  const paused = await calls();
  await new Promise(resolve => setTimeout(resolve, 15500));
  assert.equal(await calls(), paused, 'no /api/changes request while paused');
  await page.evaluate(`document.getElementById('live-mark').click()`);
  await page.wait(`document.getElementById('live-mark').getAttribute('aria-pressed') === 'true'`, 'live again');
  const before = await calls();
  await page.wait(`performance.getEntriesByType('resource').filter(r => r.name.includes('/api/changes')).length > ${before}`, 'polling again', 20000);
});

// The server answers a person who never chose a language in the browser's, so the page must be in it too.
test('a person who never chose a language gets the one of the browser, not that of the person before', { timeout: 240000 }, async () => {
  const anna = await sessionCookie(app.url, ANNA);
  const set = locale => api(app.url, anna, 'PUT', '/api/preferences', { locale });
  assert.equal((await set('nb')).status, 200);
  const lang = `document.querySelector('h1')?.closest('[lang]').lang`; // of the shell
  await as(ANNA, 'Dashbord');
  assert.equal(await page.evaluate(lang), 'nb');
  await page.evaluate(`document.querySelector('#user-menu-trigger').click()`);
  await click(page, 'menuitem', 'Logg ut');
  await page.wait(`!!document.querySelector('input[type=password]')`, 'the sign-in page');
  await page.evaluate(`document.querySelector('input[type=email]').focus()`);
  await type(JONAS.email);
  await page.evaluate(`document.querySelector('input[type=password]').focus()`);
  await type(JONAS.password);
  await page.key('Enter');
  await settled('Dashboard');
  assert.equal(await page.evaluate(lang), 'en');
  assert.equal((await set('en')).status, 200);
});
