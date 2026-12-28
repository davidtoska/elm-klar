// Browser cases for the outbox and the administration (COMMON 4.3), slice E3: JE3 invite a
// member, open the outbox row and follow its link to the accept page; the staff list with its
// locked role table; the platform settings with a conflict; the internal notes of a tenant. One
// server and one browser for the file, on port 0.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, fill, focusSeen, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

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
  assert.equal(await page.evaluate(`document.getElementById('outbox-close').innerText`), 'Close', 'a message is closed, not cancelled (console-g1-6)');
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
  const invoiceMail = (await api(app.url, astridCookie, 'GET', '/api/outbox?kind=invoice')).body.items[0];
  assert.match(invoiceMail.subject, /: [A-Z]{3} \d{1,3}(,\d{3})*\.\d{2}$/, 'an English message writes its amount in English (console-g2-3)');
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
  await focusSeen(page, 'settings-conflict'); // the view is at the top of the page, Save at its end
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

test('console-f1-2: a refused save of the platform settings takes the person to the field', { timeout: 240000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  for (const width of [1280, 390]) {
    await page.send('Emulation.setDeviceMetricsOverride', { width, height: 844, deviceScaleFactor: 1, mobile: false });
    await open('/settings/platform');
    await settled('Platform settings');
    await fill(page, 'Retry 2', '2');
    await press('Save');
    await focusSeen(page, 'settings-dunning-2');
    await see(page, 'Give three rising numbers of days');
    await fill(page, 'Retry 2', '8');
    await typeInto('#settings-subject-dunning1', 'Faktura {{ukjent}}');
    await press('Save');
    await focusSeen(page, 'settings-subject-dunning1');
    await see(page, 'Unknown variable {{ukjent}}');
    // a text behind its Preview tab is brought forward
    await typeInto('#settings-subject-dunning1', 'Payment reminder');
    await typeInto('#settings-template-dunning2', 'Hello {{nobody}}');
    await page.evaluate(`Array.from(document.querySelectorAll('[role=tab]')).filter(e => e.textContent.trim() === 'Preview')[3].click()`);
    await press('Save');
    await focusSeen(page, 'settings-template-dunning2');
  }
  await page.send('Emulation.clearDeviceMetricsOverride');
});

test('console-f1-4: nobody changes their own role, and a role changed by a colleague is followed at once', { timeout: 240000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await open('/staff');
  await settled('Staff');
  const edit = async (name) => {
    const menu = `Array.from(document.querySelectorAll('main tbody tr')).find(r => r.innerText.includes(${JSON.stringify(name)}))?.querySelector('.klar-table__td--menu button')`;
    await page.wait(`!!${menu}`, `the row of ${name}`);
    await page.evaluate(`${menu}.click()`);
    await press('Edit');
    await page.wait(`!!document.querySelector('#staff-role')`, 'the role');
  };
  await edit('Ingrid Solberg');
  assert.equal(await page.evaluate(`document.querySelector('#staff-role').disabled`), false, 'the role of another person');
  await press('Cancel');
  await page.wait(`!document.querySelector('#staff-role')?.getBoundingClientRect().width`, 'the dialog closed');
  await edit('Astrid Lund');
  assert.equal(await page.evaluate(`document.querySelector('#staff-role').disabled`), true, 'her own role');
  await see(page, 'You cannot change your own role.');
  await press('Cancel');
  // another administrator changes it while the page is open
  const second = { email: 'second.admin@fjordbase.example', password: 'a-long-password-2' };
  assert.equal((await api(app.url, astridCookie, 'POST', '/api/staff', { ...second, name: 'Second Admin', role: 'admin' })).status, 201);
  const other = await sessionCookie(app.url, second);
  const staff = async () => (await api(app.url, other, 'GET', '/api/staff')).body.items.find((s) => s.email === ASTRID.email);
  const change = async (role) => {
    const { id, name, version } = await staff();
    assert.equal((await api(app.url, other, 'PUT', `/api/staff/${id}`, { name, role, version })).status, 200);
  };
  await change('viewer');
  await page.wait(`/Viewer/.test(document.querySelector('header').innerText)`, 'the new role in the header');
  await page.wait(`!document.querySelector('nav a[href="/settings/platform"]') && !document.querySelector('#staff-add')`, 'the menu and the page without what only an administrator may do');
  await change('admin');
  await page.wait(`!!document.querySelector('nav a[href="/settings/platform"]') && !!document.querySelector('#staff-add')`, 'the menu and the page of an administrator');
});

test('console-f3-3: the focus stays on the row menu of a person who is switched off or on, and in the note after it is posted', { timeout: 240000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await open('/staff');
  await settled('Staff');
  const { id } = (await api(app.url, astridCookie, 'GET', '/api/staff')).body.items.find((s) => s.name === 'Silje Haugen');
  const trigger = `staff-rowmenu-${id}-trigger`;
  for (const [item, active] of [['Deactivate', false], ['Reactivate', true]]) {
    await page.click('#' + trigger);
    await press(item);
    await page.wait(`Array.from(document.querySelectorAll('main tbody tr')).find(r => r.innerText.includes('Silje Haugen')).innerText.includes(${JSON.stringify(active ? 'Active' : 'Deactivated')})`, item);
    await focusSeen(page, trigger);
  }
  await open(`/tenants/${tenantId}/notes`);
  await settled('Internal notes');
  await typeInto('#tenant-notes-draft', 'The focus comes back.');
  await press('Post');
  await see(page, 'Note posted');
  await focusSeen(page, 'tenant-notes-draft');
});

test('a person who is switched off, on and off again is off, also when the first answer was lost', { timeout: 240000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await open('/staff');
  await settled('Staff');
  const staff = async (name) => (await api(app.url, astridCookie, 'GET', '/api/staff')).body.items.find((s) => s.name === name);
  const press1 = async (name, item) => {
    await page.click(`#staff-rowmenu-${(await staff(name)).id}-trigger`);
    await press(item);
  };
  const shows = (name, status) => page.wait(`Array.from(document.querySelectorAll('main tbody tr')).find(r => r.innerText.includes(${JSON.stringify(name)})).innerText.includes(${JSON.stringify(status)})`, `${name}: ${status}`);
  const { id } = await staff('Silje Haugen');
  // The answer to the first deactivation reaches the browser and is lost there: the page hears a broken connection.
  await page.evaluate(`(() => { const Real = window.XMLHttpRequest; let left = 1;
    window.XMLHttpRequest = class extends Real {
      constructor() { super(); this.addEventListener('load', (event) => {
        if (left > 0 && this.address === '/api/staff/${id}/deactivate') { left--; event.stopImmediatePropagation(); this.dispatchEvent(new ProgressEvent('error')); } }); }
      open(method, address, ...rest) { this.address = address; super.open(method, address, ...rest); }
    }; })()`);
  await press1('Silje Haugen', 'Deactivate');
  for (let i = 0; i < 100 && (await staff('Silje Haugen')).active; i++) await new Promise((r) => setTimeout(r, 100));
  assert.equal((await staff('Silje Haugen')).active, false, 'the server did it');
  // another row is switched off, and the list is read again
  await press1('Ingrid Solberg', 'Deactivate');
  await shows('Silje Haugen', 'Deactivated');
  await press1('Silje Haugen', 'Reactivate');
  await shows('Silje Haugen', 'Active');
  await press1('Silje Haugen', 'Deactivate');
  await shows('Silje Haugen', 'Deactivated');
  assert.equal((await staff('Silje Haugen')).active, false, 'and the third press was not answered as the first');
  for (const name of ['Silje Haugen', 'Ingrid Solberg']) assert.equal((await api(app.url, astridCookie, 'POST', `/api/staff/${(await staff(name)).id}/reactivate`, {})).status, 200);
});

test('console-f3-1 on Staff: a person someone else changed is compared, and the next save goes through', { timeout: 240000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await open('/staff');
  await settled('Staff');
  const find = async () => (await api(app.url, astridCookie, 'GET', '/api/staff')).body.items.find((s) => s.name.startsWith('Tobias S'));
  const { id, name, version } = await find();
  await page.click(`#staff-rowmenu-${id}-trigger`);
  await press('Edit');
  await page.wait(`!!document.querySelector('#staff-role')`, 'the form');
  assert.equal((await api(app.url, astridCookie, 'PUT', `/api/staff/${id}`, { name, role: 'viewer', version })).status, 200);
  await typeInto('#staff-name', 'Tobias S.');
  await page.click('#staff-save');
  await focusSeen(page, 'staff-conflict');
  await press('Apply resolved values');
  await focusSeen(page, 'staff-save');
  await page.click('#staff-save');
  await page.wait(`!document.querySelector('#staff-role')?.getBoundingClientRect().width`, 'the dialog closed');
  const saved = await find();
  assert.deepEqual([saved.name, saved.role], ['Tobias S.', 'viewer']);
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
