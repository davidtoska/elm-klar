// Browser cases for the Tenants list of Console (COMMON 4.3): saved views, bulk across pages,
// the empty and failed states (C12) and the quick pills. Split from browser.test.mjs to keep
// both files under 600 lines. One server and one browser for the file, on port 0.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, click, fill, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';
import { driver, PEOPLE } from './drive.mjs';

const ASTRID = { email: 'astrid@fjordbase.example', password: 'console-admin-1' };

let app;
let page;
let cookie;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  cookie = await sessionCookie(app.url, ASTRID);
});

after(async () => {
  await page?.close();
  await app?.close();
});

// Waits until the page shows the heading and no loading state is left.
async function settled(heading) {
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loading to end');
  await frames(page);
}

// page.navigate waits for the exact address, but the app rewrites it (`/` to `/tenants`, a
// list adds its query), so load the page and wait for the new document instead (COMMON 4).
async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.wait(`!window.__old && document.readyState === 'complete'`, `the page at ${path} to load`);
}

// The search box of the table (Klar.Table gives it the id <list>-search).

// The search box of the table (Klar.Table gives it the id <list>-search).
const SEARCH = `document.querySelector('input[type=search], input[id$="-search"]')`;

// Clicks the visible button whose text contains `text` (a demo user row starts with the
// initials of its avatar, a column header carries its sort mark).
async function press(text) {
  const target = `Array.from(document.querySelectorAll('button,a,[role=radio],[role=menuitem],label')).find(e => e.getBoundingClientRect().width > 0 && e.textContent.includes(${JSON.stringify(text)}))`;
  await page.wait(`!!${target}`, `button with ${text}`);
  const position = await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

async function visit(path) {
  await open(path);
  await page.wait(`document.querySelector('h1')`, `a heading at ${path}`);
}

async function signedInAs(who, name) {
  await page.send('Network.clearBrowserCookies');
  await open('/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, who);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(name)}) && !document.querySelector('#sign-in')`, 'the shell with the name');
}

const ACTIVE_RULE = '/tenants?rule=' + encodeURIComponent(JSON.stringify({ type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field: 'status', operator: 'is', values: ['active'] }] }));

// Opens the saved views (the button of the wrapper `tenants-views`) and waits for its list.
async function openViews() {
  await page.wait(`!!document.querySelector('#tenants-views button[aria-haspopup=dialog]')`, 'the views button');
  await page.evaluate(`document.querySelector('#tenants-views button[aria-haspopup=dialog]').click()`);
  await page.wait(`!!document.querySelector('#tenants-views-popup .klar-savedviews__item')`, 'the saved views');
  await frames(page);
}

test('saved views: an own view survives reload and a new sign-in; the three shared ones are locked', { timeout: 180000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await visit(ACTIVE_RULE);
  await settled('Tenants');
  await openViews();
  await press('Save current view');
  await fill(page, 'Name of the view', 'Only active');
  await page.key('Enter');
  await page.wait(`document.querySelector('#tenants-views button[aria-haspopup=dialog]').textContent.includes('Only active')`, 'the new view active');
  let stored = [];
  for (let i = 0; i < 50 && !stored.some(v => v.name === 'Only active'); i++) {
    stored = (await api(app.url, cookie, 'GET', '/api/saved-views/tenants')).body.views;
    if (!stored.some(v => v.name === 'Only active')) await new Promise(r => setTimeout(r, 100));
  }
  assert.ok(stored.some(v => v.name === 'Only active'), 'the server keeps the own view');
  await open('/tenants');
  await settled('Tenants');
  await openViews();
  await see(page, 'Only active');
  await signedInAs(ASTRID, 'Astrid Lund');
  await visit('/tenants');
  await settled('Tenants');
  await openViews();
  await see(page, 'Only active');
  const rows = await page.evaluate(`Array.from(document.querySelectorAll('#tenants-views-popup .klar-savedviews__item')).map(li => ({
    name: li.querySelector('.klar-truncate').textContent, shared: li.textContent.includes('Shared'),
    locked: !!li.querySelector('.klar-savedviews__lock'), buttons: li.querySelectorAll('button').length }))`);
  const shared = rows.filter(r => r.shared);
  assert.deepEqual(shared.map(r => r.name), ['Trials', 'Suspended', 'Top MRR']);
  assert.ok(shared.every(r => r.locked && r.buttons === 2), 'a shared view can be applied and made default only');
  const own = rows.find(r => r.name === 'Only active');
  assert.ok(!own.shared && !own.locked && own.buttons > 2, 'the own view can be renamed and deleted');
  assert.deepEqual(problems(page, /401|Failed to load resource|127.0.0.1:1\/blocked/), []);
});

test('the fixed views get their names in the new language while the page is open', { timeout: 180000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await visit('/tenants');
  await settled('Tenants');
  try {
    await page.key('k', 2);
    await page.wait(`!!document.querySelector('[role=dialog]') && document.activeElement?.tagName === 'INPUT'`, 'the palette');
    await page.send('Input.insertText', { text: 'Switch to Norwegian' });
    await page.wait(`document.querySelector('[role=dialog]').innerText.includes('Switch to Norwegian')`, 'the command');
    await page.key('Enter');
    await page.wait(`document.documentElement.lang === 'nb' || document.querySelector('h1').textContent.trim() !== 'Tenants'`, 'the page in Norwegian');
    await openViews();
    await page.wait(`Array.from(document.querySelectorAll('#tenants-views-popup .klar-truncate')).map(e => e.textContent).slice(0, 3).join() === 'Prøveperioder,Suspendert,Høyest MRR'`, 'the names in Norwegian');
  } finally {
    // the server and the browser both keep the choice
    await api(app.url, cookie, 'PUT', '/api/preferences', { locale: 'en' });
    await page.evaluate('localStorage.clear()');
  }
});

test('bulk: select all matching, untick one, add a tag: every matching tenant but that one has it', { timeout: 180000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await visit(ACTIVE_RULE);
  await settled('Tenants');
  await page.wait(`!!document.querySelector('#tenants-select-page')`, 'the page checkbox');
  await page.evaluate(`document.querySelector('#tenants-select-page').click()`);
  await press('matching');
  const skipped = await page.evaluate(`(() => { const box = document.querySelectorAll('tbody input[type=checkbox]')[1]; box.click(); return box.getAttribute('aria-label').replace(/^Select /, ''); })()`);
  await frames(page);
  await page.evaluate(`document.querySelector('#tenants-bulk-tag').focus()`);
  await page.send('Input.insertText', { text: 'bulk-b13' });
  await frames(page);
  await press('Add tag');
  await see(page, 'Changed');
  const all = (await api(app.url, cookie, 'GET', '/api/tenants?status=active&pageSize=200')).body.items;
  assert.ok(all.length > 2);
  for (const t of all) {
    assert.equal(t.tags.includes('bulk-b13'), t.name !== skipped, `${t.name} has the tag unless it was unticked`);
  }
  assert.equal((await api(app.url, cookie, 'GET', '/api/tenants?tag=bulk-b13&pageSize=1')).body.total, all.length - 1, 'no tenant outside the filter got it');
  assert.deepEqual(problems(page, /401|Failed to load resource|127.0.0.1:1\/blocked/), []);
});

test('C12 empty and failed: no hits offers clearing; offline keeps the rows with a retry that works online', { timeout: 180000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await visit('/tenants');
  await settled('Tenants');
  const first = (await api(app.url, cookie, 'GET', '/api/tenants?pageSize=1&sort=name&dir=asc')).body.items[0].name;
  await page.wait(`!!${SEARCH}`, 'the search box');
  await page.evaluate(`${SEARCH}.focus()`);
  await page.send('Input.insertText', { text: 'zzqx-no-such-tenant' });
  await page.wait(`location.search.includes('zzqx')`, 'the search in the address');
  await page.wait(`!document.querySelector('[aria-busy="true"]') && !document.querySelector('tbody tr td .klar-truncate, tbody tr strong')`, 'no rows');
  await press('Clear');
  await page.wait(`!location.search.includes('zzqx')`, 'the search cleared');
  await page.wait(`!!document.querySelector('tbody tr strong')`, 'rows again');
  const shown = await page.evaluate(`document.querySelector('tbody tr strong').textContent`);
  assert.ok(first && shown);
  await page.send('Network.enable');
  await page.send('Network.emulateNetworkConditions', { offline: true, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });
  try {
    await press('MRR');
    await see(page, 'Try again');
    await see(page, shown);
  } finally {
    await page.send('Network.emulateNetworkConditions', { offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });
  }
  await press('Try again');
  await page.wait(`!document.body.innerText.includes('Try again')`, 'the retry to answer');
  assert.match(await page.evaluate('location.search'), /sort=/);
});

test('quick pills: Enterprise filters the list to the enterprise plan', { timeout: 180000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await visit('/tenants');
  await settled('Tenants');
  const total = (await api(app.url, cookie, 'GET', '/api/tenants?plan=enterprise&pageSize=1')).body.total;
  await press('Enterprise');
  await page.wait(`location.search.includes('enterprise')`, 'the pill in the address');
  await page.wait(`document.querySelector('#tenants-filters').innerText.replace(/\\s+/g, ' ').includes('${total} match')`, 'the enterprise count');
});

// A Norwegian organisation number with a valid check digit (mod 11).
function orgNumber(from) {
  for (let n = from; n < from + 1000; n++) {
    const s = String(n);
    const w = [3, 2, 7, 6, 5, 4, 3, 2];
    const sum = w.reduce((a, x, i) => a + x * Number(s[i]), 0);
    const check = (11 - (sum % 11)) % 11;
    if (check !== 10 && Number(s[8]) === check) return s;
  }
  throw new Error('no organisation number');
}

// Picks an option of a Select: open its combobox, click the option.
async function choose(label, text) {
  await click(page, 'combobox', label);
  await click(page, 'option', text);
  await frames(page);
}

// Clicks a button inside the open dialog (the page behind it has buttons of the same name).
async function pressInDialog(text) {
  const target = `Array.from(document.querySelectorAll('[role=dialog] button, [role=alertdialog] button, dialog button')).find(e => e.textContent.trim() === ${JSON.stringify(text)})`;
  await page.wait(`!!${target}`, `dialog button ${text}`);
  await page.evaluate(`${target}.click()`);
  await frames(page);
}

test('C5 New tenant wizard: empty form, a taken slug lands on step 1, success creates the tenant and one owner invitation', { timeout: 240000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await visit('/tenants/new');
  await settled('New tenant');
  // Empty: Next shows the summary and the field messages and stays on step 1.
  await press('Next');
  await page.wait(`document.querySelectorAll('[aria-invalid=true]').length >= 3`, 'field messages on the empty step');
  assert.ok(await page.evaluate(`!!document.querySelector('#new-tenant-name, input[id$="-name"]')`), 'still on the organisation step');
  // A slug that is taken: the check answers while typing and the message names the way out.
  await fill(page, 'Name', 'Nordlys Duplicate AS');
  await fill(page, 'Short name', 'nordlys');
  await see(page, 'This short name is taken');
  await fill(page, 'Short name', 'c5-fjellvik');
  await page.wait(`!document.body.innerText.includes('Checking')`, 'the slug check to answer');
  await choose('Country', 'Norway');
  await fill(page, 'Organisation number', orgNumber(912345670));
  await fill(page, 'Street address', 'Storgata 1');
  await fill(page, 'Postal code', '0155');
  await fill(page, 'City', 'Oslo');
  await press('Next');
  await see(page, 'Step 2 of 4');
  await press('Starter');
  await press('Next');
  await see(page, 'Step 3 of 4');
  await fill(page, 'Owner name', 'Eva Fjell');
  await fill(page, 'Owner email', 'eva@c5-fjellvik.example');
  await press('Next');
  await see(page, 'Step 4 of 4');
  await see(page, 'Plan price');
  await see(page, 'First invoice'); // comes with the server's answer and moves the button down
  await press('Create tenant');
  await see(page, 'is created');
  const found = (await api(app.url, cookie, 'GET', '/api/tenants?q=c5-fjellvik&pageSize=5')).body;
  assert.equal(found.total, 1, 'the tenant is in the list');
  const made = (await api(app.url, cookie, 'GET', `/api/tenants/${found.items[0].id}`)).body;
  assert.equal(made.counts.pendingInvitations, 1, 'one pending owner invitation');
  assert.equal(made.currency, 'NOK');
  const link = await page.evaluate(`document.querySelector('#new-tenant-link').value`);
  assert.ok(link.startsWith(`${app.url}/invite/`), `a whole address to send: ${link}`);
  assert.deepEqual(problems(page, /401|Failed to load resource|127.0.0.1:1\/blocked/), []);
});

test('Member page: a role change shows Undo and Undo restores the role; the last Owner cannot be deactivated', { timeout: 240000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  const nordlys = (await api(app.url, cookie, 'GET', '/api/tenants?q=nordlys&pageSize=5')).body.items.find(t => t.slug === 'nordlys');
  const people = (await api(app.url, cookie, 'GET', `/api/tenants/${nordlys.id}/members?pageSize=100`)).body.items;
  const emma = people.find(m => m.email === 'emma@nordlys.example');
  const kari = people.find(m => m.email === 'kari@nordlys.example');
  await visit(`/tenants/${nordlys.id}/members/${emma.id}`);
  await settled('Emma Dahl');
  await choose('Role', 'Developer');
  await see(page, 'is now Developer');
  let now = (await api(app.url, cookie, 'GET', `/api/tenants/${nordlys.id}/members/${emma.id}`)).body.member;
  assert.equal(now.roleName, 'Developer', 'the API has the new role');
  await press('Undo');
  await see(page, 'The previous role is back');
  now = (await api(app.url, cookie, 'GET', `/api/tenants/${nordlys.id}/members/${emma.id}`)).body.member;
  assert.equal(now.roleId, emma.roleId, 'Undo restored the role and the API agrees');
  await visit(`/tenants/${nordlys.id}/members/${kari.id}`);
  await settled('Kari Nordmann');
  await press('Deactivate');
  await pressInDialog('Deactivate');
  await see(page, 'last active Owner');
  assert.equal((await api(app.url, cookie, 'GET', `/api/tenants/${nordlys.id}/members/${kari.id}`)).body.member.active, true, 'still active');
});

test('Members bulk bar: Set role and Deactivate act on the ticked members, the last Owner is skipped and reported, the API agrees', { timeout: 240000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  const nordlys = (await api(app.url, cookie, 'GET', '/api/tenants?q=nordlys&pageSize=5')).body.items.find(t => t.slug === 'nordlys');
  const list = async () => (await api(app.url, cookie, 'GET', `/api/tenants/${nordlys.id}/members?pageSize=200`)).body.items;
  const before = await list();
  const kari = before.find(m => m.email === 'kari@nordlys.example');
  assert.equal(kari.roleName, 'Owner');
  // The search box is replaced by the bulk bar while rows are ticked, so the page is ticked
  // whole and every row but the three is unticked again.
  await visit(`/tenants/${nordlys.id}/members?size=100`);
  await settled('Members');
  let others = [];
  const pick = async () => {
    await page.wait(`!!document.querySelector('#members-select-page')`, 'the page checkbox');
    await page.evaluate(`document.querySelector('#members-select-page').click()`);
    await frames(page);
    // Kari plus the first two other rows of the page stay ticked.
    const kept = await page.evaluate(`(() => { const names = []; const kari = ${JSON.stringify(kari.name)};
      for (const box of document.querySelectorAll('tbody input[type=checkbox]')) {
        const name = box.getAttribute('aria-label').replace(/^Select /, '');
        if (name === kari || (names.length < 2 && name !== kari)) { if (name !== kari) names.push(name); } else box.click();
      } return names; })()`);
    assert.equal(kept.length, 2, 'two other members on the page');
    others = kept.map(name => before.find(m => m.name === name));
    assert.ok(others.every(m => m && m.roleName !== 'Owner' && m.roleName !== 'Auditor' && m.active), 'two active non-Owners');
    await frames(page);
  };
  await pick();
  await see(page, '3 selected');
  // Set role: Kari is the last Owner and is skipped, the other two change.
  await choose('Role for the chosen members', 'Auditor');
  await press('Set role');
  await see(page, '2 of 3 members changed');
  await see(page, '1 skipped (the last Owner or yourself)');
  let now = await list();
  assert.equal(now.find(m => m.id === kari.id).roleName, 'Owner', 'the last Owner keeps the role');
  for (const m of others) assert.equal(now.find(x => x.id === m.id).roleName, 'Auditor');
  // Deactivate: the same three again; the first action cleared the ticks.
  await pick();
  await see(page, '3 selected');
  await press('Deactivate');
  assert.match(await go.dialog(), /Deactivate 3 members\?/, 'it is asked first, with the number');
  await page.key('Escape');
  await go.noDialog();
  assert.ok((await list()).filter(m => others.some(o => o.id === m.id)).every(m => m.active), 'Escape changes nobody');
  await see(page, '3 selected');
  await press('Deactivate');
  await pressInDialog('Deactivate');
  await see(page, '2 of 3 members changed');
  now = await list();
  assert.equal(now.find(m => m.id === kari.id).active, true, 'the last Owner is still active');
  for (const m of others) assert.equal(now.find(x => x.id === m.id).active, false);
  assert.deepEqual(problems(page, /401|Failed to load resource|127.0.0.1:1\/blocked/), []);
});

const go = driver(() => ({ page, app }));

test('console-1-3, 1-14, 1-11: a tenant opens every page the role reads, each says whose it is', { timeout: 300000 }, async () => {
  // wide enough for the side menu to stand open
  await page.send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 900, deviceScaleFactor: 1, mobile: false });
  await go.as('ingrid');
  await go.open('/tenants');
  const id = (await go.api(await sessionCookie(app.url, PEOPLE.ingrid), 'GET', '/api/tenants?q=nordlys&pageSize=50')).body.items.find((t) => t.slug === 'nordlys').id;
  await go.open(`/tenants/${id}`);
  const links = await page.evaluate(`Array.from(document.querySelectorAll('nav a')).map(a => a.getAttribute('href'))`);
  for (const part of ['members', 'invitations', 'api-keys', 'api-requests', 'webhooks', 'usage', 'billing', 'features', 'roles', 'security', 'notes'])
    assert.ok(links.includes(`/tenants/${id}/${part}`), `the side menu has ${part}: ${links.join(' ')}`);
  for (const part of ['members', 'billing', 'api-keys', 'security', 'usage', 'webhooks', 'notes']) {
    await go.clickOn(`document.querySelector('nav a[href="/tenants/${id}/${part}"]')`, `the link ${part}`);
    await page.wait(`location.pathname === '/tenants/${id}/${part}' && document.title.includes('Nordlys Energi AS') && document.querySelector('main').innerText.includes('Nordlys Energi AS')`, `${part} with the name of the tenant`);
    await go.quiet();
  }
  await go.open(`/tenants/${id}/members?q=deaktivert`);
  await see(page, 'Dag Deaktivert');
  assert.match(await go.main(), /Never/, 'a member who never signed in');
  assert.doesNotMatch(await go.main(), /1970/);
});

test('console-1-1: two notes on two tenants in one page load are both written', { timeout: 300000 }, async () => {
  // tall enough that the toast of the first note does not lie over the button for the second
  await page.send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 900, deviceScaleFactor: 1, mobile: false });
  const cookie = await sessionCookie(app.url, PEOPLE.ingrid);
  const two = (await go.api(cookie, 'GET', '/api/tenants?status=active&pageSize=2')).body.items;
  await go.as('ingrid');
  await go.open('/tenants');
  for (const tenant of two) {
    await go.visit(`/tenants/${tenant.id}/notes`);
    const text = `note for ${tenant.slug}`;
    await page.wait(`document.title.includes(${JSON.stringify(tenant.name)}) && !!document.querySelector('main textarea')`, `the note field of ${tenant.name}`);
    await go.quiet();
    await page.evaluate(`document.querySelector('main textarea').focus()`);
    await page.send('Input.insertText', { text });
    await go.press('Post comment');
    await page.wait(`Array.from(document.querySelectorAll('main p,main div')).some(e => e.textContent.trim() === ${JSON.stringify(text)})`, `the note ${text}`);
    const saved = (await go.api(cookie, 'GET', `/api/tenants/${tenant.id}/notes`)).text;
    assert.ok(saved.includes(text), `${text} is saved`);
  }
});

test('console-r-3: a tenant that waits for deletion is restored from its page', { timeout: 300000 }, async () => {
  const waiting = (await go.api(cookie, 'GET', '/api/tenants?status=pendingDeletion&pageSize=1')).body.items[0];
  await go.as('astrid');
  await go.open(`/tenants/${waiting.id}`);
  assert.doesNotMatch(await go.main(), /Terminal/);
  await go.id('tenant-transition');
  assert.match(await go.dialog(), new RegExp(`Restore ${waiting.name.replace(/[^\w ]/g, '.')}`));
  await go.press('Restore');
  await go.noDialog();
  await page.wait(`!document.getElementById('tenant-transition')`, 'an active tenant');
  assert.equal((await go.api(cookie, 'GET', `/api/tenants/${waiting.id}`)).body.status, 'active');
});

test('console-r-9: a member without a bulk action has no boxes to tick', { timeout: 300000 }, async () => {
  const nordlys = (await go.api(cookie, 'GET', '/api/tenants?q=nordlys&pageSize=5')).body.items.find(t => t.slug === 'nordlys').id;
  const boxes = `[document.querySelectorAll('main tbody tr').length > 1, document.querySelectorAll('main table input[type=checkbox]').length]`;
  await go.as('emma');
  await go.open(`/tenants/${nordlys}/members`);
  assert.deepEqual(await page.evaluate(boxes), [true, 0]);
  await go.as('kari');
  await go.open(`/tenants/${nordlys}/members`);
  assert.ok((await page.evaluate(boxes))[1] > 1, 'the Owner has them');
});

const INGRID = { email: 'ingrid@fjordbase.example', password: 'console-support-1' };
const viewsOf = async who => (await api(app.url, who, 'GET', '/api/saved-views/tenants')).body.views;
const listed = async () => { await openViews(); return page.evaluate(`document.querySelector('#tenants-views-popup').innerText`); };

// Signs in on the sign-in page that is on the screen, without a new document.
async function signInHere({ email, password }, name) {
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await fill(page, 'Email', email);
  await fill(page, 'Password', password);
  await page.key('Enter');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(name)}) && !document.querySelector('#sign-in')`, 'the shell with the name');
}

async function toTenants() {
  await click(page, 'link', 'Tenants');
  await settled('Tenants');
}

async function saveView(name) {
  await openViews();
  await press('Save current view');
  await fill(page, 'Name of the view', name);
  await page.key('Enter');
  await page.wait(`document.querySelector('#tenants-views button[aria-haspopup=dialog]').textContent.includes(${JSON.stringify(name)})`, 'the new view active');
}

async function stored(who, names) {
  for (let i = 0; i < 50 && (await viewsOf(who)).length !== names.length; i++) await new Promise(r => setTimeout(r, 100));
  assert.deepEqual((await viewsOf(who)).map(v => v.name), names);
}

// Stores one view for each of the two, made in the page itself so that it has the form the client writes.
async function oneViewEach() {
  const cookies = [];
  for (const [user, name, view] of [[ASTRID, 'Astrid Lund', 'Astrids view'], [INGRID, 'Ingrid Solberg', 'Ingrids view']]) {
    const own = await sessionCookie(app.url, user);
    await api(app.url, own, 'PUT', '/api/saved-views/tenants', { views: [] });
    await signedInAs(user, name);
    await visit(ACTIVE_RULE);
    await settled('Tenants');
    await saveView(view);
    await stored(own, [view]);
    cookies.push(own);
  }
  return cookies;
}

async function ingridsViewsAreHerOwn([astrids, ingrids], added) {
  const text = await listed();
  assert.ok(text.includes('Ingrids view') && !text.includes('Astrids view'), text);
  await page.key('Escape');
  await saveView(added);
  await stored(ingrids, ['Ingrids view', added]);
  await stored(astrids, ['Astrids view']);
}

test('another person who signs in after a session that ended gets their own saved views, and saves only those', { timeout: 240000 }, async () => {
  const cookies = await oneViewEach();
  await signedInAs(ASTRID, 'Astrid Lund');
  await toTenants();
  assert.ok((await listed()).includes('Astrids view'));
  await page.key('Escape');
  await page.send('Network.clearBrowserCookies');
  await click(page, 'link', 'Invoices');
  await see(page, 'Your session has ended');
  await signInHere(INGRID, 'Ingrid Solberg');
  await toTenants();
  await ingridsViewsAreHerOwn(cookies, 'After the end');
});

// The page hears the first answer to this only when the test lets it go.
const holdFirst = what => page.evaluate(`(() => {
    window.__held = [];
    const open = XMLHttpRequest.prototype.open, listen = XMLHttpRequest.prototype.addEventListener;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.asked = method + ' ' + url; return open.call(this, method, url, ...rest); };
    let first = null;
    XMLHttpRequest.prototype.addEventListener = function (type, heard, ...rest) {
      return listen.call(this, type, type !== 'load' ? heard : event => {
        if (String(this.asked).startsWith(${JSON.stringify(what)}) && (first ??= this) === this) window.__held.push(() => heard.call(this, event));
        else heard.call(this, event);
      }, ...rest);
    };
  })()`);
const letGo = async () => {
  await page.evaluate('window.__held.forEach(hear => hear())');
  await frames(page);
};

test('an answer that was asked for before the sign-out does not reach the next person', { timeout: 240000 }, async () => {
  const cookies = await oneViewEach();
  await signedInAs(ASTRID, 'Astrid Lund');
  await holdFirst('GET /api/saved-views/tenants');
  await click(page, 'link', 'Tenants');
  await page.wait('window.__held.length === 1', 'the held answer');
  await click(page, 'button', 'User menu');
  await click(page, 'menuitem', 'Sign out');
  await signInHere(INGRID, 'Ingrid Solberg');
  await toTenants();
  assert.ok((await listed()).includes('Ingrids view'));
  await page.key('Escape');
  await letGo();
  await ingridsViewsAreHerOwn(cookies, 'After the sign-out');
});

test('a 401 of a session that ended does not end the next one of the same person', { timeout: 240000 }, async () => {
  await oneViewEach();
  await signedInAs(ASTRID, 'Astrid Lund');
  await holdFirst('GET /api/saved-views/tenants');
  await page.send('Network.clearBrowserCookies');
  await click(page, 'link', 'Tenants');
  await see(page, 'Your session has ended');
  await page.wait('window.__held.length === 1', 'the held 401');
  await signInHere(ASTRID, 'Astrid Lund');
  await letGo();
  await toTenants();
  assert.ok((await listed()).includes('Astrids view'));
  await page.key('Escape');
});

test('the late answer to a sign-out does not throw out the one who has signed in since', { timeout: 240000 }, async () => {
  for (const [next, name] of [[ASTRID, 'Astrid Lund'], [INGRID, 'Ingrid Solberg']]) {
    await signedInAs(ASTRID, 'Astrid Lund');
    await holdFirst('DELETE /api/session');
    await click(page, 'button', 'User menu');
    await click(page, 'menuitem', 'Sign out');
    await page.wait('window.__held.length === 1', 'the held answer to the sign-out');
    // the page hears that the session is over from another request first
    await click(page, 'link', 'Tenants');
    await see(page, 'Your session has ended');
    await signInHere(next, name);
    await letGo();
    await toTenants();
    assert.equal(await page.evaluate(`!!document.querySelector('input[type=password]')`), false, name + ' is still signed in');
  }
});

test('an edit whose save was on its way when the session ended can be saved after the sign-in', { timeout: 240000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  const tenant = (await api(app.url, cookie, 'GET', '/api/tenants?q=nordlys&pageSize=5')).body.items.find(t => t.slug === 'nordlys');
  await visit(`/tenants/${tenant.id}/edit`);
  await page.wait(`!!document.querySelector('#tenant-save')`, 'the form');
  await fill(page, 'City', 'Nesodden');
  await holdFirst('PUT /api/tenants/' + tenant.id);
  await page.send('Network.clearBrowserCookies');
  await page.evaluate(`document.querySelector('#tenant-save').click()`);
  await page.wait('window.__held.length === 1', 'the held 401 of the save');
  await page.wait(`document.body.innerText.includes('Your session has ended')`, 'the poll says that the session is over', 60000);
  await signInHere(ASTRID, 'Astrid Lund');
  await letGo();
  await page.wait(`!!document.querySelector('#tenant-save')`, 'the form');
  assert.equal(await page.evaluate(`[...document.querySelectorAll('label')].find(l => l.textContent.trim().startsWith('City')).control.value`), 'Nesodden');
  await page.evaluate(`document.querySelector('#tenant-save').click()`);
  await page.wait(`location.pathname === '/tenants/${tenant.id}'`, 'the save');
  assert.equal((await api(app.url, cookie, 'GET', `/api/tenants/${tenant.id}`)).body.city, 'Nesodden');
});
