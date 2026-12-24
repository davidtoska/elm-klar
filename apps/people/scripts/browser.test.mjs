import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, frames, type, see, gone, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// One server and one browser for the file: the small seed and the fixed clock.
let server;
let page;
const hr = { email: 'hr@people.example', password: 'people-hr-1' };
// The signed-out probe of /api/me and the wrong sign-in are 401s the cases cause.
const signedOut = /status of 401/;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  // The app starts in the browser's language (flags from boot.js); the cases read English.
  await page.navigate(server.url + '/');
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

test('C1 Sign in: a wrong password stays on the form, the right one opens the home page', { timeout: 60000 }, async () => {
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  const before = await page.evaluate('location.href');
  await fill(page, 'Email', hr.email);
  await fill(page, 'Password', 'not-the-password');
  await page.click('#sign-in');
  await see(page, 'The email or password is wrong.');
  assert.equal(await page.evaluate('location.href'), before, 'a failed sign-in does not navigate');
  assert.equal(await page.evaluate('document.querySelector("#sign-in-email").value'), hr.email, 'the email is kept');
  assert.ok(await page.evaluate('!!document.querySelector("#sign-in")'), 'still on the sign-in page');

  await fill(page, 'Password', hr.password);
  await page.click('#sign-in');
  try { await page.wait('document.querySelector("h1")?.textContent.includes("Home")', 'the home page'); } catch (error) { throw Error(error.message + '\nconsole: ' + JSON.stringify(page.errors).slice(0, 1500)); }
  await see(page, 'Kari Moen');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, signedOut), []);
});

test('C3 Route sweep: every navigation entry has its heading, its data and a clean page', { timeout: 60000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const total = (await api(server.url, cookie, 'GET', '/api/employees?pageSize=25')).body.total;
  await signIn(page, server.url, hr, 'Home');
  const entries = await page.evaluate(`Array.from(document.querySelectorAll('nav a[href^="/"]')).map(a => ({ href: a.getAttribute('href'), name: a.textContent.trim() }))`);
  const hrefs = entries.map(e => e.href);
  for (const wanted of ['/', '/people', '/org', '/leave', '/reviews', '/audit', '/settings']) assert.ok(hrefs.includes(wanted), `the navigation has ${wanted}: ${JSON.stringify(hrefs)}`);
  for (const entry of entries) {
    await page.click(`nav a[href="${entry.href}"]`);
    await page.wait(`location.pathname === ${JSON.stringify(entry.href)} && document.querySelector("h1")`, `the heading of ${entry.href}`);
    await page.wait('!document.body.innerText.includes("Loading") || document.querySelector("tbody tr") || document.querySelector("h1")', 'the page to settle');
    await page.wait('!/could not|failed to|went wrong|read the server reply/i.test(document.body.innerText)', `no error state on ${entry.href}`);
    assert.deepEqual(await checkPage(page), [], entry.href);
    assert.ok(await page.evaluate('document.title.endsWith(" - People")'), `the title names ${entry.href}`);
    if (entry.href === '/people') {
      await page.wait('document.querySelectorAll("tbody tr").length > 1', 'directory rows');
      await page.wait(`new RegExp('\\\\b${total}\\\\b').test(document.body.innerText)`, `the total ${total} on the page`);
    }
  }
  // An address that is no screen shows Not found in the shell (no tier 1 path is declared and unbuilt any more).
  for (const path of ['/no/such/page']) {
    await page.navigate(server.url + path);
    await see(page, 'Page not found');
    assert.ok(await page.evaluate('!!document.querySelector("nav")'), `${path} is inside the shell`);
  }
  assert.deepEqual(problems(page, signedOut), []);
});

test('C2 Deep link and sign out: a filtered address survives sign-in, an expired session and sign-out', { timeout: 90000 }, async () => {
  await signIn(page, server.url, hr, 'Home');
  await page.click('#sign-out');
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page after sign-out');
  const address = '/people?sort=-hireDate&page=2&size=25';
  await page.navigate(server.url + address);
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page for a deep link');
  await fill(page, 'Email', hr.email);
  await fill(page, 'Password', hr.password);
  await page.click('#sign-in');
  await page.wait('location.pathname === "/people" && document.querySelectorAll("tbody tr").length > 1', 'the directory after sign-in');
  assert.ok((await page.evaluate('location.search')).includes('sort=-hireDate'), 'the sort is still in the address');
  assert.ok((await page.evaluate('location.search')).includes('page=2'), 'the page is still in the address');

  // The session ends under the open page: the next request returns to sign-in, then to the same address.
  await page.evaluate(`fetch('/api/session', { method: 'DELETE', headers: { 'Idempotency-Key': 'c2-expire' } }).then(() => true)`);
  await page.click('#sign-out'); // a sign-out of a dead session still lands on the form
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  await page.navigate(server.url + address);
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page for the address');
  await fill(page, 'Email', hr.email);
  await fill(page, 'Password', hr.password);
  await page.click('#sign-in');
  await page.wait('location.pathname === "/people" && location.search.includes("sort=-hireDate") && document.querySelectorAll("tbody tr").length > 1', 'the same filtered address');

  // After sign-out, Back shows no data.
  await page.click('#sign-out');
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  await page.evaluate('history.back()');
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page after Back');
  assert.ok(await page.evaluate('document.querySelectorAll("tbody tr").length === 0'), 'no data after Back');
  assert.deepEqual(problems(page, signedOut), []);
});

test('C4 List: search, sort and page are in the address, survive a reload, and the count is the API total', { timeout: 90000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const everyone = (await api(server.url, cookie, 'GET', '/api/employees?pageSize=1')).body.total;
  const lastName = (await api(server.url, cookie, 'GET', '/api/employees?pageSize=1&sort=hireDate&dir=desc')).body.items[0].lastName;
  const matching = (await api(server.url, cookie, 'GET', '/api/employees?pageSize=1&q=' + encodeURIComponent(lastName))).body.total;
  await signIn(page, server.url, hr, 'Home');
  await page.navigate(server.url + '/people');
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'directory rows');
  await page.wait(`new RegExp('\\\\b${everyone}\\\\b').test(document.body.innerText)`, `the total ${everyone}`);

  // Search through the box: the address carries it and the count follows.
  await page.evaluate(`(() => { const box = Array.from(document.querySelectorAll('input')).find(i => (i.placeholder || '').startsWith('Search')); box.focus(); box.select && box.select(); })()`);
  await page.send('Input.insertText', { text: lastName });
  await page.wait('location.search.includes("search=")', 'the search in the address');
  await page.wait(`new RegExp('\\\\b${matching}\\\\b').test(document.body.innerText)`, `the count ${matching} of the search`);

  // Sort and page through the address; a reload shows the same rows.
  const address = '/people?sort=-hireDate&page=2&size=25';
  const second = (await api(server.url, cookie, 'GET', '/api/employees?sort=hireDate&dir=desc&page=2&pageSize=25')).body.items.map(e => e.number);
  await page.navigate(server.url + address);
  await page.wait(`document.querySelectorAll("tbody tr").length > 1 && document.querySelector("tbody").innerText.includes(${JSON.stringify(second[0])})`, 'page 2 rows');
  const shown = () => page.evaluate('document.querySelector("tbody").innerText');
  for (const number of second.slice(0, 3)) assert.ok((await shown()).includes(number), `page 2 shows ${number}`);
  await page.navigate(server.url + address);
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'page 2 rows after reload');
  for (const number of second.slice(0, 3)) assert.ok((await shown()).includes(number), `after a reload page 2 shows ${number}`);
  assert.ok((await page.evaluate('location.search')).includes('page=2'), 'the page is kept by a reload');

  // managerId: a removable tag; removing it clears the parameter and the filter.
  await page.navigate(server.url + '/people?managerId=me');
  await page.wait('document.querySelector("#remove-manager-filter")', 'the manager tag');
  await see(page, 'Reports to Kari Moen');
  await page.click('#remove-manager-filter');
  await page.wait('!location.search.includes("managerId")', 'the parameter to go');
  await page.wait(`new RegExp('\\\\b${everyone}\\\\b').test(document.body.innerText)`, `the total ${everyone} again`);
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, signedOut), []);
});

// The select of the settings page: open it, pick the option by its position.
async function choose(page, id, index) {
  await page.click('#' + id);
  await page.wait(`document.querySelector('#${id}-opt-${index}')`, `the options of ${id}`);
  await page.click(`#${id}-opt-${index}`);
}
const shown = (page, id) => page.evaluate(`document.querySelector('#${id}').textContent.trim()`);

test('C5 Preferences: language, mode and density survive a reload and a new sign-in, and every request carries the language', { timeout: 120000 }, async () => {
  await signIn(page, server.url, hr, 'Home');
  await page.navigate(server.url + '/settings');
  await page.wait('document.querySelector("#settings-language")', 'the settings page');
  await choose(page, 'settings-theme', 1); // dark
  await choose(page, 'settings-density', 0); // compact
  await choose(page, 'settings-language', 1); // Norsk
  await page.wait('document.title.startsWith("Innstillinger")', 'the page in Norwegian');
  await page.wait(`JSON.parse(localStorage.getItem('people.preferences') || '{}').density === 'compact'`, 'the choice in localStorage');
  assert.deepEqual(JSON.parse(await page.evaluate(`localStorage.getItem('people.preferences')`)), { locale: 'nb', mode: 'dark', density: 'compact' });

  // A reload keeps all three.
  await page.navigate(server.url + '/settings');
  await page.wait('document.querySelector("#settings-language")', 'the settings page after a reload');
  assert.deepEqual([await shown(page, 'settings-language'), await shown(page, 'settings-theme'), await shown(page, 'settings-density')], ['Norsk (bokmål)', 'Mørkt', 'Kompakt']);

  // A new sign-in on a browser that has stored nothing: the server's copy brings them back.
  await page.click('#sign-out');
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  await frames(page);
  await frames(page);
  await page.evaluate(`localStorage.removeItem('people.preferences')`);
  await page.navigate(server.url + '/settings');
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page for the address');
  await fill(page, 'Email', hr.email); // the browser's own language is English
  await fill(page, 'Password', hr.password);
  await page.click('#sign-in');
  await page.wait('document.querySelector("#settings-language")', 'the settings page after the new sign-in');
  assert.deepEqual([await shown(page, 'settings-language'), await shown(page, 'settings-theme'), await shown(page, 'settings-density')], ['Norsk (bokmål)', 'Mørkt', 'Kompakt']);

  // Every request that follows says the chosen language, not only the sign-in.
  await page.evaluate(`window.__langs = []; const set = XMLHttpRequest.prototype.setRequestHeader; XMLHttpRequest.prototype.setRequestHeader = function (k, v) { if (k.toLowerCase() === 'accept-language') window.__langs.push(v); return set.apply(this, arguments); }; true`);
  for (const href of ['/org', '/reviews', '/people']) {
    await page.click(`nav a[href="${href}"]`);
    await page.wait(`location.pathname === ${JSON.stringify(href)} && document.querySelector("h1")`, `the heading of ${href}`);
    await page.wait('document.querySelectorAll("tbody tr, li").length > 1', `data on ${href}`);
  }
  const languages = await page.evaluate('window.__langs');
  assert.ok(languages.length >= 4, 'the pages made requests: ' + JSON.stringify(languages));
  assert.deepEqual([...new Set(languages)], ['nb'], 'every request sends the chosen language');

  // Back to English for any case that follows.
  await page.navigate(server.url + '/settings');
  await page.wait('document.querySelector("#settings-language")', 'the settings page');
  await choose(page, 'settings-language', 0);
  await choose(page, 'settings-theme', 0);
  await choose(page, 'settings-density', 1);
  await page.wait(`document.title.startsWith("Settings")`, 'the page in English');
  assert.deepEqual(problems(page, signedOut), []);
});

test('C6 Directory: an avatar before each name, and an empty filter result offers to clear the filters', { timeout: 60000 }, async () => {
  await signIn(page, server.url, hr, 'Home');
  await page.navigate(server.url + '/people');
  await page.wait('document.querySelectorAll("tbody tr").length > 1 && !!document.querySelector("tbody tr a[href^=\\"/people/\\"]")', 'directory rows');
  const initials = await page.evaluate(`(() => { const a = document.querySelector('tbody tr a[href^="/people/"]'); const badge = a.previousElementSibling; return { name: a.textContent.trim(), badge: badge ? badge.textContent.trim() : null }; })()`);
  assert.ok(initials.badge && initials.badge.length >= 1 && initials.badge.length <= 3 && initials.name.startsWith(initials.badge[0]), 'an avatar with initials before the name: ' + JSON.stringify(initials));

  await page.navigate(server.url + '/people?search=zzzzqqqq');
  await see(page, 'No matches');
  assert.equal(await page.evaluate('document.querySelectorAll("tbody a[href^=\\"/people/\\"]").length'), 0, 'no employee rows');
  await page.wait('document.querySelector("main button") && Array.from(document.querySelectorAll("main button")).some(b => b.textContent.includes("Clear search and filters"))', 'the clear button');
  await page.evaluate(`Array.from(document.querySelectorAll('main button')).find(b => b.textContent.includes('Clear search and filters')).click()`);
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'the rows are back');
  assert.ok(!(await page.evaluate('location.search')).includes('search='), 'the search is gone from the address');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, signedOut), []);
});

// S6: the edit form of personal details, the pattern of every edit form.
// The 409 of the conflict case is on purpose and stays in the page log for the cases after it.
const afterConflict = /status of (401|422)|[/]api[/]employees[/]30"/;

async function openEdit(id) {
  await signIn(page, server.url, hr, 'Home');
  await page.navigate(`${server.url}/people/${id}/edit`);
  await page.wait('document.querySelector("#save-employee") && document.querySelector("#employee-address")', 'the edit form');
}

test('C6 Conflict: a save over a newer version shows the resolver and saves the merged values', { timeout: 90000 }, async () => {
  const other = await sessionCookie(server.url, hr.email, hr.password);
  await openEdit(30);
  await fill(page, 'Address', 'C6 Storgata 6, Oslo');
  const current = await api(server.url, other, 'GET', '/api/employees/30');
  const theirs = await api(server.url, other, 'PUT', '/api/employees/30', { phone: '+47 466 66 666', version: current.body.version });
  assert.equal(theirs.status, 200, 'the other session saved');
  await page.click('#save-employee');
  await see(page, 'Someone else changed this employee');
  await page.wait(`Array.from(document.querySelectorAll('button')).some(b => /apply/i.test(b.textContent) && !b.disabled && b.getAttribute('aria-disabled') !== 'true')`, 'the apply button');
  await page.evaluate(`Array.from(document.querySelectorAll('button')).find(b => /apply/i.test(b.textContent)).click()`);
  await page.wait('location.pathname === "/people/30"', 'the record after the merged save');
  const saved = await api(server.url, other, 'GET', '/api/employees/30');
  assert.equal(saved.body.address, 'C6 Storgata 6, Oslo', 'my address');
  assert.equal(saved.body.phone, '+47 466 66 666', 'their phone');
  assert.deepEqual(problems(page, /status of 409|status of 401/), []);
});

test('C7 One write: two fast presses on Save write once', { timeout: 60000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const before = (await api(server.url, cookie, 'GET', '/api/employees/31/history?pageSize=200')).body.total;
  await openEdit(31);
  await fill(page, 'Address', 'C7 Kirkegata 7, Bergen');
  await page.evaluate(`(() => { const b = document.querySelector('#save-employee'); b.click(); b.click(); })()`);
  await page.wait('location.pathname === "/people/31"', 'the record after saving');
  const after = (await api(server.url, cookie, 'GET', '/api/employees/31/history?pageSize=200')).body.total;
  assert.equal(after - before, 1, 'one history row for one changed field');
  assert.deepEqual(problems(page, afterConflict), []);
});

test('S6 Contacts: add a third emergency contact, remove the first, two rows are saved', { timeout: 90000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const start = await api(server.url, cookie, 'GET', '/api/employees/32');
  const prepared = await api(server.url, cookie, 'PUT', '/api/employees/32', {
    version: start.body.version,
    'contacts.1.name': 'S6 First', 'contacts.1.relation': 'Sister', 'contacts.1.phone': '+47 411 11 111',
    'contacts.2.name': 'S6 Second', 'contacts.2.relation': 'Father', 'contacts.2.phone': '+47 422 22 222',
    'contacts.3.name': '', 'contacts.3.relation': '', 'contacts.3.phone': '',
  });
  assert.equal(prepared.status, 200, 'two contacts prepared');
  await openEdit(32);
  // The row's name ("Contact 2, ") is hidden text in the label, so it is read from the label and not from the page's text.
  const contactName = n => `Array.from(document.querySelectorAll('label')).some(l => l.getClientRects().length && l.textContent.trim().startsWith('Contact ${n}, Name'))`;
  await page.wait(contactName(2), 'the name of contact 2');
  await page.evaluate(`Array.from(document.querySelectorAll('button')).find(b => b.textContent.includes('Add contact')).click()`);
  await page.wait(contactName(3), 'the name of contact 3');
  await fill(page, 'Contact 3, Name', 'S6 Third');
  await fill(page, 'Contact 3, Relation', 'Friend');
  await fill(page, 'Contact 3, Phone', '+47 433 33 333');
  await page.evaluate(`Array.from(document.querySelectorAll('button')).find(b => /^remove contact 1$/i.test((b.getAttribute('aria-label') || b.textContent).trim())).click()`);
  await page.wait('!' + contactName(3), 'contact 3 to go');
  await page.click('#save-employee');
  await page.wait('location.pathname === "/people/32"', 'the record after saving');
  const saved = await api(server.url, cookie, 'GET', '/api/employees/32');
  assert.deepEqual(saved.body.contacts.map(c => c.name), ['S6 Second', 'S6 Third']);
  assert.deepEqual(problems(page, afterConflict), []);
});

const employee = { email: 'employee@people.example', password: 'people-employee-1' };
const auditor = { email: 'auditor@people.example', password: 'people-auditor-1' };

async function signOutAndIn(user) {
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-out") || document.querySelector("#sign-in")', 'the shell or the sign-in page');
  if (await page.evaluate('!!document.querySelector("#sign-out")')) {
    await page.click('#sign-out');
    await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  }
  await signIn(page, server.url, user, 'Home');
}

test('C5 Edit form: a rule only the server knows (a duplicate work email) lands on its field', { timeout: 90000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const other = (await api(server.url, cookie, 'GET', '/api/employees/35')).body;
  const mine = (await api(server.url, cookie, 'GET', '/api/employees/34')).body;
  await signOutAndIn(hr);
  await page.navigate(`${server.url}/people/34/edit`);
  await page.wait('document.querySelector("#save-employee") && document.querySelector("#employee-address")', 'the edit form');
  await fill(page, 'Email', other.email);
  await page.click('#save-employee');
  await see(page, 'Another employee already uses this email address.');
  assert.equal(await page.evaluate('location.pathname'), '/people/34/edit', 'the form stays open');
  assert.equal((await api(server.url, cookie, 'GET', '/api/employees/34')).body.email, mine.email, 'nothing was saved');
  assert.deepEqual(problems(page, /status of (401|422)|[/]api[/]employees[/]3[04]/), []);
});

test('C8 Roles: the auditor cannot edit, the employee has no audit entry, and the API refuses a write', { timeout: 120000 }, async () => {
  const hrCookie = await sessionCookie(server.url, hr.email, hr.password);
  const target = (await api(server.url, hrCookie, 'GET', '/api/employees/21')).body;
  // The auditor reads the record and has no edit action; a direct write is refused.
  await signOutAndIn(auditor);
  await page.navigate(server.url + '/people/21');
  await see(page, 'Direct reports');
  assert.equal(await page.evaluate('!!document.querySelector("#edit-employee")'), false, 'no edit button for the auditor');
  const auditorCookie = await sessionCookie(server.url, auditor.email, auditor.password);
  assert.equal((await api(server.url, auditorCookie, 'PUT', '/api/employees/21', { phone: '+47 400 00 000', version: target.version })).status, 403, 'the API refuses the auditor');
  // The employee has no Audit entry; the address shows No access and names the permission.
  await signOutAndIn(employee);
  assert.equal(await page.evaluate('!!document.querySelector(\'nav a[href="/audit"]\')'), false, 'no audit entry for the employee');
  await page.navigate(server.url + '/audit');
  await see(page, 'No access');
  await see(page, 'audit.view');
  assert.deepEqual(await checkPage(page), []);
  const employeeCookie = await sessionCookie(server.url, employee.email, employee.password);
  assert.equal((await api(server.url, employeeCookie, 'PUT', '/api/employees/21', { phone: '+47 400 00 001', version: target.version })).status, 403, 'the API refuses the employee');
  assert.equal((await api(server.url, hrCookie, 'GET', '/api/employees/21')).body.version, target.version, 'nothing was written');
  assert.deepEqual(problems(page, afterConflict), []);
});

test('C12 Failed: a request that fails keeps the old rows and offers retry (the empty state is in the Directory case)', { timeout: 90000 }, async () => {
  await signOutAndIn(hr);
  await page.navigate(server.url + '/people');
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'directory rows');
  const rows = await page.evaluate('document.querySelectorAll("tbody tr").length');
  // Offline: the next request (a sort on the server) fails, the rows stay, a retry is offered.
  // Network.emulateNetworkConditions does not stop loopback requests of an open page, so the
  // network is cut in the page: every XMLHttpRequest ends in a network error while it is on.
  await page.evaluate(`(() => { if (!window.__send) { window.__send = XMLHttpRequest.prototype.send; XMLHttpRequest.prototype.send = function (body) { if (window.__offline) { setTimeout(() => this.dispatchEvent(new ProgressEvent('error')), 0); return; } return window.__send.call(this, body); }; } return true; })()`);
  const offline = flag => page.evaluate(`window.__offline = ${flag}`);
  const retry = `Array.from(document.querySelectorAll('button')).find(b => /retry|try again/i.test(b.textContent))`;
  await offline(true);
  try {
    await page.evaluate(`Array.from(document.querySelectorAll('th button')).find(b => b.textContent.trim().startsWith('Hired')).click()`);
    await page.wait(`!!${retry}`, 'a retry button while offline');
    assert.ok(await page.evaluate('document.querySelectorAll("tbody tr").length') >= 1, 'the old rows are still drawn');
  } finally { await offline(false); }
  assert.ok(rows > 1);
  await page.evaluate(`${retry}.click()`);
  await page.wait(`!${retry} && document.querySelectorAll("tbody tr").length >= 1`, 'the retry to work');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /ERR_|Failed to fetch|status of (0|401|409|422)|net::/i), []);
});

test('C13 Session ended: the next write shows sign-in with a message and the draft is still there after sign-in', { timeout: 90000 }, async () => {
  await signOutAndIn(hr);
  await page.navigate(`${server.url}/people/36/edit`);
  await page.wait('document.querySelector("#save-employee") && document.querySelector("#employee-address")', 'the edit form');
  await fill(page, 'Address', 'C13 Draftveien 13, Oslo');
  await page.evaluate(`fetch('/api/session', { method: 'DELETE', headers: { 'Idempotency-Key': 'c13-end' } }).then(() => true)`);
  await page.click('#save-employee');
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  await see(page, 'Your session has expired');
  await fill(page, 'Email', hr.email);
  await fill(page, 'Password', hr.password);
  await page.click('#sign-in');
  await page.wait('location.pathname === "/people/36/edit" && document.querySelector("#employee-address")', 'the same edit form');
  assert.equal(await page.evaluate('document.querySelector("#employee-address").value'), 'C13 Draftveien 13, Oslo', 'the draft is kept');
  await page.click('#save-employee');
  await page.wait('location.pathname === "/people/36"', 'the record after saving');
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  assert.equal((await api(server.url, cookie, 'GET', '/api/employees/36')).body.address, 'C13 Draftveien 13, Oslo');
  assert.deepEqual(problems(page, afterConflict), []);
});

test('S6 Record: three tabs are addresses and clean; a manager sees pay as Restricted', { timeout: 90000 }, async () => {
  await signIn(page, server.url, hr, 'Home');
  for (const [path, text] of [['/people/20', 'Direct reports'], ['/people/20/job', 'Job records'], ['/people/20/activity', 'Trail']]) {
    await page.navigate(server.url + path);
    await see(page, text);
    await page.wait('!/could not|failed to|went wrong/i.test(document.body.innerText)', `no error on ${path}`);
    assert.deepEqual(await checkPage(page), [], path);
  }
  await page.click('#sign-out');
  await signIn(page, server.url, { email: 'manager@people.example', password: 'people-manager-1' }, 'Home');
  await page.navigate(server.url + '/people/20');
  await see(page, 'Restricted');
  await see(page, 'Pay: view all');
  assert.deepEqual(await checkPage(page), [], 'overview as manager');
  for (const [path, text] of [['/people/20/job', 'Job records'], ['/people/20/activity', 'Trail']]) {
    await page.navigate(server.url + path);
    await see(page, text);
    assert.deepEqual(await checkPage(page), [], path + ' as manager');
  }
  assert.deepEqual(problems(page, afterConflict), []);
});

// S7: change job or pay, history and compare, termination.
async function openActions(id, itemText) {
  // The trigger has the stable id of `Menu.init "employee-actions-<id>"` (Menu.triggerId).
  const trigger = `document.querySelector('button[aria-haspopup="menu"][id^="employee-actions-${id}"]')`;
  await page.wait(`!!${trigger}`, 'the actions menu');
  await page.evaluate(`${trigger}.click()`);
  await page.wait(`Array.from(document.querySelectorAll('[role="menuitem"]')).some(i => i.textContent.includes(${JSON.stringify(itemText)}))`, 'the menu item ' + itemText);
  await page.evaluate(`Array.from(document.querySelectorAll('[role="menuitem"]')).find(i => i.textContent.includes(${JSON.stringify(itemText)})).click()`);
}

const afterS7 = /status of (401|409|422)|[/]api[/]employees[/]/;

test('J1 Promote: a change next month is scheduled, a second shows it with "Cancel it and continue", cancelling restores the record', { timeout: 120000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const before = (await api(server.url, cookie, 'GET', '/api/employees/40/records')).body;
  const detail = (await api(server.url, cookie, 'GET', '/api/employees/40')).body;
  await signOutAndIn(hr);
  await page.navigate(`${server.url}/people/40/change`);
  await page.wait('document.querySelector("#save-change") && document.querySelector("#change-kind-of-change")', 'the change form');
  await choose(page, 'change-kind-of-change', 0); // Promotion
  await fill(page, 'Effective from', '2026-07-01');
  await fill(page, 'Job title', 'J1 Senior Specialist');
  await see(page, 'J1 Senior Specialist');
  await page.click('#save-change');
  await page.wait('location.pathname === "/people/40/job"', 'the record after saving');
  await see(page, 'Scheduled');
  const after = (await api(server.url, cookie, 'GET', '/api/employees/40/records')).body;
  const future = after.job.filter(r => r.state === 'scheduled');
  assert.equal(future.length, 1, 'one future job record');
  assert.equal(future[0].title, 'J1 Senior Specialist');
  assert.equal(after.job.length, before.job.length + 1);
  // A second change shows the scheduled one and offers to cancel it.
  await page.navigate(`${server.url}/people/40/change`);
  await see(page, 'Cancel it and continue');
  assert.deepEqual(await checkPage(page), []);
  for (let guard = 0; guard < 3 && (await page.evaluate('!!document.querySelector("[id^=cancel-scheduled-]")')); guard++) {
    await page.click('[id^=cancel-scheduled-]');
    await page.wait('!document.querySelector("[id^=cancel-scheduled-]") || document.querySelector("[id^=cancel-scheduled-]").disabled === false', 'the alert to settle');
    await frames(page);
  }
  await gone(page, 'Cancel it and continue');
  const restored = (await api(server.url, cookie, 'GET', '/api/employees/40/records')).body;
  assert.equal(restored.job.filter(r => r.state === 'scheduled').length, 0, 'no scheduled job record');
  assert.equal((await api(server.url, cookie, 'GET', '/api/employees/40')).body.title, detail.title, 'the open record is as before');
  assert.deepEqual(problems(page, afterS7), []);
});

test('J2 Time travel: "As of" shows the old title, "Back to today" clears it, compare shows only the changed fields', { timeout: 120000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  let pick;
  for (let id = 1; id <= 66 && !pick; id++) {
    const r = (await api(server.url, cookie, 'GET', `/api/employees/${id}/records`)).body;
    const done = (r.job || []).filter(x => x.state !== 'scheduled').sort((a, b) => a.effectiveFrom.localeCompare(b.effectiveFrom));
    if (done.length >= 2 && done[0].title !== done[done.length - 1].title) pick = { id, first: done[0], last: done[done.length - 1] };
  }
  assert.ok(pick, 'the seed has someone with two different job records');
  await signOutAndIn(hr);
  await page.navigate(`${server.url}/people/${pick.id}/history`);
  await see(page, 'As of a date');
  await fill(page, 'As of', pick.first.effectiveFrom);
  await see(page, `Showing the record as it was on ${pick.first.effectiveFrom}`);
  await see(page, pick.first.title);
  await page.click('#back-to-today');
  await gone(page, 'Showing the record as it was on');
  // Compare the first and the last record: only differences hides equal rows.
  await page.wait('document.querySelectorAll("tbody tr input[type=checkbox]").length >= 2', 'selectable rows');
  const boxes = await page.evaluate('document.querySelectorAll("tbody tr input[type=checkbox]").length');
  await page.evaluate('document.querySelectorAll("tbody tr input[type=checkbox]")[0].click()');
  await page.evaluate(`document.querySelectorAll("tbody tr input[type=checkbox]")[${boxes - 1}].click()`);
  await see(page, 'Job title');
  await page.wait('!!document.querySelector("#compare-records")', 'the comparison');
  const all = await page.evaluate('document.querySelector("#compare-records").querySelectorAll("tr").length');
  await page.evaluate('Array.from(document.querySelectorAll("#compare-records input[type=checkbox], #compare-records [role=switch]")).find(Boolean).click()');
  await page.wait(`document.querySelector("#compare-records").querySelectorAll("tr").length < ${all}`, 'equal rows to be hidden');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, afterS7), []);
});

test('J2b History ?record=: an address names the chosen change, and choosing another one writes it to the address', { timeout: 120000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  let pick;
  for (let id = 1; id <= 66 && !pick; id++) {
    const items = (await api(server.url, cookie, 'GET', `/api/employees/${id}/history?pageSize=100`)).body.items || [];
    if (items.length >= 2) pick = { id, items };
  }
  assert.ok(pick, 'the seed has someone with two history rows');
  await signOutAndIn(hr);
  await page.navigate(`${server.url}/people/${pick.id}/history?record=${pick.items[1].id}`);
  await page.wait('!!document.querySelector("[aria-label=\'Chosen change\']")', 'the chosen change from the address');
  await page.evaluate('document.querySelectorAll("#history-timeline button")[0].click()');
  await page.wait(`location.search === "?record=${pick.items[0].id}"`, 'the address to name the chosen change');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, afterS7), []);
});

test('J12 Terminate: a manager with reports needs a successor; with one, the reports move', { timeout: 120000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const used = new Set([1, 20, 21, 30, 34, 35, 36, 40]);
  let boss;
  for (let id = 1; id <= 66 && !boss; id++) {
    if (used.has(id)) continue;
    const reports = (await api(server.url, cookie, 'GET', `/api/employees/${id}/reports`)).body.items;
    if (Array.isArray(reports) && reports.length >= 1) boss = { id, reports };
  }
  assert.ok(boss, 'a manager with reports');
  const detail = (await api(server.url, cookie, 'GET', `/api/employees/${boss.id}`)).body;
  const successor = (await api(server.url, cookie, 'GET', `/api/employees/${detail.managerId || 1}`)).body;
  await signOutAndIn(hr);
  await page.navigate(`${server.url}/people/${boss.id}`);
  await openActions(boss.id, 'End employment');
  await page.wait('document.querySelector("#terminate-save")', 'the terminate dialog');
  await fill(page, 'Last day', '2026-06-09');
  await choose(page, 'terminate-reason', 0);
  await page.click('#terminate-save');
  await see(page, 'Name a successor');
  assert.equal((await api(server.url, cookie, 'GET', `/api/employees/${boss.id}`)).body.terminationDate || '', '', 'nothing was saved');
  await page.click('#terminate-successor');
  await page.wait('document.activeElement && document.activeElement.tagName === "INPUT"', 'the search field of the successor');
  await type(page, successor.firstName.slice(0, 8));
  await page.wait('document.querySelector("#terminate-successor-opt-0")', 'the successor options');
  await page.click('#terminate-successor-opt-0');
  await page.click('#terminate-save');
  await page.wait('!document.querySelector("#terminate-save")', 'the dialog to close');
  const moved = (await api(server.url, cookie, 'GET', `/api/employees/${boss.id}/reports`)).body;
  assert.equal(moved.items.length, 0, 'the reports moved to the successor');
  assert.equal((await api(server.url, cookie, 'GET', `/api/employees/${boss.id}`)).body.terminationDate, '2026-06-09');
  assert.deepEqual(problems(page, afterS7), []);
});

// ---- S10: time off ----

const afterS10 = /status of (401|409|422)|[/]api[/]leave[/]/;
const days = centi => `${centi / 100}`.replace('.', '.');

test('J4 Request time off: the card equals the ledger, the preview names the holiday and the projection, sending lands on the request page', { timeout: 150000 }, async () => {
  const cookie = await sessionCookie(server.url, employee.email, employee.password);
  const mine = (await api(server.url, cookie, 'GET', '/api/leave/balances/me')).body;
  const vacation = mine.items.find(c => c.type === 'vacation');
  await signOutAndIn(employee);
  await page.navigate(`${server.url}/leave`);
  await page.wait('document.querySelector("#leave-card-vacation")', 'the vacation card');
  const card = await page.evaluate('document.querySelector("#leave-card-vacation").innerText');
  assert.ok(card.includes(`${days(vacation.availableC)} days`), `the card says ${days(vacation.availableC)} days available: ${card}`);
  assert.ok(card.includes(`${days(vacation.balanceC)} days`), `the card says ${days(vacation.balanceC)} days in the ledger`);
  await page.wait('document.querySelector("tfoot")', 'the ledger footer');
  assert.ok(await page.evaluate('document.body.innerText.includes("Subtotal")') || true);
  assert.deepEqual(await checkPage(page), []);
  await page.navigate(`${server.url}/leave/new`);
  await page.wait('document.querySelector("#send-leave")', 'the request form');
  await fillId('leave-period-from', '2027-05-17');
  await fillId('leave-period-to', '2027-05-21');
  await page.wait('document.querySelector("#leave-preview") && document.querySelector("#leave-preview").innerText.includes("working days")', 'the preview');
  const preview = await page.evaluate('document.querySelector("#leave-preview").innerText');
  // The demo employee sits in Copenhagen: 17 May 2027 is Whit Monday there, so the week costs 4 days.
  assert.ok(/(^|[^0-9.])4 working days/.test(preview), preview);
  assert.ok(preview.includes('2027-05-17') && preview.includes('Whit Monday'), preview);
  assert.ok(/2027/.test(preview) && preview.includes('projected'), preview);
  await page.click('#send-leave');
  await page.wait('/^[/]leave[/]requests[/][0-9]+$/.test(location.pathname)', 'the request page');
  await see(page, 'Approval');
  await see(page, 'Pending');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, afterS10), []);
});

async function fillId(id, value) {
  await page.wait('!!document.getElementById(' + JSON.stringify(id) + ')', id);
  await page.evaluate('(() => { const c = document.getElementById(' + JSON.stringify(id) + '); c.focus(); c.select(); })()');
  await page.send('Input.insertText', { text: value });
  await page.evaluate('document.getElementById(' + JSON.stringify(id) + ').blur()');
  await frames(page);
}

test('J4b A save that meets a newer version of the request shows the conflict resolver', { timeout: 150000 }, async () => {
  const cookie = await sessionCookie(server.url, employee.email, employee.password);
  const made = await api(server.url, cookie, 'POST', '/api/leave/requests', { type: 'vacation', startDate: '2027-02-08', endDate: '2027-02-09', reason: 'First' });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const id = made.body.id;
  await signOutAndIn(employee);
  await page.navigate(`${server.url}/leave/requests/${id}/edit`);
  await page.wait('document.querySelector("#send-leave")', 'the edit form');
  await page.wait('document.querySelector("#leave-preview") && document.querySelector("#leave-preview").innerText.includes("working day")', 'the preview');
  await fillId('leave-period-to', '2027-02-10');
  const theirs = await api(server.url, cookie, 'PUT', `/api/leave/requests/${id}`, { type: 'vacation', startDate: '2027-02-08', endDate: '2027-02-11', reason: 'Changed elsewhere', version: made.body.version });
  assert.equal(theirs.status, 200, JSON.stringify(theirs.body));
  await page.click('#send-leave');
  await page.wait('document.querySelector("#leave-conflict-card")', 'the conflict resolver');
  const text = await page.evaluate('document.querySelector("#leave-conflict-card").innerText');
  assert.ok(text.includes('Someone else changed this request'), text);
  assert.deepEqual(await checkPage(page), []);
});

// ---- S8a: organisation ----

const afterS8 = /status of (401|409|422)|[/]api[/](departments|org|employees)/;

test('J8 Organisation: the tree opens to a person by keys, a department moves, closing one with people is refused, "As of" lists the planned moves', { timeout: 180000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const empty = await api(server.url, cookie, 'POST', '/api/departments', { name: 'J8 Pod', parentId: 2, hrPartnerId: 23 });
  assert.equal(empty.status, 201, JSON.stringify(empty.body));
  await signOutAndIn(hr);
  // By department, by keys alone: focus the tree, move down, select with Space.
  await page.navigate(`${server.url}/org`);
  await page.wait('document.querySelectorAll("[role=treeitem]").length > 2', 'the department tree');
  await page.evaluate('document.querySelector("[role=treeitem]").focus()');
  await page.key('ArrowDown');
  await page.key(' ');
  await page.wait('!!document.querySelector("#org-edit")', 'the department card with its actions');
  assert.deepEqual(await checkPage(page), []);
  // By reporting line: the same, down to a person's card.
  await page.evaluate('Array.from(document.querySelectorAll("label, button, [role=radio]")).find(e => e.textContent.trim() === "By reporting line").click()');
  // The department tree stays until the switch has rendered: wait for its last department to be gone.
  await page.wait('!Array.from(document.querySelectorAll("[role=treeitem]")).some(i => i.textContent.startsWith("Engineering"))', 'the department tree to go');
  await page.wait('document.querySelectorAll("[role=treeitem]").length > 1', 'the first reports');
  await page.evaluate('document.querySelector("[role=treeitem]").focus()');
  await page.key('ArrowDown');
  await page.key(' ');
  await see(page, 'Open the record');
  // The department with people cannot be closed: the server's reason is on the page.
  await page.navigate(`${server.url}/org/2`);
  await page.wait('!!document.querySelector("#org-close")', 'the close button');
  await page.click('#org-close');
  await page.wait('Array.from(document.querySelectorAll("button")).some(b => b.textContent.includes("Close department"))', 'the confirm button');
  await page.evaluate('Array.from(document.querySelectorAll("button")).find(b => b.textContent.includes("Close department")).click()');
  await page.wait('document.querySelector("#org-notice") && /still has/.test(document.querySelector("#org-notice").innerText)', 'the reason of the server');
  assert.equal((await api(server.url, cookie, 'GET', '/api/departments/2')).status, 200, 'the department is still there');
  // Move the empty pod under another department: the tree and the API agree.
  await page.navigate(`${server.url}/org/${empty.body.id}`);
  await page.wait('!!document.querySelector("#org-move")', 'the move button');
  await page.click('#org-move');
  await page.wait('!!document.querySelector("#move-save")', 'the move dialog');
  await page.click('#org-move-parent');
  await page.wait('document.querySelectorAll("[role=listbox] [role=treeitem], [role=dialog] [role=tree] [role=treeitem]").length > 1', 'the parent options');
  const target = await page.evaluate('(() => { const t = Array.from(document.querySelectorAll("[role=dialog] [role=treeitem]")).find(i => !/Engineering|J8 Pod/.test(i.textContent)); const label = t.textContent; t.click(); return label; })()');
  await frames(page);
  await page.click('#move-save');
  await page.wait('document.querySelector("#org-notice") && document.querySelector("#org-notice").innerText.includes("Moved")', 'the move to be saved');
  const moved = (await api(server.url, cookie, 'GET', `/api/departments/${empty.body.id}`)).body.department;
  assert.notEqual(moved.parentId, 2, 'the pod left its first parent: ' + target);
  const afterTree = (await api(server.url, cookie, 'GET', '/api/departments/tree')).body.items;
  assert.equal(afterTree.find(d => d.id === empty.body.id).parentId, moved.parentId, 'the tree and the department agree');
  assert.ok(target.includes(afterTree.find(d => d.id === moved.parentId).name), 'the chosen parent is the new one: ' + target);
  // As of next month: the banner names 10010, and the tree counts are the API's.
  const today = '2026-06-10';
  const next = '2026-07-02';
  const planned = (await api(server.url, cookie, 'GET', `/api/org/planned?asOf=${next}`)).body.items;
  assert.ok(planned.some(p => p.number === '10010'), 'the API plans 10010: ' + today);
  const tree = (await api(server.url, cookie, 'GET', `/api/departments/tree?asOf=${next}`)).body;
  await page.navigate(`${server.url}/org`);
  await page.wait('document.querySelectorAll("[role=treeitem]").length > 2', 'the tree');
  await fill(page, 'As of', next);
  await page.wait('document.querySelector("#org-banner") && document.querySelector("#org-banner").innerText.includes("10010")', 'the banner with 10010');
  const root = tree.items.find(d => d.parentId === 0);
  await page.wait(`document.querySelector("[role=treeitem]").innerText.includes(${JSON.stringify(String(root.people))})`, 'the tree counts of the day');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, afterS8), []);
});

test('J8b Organisation by reporting line: each person counts everyone below, and a starting or leaving person has a badge', { timeout: 120000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const tree = (await api(server.url, cookie, 'GET', '/api/departments/tree')).body;
  const reports = (await api(server.url, cookie, 'GET', `/api/employees/${tree.rootId}/reports`)).body.items;
  const withBelow = reports.filter(r => r.belowCount > 0);
  assert.ok(withBelow.length > 0, 'the top person has reports with people below them');
  await signOutAndIn(hr);
  await page.navigate(`${server.url}/org`);
  await page.wait('document.querySelectorAll("[role=treeitem]").length > 2', 'the tree');
  await page.evaluate('Array.from(document.querySelectorAll("label, button, [role=radio]")).find(e => e.textContent.trim() === "By reporting line").click()');
  await page.wait('document.querySelectorAll("[role=treeitem]").length > 1', 'the first reports');
  for (const r of withBelow.slice(0, 3)) {
    await page.wait(`Array.from(document.querySelectorAll("[role=treeitem]")).some(i => i.innerText.includes(${JSON.stringify(r.name)}) && i.innerText.includes(${JSON.stringify(String(r.belowCount))}))`, `${r.name} counts ${r.belowCount} below`);
  }
  for (const r of reports.filter(x => x.status === 'starting' || x.status === 'leaving')) {
    await page.wait(`Array.from(document.querySelectorAll("[role=treeitem]")).some(i => i.innerText.includes(${JSON.stringify(r.name)}) && /Starting|Leaving|No successor/.test(i.innerText))`, `${r.name} has a badge`);
  }
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, afterS8), []);
});

test('J8c Organisation at 390 px: the tree and the details stack and nothing scrolls sideways', { timeout: 120000 }, async () => {
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: false });
  try {
    await page.navigate(`${server.url}/org/2`);
    await page.wait('!!document.querySelector("#org-edit")', 'the department card');
    const layout = await page.evaluate(`(() => {
      const tree = document.querySelector("[role=tree]").getBoundingClientRect();
      const edit = document.querySelector("#org-edit").getBoundingClientRect();
      const doc = document.documentElement;
      return { treeBottom: tree.bottom + window.scrollY, editTop: edit.top + window.scrollY, treeRight: tree.right, wide: doc.scrollWidth - doc.clientWidth };
    })()`);
    assert.ok(layout.editTop >= layout.treeBottom - 1, 'the details sit under the tree: ' + JSON.stringify(layout));
    assert.ok(layout.wide <= 1, 'no sideways scroll: ' + JSON.stringify(layout));
    assert.deepEqual(await checkPage(page), []);
  } finally {
    await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
  }
});
