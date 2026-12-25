// Browser cases for the outbox and the administration (COMMON 4.3), slice E3: JE3 invite a
// member, open the outbox row and follow its link to the accept page; the staff list with its
// locked role table; the platform settings with a conflict; the internal notes of a tenant. One
// server and one browser for the file, on port 0.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, fill, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };
const ASTRID = { email: 'astrid@fjordbase.example', password: 'console-admin-1' };
const INGRID = { email: 'ingrid@fjordbase.example', password: 'console-support-1' };

let app;
let page;
let tenantId;
let astridCookie;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  astridCookie = await sessionCookie(app.url, ASTRID);
  tenantId = (await api(app.url, await sessionCookie(app.url, KARI), 'GET', '/api/session')).body.tenantId;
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

async function typeInto(selector, text) {
  await page.wait(`!!document.querySelector(${JSON.stringify(selector)})`, `the field ${selector}`);
  await page.evaluate(`(() => { const e = document.querySelector(${JSON.stringify(selector)}); e.focus(); e.select && e.select(); })()`);
  await page.send('Input.insertText', { text });
  await frames(page);
}

test('JE3 invite a member, open the outbox row, follow its link to the accept page', { timeout: 240000 }, async () => {
  await signedInAs(KARI, 'Kari Nordmann');
  await open(`/tenants/${tenantId}/invitations/new`);
  await settled('Invite members');
  await typeInto('#invite-form input[type=text], #invite-form input[type=email]', 'je3.ny@nordlys.example');
  await press('Send invitations');
  await see(page, 'The invitations were created');
  await open(`/tenants/${tenantId}/outbox`);
  await settled('Outbox');
  await see(page, 'Simulated: nothing is sent');
  assert.deepEqual(await checkPage(page), [], 'the outbox passes the page checks');
  await pressRow('je3.ny@nordlys.example');
  await page.wait(`!!document.querySelector('#outbox-message a[href*="/invite/"]')`, 'the link in the message');
  await see(page, 'You have been invited to join');
  const href = await page.evaluate(`document.querySelector('#outbox-message a[href*="/invite/"]').getAttribute('href')`);
  assert.match(href, /\/invite\/[0-9a-f]{64}$/);
  await page.send('Network.clearBrowserCookies');
  await open(new URL(href, app.url).pathname);
  await page.wait(`!!document.querySelector('#accept-card')`, 'the accept card');
  await see(page, 'Nordlys Energi AS');
});

test('Staff: the list, the locked role table, and adding a person', { timeout: 240000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await open('/staff');
  await settled('Staff');
  await see(page, 'astrid@fjordbase.example');
  await see(page, 'What each role may do');
  assert.deepEqual(await checkPage(page), [], 'the staff page passes the page checks');
  await press('Add staff');
  await fill(page, 'Name', 'Nina Test');
  await fill(page, 'Email', 'nina.test@fjordbase.example');
  await fill(page, 'First password', 'a-long-password-1');
  await press('Save');
  await see(page, 'Staff member added');
  await see(page, 'nina.test@fjordbase.example');
  const staff = (await api(app.url, astridCookie, 'GET', '/api/staff')).body.items;
  assert.ok(staff.some((s) => s.email === 'nina.test@fjordbase.example' && s.role === 'viewer'));
  const outbox = (await api(app.url, astridCookie, 'GET', '/api/outbox?kind=staffInvited')).body.items;
  assert.ok(outbox.some((m) => m.to === 'nina.test@fjordbase.example' && !m.body.includes('a-long-password-1')));
  // Support reads the list but has no Add button.
  await signedInAs(INGRID, 'Ingrid Solberg');
  await open('/staff');
  await settled('Staff');
  assert.equal(await page.evaluate(`!!document.querySelector('#staff-add')`), false);
  await open('/settings/platform');
  await see(page, 'Change the platform settings');
});

test('Platform settings: saved, then a conflict that is merged', { timeout: 240000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await open('/settings/platform');
  await settled('Platform settings');
  assert.deepEqual(await checkPage(page), [], 'the settings page passes the page checks');
  await fill(page, 'Seller name', 'Fjordbase Norge AS');
  await press('Save');
  await see(page, 'Settings saved');
  let settings = (await api(app.url, astridCookie, 'GET', '/api/platform-settings')).body;
  assert.equal(settings.sellerName, 'Fjordbase Norge AS');
  assert.equal(settings.version, 2);
  // Someone else saves while the page is open.
  const other = { ...settings, sellerAddress: 'Kaigata 1, 0150 Oslo' };
  delete other.templateKinds;
  delete other.variables;
  assert.equal((await api(app.url, astridCookie, 'PUT', '/api/platform-settings', other)).status, 200);
  await fill(page, 'Seller address', 'Storgata 5, 0150 Oslo');
  await press('Save');
  await see(page, 'Apply resolved values');
  settings = (await api(app.url, astridCookie, 'GET', '/api/platform-settings')).body;
  assert.equal(settings.sellerAddress, 'Kaigata 1, 0150 Oslo', 'nothing was overwritten');
  await press('Use all theirs');
  await press('Apply resolved values');
  await press('Save');
  await see(page, 'Settings saved');
  settings = (await api(app.url, astridCookie, 'GET', '/api/platform-settings')).body;
  assert.equal(settings.version, 4);
  assert.equal(settings.sellerName, 'Fjordbase Norge AS');
  assert.deepEqual(problems(page, /409|Failed to load resource/), []);
});

test('Notes: written by staff, hidden from the customer', { timeout: 240000 }, async () => {
  await signedInAs(INGRID, 'Ingrid Solberg');
  await open(`/tenants/${tenantId}/notes`);
  await settled('Internal notes');
  assert.deepEqual(await checkPage(page), [], 'the notes page passes the page checks');
  await typeInto('#tenant-notes-draft', 'Asked about single sign-on in the ticket.');
  await press('Post');
  await see(page, 'Note posted');
  await see(page, 'Asked about single sign-on');
  const notes = (await api(app.url, astridCookie, 'GET', `/api/tenants/${tenantId}/notes`)).body.items;
  assert.ok(notes.some((n) => n.body.includes('single sign-on')));
  const kari = await sessionCookie(app.url, KARI);
  assert.equal((await api(app.url, kari, 'GET', `/api/tenants/${tenantId}/notes`)).status, 403);
  await signedInAs(KARI, 'Kari Nordmann');
  await open(`/tenants/${tenantId}/notes`);
  await see(page, 'Not found');
});
