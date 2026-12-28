// S22 administration: C8 (auditor and sales: no administration entries, forbidden addresses say No
// access, the API answers 403), the roles matrix and the permission that leaves a role, the users
// page, the profile, and the audit drawer with the field diff of a customer edit.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, fill, frames, problems, see, sessionCookie, shoot, signIn, startApp } from './server.mjs';

const INGRID = { email: 'ingrid.admin@ledger.example', password: 'ledger-admin-1' };
const VERA = { email: 'vera.auditor@ledger.example', password: 'ledger-auditor-1' };
const SARA = { email: 'sara.sales@ledger.example', password: 'ledger-sales-1' };
const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };

let app;
let page;

before(async () => {
  app = await startApp({ name: 'ledger' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function settled() {
  await page.wait(`!document.querySelector('[aria-busy="true"]') && !document.body.innerText.includes('Loading')`, 'loading to end');
  await frames(page);
}

async function signInAs(user, landing = 'Dashboard') {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, user, landing);
  await settled();
}

async function open(path, heading) {
  await page.navigate(app.url + path);
  await page.wait(`document.querySelector('h1')?.textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
  await settled();
}

test('C8 the auditor has no administration entry and no access to it, sales has no journal', { timeout: 120000 }, async () => {
  await signInAs(VERA);
  const nav = await page.evaluate(`[...document.querySelectorAll('nav a')].map(a => a.textContent.trim())`);
  assert.ok(!nav.includes('Users') && !nav.includes('Roles'), `administration entries for the auditor: ${nav}`);
  assert.ok(nav.includes('Audit log'), 'the auditor reads the audit log');
  await open('/admin/users', 'No access');
  assert.deepEqual(await checkPage(page), [], 'the No access page is clean');
  const vera = await sessionCookie(app.url, VERA);
  assert.equal((await api(app.url, vera, 'GET', '/api/users')).status, 403);
  assert.equal((await api(app.url, vera, 'PUT', '/api/roles', { permissions: [] })).status, 403);
  await signInAs(SARA);
  await open('/journal', 'No access');
  const sara = await sessionCookie(app.url, SARA);
  assert.equal((await api(app.url, sara, 'GET', '/api/audit')).status, 403);
});

test('the matrix draws, a permission taken from a role hides the button after reload and the API says 403, then it is restored', { timeout: 240000 }, async () => {
  const admin = await sessionCookie(app.url, INGRID);
  const anna = await sessionCookie(app.url, ANNA);
  await signInAs(INGRID);
  await open('/admin/roles', 'Roles');
  await page.wait(`document.body.innerText.includes('invoice.issue')`, 'the matrix rows');
  assert.deepEqual(await checkPage(page), [], 'the roles page is clean');

  const drafts = (await api(app.url, anna, 'GET', '/api/invoices?status=draft&pageSize=5')).body.items;
  assert.ok(drafts.length > 0, 'there is a draft');
  const path = `/invoices/${drafts[0].id}`;
  await signInAs(ANNA);
  await page.navigate(app.url + path);
  await page.wait(`!!document.getElementById('invoice-issue')`, 'Anna sees Issue');

  const matrix = (await api(app.url, admin, 'GET', '/api/roles')).body;
  const without = matrix.permissions.map(p => ({ permission: p.permission, roles: p.permission === 'invoice.issue' ? p.roles.filter(r => r !== 'accountant') : p.roles }));
  assert.equal((await api(app.url, admin, 'PUT', '/api/roles', { permissions: without, version: matrix.version })).status, 200);
  const saved = (await api(app.url, admin, 'GET', '/api/roles')).body.version;
  try {
    await page.navigate(app.url + path);
    await page.wait(`document.querySelector('h1') && !document.body.innerText.includes('Loading')`, 'the invoice');
    await frames(page);
    assert.equal(await page.evaluate(`!!document.getElementById('invoice-issue')`), false, 'Issue is gone after reload');
    assert.equal((await api(app.url, anna, 'POST', `/api/invoices/${drafts[0].id}/issue`, {})).status, 403);
  } finally {
    assert.equal((await api(app.url, admin, 'PUT', '/api/roles', { permissions: matrix.permissions, version: saved })).status, 200);
  }
  await page.navigate(app.url + path);
  await page.wait(`!!document.getElementById('invoice-issue')`, 'Issue is back');
});

test('the users page lists the demo users, the own account cannot be deactivated, a user is created and appears', { timeout: 240000 }, async () => {
  await signInAs(INGRID);
  await open('/admin/users', 'Users');
  await see(page, 'Vera Lund');
  assert.deepEqual(await checkPage(page), [], 'the users page is clean');
  await click(page, 'button', 'New user');
  await fill(page, 'Name', 'Nina Test');
  await fill(page, 'Email', 'nina.test@ledger.example');
  await page.evaluate(`document.querySelector('#user-modal input[type=password], [role=dialog] input[type=password]').focus()`);
  await page.send('Input.insertText', { text: 'long-enough-1' });
  await click(page, 'button', 'Save');
  await page.wait(`document.body.innerText.includes('Nina Test')`, 'the new user in the table');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('ledger-f1-2: a user someone else changed meanwhile is settled in the dialog, and the role they took stays taken', { timeout: 240000 }, async () => {
  const admin = await sessionCookie(app.url, INGRID);
  const ola = async () => (await api(app.url, admin, 'GET', '/api/users')).body.items.find(u => u.email === 'ola.accountant@ledger.example');
  await signInAs(INGRID);
  await open('/admin/users', 'Users');
  await click(page, 'button', 'Actions for Ola');
  await click(page, 'menuitem', 'Edit');
  await page.wait(`document.getElementById('user-name')?.value === 'Ola Nilsen'`, 'the dialog');
  const before = await ola();
  const theirs = await api(app.url, admin, 'PUT', `/api/users/${before.id}`, { name: before.name, email: before.email, role: 'sales', version: before.version });
  assert.equal(theirs.status, 200, theirs.text);
  await fill(page, 'Name', 'Ola Ny');
  await page.click('#user-save');
  await see(page, 'Someone else changed this user first');
  assert.equal((await ola()).name, 'Ola Nilsen', 'nothing is saved yet');
  const panel = await page.evaluate(`document.getElementById('user-conflict').innerText`);
  assert.ok(panel.includes('Role') && panel.includes('Sales') && panel.includes('Accountant'), panel);
  assert.deepEqual(await checkPage(page), [], 'the dialog is clean');
  await shoot(page, 'user-conflict');
  await click(page, 'button', 'Apply resolved values');
  await page.wait(`!document.getElementById('user-conflict') && document.activeElement?.id === 'user-name'`, 'the panel is gone, the focus is in the dialog');
  await page.click('#user-save');
  await page.wait(`!document.querySelector('[role=dialog]')`, 'saved');
  const after = await ola();
  assert.deepEqual([after.name, after.role], ['Ola Ny', 'sales']);
  assert.deepEqual(problems(page, /401|409/), [], 'the refused save is the only one');
  page.errors.length = 0; // it was meant, and the cases after this one refuse nothing
});

test('the profile changes the name and the password', { timeout: 240000 }, async () => {
  await signInAs(SARA);
  await open('/settings/profile', 'Profile');
  await page.wait(`document.getElementById('profile-name')?.value === 'Sara Dahl'`, 'the name is loaded');
  await fill(page, 'Name', 'Sara Dahl-Berg');
  await click(page, 'button', 'Save');
  await page.wait(`!!document.getElementById('profile-name-saved')`, 'name saved');
  await page.wait(`document.querySelector('header')?.innerText.includes('Sara Dahl-Berg') || document.querySelector('[aria-haspopup]') && document.body.innerText.includes('Sara Dahl-Berg')`, 'the new name in the header without a reload (ledger-2-9)');
  await shoot(page, 'profile-renamed');
  const cookie = await sessionCookie(app.url, SARA);
  assert.equal((await api(app.url, cookie, 'GET', '/api/session')).body.user.name, 'Sara Dahl-Berg');
});

test('the audit drawer shows the fields of a customer edit', { timeout: 240000 }, async () => {
  const admin = await sessionCookie(app.url, INGRID);
  const first = (await api(app.url, admin, 'GET', '/api/customers?pageSize=1')).body.items[0];
  const cur = (await api(app.url, admin, 'GET', `/api/customers/${first.id}`)).body;
  const body = {};
  for (const k of ['name', 'email', 'country', 'currency', 'vatNo', 'paymentDays', 'version', 'orgNo', 'address', 'postalCode', 'city', 'contactName', 'phone', 'language', 'creditLimit', 'notes']) body[k] = cur[k];
  body.name = 'Renamed For Audit AS';
  assert.equal((await api(app.url, admin, 'PUT', `/api/customers/${first.id}`, body)).status, 200);
  await signInAs(VERA);
  await open('/audit', 'Audit log');
  await see(page, 'customer.update');
  const at = await page.evaluate(`(() => { const c = [...document.querySelectorAll('td,[role=gridcell],[role=cell]')].find(e => e.textContent.trim() === 'customer.update');
    c.scrollIntoView({ block: 'center' }); const r = c.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...at, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...at, button: 'left', clickCount: 1 });
  // the table row's summary already carries the new name, so wait for the drawer itself: it is the only place with the old name
  const old = cur.name.replace(/'/g, "\\'");
  await page.wait(`document.body.innerText.includes('${old}')`, 'the drawer shows the old name');
  assert.ok(await page.evaluate(`document.body.innerText.includes('Renamed For Audit AS')`), 'and the new one');
  assert.ok(await page.evaluate(`!!document.getElementById('audit-export')`), 'the CSV button is there');
});

test('the audit log is filtered by a kind of object, and cleared again', { timeout: 120000 }, async () => {
  await signInAs(VERA);
  await open('/audit', 'Audit log');
  const objects = () => page.evaluate(`[...document.querySelectorAll('table tbody tr')].map(r => r.querySelectorAll('td')[3]?.textContent.trim()).filter(Boolean)`);
  await page.wait(`document.querySelectorAll('table tbody tr').length > 3`, 'the rows');
  assert.ok(new Set((await objects()).map(o => o.replace(/ #\d+$/, ''))).size > 1, 'more than one kind to begin with');
  await press(`document.getElementById('audit-entity')`);
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.trim() === 'Bill')`, 'the kinds');
  await press(`[...document.querySelectorAll('[role=option]')].find(o => o.textContent.trim() === 'Bill')`);
  await page.wait(`(() => { const c = [...document.querySelectorAll('table tbody tr')].map(r => r.querySelectorAll('td')[3]?.textContent.trim()).filter(Boolean); return c.length > 0 && c.every(o => /^Bill #\\d+$/.test(o)); })()`, 'only bills');
  assert.match(await page.evaluate(`document.getElementById('audit-export').getAttribute('href')`), /entity=bill/);
  // The dates go with it: the last day of the test's clock has a sign-in and the seed, no more than that.
  await press(`document.getElementById('audit-range-from')`);
  await page.send('Input.insertText', { text: '2026-12-14' });
  for (const type of ['keyDown', 'keyUp']) await page.send('Input.dispatchKeyEvent', { type, key: 'Tab', code: 'Tab', windowsVirtualKeyCode: 9 });
  await page.wait(`/from=2026-12-14/.test(document.getElementById('audit-export').getAttribute('href'))`, 'the first date in the filter');
  await page.wait(`![...document.querySelectorAll('table tbody tr')].some(r => /^Bill #/.test(r.querySelectorAll('td')[3]?.textContent.trim() ?? ''))`, 'no bill after the last day');
  await page.evaluate(`document.getElementById('audit-entity').focus()`);
  for (const type of ['keyDown', 'keyUp']) await page.send('Input.dispatchKeyEvent', { type, key: 'Delete', code: 'Delete', windowsVirtualKeyCode: 46 });
  await page.wait(`!/entity=/.test(document.getElementById('audit-export').getAttribute('href'))`, 'the kind cleared');
  assert.deepEqual(problems(page, /401|403/), []);
});

// A real press in the middle of the element an expression finds.
async function press(expression) {
  const at = await page.evaluate(`(() => { const e = ${expression}; e.scrollIntoView({ block: 'nearest' }); const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  for (const type of ['mousePressed', 'mouseReleased']) await page.send('Input.dispatchMouseEvent', { type, ...at, button: 'left', clickCount: 1 });
}

test('ledger-2-2, 2-3: the refusal of the own role is said in the dialog, and the last sign-in is a time', { timeout: 120000 }, async () => {
  await signInAs(INGRID);
  await open('/admin/users', 'Users');
  await see(page, 'Ingrid Solheim');
  const row = `[...document.querySelectorAll('tr')].find(r => r.innerText.includes('Ingrid Solheim'))`;
  assert.match(await page.evaluate(`${row}.innerText`), /2026/, 'the last sign-in');
  await press(`${row}.querySelector('button')`);
  await page.wait(`[...document.querySelectorAll('[role=menuitem]')].some(m => m.textContent.trim() === 'Edit')`, 'the menu');
  await press(`[...document.querySelectorAll('[role=menuitem]')].find(m => m.textContent.trim() === 'Edit')`);
  await page.wait(`!!document.querySelector('[role=dialog]')`, 'the dialog');
  await frames(page);
  await press(`[...document.querySelectorAll('dialog label, [role=dialog] label')].find(l => l.textContent.trim() === 'Accountant')`);
  await click(page, 'button', 'Save');
  await page.wait(`!!document.getElementById('user-failure')`, 'the refusal in the dialog');
  await see(page, 'You cannot take user management from your own account.');
  await shoot(page, 'user-own-role');
});

test('ledger-2-4: unsaved roles are asked about before the page is left', { timeout: 120000 }, async () => {
  await signInAs(INGRID);
  await open('/admin/roles', 'Roles');
  await page.wait(`document.querySelectorAll('main input[type=checkbox]:not([disabled])').length > 3`, 'the matrix');
  await press(`document.querySelectorAll('main input[type=checkbox]:not([disabled])')[2]`);
  await page.wait(`/\\d+ unsaved change/.test(document.body.innerText)`, 'the change is unsaved');
  await click(page, 'link', 'Audit log');
  await see(page, 'Leave without saving?');
  await shoot(page, 'roles-leave');
  assert.equal(await page.evaluate('location.pathname'), '/admin/roles');
});

test('ledger-r-1: a save made from an old matrix is refused, their change comes in, and a second save keeps both', { timeout: 180000 }, async () => {
  const henrik = await sessionCookie(app.url, { email: 'henrik.admin@ledger.example', password: 'ledger-admin-2' });
  const roles = async () => (await api(app.url, henrik, 'GET', '/api/roles')).body;
  const holds = (matrix, permission) => matrix.permissions.find(p => p.permission === permission).roles;
  const before = await roles();
  assert.ok(!holds(before, 'bank.read').includes('sales'));
  await signInAs(INGRID);
  await open('/admin/roles', 'Roles');
  const boxes = `[...[...document.querySelectorAll('main tr')].find(r => /account\\.manage/.test(r.innerText)).querySelectorAll('input[type=checkbox]')]`;
  await page.wait(`document.querySelectorAll('main input[type=checkbox]:not([disabled])').length > 3`, 'the matrix');

  const given = before.permissions.map(p => ({ permission: p.permission, roles: p.permission === 'bank.read' ? [...p.roles, 'sales'] : p.roles }));
  assert.equal((await api(app.url, henrik, 'PUT', '/api/roles', { permissions: given, version: before.version })).status, 200);
  await press(`${boxes}.at(-1)`);
  await page.wait(`/\\d+ unsaved change/.test(document.body.innerText)`, 'the change is unsaved');
  await page.click('#roles-save');
  await page.wait(`!!document.getElementById('roles-changed')`, 'the warning');
  await see(page, 'Sales was given bank.read');
  assert.ok(await page.evaluate(`/\\d+ unsaved change/.test(document.body.innerText)`), 'the own change is still there');
  await shoot(page, 'roles-changed');
  let now = await roles();
  assert.ok(holds(now, 'bank.read').includes('sales'), 'what Henrik gave is still given');
  assert.deepEqual(holds(now, 'account.manage'), holds(before, 'account.manage'), 'nothing of the refused save is stored');

  await page.click('#roles-save');
  await page.wait(`!!document.getElementById('roles-saved')`, 'the second save');
  now = await roles();
  assert.ok(holds(now, 'bank.read').includes('sales'));
  assert.notDeepEqual(holds(now, 'account.manage'), holds(before, 'account.manage'));
  assert.equal((await api(app.url, henrik, 'PUT', '/api/roles', { permissions: before.permissions, version: now.version })).status, 200);
});

test('ledger-r-5: Enter in a password field saves, and says what is wrong', { timeout: 120000 }, async () => {
  const OLA = { email: 'ola.accountant@ledger.example', password: 'ledger-accountant-2' };
  await signInAs(OLA);
  await open('/settings/profile', 'Profile');
  await fill(page, 'Current password', 'not-the-password');
  await fill(page, 'New password', 'another-long-one-1');
  await page.key('Enter');
  await see(page, 'That is not your current password.');
  await fill(page, 'Current password', OLA.password);
  await page.key('Enter');
  await page.wait(`!!document.getElementById('profile-password-saved')`, 'the password saved');
  await signInAs({ ...OLA, password: 'another-long-one-1' });
});

test('ledger-f3-2: the search and the filters of the audit log are in the address and survive a reload and Back', { timeout: 180000 }, async () => {
  const vera = await sessionCookie(app.url, VERA);
  const bill = (await api(app.url, vera, 'GET', '/api/audit?entity=bill&action=bill.submit&pageSize=1')).body.items[0].detail;
  const only = (await api(app.url, vera, 'GET', `/api/audit?entity=bill&q=${bill}`)).body.total;
  assert.ok(only > 0 && only < 25, `${only} rows of ${bill}`);
  page.errors.length = 0; // the refusals the cases before this one asked for
  await signInAs(VERA);
  await open('/audit', 'Audit log');
  const rows = `document.querySelectorAll('main table tbody tr').length`;
  await page.wait(`${rows} === 25`, 'the first page');
  await press(`document.getElementById('audit-entity')`);
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.trim() === 'Bill')`, 'the kinds');
  await press(`[...document.querySelectorAll('[role=option]')].find(o => o.textContent.trim() === 'Bill')`);
  await page.wait(`/entity=bill/.test(location.search)`, 'the kind in the address');
  await press(`document.querySelector('main input[type=search], main input[placeholder^=Search]')`);
  await page.send('Input.insertText', { text: bill });
  await page.wait(`location.search.includes('search=${bill}') && ${rows} === ${only}`, 'the search in the address');
  const shown = async what => {
    await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Audit log' && ${rows} === ${only}`, `the rows ${what}`);
    await settled();
    assert.equal(await page.evaluate(`document.querySelector('main input[type=search], main input[placeholder^=Search]').value`), bill, `the search ${what}`);
    assert.equal(await page.evaluate(`document.getElementById('audit-entity').innerText.trim()`), 'Bill', `the kind ${what}`);
  };
  await page.send('Page.reload');
  await shown('after a reload');
  await click(page, 'link', 'Bills');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Bills'`, 'another page');
  await page.evaluate('history.back()');
  await shown('after Back');
  await shoot(page, 'audit-back');
  // the menu opens the whole log again
  await click(page, 'link', 'Audit log');
  await page.wait(`!/entity=|search=/.test(location.search) && ${rows} === 25`, 'the whole log');
  // one day alone, and a kind the server does not know
  await open('/audit?from=2026-12-12&entity=nonsense', 'Audit log');
  assert.match(await page.evaluate(`document.getElementById('audit-range-from').value`), /2026/);
  assert.match(await page.evaluate(`document.getElementById('audit-export').getAttribute('href')`), /from=2026-12-12$/);
  await page.wait(`${rows} > 0`, 'rows');
  assert.deepEqual(problems(page, /401|403/), []);
});

test('ledger-f3-4: a change of the settings is said in words in the log', { timeout: 120000 }, async () => {
  const vera = await sessionCookie(app.url, VERA);
  assert.equal((await api(app.url, vera, 'PUT', '/api/preferences', { locale: 'nb', mode: 'dark', density: 'normal' })).status, 200);
  await signInAs(VERA, 'Dashbord');
  await open('/audit?search=preferences.update', 'Revisjonslogg');
  await see(page, 'Språk: Norsk, Utseende: Mørk, Tetthet: Normal');
  assert.equal(await page.evaluate(`document.body.innerText.includes('{"')`), false, 'no JSON');
  await shoot(page, 'audit-preferences');
  await press(`[...document.querySelectorAll('main table tbody td')].find(c => c.textContent.trim() === 'preferences.update')`);
  const drawer = `[...document.querySelectorAll('[role=dialog]')].find(d => d.innerText.includes('preferences.update'))`;
  await page.wait(`!!${drawer} && ${drawer}.innerText.includes('Utseende')`, 'the fields in the drawer');
  const fields = await page.evaluate(`${drawer}.innerText`);
  assert.ok(fields.includes('Tetthet') && !/\b(locale|mode|density|nb|dark)\b/.test(fields), fields);
  assert.equal((await api(app.url, vera, 'PUT', '/api/preferences', { locale: 'en', mode: 'light', density: 'normal' })).status, 200);
});
