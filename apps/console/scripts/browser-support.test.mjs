// Browser cases for support access and viewing as a member (COMMON 4.3), slice S8: J3 view as
// (the dialog, the banner on every route, a refused write, Stop, both names in the audit trail),
// J16 member scope, J17 support access switched off and on again by the customer, and the Support
// sessions list with its drawer and End now. One server and one browser for the file.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, byRole, checkPage, fill, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';
import { driver } from './drive.mjs';

const INGRID = { email: 'ingrid@fjordbase.example', password: 'console-support-1' };
const ASTRID = { email: 'astrid@fjordbase.example', password: 'console-admin-1' };
const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };

let app;
let page;
let tenantId;
let olaId;
let ingridCookie;
let astridCookie;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  ingridCookie = await sessionCookie(app.url, INGRID);
  astridCookie = await sessionCookie(app.url, ASTRID);
  tenantId = (await api(app.url, await sessionCookie(app.url, KARI), 'GET', '/api/session')).body.tenantId;
  const members = await api(app.url, ingridCookie, 'GET', `/api/tenants/${tenantId}/members?q=ola%40nordlys`);
  olaId = members.body.items.find((m) => m.email === 'ola@nordlys.example').id;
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

async function settled(heading) {
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loading to end');
  await frames(page);
}

async function clickAt(position) {
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

async function press(text) {
  const target = `Array.from(document.querySelectorAll('button,a,[role=radio],[role=menuitem],label')).find(e => e.getBoundingClientRect().width > 0 && !e.disabled && e.textContent.includes(${JSON.stringify(text)}))`;
  await page.wait(`!!${target}`, `button with ${text}`);
  await clickAt(await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`));
}

async function pressRow(text) {
  const target = `Array.from(document.querySelectorAll('tr,[role=row]')).find(e => e.getBoundingClientRect().width > 0 && e.textContent.includes(${JSON.stringify(text)}) && !e.querySelector('th'))`;
  await page.wait(`!!${target}`, `a row with ${text}`);
  await clickAt(await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({block: 'center'});
    const cell = e.querySelector('td,[role=gridcell]') || e; const r = cell.getBoundingClientRect();
    return { x: r.x + Math.min(r.width / 2, 60), y: r.y + r.height / 2 }; })()`));
}

async function signedInAs(who, name) {
  await page.send('Network.clearBrowserCookies');
  await open('/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, who);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(name)}) && !document.querySelector('#sign-in')`, 'the shell with the name');
}

const banner = `document.getElementById('impersonation-banner')`;

// The browser's own request, with the session cookie it holds.
function inPage(method, path, body) {
  return page.evaluate(`fetch(${JSON.stringify(path)}, { method: ${JSON.stringify(method)},
    headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'support-' + Math.random() },
    body: ${method === 'GET' ? 'undefined' : JSON.stringify(JSON.stringify(body ?? {}))} }).then(async r => ({ status: r.status, body: await r.json().catch(() => null) }))`);
}

test('J3 view as: the dialog, the banner on every route, a refused write, Stop, and both names in the trail', { timeout: 300000 }, async () => {
  await signedInAs(INGRID, 'Ingrid Solberg');
  await open(`/tenants/${tenantId}/members/${olaId}`);
  await settled('Ola Hansen');
  assert.equal(await page.evaluate(`!!${banner}`), false, 'no banner before a session');
  await page.evaluate(`document.getElementById('member-view-as').focus()`);
  await page.key('Enter');
  await see(page, 'View as Ola Hansen');
  assert.equal(await page.evaluate(`!!${byRole('button', 'Start viewing')} && ${byRole('button', 'Start viewing')}.disabled`), true, 'a reason is needed first');
  await fill(page, 'Reason', 'ticket 4812: the key button');
  await press('Start viewing');
  await page.wait(`!!${banner}`, 'the impersonation banner');
  await settled('Nordlys Energi AS');
  const text = await page.evaluate(`${banner}.innerText`);
  assert.match(text, /Ingrid Solberg is viewing Nordlys Energi AS as Ola Hansen/);
  assert.match(text, /Read-only/);
  assert.match(text, /\d+ minutes? left/);
  assert.equal(await page.evaluate('document.body.innerText.includes("Ola Hansen")'), true, 'the shell names the member');
  assert.equal(await page.evaluate(`!!document.getElementById('bell')`), false, 'the inbox of the member is the member\'s: no bell');
  // Every route the member can open shows the banner and passes the page checks.
  const bad = [];
  for (const [path, heading] of [
    [`/tenants/${tenantId}`, 'Nordlys Energi AS'], [`/tenants/${tenantId}/members`, 'Members'], [`/tenants/${tenantId}/invitations`, 'Invitations'],
    [`/tenants/${tenantId}/roles`, 'Roles and permissions'], [`/tenants/${tenantId}/support-access`, 'Support access'], ['/settings/appearance', 'Appearance'],
    ['/impersonations', 'Not found'],
  ]) {
    await open(path);
    await page.wait(`!!${banner}`, `the banner at ${path}`);
    await settled(heading);
    if (!(await page.evaluate(`!!${banner}`))) bad.push(`${path}: no banner`);
    for (const problem of await checkPage(page)) bad.push(`${path}: ${problem}`);
    if (/Something went wrong|could not be loaded|decode/i.test(await page.evaluate('document.body.innerText'))) bad.push(`${path}: an error state`);
  }
  assert.deepEqual(bad, []);
  assert.equal(await page.evaluate(`!!document.getElementById('tenant-edit-link')`), false, 'no edit control for a read-only member');
  // The server keeps no preference in a support view, so none is offered: the page says why, and the palette leaves them out.
  await open('/settings/appearance');
  await settled('Appearance');
  await see(page, 'You can change these when you have stopped viewing.');
  assert.deepEqual(await page.evaluate(`Array.from(document.querySelectorAll('main button, main input')).filter(e => !e.disabled).map(e => e.id || e.textContent)`), [], 'no choice on the page');
  await page.key('k', 2);
  await page.wait(`!!document.querySelector('[role=dialog]') && document.querySelector('[role=dialog]').innerText.includes('Stop impersonating')`, 'the palette with its commands');
  assert.doesNotMatch(await page.evaluate(`document.querySelector('[role=dialog]').innerText`), /Switch to Norwegian|Toggle dark mode/);
  await page.key('Escape');
  await page.wait(`!document.querySelector('[role=dialog]')`, 'the palette to close');
  // A write is refused with the read-only message; a closed route says why.
  const write = await inPage('POST', `/api/tenants/${tenantId}/invitations`, { invitations: [{ email: 'x@nordlys.example', roleId: 5 }] });
  assert.equal(write.status, 403);
  assert.equal(write.body.code, 'readOnlyImpersonation');
  assert.match(write.body.message, /read-only/);
  assert.equal((await inPage('PUT', '/api/preferences', { mode: 'dark' })).body.code, 'blockedWhileImpersonating');
  const session = await inPage('GET', '/api/session');
  assert.equal(session.body.user.email, 'ola@nordlys.example');
  assert.equal(session.body.actor.name, 'Ingrid Solberg');
  // Stop.
  await open(`/tenants/${tenantId}`);
  await page.wait(`!!${banner}`, 'the banner');
  await press('Stop');
  await page.wait(`!${banner}`, 'the banner to go');
  await settled('Nordlys Energi AS');
  assert.equal((await inPage('GET', '/api/session')).body.user.email, INGRID.email, 'the session is Ingrid again');
  // The trail names both people.
  const list = await api(app.url, astridCookie, 'GET', '/api/impersonations?pageSize=1');
  const detail = await api(app.url, astridCookie, 'GET', `/api/impersonations/${list.body.items[0].id}`);
  assert.equal(detail.body.session.status, 'ended');
  assert.equal(detail.body.session.endReason, 'stopped');
  const names = detail.body.audit.map((r) => `${r.userName} / ${r.onBehalfOfName}`);
  assert.ok(names.every((n) => n === 'Ingrid Solberg / Ola Hansen'), names.join(', '));
  assert.ok(detail.body.audit.some((r) => r.action === 'impersonation.start') && detail.body.audit.some((r) => r.action === 'impersonation.stop'));
  assert.deepEqual(problems(page, /401|403|404|Failed to load resource/), []);
});

test('J16 member scope: another tenant is Not found, the sidebar has no platform entries', { timeout: 180000 }, async () => {
  await signedInAs(KARI, 'Kari Nordmann');
  await settled('Home');
  await open(`/tenants/${tenantId + 1}`);
  await see(page, 'Not found');
  await open('/impersonations');
  await see(page, 'Not found');
  assert.equal(await page.evaluate(`document.querySelectorAll('nav a[href="/impersonations"], nav a[href="/tenants"]').length`), 0, 'no platform entries');
  assert.equal(await page.evaluate(`document.querySelectorAll('nav a[href="/tenants/${tenantId}/support-access"]').length`), 1, 'the own support access entry');
  const cookie = await sessionCookie(app.url, KARI);
  assert.equal((await api(app.url, cookie, 'GET', '/api/impersonations')).status, 403);
  assert.equal((await api(app.url, cookie, 'GET', `/api/tenants/${tenantId + 1}/support-access`)).status, 404);
});

test('J17 support access: the customer switches it off, View as is refused, and switches it on again', { timeout: 300000 }, async () => {
  await signedInAs(KARI, 'Kari Nordmann');
  await open(`/tenants/${tenantId}/support-access`);
  await settled('Support access');
  assert.deepEqual(await checkPage(page), [], 'the page passes the page checks');
  await see(page, 'Support access is on until you withdraw it.');
  await press('Nobody can view as a member');
  await see(page, 'Switch off support access?');
  await see(page, 'Every running support session ends at once');
  await press('Switch off');
  await see(page, 'Support access is off.');
  assert.equal((await api(app.url, ingridCookie, 'GET', `/api/tenants/${tenantId}/support-access`)).body.choice, 'off');
  // As Ingrid the button is disabled and says why (console-1-9), and the server refuses a request.
  await signedInAs(INGRID, 'Ingrid Solberg');
  await open(`/tenants/${tenantId}/members/${olaId}`);
  await settled('Ola Hansen');
  await see(page, 'The customer has support access off, so nobody can view as a member here.');
  assert.equal(await page.evaluate(`document.getElementById('member-view-as').disabled`), true, 'View as member is disabled');
  await open(`/tenants/${tenantId}`);
  await settled('Nordlys Energi AS');
  await page.wait(`document.getElementById('tenant-view-as')?.disabled === true && !!document.getElementById('view-as-closed')`, 'View as Owner disabled with the reason');
  const refused = await api(app.url, ingridCookie, 'POST', '/api/impersonations', { tenantId, memberId: olaId, reason: 'ticket 4813: still no key button', minutes: 15 });
  assert.equal(refused.body.code, 'supportAccessDisabled', refused.text);
  assert.equal(await page.evaluate(`!!${banner}`), false, 'no session started');
  await open(`/tenants/${tenantId}/support-access`);
  await settled('Support access');
  await see(page, 'Only the customer can change this');
  assert.equal(await page.evaluate(`Array.from(document.querySelectorAll('input[type=radio]')).every(r => r.disabled)`), true, 'staff cannot change it');
  // Kari switches it on again.
  await signedInAs(KARI, 'Kari Nordmann');
  await open(`/tenants/${tenantId}/support-access`);
  await settled('Support access');
  await see(page, 'Support access is off.');
  await press('Support can view as a member until you switch it off');
  await press('Grant access');
  await see(page, 'Support access is on until you withdraw it.');
  const start = await api(app.url, ingridCookie, 'POST', '/api/impersonations', { tenantId, memberId: olaId, reason: 'ticket 4813: again', minutes: 15 });
  assert.equal(start.status, 201, start.text);
  assert.deepEqual(problems(page, /401|403|404|409|Failed to load resource/), []);
});

test('Support sessions: the list draws and filters, a row opens a drawer, End now ends a running session', { timeout: 300000 }, async () => {
  const cookie = await sessionCookie(app.url, INGRID);
  const started = await api(app.url, cookie, 'POST', '/api/impersonations', { tenantId, memberId: olaId, reason: 'ticket 5000: end this one', minutes: 60 });
  assert.equal(started.status, 201, started.text);
  await signedInAs(ASTRID, 'Astrid Lund');
  await open('/impersonations');
  await settled('Support sessions');
  assert.deepEqual(await checkPage(page), [], 'the page passes the page checks');
  const total = (await api(app.url, astridCookie, 'GET', '/api/impersonations?pageSize=1')).body.total;
  assert.ok(total >= 12, 'the seed has its sessions');
  await see(page, 'ticket 5000: end this one');
  await pressRow('ticket 5000: end this one');
  await see(page, 'Audit rows of the session');
  await see(page, 'Ingrid Solberg started viewing Nordlys Energi AS as Ola Hansen');
  await press('End now');
  await see(page, 'The session has ended.');
  await page.wait(`!Array.from(document.querySelectorAll('button')).some(b => b.textContent.includes('End now') && b.getBoundingClientRect().width > 0)`, 'End now to go');
  const detail = await api(app.url, astridCookie, 'GET', `/api/impersonations/${started.body.id}`);
  assert.equal(detail.body.session.status, 'ended');
  assert.ok(detail.body.audit.some((r) => r.summary.startsWith('Astrid Lund ended the session')), 'the audit row names who ended it');
  assert.equal((await api(app.url, cookie, 'GET', '/api/session')).body.impersonation, undefined, 'Ingrid is Ingrid again at her next request');
});

const go = driver(() => ({ page, app }));

test('console-2-2, 2-3: a read-only session reads what the Owner reads, and ends on the open page when the customer withdraws', { timeout: 300000 }, async () => {
  const kariCookie = await sessionCookie(app.url, KARI);
  await go.as('ingrid');
  await go.open(`/tenants/${tenantId}`);
  await go.id('tenant-view-as');
  await go.dialog();
  await fill(page, 'Reason', 'ticket 5001: which invoice is open');
  await go.press('Start viewing');
  await page.wait(`!!${banner}`, 'the banner');
  await go.open(`/tenants/${tenantId}/billing`);
  await see(page, 'INV-');
  for (const part of ['/audit', '/outbox']) {
    await go.open(`/tenants/${tenantId}${part}`);
    assert.notEqual(await page.evaluate(`document.querySelector('h1').textContent.trim()`), 'No access', `${part} opens`);
  }
  await go.open(`/tenants/${tenantId}/members`);
  const off = await api(app.url, kariCookie, 'PUT', `/api/tenants/${tenantId}/support-access`, { until: 'off' });
  assert.equal(off.status, 200, off.text);
  await see(page, 'Ingrid Solberg');
  await page.wait(`!${banner}`, 'the banner to go without a reload');
  await see(page, 'The support session');
  assert.equal((await api(app.url, kariCookie, 'PUT', `/api/tenants/${tenantId}/support-access`, { until: 'open' })).status, 200);
});
