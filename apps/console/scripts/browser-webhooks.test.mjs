// Browser cases for the webhook endpoints of Console (S16): the list shows Nordlys's disabled
// endpoint with its reason; a new endpoint's signing secret is shown once and is in no later
// answer; a member without webhook.read has no page. One server and one browser for the file.
// The receivers are simulated: nothing here reaches an outside address.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, fill, focusSeen, frames, see, sessionCookie, signIn, startApp } from './server.mjs';
import { driver } from './drive.mjs';

const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };

let app;
let page;
let cookie;
let nordlys;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  cookie = await sessionCookie(app.url, KARI);
  nordlys = (await api(app.url, cookie, 'GET', '/api/session')).body.tenantId;
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function open(path, heading) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.wait(`!window.__old && document.readyState === 'complete'`, 'the page');
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim() === ${JSON.stringify(heading)}`, `the heading ${heading}`);
  await frames(page);
}

test('W1 the list: Nordlys has six endpoints and the disabled one carries its reason', { timeout: 300000 }, async () => {
  await page.send('Page.navigate', { url: app.url + '/' });
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, KARI);
  await page.wait(`document.querySelector('h1') && !document.querySelector('#sign-in')`, 'the shell');
  assert.ok(nordlys > 0, 'the tenant id of the session');
  await open(`/tenants/${nordlys}/webhooks`, 'Webhook endpoints');
  await see(page, 'hooks.nordlys.example/console');
  await see(page, 'Disabled automatically after 72 hours of failures');
  await see(page, '6 of 20 endpoints');
  assert.deepEqual(await checkPage(page), [], 'the page passes the checks');
});

test('W2 a new endpoint: the secret is shown once and never again', { timeout: 300000 }, async () => {
  await open(`/tenants/${nordlys}/webhooks`, 'Webhook endpoints');
  await click(page, 'button', 'New endpoint');
  await fill(page, 'URL', 'https://orders.nordlys.example/hook');
  await click(page, 'button', 'Save');
  await see(page, 'Your signing secret');
  const secret = await page.evaluate(`(() => { const i = Array.from(document.querySelectorAll('input')).find(e => e.value.startsWith('whsec_')); return i ? i.value : ''; })()`);
  assert.match(secret, /^whsec_[0-9A-Za-z]{32}$/);
  await click(page, 'button', 'Done');
  await see(page, 'orders.nordlys.example/hook');
  await see(page, '7 of 20 endpoints');
  const list = JSON.stringify((await api(app.url, cookie, 'GET', `/api/tenants/${nordlys}/webhooks`)).body);
  assert.ok(!list.includes(secret), 'the list does not hold the secret');
  await open(`/tenants/${nordlys}/webhooks`, 'Webhook endpoints');
  assert.ok(!(await page.evaluate('document.documentElement.innerHTML')).includes(secret), 'the reloaded page does not hold the secret');
});

test('W3 the server refuses an address that is not https', { timeout: 300000 }, async () => {
  await open(`/tenants/${nordlys}/webhooks`, 'Webhook endpoints');
  await click(page, 'button', 'New endpoint');
  await fill(page, 'URL', 'http://example.test/hook');
  await click(page, 'button', 'Save');
  await see(page, 'The address must start with https://');
});

const go = driver(() => ({ page, app }));

test('console-f1-5: a test event that was sent is on top of the Deliveries tab without a reload', { timeout: 300000 }, async () => {
  await go.as('kari');
  const id = (await api(app.url, cookie, 'GET', `/api/tenants/${nordlys}/webhooks`)).body.items.find(e => e.status === 'enabled').id;
  await go.open(`/tenants/${nordlys}/webhooks/${id}`);
  const total = async () => (await api(app.url, cookie, 'GET', `/api/tenants/${nordlys}/deliveries?endpoint=${id}&pageSize=1`)).body.total;
  const rows = () => page.evaluate(`Number((document.querySelector('main').innerText.match(/(\\d+) match/) || [])[1])`);
  const before = await total();
  await go.press('Send test event');
  await go.dialog();
  await go.id('endpoint-test-send');
  await see(page, 'The receiver answered');
  await go.id('endpoint-test-close');
  await go.noDialog();
  await go.press('Deliveries');
  await go.quiet();
  assert.equal(await total(), before + 1);
  assert.equal(await rows(), before + 1, 'the new delivery is counted');
  // and one that is sent from elsewhere while another tab of the page is open
  await go.clickOn(`document.querySelector('main [role=tab]')`, 'the first tab');
  const sent = await api(app.url, cookie, 'POST', `/api/tenants/${nordlys}/webhooks/${id}/test`, { type: 'invoice.paid' });
  assert.ok(sent.status < 300, sent.text);
  await go.press('Deliveries');
  await go.quiet();
  assert.equal(await rows(), before + 2);
});

test('console-2-13: Escape in a started endpoint form asks, and keeps what was typed', { timeout: 300000 }, async () => {
  await go.as('kari');
  await go.open(`/tenants/${nordlys}/webhooks`);
  await go.id('webhooks-new');
  await go.dialog();
  await page.wait(`!!document.querySelector('[role=dialog] input')`, 'the form');
  await page.evaluate(`document.querySelector('[role=dialog] input').focus()`);
  await page.send('Input.insertText', { text: 'https://kept.example/hook' });
  await frames(page);
  await page.key('Escape');
  await page.wait(`!!document.getElementById('webhook-leave-dialog')`, 'the question');
  await page.key('Escape');
  await page.wait(`!document.getElementById('webhook-leave-dialog')?.getBoundingClientRect().width`, 'back in the form');
  assert.equal(await page.evaluate(`document.querySelector('[role=dialog] input').value`), 'https://kept.example/hook');
});

test('console-f3-1: an endpoint someone else changed is compared in the drawer, and the next save goes through', { timeout: 300000 }, async () => {
  await go.as('kari');
  const path = `/api/tenants/${nordlys}/webhooks`;
  const find = async () => (await api(app.url, cookie, 'GET', path)).body.items.find(e => e.host === 'erp.nordlys.example');
  const write = async change => {
    const { id, url, description, eventTypes, simBehaviour, version } = await find();
    assert.equal((await api(app.url, cookie, 'PUT', `${path}/${id}`, { url, description, eventTypes, simBehaviour, version, ...change })).status, 200);
  };
  const { id } = await find();
  await go.open(`/tenants/${nordlys}/webhooks`);
  await go.id(`webhooks-rowmenu-${id}-trigger`);
  await go.press('Edit endpoint');
  await go.dialog();
  await write({ description: 'Theirs', simBehaviour: 'slow' });
  await fill(page, 'Description', 'Mine');
  await go.id('webhook-save');
  await page.wait(`!!document.getElementById('webhook-conflict')`, 'the two versions');
  await focusSeen(page, 'webhook-conflict');
  const compared = await page.evaluate(`document.getElementById('webhook-conflict').innerText`);
  assert.ok(compared.includes('Mine') && compared.includes('Theirs') && compared.includes('Slow'), compared);
  assert.deepEqual(await checkPage(page), []);
  await go.press('Use all yours');
  await go.press('Apply resolved values');
  await page.wait(`!document.getElementById('webhook-conflict')`, 'the choice made');
  await page.wait(`document.activeElement?.id === 'webhook-save'`, 'the focus on Save');
  assert.equal(await page.evaluate(`document.getElementById('webhook-description').value`), 'Mine');
  await go.id('webhook-save');
  await go.noDialog();
  assert.equal((await find()).description, 'Mine');
  // a change to something the form does not show asks nothing
  await go.id(`webhooks-rowmenu-${id}-trigger`);
  await go.press('Edit endpoint');
  await go.dialog();
  await write({});
  await fill(page, 'Description', 'Mine again');
  await go.id('webhook-save');
  await go.noDialog();
  assert.equal((await find()).description, 'Mine again');
});

test('console-f2-2: the event types are explained in Norwegian on the Norwegian page, every one', { timeout: 300000 }, async () => {
  const types = (await api(app.url, cookie, 'GET', '/api/event-types')).body.items;
  assert.ok(types.length > 10, 'the types of the API');
  const preferences = { mode: 'system', density: 'normal', theme: 'klar', zone: 'browser' };
  assert.equal((await api(app.url, cookie, 'PUT', '/api/preferences', { ...preferences, locale: 'nb' })).status, 200);
  try {
    await open(`/tenants/${nordlys}/webhooks`, 'Webhook-endepunkter');
    await click(page, 'button', 'Nytt endepunkt');
    await click(page, 'checkbox', 'Alle hendelsestyper');
    await see(page, 'Et dokument ble opprettet.');
    const text = await page.evaluate(`document.querySelector('[role=dialog]').innerText`);
    for (const type of types) {
      assert.ok(text.includes(type.key), `${type.key} is in the tree`);
      assert.ok(!text.includes(type.description), `${type.key} has a Norwegian text in Copy.EventTypes`);
    }
    for (const group of new Set(types.map(type => type.group)))
      assert.ok(!text.split('\n').includes(group), `the group ${group} has a Norwegian name`);
  } finally {
    await api(app.url, cookie, 'PUT', '/api/preferences', { ...preferences, locale: 'en' });
  }
});
