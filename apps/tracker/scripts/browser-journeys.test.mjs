// Tracker journeys (COMMON 4.3, plan section 9). S12: J3 the status control and Undo, J4 field merge and
// the description conflict, C8 the viewer on the issue page, and the title's saved and failed states.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, problems } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/health').catch(() => {});
  page = await browser({ waitMs: 20000 });
}, { timeout: 560000 });

after(async () => {
  const within = (work, ms) => Promise.race([work, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const refusals = /status of 40[13]|status of 409|Failed to load resource/;
const ola = { email: 'ola@northwind.test', password: 'tracker-member-2' };

async function webId() {
  const cookie = await apiSignIn(server.url, people.ada);
  const projects = (await api(server.url, cookie, 'GET', '/api/projects')).body.items;
  return projects.find(p => p.key === 'WEB').id;
}

// A new WEB issue made by Mia through the API; returns { cookie, issue }.
async function newIssue(title) {
  const cookie = await apiSignIn(server.url, people.mia);
  const made = await api(server.url, cookie, 'POST', '/api/issues', { projectId: await webId(), title });
  assert.equal(made.status, 201);
  return { cookie, issue: made.body };
}

async function pressButton(text) {
  await page.wait(`Array.from(document.querySelectorAll('button')).some(e => e.textContent.includes(${JSON.stringify(text)}))`, `the button ${text}`);
  await page.evaluate(`Array.from(document.querySelectorAll('button')).find(e => e.textContent.includes(${JSON.stringify(text)})).setAttribute('data-press', 'now')`);
  await page.click('[data-press="now"]');
  await page.evaluate(`document.querySelectorAll('[data-press]').forEach(e => e.removeAttribute('data-press'))`);
}

async function statusOf(cookie, id) {
  return (await api(server.url, cookie, 'GET', `/api/issues/${id}`)).body.status;
}

async function openIssue(person, key) {
  await signIn(page, server.url, person);
  await goto(page, `${server.url}/issues/${key}`);
  await page.wait(`!!document.querySelector("h1") && document.querySelector("h1").innerText.includes(${JSON.stringify(key)})`, 'the issue page');
  await page.wait('!!document.querySelector("#issue-status")', 'the side controls');
}

test('J3 forbidden transition: only allowed targets are offered, a direct PATCH is refused, Undo goes back', { timeout: 120000 }, async () => {
  const { cookie, issue } = await newIssue('J3 strict workflow');
  await openIssue(people.mia, issue.key);
  // In Backlog the strict workflow allows only To do.
  await page.click('#issue-status');
  const offered = await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).map(e => e.textContent.trim())`);
  assert.ok(offered.some(t => t.includes('To do')) && !offered.some(t => t.includes('Done')), `offered: ${offered}`);
  await page.key('Escape');
  const direct = await api(server.url, cookie, 'PATCH', `/api/issues/${issue.id}`, { version: 1, set: { status: 'done' } });
  assert.equal(direct.status, 409);
  assert.equal(direct.body.code, 'transitionNotAllowed');

  await pressButton('Plan');
  await page.wait(`document.body.innerText.includes('Moved to To do')`, 'the toast');
  assert.equal(await statusOf(cookie, issue.id), 'todo');
  await pressButton('Start work');
  await page.wait(`document.body.innerText.includes('Moved to In progress')`, 'the second toast');
  assert.equal(await statusOf(cookie, issue.id), 'in_progress');
  await page.click('button', 'Undo');
  await page.wait(`(async () => (await (await fetch('/api/issues/${issue.id}')).json()).status === 'todo')()`, 'Undo to put the old status back');
  assert.equal(await statusOf(cookie, issue.id), 'todo');

  // The comment box of S2b still posts.
  await page.text('#comment-body', 'J3 comment from the box');
  await page.click('button', 'Add comment');
  await see(page, 'J3 comment from the box');
  const comments = (await api(server.url, cookie, 'GET', `/api/issues/${issue.id}/comments`)).body;
  assert.ok(comments.items.some(c => c.body.includes('J3 comment from the box')));
  assert.deepEqual(problems(page, refusals), []);
});

test('J4 field merge and conflict: different fields merge, the same description opens the diff, Keep mine saves', { timeout: 150000 }, async () => {
  const { cookie, issue } = await newIssue('J4 merge');
  const olaCookie = await apiSignIn(server.url, { ...ola, name: 'Ola' });
  await openIssue(people.mia, issue.key);

  // Ola changes the priority while Mia has the page open; Mia then edits the title in place.
  const patched = await api(server.url, olaCookie, 'PATCH', `/api/issues/${issue.id}`, { version: 1, set: { priority: 'urgent' } });
  assert.equal(patched.status, 200);
  await page.click('button', 'J4 merge');
  await page.text('#issue-title', 'J4 merged title');
  await page.key('Enter');
  await page.wait(`(async () => (await (await fetch('/api/issues/${issue.id}')).json()).title === 'J4 merged title')()`, 'the title saved');
  const merged = (await api(server.url, cookie, 'GET', `/api/issues/${issue.id}`)).body;
  assert.equal(merged.priority, 'urgent', "Ola's change holds");
  assert.equal(merged.title, 'J4 merged title', "Mia's change holds");
  assert.equal(merged.version, 3);

  // Both change the description: Mia gets the conflict view with the diff.
  await page.click('#edit-description');
  await page.wait('!!document.querySelector("#issue-description-editor")', 'the editor');
  const current = (await api(server.url, cookie, 'GET', `/api/issues/${issue.id}`)).body;
  const theirs = await api(server.url, olaCookie, 'PATCH', `/api/issues/${issue.id}`, { version: current.version, set: { description: "Ola's description" } });
  assert.equal(theirs.status, 200);
  await page.text('#issue-description-editor', "Mia's description");
  await page.click('#save-description');
  await see(page, 'Someone else changed');
  await see(page, "Ola's description");
  await page.click('#keep-mine');
  await page.wait(`(async () => (await (await fetch('/api/issues/${issue.id}')).json()).description === "Mia's description")()`, 'Keep mine to save');
  assert.deepEqual(problems(page, refusals), []);
});

test('title states: an edit while offline fails with Try again, and goes through once online', { timeout: 120000 }, async () => {
  const { cookie, issue } = await newIssue('Title states');
  await openIssue(people.mia, issue.key);
  await page.setOffline(true);
  try {
    await page.click('button', 'Title states');
    await page.text('#issue-title', 'Title states, edited');
    await page.key('Enter');
    await page.wait('/try again/i.test(document.body.innerText)', 'the failed state with Try again');
  } finally {
    await page.setOffline(false);
  }
  await pressButton('Try again');
  await page.wait(`(async () => (await (await fetch('/api/issues/${issue.id}')).json()).title === 'Title states, edited')()`, 'the saved title');
  assert.equal((await api(server.url, cookie, 'GET', `/api/issues/${issue.id}`)).body.title, 'Title states, edited');
});

test('sprint and label edits save at once from the issue page, and an unsaved description asks before leaving', { timeout: 150000 }, async () => {
  const { cookie, issue } = await newIssue('Sprint and labels');
  const sprints = (await api(server.url, cookie, 'GET', '/api/sprints?project=WEB&pageSize=100')).body.items.filter(s => s.state !== 'closed');
  assert.ok(sprints.length > 0, 'the seed has an open WEB sprint');
  const sprint = sprints[0];
  const project = (await api(server.url, cookie, 'GET', `/api/projects/${await webId()}`)).body;
  assert.ok(project.labels.length > 0, 'the seed has WEB labels');
  const label = project.labels[0].name;
  await openIssue(people.mia, issue.key);

  await page.click('#issue-sprint');
  await page.click('[role=option]', sprint.name);
  await page.wait(`(async () => (await (await fetch('/api/issues/${issue.id}')).json()).sprintId === ${sprint.id})()`, 'the sprint saved');

  await page.click('#issue-labels');
  await page.click('[role=option]', label);
  await page.wait(`(async () => (await (await fetch('/api/issues/${issue.id}')).json()).labels.includes(${JSON.stringify(label)}))()`, 'the label saved');
  await page.key('Escape');
  const saved = (await api(server.url, cookie, 'GET', `/api/issues/${issue.id}`)).body;
  assert.equal(saved.sprintId, sprint.id);
  assert.deepEqual(saved.labels, [label]);

  // An edited description is unsaved work: leaving by a link asks first, and Stay keeps the text.
  await page.click('#edit-description');
  await page.wait('!!document.querySelector("#issue-description-editor")', 'the editor');
  await page.text('#issue-description-editor', 'Unsaved words');
  await page.click('nav[aria-label] a[href="/issues"]');
  await see(page, 'Leave without saving');
  await pressButton('Stay');
  await page.wait('!document.body.innerText.includes("Leave without saving")', 'the question to close');
  assert.equal(await page.evaluate('document.querySelector("#issue-description-editor").value'), 'Unsaved words');
  assert.deepEqual(problems(page, refusals), []);
});

test('list context: ] and [ walk the issues of the list the page was opened from, and the breadcrumbs name the way back', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.mia);
  await goto(page, server.url + '/issues');
  await page.wait('document.querySelectorAll("a[href^=\'/issues/\']").length >= 3', 'the list rows');
  const keys = await page.evaluate(`Array.from(new Set(Array.from(document.querySelectorAll("a[href^='/issues/']")).map(a => a.getAttribute('href').replace('/issues/', '')).filter(k => /^[A-Z]+-[0-9]+$/.test(k))))`);
  assert.ok(keys.length >= 3, `keys: ${keys}`);
  await page.click(`a[href='/issues/${keys[0]}']`);
  await page.wait(`!!document.querySelector("h1") && document.querySelector("h1").innerText.includes(${JSON.stringify(keys[0])}) && !!document.querySelector("#issue-status")`, 'the first issue');
  assert.ok(await page.evaluate(`!!document.querySelector('nav[aria-label] a[href="/issues"]')`), 'breadcrumbs link back to the list');
  await page.key(']');
  await page.wait(`document.querySelector("h1").innerText.includes(${JSON.stringify(keys[1])})`, 'the next issue after ]');
  await page.key('[');
  await page.wait(`document.querySelector("h1").innerText.includes(${JSON.stringify(keys[0])})`, 'the first issue again after [');
  assert.deepEqual(problems(page, refusals), []);
});

test('C8 roles on the issue page: the viewer sees controls disabled with the permission named, and the API says 403', { timeout: 120000 }, async () => {
  const { issue } = await newIssue('C8 read only');
  // Signed out whatever the earlier case left on the page: drop the session cookie and reload.
  await page.send('Network.clearBrowserCookies');
  await goto(page, server.url + '/');
  await page.wait('!!document.querySelector("#login-email")', 'the sign-in form');
  await openIssue(people.vera, issue.key);
  assert.equal(await page.evaluate('!!document.querySelector("#edit-issue")'), false, 'no Edit button');
  assert.equal(await page.evaluate('!!document.querySelector("#edit-description")'), false, 'no description editor');
  const disabled = await page.evaluate('(() => { const s = document.querySelector("#issue-status"); return s.disabled || s.getAttribute("aria-disabled") === "true"; })()');
  assert.ok(disabled, 'the status control is disabled');
  await see(page, 'Needs issue.edit');
  const cookie = await apiSignIn(server.url, people.vera);
  const refused = await api(server.url, cookie, 'PATCH', `/api/issues/${issue.id}`, { version: 1, set: { title: 'No' } });
  assert.equal(refused.status, 403);
  assert.deepEqual(problems(page, refusals), []);
});
