import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, see, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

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
  await see(page, 'The email or password is not correct.');
  assert.equal(await page.evaluate('location.href'), before, 'a failed sign-in does not navigate');
  assert.equal(await page.evaluate('document.querySelector("#sign-in-email").value'), hr.email, 'the email is kept');
  assert.ok(await page.evaluate('!!document.querySelector("#sign-in")'), 'still on the sign-in page');

  await fill(page, 'Password', hr.password);
  await page.click('#sign-in');
  try { await page.wait('document.querySelector("h1")?.textContent.includes("Dashboard")', 'the home page'); } catch (error) { throw Error(error.message + '\nconsole: ' + JSON.stringify(page.errors).slice(0, 1500)); }
  await see(page, 'Kari Moen');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, signedOut), []);
});

test('C3 Route sweep: every navigation entry has its heading, its data and a clean page', { timeout: 60000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const total = (await api(server.url, cookie, 'GET', '/api/employees?pageSize=25')).body.total;
  await signIn(page, server.url, hr, 'Dashboard');
  const entries = await page.evaluate(`Array.from(document.querySelectorAll('nav a[href^="/"]')).map(a => ({ href: a.getAttribute('href'), name: a.textContent.trim() }))`);
  const hrefs = entries.map(e => e.href);
  for (const wanted of ['/', '/people', '/departments', '/leave', '/reviews', '/approvals', '/audit', '/settings']) assert.ok(hrefs.includes(wanted), `the navigation has ${wanted}: ${JSON.stringify(hrefs)}`);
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
  // An address that is no screen, and one that is declared but not built, show Not found in the shell.
  for (const path of ['/no/such/page', '/people/new']) {
    await page.navigate(server.url + path);
    await see(page, 'Page not found');
    assert.ok(await page.evaluate('!!document.querySelector("nav")'), `${path} is inside the shell`);
  }
  assert.deepEqual(problems(page, signedOut), []);
});

test('C2 Deep link and sign out: a filtered address survives sign-in, an expired session and sign-out', { timeout: 90000 }, async () => {
  await signIn(page, server.url, hr, 'Dashboard');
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
  await signIn(page, server.url, hr, 'Dashboard');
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
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'page 2 rows');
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
  await signIn(page, server.url, hr, 'Dashboard');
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
  for (const href of ['/departments', '/leave', '/people']) {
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
  await signIn(page, server.url, hr, 'Dashboard');
  await page.navigate(server.url + '/people');
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'directory rows');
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
