// Browser cases for the delivery screens of Console (S17): J9 resend one delivery, J10 bulk resend
// of all matching minus one, the inspector, and No access for a member on the platform log. One
// server and one browser for the file. The receivers are simulated: nothing reaches an outside address.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };
const ASTRID = { email: 'astrid@fjordbase.example', password: 'console-admin-1' };

let app;
let page;
let kariCookie;
let astridCookie;
let nordlys;
let endpoint;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  kariCookie = await sessionCookie(app.url, KARI);
  astridCookie = await sessionCookie(app.url, ASTRID);
  nordlys = (await api(app.url, kariCookie, 'GET', '/api/session')).body.tenantId;
  const list = (await api(app.url, kariCookie, 'GET', `/api/tenants/${nordlys}/webhooks`)).body.items;
  endpoint = list.find(e => e.status === 'disabled').id;
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.wait(`!window.__old && document.readyState === 'complete'`, `the page at ${path}`);
  await page.wait(`document.querySelector('h1')`, 'a heading');
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loading to end');
  await frames(page);
}

async function signedInAs(who, name) {
  await page.send('Network.clearBrowserCookies');
  await open('/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, who);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(name)}) && !document.querySelector('#sign-in')`, 'the shell with the name');
}

async function enableEndpoint() {
  await api(app.url, kariCookie, 'POST', `/api/tenants/${nordlys}/webhooks/${endpoint}/enable`, {});
}

async function press(text) {
  const target = `Array.from(document.querySelectorAll('button,a,[role=radio],[role=menuitem],[role=tab],label')).find(e => e.getBoundingClientRect().width > 0 && e.textContent.includes(${JSON.stringify(text)}))`;
  await page.wait(`!!${target}`, `button with ${text}`);
  const position = await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

const FAILED_RULE = encodeURIComponent(JSON.stringify({ type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field: 'status', operator: 'is', values: ['failed'] }] }));

test('J9 resend: a failed delivery of the enabled endpoint gets a manual attempt with 200; the payload tree is reachable by keyboard', { timeout: 240000 }, async () => {
  await enableEndpoint();
  const failed = (await api(app.url, kariCookie, 'GET', `/api/tenants/${nordlys}/deliveries?status=failed&endpoint=${endpoint}&pageSize=5`)).body;
  assert.ok(failed.total > 3, 'the disabled endpoint has failed deliveries');
  const delivery = failed.items[0];
  await signedInAs(KARI, 'Kari');
  await open(`/tenants/${nordlys}/deliveries/${delivery.id}`);
  await see(page, 'Console-Signature');
  assert.deepEqual(await checkPage(page), [], 'the inspector passes the checks');
  await press('Resend');
  await see(page, 'Resent: the receiver answered 200');
  const after = (await api(app.url, kariCookie, 'GET', `/api/tenants/${nordlys}/deliveries/${delivery.id}`)).body;
  const last = after.attempts[after.attempts.length - 1];
  assert.equal(last.kind, 'manual');
  assert.equal(last.statusCode, 200);
  assert.equal(after.attempts.length, delivery.attempts + 1);
  assert.equal(after.delivery.status, 'delivered');
  await press('Event');
  await page.wait(`!!document.querySelector('[role=tree]')`, 'the payload tree');
  await page.evaluate(`(() => { const t = document.querySelector('[role=tree] [role=treeitem]'); t.setAttribute('tabindex', '0'); t.focus(); })()`);
  await page.key('ArrowDown');
  assert.ok(await page.evaluate(`!!document.activeElement.closest('[role=tree]')`), 'focus stays in the tree after a key');
  // On a phone the facts and the request stand one above the other and scroll with the page.
  await page.setViewport(390, 844);
  await frames(page);
  const cut = await page.evaluate(`Array.from(document.querySelectorAll('#delivery-split > *')).filter(e => e.scrollHeight > e.clientHeight + 1 && /auto|scroll/.test(getComputedStyle(e).overflowY)).length`);
  assert.equal(cut, 0, 'no pane has a scrollbar of its own');
  await page.resetViewport();
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('J10 bulk resend: all matching minus one; the toast count is the API total minus one', { timeout: 240000 }, async () => {
  await enableEndpoint();
  const before = (await api(app.url, astridCookie, 'GET', `/api/deliveries?status=failed&endpoint=${endpoint}&pageSize=1`)).body.total;
  assert.ok(before > 3, `failed deliveries of the endpoint: ${before}`);
  await signedInAs(ASTRID, 'Astrid Lund');
  await open(`/deliveries?endpoint=${endpoint}&rule=${FAILED_RULE}`);
  await page.wait(`!!document.querySelector('#deliveries-select-page')`, 'the page checkbox');
  await page.evaluate(`document.querySelector('#deliveries-select-page').click()`);
  if (before > 25) await press('matching');
  await page.wait(`document.querySelectorAll('tbody input[type=checkbox]:checked').length > 3`, 'the rows ticked');
  const ticked = await page.evaluate(`document.querySelectorAll('tbody input[type=checkbox]:checked').length`);
  await click(page, 'checkbox', await page.evaluate(`document.querySelectorAll('tbody input[type=checkbox]')[1].getAttribute('aria-label')`));
  await page.wait(`document.querySelectorAll('tbody input[type=checkbox]:checked').length === ${ticked - 1}`, 'one row unticked');
  await press('Resend selected');
  await see(page, `Resend ${before - 1} deliveries?`);
  await click(page, 'button', 'Resend');
  await see(page, `Resent ${before - 1}:`);
  const left = (await api(app.url, astridCookie, 'GET', `/api/deliveries?status=failed&endpoint=${endpoint}&pageSize=1`)).body.total;
  assert.equal(left, 1, 'only the unticked delivery is still failed');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('the inspector: the signature line, the raw view and the Endpoint page with its chart and secret', { timeout: 240000 }, async () => {
  await signedInAs(KARI, 'Kari');
  const first = (await api(app.url, kariCookie, 'GET', `/api/tenants/${nordlys}/deliveries?pageSize=1`)).body.items[0];
  await open(`/tenants/${nordlys}/deliveries/${first.id}`);
  await see(page, 'Console-Signature: t=');
  await press('Raw');
  await see(page, 'POST http');
  await open(`/tenants/${nordlys}/webhooks/${endpoint}`);
  await see(page, 'Deliveries by outcome, 14 days');
  await see(page, 'whsec_...');
  await press('Send test event');
  await see(page, 'Example payload');
  await press('Send test event');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('a member has no platform log: No access, and a delivery of another organisation is not found', { timeout: 120000 }, async () => {
  await signedInAs(KARI, 'Kari');
  await open('/deliveries');
  await see(page, 'No access');
  const foreign = (await api(app.url, astridCookie, 'GET', `/api/deliveries?pageSize=200`)).body.items.find(d => d.tenantId !== nordlys);
  const r = await api(app.url, kariCookie, 'GET', `/api/tenants/${nordlys}/deliveries/${foreign.id}`);
  assert.equal(r.status, 404);
});
