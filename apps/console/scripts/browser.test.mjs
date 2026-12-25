// Browser cases for Console (COMMON 4.3) of slice S2: C1 sign in, C3 route sweep, the Tenants
// list in the address, a 401 on a list, and a member's start. One server and one browser for
// the file; the server runs on port 0 with the small seed and the fixed clock.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, byRole, checkPage, click, fill, focusSeen, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const ASTRID = { email: 'astrid@fjordbase.example', password: 'console-admin-1' };
const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };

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

test('console-f1-9: signing in with nothing filled in leaves the focus in the first field', { timeout: 120000 }, async () => {
  await open('/');
  await page.wait(`!!document.querySelector('#sign-in-submit')`, 'the sign-in card');
  await page.evaluate(`document.querySelector('#sign-in-submit').click()`);
  await focusSeen(page, 'sign-in-email');
  await fill(page, 'Email', ASTRID.email);
  await page.key('Enter');
  await focusSeen(page, 'sign-in-password');
});

test('C1 sign in: a wrong password stays on the form, the right one opens the app', { timeout: 120000 }, async () => {
  await open('/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  assert.deepEqual(await checkPage(page), [], 'the sign-in page passes the page checks');
  await fill(page, 'Email', ASTRID.email);
  await fill(page, 'Password', 'not-the-password');
  await page.key('Enter');
  await page.wait(`document.body.innerText.includes('Could not sign in')`, 'a failure message');
  assert.equal(await page.evaluate(`document.querySelector('input[type=email]').value`), ASTRID.email, 'the email is kept');
  assert.ok(await page.evaluate(`!!document.querySelector('#sign-in')`), 'still on the sign-in form');
  assert.equal(new URL(await page.evaluate('location.href')).pathname, '/', 'no navigation');
  await fill(page, 'Password', ASTRID.password);
  await page.key('Enter');
  await page.wait(`document.body.innerText.includes('Astrid Lund') && !document.querySelector('#sign-in')`, "the shell with the person's name");
  await settled('Dashboard');
  assert.equal(new URL(await page.evaluate('location.href')).pathname, '/', 'the start page of staff is the dashboard');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('a demo user row fills the sign-in form', { timeout: 120000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await open('/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await see(page, 'Customer: Nordlys Energi AS');
  await see(page, 'Fjordbase staff');
  await press('Kari Nordmann');
  assert.equal(await page.evaluate(`document.querySelector('input[type=email]').value`), KARI.email);
  await page.key('Enter');
  await page.wait(`document.body.innerText.includes('Kari Nordmann') && !document.querySelector('#sign-in')`, 'signed in as Kari');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('a member lands on the organisation home, sees only its sidebar and Not found on /tenants', { timeout: 120000 }, async () => {
  await signedInAs(KARI, 'Kari Nordmann');
  const tenantId = (await api(app.url, await sessionCookie(app.url, KARI), 'GET', '/api/session')).body.tenantId;
  await settled('Home');
  assert.equal(await page.evaluate('location.pathname'), '/', '/ is the home of a member');
  assert.equal(await page.evaluate(`document.querySelectorAll('nav a[href="/"]').length`), 1, 'the home entry');
  assert.equal(await page.evaluate(`document.querySelectorAll('nav a[href="/tenants/${tenantId}/members"]').length`), 1, 'the own members entry');
  await visit('/tenants');
  await see(page, 'Not found');
  assert.equal(await page.evaluate(`document.querySelectorAll('nav a[href="/tenants"]').length`), 0, 'no Tenants entry');
  await visit(`/tenants/${tenantId + 1}`);
  await see(page, 'Not found');
  assert.deepEqual(problems(page, /401|403|404|Failed to load resource/), []);
  const r = await api(app.url, await sessionCookie(app.url, KARI), 'GET', '/api/tenants');
  assert.equal(r.status, 403, 'the API refuses a member too');
});

const SWEEP = [
  ['/', 'Dashboard'],
  ['/tenants', 'Tenants'],
  ['/tenants/new', 'New tenant'],
  ['/sign-in', 'Dashboard'],
  ['/settings/profile', 'Profile'],
  ['/settings/appearance', 'Appearance'],
  ['/search?q=nordlys', 'Search'],
  ['/no-such-page', 'Not found'],
];

test('C3 route sweep: every route draws its data and passes the page checks', { timeout: 180000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  const bad = [];
  for (const [path, heading] of SWEEP) {
    await visit(path);
    await settled(heading);
    const text = await page.evaluate('document.body.innerText');
    if (/Something went wrong|could not be loaded|decode/i.test(text)) bad.push(`${path}: an error state is shown`);
    for (const problem of await checkPage(page)) bad.push(`${path}: ${problem}`);
  }
  assert.deepEqual(bad, []);
  await visit('/tenants?search=nordlys');
  const total = (await api(app.url, cookie, 'GET', '/api/tenants?pageSize=1')).body.total;
  assert.ok(total >= 80, 'the small seed has its tenants');
  await see(page, 'Nordlys Energi AS');
  assert.ok(await page.evaluate(`!!${byRole('navigation', '')}`), 'the shell (navigation) is drawn');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('the Tenants list keeps search and sort in the address, and a reload keeps them', { timeout: 180000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await visit('/tenants');
  await settled('Tenants');
  await page.wait(`!!${SEARCH}`, 'the search box');
  await page.evaluate(`${SEARCH}.focus()`);
  await page.send('Input.insertText', { text: 'nordlys' });
  await page.wait(`location.search.includes('search=nordlys')`, 'the search in the address');
  await see(page, 'Nordlys Energi AS');
  // Sort by MRR: the column header is a button; the address carries the sort.
  await press('MRR');
  await page.wait(`location.search.includes('sort=')`, 'the sort in the address');
  const before = await page.evaluate('location.search');
  await page.evaluate('window.__old = true');
  await page.send('Page.reload');
  await page.wait(`!window.__old && document.readyState === 'complete'`, 'the reloaded page');
  await settled('Tenants');
  await see(page, 'Nordlys Energi AS');
  assert.equal(await page.evaluate('location.search'), before, 'a reload keeps the query');
  assert.equal(await page.evaluate(`${SEARCH}.value`), 'nordlys', 'the search box shows it');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('a filter of the bar goes to the server and into the address', { timeout: 180000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  const trial = (await api(app.url, cookie, 'GET', '/api/tenants?status=trial&pageSize=200')).body;
  const other = (await api(app.url, cookie, 'GET', '/api/tenants?status=cancelled&pageSize=200')).body;
  assert.ok(trial.total > 0 && other.total > 0);
  await visit('/tenants?rule=' + encodeURIComponent(JSON.stringify({ type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field: 'status', operator: 'is', values: ['trial'] }] })));
  await settled('Tenants');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(trial.items[0].name)})`, 'a trial tenant');
  assert.ok(!(await page.evaluate('document.body.innerText')).includes(other.items[0].name), 'a cancelled tenant is filtered out');
  assert.match(await page.evaluate('location.search'), /rule=/, 'the filter is in the address');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('a 401 on a list shows sign-in and returns to the same address after sign-in', { timeout: 180000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await visit('/tenants');
  await settled('Tenants');
  await page.send('Network.clearBrowserCookies');
  await page.wait(`!!${SEARCH}`, 'the search box');
  await page.evaluate(`${SEARCH}.focus()`);
  await page.send('Input.insertText', { text: 'vestkyst' });
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await see(page, 'Your session has ended');
  const address = await page.evaluate('location.pathname + location.search');
  assert.match(address, /^\/tenants\?.*search=vestkyst/, 'the address is kept');
  await fill(page, 'Email', ASTRID.email);
  await fill(page, 'Password', ASTRID.password);
  await page.key('Enter');
  await page.wait(`!document.querySelector('#sign-in') && document.body.innerText.includes('Astrid Lund')`, 'signed in again');
  await settled('Tenants');
  assert.equal(await page.evaluate('location.pathname + location.search'), address, 'back at the same address');
  await see(page, 'Vestkyst Logistikk AS');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

const JONAS = { email: 'jonas@fjordbase.example', password: 'console-billing-1' };
const INGRID = { email: 'ingrid@fjordbase.example', password: 'console-support-1' };

// The preferences of a demo user go back to the defaults, so that the next case starts clean.
async function resetPreferences(who) {
  const own = await sessionCookie(app.url, who);
  await api(app.url, own, 'PUT', '/api/preferences', { locale: 'en', mode: 'system', density: 'normal', theme: 'klar', zone: 'browser' });
  await page.evaluate(`localStorage.clear()`).catch(() => {});
}

test('the tenant overview and the Members list draw, check clean and match the API', { timeout: 180000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  const found = (await api(app.url, cookie, 'GET', '/api/tenants?q=nordlys')).body.items[0];
  const nordlys = found.id;
  await visit(`/tenants/${nordlys}`);
  await settled('Nordlys Energi AS');
  await see(page, 'Lifecycle');
  await see(page, 'Active members');
  assert.deepEqual(await checkPage(page), [], 'the overview passes the page checks');
  await visit(`/tenants/${nordlys}/members`);
  await settled('Members');
  const total = (await api(app.url, cookie, 'GET', `/api/tenants/${nordlys}/members?pageSize=1`)).body.total;
  assert.ok(total >= 3, 'Nordlys has its members');
  await see(page, `of ${total}`);
  assert.deepEqual(await checkPage(page), [], 'the members list passes the page checks');
  // C4 on the list of members: the search goes into the address and narrows the rows.
  await page.wait(`!!${SEARCH}`, 'the search box');
  await page.evaluate(`${SEARCH}.focus()`);
  await page.send('Input.insertText', { text: 'ola' });
  await page.wait(`location.search.includes('search=ola')`, 'the search in the address');
  await see(page, 'Ola Hansen');
  await page.wait(`!document.body.innerText.includes('of ${total}')`, 'the list narrowed');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('Profile saves the name and lists the own sessions; Appearance draws', { timeout: 180000 }, async () => {
  await signedInAs(JONAS, 'Jonas Berg');
  await visit('/settings/profile');
  await settled('Profile');
  await see(page, 'This session');
  await fill(page, 'Name', 'Jonas B. Berg');
  await click(page, 'button', 'Save');
  await see(page, 'Saved.');
  await page.wait(`document.body.innerText.includes('Jonas B. Berg')`, 'the new name in the shell');
  assert.deepEqual(await checkPage(page), [], 'the profile passes the page checks');
  await fill(page, 'Name', 'Jonas Berg');
  await click(page, 'button', 'Save');
  await page.wait(`document.body.innerText.includes('Jonas Berg') && !document.body.innerText.includes('Jonas B. Berg')`, 'the name back');
  await visit('/settings/appearance');
  await settled('Appearance');
  assert.deepEqual(await checkPage(page), [], 'appearance passes the page checks');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('C9 Norwegian: a choice in Appearance changes the app, and it stays after a reload and a new sign-in', { timeout: 180000 }, async () => {
  try {
    await signedInAs(JONAS, 'Jonas Berg');
    await visit('/settings/appearance');
    await settled('Appearance');
    await press('Norsk bokmål');
    await settled('Utseende');
    await see(page, 'Tetthet');
    assert.ok(await page.evaluate(`!!${byRole('link', 'Oversikt')}`), 'the navigation is Norwegian');
    await visit('/');
    await settled('Oversikt');
    await see(page, 'Aktive kunder');
    await open('/');
    await settled('Oversikt');
    // signed out, the sign-in page keeps the stored language and the server answers in it
    await page.send('Network.clearBrowserCookies');
    await open('/');
    await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
    await fill(page, 'E-post', JONAS.email);
    await fill(page, 'Passord', 'not-the-password');
    await page.key('Enter');
    await see(page, 'Innloggingen mislyktes');
    await see(page, 'E-posten eller passordet er feil');
    // a new sign-in: the server's preference wins over the empty browser
    await page.evaluate(`localStorage.clear()`);
    await page.send('Network.clearBrowserCookies');
    await open('/');
    await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
    const prefs = (await api(app.url, await sessionCookie(app.url, JONAS), 'GET', '/api/session')).body.preferences;
    assert.equal(prefs.locale, 'nb', 'the server kept the language');
    await signIn(page, app.url, JONAS);
    await settled('Oversikt');
    // a date in Norwegian: the facts of a tenant carry "Opprettet" and a Norwegian month or numeric date
    const nordlys = (await api(app.url, cookie, 'GET', '/api/tenants?q=nordlys')).body.items[0].id;
    await visit(`/tenants/${nordlys}`);
    await settled('Nordlys Energi AS');
    await see(page, 'Opprettet');
    await see(page, 'Aktive medlemmer');
  } finally {
    await resetPreferences(JONAS);
  }
});

test('C10 dark and compact: the choices apply, persist on the server and the page turns dark', { timeout: 180000 }, async () => {
  try {
    await signedInAs(JONAS, 'Jonas Berg');
    await visit('/settings/appearance');
    await settled('Appearance');
    await press('Dark');
    await press('Compact');
    const dark = `(() => { let e = document.elementFromPoint(innerWidth - 40, innerHeight / 2);
      while (e) { const c = getComputedStyle(e).backgroundColor.match(/[\\d.]+/g).map(Number);
        if ((c[3] ?? 1) > 0) return (c[0] + c[1] + c[2]) / 3 < 100; e = e.parentElement; } return false; })()`;
    await page.wait(dark, 'a dark page background');
    const prefs = (await api(app.url, await sessionCookie(app.url, JONAS), 'GET', '/api/session')).body.preferences;
    assert.equal(prefs.mode, 'dark');
    assert.equal(prefs.density, 'compact');
    for (const [path, heading] of [['/', 'Dashboard'], ['/tenants', 'Tenants'], ['/settings/profile', 'Profile']]) {
      await visit(path);
      await settled(heading);
      assert.deepEqual(await checkPage(page), [], `${path} in dark and compact passes the page checks`);
      await page.wait(dark, `${path} stays dark`);
    }
    await open('/');
    await settled('Dashboard');
    await page.wait(dark, 'dark after a reload');
  } finally {
    await resetPreferences(JONAS);
  }
});

test('one click in the user menu switches from Ingrid to Kari and drops every page model', { timeout: 180000 }, async () => {
  await signedInAs(INGRID, 'Ingrid Solberg');
  await visit('/tenants');
  await settled('Tenants');
  await click(page, 'button', 'User menu');
  await press('Switch to Kari Nordmann');
  // the trail of Recent activity may name Ingrid as an author; the shell must not
  await page.wait(`document.body.innerText.includes('Kari Nordmann') && !document.body.innerText.split('Recent activity')[0].includes('Ingrid Solberg')`, 'the shell shows Kari');
  await settled('Home');
  assert.equal(await page.evaluate(`document.querySelectorAll('nav a[href="/tenants"]').length`), 0, 'no staff entry is left');
  assert.ok(!(await page.evaluate('document.body.innerText')).includes('Vestkyst'), 'no row of the Tenants list is left');
  assert.deepEqual(problems(page, /401|403|Failed to load resource/), []);
});

test('with one tile blocked the other three still draw and the failed one retries', { timeout: 180000 }, async () => {
  await page.send('Page.addScriptToEvaluateOnNewDocument', { source: `(() => { window.__block = true; const open = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function (m, u, ...r) { if (window.__block && String(u).includes('/api/dashboard/trials')) u = 'http://127.0.0.1:1/blocked'; return open.call(this, m, u, ...r); }; })()` });
  await signedInAs(ASTRID, 'Astrid Lund');
  await settled('Dashboard');
  await see(page, 'Active tenants');
  await see(page, 'Active members');
  await see(page, 'Pending invitations');
  await see(page, 'Try again');
  const tenants = (await api(app.url, cookie, 'GET', '/api/dashboard/tenants')).body;
  assert.ok((await page.evaluate('document.body.innerText')).includes(String(tenants.active)), 'the tenants tile has its number');
  await page.evaluate('window.__block = false');
  await press('Try again');
  await page.wait(`!document.body.innerText.includes('Try again')`, 'the failed tile to retry');
  await see(page, 'Trials ending');
});

test('C6 Edit tenant: a save on an old version keeps the draft, the merge keeps both changes and saves', { timeout: 180000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  const target = (await api(app.url, cookie, 'GET', '/api/tenants?status=active&country=NO&sort=name&dir=desc&pageSize=1')).body.items[0];
  await visit(`/tenants/${target.id}/edit`);
  await settled('Edit tenant');
  assert.deepEqual(await checkPage(page), [], 'the edit form passes the page checks');
  await fill(page, 'Name', 'Changed In The Browser AS');
  const ingrid = await sessionCookie(app.url, { email: 'ingrid@fjordbase.example', password: 'console-support-1' });
  const theirs = (await api(app.url, ingrid, 'GET', `/api/tenants/${target.id}`)).body;
  const put = await api(app.url, ingrid, 'PUT', `/api/tenants/${target.id}`, { ...theirs, billingEmail: 'moved@billing.example',
    version: theirs.version, tags: theirs.tags, theme: theirs.theme,
    ...Object.fromEntries(Object.keys(theirs).filter(k => !['version', 'name', 'billingEmail', 'country', 'orgNumber', 'vatId', 'addressLine', 'postalCode', 'city', 'timezone', 'tags', 'theme'].includes(k)).map(k => [k, undefined])) });
  assert.equal(put.status, 200, 'the other person saves first');
  await page.evaluate(`document.querySelector('#tenant-save').click()`);
  await focusSeen(page, 'tenant-conflict');
  await see(page, 'unresolved of 2'); // only the fields that differ are listed (name, billing email)
  await see(page, 'moved@billing.example');
  assert.equal(await page.evaluate(`Array.from(document.querySelectorAll('input')).some(e => e.value === 'Changed In The Browser AS')`), true, 'the draft is kept');
  const before = (await api(app.url, cookie, 'GET', `/api/tenants/${target.id}`)).body;
  assert.equal(before.name, theirs.name, 'nothing of the draft was written');
  // each side changed a different field, so the merge resolves by itself: apply, then save again
  await click(page, 'button', 'Apply resolved values');
  await page.wait(`!document.body.innerText.includes('unresolved of 2')`, 'the conflict view to close');
  await page.evaluate(`document.querySelector('#tenant-save').click()`);
  await page.wait(`location.pathname === '/tenants/${target.id}'`, 'the overview after the save');
  const after = (await api(app.url, cookie, 'GET', `/api/tenants/${target.id}`)).body;
  assert.equal(after.name, 'Changed In The Browser AS', 'yours is saved');
  assert.equal(after.billingEmail, 'moved@billing.example', 'theirs is kept');
});

// The newest audit row of a tenant, from the trail of its answer.
async function trailIds(id) {
  return (await api(app.url, cookie, 'GET', `/api/tenants/${id}`)).body.trail.filter(r => r.action === 'tenant.update').map(r => r.id);
}

test('C7 one write: two fast presses on Save, and Enter twice, write one audit row each', { timeout: 180000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  const target = (await api(app.url, cookie, 'GET', '/api/tenants?status=active&sort=name&dir=asc&pageSize=1')).body.items[0];
  for (const [round, how] of [['A', 'click'], ['B', 'enter']]) {
    const before = await trailIds(target.id);
    await visit(`/tenants/${target.id}/edit`);
    await settled('Edit tenant');
    await fill(page, 'City', `Fast Press ${round}`);
    if (how === 'click') {
      await page.evaluate(`(() => { const b = document.querySelector('#tenant-save'); b.click(); b.click(); })()`);
    } else {
      await page.key('Enter');
      await page.key('Enter');
    }
    await page.wait(`location.pathname === '/tenants/${target.id}'`, 'the overview after the save');
    await frames(page);
    const fresh = (await trailIds(target.id)).filter(id => !before.includes(id));
    assert.equal(fresh.length, 1, `round ${round}: one audit row`);
    assert.equal((await api(app.url, cookie, 'GET', `/api/tenants/${target.id}`)).body.city, `Fast Press ${round}`);
  }
});

test('a list is read again when its page is opened again with the same address', { timeout: 180000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  for (const [path, request] of [['/flags', '/api/flags'], ['/invoices', '/api/invoices'], ['/tenants', '/api/tenants'], ['/audit', '/api/audit']]) {
    const asked = () => page.evaluate(`performance.getEntriesByType('resource').filter(e => new URL(e.name).pathname === ${JSON.stringify(request)}).length`);
    await visit(path);
    await page.wait(`document.querySelectorAll('main tbody tr').length > 1`, 'the rows');
    await frames(page);
    assert.equal(await asked(), 1, `${path} asks once`);
    await click(page, 'link', 'Plans');
    await page.wait(`location.pathname === '/plans'`, 'another page');
    await page.evaluate('history.back()');
    await page.wait(`location.pathname === ${JSON.stringify(path)}`, 'the list again');
    await page.wait(`performance.getEntriesByType('resource').filter(e => new URL(e.name).pathname === ${JSON.stringify(request)}).length > 1`, 'the rows to be asked for again');
    await new Promise(r => setTimeout(r, 600));
    assert.equal(await asked(), 2, `${path} asks once more, not for ever`);
  }
});

test('leaving the dirty edit form asks first; Stay keeps the draft, Leave goes', { timeout: 180000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  const target = (await api(app.url, cookie, 'GET', '/api/tenants?status=active&sort=name&dir=asc&pageSize=2')).body.items[1];
  await visit(`/tenants/${target.id}/edit`);
  await settled('Edit tenant');
  await fill(page, 'City', 'Unsaved Draft');
  await press('Cancel');
  await see(page, 'Leave without saving?');
  await press('Stay');
  await page.wait(`!document.body.innerText.includes('Leave without saving?')`, 'the question to close');
  assert.equal(await page.evaluate('location.pathname'), `/tenants/${target.id}/edit`, 'still on the form');
  assert.equal(await page.evaluate(`Array.from(document.querySelectorAll('input')).some(e => e.value === 'Unsaved Draft')`), true, 'the draft is kept');
  await press('Cancel');
  await see(page, 'Leave without saving?');
  await click(page, 'button', 'Leave');
  await page.wait(`location.pathname === '/tenants/${target.id}'`, 'the overview after Leave');
  assert.notEqual((await api(app.url, cookie, 'GET', `/api/tenants/${target.id}`)).body.city, 'Unsaved Draft', 'nothing was written');
});

test('C13 session ended: the next save shows sign-in, and after sign-in the draft is still there', { timeout: 180000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  const target = (await api(app.url, cookie, 'GET', '/api/tenants?status=active&sort=name&dir=asc&pageSize=3')).body.items[2];
  await visit(`/tenants/${target.id}/edit`);
  await settled('Edit tenant');
  await fill(page, 'City', 'Draft Across Sessions');
  await page.send('Network.clearBrowserCookies');
  await page.evaluate(`document.querySelector('#tenant-save').click()`);
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await see(page, 'Your session has ended');
  await fill(page, 'Email', ASTRID.email);
  await fill(page, 'Password', ASTRID.password);
  await page.key('Enter');
  await page.wait(`!document.querySelector('#sign-in') && document.body.innerText.includes('Astrid Lund')`, 'signed in again');
  await settled('Edit tenant');
  assert.equal(await page.evaluate('location.pathname'), `/tenants/${target.id}/edit`, 'the same page');
  assert.equal(await page.evaluate(`Array.from(document.querySelectorAll('input')).some(e => e.value === 'Draft Across Sessions')`), true, 'the draft is still there');
  assert.notEqual((await api(app.url, cookie, 'GET', `/api/tenants/${target.id}`)).body.city, 'Draft Across Sessions', 'nothing was written');
  // leave without saving, so later cases start clean
  await press('Cancel');
  await click(page, 'button', 'Leave');
  await page.wait(`location.pathname === '/tenants/${target.id}'`, 'the overview after Leave');
});

// Clicks the button of the open confirmation dialog whose text starts with `text`.
async function inDialog(text) {
  const target = `Array.from(document.querySelectorAll('[role=alertdialog] button')).find(b => b.textContent.trim().startsWith(${JSON.stringify(text)}) && !b.disabled)`;
  await page.wait(`!!${target}`, `dialog button ${text}`);
  await page.evaluate(`${target}.click()`);
  await frames(page);
}

async function typeInDialog(selector, text) {
  await page.wait(`!!document.querySelector('[role=alertdialog] ${selector}')`, `dialog field ${selector}`);
  await page.evaluate(`document.querySelector('[role=alertdialog] ${selector}').focus()`);
  await page.send('Input.insertText', { text });
  await frames(page);
}

test('lifecycle on the overview: a failure stays in the dialog, reactivate, cancel with the slug typed', { timeout: 180000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  const target = (await api(app.url, cookie, 'GET', '/api/tenants?status=active&sort=name&dir=desc&pageSize=3')).body.items[2];
  const path = `/api/tenants/${target.id}`;
  await visit(`/tenants/${target.id}`);
  await settled(target.name);
  await see(page, 'Recent activity');
  // suspend: the reason is asked; someone else suspends first, so the server's 409 shows in the dialog
  await click(page, 'button', 'Suspend');
  await see(page, `Suspend ${target.name}?`);
  await typeInDialog('textarea', 'Payment overdue for three months');
  const other = await api(app.url, cookie, 'POST', `${path}/transition`, { event: 'suspend', reason: 'Suspended by the test elsewhere' });
  assert.equal(other.status, 200, 'the other suspend');
  await inDialog('Suspend');
  await see(page, 'cannot take that step');
  assert.equal(await page.evaluate(`!!document.querySelector('[role=alertdialog]')`), true, 'the dialog stays open');
  await inDialog('Cancel');
  await page.wait(`!document.querySelector('[role=alertdialog]')`, 'the dialog to close');
  await visit(`/tenants/${target.id}`);
  await settled(target.name);
  await see(page, 'Suspended by Astrid Lund: Suspended by the test elsewhere');
  // reactivate: one step, a plain button
  await click(page, 'button', 'Reactivate');
  await inDialog('Reactivate');
  await page.wait(`!document.querySelector('[role=alertdialog]')`, 'the dialog to close');
  await page.wait(`!document.body.innerText.includes('Suspended by Astrid Lund')`, 'the alert to go');
  assert.equal((await api(app.url, cookie, 'GET', path)).body.status, 'active');
  // cancel: behind the arrow, with a reason and the slug typed
  await click(page, 'button', 'More actions');
  await frames(page);
  await click(page, 'menuitem', 'Cancel');
  await see(page, `Cancel ${target.name}?`);
  await typeInDialog('textarea', 'The customer asked to close the account');
  await typeInDialog('input', target.slug);
  await inDialog('Cancel tenant');
  await page.wait(`!document.querySelector('[role=alertdialog]')`, 'the dialog to close');
  const after = (await api(app.url, cookie, 'GET', path)).body;
  assert.equal(after.status, 'cancelled');
  assert.ok(after.trail.some(r => r.action === 'tenant.cancel'), 'the trail has the cancel');
  await see(page, `closed ${target.name}`);
  assert.equal((await api(app.url, cookie, 'POST', `${path}/transition`, { event: 'restore' })).status, 200, 'restored for later cases');
});

test('C15 CSV: the export link carries the list query and answers text/csv with total + 1 lines', { timeout: 180000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await visit('/tenants?rule=' + encodeURIComponent(JSON.stringify({ type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field: 'status', operator: 'is', values: ['active'] }] })));
  await settled('Tenants');
  await page.wait(`!!document.querySelector('#tenants-export')`, 'the export link');
  const href = await page.evaluate(`document.querySelector('#tenants-export').getAttribute('href')`);
  assert.match(href, /^\/api\/tenants\/export\.csv\?.*status=active/, 'the link has the filter');
  const total = (await api(app.url, cookie, 'GET', '/api/tenants?status=active&pageSize=1')).body.total;
  const [type, text] = await page.evaluate(`fetch(${JSON.stringify(href)}).then(async r => [r.headers.get('content-type'), await r.text()])`);
  assert.match(type, /^text\/csv/);
  assert.equal(text.split('\n').filter(line => line.trim() !== '').length, total + 1, 'a header and one line per tenant');
});


test('console-f2-3: the pages before sign-in follow the device into the dark', { timeout: 180000 }, async () => {
  const lightness = `(() => { const c = getComputedStyle(document.querySelector('.klar-overlay-host') || document.body).backgroundColor.match(/[\\d.]+/g).map(Number); return (c[0] + c[1] + c[2]) / 3; })()`;
  try {
    for (const mode of ['dark', 'light']) {
      await page.send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: mode }] });
      for (const path of ['/', '/invite/nope', '/sso/nordlys']) {
        await page.send('Network.clearBrowserCookies');
        await open(path);
        await page.wait(`document.querySelector('h1,h2')`, `a heading at ${path}`);
        await page.wait(`${lightness} ${mode === 'dark' ? '< 100' : '> 200'}`, `${path} is ${mode}`);
      }
    }
  } finally {
    await page.send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: 'light' }] });
  }
});

test('console-f2-4: the focus stays by the list when its row goes: an own session and a bulk Deactivate', { timeout: 180000 }, async () => {
  await sessionCookie(app.url, INGRID); // a second session to end
  await signedInAs(INGRID, 'Ingrid Solberg');
  await visit('/settings/profile');
  await settled('Profile');
  const menu = `Array.from(document.querySelectorAll('[id^=own-sessions-rowmenu-][id$=-trigger]')).pop()`;
  await page.wait(`!!${menu}`, 'the menu of a session');
  await page.evaluate(`(() => { const e = ${menu}; e.focus(); e.click(); })()`);
  await page.wait(`!!document.querySelector('[role=menuitem]')`, 'the menu');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=menuitem]')).find(e => e.textContent.trim() === 'End').click()`);
  await see(page, 'The session was ended.');
  await focusSeen(page, 'own-sessions-scroll');

  await visit('/tenants/2/members');
  await settled('Members');
  for (const n of [1, 2]) {
    await page.evaluate(`Array.from(document.querySelectorAll('main tbody input[type=checkbox]:not(:disabled)'))[${n}].click()`);
    await frames(page);
  }
  await press('Deactivate');
  const confirm = `Array.from(document.querySelectorAll('[role=dialog] button,[role=alertdialog] button')).filter(e => e.getBoundingClientRect().width > 0 && e.textContent.trim().startsWith('Deactivate')).pop()`;
  await page.wait(`!!${confirm}`, 'the question');
  await page.evaluate(`(() => { const e = ${confirm}; e.focus(); e.click(); })()`);
  await see(page, 'members changed');
  await focusSeen(page, 'members-scroll');
});
