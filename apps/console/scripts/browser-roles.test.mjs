// Browser cases for the roles of Console (COMMON 4.3), slice S7: J2 roles bite (a cell toggled with
// the keys, the impact dialog, the save, and what the member's session says afterwards), a refused
// save that keeps the unsaved marks, roleInUse on the role page, C8 as Emma and as Sindre, and the
// Support lead custom role on the invitation pages. One server and one browser for the file.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';
import { driver } from './drive.mjs';

const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };
const OLA = { email: 'ola@nordlys.example', password: 'console-integrations-1' };
const EMMA = { email: 'emma@nordlys.example', password: 'console-member-1' };
const SINDRE = { email: 'sindre@fjordbase.example', password: 'console-viewer-1' };

let app;
let page;
let cookie;
let tenantId;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  // CONSOLE_SLOW=1 plays a slow machine (GitHub's Linux runners): the page's CPU six times slower and
  // every answer 300 ms late. The cases wait for what the page shows, so they must pass this way too.
  if (process.env.CONSOLE_SLOW) {
    await page.send('Emulation.setCPUThrottlingRate', { rate: 6 });
    await page.send('Network.enable');
    await page.send('Network.emulateNetworkConditions', { offline: false, latency: 300, downloadThroughput: -1, uploadThroughput: -1 });
  }
  cookie = await sessionCookie(app.url, KARI);
  tenantId = (await api(app.url, cookie, 'GET', '/api/session')).body.tenantId;
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.wait(`!window.__old && document.readyState === 'complete'`, `the page at ${path} to load`);
}

async function press(text) {
  const target = `Array.from(document.querySelectorAll('button,a,[role=radio],[role=menuitem],label')).find(e => e.getBoundingClientRect().width > 0 && !e.disabled && e.textContent.includes(${JSON.stringify(text)}))`;
  await page.wait(`!!${target}`, `button with ${text}`);
  const position = await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

async function signedInAs(who, name) {
  await page.send('Network.clearBrowserCookies');
  await open('/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, who);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(name)}) && !document.querySelector('#sign-in')`, 'the shell with the name');
}

async function matrixPage() {
  await open(`/tenants/${tenantId}/roles`);
  await page.wait(`!!document.querySelector('[role=grid]') && !document.querySelector('[aria-busy="true"]')`, 'the matrix');
  await frames(page);
}

const cellId = (permission, column) => `role-matrix/p${permission}/r${column}`;
const cellLabel = (id) => `document.getElementById(${JSON.stringify(id)}).getAttribute('aria-label')`;

async function toggleWithKeys(id) {
  await page.evaluate(`document.getElementById(${JSON.stringify(id)}).focus()`);
  await page.key('Enter');
  await frames(page);
}

// Save is off with aria-disabled when there is nothing to save, so that it keeps the focus.
const saveOff = `(e => e.disabled || e.getAttribute('aria-disabled') === 'true')(document.getElementById('roles-save'))`;
const focused = () => page.evaluate('document.activeElement.id');
const go = driver(() => ({ page, app }));

// The Integrations role is the sixth column (five system roles come first).
const INTEGRATIONS = 6;

test('J2 roles bite: a cell by keys, the impact dialog, the save, and Ola loses the permission', { timeout: 240000 }, async () => {
  await signedInAs(KARI, 'Kari Nordmann');
  await matrixPage();
  assert.deepEqual(await checkPage(page), [], 'the matrix page passes the page checks');
  const id = cellId('apikey.create', INTEGRATIONS);
  assert.match(await page.evaluate(cellLabel(id)), /granted, inherited from Developer/);
  assert.match(await page.evaluate(cellLabel(cellId('apikey.create', 1))), /locked/, 'a system role column is locked');
  const olaCookie = await sessionCookie(app.url, OLA);
  assert.ok((await api(app.url, olaCookie, 'GET', '/api/session')).body.permissions.includes('apikey.create'));
  await toggleWithKeys(id);
  assert.match(await page.evaluate(cellLabel(id)), /denied.*unsaved change/);
  assert.equal(await page.evaluate(saveOff), false);
  // The dialog's member count is the impact API's.
  const roles = (await api(app.url, cookie, 'GET', `/api/tenants/${tenantId}/roles/matrix`)).body.roles;
  const role = roles.find((r) => r.name === 'Integrations');
  const impact = await api(app.url, cookie, 'POST', `/api/tenants/${tenantId}/roles/matrix/impact`, { changes: [{ roleId: role.id, permission: 'apikey.create', access: 'denied', version: role.version }] });
  assert.equal(impact.status, 200, impact.text);
  const expected = impact.body.items[0].membersAffected;
  assert.ok(expected >= 1, 'Ola holds the role');
  await page.evaluate(`document.getElementById('roles-save').focus()`);
  await page.key('Enter');
  await see(page, `${expected} ${expected === 1 ? "member" : "members"} affected`);
  await see(page, 'Integrations: Create API keys denied');
  await press('Save the changes');
  await page.wait(`!document.querySelector('[role=alertdialog],[role=dialog]') && ${saveOff}`, 'the dialog to close and the marks to go');
  await page.wait(`document.activeElement.id === 'roles-save'`, 'the focus still on Save (console-g1-2)');
  assert.doesNotMatch(await page.evaluate(cellLabel(id)), /unsaved/);
  assert.ok(!(await api(app.url, olaCookie, 'GET', '/api/session')).body.permissions.includes('apikey.create'), 'Ola lost the permission at his next request');
  // The button is gone for Ola on the keys page, and a direct POST is refused.
  assert.equal((await api(app.url, olaCookie, 'POST', `/api/tenants/${tenantId}/api-keys`, { name: 'x', env: 'live', scopes: ['documents.read'] })).status, 403);
  await signedInAs(OLA, 'Ola Hansen');
  await open(`/tenants/${tenantId}/api-keys`);
  await page.wait(`!!document.getElementById('api-keys-check') && !document.querySelector('[aria-busy="true"]')`, 'the keys page for Ola');
  assert.equal(await page.evaluate(`!!document.getElementById('api-keys-new')`), false, 'Ola has no New key button');
  await signedInAs(KARI, 'Kari Nordmann');
  await matrixPage();
  // Back to inheriting with Delete on the cell, saved with the button.
  await page.evaluate(`document.getElementById(${JSON.stringify(id)}).focus()`);
  await page.key('Backspace');
  await frames(page);
  assert.match(await page.evaluate(cellLabel(id)), /unsaved change/);
  await press('Discard');
  assert.equal(await focused(), 'roles-discard', 'the focus stays on Discard');
  assert.doesNotMatch(await page.evaluate(cellLabel(id)), /unsaved/);
  assert.deepEqual(problems(page, /401|403|404|Failed to load resource/), []);
});

test('a refused save keeps the unsaved marks and the server message is in the alert', { timeout: 240000 }, async () => {
  await signedInAs(KARI, 'Kari Nordmann');
  await matrixPage();
  const id = cellId('webhook.manage', INTEGRATIONS);
  await toggleWithKeys(id);
  // Someone else saves another cell of the same role, so the page's version is old.
  const roles = (await api(app.url, cookie, 'GET', `/api/tenants/${tenantId}/roles/matrix`)).body.roles;
  const role = roles.find((r) => r.name === 'Integrations');
  const other = await api(app.url, cookie, 'PUT', `/api/tenants/${tenantId}/roles/matrix`, { changes: [{ roleId: role.id, permission: 'usage.export', access: 'granted', version: role.version }] });
  assert.equal(other.status, 200, other.text);
  await press('Save');
  await press('Save the changes');
  await see(page, 'Someone else changed these roles');
  assert.match(await page.evaluate(cellLabel(id)), /unsaved change/, 'the mark is still there');
  assert.equal(await page.evaluate(saveOff), false);
  // console-g1-3, console-g1-2: the text asks for no reload, the next save goes through and the focus stays
  assert.doesNotMatch(await page.evaluate(`document.getElementById('roles-alert').innerText`), /reload/i);
  await press('Save');
  await press('Save the changes');
  await see(page, 'The permissions were saved.');
  await go.noDialog();
  await page.wait(`document.activeElement.id === 'roles-save'`, 'the focus still on Save');
  assert.doesNotMatch(await page.evaluate(cellLabel(id)), /unsaved/);
});

test('console-g2-1: the same change saved by someone else first empties the draft, and so does a deleted role', { timeout: 240000 }, async () => {
  await signedInAs(KARI, 'Kari Nordmann');
  const matrix = async () => (await api(app.url, cookie, 'GET', `/api/tenants/${tenantId}/roles/matrix`)).body.roles;
  const off = (id) => page.evaluate(`document.getElementById('${id}').getAttribute('aria-disabled')`);
  await matrixPage();
  const id = cellId('apikey.revoke', INTEGRATIONS);
  await toggleWithKeys(id);
  assert.match(await page.evaluate(cellLabel(id)), /denied.*unsaved change/);
  const role = (await matrix()).find((r) => r.name === 'Integrations');
  assert.equal((await api(app.url, cookie, 'PUT', `/api/tenants/${tenantId}/roles/matrix`, { changes: [{ roleId: role.id, permission: 'apikey.revoke', access: 'denied', version: role.version }] })).status, 200);
  await press('Save');
  await press('Save the changes');
  await see(page, 'Someone else has already saved the same changes.');
  await go.noDialog();
  assert.deepEqual([await off('roles-save'), await off('roles-discard')], ['true', 'true'], 'nothing is left to save');
  await page.wait(`document.activeElement.id === 'roles-save'`, 'the focus still on Save');
  assert.match(await page.evaluate(cellLabel(id)), /denied/);
  // a role that is deleted meanwhile takes its changes with it
  const made = await api(app.url, cookie, 'POST', `/api/tenants/${tenantId}/roles`, { name: 'Short lived', description: '', baseRoleId: (await matrix()).find((r) => r.name === 'Admin').id });
  assert.equal(made.status, 201, made.text);
  await matrixPage();
  await toggleWithKeys(cellId('apikey.revoke', made.body.role.id));
  assert.notEqual(await off('roles-save'), 'true');
  assert.equal((await api(app.url, cookie, 'DELETE', `/api/tenants/${tenantId}/roles/${made.body.role.id}`)).status, 200);
  await press('Save');
  await see(page, 'Someone else has deleted a role you changed.');
  assert.deepEqual([await off('roles-save'), await off('roles-discard')], ['true', 'true']);
  // and the page may be left without a question
  await go.press('Members');
  await page.wait(`location.pathname.endsWith('/members')`, 'the members page');
  await go.noDialog();
});

test('console-g1-2, console-g1-3: the focus stays on Role when a role is saved or refused, and on Save of a role', { timeout: 240000 }, async () => {
  await signedInAs(KARI, 'Kari Nordmann');
  const people = (await api(app.url, cookie, 'GET', `/api/tenants/${tenantId}/members?q=ola`)).body.items;
  const path = `/api/tenants/${tenantId}/members/${people.find((m) => m.email === OLA.email).id}`;
  const read = async () => (await api(app.url, cookie, 'GET', path)).body;
  const write = async (roleId) => { const d = await read(); assert.equal((await api(app.url, cookie, 'PUT', path, { version: d.version, name: d.member.name, roleId })).status, 200); };
  const first = await read();
  const role = (name) => first.roles.find((r) => r.name === name).id;
  await go.open(path.replace('/api', ''));
  const choose = async (name) => {
    await go.id('member-role');
    await go.clickOn(`Array.from(document.querySelectorAll('[role=option]')).find(e => e.textContent.trim() === ${JSON.stringify(name)})`, `the role ${name}`);
  };
  await choose('Developer');
  await see(page, 'is now Developer');
  assert.equal(await focused(), 'member-role');
  assert.equal((await read()).member.roleId, role('Developer'));
  await write(role('Billing'));
  await choose('Member');
  await see(page, 'Someone else changed this member.');
  await page.wait(`document.getElementById('member-role').innerText.includes('Billing')`, 'the role the other person gave');
  assert.equal(await focused(), 'member-role');
  assert.ok(!(await page.evaluate('document.body.innerText')).includes('Reload'));
  await choose('Member');
  await see(page, 'is now Member');
  assert.equal((await read()).member.roleId, role('Member'));
  await write(first.member.roleId);
  // the page of one role has the same kind of Save
  await go.open(`/tenants/${tenantId}/roles/${role('Integrations')}`);
  await page.text('#role-description', 'Keeps the integrations running');
  await go.id('role-save');
  await see(page, 'The permissions were saved.');
  assert.equal(await focused(), 'role-save');
});

test('a role in use cannot be deleted: the dialog says how many; a new role can', { timeout: 240000 }, async () => {
  await signedInAs(KARI, 'Kari Nordmann');
  await matrixPage();
  await press('New role');
  await page.wait(`!!document.getElementById('new-role-name')`, 'the new role dialog');
  await page.evaluate(`(() => { const e = document.getElementById('new-role-name'); e.focus(); })()`);
  await page.send('Input.insertText', { text: 'Night crew' });
  await press('Create role');
  await see(page, 'The role Night crew was created.');
  const roles = (await api(app.url, cookie, 'GET', `/api/tenants/${tenantId}/roles`)).body.items;
  const integrations = roles.find((r) => r.name === 'Integrations');
  assert.ok(roles.some((r) => r.name === 'Night crew'));
  await open(`/tenants/${tenantId}/roles/${integrations.id}`);
  await page.wait(`!!document.getElementById('role-delete')`, 'the delete button');
  assert.deepEqual(await checkPage(page), [], 'the role page passes the page checks');
  await press('Delete role');
  await see(page, 'Delete the role Integrations?');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=alertdialog] button, [role=dialog] button')).find(e => e.textContent.trim() === 'Delete role').click()`);
  await frames(page);
  await see(page, 'This role is still used by');
  await press('Cancel');
  // Add members through the drawer, then they show in the list.
  const night = roles.find((r) => r.name === 'Night crew');
  await open(`/tenants/${tenantId}/roles/${night.id}`);
  await page.wait(`!!document.getElementById('role-add-members-open')`, 'the add members button');
  // the cards above grow when they are read: a press on the way would land beside the button
  await page.wait(`!document.querySelector('main [aria-busy="true"]')`, 'loading to end');
  await frames(page);
  await press('Add members');
  await page.wait(`!!document.getElementById('role-add-members')`, 'the picker');
  const at = await page.evaluate(`(() => { const r = document.getElementById('role-add-members').getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...at, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...at, button: 'left', clickCount: 1 });
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(e => e.textContent.includes('Emma Dahl'))`, 'Emma in the list');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).find(e => e.textContent.includes('Emma Dahl')).click()`);
  await frames(page);
  // One click on the save button once Emma is chosen. A pointer press while the option list is open
  // only closes the list, and a retry decided by reading the page at once raced the save under load
  // (the drawer had closed by the second press, which then waited its 40 s for a button that was gone).
  // A plain click event does not pass through the list's outside-press handling, so it saves once.
  await page.wait(`(() => { const b = document.getElementById('role-add-save'); return !!b && !b.disabled && b.getAttribute('aria-busy') !== 'true'; })()`, 'the Give the role button enabled');
  await page.evaluate(`document.getElementById('role-add-save').click()`);
  await frames(page);
  await see(page, '1 member got the role.');
  await page.wait(`document.getElementById('role-members-list') || document.body.innerText.includes('emma@nordlys.example')`, 'Emma in the list of members');
  const emma = (await api(app.url, cookie, 'GET', `/api/tenants/${tenantId}/members?q=emma`)).body.items[0];
  assert.equal(emma.roleName, 'Night crew');
});

test('C8 roles as Emma and as Sindre: read-only matrix, no write controls, No access, 403 from the API', { timeout: 240000 }, async () => {
  // Emma holds Night crew (based on Member) from the test before: still read-only.
  const emmaCookie = await sessionCookie(app.url, EMMA);
  await signedInAs(EMMA, 'Emma Dahl');
  await matrixPage();
  assert.equal(await page.evaluate(`!!document.getElementById('roles-new')`), false, 'no New role button');
  assert.equal(await page.evaluate(`document.getElementById('roles-save') === null`), true, 'no Save');
  assert.equal(await page.evaluate(`document.getElementById(${JSON.stringify(cellId('apikey.create', INTEGRATIONS))}).getAttribute('aria-keyshortcuts')`), null, 'cells are read-only');
  await see(page, 'You can see the permissions but not change them.');
  await open(`/tenants/${tenantId}/edit`);
  await see(page, 'No access');
  const direct = await api(app.url, emmaCookie, 'PUT', `/api/tenants/${tenantId}/roles/matrix`, { changes: [] });
  assert.equal(direct.status, 403);
  // Sindre is staff, read-only: the same page without write controls.
  await signedInAs(SINDRE, 'Sindre Aas');
  await matrixPage();
  assert.equal(await page.evaluate(`!!document.getElementById('roles-new')`), false);
  assert.equal(await page.evaluate(`document.getElementById('roles-save') === null`), true);
});

test('the Support lead custom role sees Invite members and Resend on the invitation pages', { timeout: 240000 }, async () => {
  const roles = (await api(app.url, cookie, 'GET', `/api/tenants/${tenantId}/roles`)).body.items;
  const lead = roles.find((r) => r.name === 'Support lead');
  const emmaRow = (await api(app.url, cookie, 'GET', `/api/tenants/${tenantId}/members?q=emma`)).body.items[0];
  const detail = (await api(app.url, cookie, 'GET', `/api/tenants/${tenantId}/members/${emmaRow.id}`)).body;
  const put = await api(app.url, cookie, 'PUT', `/api/tenants/${tenantId}/members/${emmaRow.id}`, { version: detail.version, name: 'Emma Dahl', roleId: lead.id });
  assert.equal(put.status, 200, put.text);
  await api(app.url, cookie, 'POST', `/api/tenants/${tenantId}/invitations`, { invitations: [{ email: 'lead.test@nordlys.example', roleId: 5 }] });
  await signedInAs(EMMA, 'Emma Dahl');
  await open(`/tenants/${tenantId}/invitations?q=lead.test`);
  await page.wait(`!!document.getElementById('invitations-new')`, 'the Invite button for Support lead');
  await see(page, 'lead.test@nordlys.example');
  await page.evaluate(`document.querySelector('table tbody tr button[aria-haspopup]').click()`);
  await frames(page);
  await see(page, 'Resend');
  const items = await page.evaluate(`Array.from(document.querySelectorAll('[role=menuitem]')).map(e => e.textContent.trim())`);
  assert.ok(items.some((t) => t.startsWith('Resend')) && !items.some((t) => t.startsWith('Revoke')), `Support lead holds resend and not revoke: ${items}`);
  await open(`/tenants/${tenantId}/invitations/new`);
  await see(page, 'Invite members');
  assert.equal(await page.evaluate(`!document.body.innerText.includes('No access')`), true);
});

test('Manage roles cannot be taken from the own role: the cell keeps its access and says why', { timeout: 240000 }, async () => {
  const all = (await api(app.url, cookie, 'GET', `/api/tenants/${tenantId}/roles`)).body.items;
  const made = await api(app.url, cookie, 'POST', `/api/tenants/${tenantId}/roles`, { name: 'Role keeper', description: '', baseRoleId: all.find((r) => r.name === 'Admin').id });
  assert.equal(made.status, 201, made.text);
  const roles = (await api(app.url, cookie, 'GET', `/api/tenants/${tenantId}/roles/matrix`)).body.roles;
  const keeper = roles.find((r) => r.name === 'Role keeper');
  const grant = await api(app.url, cookie, 'PUT', `/api/tenants/${tenantId}/roles/matrix`, { changes: [{ roleId: keeper.id, permission: 'role.manage', access: 'granted', version: keeper.version }] });
  assert.equal(grant.status, 200, grant.text);
  const emmaRow = (await api(app.url, cookie, 'GET', `/api/tenants/${tenantId}/members?q=emma`)).body.items[0];
  const detail = (await api(app.url, cookie, 'GET', `/api/tenants/${tenantId}/members/${emmaRow.id}`)).body;
  const put = await api(app.url, cookie, 'PUT', `/api/tenants/${tenantId}/members/${emmaRow.id}`, { version: detail.version, name: 'Emma Dahl', roleId: keeper.id });
  assert.equal(put.status, 200, put.text);
  await signedInAs(EMMA, 'Emma Dahl');
  await matrixPage();
  const id = cellId('role.manage', keeper.id);
  assert.match(await page.evaluate(cellLabel(id)), /granted/);
  await toggleWithKeys(id);
  assert.match(await page.evaluate(cellLabel(id)), /granted.*change refused/);
  await see(page, 'You cannot remove Manage roles from your own role');
  assert.equal(await page.evaluate(saveOff), true, 'nothing to save');
  assert.equal(await page.evaluate(`document.activeElement.id`), id, 'focus stays on the cell');
});
