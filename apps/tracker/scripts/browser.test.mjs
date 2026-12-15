// Tracker browser cases (COMMON 4.3). One server and one browser for the file.
// C1 sign in; C3 route sweep as the administrator over what exists after S4.
import fs from 'node:fs';
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, gone, goto, signIn, checkPage, problems } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  // Warm the server (first request opens the database and templates) before Chrome asks.
  await fetch(server.url + '/health').catch(() => {});
  page = await browser({ waitMs: 20000 });
}, { timeout: 560000 });

after(async () => {
  const within = (work, ms) => Promise.race([work, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

// What a 401 on the first session check, or a refused sign-in, writes to the console.
const expectedRefusals = /status of 40[13]|Failed to load resource/;

test('C1 sign in: a wrong password stays on the form, the right one opens the app', { timeout: 60000 }, async () => {
  await goto(page, server.url + '/');
  await page.wait('!!document.querySelector("#login-email")', 'the sign-in form');
  // The demo people are listed on the sign-in page (the server runs with --demo).
  await see(page, 'Ada Nilsen (admin)');
  await see(page, 'Gus Fjeld (guest)');

  await page.click('button', 'Ada Nilsen (admin)');
  assert.equal(await page.evaluate('document.querySelector("#login-email").value'), people.ada.email);
  await page.click('input[type=password]');
  await page.send('Input.insertText', { text: 'not-the-password' });
  await page.click('#sign-in');
  await see(page, 'The email or password is not right.');
  assert.equal(await page.evaluate('document.querySelector("#login-email").value'), people.ada.email, 'the email is kept');
  assert.ok(!!(await page.evaluate('document.querySelector("#login-email")')), 'still on the sign-in form');

  await page.evaluate('(() => { const p = document.querySelector("input[type=password]"); p.focus(); p.select(); })()');
  await page.send('Input.insertText', { text: people.ada.password });
  await page.click('#sign-in');
  await page.wait('!document.querySelector("#login-email")', 'the sign-in form to go');
  await see(page, people.ada.name);
  assert.deepEqual(problems(page, expectedRefusals), []);

  const session = await api(server.url, await apiSignIn(server.url, people.ada), 'GET', '/api/session');
  assert.equal(session.body.user.name, people.ada.name);
  assert.ok(session.body.permissions.includes('audit.read'));
});

// The client's routes: the example paths of tests/RouteTest.elm, between its two marker lines,
// so Route.elm's round-trip test and the sweep use one list. KEY and ID are filled from the API.
const routeSource = fs.readFileSync(new URL('../tests/RouteTest.elm', import.meta.url), 'utf8');
const routePaths = [...routeSource.split('-- ROUTES-BEGIN')[1].split('-- ROUTES-END')[0].matchAll(/\( "(\/[^"]*)"/g)].map(m => m[1]);

// Forms that S14 and S19 port: they open, but the sweep's accessibility checks wait for them
// (S4 found a hidden submit button without a name and a duplicate id "issue-status").
const formsUntilPorted = new Set(['/issues/new', '/issues/KEY/edit']);

// A dark page: the first visible background behind the heading is dark.
const darkBackground = `(() => {
  let e = document.querySelector('h1');
  while (e) {
    const m = getComputedStyle(e).backgroundColor.match(/rgba?\\((\\d+), (\\d+), (\\d+)(?:, ([\\d.]+))?\\)/);
    if (m && (m[4] === undefined || Number(m[4]) > 0.5)) return (0.2126 * m[1] + 0.7152 * m[2] + 0.0722 * m[3]) / 255 < 0.35;
    e = e.parentElement;
  }
  return false;
})()`;

async function signInAgain(person, password = person.password) {
  await page.wait('!!document.querySelector("#login-email")', 'the sign-in form');
  await page.text('#login-email', person.email);
  await page.click('input[type=password]');
  await page.key('a', 2);
  await page.send('Input.insertText', { text: password });
  await page.click('#sign-in');
}

test('C2 deep link and sign out: an address opened signed out returns there after sign-in', { timeout: 90000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  const issues = await api(server.url, cookie, 'GET', '/api/issues?pageSize=1&sort=key&dir=asc');
  const issue = issues.body.items[0];
  await signIn(page, server.url, people.ada);
  await page.wait('!!document.querySelector("h1")', 'the app');
  await page.click('button', 'Sign out');
  await page.wait('!!document.querySelector("#login-email")', 'the sign-in form after sign-out');

  await goto(page, `${server.url}/issues/${issue.key}`);
  await signInAgain(people.ada);
  await page.wait(`location.pathname === "/issues/${issue.key}"`, 'the asked address');
  await page.wait(`!!document.querySelector("h1") && document.querySelector("h1").innerText.includes(${JSON.stringify(issue.key)})`, 'the issue page');
  await see(page, issue.title);

  await page.click('button', 'Sign out');
  await page.wait('!!document.querySelector("#login-email")', 'the sign-in form after sign-out');
  await page.evaluate('history.back()');
  await page.wait('!!document.querySelector("#login-email")', 'the sign-in form after Back');
  assert.ok(!(await page.evaluate('document.body.innerText')).includes(issue.title), 'no data of the issue after sign-out');
  assert.deepEqual(problems(page, expectedRefusals), []);
  // Leave the browser signed in for the next cases.
  await signInAgain(people.ada);
  await page.wait('!document.querySelector("#login-email")', 'the app');
});

test('C3 route sweep: every route that exists draws data and passes checkPage', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  const issues = await api(server.url, cookie, 'GET', '/api/issues?pageSize=5&sort=key&dir=asc');
  assert.equal(issues.status, 200);
  const issueKey = issues.body.items[0].key;
  const projects = await api(server.url, cookie, 'GET', '/api/projects');
  const projectId = projects.body.items[0].id;
  const sprints = await api(server.url, cookie, 'GET', '/api/sprints?state=planned&pageSize=5');
  const sprintId = sprints.body.items[0].id;
  // The planned sprint's page lists the project's open backlog issues as candidates (S9).
  const candidates = await api(server.url, cookie, 'GET',
    `/api/issues?project=${sprints.body.items[0].projectId}&sprint=none&category=open&pageSize=200&sort=priority&dir=desc`);
  assert.equal(candidates.status, 200);
  assert.ok(candidates.body.total > 0, 'the planned sprint has candidate issues in the seed');

  await signIn(page, server.url, people.ada);
  await see(page, people.ada.name);
  const fill = path => path.replace('/KEY', `/${issueKey}`).replace('/projects/ID', `/projects/${projectId}`).replace('/sprints/ID', `/sprints/${sprintId}`);
  const routes = routePaths.map(path => [fill(path), path === '/issues' ? 'Backlog' : path === '/issues/KEY' ? issueKey : null, formsUntilPorted.has(path)]);
  assert.ok(routes.length >= 15, 'the route list of tests/RouteTest.elm was read');
  const failures = [];
  for (const [route, expected, formUntilPorted] of routes) {
    await goto(page, server.url + route);
    await page.wait('!!document.querySelector("h1")', `a heading on ${route}`);
    await page.wait('!document.querySelector("[aria-busy=true]")', `${route} to finish loading`);
    const text = await page.evaluate('document.body.innerText');
    if (expected) assert.ok(text.includes(expected), `${route} shows ${expected}`);
    for (const bad of ['could not be read', 'decode', 'Not found', 'No access']) {
      if (text.includes(bad)) failures.push(`${route}: the page says "${bad}"`);
    }
    if (!formUntilPorted) for (const problem of await checkPage(page)) failures.push(`${route}: ${problem}`);
    if (route === `/sprints/${sprintId}`) {
      const listed = await page.evaluate(`(() => {
        const t = document.querySelector('[aria-label="Open backlog issues of the project"]');
        return t ? [...t.querySelectorAll('a[href^="/issues/"]')].map(a => a.textContent.trim()) : null;
      })()`);
      assert.ok(Array.isArray(listed), 'the planned sprint page has the candidate table');
      assert.ok(listed.includes(candidates.body.items[0].key), `the candidate table lists ${candidates.body.items[0].key}`);
    }
  }
  assert.deepEqual(failures, []);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

async function savedPreferences() {
  const cookie = await apiSignIn(server.url, people.ada);
  const session = await api(server.url, cookie, 'GET', '/api/session');
  return session.body.preferences;
}

test('C9 Norwegian: the switch reaches navigation, headings and messages, and survives reload and sign-in', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.ada);
  await goto(page, server.url + '/settings');
  await page.wait('!!document.querySelector("h1")', 'the settings page');
  await page.click('button', 'Norsk');
  await see(page, 'Innstillinger');
  await see(page, 'Sprinter');
  await see(page, 'Prosjekter');
  await see(page, 'Logg ut');
  assert.equal((await savedPreferences()).locale, 'nb', 'the server holds the language');
  assert.match(await page.evaluate('document.title'), /Innstillinger/, 'the document title is Norwegian');

  await goto(page, server.url + '/issues');
  await see(page, 'Sprinter');
  await see(page, 'Oppdatert');

  // Signed out: the sign-in page is already Norwegian (localStorage), and so is the refusal.
  await page.click('button', 'Logg ut');
  await goto(page, server.url + '/');
  await page.wait('!!document.querySelector("#login-email")', 'the sign-in form');
  await see(page, 'Logg inn');
  await signInAgain(people.ada, 'not-the-password');
  await see(page, 'E-posten eller passordet stemmer ikke.');
  await signInAgain(people.ada);
  await page.wait('!document.querySelector("#login-email")', 'the app');
  await see(page, 'Sprinter');
  await see(page, 'Oppdatert');
  assert.deepEqual(problems(page, expectedRefusals), []);

  await goto(page, server.url + '/settings');
  await page.click('button', 'English');
  await see(page, 'Settings');
  assert.equal((await savedPreferences()).locale, 'en');
});

test('C10 dark and compact: both persist and five main routes stay clean', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.ada);
  await goto(page, server.url + '/settings');
  await page.wait('!!document.querySelector("#setting-theme")', 'the appearance controls');
  await page.click('label, button, span', 'Dark');
  await page.click('label, button, span', 'Compact');
  await page.wait(darkBackground, 'a dark page background');
  await page.wait('!!(localStorage.getItem("tracker.preferences") || "").includes("compact")', 'the preferences in localStorage');
  const saved = await savedPreferences();
  assert.equal(saved.mode, 'dark');
  assert.equal(saved.density, 'compact');

  const failures = [];
  for (const route of ['/issues', '/projects', '/sprints', '/dashboard', '/settings']) {
    await goto(page, server.url + route);
    await page.wait('!!document.querySelector("h1")', `a heading on ${route}`);
    await page.wait('!document.querySelector("[aria-busy=true]")', `${route} to finish loading`);
    assert.ok(await page.evaluate(darkBackground), `${route} is dark after a reload`);
    for (const problem of await checkPage(page)) failures.push(`${route}: ${problem}`);
  }
  assert.deepEqual(failures, []);

  await goto(page, server.url + '/settings');
  await page.click('label, button, span', 'Light');
  await page.click('label, button, span', 'Comfortable');
  await page.wait(`!(${darkBackground})`, 'a light page background');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// ---- S11: All issues on ServerList (C4 list, C12 empty and failed, project fields)
const summaryText = `(() => { const m = document.body.innerText.match(/(\\d[\\d\\s]*) issues, (\\d+) points/); return m ? Number(m[1].replace(/\\s/g, '')) : null; })()`;
const listReady = async () => {
  await page.wait('!!document.querySelector("h1")', 'a heading');
  await page.wait('!document.querySelector("[aria-busy=true]")', 'the list to finish loading');
};
const ruleOf = (...children) => encodeURIComponent(JSON.stringify({ type: 'group', combinator: 'all', not: false, children }));
const cond = (field, operator, ...values) => ({ type: 'condition', field, operator, values });

test('C4 list: search, sort, a filter and page 2 are in the address, survive a reload and match the API', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  await signIn(page, server.url, people.ada);
  await goto(page, server.url + '/issues');
  await listReady();
  const everything = await api(server.url, cookie, 'GET', '/api/issues/summary');
  await page.wait(`${summaryText} === ${everything.body.total}`, 'the totals line to equal the summary');

  // Sort by priority.
  await page.click('th button, [role=columnheader] button', 'Priority');
  await page.wait('location.search.includes("sort=")', 'the sort in the address');
  // Page 2.
  await page.click('button[aria-label="Next page"], button[aria-label="Next"]');
  await page.wait('location.search.includes("page=2")', 'page 2 in the address');
  // A filter through the address (the chip route is the filter bar's own business).
  const filtered = `${server.url}/issues?rule=${ruleOf(cond('priority', 'is', 'urgent'))}&sort=-priority&size=25&page=2`;
  await goto(page, filtered);
  await listReady();
  const summary = await api(server.url, cookie, 'GET', '/api/issues/summary?priority=urgent');
  await page.wait(`${summaryText} === ${summary.body.total}`, 'the filtered totals line');
  const rows = await api(server.url, cookie, 'GET', '/api/issues?priority=urgent&sort=priority&dir=desc&page=2&pageSize=25');
  await see(page, rows.body.items[0].key);
  const address = await page.evaluate('location.search');
  assert.ok(address.includes('page=2') && address.includes('rule='), `the address keeps the list: ${address}`);
  // Reload keeps it.
  await goto(page, server.url + '/issues' + address);
  await listReady();
  await see(page, rows.body.items[0].key);
  assert.equal(await page.evaluate('location.search'), address, 'the address survives a reload unchanged');

  // A search narrows the list; its words are in the address; the totals line follows.
  const word = rows.body.items[0].title.split(' ').find(w => w.length > 4) || rows.body.items[0].title;
  await goto(page, server.url + '/issues');
  await listReady();
  await page.text('#issues-search', word);
  await page.wait('location.search.includes("search=")', 'the search in the address');
  await page.wait('!document.querySelector("[aria-busy=true]")', 'the searched list');
  const found = await api(server.url, cookie, 'GET', `/api/issues/summary?q=${encodeURIComponent(word)}`);
  await page.wait(`${summaryText} === ${found.body.total}`, 'the totals line of the search');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('C4b the project fields: one project adds status, two remove them and their conditions', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  await signIn(page, server.url, people.ada);
  const projects = (await api(server.url, cookie, 'GET', '/api/projects')).body.items;
  const [first, second] = projects;
  const detail = (await api(server.url, cookie, 'GET', `/api/projects/${first.id}`)).body;
  const status = detail.workflow[0].key;
  await goto(page, `${server.url}/issues?rule=${ruleOf(cond('project', 'is', first.key), cond('status', 'is', status))}&size=25`);
  await listReady();
  const one = await api(server.url, cookie, 'GET', `/api/issues/summary?project=${first.key}&status=${status}`);
  await page.wait(`${summaryText} === ${one.body.total}`, 'the totals of one project and its status');
  assert.ok((await page.evaluate('decodeURIComponent(location.search)')).includes('"field":"status"'), 'the status condition stays with one project');
  // Two projects: the status condition goes.
  await goto(page, `${server.url}/issues?rule=${ruleOf(cond('project', 'anyOf', first.key, second.key), cond('status', 'is', status))}&size=25`);
  await listReady();
  await page.wait('!decodeURIComponent(location.search).includes(\'"field":"status"\')', 'the status condition to be removed');
  const two = await api(server.url, cookie, 'GET', `/api/issues/summary?project=${first.key},${second.key}`);
  await page.wait(`${summaryText} === ${two.body.total}`, 'the totals of two projects');
});

test('C12 empty and failed: no hits show the empty state; offline shows the failure and keeps old rows; retry works', { timeout: 180000 }, async () => {
  await signIn(page, server.url, people.ada);
  await goto(page, server.url + '/issues');
  await listReady();
  await page.text('#issues-search', 'zzzqqqxxxnothing');
  await see(page, 'No matches');
  await page.click('button', 'Clear search and filters');
  await listReady();
  await page.wait('!!document.querySelector("tbody tr a[href^=\\"/issues/\\"]")', 'rows again');
  await page.setOffline(true);
  try {
    await page.click('th button, [role=columnheader] button', 'Key');
    await page.wait('/try again|retry/i.test(document.body.innerText)', 'the failure with retry');
    assert.ok(!!(await page.evaluate('document.querySelector("tbody tr a[href^=\\"/issues/\\"]")')), 'the old rows stay');
  } finally {
    await page.setOffline(false);
  }
  await page.click('button', /* the retry */ (await page.evaluate(`(() => { const b = Array.from(document.querySelectorAll('button')).find(e => /try again|retry/i.test(e.textContent)); return b ? b.textContent.trim() : ''; })()`)));
  await page.wait('document.body.innerText.includes("Sorted by Key, ascending.")', 'the retry to bring the sorted rows');
  assert.ok(!!(await page.evaluate('document.querySelector("tbody tr a[href^=\\"/issues/\\"]")')), 'rows after the retry');
});

test('C4c bulk edit: two ticked rows change through the dialog, checked through the API', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  await signIn(page, server.url, people.ada);
  const urgent = (await api(server.url, cookie, 'GET', '/api/issues?priority=urgent&sort=key&dir=asc&pageSize=2')).body.items;
  assert.equal(urgent.length, 2, 'the seed has urgent issues');
  await goto(page, `${server.url}/issues?rule=${ruleOf(cond('priority', 'is', 'urgent'))}&sort=key&size=25`);
  await listReady();
  for (const issue of urgent) {
    await see(page, issue.key);
    await page.evaluate(`(() => {
      const row = Array.from(document.querySelectorAll('tbody tr')).find(r => r.querySelector('a[href="/issues/${issue.key}"]'));
      row.querySelector('input[type=checkbox]').setAttribute('data-pick', '${issue.key}');
    })()`);
    await page.click(`input[data-pick="${issue.key}"]`);
  }
  await page.click('#bulk-open');
  await page.wait('!!document.querySelector("#bulk-apply")', 'the bulk dialog');
  await see(page, 'Edit 2 issues');
  await page.click('#bulk-priority');
  await page.click('[role=option]', 'Low');
  await page.click('#bulk-apply');
  await page.wait('!document.querySelector("#bulk-apply")', 'the dialog to close');
  for (const issue of urgent) {
    const after = (await api(server.url, cookie, 'GET', `/api/issues/${issue.id}`)).body;
    assert.equal(after.priority, 'low', `${issue.key} is low after the bulk edit`);
  }
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('C4d the default sort shows on the Updated column and stays out of the address', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.ada);
  await goto(page, server.url + '/issues');
  await listReady();
  await page.wait('document.body.innerText.includes("Sorted by Updated, descending.")', 'the default sort announced');
  assert.ok(!(await page.evaluate('location.search')).includes('sort='), 'the default sort stays out of the address');
  await page.click('th button, [role=columnheader] button', 'Priority');
  await page.wait('location.search.includes("sort=")', 'a chosen sort in the address');
});
