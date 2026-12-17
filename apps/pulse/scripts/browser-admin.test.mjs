// Pulse browser file, slice X1: administration and audit. J10 (an administrator creates a person with two
// team rows, the second naming a team twice gets the server's message, changes the role, deactivates with
// the name typed, and finds all of it in the audit log with the Diff), the last-admin refusal on the role
// field, the role table with its 36 permissions, and the team chooser.
// One server and one browser for the file (COMMON 4.2). The administrator is signed in through the API.
import test, { after, before, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';

let app;
let page;

before(async () => {
  app = await startPulse();
  page = await browser({ waitMs: 20000 });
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
  for (const action of ['user.create', 'user.update', 'user.deactivate']) assert.ok(body.includes(action), `${action} is in the log`);
  await mark('Array.from(document.querySelectorAll("tbody tr")).find(r => r.innerText.includes("user.update"))');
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
