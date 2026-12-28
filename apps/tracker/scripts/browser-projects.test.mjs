// Tracker browser cases for the projects screens (S21): J16 the cards, the overview, the settings,
// archive with the typed key, No access for a lead of another project, the key-only addresses.
// One server and one browser for the file.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, gone, goto, signIn, problems } from './server.mjs';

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

const expectedRefusals = /status of 40[13]|status of 409|status of 404|Failed to load resource/;
const ready = async () => {
  await page.wait('!!document.querySelector("h1")', 'a heading');
  await page.wait('!document.querySelector("[aria-busy=true]")', 'the page to finish loading');
};

async function press(name) {
  const pattern = JSON.stringify(name);
  await page.wait(`Array.from(document.querySelectorAll('button, [role=menuitem], a, [role=radio], label')).some(e => (e.getAttribute('aria-label') || e.textContent).includes(${pattern}))`, `the control ${name}`);
  await page.evaluate(`Array.from(document.querySelectorAll('button, [role=menuitem], a, [role=radio], label')).find(e => (e.getAttribute('aria-label') || e.textContent).includes(${pattern})).setAttribute('data-press', 'now')`);
  await page.click('[data-press="now"]');
  await page.evaluate(`document.querySelectorAll('[data-press]').forEach(e => e.removeAttribute('data-press'))`);
}

// The last control of that name: the confirm button of an open dialog comes after the page's own.
async function pressLast(name) {
  const pattern = JSON.stringify(name);
  await page.evaluate(`Array.from(document.querySelectorAll('button')).filter(e => e.textContent.trim() === ${pattern}).pop().setAttribute('data-press', 'now')`);
  await page.click('[data-press="now"]');
  await page.evaluate(`document.querySelectorAll('[data-press]').forEach(e => e.removeAttribute('data-press'))`);
}

async function signedInAs(person) {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, person);
}

test('J16 the project cards show health and open work; archived projects sit behind the switch; a number is not a project', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  await signedInAs(people.ada);
  await goto(page, server.url + '/projects');
  await ready();
  await page.wait('document.querySelectorAll("#projects-cards li, #projects-cards article").length >= 3', 'the project cards');
  await see(page, 'WEB');
  await see(page, 'On track');
  const arc = await api(server.url, cookie, 'POST', '/api/projects', { key: 'ARC', name: 'Old Archive Project' });
  assert.equal(arc.status, 201);
  assert.equal((await api(server.url, cookie, 'PUT', '/api/projects/ARC', { archived: true })).status, 200);
  await goto(page, server.url + '/projects');
  await ready();
  const all = (await api(server.url, cookie, 'GET', '/api/projects?archived=1')).body.items;
  const kinds = new Set(all.map(p => p.health));
  assert.ok(kinds.size >= 2, `the small seed shows two kinds of health: ${[...kinds]}`);
  for (const kind of kinds) await see(page, { onTrack: 'On track', atRisk: 'At risk', offTrack: 'Off track' }[kind]);
  await press('Archived');
  await see(page, 'Old Archive Project');
  assert.ok(!(await page.evaluate('document.body.innerText')).includes('Public API'), 'active projects are hidden under Archived');
  assert.deepEqual(problems(page, expectedRefusals), []);

  // A key opens the overview with the API's numbers; a number is the Not found page.
  await goto(page, server.url + '/projects/WEB');
  await ready();
  const overview = (await api(server.url, cookie, 'GET', '/api/projects/WEB/overview')).body;
  await page.wait(`document.body.innerText.includes(${JSON.stringify(String(overview.numbers.open))}) && !!document.querySelector('#stat-open')`, 'the open stat');
  await see(page, 'Latest activity');
  await goto(page, server.url + '/projects/1');
  await page.wait('document.body.innerText.includes("This page does not exist")', 'the Not found page for a number');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('J16 archive needs the typed key, an archived project is read only and unarchiving opens it again', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  const made = await api(server.url, cookie, 'POST', '/api/projects', { key: 'ZED', name: 'Zed Archive Test', description: 'For the archive case.' });
  assert.equal(made.status, 201);
  await signedInAs(people.ada);
  await goto(page, server.url + '/projects/ZED/settings');
  await ready();
  await press('Archive project');
  await page.wait('!!document.querySelector("#project-archive-dialog-phrase")', 'the typed confirmation');
  // Without the key the confirm button stays disabled.
  assert.equal(await page.evaluate(`(() => { const b = Array.from(document.querySelectorAll('button')).filter(e => e.textContent.trim() === 'Archive project').pop(); return !b || b.disabled || b.getAttribute('aria-disabled') === 'true'; })()`), true, 'confirm is disabled before the key is typed');
  await page.click('#project-archive-dialog-phrase');
  await page.send('Input.insertText', { text: 'ZED' });
  await pressLast('Archive project');
  await see(page, 'This project is archived');
  const issue = await api(server.url, cookie, 'POST', '/api/issues', { projectId: made.body.id, title: 'Late issue' });
  assert.equal(issue.status, 409);
  assert.equal(issue.body.code, 'projectArchived');
  await press('Unarchive project');
  await page.wait('!document.body.innerText.includes("This project is archived")', 'the banner to go');
  const again = await api(server.url, cookie, 'POST', '/api/issues', { projectId: made.body.id, title: 'Back again' });
  assert.equal(again.status, 201);
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('J16 a lead of another project gets No access on its settings; their own settings open', { timeout: 240000 }, async () => {
  await signedInAs(people.ivar);
  await goto(page, server.url + '/projects/SUP/settings');
  await page.wait('document.body.innerText.includes("No access")', 'the No access page');
  await goto(page, server.url + '/projects/WEB/settings');
  await ready();
  await page.wait('!!document.querySelector("#project-form")', "the lead's own settings form");
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('J16 members: the lead stays, a person with open issues needs the unassign dialog; labels rename and delete', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  await signedInAs(people.ada);
  const detail = (await api(server.url, cookie, 'GET', '/api/projects/WEB')).body;
  await goto(page, server.url + '/projects/WEB/settings/members');
  await ready();
  const leadButton = `member-remove-${detail.leadId}`;
  await page.wait(`!!document.getElementById(${JSON.stringify(leadButton)})`, 'the member list');
  await see(page, 'Deactivated');
  assert.equal(await page.evaluate(`document.getElementById(${JSON.stringify(leadButton)}).disabled`), true, 'the lead cannot be removed');

  // A member with open issues: Remove asks, and the confirmation clears the assignee on those issues.
  let victim = null;
  for (const m of detail.members) {
    if (m.id === detail.leadId) continue;
    const n = (await api(server.url, cookie, 'GET', `/api/issues/summary?project=WEB&assignee=${m.id}&category=open`)).body.total;
    if (n > 0) { victim = m; break; }
  }
  assert.ok(victim, 'a member of WEB has open issues');
  await page.click(`#member-remove-${victim.id}`);
  await page.wait('!!document.querySelector("#project-unassign-dialog-confirm")', 'the unassign dialog');
  await page.click('#project-unassign-dialog-confirm');
  await page.wait(`!document.getElementById('member-remove-${victim.id}')`, 'the member to go');
  const left = (await api(server.url, cookie, 'GET', `/api/issues/summary?project=WEB&assignee=${victim.id}&category=open`)).body.total;
  assert.equal(left, 0, 'the removed member has no open issues left in WEB');

  await goto(page, server.url + '/projects/WEB/settings/labels');
  await ready();
  await page.wait('!!document.querySelector("#label-name")', 'the label form');
  await page.click('#label-name');
  await page.send('Input.insertText', { text: 'j16-temp' });
  await press('Add');
  await see(page, 'j16-temp');
  const labels = (await api(server.url, cookie, 'GET', '/api/projects/WEB')).body.labels;
  const made = labels.find(l => l.name === 'j16-temp');
  assert.ok(made, 'the label is stored');
  await page.click(`#label-rename-${made.id}`);
  await page.wait('!!document.querySelector("#label-rename")', 'the rename field');
  await page.click('#label-rename');
  await page.key('a', 2);
  await page.send('Input.insertText', { text: 'j16-renamed' });
  await page.click('#label-rename-save');
  await see(page, 'j16-renamed');
  await page.click(`#label-delete-${made.id}`);
  await page.wait('!!document.querySelector("#label-delete-dialog, dialog[open]")', 'the delete dialog');
  await pressLast('Delete');
  await page.wait('!document.body.innerText.includes("j16-renamed")', 'the label to go');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// Types into the control a visible label names (S22: the wizard's fields have no id of their own).
async function fillLabel(label, text) {
  const pattern = JSON.stringify(label);
  await page.wait(`Array.from(document.querySelectorAll('label')).some(e => e.textContent.trim().startsWith(${pattern}) && document.getElementById(e.htmlFor))`, `the field ${label}`);
  await page.evaluate(`document.getElementById(Array.from(document.querySelectorAll('label')).find(e => e.textContent.trim().startsWith(${pattern}) && document.getElementById(e.htmlFor)).htmlFor).setAttribute('data-press', 'now')`);
  await page.click('[data-press="now"]');
  await page.evaluate(`document.querySelectorAll('[data-press]').forEach(e => e.removeAttribute('data-press'))`);
  await page.key('a', 2);
  await page.send('Input.insertText', { text });
}

test('J15 new project: the wizard in Norwegian, "key is taken" while typing, a Kanban board with Norwegian columns', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  await signedInAs(people.ada);
  await goto(page, server.url + '/settings');
  await ready();
  await page.click('button', 'Norsk');
  await see(page, 'Innstillinger');
  try {
    await goto(page, server.url + '/projects/new');
    await ready();
    await fillLabel('Nøkkel', 'WEB');
    await see(page, 'Den nøkkelen er tatt.');
    await fillLabel('Nøkkel', 'KAN');
    await gone(page, 'Den nøkkelen er tatt.');
    await fillLabel('Navn', 'J15 Kanban-team');
    await page.click('#wizard-next');
    await page.wait('!!document.querySelector("[role=radio], input[type=radio]")', 'the template step');
    await press('Kanban');
    await see(page, 'Under arbeid');
    await page.click('#wizard-next');
    await see(page, 'Lederen er også medlem.');
    await page.click('#wizard-next');
    await see(page, 'Sjekk verdiene');
    await see(page, 'J15 Kanban-team');
    await page.click('#wizard-next');
    await page.wait('location.pathname === "/projects/KAN"', 'the new project');
    const board = await api(server.url, cookie, 'GET', '/api/board?project=KAN');
    assert.equal(board.status, 200);
    assert.deepEqual(board.body.columns.map(c => c.name), ['Klar', 'Under arbeid', 'Gjennomgang', 'Ferdig']);
    const flow = (await api(server.url, cookie, 'GET', '/api/projects/KAN/workflow')).body;
    assert.equal(flow.mode, 'strict');
    assert.ok(flow.transitions.some(t => t.name === 'Trekk'), 'transition names are Norwegian too');
    assert.deepEqual(problems(page, expectedRefusals), []);
  } finally {
    await goto(page, server.url + '/settings');
    await page.click('button', 'English');
    await see(page, 'Settings');
  }
});

test('J9 workflow edit: add a status and two transitions, undo, redo, save; remove a status in use with the remap; a viewer has no access', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  const made = await api(server.url, cookie, 'POST', '/api/projects', { key: 'FLW', name: 'J9 Flow', template: 'kanban' });
  assert.equal(made.status, 201);
  for (const title of ['J9 first', 'J9 second']) {
    assert.equal((await api(server.url, cookie, 'POST', '/api/issues', { projectId: made.body.id, title })).status, 201);
  }
  await signedInAs(people.ada);
  await goto(page, server.url + '/projects/FLW/workflow');
  await ready();
  await page.wait('!!document.querySelector("#workflow-diagram")', 'the editor');
  await page.click('#workflow-add-status');
  await page.wait('!!document.querySelector("#status-name")', 'the new status');
  await fillLabel('Status name', 'QA');
  await page.click('#status-review');
  await page.click('#target-review-status_1');
  await page.click('#status-status_1');
  await page.click('#target-status_1-done');
  await page.wait('document.getElementById("target-status_1-done").checked', 'the second transition');
  await press('Undo');
  await page.wait('!document.getElementById("target-status_1-done").checked', 'undo removes the transition');
  await press('Redo');
  await page.wait('document.getElementById("target-status_1-done").checked', 'redo brings it back');
  await page.click('#workflow-save');
  await see(page, 'Workflow saved.');
  let flow = (await api(server.url, cookie, 'GET', '/api/projects/FLW/workflow')).body;
  assert.deepEqual(flow.statuses.map(s => s.name), ['Ready', 'Doing', 'Review', 'Done', 'QA']);
  assert.ok(flow.transitions.some(t => t.from === 'review' && t.to === 'status_1') && flow.transitions.some(t => t.from === 'status_1' && t.to === 'done'), 'both transitions are stored');

  const issues = (await api(server.url, cookie, 'GET', `/api/issues?project=${made.body.id}&pageSize=10`)).body.items;
  await goto(page, server.url + '/issues/' + issues[0].key);
  await ready();
  await see(page, 'QA');

  // Ready holds both issues: removing it asks where they go.
  await goto(page, server.url + '/projects/FLW/workflow');
  await ready();
  await page.click('#status-ready');
  await page.click('#workflow-remove-status');
  // A workflow needs a to-do status: Doing, now the initial one, becomes one.
  await see(page, 'A workflow needs at least one to-do');
  await press('To do');
  await gone(page, 'A workflow needs at least one to-do');
  await page.click('#workflow-save');
  await page.wait('!!document.querySelector("#remap-confirm")', 'the remap modal');
  await page.evaluate(`Array.from(document.querySelectorAll('dialog label, [role=dialog] label, dialog [role=radio], [role=dialog] [role=radio]')).find(e => e.textContent.trim() === 'Doing').setAttribute('data-press', 'now')`);
  await page.click('[data-press="now"]');
  await page.evaluate(`document.querySelectorAll('[data-press]').forEach(e => e.removeAttribute('data-press'))`);
  await page.click('#remap-confirm');
  await see(page, 'Workflow saved.');
  const moved = (await api(server.url, cookie, 'GET', `/api/issues?project=${made.body.id}&pageSize=10`)).body.items;
  assert.deepEqual(moved.map(i => i.status), ['doing', 'doing']);
  flow = (await api(server.url, cookie, 'GET', '/api/projects/FLW/workflow')).body;
  assert.ok(!flow.statuses.some(s => s.key === 'ready'), 'Ready is gone');
  assert.deepEqual(problems(page, expectedRefusals), []);

  await signedInAs(people.vera);
  await goto(page, server.url + '/projects/WEB/workflow');
  await page.wait('document.body.innerText.includes("No access")', 'the No access page for a viewer');
});

test('the wizard says every time that a key is taken, and asks before it is left (tracker-2-5, 2-6, 2-14)', { timeout: 240000 }, async () => {
  await signedInAs(people.ada);
  await goto(page, server.url + '/projects');
  await ready();
  await page.click('main a[href="/projects/new"]');
  await page.wait('!!document.querySelector("#project-key")', 'the wizard');
  for (const key of ['WEB', 'web', 'WEB']) {
    await page.text('#project-key', '');
    await gone(page, 'That key is taken.');
    await page.text('#project-key', key);
    await see(page, 'That key is taken.');
  }
  await page.text('#project-key', 'ASK');
  await gone(page, 'That key is taken.');
  await page.text('#project-name', 'Asks first');
  await page.click('#wizard-next');
  await page.wait('!!document.querySelector("[role=radio], input[type=radio]")', 'the template step');
  await page.click('#wizard-next');
  await see(page, 'The lead is a member too.');
  await page.click('#wizard-next');
  await see(page, 'Visibility');
  await see(page, 'No members.');
  await page.evaluate('history.back()');
  await see(page, 'Leave without saving');
  await press('Stay');
  await gone(page, 'Leave without saving');
  await see(page, 'Asks first');
  await press('Cancel');
  await see(page, 'Leave without saving');
  await pressLast('Leave');
  await page.wait('location.pathname === "/projects"', 'the list');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// Presses Enter on the element with this id and waits for the focus to be on the next one.
async function enterThen(id, next, what) {
  await page.wait(`!!document.getElementById('${id}') && !document.getElementById('${id}').disabled`, id);
  await page.evaluate(`document.getElementById('${id}').focus()`);
  await page.key('Enter');
  await page.wait(`document.activeElement.id === '${next}'`, `the focus on ${next} ${what}`);
}

test('the keyboard stays in the labels, the members and the archive of a project (tracker-f1-3)', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  const made = (await api(server.url, cookie, 'POST', '/api/projects', { key: 'KEYS', name: 'By keyboard' })).body;
  await signedInAs(people.ada);
  const detail = async () => (await api(server.url, cookie, 'GET', '/api/projects/KEYS')).body;
  await goto(page, server.url + '/projects/KEYS/settings/labels');
  await ready();
  for (const name of ['aa-first', 'bb-second']) {
    await page.click('#label-name');
    await page.send('Input.insertText', { text: name });
    await enterThen('label-add', 'label-name', 'after Add');
    await see(page, name);
  }
  const labels = (await detail()).labels;
  const id = name => labels.find(l => l.name === name).id;
  await enterThen(`label-rename-${id('aa-first')}`, 'label-rename', 'when the field opens');
  await page.send('Input.insertText', { text: 'x' });
  await enterThen('label-rename-save', `label-rename-${id('aa-first')}`, 'after Save');
  await enterThen(`label-rename-${id('aa-first')}`, 'label-rename', 'when it opens again');
  await page.evaluate(`Array.from(document.querySelectorAll('main button')).find(e => e.textContent.trim() === 'Cancel').focus()`);
  await page.key('Enter');
  await page.wait(`document.activeElement.id === 'label-rename-${id('aa-first')}'`, 'the focus on Rename after Cancel');
  await page.key('Tab');
  await page.key('Enter');
  await page.wait('!!document.querySelector("[role=alertdialog]")', 'the question');
  await enterThen('label-delete-dialog-confirm', `label-delete-${id('bb-second')}`, 'after Delete');

  const people2 = (await api(server.url, cookie, 'GET', '/api/users')).body.items.filter(u => u.active && !(made.members ?? []).some(m => m.id === u.id)).slice(0, 2).map(u => u.id);
  const own = (await detail()).members.map(m => m.id);
  assert.equal((await api(server.url, cookie, 'PUT', '/api/projects/KEYS/members', { userIds: [...own, ...people2], unassign: false })).status, 200);
  await goto(page, server.url + '/projects/KEYS/settings/members');
  await ready();
  await page.click('#member-add');
  await page.click('[role=option]');
  await enterThen('member-add-button', 'member-add', 'after Add');
  const { members, leadId } = await detail();
  const free = members.filter(m => m.id !== leadId).map(m => m.id);
  assert.ok(free.length >= 3);
  await page.wait(`!!document.getElementById('member-remove-${free[2]}')`, 'the new member');
  await enterThen(`member-remove-${free[0]}`, `member-remove-${free[1]}`, 'after Remove');
  await page.wait(`!document.getElementById('member-remove-${free[0]}')`, 'the member to go');

  await goto(page, server.url + '/projects/KEYS/settings');
  await ready();
  await page.click('#project-archive');
  await page.wait('!!document.querySelector("#project-archive-dialog-phrase")', 'the typed confirmation');
  await page.click('#project-archive-dialog-phrase');
  await page.send('Input.insertText', { text: 'KEYS' });
  await enterThen('project-archive-dialog-confirm', 'project-unarchive', 'after Archive');
  await enterThen('project-unarchive', 'project-archive', 'after Unarchive');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('Cancel of the question about a member with open issues gives the keyboard back to Remove (tracker-f1-3)', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  await signedInAs(people.ada);
  const detail = (await api(server.url, cookie, 'GET', '/api/projects/API')).body;
  let busy;
  for (const m of detail.members.filter(m => m.id !== detail.leadId)) {
    if ((await api(server.url, cookie, 'GET', `/api/issues/summary?project=API&assignee=${m.id}&category=open`)).body.total > 0) { busy = m.id; break; }
  }
  await goto(page, server.url + '/projects/API/settings/members');
  await ready();
  await enterThen(`member-remove-${busy}`, 'project-unassign-dialog-cancel', 'in the question');
  await enterThen('project-unassign-dialog-cancel', `member-remove-${busy}`, 'after Cancel');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// The issue list with one issue found by its key, and the names in the menu of its row.
async function findRow(key) {
  await goto(page, server.url + '/issues');
  await ready();
  await page.text('#issues-search', key);
  await page.wait(`(() => { const rows = document.querySelectorAll('#issues-scroll tbody tr'); return rows.length === 1 && rows[0].textContent.includes('${key}'); })()`, `the row of ${key}`);
}

async function openRowMenu() {
  await page.click(`[id="${await page.evaluate("document.querySelector('[id^=issues-rowmenu-][id$=-trigger]').id")}"]`);
  await page.wait('!!document.querySelector("[role=menuitem]")', 'the row menu');
  return page.evaluate('Array.from(document.querySelectorAll("[role=menuitem]")).map(e => e.textContent.trim())');
}

async function archiveApi(cookie, archived) {
  const answer = await api(server.url, cookie, 'PUT', '/api/projects/API', { archived });
  assert.equal(answer.status, 200, JSON.stringify(answer.body));
}

test('an issue of an archived project has no Edit, no form and no change in its row menu (tracker-f3-1, f3-2)', { timeout: 300000 }, async () => {
  const ada = await apiSignIn(server.url, people.ada);
  const mia = await apiSignIn(server.url, people.mia);
  const issue = (await api(server.url, ada, 'GET', '/api/issue-keys/API-2')).body;
  assert.equal((await api(server.url, mia, 'POST', `/api/issues/${issue.id}/comments`, { body: 'Written before the archive' })).status, 201);
  await archiveApi(ada, true);
  try {
    await signedInAs(people.mia);
    await goto(page, server.url + '/issues/API-2');
    await ready();
    await see(page, 'This project is archived. The issue can be read, not changed.');
    await see(page, 'Written before the archive');
    assert.equal(await page.evaluate('!!document.querySelector("#edit-issue, [id^=comment-edit-], [id^=comment-delete-]")'), false, 'no Edit, and none on her own comment');
    // The address of the form says why there is none.
    await goto(page, server.url + '/issues/API-2/edit');
    await ready();
    await see(page, 'This project is archived. The issue can be read, not changed.');
    assert.equal(await page.evaluate('!!document.querySelector("#issue-save")'), false, 'no form');
    const refused = await api(server.url, mia, 'PUT', `/api/issues/${issue.id}`, { title: 'Changed all the same', version: issue.version });
    assert.deepEqual([refused.status, refused.body.code], [409, 'projectArchived']);

    await signedInAs(people.ada);
    await findRow('API-3');
    assert.deepEqual(await openRowMenu(), ['Open'], 'nothing that changes it');
  } finally {
    await archiveApi(ada, false);
  }
  await findRow('API-3');
  assert.deepEqual(await openRowMenu(), ['Open', 'Assign to me', 'Delete'], 'all of it again when the project is back');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('a refused change from the row menu is an error in view, not a success (tracker-f3-2)', { timeout: 300000 }, async () => {
  const ada = await apiSignIn(server.url, people.ada);
  await signedInAs(people.ada);
  await page.setViewport(1280, 700);
  try {
    for (const action of ['Delete', 'Assign to me']) {
      await goto(page, server.url + '/issues?project=API');
      await ready();
      await findRow('API-3');
      // Archived by someone else while the list is open; the list is scrolled down.
      await archiveApi(ada, true);
      await page.send('Input.dispatchMouseEvent', { type: 'mouseWheel', x: 700, y: 400, deltaX: 0, deltaY: 400 });
      await openRowMenu();
      await page.click('[role=menuitem]', action);
      await see(page, 'The project is archived. Nothing in it can change.');
      const shown = await page.evaluate(`(() => {
        const hits = Array.from(document.querySelectorAll('[class*=toast], .klar-alert')).filter(e => e.textContent.includes('Nothing in it can change'));
        const last = hits.pop();
        const box = last.getBoundingClientRect();
        return { success: !!document.querySelector('.klar-alert--success'), inView: box.height > 0 && box.top >= 0 && box.bottom <= innerHeight };
      })()`);
      assert.deepEqual(shown, { success: false, inView: true }, action);
      await archiveApi(ada, false);
    }
  } finally {
    await api(server.url, ada, 'PUT', '/api/projects/API', { archived: false });
    await page.setViewport(1280, 900);
  }
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('the workflow editor of an archived project is read-only, and says so when it is archived meanwhile (tracker-g1-1)', { timeout: 300000 }, async () => {
  const ada = await apiSignIn(server.url, people.ada);
  const state = () => page.evaluate(`(() => {
    const off = id => { const e = document.getElementById(id); return e.disabled || e.getAttribute('aria-disabled') === 'true'; };
    return { name: document.querySelector('#status-name').value, readOnly: document.querySelector('#status-name').readOnly,
      off: ['workflow-save', 'workflow-add-status', 'workflow-remove-status'].filter(off).length,
      moves: Array.from(document.querySelectorAll('[aria-label*="Move"]')).filter(e => e.getClientRects().length && !e.disabled && e.getAttribute('aria-disabled') !== 'true').length };
  })()`);
  await signedInAs(people.ivar);
  await archiveApi(ada, true);
  try {
    await goto(page, server.url + '/projects/API/workflow');
    await page.wait('!!document.querySelector("#status-name")?.readOnly', 'the locked editor');
    const locked = await state();
    assert.deepEqual([locked.readOnly, locked.off, locked.moves], [true, 3, 0]);
    // The statuses can still be looked through.
    await page.click('[id^="status-"]', 'In progress');
    await page.wait('document.querySelector("#status-name").value === "In progress"', 'another status');
    assert.deepEqual(problems(page, expectedRefusals), []);

    // Archived by someone else while Ivar changes a name.
    await archiveApi(ada, false);
    await goto(page, server.url + '/projects/API/workflow');
    await page.wait('!!document.querySelector("#status-name")', 'the editor');
    await ready();
    await page.text('#status-name', 'Waiting');
    await archiveApi(ada, true);
    await page.click('#workflow-save');
    await page.wait('!!document.querySelector("#workflow-problem")', 'the refusal');
    const said = await page.evaluate('document.querySelector("#workflow-problem").innerText');
    assert.match(said, /The project is archived/);
    assert.doesNotMatch(said, /Someone else/);
    await page.wait('!!document.querySelector("#status-name")?.readOnly', 'the editor to lock');
    assert.equal((await state()).name, 'Waiting', 'what was typed is still there to read');
    await page.wait('document.activeElement.id === "workflow-problem"', 'the focus on the reason');
  } finally {
    await api(server.url, ada, 'PUT', '/api/projects/API', { archived: false });
  }
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('Assign to me in a row: a success takes the refusal away, and a conflict keeps the keyboard on the row (tracker-g1-3, g1-5)', { timeout: 300000 }, async () => {
  const ada = await apiSignIn(server.url, people.ada);
  const ola = (await api(server.url, ada, 'GET', '/api/users')).body.items.find(u => u.name === 'Ola Haugen').id;
  await signedInAs(people.mia);
  await goto(page, server.url + '/issues');
  await ready();
  // The last row: an issue that someone changes goes to the top when the list is read again.
  const id = await page.evaluate("Array.from(document.querySelectorAll('#issues-scroll tbody tr [id^=issues-rowmenu-][id$=-trigger]')).pop().id");
  const issue = Number(id.match(/\d+/)[0]);
  const assign = async () => {
    await page.click(`[id="${id}"]`);
    await page.wait('!!document.querySelector("[role=menuitem]")', 'the row menu');
    await page.click('[role=menuitem]', 'Assign to me');
  };
  const refusal = '!!Array.from(document.querySelectorAll(".klar-toast--danger")).find(e => e.getClientRects().length)';
  await page.setOffline(true);
  try {
    await assign();
    await see(page, 'The server could not be reached.');
  } finally { await page.setOffline(false); }
  await assign();
  await see(page, 'is assigned to you');
  await page.wait(`!(${refusal})`, 'the refusal to go');

  await goto(page, server.url + '/issues');
  await ready();
  await page.wait(`!!document.getElementById(${JSON.stringify(id)})`, 'the row');
  const now = (await api(server.url, ada, 'GET', `/api/issues/${issue}`)).body;
  assert.equal((await api(server.url, ada, 'PATCH', `/api/issues/${issue}`, { version: now.version, set: { assigneeId: ola } })).status, 200);
  await assign();
  await see(page, 'Someone else changed this issue');
  await page.evaluate('new Promise(r => setTimeout(r, 500))');
  assert.equal(await page.evaluate('document.activeElement.id'), id, 'the menu button of the row');
  assert.match(await page.evaluate(`document.getElementById(${JSON.stringify(id)}).closest('tr').innerText`), /Ola Haugen/, 'the row shows what the other person did');
  await assign();
  await see(page, 'is assigned to you');
  await page.wait(`!(${refusal})`, 'the refusal to go');
  assert.deepEqual(problems(page, /Failed to load resource|ERR_INTERNET_DISCONNECTED/), []);
});
