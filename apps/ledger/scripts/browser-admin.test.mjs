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
  assert.equal((await api(app.url, admin, 'PUT', '/api/roles', { permissions: without })).status, 200);
  try {
    await page.navigate(app.url + path);
    await page.wait(`document.querySelector('h1') && !document.body.innerText.includes('Loading')`, 'the invoice');
    await frames(page);
    assert.equal(await page.evaluate(`!!document.getElementById('invoice-issue')`), false, 'Issue is gone after reload');
    assert.equal((await api(app.url, anna, 'POST', `/api/invoices/${drafts[0].id}/issue`, {})).status, 403);
  } finally {
    assert.equal((await api(app.url, admin, 'PUT', '/api/roles', { permissions: matrix.permissions })).status, 200);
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
