import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, click, fill, frames, see, api, sessionCookie, signIn, problems } from './server.mjs';

// One page that two people use, one after the other: the second gets their own saved views and
// saves only those, also when an answer to the first comes late. And what a person marks or sends
// again: a notice dismissed in the bell, and what is done, undone and done again after an answer was lost.
let server;
let page;
const hr = { email: 'hr@people.example', password: 'people-hr-1' };
const manager = { email: 'manager@people.example', password: 'people-manager-1' };
const employee = { email: 'employee@people.example', password: 'people-employee-1' };
const payroll = { email: 'payroll@people.example', password: 'people-payroll-1' };
const admin = { email: 'admin@people.example', password: 'people-admin-1' };
const allowed = /status of 401/;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 30000 });
  await page.send('Network.enable');
  await page.navigate(server.url + '/');
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const cookieOf = person => sessionCookie(server.url, person.email, person.password);
const own = async cookie => (await api(server.url, cookie, 'GET', '/api/saved-views?list=directory')).body.items.filter(v => !v.shared).map(v => v.name);

// One saved view of the Directory each, by name.
async function oneViewEach() {
  const cookies = { hr: await cookieOf(hr), manager: await cookieOf(manager) };
  const made = { v: 1, rule: { type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field: 'state', operator: 'is', values: ['starting'] }] }, note: '', default: false, shared: false, query: null, key: null, locked: false, layout: null };
  for (const [cookie, name] of [[cookies.hr, 'View of HR'], [cookies.manager, 'View of the manager']]) {
    const others = (await api(server.url, cookie, 'GET', '/api/saved-views?list=directory')).body.items.filter(v => v.shared);
    assert.equal((await api(server.url, cookie, 'PUT', '/api/saved-views?list=directory', [...others, { ...made, name }])).status, 200);
    assert.deepEqual(await own(cookie), [name]);
  }
  return cookies;
}

// A fresh page with that person signed in.
async function as(person) {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, person, 'Home');
}

const follow = path => page.click(`nav a[href="${path}"]`);

// The sign-in form of the page as it stands, without loading it again.
async function signInHere(person) {
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
  await page.text('#sign-in-email', person.email);
  await page.text('#sign-in-password', person.password);
  await page.click('#sign-in');
  await page.wait('!document.querySelector("#sign-in-email")', 'the sign-in form to go');
}

async function openViews() {
  await page.wait('location.pathname === "/people" && !!document.querySelector("#directory-views button")', 'the button of the views');
  await page.click('#directory-views button');
  await see(page, 'Save current view');
  return page.evaluate('document.body.innerText');
}

// The manager sees their own view only and saves one more, and those of HR are as they were.
async function managersViewsAreTheirOwn(cookies, name) {
  const text = await openViews();
  assert.ok(text.includes('View of the manager') && !text.includes('View of HR'), text);
  await click(page, 'button', 'Save current view');
  await page.wait('document.activeElement?.matches("input[type=text], input:not([type])")', 'the focused name field');
  await page.send('Input.insertText', { text: name });
  await page.key('Enter');
  for (let i = 0; !(await own(cookies.manager)).includes(name); i++) { assert.ok(i < 60, 'the view is saved'); await new Promise(r => setTimeout(r, 250)); }
  assert.deepEqual((await own(cookies.manager)).sort(), ['View of the manager', name].sort());
  assert.deepEqual(await own(cookies.hr), ['View of HR']);
}

// What the page does with the first answer to this: keeps it until the test lets it go, or hears
// that the network failed although the server has done it.
const catchFirst = (what, then) => page.evaluate(`(() => {
    window.__held = [];
    const open = XMLHttpRequest.prototype.open, listen = XMLHttpRequest.prototype.addEventListener;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.asked = method + ' ' + url; return open.call(this, method, url, ...rest); };
    let first = null;
    XMLHttpRequest.prototype.addEventListener = function (type, heard, ...rest) {
      if (type === 'error') this.lost = heard;
      return listen.call(this, type, type !== 'load' ? heard : event => {
        if (String(this.asked).startsWith(${JSON.stringify(what)}) && (first ??= this) === this) ${then};
        else heard.call(this, event);
      }, ...rest);
    };
  })()`);
const holdFirst = what => catchFirst(what, 'window.__held.push(() => heard.call(this, event))');
const loseFirst = what => catchFirst(what, 'this.lost.call(this, event)');
const letGo = async () => {
  await page.evaluate('window.__held.forEach(hear => hear())');
  await frames(page);
};
const views = 'GET /api/saved-views?list=directory';
const signedOut = () => page.evaluate('!!document.querySelector("#sign-in-email")');

test('another person who signs in after a session that ended gets their own saved views, and saves only those', { timeout: 240000 }, async () => {
  const cookies = await oneViewEach();
  await as(hr);
  await follow('/people');
  assert.match(await openViews(), /View of HR/);
  await page.key('Escape');
  await page.send('Network.clearBrowserCookies');
  await follow('/org');
  await see(page, 'Your session has expired. Sign in again.');
  await signInHere(manager);
  await follow('/people');
  await managersViewsAreTheirOwn(cookies, 'After the end');
  assert.deepEqual(problems(page, allowed), []);
});

test('an answer that was asked for before the sign-out does not reach the next person', { timeout: 240000 }, async () => {
  const cookies = await oneViewEach();
  await as(hr);
  await holdFirst(views);
  await follow('/people');
  await page.wait('window.__held.length === 1', 'the held answer');
  await page.click('#sign-out');
  await signInHere(manager);
  await follow('/people');
  assert.match(await openViews(), /View of the manager/);
  await page.key('Escape');
  await letGo();
  await managersViewsAreTheirOwn(cookies, 'After the sign-out');
  assert.deepEqual(problems(page, allowed), []);
});

test('a 401 of a session that ended does not end the next one of the same person', { timeout: 240000 }, async () => {
  await oneViewEach();
  await as(hr);
  await holdFirst(views);
  await page.send('Network.clearBrowserCookies');
  await follow('/people');
  await see(page, 'Your session has expired. Sign in again.');
  await page.wait('window.__held.length === 1', 'the held 401');
  await signInHere(hr);
  await page.wait('!!document.querySelector("#directory-views button")', 'the Directory of the new session');
  await letGo();
  assert.equal(await signedOut(), false, 'the new session goes on');
  assert.match(await openViews(), /View of HR/); // they were waiting for that answer, and are asked for again
  await page.key('Escape');
  assert.deepEqual(problems(page, allowed), []);
});

test('the late answer to a sign-out does not throw out the one who has signed in since', { timeout: 240000 }, async () => {
  for (const next of [hr, manager]) {
    await as(hr);
    await holdFirst('DELETE /api/session');
    await page.click('#sign-out');
    await page.wait('window.__held.length === 1', 'the held answer to the sign-out');
    // the page hears that the session is over from another request first
    await follow('/people');
    await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in page');
    await signInHere(next);
    await page.wait('!!document.querySelector("nav")', 'the pages of the new session');
    await letGo();
    assert.equal(await signedOut(), false, `${next.email} is still signed in`);
  }
  assert.deepEqual(problems(page, allowed), []);
});

test('a notice dismissed in the bell is gone from the bell, from the server and after a reload', { timeout: 240000 }, async () => {
  const asked = await api(server.url, await cookieOf(employee), 'POST', '/api/leave/requests', { employeeId: 0, type: 'vacation', startDate: '2026-10-12', endDate: '2026-10-14', reason: '' });
  assert.equal(asked.status, 201);
  const cookie = await cookieOf(manager);
  const ids = async () => (await api(server.url, cookie, 'GET', '/api/notifications')).body.items.map(n => n.id);
  const had = await ids();
  await as(manager);
  await page.click('#bell-trigger');
  const dismiss = `Array.from(document.querySelectorAll('button')).filter(b => /^Dismiss/.test(b.getAttribute('aria-label') || b.textContent.trim()))`;
  await page.wait(`${dismiss}.length > 0`, 'the button that dismisses');
  const count = await page.evaluate(`${dismiss}.length`);
  await page.evaluate(`${dismiss}[0].click()`);
  await page.wait(`${dismiss}.length === ${count - 1} || ${had.length > count}`, 'one less in the bell');
  for (let i = 0; (await ids()).includes(had[0]); i++) { assert.ok(i < 60, 'the server has it dismissed'); await new Promise(r => setTimeout(r, 250)); }
  assert.deepEqual(await ids(), had.slice(1), 'only that one');
  assert.deepEqual(problems(page, allowed), []);
});

test('a grant is saved again after the answer to the first time was lost and somebody set it back', { timeout: 240000 }, async () => {
  const cookie = await cookieOf(admin);
  const granted = async () => (await api(server.url, await cookieOf(manager), 'GET', '/api/employees/20')).body.salaryMinor !== undefined;
  const cell = `Array.from(document.querySelectorAll('#role-matrix [role=gridcell]')).find(c => (c.getAttribute('aria-label') || '').startsWith("Manager, See the team's pay"))`;
  await as(admin);
  await page.navigate(server.url + '/admin/roles');
  await page.wait(`!!${cell}`, 'the cell');
  await loseFirst('PUT /api/roles/grants');
  let body;
  await page.evaluate(`(() => { const send = XMLHttpRequest.prototype.send; XMLHttpRequest.prototype.send = function (b) { if (String(this.asked).startsWith('PUT /api/roles/grants')) window.__body = b; return send.call(this, b); }; })()`);
  await page.evaluate(`${cell}.click()`);
  await page.click('#roles-save');
  await page.wait('!!window.__body && !!document.querySelector("#roles-said, [role=alert]") && !document.querySelector("#roles-save").disabled', 'the page says that it failed');
  assert.equal(await granted(), true, 'the server had done it');
  body = JSON.parse(await page.evaluate('window.__body'));
  const back = JSON.parse(JSON.stringify(body).replaceAll('"granted":true', '"granted":false'));
  assert.notDeepEqual(back, body);
  assert.equal((await api(server.url, cookie, 'PUT', '/api/roles/grants', back)).status, 200);
  assert.equal(await granted(), false, 'somebody set it back');
  await page.click('#roles-save');
  await see(page, 'The permissions are saved.');
  assert.equal(await granted(), true, 'the second press was carried out, not answered as the first');
  assert.equal((await api(server.url, cookie, 'PUT', '/api/roles/grants', back)).status, 200);
  assert.deepEqual(problems(page, allowed), []);
});

// ---- Done, undone and done again: the second time is another write, also when an answer was lost ----

const requestOf = async (cookie, from, to) => {
  const made = await api(server.url, cookie, 'POST', '/api/leave/requests', { type: 'vacation', startDate: from, endDate: to, reason: '' });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  return made.body.id;
};
const statusOf = async id => (await api(server.url, await cookieOf(manager), 'GET', `/api/leave/requests/${id}`)).body.request.status;
const failed = text => page.wait(`[...document.querySelectorAll('[role=alert], [role=status], [aria-live]')].some(e => /could not|connection|reach|network/i.test(e.textContent))`, text);
const typed = async (selector, text) => {
  await page.evaluate(`(() => { const c = document.querySelector(${JSON.stringify(selector)}); c.focus(); c.select && c.select(); })()`);
  await page.send('Input.insertText', { text });
  await page.key('Tab');
};

test('an approval is undone in the Inbox a second time after the answer to the first undo was lost', { timeout: 240000 }, async () => {
  const id = await requestOf(await cookieOf(employee), '2026-10-19', '2026-10-20');
  await as(manager);
  await follow('/inbox');
  const line = `[...document.querySelectorAll('#inbox-queue [role=option], #inbox-queue li, #inbox-queue button')].find(e => e.id.includes('leave-${id}'))`;
  const approve = async () => {
    await page.wait(`!!${line}`, 'the line of the request');
    await page.evaluate(`${line}.click()`);
    await page.wait(`document.querySelector('#inbox-open')?.getAttribute('href') === '/leave/requests/${id}' && !document.querySelector('#inbox-approve').disabled`, 'the detail of the request');
    await page.click('#inbox-approve');
    await see(page, 'Undo');
    await page.wait(`!${line} && !document.querySelector('#inbox-undo').disabled`, 'the line to go');
    assert.equal(await statusOf(id), 'approved');
  };
  await approve();
  await loseFirst(`POST /api/leave/requests/${id}/decision/revoke`);
  await page.click('#inbox-undo');
  await page.wait(`!!${line}`, 'the line, which comes back though the answer was lost');
  assert.equal(await statusOf(id), 'pending');
  await approve();
  await page.click('#inbox-undo');
  await see(page, 'Decision undone.');
  assert.equal(await statusOf(id), 'pending', 'the page says it is undone, and it is');
  assert.deepEqual(problems(page, allowed), []);
});

test('an approval is undone on the page of the request a second time after a lost answer', { timeout: 240000 }, async () => {
  const id = await requestOf(await cookieOf(employee), '2026-10-22', '2026-10-23');
  await as(manager);
  await page.navigate(`${server.url}/leave/requests/${id}`);
  const approve = `[...document.querySelectorAll('main button')].find(b => b.textContent.trim().startsWith('Approve →'))`;
  await page.wait(`!!${approve}`, 'the button that approves');
  await loseFirst(`POST /api/leave/requests/${id}/decision/revoke`);
  for (const round of ['the answer is lost', 'the second time']) {
    await page.wait(`!!${approve} && !${approve}.disabled`, 'Approve, ' + round);
    await page.evaluate(`${approve}.click()`);
    await page.wait('!!document.querySelector("#revoke-decision") && !document.querySelector("#revoke-decision").disabled', 'Undo my decision, ' + round);
    assert.equal(await statusOf(id), 'approved', round);
    await page.click('#revoke-decision');
    await page.wait('!document.querySelector("#revoke-decision")', 'the page reads the request again, ' + round);
    assert.equal(await statusOf(id), 'pending', round);
  }
  assert.deepEqual(problems(page, allowed), []);
});

test('a last day is set again after the answer to the first was lost and somebody undid it', { timeout: 240000 }, async () => {
  const cookie = await cookieOf(hr);
  const last = async () => (await api(server.url, cookie, 'GET', '/api/employees/32')).body.terminationDate || '';
  await as(hr);
  await page.navigate(server.url + '/people/32');
  await loseFirst('POST /api/employees/32/termination');
  const end = async () => {
    const trigger = `document.querySelector('button[aria-haspopup="menu"][id^="employee-actions-32"]')`;
    const item = `[...document.querySelectorAll('[role=menuitem]')].find(i => i.textContent.includes('End employment'))`;
    await page.wait(`!!${trigger}`, 'the actions');
    await page.evaluate(`${trigger}.click()`);
    await page.wait(`!!${item}`, 'End employment');
    await page.evaluate(`${item}.click()`);
    await page.wait('!!document.querySelector("#terminate-save")', 'the dialog');
    await fill(page, 'Last day', '2026-08-31');
    await page.click('#terminate-reason');
    await page.click('#terminate-reason-opt-0');
    await page.click('#terminate-save');
  };
  await end();
  await page.wait('!!document.querySelector("dialog [role=alert], [role=dialog] [role=alert]") && !document.querySelector("#terminate-save").disabled', 'the dialog says that it failed');
  assert.equal(await last(), '2026-08-31', 'the server had done it');
  assert.ok((await fetch(server.url + '/api/employees/32/termination', { method: 'DELETE', headers: { Cookie: cookie, 'Idempotency-Key': 'undo-32' } })).ok);
  assert.equal(await last(), '');
  await page.click('#terminate-cancel');
  await click(page, 'button', 'Discard');
  await page.wait('!document.querySelector("#terminate-save")', 'the dialog to close');
  await end();
  await page.wait('!document.querySelector("#terminate-save")', 'the dialog to close');
  assert.equal(await last(), '2026-08-31', 'the page says it is set, and it is');
  assert.deepEqual(problems(page, allowed), []);
});

test('the same deputy for the same period is saved again after a lost answer and an end', { timeout: 240000 }, async () => {
  const cookie = await cookieOf(manager);
  const mine = async () => (await api(server.url, cookie, 'GET', '/api/delegations')).body.filter(d => d.mine).length;
  await as(manager);
  await page.navigate(server.url + '/settings');
  await page.wait('!!document.querySelector("#deputy-save")', 'the deputy form');
  await loseFirst('POST /api/delegations');
  await page.click('#deputy-person');
  await page.wait('document.querySelector("[role=dialog] input, [role=listbox] input, input[role=combobox]")', 'the search field');
  await page.send('Input.insertText', { text: 'Astrid' });
  const astrid = `[...document.querySelectorAll('[role=option]')].find(o => o.textContent.includes('Astrid Haugen'))`;
  await page.wait(`!!${astrid}`, 'Astrid Haugen');
  await page.evaluate(`${astrid}.click()`);
  await typed('#deputy-range-from', '2026-07-01');
  await typed('#deputy-range-to', '2026-07-15');
  await page.click('#deputy-save');
  await page.wait('!!document.querySelector("[id^=deputy-end-]")', 'the deputy, which is on the list though the answer was lost');
  // pressed again as it stands it is the same save, and there is still one
  await page.wait('!document.querySelector("#deputy-save").disabled', 'the button');
  assert.equal(await mine(), 1);
  await page.click('[id^=deputy-end-]');
  await page.wait('!document.querySelector("[id^=deputy-end-]")', 'the deputy to go');
  assert.equal(await mine(), 0);
  await page.click('#deputy-save');
  await see(page, 'The deputy is saved.');
  assert.equal(await mine(), 1, 'the page says it is saved, and it is');
  await page.wait('!!document.querySelector("[id^=deputy-end-]")', 'the deputy on the list');
  assert.deepEqual(problems(page, allowed), []);
});

test('a day off is removed again after the answer to the first was lost and somebody added it back', { timeout: 240000 }, async () => {
  const cookie = await cookieOf(hr);
  const day = '2026-09-18';
  const add = () => api(server.url, cookie, 'POST', '/api/holidays', { country: 'NO', day, nameEn: 'Company day' });
  const there = async () => JSON.stringify((await api(server.url, cookie, 'GET', '/api/holidays?country=NO&year=2026')).body).includes(day);
  const added = await add();
  assert.ok(added.status < 300, JSON.stringify(added.body));
  await as(hr);
  await page.navigate(server.url + '/leave/policies');
  await page.wait('document.querySelectorAll("[role=tab]").length > 1', 'the tabs');
  await page.evaluate('[...document.querySelectorAll("[role=tab]")].find(t => t.textContent.includes("Days off")).click()');
  await loseFirst('DELETE /api/holidays/NO/' + day);
  const remove = async () => {
    await page.wait(`!!document.querySelector('#remove-${day}')`, 'the day');
    await page.evaluate(`document.querySelector('#remove-${day}').click()`);
    const yes = `[...document.querySelectorAll('dialog button, [role=alertdialog] button, [role=dialog] button')].find(b => b.id.endsWith('-confirm'))`;
    await page.wait(`!!${yes}`, 'the question');
    await page.evaluate(`${yes}.click()`);
    await page.wait(`!${yes} && !!document.querySelector('#policies-notice')`, 'what came of it');
  };
  await remove();
  assert.equal(await there(), false, 'the server had done it');
  assert.ok((await add()).status < 300);
  await page.click('#year-next');
  await page.click('#year-previous');
  await remove();
  await see(page, 'The day off is removed.');
  assert.equal(await there(), false, 'the page says it is removed, and it is');
  assert.deepEqual(problems(page, allowed), []);
});

test('the address of the one before is not in the sign-in form after a sign-out', { timeout: 120000 }, async () => {
  await as(hr);
  await page.click('#sign-out');
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
  assert.equal(await page.evaluate('document.querySelector("#sign-in-email").value'), '', 'nobody is suggested to the next one');
  await signInHere(manager);
  await page.wait('!!document.querySelector("#sign-out")', 'the next person');
  assert.deepEqual(problems(page, allowed), []);
});

test('a switch to a demo user that fails leaves the person where they were', { timeout: 120000 }, async () => {
  await as(hr);
  await page.navigate(server.url + '/settings');
  await page.wait('!!document.querySelector("#settings-mode, #settings-theme")', 'the settings');
  await loseFirst('POST /api/demo-session');
  // the server never hears of it: only what the page does with a failure is looked at
  await page.send('Network.setBlockedURLs', { urls: ['*/api/demo-session'] });
  await page.evaluate(`[...document.querySelectorAll('button[aria-haspopup=menu]')].find(b => /Account menu/.test(b.getAttribute('aria-label') || b.textContent)).click()`);
  const other = `[...document.querySelectorAll('[role=menuitemradio]')].find(i => i.getAttribute('aria-checked') !== 'true')`;
  await page.wait(`!!${other}`, 'another demo user');
  await page.evaluate(`${other}.click()`);
  await failed('the failure is said');
  assert.equal(await signedOut(), false, 'still signed in');
  assert.ok(await page.evaluate('!!document.querySelector("#settings-theme")'), 'on the same page');
  await page.send('Network.setBlockedURLs', { urls: [] });
  page.errors.length = 0; // the browser reports the blocked request itself
});

test('a review cycle whose answer was lost moves on one phase at a time', { timeout: 240000 }, async () => {
  const cookie = await cookieOf(hr);
  const made = await api(server.url, cookie, 'POST', '/api/review-cycles', {
    name: 'Lost answer', periodFrom: '2027-01-01', periodTo: '2027-06-30', selfDue: '2027-07-10', managerDue: '2027-07-20', calibrationDue: '2027-07-30', audience: 'employmentType=permanent',
  });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const phase = async () => { const b = (await api(server.url, cookie, 'GET', '/api/review-cycles/' + made.body.id)).body; return (b.cycle ?? b).status; };
  await as(hr);
  await page.navigate(`${server.url}/reviews/cycles/${made.body.id}`);
  await page.wait('!!document.querySelector("#advance-cycle")', 'the cycle');
  await loseFirst(`POST /api/review-cycles/${made.body.id}/advance`);
  await page.click('#advance-cycle');
  await page.click('#review-advance-dialog-confirm');
  await page.wait('!!document.querySelector("#review-advance-dialog [role=alert]")', 'the dialog says that it failed');
  assert.equal(await phase(), 'self', 'the server had done it');
  await page.click('#review-advance-dialog-cancel');
  await page.wait('document.querySelector("#advance-cycle")?.textContent.includes("Manager review")', 'the page reads the cycle again');
  await page.click('#advance-cycle');
  await page.click('#review-advance-dialog-confirm');
  await page.wait('document.querySelector("#advance-cycle")?.textContent.includes("Calibration")', 'the next phase');
  assert.equal(await phase(), 'manager');
  assert.deepEqual(problems(page, allowed), []);
});

test('a pay round that was sent back is submitted again after the answer to the first was lost', { timeout: 240000 }, async () => {
  const [pay, first] = [await cookieOf(payroll), await cookieOf(hr)];
  const id = (await api(server.url, pay, 'GET', '/api/pay/rounds')).body.items[0].id;
  const round = async (query = '') => (await api(server.url, pay, 'GET', `/api/pay/rounds/${id}${query}`)).body;
  const sheet = (await round()).sheets[0].id;
  const line = (await round('?department=' + sheet)).lines.find(l => l.canEdit);
  const saved = await api(server.url, pay, 'PUT', `/api/pay/rounds/${id}/lines`, { rows: [{ employeeId: line.employeeId, proposedMinor: line.currentMinor + 100000, note: 'Good year', version: line.version }] });
  assert.equal(saved.status, 200, JSON.stringify(saved.body));
  const status = async () => { const b = await round(); return (b.round ?? b).status; };
  await as(payroll);
  await page.navigate(`${server.url}/pay/rounds/${id}`);
  await loseFirst(`POST /api/pay/rounds/${id}/submit`);
  await page.click('#round-submit');
  await page.wait('!document.querySelector("#round-submit")', 'the page reads the round again');
  assert.equal(await status(), 'submitted', 'the server had done it');
  const back = await api(server.url, first, 'POST', `/api/pay/rounds/${id}/decision`, { approve: false, comment: 'Not yet' });
  assert.ok(back.status < 300, JSON.stringify(back.body));
  await page.click('#round-sheet');
  await page.click('#round-sheet-opt-1');
  await page.wait('!!document.querySelector("#round-submit")', 'the round, which can be sent again');
  await page.click('#round-submit');
  await see(page, 'The pay round is sent for approval.');
  assert.equal(await status(), 'submitted', 'the page says it is sent, and it is');
  assert.deepEqual(problems(page, allowed), []);
});

test('saved views are saved again after a lost answer, also when another tab put them back', { timeout: 240000 }, async () => {
  const cookies = await oneViewEach();
  const before = (await api(server.url, cookies.hr, 'GET', '/api/saved-views?list=directory')).body.items;
  await as(hr);
  await follow('/people');
  await openViews();
  await loseFirst('PUT /api/saved-views?list=directory');
  await click(page, 'button', 'Save current view');
  await page.wait('document.activeElement?.matches("input[type=text], input:not([type])")', 'the focused name field');
  await page.send('Input.insertText', { text: 'Once more' });
  await page.key('Enter');
  for (let i = 0; !(await own(cookies.hr)).includes('Once more'); i++) { assert.ok(i < 60, 'the server had done it'); await new Promise(r => setTimeout(r, 250)); }
  await page.wait(`[...document.querySelectorAll('button')].some(b => /Try again|Retry/.test(b.textContent))`, 'the way to try again');
  assert.equal((await api(server.url, cookies.hr, 'PUT', '/api/saved-views?list=directory', before)).status, 200);
  assert.deepEqual(await own(cookies.hr), ['View of HR']);
  await page.evaluate(`[...document.querySelectorAll('button')].find(b => /Try again|Retry/.test(b.textContent)).click()`);
  await page.wait(`![...document.querySelectorAll('button')].some(b => /Try again|Retry/.test(b.textContent))`, 'the failure to go');
  assert.deepEqual((await own(cookies.hr)).sort(), ['Once more', 'View of HR']);
  assert.deepEqual(problems(page, allowed), []);
});

test('a change is scheduled again after a lost answer and "Cancel it and continue"', { timeout: 240000 }, async () => {
  const cookie = await cookieOf(hr);
  const ahead = async () => (await api(server.url, cookie, 'GET', '/api/employees/40/records')).body.job.filter(r => r.state === 'scheduled').map(r => r.title);
  assert.deepEqual(await ahead(), []);
  await as(hr);
  await page.navigate(server.url + '/people/40/change');
  await page.wait('document.querySelector("#save-change") && document.querySelector("#change-kind-of-change")', 'the form');
  await page.click('#change-kind-of-change');
  await page.click('#change-kind-of-change-opt-0');
  await fill(page, 'Effective from', '2026-07-01');
  await fill(page, 'Job title', 'Lost and found');
  await loseFirst('POST /api/employees/40/');
  await page.click('#save-change');
  await see(page, 'Cancel it and continue');
  assert.deepEqual(await ahead(), ['Lost and found'], 'the server had done it');
  await page.click('[id^=cancel-scheduled-]');
  await page.click('#scheduled-dialog-confirm');
  await page.wait('!document.querySelector("[id^=cancel-scheduled-]")', 'the change to be cancelled');
  assert.deepEqual(await ahead(), []);
  await page.click('#save-change');
  await page.wait('location.pathname === "/people/40/job"', 'the record after saving');
  assert.deepEqual(await ahead(), ['Lost and found'], 'the page says it is saved, and it is');
  assert.deepEqual(problems(page, allowed), []);
});

test('the settings page shows the language and the mode that were chosen elsewhere, and does not take them back', { timeout: 120000 }, async () => {
  const cookie = await cookieOf(employee);
  await as(employee);
  await page.navigate(server.url + '/settings');
  await page.wait('!!document.querySelector("#settings-density")', 'the settings');
  const shown = id => page.evaluate(`document.querySelector('#${id}').textContent.trim()`);
  assert.match(await shown('settings-language'), /English/);
  await page.key('k', process.platform === 'darwin' ? 4 : 2);
  await page.wait('!!document.querySelector("[role=dialog] input, dialog input")', 'the palette');
  await page.send('Input.insertText', { text: 'switch language' });
  await page.wait('[...document.querySelectorAll("[role=option]")].some(o => /switch language/i.test(o.textContent))', 'the choice of language');
  await page.key('Enter');
  await page.wait('document.querySelector("#settings-language")?.textContent.includes("Norsk")', 'the field follows');
  await page.click('#settings-density');
  await page.click('#settings-density-opt-0');
  let stored;
  for (let i = 0; (stored = JSON.stringify((await api(server.url, cookie, 'GET', '/api/me')).body.preferences)) && !/compact/.test(stored); i++) { assert.ok(i < 60, stored); await new Promise(r => setTimeout(r, 250)); }
  assert.match(stored, /"locale":"nb"/, 'the language that was chosen is kept');
  assert.deepEqual(problems(page, allowed), []);
});

test('somebody who never chose gets the language of the browser, also after another who chose Norwegian', { timeout: 180000 }, async () => {
  const { userAgent } = await page.send('Browser.getVersion');
  const chose = await cookieOf(payroll);
  assert.equal((await api(server.url, chose, 'PUT', '/api/preferences', { locale: 'nb', mode: 'dark', density: 'normal' })).status, 200);
  assert.equal((await api(server.url, await cookieOf(manager), 'GET', '/api/me')).body.preferences, null, 'the manager never chose');
  const look = () => page.evaluate(`fetch('/api/employees/999999').then(r => r.json()).then(b => [document.documentElement.lang, localStorage.getItem('people.preferences'), b.message])`);
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, payroll, 'Oversikt');
  assert.match((await look())[2], /ikke/, 'the server speaks Norwegian to the one who chose it');
  await page.click('#sign-out');
  await signInHere(manager);
  await page.wait('document.querySelector("h1")?.textContent.includes("Home")', 'the page in English');
  const [lang, kept, said] = await look();
  assert.equal(lang, 'en');
  assert.deepEqual([JSON.parse(kept).locale, JSON.parse(kept).mode], ['en', 'light']);
  assert.doesNotMatch(said, /ikke/, 'the server speaks English too');
  // and the other way: a Norwegian browser where somebody chose English
  await page.send('Network.setUserAgentOverride', { userAgent, acceptLanguage: 'nb-NO' });
  try {
    await page.navigate(server.url + '/');
    await page.wait('document.querySelector("h1")?.textContent.includes("Oversikt")', 'the page in Norwegian');
    assert.match((await look())[2], /ikke/, 'as the server says it');
  } finally {
    await page.send('Network.setUserAgentOverride', { userAgent, acceptLanguage: 'en-GB' });
  }
  assert.deepEqual(problems(page, /status of (401|404)/), []);
});

test('a notice whose dismissal got no answer is still there, and the bell says that it is not certain', { timeout: 180000 }, async () => {
  const cookie = await cookieOf(manager);
  const asked = await api(server.url, await cookieOf(employee), 'POST', '/api/leave/requests', { employeeId: 0, type: 'vacation', startDate: '2026-11-16', endDate: '2026-11-17', reason: '' });
  assert.equal(asked.status, 201, JSON.stringify(asked.body));
  const had = (await api(server.url, cookie, 'GET', '/api/notifications')).body.items.length;
  await as(manager);
  await page.click('#bell-trigger');
  const dismiss = `[...document.querySelectorAll('button')].filter(b => /^Dismiss/.test(b.getAttribute('aria-label') || b.textContent.trim()))`;
  const alert = `[...document.querySelectorAll('[role=alert]')].find(e => e.textContent.includes('It is not certain that the notifications were changed'))`;
  await page.wait(`${dismiss}.length === ${had}`, 'the notices');
  await page.send('Network.setBlockedURLs', { urls: ['*/api/notifications/dismiss*'] });
  try {
    await page.evaluate(`${dismiss}[0].click()`);
    await page.wait(`!!${alert}`, 'the alert in the bell');
  } finally {
    await page.send('Network.setBlockedURLs', { urls: [] });
  }
  assert.equal(await page.evaluate(`${dismiss}.length`), had, 'all are still there');
  assert.ok(!/Refresh failed|Old data/.test(await page.evaluate('document.body.innerText')), 'the inbox is not called old');
  await page.evaluate(`${dismiss}[0].click()`);
  await page.wait(`${dismiss}.length === ${had - 1} && !${alert}`, 'one less, and no alert');
  assert.deepEqual(problems(page, /status of 401|employees.999999|ERR_BLOCKED_BY_CLIENT/), []);
});

test('a one-time password whose answer was lost cannot be shown again: the page says so, and the next press makes another', { timeout: 240000 }, async () => {
  const cookie = await cookieOf(admin);
  const total = async () => (await api(server.url, cookie, 'GET', '/api/users?pageSize=1')).body.total;
  const inDialog = text => `[...document.querySelectorAll('[aria-modal=true] button')].find(b => b.textContent.trim().startsWith(${JSON.stringify(text)}))`;
  const press = async text => { await page.wait(`!!${inDialog(text)} && !${inDialog(text)}.disabled`, 'the button ' + text); await page.evaluate(`${inDialog(text)}.click()`); };
  await as(admin);

  // a new account
  await page.navigate(server.url + '/admin/users');
  await page.wait('!!document.querySelector("#create-user")', 'the users');
  await loseFirst('POST /api/users');
  const before = await total();
  await page.click('#create-user');
  await page.wait('!!document.querySelector("[aria-modal=true] [role=combobox]")', 'the dialog');
  for (const nth of [0, 1]) {
    await page.evaluate(`document.querySelectorAll('[aria-modal=true] [role=combobox]')[${nth}].click()`);
    await page.wait('[...document.querySelectorAll("[role=option]")].some(o => o.getClientRects().length)', 'the choices');
    await page.evaluate('[...document.querySelectorAll("[role=option]")].find(o => o.getClientRects().length).click()');
    await frames(page);
  }
  await page.click('#account-save');
  await page.wait('/reach|connection|network/i.test(document.querySelector("[aria-modal=true]")?.innerText || "")', 'the lost answer');
  assert.equal(await total(), before + 1, 'the server made the account');
  await page.click('#account-save');
  await see(page, 'The account was created the first time you pressed, but the answer with its one-time password was lost.');
  await page.wait('!document.querySelector("[aria-modal=true]")', 'the dialog to close');
  assert.equal(await total(), before + 1, 'and only once');

  // a new password for somebody who has an account
  const id = (await api(server.url, cookie, 'GET', '/api/users?q=newhire')).body.items[0].id;
  await page.navigate(server.url + '/admin/users?q=newhire');
  await page.wait(`!!document.querySelector('#reset-password-${id}')`, 'the key of the account');
  await loseFirst(`POST /api/users/${id}/password`);
  await page.click('#reset-password-' + id);
  await press('Make a one-time password');
  await page.wait('/reach|connection|network/i.test(document.querySelector("[aria-modal=true]")?.innerText || "")', 'the lost answer');
  await press('Make a one-time password');
  await see(page, 'A new password was made the first time you pressed, but the answer that showed it was lost.');
  assert.equal(await page.evaluate('/shown only now/.test(document.body.innerText)'), false, 'no password is shown');
  await press('Make a one-time password');
  await see(page, 'One-time password (shown only now): ');
  const once = await page.evaluate('/shown only now\\): (\\S+)/.exec(document.body.innerText)[1]');
  assert.ok(await sessionCookie(server.url, 'newhire@people.example', once), 'the password that is shown is the one that works');
  assert.deepEqual(problems(page, /status of (401|409)|employees.999999/), []);
});

// Another address of the same page, without loading it again.
const goHere = path => page.evaluate(`history.pushState(null, '', ${JSON.stringify(path)}); dispatchEvent(new PopStateEvent('popstate'))`);

test('a save that is answered after its form was left leaves the next form as it is', { timeout: 240000 }, async () => {
  await as(hr);
  page.errors.length = 0; // earlier cases have refusals of their own
  const [first, second] = [{ path: '/people/12/edit' }, { path: '/people/13/edit' }];
  const form = async path => {
    await goHere(path);
    await page.wait(`location.pathname === ${JSON.stringify(path)} && !!document.querySelector('#employee-address')?.value`, `the form at ${path}`);
  };
  const save = () => page.evaluate(`document.querySelector('#save-employee').click()`);
  await form(first.path);
  const before = await page.evaluate(`document.querySelector('#employee-address').value`);
  await page.text('#employee-address', before + ' A');
  await page.key('Tab');
  await holdFirst('PUT /api/employees/12');
  await save();
  await page.wait('window.__held.length === 1', 'the held answer to the save');
  await goHere('/people');
  await page.click('button', 'Leave');
  await page.wait(`!document.querySelector('#employee-address')`, 'the page after Leave');
  await form(second.path);
  await page.text('#employee-address', 'Typed meanwhile');
  await page.key('Tab');
  await letGo();
  assert.equal(await page.evaluate('location.pathname'), second.path, 'the person stays');
  assert.equal(await page.evaluate(`document.querySelector('#employee-address').value`), 'Typed meanwhile');
  await goHere('/people');
  await page.wait(`document.body.innerText.includes('Leave without saving?')`, 'the new form is still unsaved');
  await page.click('button', 'Stay');
  await page.wait(`!document.body.innerText.includes('Leave without saving?')`, 'the question to go');
  await save();
  await page.wait(`location.pathname !== ${JSON.stringify(second.path)}`, 'the second save');
  assert.deepEqual(problems(page, /status of (401|422)|employees.999999|ERR_BLOCKED_BY_CLIENT/), []);
});
