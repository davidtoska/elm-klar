// Browser cases for the Tenants list of Console (COMMON 4.3): saved views, bulk across pages,
// the empty and failed states (C12) and the quick pills. Split from browser.test.mjs to keep
// both files under 600 lines. One server and one browser for the file, on port 0.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, fill, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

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
    stored = (await api(app.url, cookie, 'GET', '/api/saved-views/tenants')).body.own;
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
