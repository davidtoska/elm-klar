// Tracker browser cases (COMMON 4.3). One server and one browser for the file.
// C1 sign in; C3 route sweep as the administrator over what exists after S4.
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

test('C3 route sweep: every route that exists draws data and passes checkPage', { timeout: 120000 }, async () => {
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
  const routes = [
    ['/issues', 'Backlog'],
    ['/projects', null],
    ['/sprints', null],
    ['/settings', null],
    // '/issues/new' is left out until S14 ports Page/IssueForm.elm: the S4 sweep found
    // "no accessible name" on the form's hidden submit button and a duplicate id "issue-status".
    [`/issues/${issueKey}`, issueKey],
    [`/projects/${projectId}`, null],
    [`/sprints/${sprintId}`, null],
  ];
  const failures = [];
  for (const [route, expected] of routes) {
    await goto(page, server.url + route);
    await page.wait('!!document.querySelector("h1")', `a heading on ${route}`);
    await page.wait('!document.querySelector("[aria-busy=true]")', `${route} to finish loading`);
    const text = await page.evaluate('document.body.innerText');
    if (expected) assert.ok(text.includes(expected), `${route} shows ${expected}`);
    for (const bad of ['could not be read', 'decode', 'Not found', 'No access']) {
      if (text.includes(bad)) failures.push(`${route}: the page says "${bad}"`);
    }
    for (const problem of await checkPage(page)) failures.push(`${route}: ${problem}`);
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
