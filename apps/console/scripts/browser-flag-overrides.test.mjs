// Browser cases for the flag workflow of Console (S15): J19 "Copy from staging" (the draft holds
// staging's rule, a save with a comment, the History tab has the version, the flag no longer differs),
// a revert from the History tab, and J18 "Features" (a member sees customer flags only; staff add an
// override and the row changes without a reload). One server and one browser for the file.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { driver } from './drive.mjs';
import { api, checkPage, click, fill, frames, see, sessionCookie, signIn, startApp } from './server.mjs';

const MARTE = { email: 'marte@fjordbase.example', password: 'console-engineer-1' };
const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };
const FLAG = '/api/flags/new-export-pipeline/environments/production';

let app;
let page;
let cookie;

const go = driver(() => ({ page, app }));

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  cookie = await sessionCookie(app.url, MARTE);
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function as(user, heading) {
  await page.send('Network.clearBrowserCookies');
  await page.send('Page.navigate', { url: app.url + '/' });
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, user);
  await page.wait(`document.querySelector('h1') && !document.querySelector('#sign-in') `, 'the shell');
}

async function press(expr, what) {
  await page.wait(`!!(${expr})`, what);
  const position = await page.evaluate(`(() => { const e = ${expr}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

async function open(path, heading) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.wait(`!window.__old && document.readyState === 'complete'`, 'the page');
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim() === ${JSON.stringify(heading)}`, `the heading ${heading}`);
  await frames(page);
}

test('J19 copy targeting from staging: the draft holds staging\'s rule, a save with a comment, History has the version, the flag no longer differs', { timeout: 300000 }, async () => {
  await as(MARTE, 'Home');
  const flags = async () => (await api(app.url, cookie, 'GET', '/api/flags?pageSize=100')).body.items;
  assert.equal((await flags()).find(f => f.key === 'new-export-pipeline').differs, true, 'the anchor starts out different');
  const before = (await api(app.url, cookie, 'GET', FLAG)).body;
  const staging = (await api(app.url, cookie, 'GET', FLAG.replace('production', 'staging'))).body;
  await open('/flags/new-export-pipeline', 'New export pipeline');
  await page.wait(`!!document.getElementById('flag-copy-staging')`, 'the copy button');
  assert.deepEqual(await checkPage(page), [], 'the page passes the checks');
  await press(`document.getElementById('flag-copy-staging')`, 'Copy targeting from staging');
  await page.wait(`Array.from(document.querySelectorAll('input')).some(e => e.value === ${JSON.stringify(staging.rules[0].name)})`, 'staging\'s rule in the draft');
  await fill(page, 'Comment', 'Copied from staging');
  await click(page, 'button', 'Save');
  await see(page, `Saved as version ${before.version + 1}`);
  const saved = (await api(app.url, cookie, 'GET', FLAG)).body;
  assert.equal(saved.rules.length, staging.rules.length, 'production has staging\'s rules');
  assert.equal((await flags()).find(f => f.key === 'new-export-pipeline').differs, false, 'the flag no longer differs');
  await click(page, 'tab', 'History');
  await see(page, 'Copied from staging');
  await see(page, `Version ${before.version + 1}`);
});

test('History: Revert to this makes a new version equal to the old one', { timeout: 300000 }, async () => {
  const before = (await api(app.url, cookie, 'GET', FLAG)).body;
  const versions = (await api(app.url, cookie, 'GET', FLAG + '/versions')).body.items;
  const target = versions.find(v => v.n === before.version - 1);
  await open('/flags/new-export-pipeline', 'New export pipeline');
  await click(page, 'tab', 'History');
  await press(`document.getElementById('flag-version-${target.n}-revert')`, `Revert to version ${target.n}`);
  await fill(page, 'Reason', 'Back to the earlier targeting');
  await press(`Array.from(document.querySelectorAll('button')).filter(b => b.textContent.trim() === 'Revert to this').pop()`, 'the dialog\'s confirm');
  await page.wait(`document.body.innerText.includes('Reverted to version ${target.n}')`, 'the toast');
  const now = (await api(app.url, cookie, 'GET', FLAG + '/versions')).body.items;
  assert.equal(now[0].n, before.version + 1, 'a new version');
  assert.deepEqual(now[0].snapshot, target.snapshot, 'its snapshot equals the old one');
});

test('J18 Features: a member sees customer flags only; staff add an override and the row changes without a reload', { timeout: 300000 }, async () => {
  const nordlys = (await api(app.url, cookie, 'GET', '/api/tenants?pageSize=100')).body.items.find(t => t.slug === 'nordlys').id;
  await as(KARI, 'Overview');
  await open(`/tenants/${nordlys}/features`, 'Features');
  await see(page, 'Included in your plan');
  await see(page, 'Not included');
  const text = await page.evaluate('document.body.innerText');
  assert.ok(!text.includes('new-export-pipeline') && !text.includes('New export pipeline'), 'no internal flag on the page');
  assert.deepEqual(await checkPage(page), [], 'the member view passes the checks');
  await as(MARTE, 'Home');
  await open(`/tenants/${nordlys}/features`, 'Features');
  await page.wait(`!!document.getElementById('features-sso-saml-override')`, 'the staff rows');
  assert.ok((await page.evaluate('document.body.innerText')).includes('New export pipeline'), 'staff see internal flags too');
  await page.evaluate('window.__same = true');
  await press(`document.getElementById('features-sso-saml-override')`, 'Add override');
  await fill(page, 'Reason', 'Pilot of single sign-on');
  await press(`Array.from(document.querySelectorAll('button')).filter(b => b.textContent.trim() === 'Add override').pop()`, 'the dialog\'s confirm');
  await page.wait(`(() => { const row = document.getElementById('features-sso-saml-override')?.closest('tr,[role=row]'); return !!row && row.innerText.includes('Override'); })()`, 'the row says Override');
  assert.equal(await page.evaluate('window.__same'), true, 'no reload');
  const tried = (await api(app.url, cookie, 'GET', `/api/flags/sso-saml/environments/production/evaluate?tenant=${nordlys}`)).body;
  assert.equal(tried.evaluation.reason, 'override', '"Try it" now answers override');
});

test('console-r-5: Add override says what is missing and moves to it', { timeout: 300000 }, async () => {
  await as(MARTE, 'Home');
  await open('/flags/new-export-pipeline', 'New export pipeline');
  await go.press('Add override');
  await page.wait(`document.activeElement.id === 'flag-production-override-tenant'`, 'the focus on the tenant');
  await see(page, 'Write a comment of at least 5 characters.');
  assert.deepEqual(await page.evaluate(`['flag-production-override-tenant', 'flag-production-override-comment'].map(id => document.getElementById(id).getAttribute('aria-invalid'))`), ['true', 'true']);
  assert.ok(await page.evaluate(`Array.from(document.querySelectorAll('button')).find(b => b.textContent.trim() === 'Add override').getBoundingClientRect().width < 200`), 'the button has its own width');
});

test('console-r-8: a conflict and the history are in words, not in paths and JSON', { timeout: 300000 }, async () => {
  await as(MARTE, 'Home');
  await open('/flags/new-export-pipeline', 'New export pipeline');
  await go.press('History');
  await go.clickOn(`Array.from(document.querySelectorAll('summary')).find(e => e.textContent.includes('Inspect changes'))`, 'the changes of the newest version');
  await go.quiet();
  const codes = /fallthrough|rollout\[|rules\[|"operator"/;
  assert.match(await go.main(), /Everyone else gets|Rule \d+/);
  assert.doesNotMatch(await go.main(), codes);
  // Marte edits; another person saves first.
  await open('/flags/new-export-pipeline', 'New export pipeline');
  await go.id('flag-production-add-rule');
  const env = (await api(app.url, cookie, 'GET', FLAG)).body;
  const rules = env.rules.map(({ id, name, rule, serve }) => ({ id, name, rule, serve }));
  const split = { rollout: [{ variation: 'on', weight: 35 }, { variation: 'off', weight: 65 }] };
  const other = await api(app.url, cookie, 'PUT', FLAG, { version: env.version, enabled: env.enabled, offVariation: env.offVariation, fallthrough: split, rules, comment: 'Another person was first' });
  assert.equal(other.status, 200, other.text);
  await go.id('flag-production-comment');
  await page.send('Input.insertText', { text: 'My own change' });
  await go.id('flag-production-save');
  await page.wait(`!!document.getElementById('flag-production-conflict')`, 'the conflict');
  const conflict = await page.evaluate(`document.getElementById('flag-production-conflict').innerText`);
  assert.match(conflict, /Everyone else gets[^]*On 35 %, Off 65 %/);
  assert.match(conflict, /Every tenant/);
  assert.doesNotMatch(conflict, codes);
});
