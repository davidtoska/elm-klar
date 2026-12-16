// Browser cases for the API keys of Console (COMMON 4.3), slice S11: J4 a key is shown once and
// then gone, Check a key recognises it, J5 rotate and revoke, Emma has no write control. One server
// and one browser for the file, on port 0.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, frames, see, sessionCookie, signIn, startApp } from './server.mjs';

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
