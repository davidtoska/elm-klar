import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, see, gone, fill, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// Roles, access preview and users (S14a): J7 restricted pay, and the user list with the
// demo switch. One server, small seed, the fixed clock.
let server;
let page;
const admin = { email: 'admin@people.example', password: 'people-admin-1' };
const manager = { email: 'manager@people.example', password: 'people-manager-1' };
const allowed = /status of (401|403|409|422)|[/]api[/](users|roles)/;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  await page.navigate(server.url + '/');
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

async function signOutAndIn(user) {
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-out") || document.querySelector("#sign-in")', 'the shell or the sign-in page');
  if (await page.evaluate('!!document.querySelector("#sign-out")')) {
    await page.click('#sign-out');
    await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  }
  await signIn(page, server.url, user, 'Home');
}

// The text of a cell of the preview: the row by its label, the column by the start of its header.
function previewCell(row, column) {
  return `(() => {
    const table = document.querySelector('#access-compare table') || document.querySelector('table[aria-label*="Access by role"]');
    if (!table) return null;
    const heads = Array.from(table.querySelectorAll('thead th')).map(th => th.textContent.trim());
    const index = heads.findIndex(h => h.startsWith(${JSON.stringify(column)}));
    const tr = Array.from(table.querySelectorAll('tbody tr')).find(r => (r.querySelector('th')?.textContent || '').trim().startsWith(${JSON.stringify(row)}));
    if (index < 0 || !tr) return null;
    const cells = Array.from(tr.children);
    return cells[index]?.textContent.trim() ?? null;
  })()`;
}

const matrixCell = (role, permission) => `(() => {
  const all = Array.from(document.querySelectorAll('#role-matrix [role=gridcell]'));
  return all.find(c => (c.getAttribute('aria-label') || '').startsWith(${JSON.stringify(role + ', ' + permission)}));
})()`;

test('J7 Restricted pay: the manager sees Restricted, the preview changes before Save, saving opens the amount, discard restores', { timeout: 240000 }, async () => {
  await signOutAndIn(manager);
  await page.navigate(server.url + '/people/20/job');
  await see(page, 'Restricted');
  assert.equal(await page.evaluate('!!document.querySelector(\'nav a[href="/admin/roles"]\')'), false, 'no Roles entry for the manager');

  await signOutAndIn(admin);
  await page.click('nav a[href="/admin/roles"]');
  await page.wait('location.pathname === "/admin/roles" && document.querySelector("#role-matrix")', 'the matrix');
  assert.deepEqual(await checkPage(page), []);
  // Preview access from the record's Actions menu lands here with the employee chosen.
  await page.navigate(server.url + '/people/20');
  await page.wait('document.querySelector("h1")?.textContent.includes("Maja")', 'the record');
  await page.evaluate(`document.querySelector('button[aria-haspopup="menu"][id^="employee-actions-20"]').click()`);
  await page.wait('Array.from(document.querySelectorAll("[role=menuitem]")).some(i => i.textContent.includes("Preview access"))', 'the menu entry');
  await page.evaluate('Array.from(document.querySelectorAll("[role=menuitem]")).find(i => i.textContent.includes("Preview access")).click()');
  await page.wait('location.pathname === "/admin/roles" && location.search === "?employee=20"', 'the preview address');
  await page.wait(`(${previewCell('Salary', 'Manager')}) !== null`, 'the preview table');
  await page.wait(`(${previewCell('Salary', 'Manager')}).includes('Restricted')`, 'Restricted in the manager column').catch(async error => {
    throw Error(error.message + '\n' + (await page.evaluate(`document.querySelector('table[aria-label*="Access by role"]')?.innerText`)));
  });
  assert.equal(await page.evaluate(`((document.querySelector('#access-compare table') || document.querySelector('table[aria-label*="Access by role"]')).innerText.match(/\\b[a-z]+\\.[a-z]+[A-Z][a-zA-Z]+/g) || []).join()`), '', 'a permission is named, not its key');
  // Each column is its own request, so HR's can arrive after the manager's.
  await page.wait(`(${previewCell('Salary', 'HR')}) !== null`, 'the HR column');
  assert.ok((await page.evaluate(previewCell('Salary', 'HR'))).includes('NOK') || /\d/.test(await page.evaluate(previewCell('Salary', 'HR'))), 'HR sees an amount');

  // Tick the cell: the manager column changes before Save.
  await page.wait(`!!${matrixCell('Manager', "See the team's pay")}`, 'the cell');
  await page.evaluate(`${matrixCell('Manager', "See the team's pay")}.scrollIntoView({ block: 'center' })`);
  await page.evaluate(`${matrixCell('Manager', "See the team's pay")}.click()`);
  await page.wait(`!(${previewCell('Salary', 'Manager')}).includes('Restricted')`, 'an amount in the manager column before Save');
  assert.ok(await page.evaluate('!document.querySelector("#roles-save").disabled'), 'Save is enabled');
  const cookie = await sessionCookie(server.url, manager.email, manager.password);
  assert.equal((await api(server.url, cookie, 'GET', '/api/employees/20')).body.salaryMinor, undefined, 'nothing is saved yet');

  // Discard restores the matrix and the preview.
  await page.click('#roles-discard');
  await page.wait(`(${previewCell('Salary', 'Manager')}).includes('Restricted')`, 'Restricted again after Discard');
  await page.wait('document.querySelector("#roles-save").disabled', 'Save disabled after Discard');
  await page.wait('document.activeElement?.id === "role-matrix"', 'the focus on the matrix after Discard');

  // Tick again and save: the real manager now sees the amount.
  await page.evaluate(`${matrixCell('Manager', "See the team's pay")}.click()`);
  await page.wait(`!(${previewCell('Salary', 'Manager')}).includes('Restricted')`, 'an amount again');
  await page.click('#roles-save');
  await see(page, 'The permissions are saved.');
  await page.wait('document.activeElement?.id === "roles-said"', 'the focus on the message');
  assert.ok((await api(server.url, cookie, 'GET', '/api/employees/20')).body.salaryMinor > 0, 'the saved cell reaches the manager');

  // Switch demo user to the manager: an amount on the record, the page stays on its address.
  await page.navigate(server.url + '/people/20/job');
  await page.wait('document.querySelector("h1") && document.querySelector("button[aria-haspopup=menu][id^=user-menu]")', 'the record and the user menu');
  await page.evaluate(`document.querySelector('button[aria-haspopup="menu"][id^="user-menu"]').click()`);
  await page.wait('Array.from(document.querySelectorAll("[role=menuitemradio], [role=menuitem]")).some(i => i.textContent.includes("Henrik Solberg"))', 'the demo users');
  await page.evaluate('Array.from(document.querySelectorAll("[role=menuitemradio], [role=menuitem]")).find(i => i.textContent.includes("Henrik Solberg")).click()');
  await page.wait('document.body.innerText.includes("Henrik Solberg") && !!document.querySelector("nav")', 'signed in as the manager');
  assert.equal(await page.evaluate('location.pathname'), '/people/20/job', 'the address is kept');
  await see(page, 'Pay records');
  await gone(page, "Needs: See everyone's pay");

  // Revoke: back to the default for the other cases.
  await signOutAndIn(admin);
  await page.navigate(server.url + '/admin/roles');
  await page.wait(`!!${matrixCell('Manager', "See the team's pay")}`, 'the cell');
  await page.evaluate(`${matrixCell('Manager', "See the team's pay")}.click()`);
  await page.click('#roles-save');
  await see(page, 'The permissions are saved.');
  assert.equal((await api(server.url, cookie, 'GET', '/api/employees/20')).body.salaryMinor, undefined, 'revoked');
  assert.deepEqual(problems(page, allowed), []);
});

test('Unsaved cells of the matrix ask before the page is left; Stay keeps them and Leave drops them', { timeout: 180000 }, async () => {
  await signOutAndIn(admin);
  await page.click('nav a[href="/admin/roles"]');
  await page.wait(`!!${matrixCell('Manager', "See the team's pay")}`, 'the cell');
  await page.evaluate(`${matrixCell('Manager', "See the team's pay")}.click()`);
  await see(page, '1 unsaved change');
  await page.click('nav a[href="/admin/users"]');
  await page.wait('document.querySelector("[aria-modal=true]")', 'the question');
  assert.equal(await page.evaluate('location.pathname'), '/admin/roles');
  await pressIn('Stay');
  await page.wait('!document.querySelector("[aria-modal=true]")', 'the question to close');
  await see(page, '1 unsaved change');
  await page.click('nav a[href="/admin/users"]');
  await page.wait('document.querySelector("[aria-modal=true]")', 'the question again');
  await pressIn('Leave');
  await page.wait('location.pathname === "/admin/users"', 'the users');
  await page.click('nav a[href="/admin/roles"]');
  await page.wait(`!!${matrixCell('Manager', "See the team's pay")}`, 'the cell again');
  await page.click('nav a[href="/admin/users"]');
  await page.wait('location.pathname === "/admin/users"', 'no question without a change');
  assert.deepEqual(problems(page, allowed), []);
});

// Presses the button of the open dialog that starts with the text.
async function pressIn(text) {
  const find = `Array.from(document.querySelectorAll('[aria-modal=true] button')).find(b => b.textContent.trim().startsWith(${JSON.stringify(text)}))`;
  await page.wait(`!!${find}`, 'the button ' + text);
  await page.evaluate(`${find}.click()`);
}

const oncePassword = async () => {
  await see(page, 'One-time password (shown only now): ');
  return page.evaluate('/shown only now\\): (\\S+)/.exec(document.body.innerText)[1]');
};

async function signInWith(email, password) {
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-out") || document.querySelector("#sign-in")', 'the shell or the sign-in page');
  if (await page.evaluate('!!document.querySelector("#sign-out")')) await page.click('#sign-out');
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  await fill(page, 'Email', email);
  await fill(page, 'Password', password);
  await page.click('#sign-in');
}

test('A one-time password opens only the choice of a password; Settings changes it; the administrator can make a new one', { timeout: 300000 }, async () => {
  await signOutAndIn(admin);
  const cookie = await sessionCookie(server.url, admin.email, admin.password);
  const free = (await api(server.url, cookie, 'GET', '/api/employee-options?withoutAccount=1&q=a')).body.items[0];
  const made = await api(server.url, cookie, 'POST', '/api/users', { employeeId: free.id, role: 'manager' });
  const { email, name, id } = made.body.user;

  await signInWith(email, made.body.temporaryPassword);
  await see(page, 'Choose your own password');
  assert.equal(await page.evaluate('document.querySelectorAll("nav").length'), 0, 'no navigation yet');
  assert.deepEqual(await checkPage(page), []);
  await page.navigate(server.url + '/leave');
  await see(page, 'Choose your own password');
  await fill(page, 'New password', 'correct horse');
  await page.click('#password-save');
  await see(page, 'The two passwords are not the same.');
  await page.wait('document.activeElement?.id === "password-again"', 'the focus on the field that is wrong');
  await fill(page, 'New password again', 'correct horse');
  await page.click('#password-save');
  await page.wait('document.querySelector("nav") && location.pathname === "/leave"', 'the page asked for');
  await see(page, 'Your new password is saved.');

  // Settings: the password in use is asked for.
  await page.navigate(server.url + '/settings');
  await page.wait('document.querySelector("#password-current")', 'the password card');
  assert.deepEqual(await checkPage(page), []);
  await fill(page, 'Current password', 'something else');
  await fill(page, 'New password', 'battery staple');
  await fill(page, 'New password again', 'battery staple');
  await page.click('#password-save');
  await see(page, 'This is not your current password.');
  await fill(page, 'Current password', 'correct horse');
  await page.click('#password-save');
  await see(page, 'Your new password is saved.');
  await signInWith(email, made.body.temporaryPassword);
  await see(page, 'The email or password is wrong.');

  // The administrator makes a new one-time password.
  await signOutAndIn(admin);
  await page.navigate(server.url + '/admin/users?q=' + encodeURIComponent(email));
  await page.wait(`document.querySelector('#reset-password-${id}')`, 'the key of the account');
  await page.click('#reset-password-' + id);
  await see(page, name + ' is signed out everywhere');
  await pressIn('Make a one-time password');
  const once = await oncePassword();
  await signInWith(email, once);
  await see(page, 'Choose your own password');
  await page.click('#sign-out');
  await page.wait('document.querySelector("#sign-in")', 'signed out');
  assert.deepEqual(problems(page, /status of (401|403|409|422)|[/]api[/](users|roles|session|me)/), []);
});

test('Users: an empty dialog creates nothing, deactivating an account ends its sign-in, the own account cannot be deactivated', { timeout: 180000 }, async () => {
  await signOutAndIn(admin);
  await page.click('nav a[href="/admin/users"]');
  await page.wait('location.pathname === "/admin/users" && document.querySelectorAll("tbody tr").length > 1', 'the users');
  assert.deepEqual(await checkPage(page), []);
  const cookie = await sessionCookie(server.url, admin.email, admin.password);
  const before = (await api(server.url, cookie, 'GET', '/api/users?pageSize=1')).body.total;
  await page.click('#create-user');
  await page.wait('document.querySelector("#account-save")', 'the dialog');
  await page.click('#account-save');
  await page.wait('/required|Choose|Select/i.test(document.querySelector("[role=dialog]")?.innerText || "")', 'a problem in the dialog').catch(async error => { throw Error(error.message + (await page.evaluate('document.querySelector("[role=dialog]")?.innerText'))); });
  assert.equal((await api(server.url, cookie, 'GET', '/api/users?pageSize=1')).body.total, before, 'nothing was created');
  await page.click('#account-cancel');
  await page.wait('!document.querySelector("#account-save")', 'the dialog to close');

  // Deactivate Sofie Dahl: the row says so and her sign-in stops.
  const sofie = (await api(server.url, cookie, 'GET', '/api/users?q=newhire')).body.items[0];
  await page.click('#edit-user-' + sofie.id);
  await page.wait('document.querySelector("#account-save")', 'the change dialog');
  await page.evaluate('document.querySelector("[role=dialog] [role=switch], [role=dialog] input[type=checkbox]").click()');
  await page.click('#account-save');
  await page.wait('!document.querySelector("#account-save")', 'the dialog to close after saving');
  await page.wait('Array.from(document.querySelectorAll("tbody tr")).some(r => r.innerText.includes("Sofie Dahl") && r.innerText.includes("Deactivated"))', 'the row says Deactivated');
  assert.equal((await api(server.url, cookie, 'GET', '/api/users?q=newhire')).body.items[0].active, false);
  const gone = await fetch(server.url + '/api/session', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email: 'newhire@people.example', password: 'people-newhire-1' }) });
  assert.notEqual(gone.status, 200, 'a deactivated account cannot sign in');

  // The own account: the server refuses and the switch is off limits.
  const mine = (await api(server.url, cookie, 'GET', '/api/users?q=admin@')).body.items[0];
  const refused = await api(server.url, cookie, 'PUT', '/api/users/' + mine.id, { version: mine.version, active: false });
  assert.equal(refused.status, 422);
  assert.deepEqual(problems(page, allowed), []);
});
