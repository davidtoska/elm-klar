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

// Forms still to be ported (S19 ports the sprint form); the issue forms pass the sweep since S14.
const formsUntilPorted = new Set([]);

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
  const projectKey = projects.body.items[0].key;
  const sprints = await api(server.url, cookie, 'GET', '/api/sprints?state=planned&pageSize=5');
  const sprintId = sprints.body.items[0].id;
  // The planned sprint's page lists the project's open backlog issues as candidates (S9).
  const candidates = await api(server.url, cookie, 'GET',
    `/api/issues?project=${sprints.body.items[0].projectId}&sprint=none&category=open&pageSize=200&sort=priority&dir=desc`);
  assert.equal(candidates.status, 200);
  assert.ok(candidates.body.total > 0, 'the planned sprint has candidate issues in the seed');

  await signIn(page, server.url, people.ada);
  await see(page, people.ada.name);
  const fill = path => path.replace('/KEY', `/${issueKey}`).replace('/projects/PKEY', `/projects/${projectKey}`).replace('/sprints/ID', `/sprints/${sprintId}`).replace('/print/sprint/ID', `/print/sprint/${sprintId}`);
  const routes = routePaths.map(path => [fill(path), path === '/issues' ? 'All issues' : path === '/issues/KEY' ? issueKey : null, formsUntilPorted.has(path)]);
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
    if (route === `/sprints/${sprintId}/plan`) {
      const listed = await page.evaluate(`(() => {
        const t = document.querySelector('[aria-label="Open backlog issues of the project"]');
        return t ? [...t.querySelectorAll('a[href^="/issues/"]')].map(a => a.textContent.trim()) : null;
      })()`);
      assert.ok(Array.isArray(listed), 'the planned sprint page has the candidate table');
      const first = (await api(server.url, cookie, 'GET', `/api/projects/${sprints.body.items[0].projectId}/backlog`)).body.items.find(i => i.sprintId === null);
      assert.ok(first && listed.includes(first.key), `the candidate table lists ${first && first.key}, the first unplanned issue of the backlog`);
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
  await see(page, 'Hjem'); // the landing page is Home since S23
  await goto(page, server.url + '/issues');
  await see(page, 'Oppdatert');
  assert.deepEqual(problems(page, expectedRefusals), []);

  // The error summary of an empty issue form names its fields in Norwegian (S14).
  await goto(page, server.url + '/issues/new');
  await page.wait('!!document.querySelector("#issue-save")', 'the issue form');
  await page.click('#issue-save');
  await see(page, 'Tittel');
  await see(page, 'Prosjekt');
  assert.ok(!(await page.evaluate('document.querySelector("#issue-form").innerText')).includes('Title'), 'no English field name in the summary');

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

test('C3 in Norwegian, dark and compact: every route draws, is dark, has no English error text and passes checkPage', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  const issueKey = (await api(server.url, cookie, 'GET', '/api/issues?pageSize=1&sort=key&dir=asc')).body.items[0].key;
  const projectKey = (await api(server.url, cookie, 'GET', '/api/projects')).body.items[0].key;
  const sprintId = (await api(server.url, cookie, 'GET', '/api/sprints?state=planned&pageSize=5')).body.items[0].id;
  await signIn(page, server.url, people.ada);
  await goto(page, server.url + '/settings');
  await page.wait('!!document.querySelector("#setting-theme")', 'the appearance controls');
  await page.click('button', 'Norsk');
  await see(page, 'Innstillinger');
  await page.click('label, button, span', 'Mørkt');
  await page.click('label, button, span', 'Kompakt');
  await page.wait(darkBackground, 'a dark page background');
  const saved = await savedPreferences();
  assert.deepEqual([saved.locale, saved.mode, saved.density], ['nb', 'dark', 'compact']);
  const fill = path => path.replace('/KEY', `/${issueKey}`).replace('/projects/PKEY', `/projects/${projectKey}`).replace('/sprints/ID', `/sprints/${sprintId}`).replace('/print/sprint/ID', `/print/sprint/${sprintId}`);
  const english = ['could not be read', 'Not found', 'No access', 'Try again', 'Something went wrong', 'No results', 'Loading'];
  const failures = [];
  for (const route of routePaths.map(fill)) {
    await goto(page, server.url + route);
    await page.wait('!!document.querySelector("h1")', `a heading on ${route}`);
    await page.wait('!document.querySelector("[aria-busy=true]")', `${route} to finish loading`);
    if (!route.startsWith('/print/') && !(await page.evaluate(darkBackground))) failures.push(`${route}: not dark`);
    if ((await page.evaluate('document.documentElement.lang')) !== 'nb') failures.push(`${route}: html lang is not nb`);
    const text = await page.evaluate('document.body.innerText');
    for (const bad of english) if (text.includes(bad)) failures.push(`${route}: the page says "${bad}"`);
    for (const problem of await checkPage(page)) failures.push(`${route}: ${problem}`);
  }
  assert.deepEqual(failures, []);
  assert.deepEqual(problems(page, expectedRefusals), []);
  await goto(page, server.url + '/settings');
  await page.click('button', 'English');
  await page.click('label, button, span', 'Light');
  await page.click('label, button, span', 'Comfortable');
  await page.wait(`!(${darkBackground})`, 'a light page background');
});

test('narrow 390 px: every route of the sweep has no sideways scroll and passes checkPage', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  const issueKey = (await api(server.url, cookie, 'GET', '/api/issues?pageSize=1&sort=key&dir=asc')).body.items[0].key;
  const projectKey = (await api(server.url, cookie, 'GET', '/api/projects')).body.items[0].key;
  const sprintId = (await api(server.url, cookie, 'GET', '/api/sprints?state=planned&pageSize=5')).body.items[0].id;
  await signIn(page, server.url, people.ada);
  const fill = path => path.replace('/KEY', `/${issueKey}`).replace('/projects/PKEY', `/projects/${projectKey}`).replace('/sprints/ID', `/sprints/${sprintId}`).replace('/print/sprint/ID', `/print/sprint/${sprintId}`);
  const failures = [];
  await page.setViewport(390, 844, { mobile: true });
  try {
    for (const route of routePaths.map(fill).filter(r => !r.startsWith('/print/'))) {
      await goto(page, server.url + route);
      await page.wait('!!document.querySelector("h1")', `a heading on ${route}`);
      await page.wait('!document.querySelector("[aria-busy=true]")', `${route} to finish loading`);
      for (const problem of await checkPage(page)) failures.push(`${route}: ${problem}`);
    }
  } finally {
    await page.resetViewport();
  }
  assert.deepEqual(failures, []);
});

// ---- S11: All issues on ServerList (C4 list, C12 empty and failed, project fields)
const summaryText = `(() => { const m = document.body.innerText.match(/(\\d[\\d\\s]*) issues?, (\\d+) points?/); return m ? Number(m[1].replace(/\\s/g, '')) : null; })()`;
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
  await page.wait('!!document.querySelector("#bulk-preview")', 'the bulk dialog');
  await see(page, 'Edit 2 issues');
  await page.click('#bulk-priority');
  await page.click('[role=option]', 'Low');
  await page.click('#bulk-preview');
  await page.wait('!!document.querySelector("#bulk-apply") && !document.querySelector("#bulk-apply").disabled', 'the preview, then Apply');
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

// ---- S14: the issue forms (C5 create, C6 conflict, C7 one write, C13 session ended)
async function freshSession() {
  await page.send('Network.clearBrowserCookies');
  await goto(page, server.url + '/');
  await page.wait('!!document.querySelector("#login-email")', 'the sign-in form');
}

// Opens a select of the form and takes the first option whose text matches.
async function pick(selector, pattern) {
  await page.click(selector);
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(e => ${pattern}.test(e.textContent))`, `an option like ${pattern}`);
  await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).find(e => ${pattern}.test(e.textContent)).setAttribute('data-hit', 'now')`);
  await page.click('[data-hit="now"]');
  await page.wait('!document.querySelector("[role=option]")', 'the list to close');
}

const issuesWithTitle = async (cookie, title) => (await api(server.url, cookie, 'GET', `/api/issues?q=${encodeURIComponent(title)}&pageSize=50`)).body;
const olaPerson = { email: 'ola@northwind.test', password: 'tracker-member-2' };

test('C5 create: an empty form names its problems, a server-only rule lands on its field, a good form saves', { timeout: 150000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mia);
  await freshSession();
  await signIn(page, server.url, people.mia);
  await goto(page, server.url + '/issues/new');
  await page.wait('!!document.querySelector("#issue-save")', 'the issue form');
  await page.click('#issue-save');
  await page.wait('document.querySelector("#issue-form").innerText.includes("The form has 1 error")', 'the summary (the project is already the current one)');
  assert.equal(await page.evaluate('location.pathname'), '/issues/new', 'no navigation on an empty form');
  assert.ok((await page.evaluate('document.querySelector("#issue-form").innerText')).includes('Title: Required'), 'the summary names the title');
  assert.equal((await issuesWithTitle(cookie, 'C5')).total, 0);

  await pick('#issue-project', /^WEB/);
  await page.text('#issue-title', 'C5 Nordlys AS');
  // The server's rule: an epic has no parent. Only the server knows it, and it lands on the parent field.
  await page.click('#issue-type-group label', 'Epic');
  await pick('#issue-parent-epic', /^WEB-\d+/);
  await page.click('#issue-save');
  await page.wait('document.body.innerText.includes("An epic cannot have a parent.")', 'the server message on the field');
  assert.equal(await page.evaluate('location.pathname'), '/issues/new', 'still on the form');
  assert.equal((await issuesWithTitle(cookie, 'C5 Nordlys')).total, 0, 'a refused create writes nothing');

  await page.click('#issue-type-group label', 'Task');
  await page.click('#issue-save');
  await page.wait('/^\\/issues\\/WEB-\\d+$/.test(location.pathname)', 'the new issue page');
  await see(page, 'C5 Nordlys AS');
  const made = await issuesWithTitle(cookie, 'C5 Nordlys');
  assert.equal(made.total, 1);
  assert.equal(made.items[0].type, 'task');
  assert.ok(made.items[0].parentId, 'the parent epic stays when the type changes back to a task');
  assert.deepEqual(problems(page, /status of (40[13]|422)|Failed to load resource/), []);
});

test('C7 one write: two fast presses on Save create one issue', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mia);
  await freshSession();
  await signIn(page, server.url, people.mia);
  await goto(page, server.url + '/issues/new');
  await page.wait('!!document.querySelector("#issue-save")', 'the issue form');
  await pick('#issue-project', /^WEB/);
  await page.text('#issue-title', 'C7 once');
  await page.evaluate('(() => { const b = document.querySelector("#issue-save"); b.click(); b.click(); })()');
  await page.wait('/^\\/issues\\/WEB-\\d+$/.test(location.pathname)', 'the new issue page');
  assert.equal((await issuesWithTitle(cookie, 'C7 once')).total, 1, 'two presses, one issue');

  // Enter twice in the title does the same.
  await goto(page, server.url + '/issues/new');
  await page.wait('!!document.querySelector("#issue-save")', 'the issue form');
  await pick('#issue-project', /^WEB/);
  await page.text('#issue-title', 'C7 enter');
  await page.key('Enter');
  await page.key('Enter');
  await page.wait('/^\\/issues\\/WEB-\\d+$/.test(location.pathname)', 'the issue page');
  assert.equal((await issuesWithTitle(cookie, 'C7 enter')).total, 1, 'two Enters, one issue');
  assert.deepEqual(problems(page, /status of (40[13]|422)|Failed to load resource/), []);
});

test('C6 conflict: a change made meanwhile opens the three-way view; resolving saves the merged values', { timeout: 150000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mia);
  const web = (await api(server.url, cookie, 'GET', '/api/projects')).body.items.find(p => p.key === 'WEB').id;
  const made = (await api(server.url, cookie, 'POST', '/api/issues', { projectId: web, title: 'C6 base', description: 'one' })).body;
  await freshSession();
  await signIn(page, server.url, people.mia);
  await goto(page, `${server.url}/issues/${made.key}/edit`);
  await page.wait('!!document.querySelector("#issue-title") && document.querySelector("#issue-title").value === "C6 base"', 'the form filled');
  // Ola changes the title and the priority meanwhile (through the API).
  const ola = await apiSignIn(server.url, olaPerson);
  const meanwhile = await api(server.url, ola, 'PATCH', `/api/issues/${made.id}`, { version: 1, set: { title: 'C6 theirs', priority: 'high' } });
  assert.equal(meanwhile.status, 200);

  await page.text('#issue-title', 'C6 mine');
  await page.click('#issue-save');
  await page.wait('!!document.querySelector("#issue-conflict-view")', 'the conflict view');
  await see(page, 'Someone else changed this issue');
  const view = await page.evaluate('document.querySelector("#issue-conflict-view").innerText');
  for (const text of ['C6 base', 'C6 mine', 'C6 theirs']) assert.ok(view.includes(text), `the view shows ${text}`);
  assert.equal((await api(server.url, cookie, 'GET', `/api/issues/${made.id}`)).body.title, 'C6 theirs', 'nothing was written by the refused save');
  await page.click('#issue-conflict-view button', 'Use all yours');
  await page.click('#issue-conflict-view button', 'Apply resolved values');
  await page.wait('/^\\/issues\\/WEB-\\d+$/.test(location.pathname)', 'the saved issue page');
  const after = (await api(server.url, cookie, 'GET', `/api/issues/${made.id}`)).body;
  assert.equal(after.title, 'C6 mine', 'my title won');
  assert.equal(after.priority, 'high', 'the change of the other person that did not collide stays');
  assert.equal(after.version, 3);
  assert.deepEqual(problems(page, /status of (40[13]|409|422)|Failed to load resource/), []);
});

test('C13 session ended: the next save shows sign-in, and after it the same page has the draft', { timeout: 150000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mia);
  await freshSession();
  await signIn(page, server.url, people.mia);
  await goto(page, server.url + '/issues/new');
  await page.wait('!!document.querySelector("#issue-save")', 'the issue form');
  await pick('#issue-project', /^WEB/);
  await page.text('#issue-title', 'C13 draft survives');
  await page.text('#issue-description', 'Written before the session ended.');
  await page.send('Network.clearBrowserCookies');
  await page.click('#issue-save');
  await page.wait('!!document.querySelector("#login-email")', 'the sign-in form');
  assert.equal(await page.evaluate('location.pathname'), '/issues/new', 'the address stays');
  await signInAgain(people.mia);
  await page.wait('!!document.querySelector("#issue-title")', 'the form again');
  await page.wait('document.querySelector("#issue-title").value === "C13 draft survives"', 'the draft title');
  assert.equal(await page.evaluate('document.querySelector("#issue-description").value'), 'Written before the session ended.');
  await see(page, 'Your unsaved draft is back.');
  assert.equal((await issuesWithTitle(cookie, 'C13 draft')).total, 0, 'nothing was saved while signed out');
  await page.click('#issue-save');
  await page.wait('/^\\/issues\\/WEB-\\d+$/.test(location.pathname)', 'the saved issue');
  assert.equal((await issuesWithTitle(cookie, 'C13 draft')).total, 1);
  assert.deepEqual(problems(page, /status of (40[13])|Failed to load resource/), []);
});
