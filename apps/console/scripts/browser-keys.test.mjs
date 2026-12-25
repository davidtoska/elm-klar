// Browser cases for the API keys of Console (COMMON 4.3), slice S11: J4 a key is shown once and
// then gone, Check a key recognises it, J5 rotate and revoke, Emma has no write control. One server
// and one browser for the file, on port 0.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, fill, frames, see, sessionCookie, signIn, startApp } from './server.mjs';
import { driver } from './drive.mjs';

const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };

let app;
let page;
let cookie;
let tenantId;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  cookie = await sessionCookie(app.url, KARI);
  tenantId = (await api(app.url, cookie, 'GET', '/api/session')).body.tenantId;
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function settled(heading) {
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loading to end');
  await frames(page);
}

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.wait(`!window.__old && document.readyState === 'complete'`, `the page at ${path} to load`);
}

async function press(text) {
  const target = `Array.from(document.querySelectorAll('button,a,[role=radio],[role=menuitem],label')).find(e => e.getBoundingClientRect().width > 0 && e.textContent.includes(${JSON.stringify(text)}))`;
  await page.wait(`!!${target}`, `button with ${text}`);
  const position = await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

async function signedInAsKari() {
  await page.send('Network.clearBrowserCookies');
  await open('/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, KARI);
  await page.wait(`document.body.innerText.includes('Kari Nordmann') && !document.querySelector('#sign-in')`, 'the shell with the name');
}


const keysUrl = () => `/api/tenants/${tenantId}/api-keys`;

test('J4 key once: the list never shows the secret, and Check a key recognises it', { timeout: 240000 }, async () => {
  await signedInAsKari();
  const made = (await api(app.url, cookie, 'POST', keysUrl(), { name: 'J4 key', env: 'live', scopes: ['documents.read'], ipAllowlist: [], expiresInDays: 30 }));
  assert.equal(made.status, 201);
  const secret = made.body.secret;
  await open(`/tenants/${tenantId}/api-keys`);
  await settled('API keys');
  assert.deepEqual(await checkPage(page), [], 'the list passes the page checks');
  await see(page, 'J4 key');
  assert.ok(!(await page.evaluate('document.documentElement.outerHTML')).includes(secret), 'the secret is nowhere in the page');
  await press('Check a key');
  await page.wait(`!!document.querySelector('#api-key-check-value')`, 'the check field');
  await page.evaluate(`document.querySelector('#api-key-check-value').focus()`);
  await page.send('Input.insertText', { text: secret });
  await page.evaluate("document.querySelector('#api-key-check-run').click()");
  await frames(page);
  await see(page, 'This is J4 key');
});

test('J5 rotate and revoke: the old key rotates, the name is typed to revoke, Emma sees no write control', { timeout: 240000 }, async () => {
  await signedInAsKari();
  await open(`/tenants/${tenantId}/api-keys`);
  await settled('API keys');
  const before = (await api(app.url, cookie, 'GET', keysUrl())).body;
  const target = before.items.find((k) => k.name === 'J4 key');
  const rotated = await api(app.url, cookie, 'POST', `${keysUrl()}/${target.id}/rotate`, { graceHours: 24, version: target.version });
  assert.equal(rotated.status, 201);
  await open(`/tenants/${tenantId}/api-keys`);
  await settled('API keys');
  await see(page, 'Rotating');
  const revoked = await api(app.url, cookie, 'POST', `${keysUrl()}/${rotated.body.key.id}/revoke`, { confirm: 'wrong' });
  assert.equal(revoked.status, 422, 'revoke needs the name');
  await page.send('Network.clearBrowserCookies');
  const emma = await sessionCookie(app.url, { email: 'emma@nordlys.example', password: 'console-member-1' });
  assert.equal((await api(app.url, emma, 'POST', keysUrl(), { name: 'x' })).status, 403);
});

test('J4 typing the form: create a key, the secret is shown once, Done waits for the box, a reload shows no secret', { timeout: 240000 }, async () => {
  await signedInAsKari();
  await open(`/tenants/${tenantId}/api-keys/new`);
  await page.wait(`!!document.querySelector('#api-key-name')`, 'the form');
  assert.deepEqual(await checkPage(page), [], 'the form passes the page checks');
  // the expiry is a date field that starts 90 days ahead and can be cleared
  const expiry = await page.evaluate(`(() => { const e = Array.from(document.querySelectorAll('input')).find(i => /Expires/.test((i.labels && i.labels[0] && i.labels[0].textContent) || '')); return e ? e.value : null; })()`);
  assert.match(expiry, /^\d{4}-\d{2}-\d{2}$/, 'the expiry field holds a date');
  await fill(page, 'Name', 'Typed key');
  await press('Create key');
  await see(page, 'The form has 1 error');
  const scope = `Array.from(document.querySelectorAll('[role=combobox],input')).find(e => /Scopes/.test((e.labels && e.labels[0] && e.labels[0].textContent) || e.getAttribute('aria-label') || ''))`;
  await page.wait(`!!${scope}`, 'the scopes field');
  await click(page, 'combobox', 'Scopes').catch(() => {});
  await page.evaluate(`${scope}.focus()`);
  await page.key('ArrowDown');
  await frames(page);
  const option = `Array.from(document.querySelectorAll('[role=option]')).find(o => o.textContent.includes('documents.read'))`;
  await page.wait(`!!${option}`, 'the documents.read option');
  await page.evaluate(`${option}.click()`);
  await frames(page);
  await page.key('Escape');
  await press('Create key');
  await page.wait(`!!document.querySelector('#api-key-created')`, 'the secret page');
  const secret = await page.evaluate(`(() => { const e = document.querySelector('#api-key-secret-code'); return (e && e.textContent) || ''; })()`);
  assert.match(secret, /^ck_/, 'the secret is shown');
  assert.equal(await page.evaluate('document.activeElement.id'), 'api-key-secret-head', 'the focus is on the warning (console-2-18)');
  assert.equal(await page.evaluate(`document.querySelector('#api-key-done').hasAttribute('disabled') || document.querySelector('#api-key-done').getAttribute('aria-disabled') === 'true'`), true, 'Done waits for the box');
  await page.evaluate(`document.querySelector('#api-key-stored').click()`);
  await frames(page);
  assert.equal(await page.evaluate(`document.querySelector('#api-key-done').hasAttribute('disabled')`), false);
  await open(`/tenants/${tenantId}/api-keys`);
  await settled('API keys');
  await see(page, 'Typed key');
  // the day that was chosen, not the instant it ends in another zone (console-2-15)
  assert.ok((await page.evaluate(`Array.from(document.querySelectorAll('tr')).find(r => r.textContent.includes('Typed key')).innerText`)).includes(expiry), `the list shows ${expiry}`);
  assert.ok(!(await page.evaluate('document.documentElement.outerHTML')).includes(secret), 'after a reload the secret is nowhere in the page');
  await press('Check a key');
  await page.wait(`!!document.querySelector('#api-key-check-value')`, 'the check field');
  await page.evaluate(`document.querySelector('#api-key-check-value').focus()`);
  await page.send('Input.insertText', { text: secret });
  await page.evaluate("document.querySelector('#api-key-check-run').click()");
  await frames(page);
  await see(page, 'This is Typed key');
});

test('a lost answer: pressing Create again makes no second key and says that the secret is gone', { timeout: 240000 }, async () => {
  await signedInAsKari();
  await open(`/tenants/${tenantId}/api-keys/new`);
  await page.wait(`!!document.querySelector('#api-key-name')`, 'the form');
  await fill(page, 'Name', 'Lost answer');
  const scope = `Array.from(document.querySelectorAll('[role=combobox],input')).find(e => /Scopes/.test((e.labels && e.labels[0] && e.labels[0].textContent) || e.getAttribute('aria-label') || ''))`;
  await page.evaluate(`${scope}.focus()`);
  await page.key('ArrowDown');
  const option = `Array.from(document.querySelectorAll('[role=option]')).find(o => o.textContent.includes('documents.read'))`;
  await page.wait(`!!${option}`, 'the documents.read option');
  await page.evaluate(`${option}.click()`);
  await frames(page);
  await page.key('Escape');
  // The first create reaches the server, but the page gets a network error instead of the answer.
  await page.evaluate(`(() => {
    const proto = XMLHttpRequest.prototype, { open, send, setRequestHeader } = proto;
    proto.open = function (m, u, ...r) { this.__call = { m, u, h: {} }; return open.call(this, m, u, ...r); };
    proto.setRequestHeader = function (k, v) { this.__call.h[k] = v; return setRequestHeader.call(this, k, v); };
    proto.send = function (body) {
      const { m, u, h } = this.__call;
      if (window.__lost || m !== 'POST' || !u.endsWith('/api-keys')) return send.call(this, body);
      fetch(u, { method: m, headers: { 'Content-Type': 'application/json', ...h }, body }).then(r => { window.__lost = r.status; this.dispatchEvent(new ProgressEvent('error')); });
    };
  })()`);
  await press('Create key');
  await page.wait('window.__lost', 'the first create to reach the server');
  assert.equal(await page.evaluate('window.__lost'), 201);
  await frames(page);
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'the form to take the failure');
  await press('Create key');
  await see(page, 'the answer with its secret never arrived');
  await see(page, 'Revoke the new key');
  const items = (await api(app.url, cookie, 'GET', keysUrl())).body.items.filter((k) => k.name === 'Lost answer');
  assert.equal(items.length, 1, 'one key was made');
});

test('the key drawer shows facts, scopes and trail', { timeout: 240000 }, async () => {
  await signedInAsKari();
  await open(`/tenants/${tenantId}/api-keys`);
  await settled('API keys');
  await page.wait(`!!Array.from(document.querySelectorAll('td')).find(e => e.textContent.trim() === 'J4 key')`, 'the J4 key row');
  await page.evaluate(`Array.from(document.querySelectorAll('td')).find(e => e.textContent.trim() === 'J4 key').click()`);
  await frames(page);
  await see(page, 'documents.read');
  await see(page, 'Trail');
  await see(page, 'Created by');
  await see(page, 'Requests per day');
  await see(page, 'See this key');
  // The link opens the request log searched by this key, not the whole log.
  const { prefix } = (await api(app.url, cookie, 'GET', keysUrl())).body.items.find((k) => k.name === 'J4 key');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=dialog] a')).find(a => a.textContent.startsWith('See this key')).click()`);
  await settled('API requests');
  await page.wait(`Array.from(document.querySelectorAll('main input')).some(i => i.value === ${JSON.stringify(prefix)})`, 'the search holds the key');
});

test('J4 used and J5 revoked (S12): a call with the secret answers 200 and is in API requests; the revoked key is logged 401', { timeout: 240000 }, async () => {
  await signedInAsKari();
  const made = await api(app.url, cookie, 'POST', keysUrl(), { name: 'S12 key', env: 'live', scopes: ['documents.read'], ipAllowlist: [] });
  assert.equal(made.status, 201);
  const secret = made.body.secret;
  const call = (path, token = secret, cookieHeader) => fetch(app.url + path, { headers: { ...(token ? { Authorization: `Bearer ${token}` } : {}), ...(cookieHeader ? { Cookie: cookieHeader } : {}) } });
  const who = await call('/v1/whoami');
  assert.equal(who.status, 200);
  assert.equal((await who.json()).key.name, 'S12 key');
  assert.equal((await call('/v1/documents')).status, 200);
  assert.equal((await call('/v1/whoami', '', cookie)).status, 401, 'the session cookie opens nothing on /v1');
  assert.equal((await fetch(app.url + `/api/tenants`, { headers: { Authorization: `Bearer ${secret}` } })).status, 401, 'a bearer opens nothing on /api');
  const revoked = await api(app.url, cookie, 'POST', `${keysUrl()}/${made.body.key.id}/revoke`, { confirm: 'S12 key', version: made.body.key.version });
  assert.equal(revoked.status, 200);
  const refused = await call('/v1/whoami');
  assert.equal(refused.status, 401);
  assert.equal((await refused.json()).code, 'keyRevoked');
  await open(`/tenants/${tenantId}/api-requests`);
  await settled('API requests');
  assert.deepEqual(await checkPage(page), [], 'the request log passes the page checks');
  await see(page, 'S12 key');
  await see(page, '401 keyRevoked');
  const row = `Array.from(document.querySelectorAll('td')).find(e => e.textContent.includes('401 keyRevoked'))`;
  await page.wait(`!!${row}`, 'the refused row');
  await page.evaluate(`${row}.click()`);
  await frames(page);
  await see(page, 'The key was revoked');
  await see(page, 'Request and response');
});

const go = driver(() => ({ page, app }));

test('console-2-5: Rotate now asks first, and the new secret stays until it is said to be stored', { timeout: 240000 }, async () => {
  await go.as('kari');
  await go.open(`/tenants/${tenantId}/api-keys`);
  const row = `Array.from(document.querySelectorAll('tr')).find(r => r.textContent.includes('Active') && r.querySelector('button'))`;
  await go.clickOn(`Array.from(${row}.querySelectorAll('button')).pop()`, 'the menu of a key');
  await go.press('Rotate now');
  assert.match(await go.dialog(), /stops/);
  await page.key('Escape');
  await go.noDialog();
  await go.clickOn(`Array.from(${row}.querySelectorAll('button')).pop()`, 'the menu of a key');
  await go.press('Rotate now');
  await go.dialog();
  await go.press('Rotate now');
  await page.wait(`!!document.querySelector('#api-key-secret-dialog')`, 'the secret');
  await page.key('Escape');
  await frames(page);
  assert.match(await go.dialog(), /Store the secret first/, 'Escape does not close it');
  await go.clickOn(`document.querySelector('#api-key-secret-stored')`, 'the box');
  await go.id('api-key-secret-close');
  await go.noDialog();
});
