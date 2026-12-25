// Fleet browser cases of the audit log and the administration (F29): the filters and the drawer
// with the changed fields, the user form with a rule only the server knows, the last
// administrator, the roles matrix against the API, and C8: what each role is not offered.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, api, apiSignIn, see, goto, signIn, signOut, press, choose, rowMenu, checkPage, problems, hiddenColumns, cutTexts, escapeAsks } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 30000 });
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const refusals = /status of 40[1-9]|status of 422/;
const heading = text => page.wait(`Array.from(document.querySelectorAll('h1')).some(h => h.textContent.trim() === ${JSON.stringify(text)})`, `the heading ${text}`);

test('F29 the audit log filters by record type and shows field, from and to of an order edit', { timeout: 180000 }, async () => {
  const dana = await apiSignIn(server.url, people.dana);
  const order = (await api(server.url, dana, 'GET', '/api/orders?status=new&depot=1&pageSize=1')).body.items[0];
  const detail = (await api(server.url, dana, 'GET', `/api/orders/${order.id}`)).body;
  assert.equal((await api(server.url, dana, 'POST', `/api/orders/${order.id}/hold`, { version: detail.order?.version ?? detail.version })).status, 200);
  await signIn(page, server.url, people.mats, '/audit');
  await heading('Audit log');
  await choose(page, 'audit-entity', /^Order$/);
  await page.wait('location.search.includes("entity=order")', 'the record type in the address');
  const mats = await apiSignIn(server.url, people.mats);
  const total = (await api(server.url, mats, 'GET', '/api/audit?entity=order&pageSize=1')).body.total;
  await page.wait(`document.body.innerText.replace(/[\\s,]/g, '').includes(String(${total}))`, `the total ${total}`);
  // the newest row is the hold; the summary names the order
  await see(page, order.number);
  await press(page, 'button', /^Show details/);
  await page.wait('!!document.querySelector("[role=dialog]")', 'the drawer');
  await page.wait(`(t => t.includes(${JSON.stringify(order.number)}) && /Status/.test(t) && /New/i.test(t) && /hold/i.test(t))(document.querySelector('[role=dialog]').innerText)`, 'the changed field with both values');
  await page.click('#audit-record');
  await page.wait(`location.pathname === '/orders/${order.id}'`, 'the order the row is about');
  await goto(page, server.url + '/audit?entity=order');
  await heading('Audit log');
  await page.wait(`/Order/.test(document.querySelector('#audit-entity').textContent)`, 'the control shows the filter of the address');
  assert.deepEqual(await checkPage(page), []);
  // at 1280 px the way to the details is in sight, whole, in both languages; the row itself opens them too
  await page.send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 900, deviceScaleFactor: 1, mobile: false });
  for (const [language, details] of [['Norsk', 'Vis detaljer'], ['English', 'Show details']]) {
    await press(page, 'button', new RegExp('^' + language + '$'));
    await see(page, details);
    assert.deepEqual(await hiddenColumns(page, language === 'Norsk' ? ['Tidspunkt', 'Bruker', 'Handling', 'Sammendrag'] : ['Time', 'User', 'Action', 'Summary']), []);
    assert.deepEqual(await cutTexts(page, '[id^=audit-open-]'), []);
    assert.equal(await page.evaluate(`(() => { const b = document.querySelector('[id^=audit-open-]'); const r = b.getBoundingClientRect(); return [r.left + 2, r.right - 2].every(x => b.contains(document.elementFromPoint(x, r.top + r.height / 2))); })()`), true, details + ' can be pressed from end to end');
  }
  await page.click('main tbody tr:nth-child(2) td:nth-child(4)');
  await page.wait('!!document.querySelector("[role=dialog] #audit-record")', 'the details of the row');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]") && document.activeElement.matches("main tbody tr:nth-child(2)")', 'the focus back on the row');
  await page.key('Enter');
  await page.wait('!!document.querySelector("[role=dialog] #audit-record")', 'the details with Enter');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]")', 'the drawer to close');
  const csv = await api(server.url, mats, 'GET', '/api/audit/export.csv?entity=order');
  assert.match(csv.headers.get('content-type'), /text\/csv/);
  assert.deepEqual(problems(page, refusals), []);
});

test('F29 users: a taken email lands on its field, a dispatcher is made, edited, given a password and deactivated', { timeout: 240000 }, async () => {
  await signOut(page);
  await signIn(page, server.url, people.ada, '/admin/users');
  await heading('Users');
  await see(page, 'dana@fleet.test');
  await page.click('#users-new');
  await page.wait('!!document.querySelector("#user-form")', 'the user form');
  await page.text('#user-name', 'Nils');
  await escapeAsks(page, '#user-name', '!document.querySelector("#user-form")');
  await page.click('#users-new');
  await page.wait('!!document.querySelector("#user-form")', 'the user form again');
  await page.click('#user-save');
  await page.wait('document.querySelectorAll("#user-form [aria-invalid=true]").length >= 4', 'the required fields marked');
  await page.text('#user-name', 'F29 Nora Ny');
  await page.text('#user-email', people.dana.email);
  await choose(page, 'user-role', /^Dispatcher$/);
  await page.wait('!!document.querySelector("#user-depots")', 'the depots of a dispatcher');
  await page.click('#user-password');
  await page.send('Input.insertText', { text: 'nora-long-enough' });
  await page.click('#user-save');
  await see(page, 'Another user has this email address.');
  await page.text('#user-email', 'nora@fleet.test');
  await page.click('#user-save');
  await page.wait('!!document.querySelector("#users-flash")', 'the saved notice');
  const nora = await apiSignIn(server.url, { email: 'nora@fleet.test', password: 'nora-long-enough' });
  await rowMenu(page, 'nora@fleet.test', /^Edit$/);
  await page.wait('document.querySelector("#user-name")?.value === "F29 Nora Ny"', 'the filled form');
  assert.ok(!(await page.evaluate('!!document.querySelector("#user-password")')), 'an edit asks for no password');
  await choose(page, 'user-role', /^Viewer$/);
  await page.click('#user-save');
  await page.wait('!document.querySelector("#user-form") && !!document.querySelector("#users-flash")', 'the edit saved');
  assert.equal((await api(server.url, nora, 'GET', '/api/session')).body.role, 'viewer', 'the new role holds at once');
  await rowMenu(page, 'nora@fleet.test', /^Set password$/);
  await page.wait('!!document.querySelector("#password-form")', 'the password form');
  await page.click('#user-password-new-password');
  await page.send('Input.insertText', { text: 'nora-second-long' });
  await page.click('#password-save');
  await see(page, 'A new password is set for F29 Nora Ny');
  assert.equal((await api(server.url, nora, 'GET', '/api/session')).status, 401, 'the old session ended');
  await rowMenu(page, 'nora@fleet.test', /^Deactivate$/);
  await see(page, 'Deactivate F29 Nora Ny?');
  await press(page, '[role=alertdialog] button, [role=dialog] button', /^Deactivate$/);
  await see(page, 'F29 Nora Ny: Deactivated');
  await rowMenu(page, 'nora@fleet.test', /^Reactivate$/);
  await see(page, 'F29 Nora Ny: Active');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, refusals), []);
});

test('F29 the last administrator cannot be demoted, and the reason is in the form', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.ada, '/admin/users');
  await heading('Users');
  await rowMenu(page, 'admin@fleet.test', /^Edit$/);
  await page.wait('document.querySelector("#user-name")?.value === "Ada Admin"', 'the filled form');
  await choose(page, 'user-role', /^Manager$/);
  await page.click('#user-save');
  await see(page, 'is the last active administrator');
  // the role is changed and not saved: Cancel asks
  await page.click('#user-cancel');
  await see(page, 'Discard the changes?');
  await page.click('#user-discard-confirm');
  await page.wait('!document.querySelector("#user-form")', 'the form to close');
  const ada = await apiSignIn(server.url, people.ada);
  assert.equal((await api(server.url, ada, 'GET', '/api/session')).body.role, 'admin');
  assert.deepEqual(problems(page, refusals), []);
});

test('F29 the roles matrix equals the API, the rules page shows the limits and the depots', { timeout: 120000 }, async () => {
  const ada = await apiSignIn(server.url, people.ada);
  const roles = (await api(server.url, ada, 'GET', '/api/roles')).body;
  await signIn(page, server.url, people.ada, '/admin/roles');
  await heading('Roles');
  await see(page, 'See the audit log');
  const grants = roles.roles.reduce((n, r) => n + r.permissions.length, 0);
  const shown = await page.evaluate(`Array.from(document.querySelectorAll('[aria-label]')).filter(e => /, granted/i.test(e.getAttribute('aria-label') || '')).length`);
  assert.equal(shown, grants, 'as many granted cells as grants');
  assert.deepEqual(await checkPage(page), []);
  await goto(page, server.url + '/admin/rules');
  await heading('Rules and depots');
  await see(page, 'Regulation (EC) 561/2006, article 6');
  await see(page, '56 h');
  await see(page, 'Oslo');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, refusals), []);
});

test('C8 roles: entries, buttons, addresses and the API follow the permissions', { timeout: 300000 }, async () => {
  const navigation = () => page.evaluate(`Array.from(document.querySelectorAll('nav a')).map(a => a.getAttribute('href').replace(/\\d{4}-\\d\\d-\\d\\d/, 'day'))`);
  const offered = {
    vera: ['/', '/orders', '/customers', '/plan/day', '/routes', '/dispatch/day', '/exceptions', '/maintenance', '/vehicles', '/drivers', '/schedule', '/reports/on-time', '/reports/failures', '/reports/utilisation', '/settings'],
    mona: ['/maintenance', '/vehicles', '/drivers', '/schedule', '/settings'],
    ola: ['/my-route', '/settings'],
  };
  const forbidden = {
    vera: ['/orders/new', '/audit', '/admin/users', '/customers/new', '/vehicles/new', '/work-orders/new'],
    mona: ['/orders', '/audit', '/admin/roles', '/reports/on-time', '/exceptions', '/customers', '/routes'],
    ola: ['/orders', '/audit', '/admin/rules', '/vehicles', '/drivers', '/maintenance'],
  };
  const writes = {
    vera: [['POST', '/api/orders', {}], ['POST', '/api/users', {}], ['POST', '/api/vehicles', {}]],
    mona: [['POST', '/api/orders', {}], ['POST', '/api/drivers', {}], ['PUT', '/api/users/1', {}]],
    ola: [['POST', '/api/orders', {}], ['POST', '/api/routes', {}], ['POST', '/api/work-orders', {}]],
  };
  for (const who of ['vera', 'mona', 'ola']) {
    await signOut(page);
    await signIn(page, server.url, people[who], '/settings');
    await heading('Settings');
    for (const href of offered[who]) assert.ok((await navigation()).includes(href), `${who} is offered ${href}`);
    for (const href of await navigation()) assert.ok(offered[who].includes(href) || href === '/', `${who} is not offered ${href}`);
    for (const address of forbidden[who]) {
      await goto(page, server.url + address);
      await see(page, 'This page is not available for your role.');
    }
    const cookie = await apiSignIn(server.url, people[who]);
    for (const [method, route, body] of writes[who]) assert.equal((await api(server.url, cookie, method, route, body)).status, 403, `${who} ${method} ${route}`);
  }
  // The viewer's pages have no write button.
  await signOut(page);
  await signIn(page, server.url, people.vera, '/vehicles');
  await heading('Vehicles');
  await page.wait('document.querySelectorAll("tbody tr").length > 0', 'the vehicles');
  assert.ok(!(await page.evaluate('!!document.querySelector("#vehicles-new")')), 'no New vehicle for a viewer');
  // A dispatcher of another depot is refused by the server, with the depots named.
  const bjorn = await apiSignIn(server.url, people.bjorn);
  const oslo = (await api(server.url, bjorn, 'GET', '/api/orders?depot=1&status=new&pageSize=1')).body.items[0];
  const refused = await api(server.url, bjorn, 'POST', `/api/orders/${oslo.id}/hold`, { version: oslo.version });
  assert.equal(refused.status, 403);
  assert.match(refused.body.message, /belongs to depot Oslo\. You dispatch for Bergen/);
  assert.deepEqual(problems(page, refusals), []);
});
