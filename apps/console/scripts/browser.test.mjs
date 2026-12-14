// Browser cases for Console (COMMON 4.3) of slice S2: C1 sign in, C3 route sweep, the Tenants
// list in the address, a 401 on a list, and a member's start. One server and one browser for
// the file; the server runs on port 0 with the small seed and the fixed clock.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, byRole, checkPage, fill, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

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
  const target = `Array.from(document.querySelectorAll('button')).find(e => e.getBoundingClientRect().width > 0 && e.textContent.includes(${JSON.stringify(text)}))`;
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
  await settled('Tenants');
  assert.equal(new URL(await page.evaluate('location.href')).pathname, '/tenants', 'the start page of staff is Tenants');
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

test('a member has an empty sidebar and Not found on /tenants', { timeout: 120000 }, async () => {
  await signedInAs(KARI, 'Kari Nordmann');
  await visit('/tenants');
  await see(page, 'Not found');
  assert.equal(await page.evaluate(`document.querySelectorAll('nav a[href="/tenants"]').length`), 0, 'no Tenants entry');
  assert.deepEqual(problems(page, /401|403|404|Failed to load resource/), []);
  const r = await api(app.url, await sessionCookie(app.url, KARI), 'GET', '/api/tenants');
  assert.equal(r.status, 403, 'the API refuses a member too');
});

const SWEEP = [
  ['/', 'Tenants'],
  ['/tenants', 'Tenants'],
  ['/sign-in', 'Tenants'],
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
