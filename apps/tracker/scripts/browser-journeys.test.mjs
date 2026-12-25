// Tracker journeys (COMMON 4.3, plan section 9). S12: J3 the status control and Undo, J4 field merge and
// the description conflict, C8 the viewer on the issue page, and the title's saved and failed states.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, problems, checkPage } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/health').catch(() => {});
  page = await browser({ waitMs: 40000 });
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

  // The comment box of the thread posts.
  await page.text('#issue-thread-draft', 'J3 comment from the box');
  await page.click('button', 'Post comment');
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

// Signed out whatever the earlier case left on the page.
async function freshSession() {
  await page.send('Network.clearBrowserCookies');
  await goto(page, server.url + '/');
  await page.wait('!!document.querySelector("#login-email")', 'the sign-in form');
}

// Picks `key` in the relation picker, which asks the server as the text is typed.
async function pickRelation(kind, key, title) {
  await page.click('#issue-link-kind');
  await page.click('[role=option]', kind);
  await page.click('#issue-link-target');
  await page.send('Input.insertText', { text: title });
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(e => e.textContent.includes(${JSON.stringify(key)}))`, `the hit ${key}`);
  await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).find(e => e.textContent.includes(${JSON.stringify(key)})).setAttribute('data-hit', 'now')`);
  await page.click('[data-hit="now"]');
  await pressButton('Add relation');
}

test('J2 issue life: edit the title in place, Start work, comment with an issue key that opens without a page load, close', { timeout: 150000 }, async () => {
  const { cookie, issue } = await newIssue('J2 life');
  await freshSession();
  await openIssue(people.mia, issue.key);
  await page.click('button', 'J2 life');
  await page.text('#issue-title', 'J2 life, renamed');
  await page.key('Enter');
  await page.wait(`(async () => (await (await fetch('/api/issues/${issue.id}')).json()).title === 'J2 life, renamed')()`, 'the title saved');
  await pressButton('Plan');
  await page.wait(`document.body.innerText.includes('Moved to To do')`, 'the first toast');
  await pressButton('Start work');
  await page.wait(`document.body.innerText.includes('Moved to In progress')`, 'the second toast');

  await page.evaluate('window.__stillHere = 42');
  await page.text('#issue-thread-draft', 'Same as WEB-12 and not as NOPE-1');
  await page.click('button', 'Post comment');
  await page.wait(`!!document.querySelector('#issue-thread a[href="/issues/WEB-12"]')`, 'the key as a link');
  assert.equal(await page.evaluate(`!!document.querySelector('#issue-thread a[href="/issues/NOPE-1"]')`), false, 'a key nobody sees stays text');
  await page.click('#issue-thread a[href="/issues/WEB-12"]');
  await page.wait('document.querySelector("h1").innerText.includes("WEB-12")', 'WEB-12 to open');
  assert.equal(await page.evaluate('window.__stillHere'), 42, 'no page load');

  // Close: the strict workflow offers Done from In progress through the status control.
  await goto(page, `${server.url}/issues/${issue.key}`);
  await page.wait('!!document.querySelector("#issue-status")', 'the issue again');
  await page.click('#issue-status');
  const offered = await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).map(e => e.textContent.trim())`);
  const done = offered.find(t => /done/i.test(t));
  assert.ok(done, `Done offered from In progress: ${offered}`);
  await page.click('[role=option]', done);
  await page.wait(`(async () => !!(await (await fetch('/api/issues/${issue.id}')).json()).closedAt)()`, 'the issue to close');
  const activity = (await api(server.url, cookie, 'GET', `/api/issues/${issue.id}/activity`)).body.items;
  for (const kind of ['created', 'commented', 'changed']) assert.ok(activity.some(r => r.kind === kind), `activity has ${kind}`);
  assert.ok(activity.some(r => r.field === 'title'), 'the title change is in the history');
  assert.deepEqual(problems(page, refusals), []);
});

test('J10 relations and triage: blocked by shows the alert, a cycle is refused on the field, Close as duplicate shows its badge', { timeout: 180000 }, async () => {
  const first = await newIssue('J10 first blocker target');
  const second = await newIssue('J10 second blocking issue');
  await freshSession();
  await openIssue(people.mia, first.issue.key);
  await pickRelation('Blocked by', second.issue.key, 'J10 second');
  await see(page, 'blocked by another issue that is still open');
  await page.wait(`!!document.querySelector('#issue-relations a[href="/issues/${second.issue.key}"]')`, 'the relation row');

  // The other end sees the opposite link, and the reverse relation would be a cycle.
  await goto(page, `${server.url}/issues/${second.issue.key}`);
  await page.wait('!!document.querySelector("#issue-link-kind")', 'the other issue');
  await page.wait(`!!document.querySelector('#issue-relations a[href="/issues/${first.issue.key}"]')`, 'its relation row');
  await pickRelation('Blocked by', first.issue.key, 'J10 first');
  await see(page, 'That would make a cycle');
  assert.equal(await page.evaluate("document.body.innerText.includes('blocked by another issue that is still open')"), false, 'the blocker is not blocked');
  const links = (await api(server.url, first.cookie, 'GET', `/api/issues/${second.issue.id}`)).body.links;
  assert.equal(links.length, 1, 'only the first link exists');

  // Triage: a guest request is untriaged; a member closes it as a duplicate.
  const gus = await apiSignIn(server.url, people.gus);
  const supId = (await api(server.url, first.cookie, 'GET', '/api/projects')).body.items.find(p => p.key === 'SUP').id;
  const request = await api(server.url, gus, 'POST', '/api/issues', { projectId: supId, title: 'J10 request from a guest' });
  assert.equal(request.status, 201);
  const original = await api(server.url, first.cookie, 'POST', '/api/issues', { projectId: supId, title: 'J10 the original request' });
  assert.equal(original.status, 201);
  await goto(page, `${server.url}/issues/${request.body.key}`);
  await page.wait('!!document.querySelector("#triage-banner")', 'the triage banner');
  await page.click('#triage-duplicate');
  await page.text('#triage-text', original.body.key);
  await page.click('#triage-submit');
  await see(page, `Duplicate of ${original.body.key}`);
  await page.wait('!document.querySelector("#triage-banner")', 'the banner to go');
  const after = (await api(server.url, first.cookie, 'GET', `/api/issues/${request.body.id}`)).body;
  assert.equal(after.resolution, 'duplicate');
  assert.ok(after.closedAt, 'closed');
  assert.deepEqual(problems(page, refusals), []);
});

test('comments: reply, edit in place and delete leave the reply, and the API agrees', { timeout: 150000 }, async () => {
  const { cookie, issue } = await newIssue('Comment life');
  await freshSession();
  await openIssue(people.mia, issue.key);
  await page.text('#issue-thread-draft', 'First words');
  await page.click('button', 'Post comment');
  await page.wait(`!!document.querySelector('[id^="comment-edit-"]')`, 'the comment with its Edit button');
  const list = async () => (await api(server.url, cookie, 'GET', `/api/issues/${issue.id}/comments`)).body.items;
  await page.click('#issue-thread button', 'Reply');
  await page.text('#issue-thread-draft', 'A reply');
  await page.click('button', 'Post comment');
  await page.wait(`document.body.innerText.includes('A reply')`, 'the reply');
  const [root, reply] = await list();
  assert.equal(reply.parentId, root.id);
  await page.click(`#comment-edit-${root.id}`);
  await page.text('#edit-comment-text', 'Changed words');
  await page.click('#issue-thread button', 'Save');
  await page.wait(`(async () => (await (await fetch('/api/issues/${issue.id}/comments')).json()).items[0].body === 'Changed words')()`, 'the edit saved');
  assert.ok((await list())[0].editedAt, 'edited time is set');
  await page.click(`#comment-delete-${root.id}`);
  await page.click('[role=alertdialog] button', 'Delete');
  await page.wait(`(async () => (await (await fetch('/api/issues/${issue.id}/comments')).json()).items[0].removed)()`, 'the delete saved');
  const after = await list();
  assert.equal(after[0].body, '');
  assert.equal(after[1].body, 'A reply', 'the reply stays');
  assert.equal(await page.evaluate(`document.body.innerText.includes('Changed words')`), false);
  assert.deepEqual(problems(page, refusals), []);
});

test('the thread at scale: WEB-8 pages its 250 comments, WEB-9 draws its 40-line comment whole without a sideways scroll at 390 px', { timeout: 150000 }, async () => {
  await signIn(page, server.url, people.mia);
  await goto(page, `${server.url}/issues/WEB-8`);
  await page.wait('document.querySelectorAll("#issue-thread article").length > 0', 'the first page of comments');
  const first = await page.evaluate('document.querySelectorAll("#issue-thread article").length');
  assert.ok(first <= 100 && first > 0, `first page: ${first}`);
  await page.click('#issue-thread button', 'Load more');
  await page.wait(`document.querySelectorAll("#issue-thread article").length > ${first}`, 'the second page');
  assert.deepEqual(problems(page, refusals), []);

  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 800, deviceScaleFactor: 1, mobile: false });
  try {
    await goto(page, `${server.url}/issues/WEB-9`);
    await page.wait('document.querySelectorAll("#issue-thread article").length > 0', 'the comments of WEB-9');
    const long = await page.evaluate(`(() => { const pre = Array.from(document.querySelectorAll('#issue-thread pre')).sort((a, b) => b.textContent.length - a.textContent.length)[0]; return pre ? { lines: pre.textContent.split('\\n').length } : null; })()`);
    assert.ok(long && long.lines >= 5, 'a code block in a comment: ' + JSON.stringify(long));
    assert.equal(await page.evaluate('document.documentElement.scrollWidth <= window.innerWidth'), true, 'no sideways scroll of the page');
  } finally {
    await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
  }
  assert.deepEqual(problems(page, refusals), []);
});

// ---- S14: guests and the quick-create dialog
test('J12 guest: Gus sees only his own requests, writes one (it is untriaged), cannot open WEB or Hanne\'s request, and the API refuses a status change', { timeout: 180000 }, async () => {
  await freshSession();
  await signIn(page, server.url, people.gus);
  const gus = await apiSignIn(server.url, people.gus);
  const ada = await apiSignIn(server.url, people.ada);
  await page.wait('document.querySelector("h1").innerText.includes("My requests")', 'the home of a guest');
  const navigation = await page.evaluate('document.querySelector("nav").innerText');
  for (const hidden of ['Dashboard', 'Board', 'Projects', 'Sprints']) assert.ok(!navigation.includes(hidden), `a guest's navigation has no ${hidden}`);
  assert.ok(navigation.includes('My requests'));
  const mine = (await api(server.url, gus, 'GET', '/api/issues?pageSize=200')).body;
  assert.ok(mine.total > 0 && mine.items.every(i => i.projectKey === 'SUP'));
  const everyone = (await api(server.url, ada, 'GET', '/api/issues?project=SUP&pageSize=200')).body.items;
  const theirs = everyone.find(i => !mine.items.some(m => m.id === i.id));
  assert.ok(theirs, 'another customer has a request in SUP');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(mine.items[0].key)})`, 'his own request in the list');
  assert.ok(!(await page.evaluate('document.body.innerText')).includes(theirs.key), 'no one else\'s request in the list');

  await page.click('#new-issue');
  await page.wait('!!document.querySelector("#issue-save")', 'the request form');
  await see(page, 'New request');
  assert.equal(await page.evaluate('!!document.querySelector("#issue-status, #issue-assignee, #issue-sprint")'), false, 'no planning fields for a guest');
  await page.text('#issue-title', 'J12 my printer is down');
  await page.text('#issue-description', 'It prints blank pages.');
  await page.click('#issue-save');
  await page.wait('/^\\/issues\\/SUP-\\d+$/.test(location.pathname)', 'the new request');
  const created = (await api(server.url, gus, 'GET', '/api/issues?q=J12&pageSize=10')).body;
  assert.equal(created.total, 1);
  const detail = (await api(server.url, gus, 'GET', `/api/issues/${created.items[0].id}`)).body;
  assert.equal(detail.untriaged, true, 'a guest\'s request waits for triage');
  assert.equal(detail.reporterName, 'Gus Fjeld');

  await goto(page, `${server.url}/issues/WEB-1`);
  await page.wait('document.querySelector("h1")?.innerText === "This page does not exist"', 'Not found for a WEB issue');
  await goto(page, `${server.url}/issues/${theirs.key}`);
  await page.wait('document.querySelector("h1")?.innerText === "This page does not exist"', 'Not found for another customer\'s request');
  const refused = await api(server.url, gus, 'PATCH', `/api/issues/${detail.id}`, { version: detail.version, set: { status: 'todo' } });
  assert.equal(refused.status, 403, 'a guest cannot change the status of their own request');
  const planned = await api(server.url, gus, 'POST', '/api/issues', { projectId: detail.projectId, title: 'J12 urgent', priority: 'urgent' });
  assert.equal(planned.status, 403, 'a guest cannot plan a request');
  assert.deepEqual(problems(page, /status of (40[134]|403)|Failed to load resource/), []);
});

test('quick create: c opens the dialog from any page, Enter creates the issue and opens it; c typed in a field opens nothing', { timeout: 120000 }, async () => {
  await freshSession();
  await signIn(page, server.url, people.mia);
  const cookie = await apiSignIn(server.url, people.mia);
  await goto(page, `${server.url}/projects`);
  await page.wait('!!document.querySelector("h1")', 'a page');
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'c', text: 'c', unmodifiedText: 'c', windowsVirtualKeyCode: 67 });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'c', windowsVirtualKeyCode: 67 });
  await page.wait('!!document.querySelector("#quick-title")', 'the quick-create dialog');
  await page.text('#quick-title', 'Quick c typed inside');
  assert.equal(await page.evaluate('document.querySelector("#quick-title").value'), 'Quick c typed inside', 'the letter c typed in the field stays text');
  await page.click('#quick-project');
  await page.click('[role=option]', 'WEB · Web Platform');
  await page.click('#quick-create');
  await page.wait('/^\\/issues\\/WEB-\\d+$/.test(location.pathname)', 'the created issue');
  const made = (await api(server.url, cookie, 'GET', '/api/issues?q=Quick+c+typed&pageSize=5')).body;
  assert.equal(made.total, 1);
  assert.equal(made.items[0].projectKey, 'WEB');
  assert.deepEqual(problems(page, refusals), []);
});

// The dialog gives the focus back by id, and the new issue's page has the same ids (tracker-f2-1).
test('quick create from the middle of an issue opens the new issue at its top, and so does the full form (tracker-f2-1)', { timeout: 240000 }, async () => {
  const { issue } = await newIssue('Quick create starts here');
  const place = () => page.evaluate(`(() => {
    const seen = e => { const r = e?.getBoundingClientRect(); return !!r && r.height > 0 && r.top >= 0 && r.bottom <= innerHeight; };
    return { title: seen(document.querySelector('main h1')), notice: seen(document.querySelector('#app-notice')), focus: document.activeElement.tagName };
  })()`);
  const openQuick = async title => {
    await press('c', 67);
    await page.wait('document.activeElement.id === "quick-title"', 'the quick-create dialog');
    await page.send('Input.insertText', { text: title });
  };
  await freshSession();
  await page.setViewport(1280, 800);
  await openIssue(people.mia, issue.key);
  await page.click('#issue-relations-title');
  await page.wait('document.activeElement.id === "issue-relations"', 'the focus on Relations');
  await openQuick('Made from Relations');
  await press('Enter', 13);
  await page.wait(`location.pathname !== '/issues/${issue.key}' && document.querySelector('#issue-title-display')?.textContent.includes('Made from Relations')`, 'the new issue');
  await page.wait('!document.querySelector("[role=dialog]")', 'the dialog to close');
  await new Promise(resolve => setTimeout(resolve, 600));
  assert.deepEqual(await place(), { title: true, notice: true, focus: 'MAIN' }, 'the message and the title are in view, and the keyboard is at the start');

  // The edit form and the form of a new issue share their ids too.
  await goto(page, `${server.url}/issues/${issue.key}/edit`);
  await page.click('#issue-due-date-button');
  await page.wait('!!document.querySelector("[role=dialog]")', 'the calendar');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]")', 'the calendar to close');
  await page.click('main h1');
  await openQuick('On to the full form');
  await page.click('#quick-open-form');
  await page.wait('location.pathname === "/issues/new" && !document.querySelector("[role=dialog]")', 'the full form');
  await new Promise(resolve => setTimeout(resolve, 600));
  const form = await place();
  assert.deepEqual([form.title, form.focus], [true, 'MAIN'], 'the form starts at its top');

  // From the form of a new issue itself, scrolled down: it starts again, at its top.
  await page.click('#issue-due-date-button');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]")', 'the calendar to close');
  await page.evaluate('document.querySelector("#issue-due-date-button").scrollIntoView({ block: "start" })');
  await page.click('main label');
  await page.evaluate('document.activeElement.blur()');
  await openQuick('The form once more');
  await page.click('#quick-open-form');
  await page.wait('!document.querySelector("[role=dialog]")', 'the dialog to close');
  await new Promise(resolve => setTimeout(resolve, 600));
  assert.equal((await place()).title, true, 'the form starts again at its top');
  assert.deepEqual(problems(page, refusals), []);
});

test('"Leave" on an unsaved comment opens the next issue at its top (tracker-f2-1)', { timeout: 180000 }, async () => {
  const { issue } = await newIssue('Left with a comment');
  const { issue: next } = await newIssue('Arrived at from a comment');
  await freshSession();
  await openIssue(people.mia, issue.key);
  await page.wait('!!document.querySelector("#issue-thread-draft")', 'the comment box');
  await page.text('#issue-thread-draft', 'Not posted');
  await press('k', 75, 2);
  await page.wait('!!document.querySelector("#palette-input")', 'the palette');
  await page.send('Input.insertText', { text: next.key });
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(e => e.textContent.includes('${next.key}'))`, 'the hit');
  await press('Enter', 13);
  await page.click('#leave-guard-leave');
  await page.wait(`location.pathname === '/issues/${next.key}' && document.querySelector('#issue-title-display')?.textContent.includes('Arrived at')`, 'the next issue');
  await new Promise(resolve => setTimeout(resolve, 800));
  const [top, focus] = await page.evaluate('[document.querySelector("main h1").getBoundingClientRect().top, document.activeElement.tagName]');
  assert.ok(top >= 0 && top < 400, `the title is in view: ${top}`);
  assert.equal(focus, 'MAIN');
  assert.deepEqual(problems(page, refusals), []);
});

async function press(key, code, modifiers = 0) {
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key, ...(modifiers ? {} : key === 'Enter' ? { text: '\r' } : key.length === 1 ? { text: key } : {}), windowsVirtualKeyCode: code, modifiers });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key, windowsVirtualKeyCode: code, modifiers });
}

// A key that a loaded machine drops (focus not settled, chord window over) is sent again until its effect shows.
async function pressUntil(keys, condition, label) {
  for (let attempt = 0; attempt < 4; attempt++) {
    for (const [key, code, modifiers] of keys) await press(key, code, modifiers || 0);
    try { await page.wait(condition, label); return; } catch (error) { if (attempt === 3) throw error; }
  }
}

test('J11 palette and keys: Ctrl+K finds an issue by its key first, assign ola sets the assignee, g b opens the board, ? lists the keys', { timeout: 120000 }, async () => {
  const { cookie, issue } = await newIssue('J11 palette target');
  await freshSession();
  await signIn(page, server.url, people.mia);
  await goto(page, `${server.url}/issues`);
  await page.wait('!!document.querySelector("h1")', 'a page');
  await press('k', 75, 2);
  await page.wait('!!document.querySelector("#palette-input")', 'the palette');
  await page.text('#palette-input', issue.key);
  await page.wait(`(document.querySelector("[role=option]") || {}).textContent?.includes(${JSON.stringify(issue.key)})`, 'the exact key first');
  await press('Enter', 13);
  await page.wait(`location.pathname === "/issues/${issue.key}"`, 'the issue opened');
  await page.wait('!!document.querySelector("#issue-status")', 'the side controls');
  await press('k', 75, 2);
  await page.wait('!!document.querySelector("#palette-input")', 'the palette again');
  await page.text('#palette-input', 'assign ola');
  await page.wait('(document.querySelector("[role=option]") || {}).textContent?.includes("Assign to Ola")', 'the assign item');
  await press('Enter', 13);
  const ola = (await api(server.url, cookie, 'GET', '/api/users')).body.items.find(u => u.email === 'ola@northwind.test');
  for (let i = 0; i < 40; i++) {
    if ((await api(server.url, cookie, 'GET', `/api/issues/${issue.id}`)).body.assigneeId === ola.id) break;
    await new Promise(r => setTimeout(r, 250));
  }
  assert.equal((await api(server.url, cookie, 'GET', `/api/issues/${issue.id}`)).body.assigneeId, ola.id);
  await page.evaluate('document.activeElement && document.activeElement.blur(); document.body.focus()');
  await press('g', 71);
  await press('b', 66);
  await page.wait('location.pathname === "/board"', 'g b opens the board');
  await press('?', 191);
  await page.wait('document.body.innerText.includes("Tracker shortcuts")', 'the shortcut sheet');
  assert.deepEqual(problems(page, refusals), []);
});

// ---- S15 rest: the `/` key on each list, the current project, the people link, keys only, narrow search

test('the / key focuses the search box of each list (ids of Shortcuts.searchBoxOf)', { timeout: 150000 }, async () => {
  await freshSession();
  await signIn(page, server.url, people.ada);
  const boxes = { '/issues': 'issues-search', '/projects': 'projects-search', '/backlog': 'backlog-table-search', '/admin/audit': 'audit-search', '/admin/users': 'users-search', '/search': 'search-text' };
  for (const [path, id] of Object.entries(boxes)) {
    await goto(page, server.url + path);
    await page.wait(`!!document.getElementById(${JSON.stringify(id)})`, `the search box ${id} on ${path}`);
    await page.evaluate('document.activeElement && document.activeElement.blur(); document.body.focus()');
    await press('/', 191);
    await page.wait(`document.activeElement && document.activeElement.id === ${JSON.stringify(id)}`, `/ focuses ${id}`);
  }
  assert.deepEqual(problems(page, refusals), []);
});

test('current project: opening an API issue makes API current, g b opens its board, g l its backlog, and the server remembers', { timeout: 150000 }, async () => {
  await freshSession();
  await signIn(page, server.url, people.mia);
  const cookie = await apiSignIn(server.url, people.mia);
  const apiIssue = (await api(server.url, cookie, 'GET', '/api/issues?project=API&pageSize=1')).body.items[0];
  await goto(page, `${server.url}/issues/${apiIssue.key}`);
  await page.wait('!!document.querySelector("#issue-status")', 'the issue page');
  for (let i = 0; i < 40; i++) {
    if ((await api(server.url, cookie, 'GET', '/api/session')).body.currentProject === 'API') break;
    await new Promise(r => setTimeout(r, 250));
  }
  assert.equal((await api(server.url, cookie, 'GET', '/api/session')).body.currentProject, 'API', 'the server stores the current project');
  await page.evaluate('document.activeElement && document.activeElement.blur(); document.body.focus()');
  await press('g', 71);
  await press('b', 66);
  await page.wait('location.pathname === "/board"', 'g b opens the board');
  await page.wait('document.body.innerText.includes("API")', 'the board of API');
  await page.wait('!!document.querySelector("#board-project") && document.querySelector("#board-project").innerText.includes("API")', 'API chosen in the project filter');
  await press('g', 71);
  await press('l', 76);
  await page.wait('location.pathname === "/backlog"', 'g l opens the backlog');
  const apiId = (await api(server.url, cookie, 'GET', '/api/projects?pageSize=100')).body.items.find(p => p.key === 'API').id;
  const backlog = (await api(server.url, cookie, 'GET', `/api/projects/${apiId}/backlog`)).body;
  assert.ok(backlog.total > 0);
  await page.wait(`(document.querySelector("#backlog-summary") || {}).textContent?.includes("${backlog.total} issues, ${backlog.points} points")`, 'the totals of the backlog of API');
  // g i is every issue, whatever the current project is.
  await press('g', 71);
  await press('i', 73);
  await page.wait('location.pathname === "/issues"', 'g i opens all issues');
  await page.wait('!document.querySelector("[aria-busy=true]")', 'the list to finish loading');
  const total = (await api(server.url, cookie, 'GET', '/api/issues/summary')).body.total;
  await page.wait(`(() => { const m = document.body.innerText.match(/(\\d[\\d\\s,.]*) issues, /); return !!m && Number(m[1].replace(/\\D/g, '')) === ${total}; })()`, 'the list totals equal the API');
  // Back to WEB, so later cases start from the same current project.
  const webIssue = (await api(server.url, cookie, 'GET', '/api/issues?project=WEB&pageSize=1')).body.items[0];
  await goto(page, `${server.url}/issues/${webIssue.key}`);
  await page.wait('!!document.querySelector("#issue-status")', 'a WEB issue');
  assert.deepEqual(problems(page, refusals), []);
});

test('the people tab of search links to the open issues of that person, and the page stays narrow at 390 px', { timeout: 150000 }, async () => {
  await freshSession();
  await signIn(page, server.url, people.ada);
  const cookie = await apiSignIn(server.url, people.ada);
  const olaUser = (await api(server.url, cookie, 'GET', '/api/users')).body.items.find(u => u.email === 'ola@northwind.test');
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: false });
  try {
    await goto(page, `${server.url}/search?q=ola&kind=people`);
    await page.wait('Array.from(document.querySelectorAll("a[href]")).some(a => a.textContent.includes("Ola Haugen"))', 'Ola in the people hits');
    assert.equal(await page.evaluate('document.documentElement.scrollWidth <= window.innerWidth + 1'), true, 'no sideways scroll on /search at 390 px');
    assert.deepEqual(await checkPage(page), []);
    await page.evaluate(`Array.from(document.querySelectorAll("a[href]")).find(a => a.textContent.includes("Ola Haugen")).setAttribute("data-hit", "now")`);
    await page.click('[data-hit="now"]');
    await page.wait('location.pathname === "/issues" && location.search.includes("rule=")', 'All issues with a rule');
    await page.wait('!document.querySelector("[aria-busy=true]")', 'the list to finish loading');
    const shown = await page.evaluate(`(() => { const m = document.body.innerText.match(/(\\d[\\d\\s]*) issues?, (\\d+) points?/); return m ? Number(m[1].replace(/\\s/g, '')) : null; })()`);
    const total = (await api(server.url, cookie, 'GET', `/api/issues/summary?assignee=${olaUser.id}&category=open`)).body.total;
    assert.ok(total > 0);
    assert.equal(shown, total, 'the list shows the open issues of Ola');
  } finally {
    await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
  }
  assert.deepEqual(problems(page, refusals), []);
});

test('C11 keys only: sign in, g i, /, the palette to a record, change the priority, Ctrl+Z at the root undoes it, ? opens the help and Escape closes it', { timeout: 150000 }, async () => {
  await freshSession();
  const cookie = await apiSignIn(server.url, people.mia);
  const made = await api(server.url, cookie, 'POST', '/api/issues', { projectId: await webId(), title: 'C11 keys only target' });
  assert.equal(made.status, 201);
  const issue = made.body;
  // Sign in with the keyboard alone.
  await page.evaluate('document.querySelector("#login-email").focus()');
  await page.send('Input.insertText', { text: people.mia.email });
  await page.key('Tab');
  await page.send('Input.insertText', { text: people.mia.password });
  await page.key('Enter');
  await page.wait('!document.querySelector("#login-email") && !!document.querySelector("h1")', 'the app after a keyboard sign-in');
  await page.evaluate('document.activeElement && document.activeElement.blur(); document.body.focus()');
  await pressUntil([['g', 71], ['i', 73]], 'location.pathname === "/issues"', 'g i opens the list');
  await page.wait('!document.querySelector("[aria-busy=true]")', 'the list to finish loading');
  // A new page takes the focus to its content a moment after the address changes; a key faster than that
  // (the machine's, never a person's) would lose the search box to it again.
  await page.wait('document.activeElement && document.activeElement.id === "tracker-shell-content"', 'the new page to have the focus');
  await pressUntil([['/', 191]], 'document.activeElement && document.activeElement.id === "issues-search"', '/ focuses the search');
  await page.key('Escape');
  await pressUntil([['k', 75, 2]], '!!document.querySelector("#palette-input")', 'the palette');
  await page.text('#palette-input', issue.key);
  await page.wait(`(document.querySelector("[role=option]") || {}).textContent?.includes(${JSON.stringify(issue.key)})`, 'the key first');
  await press('Enter', 13);
  await page.wait(`location.pathname === "/issues/${issue.key}"`, 'the record');
  await page.wait('!!document.querySelector("#issue-status")', 'the side controls');
  await page.evaluate('document.activeElement && document.activeElement.blur(); document.body.focus()');
  const before = (await api(server.url, cookie, 'GET', `/api/issues/${issue.id}`)).body.priority;
  await pressUntil([['p', 80]], '!!document.querySelector("[role=option]")', 'the priority options');
  // LIBRARY (FINDINGS, "The library after three rounds"): a key pressed before the list has the focus and an
  // active option is lost, 40 to 90 ms after `p` and several hundred on a slow machine. Not the app's to mend.
  await page.wait(`document.getElementById(document.activeElement?.getAttribute('aria-activedescendant'))?.textContent.trim().toLowerCase().startsWith(${JSON.stringify(before)})`, 'the current priority as the active option');
  await press('ArrowDown', 40);
  await press('Enter', 13);
  let after = before;
  for (let i = 0; i < 40 && after === before; i++) {
    await new Promise(r => setTimeout(r, 250));
    after = (await api(server.url, cookie, 'GET', `/api/issues/${issue.id}`)).body.priority;
  }
  assert.notEqual(after, before, 'the priority was saved by keys');
  await page.evaluate('document.activeElement && document.activeElement.blur(); document.body.focus()');
  await press('z', 90, 2);
  for (let i = 0; i < 40 && after !== before; i++) {
    await new Promise(r => setTimeout(r, 250));
    after = (await api(server.url, cookie, 'GET', `/api/issues/${issue.id}`)).body.priority;
  }
  assert.equal(after, before, 'Ctrl+Z undid the change');
  await page.evaluate('document.activeElement && document.activeElement.blur(); document.body.focus()');
  await pressUntil([['?', 191]], 'document.body.innerText.includes("Tracker shortcuts")', 'the shortcut sheet');
  await page.key('Escape');
  await page.wait('!document.body.innerText.includes("Tracker shortcuts")', 'the sheet closed');
  assert.equal(await page.evaluate('!!document.activeElement'), true);
  assert.deepEqual(problems(page, refusals), []);
});

test('E7 search in the text: a comment is found by its words, the tab and the address follow, and the hit opens the issue', { timeout: 150000 }, async () => {
  await freshSession();
  await signIn(page, server.url, people.mia);
  const cookie = await apiSignIn(server.url, people.mia);
  const issue = (await api(server.url, cookie, 'GET', '/api/issues?project=WEB&pageSize=1')).body.items[0];
  const made = await api(server.url, cookie, 'POST', `/api/issues/${issue.id}/comments`, { body: 'The zyzzogeton was restarted on Friday' });
  assert.equal(made.status, 201);
  await goto(page, `${server.url}/search`);
  await page.wait('document.activeElement && document.activeElement.id === "search-text"', 'focus in the search box');
  await page.text('#search-text', 'restarted zyzzo');
  await page.wait(`Array.from(document.querySelectorAll('[role=tab]')).some(t => /Comments\\D*1$/.test(t.innerText))`, 'one hit in the Comments tab');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=tab]')).find(t => t.innerText.includes('Comments')).setAttribute('data-hit', 'tab')`);
  await page.click('[data-hit="tab"]');
  await see(page, 'Mia Dahl: The zyzzogeton was restarted on Friday');
  assert.equal(await page.evaluate('new URLSearchParams(location.search).get("kind")'), 'comments');
  await page.evaluate(`Array.from(document.querySelectorAll('#search-page a[href]')).find(a => a.innerText.includes('zyzzogeton')).setAttribute('data-hit', 'comment')`);
  await page.click('[data-hit="comment"]');
  await page.wait(`location.pathname === '/issues/${issue.key}'`, 'the issue of the comment');
  await see(page, 'The zyzzogeton was restarted on Friday');
  assert.deepEqual(problems(page, refusals), []);
});

// The cases below keep what two testers found in October (docs: FINDINGS.md); the ids are theirs.
const heading = text => page.wait(`Array.from(document.querySelectorAll('h1')).map(e => e.innerText).join('|') === ${JSON.stringify(text)}`, `the one heading "${text}"`);
const dialogs = '[role=dialog], [role=alertdialog]';

test('a customer searches, and no staff page opens by address or by key (tracker-1-1, 1-2, 1-7)', { timeout: 240000 }, async () => {
  await freshSession();
  await signIn(page, server.url, people.gus);
  const gus = await apiSignIn(server.url, people.gus);
  const mine = (await api(server.url, gus, 'GET', '/api/issues?pageSize=1')).body.items[0];
  await goto(page, `${server.url}/search?q=${mine.key}`);
  await page.wait(`!!document.querySelector('main a[href="/issues/${mine.key}"]')`, 'his own request among the hits');
  await pressUntil([['k', 75, 2]], '!!document.querySelector("[role=dialog] input")', 'the palette');
  await page.send('Input.insertText', { text: mine.key });
  await page.wait(`document.querySelector('[role=dialog]').innerText.includes(${JSON.stringify(mine.title)})`, 'the request in the palette');
  await page.key('Escape');
  for (const route of ['/projects/SUP', '/projects', '/board', '/backlog', '/sprints', '/activity', '/reports/velocity', '/projects/SUP/roadmap']) {
    await goto(page, server.url + route);
    await heading('No access');
  }
  await goto(page, server.url + '/issues');
  await heading('My requests');
  // The key of a page he may not open does nothing (tracker-r-6); one he may open still goes there.
  await press('g', 71);
  await press('b', 66);
  await new Promise(resolve => setTimeout(resolve, 600));
  assert.equal(await page.evaluate('location.pathname'), '/issues', 'g b goes nowhere');
  await goto(page, server.url + '/inbox');
  await pressUntil([['g', 71], ['i', 73]], 'location.pathname === "/issues"', 'g i');
  await heading('My requests');
  assert.deepEqual(problems(page, refusals), []);
});

test('a role without a permission meets the No access page and no button to it (tracker-1-4, 1-5, 1-6, 2-3)', { timeout: 240000 }, async () => {
  await freshSession();
  await signIn(page, server.url, people.vera);
  await goto(page, server.url + '/');
  await see(page, 'Nothing assigned');
  assert.equal(await page.evaluate('!!document.querySelector(\'main a[href="/issues/new"]\')'), false, 'no New issue on Home');
  await goto(page, server.url + '/issues');
  await heading('All issues');
  await goto(page, server.url + '/issues/new');
  await heading('No access');
  await see(page, 'issue.create');
  for (const person of [people.vera, people.mia, people.ivar]) {
    await freshSession();
    await signIn(page, server.url, person);
    await goto(page, server.url + '/projects/new');
    await heading('No access');
    await see(page, 'project.create');
  }
  assert.deepEqual(problems(page, refusals), []);
});

test('a comment being written is kept: leaving asks, Refresh keeps it, and after posting the box has the focus (tracker-1-8, 1-11)', { timeout: 240000 }, async () => {
  const { cookie, issue } = await newIssue('A comment to keep');
  await openIssue(people.mia, issue.key);
  const draft = 'document.querySelector("#issue-thread-draft").value';
  await page.text('#issue-thread-draft', 'Half a comment');
  await page.click('nav a[href="/projects"]');
  await see(page, 'Leave without saving');
  await pressButton('Stay');
  await page.wait('!document.body.innerText.includes("Leave without saving")', 'the question to close');
  assert.equal(await page.evaluate(draft), 'Half a comment');
  // Someone else changes the issue: the page says so, and Refresh reads it without the draft going.
  const ada = await apiSignIn(server.url, people.ada);
  const now = (await api(server.url, ada, 'GET', `/api/issues/${issue.id}`)).body;
  assert.equal((await api(server.url, ada, 'PATCH', `/api/issues/${issue.id}`, { version: now.version, set: { title: 'Changed by Ada' } })).status, 200);
  await page.wait('!!document.querySelector("#stale-notice")', 'the stale notice');
  await page.click('#stale-notice button', 'Refresh');
  await see(page, 'Changed by Ada');
  assert.equal(await page.evaluate(draft), 'Half a comment', 'Refresh keeps the draft');
  await page.click('#issue-thread-draft');
  for (let i = 0; i < 6 && !(await page.evaluate('document.activeElement.innerText || ""')).includes('Post comment'); i++) await page.key('Tab');
  await press('Enter', 13);
  await page.wait('document.activeElement.id === "issue-thread-draft" && document.activeElement.value === ""', 'the focus in the empty box');
  assert.equal((await api(server.url, cookie, 'GET', `/api/issues/${issue.id}/comments`)).body.total, 1);
  assert.deepEqual(problems(page, refusals), []);
});

test('Open the full form closes Quick create and takes the title along, and the form has room for its values (tracker-2-1, 1-15, 2-23)', { timeout: 180000 }, async () => {
  await freshSession();
  await signIn(page, server.url, people.mia);
  await goto(page, server.url + '/projects');
  await pressUntil([['c', 67]], '!!document.querySelector("#quick-title")', 'the dialog');
  await page.text('#quick-title', 'Carried over');
  await pressButton('Open the full form');
  await page.wait('location.pathname === "/issues/new" && document.querySelector("#issue-title")?.value === "Carried over"', 'the title in the full form');
  assert.equal(await page.evaluate(`document.querySelectorAll('${dialogs}').length`), 0, 'the dialog is closed');
  for (const id of ['issue-title', 'issue-sprint']) {
    const width = await page.evaluate(`document.getElementById('${id}').getBoundingClientRect().width`);
    assert.ok(width > 300, `#${id} is ${width} px wide`);
  }
  assert.deepEqual(problems(page, refusals), []);
});

test('an accepted issue and a move read as sentences in Norwegian (tracker-1-9, 1-10, 2-10)', { timeout: 180000 }, async () => {
  const { cookie, issue } = await newIssue('A move to read about');
  assert.equal((await api(server.url, cookie, 'PUT', `/api/issues/${issue.id}/watch`)).status, 200);
  const ada = await apiSignIn(server.url, people.ada);
  const now = (await api(server.url, ada, 'GET', `/api/issues/${issue.id}`)).body;
  assert.equal((await api(server.url, ada, 'PATCH', `/api/issues/${issue.id}`, { version: now.version, set: { status: 'todo' } })).status, 200);
  await freshSession();
  await signIn(page, server.url, people.mia);
  await pressButton('Norsk');
  await see(page, 'Innboks');
  try {
    await goto(page, server.url + '/inbox');
    await see(page, 'ble flyttet til To do');
    await goto(page, server.url + '/activity');
    await see(page, 'Ada Nilsen endret status fra Backlog til To do');
  } finally {
    await pressButton('English');
    await see(page, 'Inbox');
  }
  assert.deepEqual(problems(page, refusals), []);
});

// The cases below are the recheck of the same day (tracker-1-8 again, tracker-r-3, r-4, r-6).
async function changedByAda(issue, set) {
  const ada = await apiSignIn(server.url, people.ada);
  const now = (await api(server.url, ada, 'GET', `/api/issues/${issue.id}`)).body;
  assert.equal((await api(server.url, ada, 'PATCH', `/api/issues/${issue.id}`, { version: now.version, set })).status, 200);
  await page.wait('!!document.querySelector("#stale-refresh")', 'the stale notice');
}
const valueOf = id => page.evaluate(`document.getElementById('${id}')?.value`);

test('Refresh keeps the comment and the description being written, and a description someone else changed is still a conflict (tracker-1-8)', { timeout: 240000 }, async () => {
  const { cookie, issue } = await newIssue('Two texts to keep');
  const description = async () => (await api(server.url, cookie, 'GET', `/api/issues/${issue.id}`)).body.description;
  await openIssue(people.mia, issue.key);
  await page.text('#issue-thread-draft', 'Half a comment');
  await page.click('#edit-description');
  await page.wait('!!document.querySelector("#issue-description-editor")', 'the editor');
  await page.text('#issue-description-editor', 'Half a description');
  await changedByAda(issue, { priority: 'urgent' });
  await see(page, 'you are asked first if something you typed would be lost');
  await page.click('#stale-refresh');
  await page.wait('document.querySelector("#issue-priority").innerText.includes("Urgent")', 'the newest data');
  assert.deepEqual([await valueOf('issue-thread-draft'), await valueOf('issue-description-editor')], ['Half a comment', 'Half a description']);
  assert.ok(await page.evaluate('document.activeElement !== document.body'), 'the focus is in the page');
  await page.click('#save-description');
  await page.wait('!document.querySelector("#issue-description-editor")', 'the description to be saved');
  assert.equal(await description(), 'Half a description');
  // The same field: Refresh has read Ada's text, and saving over it must still ask.
  await page.click('#edit-description');
  await page.wait('!!document.querySelector("#issue-description-editor")', 'the editor again');
  await page.text('#issue-description-editor', 'Written by Mia');
  await changedByAda(issue, { description: 'Written by Ada' });
  await page.click('#stale-refresh');
  await page.wait('!document.querySelector("#stale-refresh") && !document.querySelector("[aria-busy=true]")', 'the refresh');
  await page.click('#save-description');
  await page.wait('!!document.querySelector("#keep-mine")', 'the conflict');
  assert.equal(await description(), 'Written by Ada', 'nothing is written before the answer');
  await page.click('#keep-mine');
  await page.wait('!document.querySelector("#issue-description-editor")', 'the answer to be saved');
  assert.equal(await description(), 'Written by Mia');
  assert.deepEqual(problems(page, refusals), []);
});

test('Refresh asks before a form or a changed comment loses its text (tracker-1-8)', { timeout: 240000 }, async () => {
  const { cookie, issue } = await newIssue('A form to keep');
  assert.equal((await api(server.url, cookie, 'POST', `/api/issues/${issue.id}/comments`, { body: 'Posted' })).status, 201);
  const asked = '!!document.querySelector("[role=alertdialog]")';
  await openIssue(people.mia, issue.key);
  await page.click('[id^="comment-edit-"]');
  await page.text('#edit-comment-text', 'Posted, and changed');
  await changedByAda(issue, { priority: 'high' });
  await page.click('#stale-refresh');
  await page.wait(asked, 'the question');
  await pressButton('Keep editing');
  await page.wait('!document.querySelector("[role=alertdialog]")', 'the question to close');
  assert.equal(await valueOf('edit-comment-text'), 'Posted, and changed');
  await page.click('#stale-refresh');
  await page.click('[role=alertdialog] button', 'Refresh');
  await page.wait('!document.querySelector("#edit-comment-text") && document.querySelector("#issue-priority")?.innerText.includes("High")', 'the newest data');

  await goto(page, `${server.url}/issues/${issue.key}/edit`);
  await page.wait('document.querySelector("#issue-title")?.value === "A form to keep"', 'the form');
  await page.text('#issue-title', 'A longer title');
  await changedByAda(issue, { priority: 'low' });
  await page.click('#stale-refresh');
  await page.wait(asked, 'the question of the form');
  await pressButton('Keep editing');
  assert.equal(await valueOf('issue-title'), 'A longer title');
  assert.deepEqual(problems(page, refusals), []);
});

test('the keyboard stays in Relations when one is removed (tracker-r-4)', { timeout: 240000 }, async () => {
  const { cookie, issue } = await newIssue('Three relations');
  for (const key of ['WEB-3', 'WEB-4', 'WEB-5']) assert.ok((await api(server.url, cookie, 'POST', `/api/issues/${issue.id}/links`, { kind: 'relates', target: key })).status < 300);
  await openIssue(people.mia, issue.key);
  await page.wait('document.querySelectorAll("[id^=remove-link-]").length === 3', 'the relations');
  const ids = await page.evaluate('Array.from(document.querySelectorAll("[id^=remove-link-]")).map(e => e.id)');
  const removed = async (id, next) => {
    await page.evaluate(`document.getElementById('${id}').focus()`);
    await page.key('Enter');
    await page.wait(`!document.getElementById('${id}') && document.activeElement.id === '${next}'`, `the focus on ${next}`);
  };
  await removed(ids[1], ids[2]);
  await removed(ids[2], ids[0]);
  await removed(ids[0], 'issue-link-target');
  assert.deepEqual(problems(page, refusals), []);
});

test('a customer is offered no project to switch to, and the keys listed are the ones a person may use (tracker-r-3, r-6)', { timeout: 240000 }, async () => {
  const listed = async () => {
    await pressUntil([['?', 191]], '!!document.querySelector("#shortcut-help, [role=dialog]")', 'the list of keys');
    const text = await page.evaluate('document.querySelector("[role=dialog]").innerText');
    await page.key('Escape');
    await page.wait('!document.querySelector("[role=dialog]")', 'the list to close');
    return ['audit log', 'the trash', 'import', 'triage', 'the board', 'Create an issue'].filter(name => text.includes(name));
  };
  await freshSession();
  await signIn(page, server.url, people.gus);
  await heading('My requests');
  await pressUntil([['k', 75, 2]], '!!document.querySelector("[role=dialog] input")', 'the palette');
  await page.wait('document.querySelector("[role=dialog]").innerText.includes("Go to all issues")', 'the commands');
  await page.send('Input.insertText', { text: 'SUP' });
  await page.wait('document.querySelector("[role=dialog]").innerText.includes("See all results")', 'the search');
  await page.wait('!document.querySelector("[role=dialog] [aria-busy=true]")', 'the answer');
  assert.equal(await page.evaluate('/Switch project/.test(document.querySelector("[role=dialog]").innerText)'), false);
  await page.key('Enter');
  await page.wait('location.pathname === "/search"', 'Enter to search');
  await goto(page, server.url + '/issues');
  await heading('My requests');
  assert.deepEqual(await listed(), ['Create an issue']);
  await goto(page, server.url + '/settings/shortcuts');
  await see(page, 'Go to all issues');
  assert.equal(await page.evaluate('/audit log|triage|the trash/.test(document.querySelector("main").innerText)'), false);
  await freshSession();
  await signIn(page, server.url, people.vera);
  await heading('Home');
  assert.deepEqual(await listed(), ['the board']);
  assert.deepEqual(problems(page, refusals), []);
});

test('the page stays on its own issue when a "Blocked by" relation is removed, and saves there (tracker-f1-1)', { timeout: 240000 }, async () => {
  const { cookie, issue } = await newIssue('Stays on its own page');
  const { issue: other } = await newIssue('Blocks the other one');
  await freshSession();
  await openIssue(people.mia, issue.key);
  await pickRelation('Blocked by', other.key, 'Blocks the other one');
  await page.wait('!!document.querySelector("[id^=remove-link-]")', 'the relation');
  await page.click('[id^=remove-link-]');
  await page.wait('!document.querySelector("[id^=remove-link-]")', 'the relation to go');
  assert.equal(await page.evaluate('document.querySelector("#issue-title-display").textContent.includes("Stays on its own page")'), true, 'the title is still that of the issue in the address');
  await page.click('#issue-priority');
  await page.click('[role=option]', 'Urgent');
  await page.wait(`(async () => (await (await fetch('/api/issues/${issue.id}')).json()).priority === 'urgent')()`, 'the priority of this issue on the server');
  const composer = await page.evaluate('Array.from(document.querySelectorAll("main textarea")).at(-1).id');
  await page.text(`[id="${composer}"]`, 'Written on the right page');
  await pressButton('Post comment');
  await page.wait(`(async () => (await (await fetch('/api/issues/${issue.id}')).json()).commentCount === 1)()`, 'the comment on this issue');
  const untouched = (await api(server.url, cookie, 'GET', `/api/issues/${other.id}`)).body;
  assert.deepEqual([untouched.priority, untouched.commentCount], ['medium', 0], 'the other issue is as it was');
  assert.deepEqual(problems(page, refusals), []);
});

test('an issue with no assignee is a hit that says so (tracker-f1-6)', { timeout: 150000 }, async () => {
  const { issue } = await newIssue('Unowned zebra crossing');
  await freshSession();
  await signIn(page, server.url, people.mia);
  await goto(page, server.url + '/search?q=zebra');
  await see(page, issue.key);
  await see(page, 'Backlog - Unassigned');
  assert.deepEqual(problems(page, refusals), []);
});

test('the keyboard stays by the description when its editor closes (tracker-f1-3)', { timeout: 150000 }, async () => {
  const { issue } = await newIssue('A description by keyboard');
  await openIssue(people.mia, issue.key);
  const enter = async (find, next) => {
    await page.wait(`!!(${find})`, find);
    await page.evaluate(`(${find}).focus()`);
    await page.key('Enter');
    await page.wait(`document.activeElement.id === '${next}'`, `the focus on ${next}`);
  };
  const open = 'document.getElementById("edit-description")';
  await enter(open, 'issue-description-editor');
  await enter('Array.from(document.querySelectorAll("main button")).find(e => e.textContent.trim() === "Cancel")', 'edit-description');
  await enter(open, 'issue-description-editor');
  await page.send('Input.insertText', { text: 'Typed.' });
  await enter('document.getElementById("save-description")', 'edit-description');
  assert.deepEqual(problems(page, refusals), []);
});
