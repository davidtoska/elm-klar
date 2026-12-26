// Pulse browser file, slice X1: administration and audit. J10 (an administrator creates a person with two
// team rows, the second naming a team twice gets the server's message, changes the role, deactivates with
// the name typed, and finds all of it in the audit log with the Diff), the last-admin refusal on the role
// field, the role table with its 36 permissions, and the team chooser.
// One server and one browser for the file (COMMON 4.2). The administrator is signed in through the API.
import test, { after, before, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';
import { steps } from './steps.mjs';

let app;
let page;
let s;

before(async () => {
  app = await startPulse();
  page = await browser({ waitMs: 20000 });
  s = steps(app, page);
  await open('/sign-in');
  const status = await call('POST', '/session', { email: 'ingrid.solberg@brygga.example', password: 'pulse-admin-1' }, 'admin-in');
  assert.equal(status.status, 200);
});

beforeEach(() => { page.errors.length = 0; });

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.send('Page.bringToFront');
  await page.wait('!window.__old && document.readyState === "complete"', `the page at ${path} to load`);
}

const text = () => page.evaluate('(document.body ? document.body.innerText : "")');
const see = (words) => page.wait(`(document.body ? document.body.innerText : "").includes(${JSON.stringify(words)})`, `text "${words}"`);
const waitHeading = (words) => page.wait(`(document.querySelector("h1")?.innerText ?? "") === ${JSON.stringify(words)}`, `heading "${words}"`);
const where = () => page.evaluate('location.pathname + location.search');
const mark = (finder) => page.wait(`(() => { document.querySelectorAll("[data-t]").forEach(e => e.removeAttribute("data-t")); const e = ${finder}; if (e) e.setAttribute("data-t", "1"); return !!e; })()`, 'the element');
const problems = (allowed) => page.errors.filter((e) => !/favicon/.test(JSON.stringify(e)) && !(allowed && allowed.test(JSON.stringify(e))));

let counter = 0;
const call = (method, path, body, key) => page.evaluate(`fetch(${JSON.stringify('/api' + path)}, { method: ${JSON.stringify(method)}, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': ${JSON.stringify(key || 'x10')} + '-' + ${++counter} }, body: ${body === undefined ? 'undefined' : JSON.stringify(JSON.stringify(body))} }).then(async r => ({ status: r.status, body: await r.json().catch(() => ({})) }))`);

// The n-th form control (from 0) whose label starts with `label`: an input or a select's combobox button.
const control = (label, n = 0) => `Array.from(document.querySelectorAll('input,textarea,button[role=combobox]')).filter(e => ((e.labels && e.labels[0] && e.labels[0].textContent) || e.getAttribute('aria-label') || '').trim().startsWith(${JSON.stringify(label)}))[${n}]`;

async function fillField(label, value) {
  await mark(control(label));
  await page.text('[data-t="1"]', value);
}

async function choose(label, option, n = 0) {
  await mark(control(label, n));
  await page.click('[data-t="1"]');
  await mark(`(() => { const all = Array.from(document.querySelectorAll('[role=option]')); return all.find(o => o.textContent.trim() === ${JSON.stringify(option)}) || all.find(o => o.textContent.trim().startsWith(${JSON.stringify(option)})); })()`);
  await page.click('[data-t="1"]');
}

// The add button keeps the id of its group (Form.domId), so it is found by its words.
const addTeam = async () => { await mark('Array.from(document.querySelectorAll("button")).find(b => b.textContent.trim() === "Add team")'); await page.click('[data-t="1"]'); };

const teams = async () => (await call('GET', '/teams')).body.items;

test('J10 people: create with two team rows, a team twice is refused on the second row, change the role, deactivate, audit with Diff', { timeout: 240000 }, async () => {
  const [first, second] = await teams();
  await open('/admin/users/new');
  await waitHeading('New user');
  await page.click('#user-save');
  await page.wait('document.querySelectorAll("[aria-invalid=true]").length > 0', 'the field problems');
  assert.equal(await where(), '/admin/users/new');
  await fillField('Name', 'J10 Nora Test');
  await fillField('Email', 'j10.nora@brygga.example');
  await choose('Role', 'Engineer');
  await addTeam();
  await page.wait(`!!(${control('Team 1, Team')})`, 'the first team row');
  await choose('Team 1, Team', first.name);
  await addTeam();
  await page.wait(`!!(${control('Team 2, Team')})`, 'the second team row');
  await choose('Team 2, Team', first.name);
  await page.click('#user-save');
  await see('This team is already on the list.');
  assert.equal(await where(), '/admin/users/new');
  await choose('Team 2, Team', second.name);
  await page.click('#user-save');
  await waitHeading('Users');
  await see('Saved J10 Nora Test.');
  const made = (await call('GET', '/users?pageSize=200')).body.items.find((u) => u.name === 'J10 Nora Test');
  assert.ok(made, 'the person exists');
  assert.deepEqual(made.teams.map((t) => t.key).sort(), [first.key, second.key].sort());
  assert.equal(made.active, true);

  // change the role from the edit route
  await open(`/admin/users/${made.id}/edit`);
  await waitHeading('Edit J10 Nora Test');
  await page.wait(`${control('Name')}?.value === "J10 Nora Test"`, 'the loaded person');
  await choose('Role', 'Team lead');
  await page.click('#user-save');
  await waitHeading('Users');
  assert.equal((await call('GET', `/users/${made.id}`)).body.role, 'lead');

  // deactivate with the name typed
  await open('/admin/users');
  await page.wait('document.querySelectorAll("tbody tr").length > 0', 'the list');
  await page.click(`#deactivate-user-${made.id}`);
  await page.wait('!!document.querySelector("[role=alertdialog] input, [role=dialog] input")', 'the question');
  await mark('document.querySelector("[role=alertdialog] input, [role=dialog] input")');
  await page.text('[data-t="1"]', 'J10 Nora Test');
  await mark('Array.from(document.querySelectorAll("[role=alertdialog] button, [role=dialog] button")).find(b => b.textContent.trim() === "Deactivate")');
  await page.click('[data-t="1"]');
  await see('Deactivated J10 Nora Test.');
  assert.equal((await call('GET', `/users/${made.id}`)).body.active, false);

  // the audit log has all three, and a row opens a drawer with the Diff
  await open('/audit?q=J10+Nora');
  await waitHeading('Audit log');
  await page.wait('document.querySelectorAll("tbody tr").length >= 3', 'the audit rows');
  const body = await text();
  for (const action of ['Created', 'Changed', 'Deactivated']) assert.ok(body.includes(action), `${action} is in the log`);
  await mark('Array.from(document.querySelectorAll("tbody tr")).find(r => r.innerText.includes("Changed"))');
  await page.click('[data-t="1"]');
  await page.wait('!!document.querySelector("[role=dialog]")', 'the drawer');
  await page.wait('document.querySelector("[role=dialog]").innerText.includes("role")', 'the Diff names the role');
  const drawer = await page.evaluate('document.querySelector("[role=dialog]").innerText');
  assert.ok(/Engineer|engineer/.test(drawer) && /lead/.test(drawer), 'both sides of the role change: ' + drawer);
  assert.deepEqual(problems(/422/), []);
});

test('Last admin: demoting the only administrator is refused with a message on the role field', { timeout: 120000 }, async () => {
  const all = (await call('GET', '/users?pageSize=200')).body.items;
  const ingrid = all.find((u) => u.email === 'ingrid.solberg@brygga.example');
  for (const other of all.filter((u) => u.role === 'admin' && u.id !== ingrid.id)) {
    const body = (await call('GET', `/users/${other.id}`)).body;
    const done = await call('PUT', `/users/${other.id}`, { name: body.name, email: body.email, role: 'lead', title: body.title, timeZone: body.timeZone, teams: body.teams.map((t) => ({ teamId: t.id, isLead: t.isLead })), version: body.version });
    assert.equal(done.status, 200, JSON.stringify(done.body));
  }
  await open(`/admin/users/${ingrid.id}/edit`);
  await waitHeading('Edit Ingrid Solberg');
  await page.wait(`${control('Name')}?.value === "Ingrid Solberg"`, 'the loaded person');
  await choose('Role', 'Engineer');
  await page.click('#user-save');
  await s.press('button', 'Give up the role');
  await see('This is the last admin.');
  assert.equal(await where(), `/admin/users/${ingrid.id}/edit`);
  assert.equal((await call('GET', `/users/${ingrid.id}`)).body.role, 'admin');
  assert.deepEqual(problems(/422/), []);
});

test('Roles: the matrix shows 36 permissions by 5 roles and each role\'s people', { timeout: 90000 }, async () => {
  await open('/admin/roles');
  await waitHeading('Roles and permissions');
  await page.wait('document.body.innerText.includes("service.read")', 'the matrix');
  const keys = await page.evaluate(`Array.from(new Set(document.body.innerText.split('\\n').map(l => l.trim()).filter(l => /^[a-z]+\\.[a-z]+$/.test(l)))).length`);
  assert.equal(keys, 36);
  const body = await text();
  for (const role of ['Administrator', 'Team lead', 'Engineer', 'Communications', 'Viewer']) assert.ok(body.includes(role), role);
  assert.ok(body.includes('Ingrid Solberg'), 'the administrators are named');
  assert.deepEqual(problems(), []);
});

test('Teams: a team\'s members are chosen with the Transfer and saved', { timeout: 90000 }, async () => {
  const [team] = await teams();
  await open('/admin/teams');
  await waitHeading('Teams');
  await see(`Members of ${team.name}`);
  await see('In the team');
  await page.click('#team-save');
  await see(`Saved the members of ${team.name}.`);
  assert.deepEqual(problems(), []);
});

test('Viewer: no administration entries and No access on the routes', { timeout: 90000 }, async () => {
  await open('/sign-in');
  assert.equal((await call('DELETE', '/session')).status, 204);
  assert.equal((await call('POST', '/session', { email: 'thomas.berg@brygga.example', password: 'pulse-viewer-1' }, 'viewer-in')).status, 200);
  await open('/services');
  await page.wait('(document.body ? document.body.innerText : "").includes("Sign out")', 'the shell');
  assert.ok(!(await text()).includes('Administration'));
  for (const path of ['/audit', '/admin/users', '/admin/teams', '/admin/roles', '/admin/users/new']) {
    await open(path);
    await waitHeading('No access');
  }
  assert.equal((await call('GET', '/roles')).status, 403);
  assert.deepEqual(problems(/40[13]/), []);
});

// J19 Reports (X10): a viewer opens the reliability report and chooses "30 days": the address holds the range and a
// reload keeps it; the services table's incident total equals the sum of the chart's data table; the viewer has no Alert
// noise entry. A lead opens Alert noise: the first rule's firings equal the API's, its link opens the rule page, and the
// CSV link answers text/csv. A range of more than 24 months shows the server's message at the picker.
const openPicker = async () => {
  await mark('document.querySelector("[role=group] button")');
  await page.click('[data-t="1"]');
};
const choosePreset = async (words) => {
  await openPicker();
  await mark(`Array.from(document.querySelectorAll("button")).find(b => b.textContent.trim() === ${JSON.stringify(words)})`);
  await page.click('[data-t="1"]');
};
const sum = (nums) => nums.reduce((a, b) => a + b, 0);

test('J19 reports: viewer, range in the address, table equals the chart, no Alert noise; lead, rule link and CSV', { timeout: 240000 }, async () => {
  await open('/sign-in');
  assert.equal((await call('DELETE', '/session')).status, 204);
  assert.equal((await call('POST', '/session', { email: 'thomas.berg@brygga.example', password: 'pulse-viewer-1' }, 'j19-viewer')).status, 200);
  await open('/reports/reliability');
  await waitHeading('Reliability report');
  await page.wait('/from=\\d{4}-\\d\\d-\\d\\d&to=\\d{4}-\\d\\d-\\d\\d/.test(location.search)', 'the default range in the address');
  assert.ok(!(await text()).includes('Alert noise'), 'the viewer has no Alert noise entry');
  await choosePreset('7 days');
  await page.wait('new URLSearchParams(location.search).get("to") !== null && (new Date(new URLSearchParams(location.search).get("to")) - new Date(new URLSearchParams(location.search).get("from"))) / 86400000 === 6', 'seven days in the address');
  await choosePreset('30 days');
  await page.wait('(new Date(new URLSearchParams(location.search).get("to")) - new Date(new URLSearchParams(location.search).get("from"))) / 86400000 === 29', 'thirty days in the address');
  const range = await where();
  await open(range);
  await waitHeading('Reliability report');
  assert.equal(await where(), range, 'a reload keeps the range');
  await page.wait('!!document.querySelector("#tile-incidents") || document.body.innerText.includes("Nothing in this period")', 'the report');
  const api = (await call('GET', `/reports/reliability${range.slice(range.indexOf('?'))}`)).body;
  assert.ok(api.tiles.incidents > 0, "the seed has incidents in the last 30 days");
  {
    await page.wait('!!document.querySelector("#reliability-weeks table")', 'the chart data table');
    const chart = await page.evaluate(`Array.from(document.querySelectorAll("#reliability-weeks tbody tr")).map(r => Array.from(r.cells).map(c => c.textContent.trim()))`);
    const header = await page.evaluate(`Array.from(document.querySelectorAll("#reliability-weeks thead th")).map(c => c.textContent.trim())`);
    const total = header.findIndex((h) => /^total$/i.test(h));
    const bars = total >= 0 ? sum(chart.map((r) => Number(r[total]))) : sum(chart.map((r) => sum(r.slice(1).map(Number))));
    const rows = await page.evaluate(`Array.from(document.querySelectorAll("tbody tr")).map(r => Array.from(r.cells).map(c => c.textContent.trim())).filter(r => r.length === 4)`);
    assert.equal(bars, api.tiles.incidents, 'the chart data table adds up to the tile');
    assert.equal(sum(rows.map((r) => Number(r[1]))), api.tiles.incidents, 'the services table adds up to the chart');
  }
  await open('/reports/alerts');
  await waitHeading('No access');
  assert.deepEqual(problems(/40[13]/), []);

  // an empty range shows the empty state, not an empty chart
  await open('/reports/reliability?from=2020-01-01&to=2020-01-31');
  await see('Nothing in this period');
  assert.ok(!(await page.evaluate('!!document.querySelector("#reliability-weeks")')), 'no chart');
  // an address with the start after the end is the same period: the report is drawn, without a complaint
  await open('/reports/reliability?from=2026-12-10&to=2026-12-01');
  await page.wait('location.search === "?from=2026-12-01&to=2026-12-10" && !!document.querySelector("#reliability-report")', 'the report of the ordered period');
  assert.ok(!(await page.evaluate('document.body.innerText.includes("must be on or before")')), 'no error');
  // more than 24 months: the server's message at the picker
  await open('/reports/reliability?from=2023-01-01&to=2026-12-13');
  await see('24 months');

  // the lead: Alert noise
  await open('/sign-in');
  assert.equal((await call('DELETE', '/session')).status, 204);
  assert.equal((await call('POST', '/session', { email: 'marcus.lindqvist@brygga.example', password: 'pulse-lead-1' }, 'j19-lead')).status, 200);
  await open('/reports/alerts');
  await waitHeading('Alert noise');
  await page.wait('!!document.querySelector("#tile-firings")', 'the report');
  const query = (await where()).slice((await where()).indexOf('?'));
  const noise = (await call('GET', `/reports/alerts${query}`)).body;
  const first = noise.rules[0];
  assert.ok(first, 'a rule fired in the last 30 days');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(first.name)})`, 'the first rule');
  const firingsCell = await page.evaluate(`(() => { const row = Array.from(document.querySelectorAll("tbody tr")).find(r => r.innerText.includes(${JSON.stringify(first.name)})); return row ? Number(row.cells[1].textContent.trim()) : -1; })()`);
  assert.equal(firingsCell, first.firings);
  const csv = await page.evaluate(`fetch(document.querySelector("#report-csv").getAttribute("href")).then(r => ({ status: r.status, type: r.headers.get("content-type") }))`);
  assert.equal(csv.status, 200);
  assert.ok(csv.type.startsWith('text/csv'), csv.type);
  await mark(`Array.from(document.querySelectorAll("tbody a")).find(a => a.textContent.trim() === ${JSON.stringify(first.name)})`);
  await page.click('[data-t="1"]');
  await page.wait(`location.pathname === "/alert-rules/${first.id}"`, 'the rule page');
  // 401: the case signs the viewer out while the page behind /sign-in is still loading
  assert.deepEqual(problems(/422|401/), []);
});

test('QA 2-6: members moved but not saved are asked about, for another team and for another page', { timeout: 120000 }, async () => {
  await s.signIn('admin');
  await open('/admin/teams');
  await see('In the team');
  const inTeam = () => page.evaluate('document.querySelectorAll("#team-members-group [role=listbox]")[1].innerText');
  await page.click(await s.mark('document.querySelector("#team-members-available [role=option]")', 'a person outside the team'));
  const before = await inTeam();
  await page.click(await s.mark('Array.from(document.querySelectorAll("#team-members-group button")).find(b => !b.disabled)', 'the move button'));
  await page.wait(`document.querySelectorAll("#team-members-group [role=listbox]")[1].innerText !== ${JSON.stringify(before)}`, 'the person in the team');
  const moved = await inTeam();
  await s.press('link', 'Services');
  await see('Leave without saving?');
  await s.press('button', 'Stay');
  assert.equal(await inTeam(), moved, 'the move is still there');
  await page.click(await s.mark('Array.from(document.querySelectorAll("main button, main [role=option], main a")).find(b => b.innerText.trim().startsWith("Platform"))', 'another team'));
  await see('Leave without saving?');
  await s.press('button', 'Leave');
  await see('Members of Platform');
});

test('QA 2-3, 2-13: deactivating a person on call says which shifts are left empty, and the person can be activated again', { timeout: 120000 }, async () => {
  await s.signIn('admin');
  const user = (await call('GET', '/users?q=aisha&pageSize=10')).body.items[0];
  await open('/admin/users?search=aisha');
  await page.click(`#deactivate-user-${user.id}`);
  await see('On call for Payments primary now');
  await page.text(await s.mark('document.querySelector("[role=alertdialog] input")', 'the name'), user.name);
  await page.click(await s.mark('Array.from(document.querySelectorAll("[role=alertdialog] button")).find(b => b.textContent.trim() === "Deactivate")', 'Deactivate'));
  await see(`Deactivated ${user.name}.`);
  await page.wait(`document.activeElement?.id === 'activate-user-${user.id}'`, 'the focus on Activate in the row (pulse-g1-3)');
  const now = (await call('GET', '/oncall/now')).body.items.find((i) => i.name === 'Payments primary' || i.scheduleName === 'Payments primary');
  assert.ok(!JSON.stringify(now.current ?? now.now ?? {}).includes(user.name), JSON.stringify(now));
  // the Overview keeps the schedule in its list, and says that nobody answers there
  await open('/');
  await page.wait('/Payments primary\\s+Nobody on call/.test(document.getElementById("on-call-now")?.innerText ?? "")', 'the empty schedule under On call now');
  assert.match(await page.evaluate('document.getElementById("on-call-now").innerText'), /Platform primary\s+\S+ .* until /);
  await open('/admin/users?search=aisha');
  await page.click(`#activate-user-${user.id}`);
  await see(`Activated ${user.name}.`);
  await page.wait(`document.activeElement?.id === 'deactivate-user-${user.id}'`, 'the focus on Deactivate in the row');
  assert.equal((await call('GET', `/users/${user.id}`)).body.active, true);
});

test('QA 2-12: an administrator archives a service after a question; it leaves the list and its page says so', { timeout: 120000 }, async () => {
  await s.signIn('admin');
  const made = await call('POST', '/services', { key: 'qa-archive', name: 'QA archive', kind: 'service', tier: 3, teamKey: 'platform', description: '', runbookUrl: '', repo: '', language: '', tags: [], dependsOn: [] });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  await open('/services/qa-archive');
  await page.click('#archive-service');
  await see('Archive QA archive?');
  await page.click(await s.mark('Array.from(document.querySelectorAll("[role=alertdialog] button")).find(b => b.textContent.trim() === "Archive")', 'Archive'));
  await see('The service is archived.');
  assert.equal((await call('GET', '/services?q=qa-archive')).body.total, 0);
  await open('/services/qa-archive');
  await see('This service is archived.');
  assert.ok(!(await page.evaluate('!!document.getElementById("archive-service") || !!document.getElementById("edit-service")')));
});

test('QA: an archived service keeps its charts', { timeout: 120000 }, async () => {
  await s.signIn('admin');
  await open('/services/event-bus');
  await page.click('#archive-service');
  await see('Archive Event bus?');
  await page.click(await s.mark('Array.from(document.querySelectorAll("[role=alertdialog] button")).find(b => b.textContent.trim() === "Archive")', 'Archive'));
  await see('The service is archived.');
  await open('/services/event-bus');
  await see('The charts show what was measured until then.');
  await page.wait('(document.body.innerText.match(/Event bus: from \\d/g) ?? []).length >= 4', 'the four charts with values');
  assert.doesNotMatch(await text(), /Unknown service|was rejected/);
  assert.deepEqual(problems(), []);
});

test('QA: two people save the same person: one message shows both versions, and either can be kept', { timeout: 150000 }, async () => {
  await s.signIn('admin');
  const id = (await call('GET', '/users?q=nina&pageSize=10')).body.items[0].id;
  const other = await s.other('admin');
  const theirs = async (title) => {
    const u = (await other('GET', `/users/${id}`)).body;
    assert.equal((await other('PUT', `/users/${id}`, { name: u.name, email: u.email, role: u.role, title, timeZone: u.timeZone, teams: u.teams.map((t) => ({ teamId: t.id, isLead: t.isLead })), version: u.version })).status, 200);
  };
  for (const [button, typed, kept] of [['Use all yours', 'My title', 'My title'], ['Use all theirs', 'Another of mine', 'Their title']]) {
    await open(`/admin/users/${id}/edit`);
    await page.wait('!!document.getElementById("user-save")', 'the form');
    await theirs('Their title');
    await fillField('Job title', typed);
    await page.click('#user-save');
    await page.wait('!!document.getElementById("user-conflict")', 'the two versions');
    const words = await text();
    assert.equal(words.split('Someone else saved this person first').length, 2, 'said once');
    assert.ok(words.includes(typed) && words.includes('Their title'), words);
    await s.press('button', button);
    await s.press('button', 'Apply resolved values');
    await page.wait('!document.getElementById("user-conflict")', 'the conflict to be over');
    await page.wait(`fetch('/api/users/${id}').then(r => r.json()).then(u => u.title === ${JSON.stringify(kept)})`, `the title ${kept}`);
  }
});

test('QA 2-14: giving up the own administrator role is asked about, and leads to a page the person may open', { timeout: 120000 }, async () => {
  await s.signIn('admin');
  const marcus = (await call('GET', '/users?q=marcus&pageSize=10')).body.items[0];
  const theirs = (await call('GET', `/users/${marcus.id}`)).body;
  assert.equal((await call('PUT', `/users/${marcus.id}`, { name: theirs.name, email: theirs.email, role: 'admin', title: theirs.title, timeZone: theirs.timeZone, teams: theirs.teams.map((t) => ({ teamId: t.id, isLead: t.isLead })), version: theirs.version })).status, 200);
  const me = (await call('GET', '/session')).body.user;
  await open(`/admin/users/${me.id}/edit`);
  await page.wait('!!document.getElementById("user-save")', 'the form');
  await choose('Role', 'Viewer');
  await page.click('#user-save');
  await see('Give up your own administrator role?');
  assert.equal((await call('GET', `/users/${me.id}`)).body.role, 'admin', 'nothing is saved before the answer');
  await s.press('button', 'Give up the role');
  await page.wait('location.pathname === "/"', 'the overview');
  await waitHeading('Overview');
  assert.ok(!(await text()).includes('No access'));
  assert.ok(!(await text()).includes('Audit log'), 'the administration is gone from the menu');
});
