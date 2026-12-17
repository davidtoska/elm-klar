// Browser cases for Plans and Usage (screens 32 and 33, slice S18): the price list with its
// currency, the comparison and the calculator that agrees with the server's preview; the usage
// meters (Nordlys at 83 %), last month as a daily line, last 12 months as bars titled per month,
// and the hard-cap alert of Kvikk Kode AS. One server and one browser for the file.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, frames, sessionCookie, signIn, startApp } from './server.mjs';

const ASTRID = { email: 'astrid@fjordbase.example', password: 'console-admin-1' };
const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };

let app;
let page;
let nordlys;
let overCap;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  const astrid = await sessionCookie(app.url, ASTRID);
  nordlys = (await api(app.url, await sessionCookie(app.url, KARI), 'GET', '/api/session')).body.tenantId;
  const list = await api(app.url, astrid, 'GET', '/api/tenants?q=Kvikk');
  overCap = list.body.items.find((t) => t.slug === 'over-cap').id;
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
  const target = `Array.from(document.querySelectorAll('button,a,[role=radio],label')).find(e => e.getBoundingClientRect().width > 0 && !e.disabled && e.textContent.includes(${JSON.stringify(text)}))`;
  await page.wait(`!!${target}`, `button with ${text}`);
  await clickAt(await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`));
}

async function signedInAs(who, name) {
  await page.send('Network.clearBrowserCookies');
  await open('/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, who);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(name)}) && !document.querySelector('#sign-in')`, 'the shell with the name');
}

const text = () => page.evaluate('document.body.innerText');

test('Plans: five cards, the comparison, and a calculator that agrees with the server', { timeout: 300000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await open('/plans');
  await settled('Plans');
  const body = await text();
  for (const name of ['Free', 'Starter', 'Growth', 'Scale', 'Enterprise']) assert.ok(body.includes(name), `${name} card`);
  assert.deepEqual(await checkPage(page), []);
  await press('Compare plans');
  await page.wait(`document.body.innerText.includes('Plan comparison')`, 'the comparison');
  // 1 200 000 calls on Growth in NOK: 200 000 units at 0.0004 = 80.00
  await page.wait(`(document.getElementById('plans-calc-server') || {}).innerText && !document.getElementById('plans-calc-server').innerText.includes('...')`, 'the server answer');
  const local = await page.evaluate(`document.getElementById('plans-calc-local').innerText`);
  const server = await page.evaluate(`document.getElementById('plans-calc-server').innerText`);
  assert.match(local, /80[.,]00/);
  assert.equal(local.split(': ')[1], server.split(': ')[1], 'the browser and the server give one amount');
  assert.ok((await text()).includes('The browser and the server agree.'));
});

test('Usage: Nordlys meter at 83 %, last month a daily line, last 12 months bars per month', { timeout: 300000 }, async () => {
  await signedInAs(KARI, 'Kari');
  await open(`/tenants/${nordlys}/usage`);
  await settled('Usage');
  await page.wait(`!!document.getElementById('usage-text-api_calls')`, 'the meter text');
  assert.match(await page.evaluate(`document.getElementById('usage-text-api_calls').innerText`), /^83\s?%/);
  assert.deepEqual(await checkPage(page), []);
  await press('Last month');
  await page.wait(`!!document.getElementById('usage-chart-api_calls')`, 'the line chart');
  await press('Last 12 months');
  await page.wait(`document.body.innerText.includes('per month')`, 'the bar chart titled per month');
  assert.equal(await page.evaluate(`!!document.getElementById('usage-hard-cap')`), false, 'no hard-cap alert for Nordlys');
});

test('Usage: Kvikk Kode AS shows the hard-cap alert', { timeout: 300000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await open(`/tenants/${overCap}/usage`);
  await settled('Usage');
  await page.wait(`!!document.getElementById('usage-hard-cap')`, 'the hard-cap alert');
  assert.ok((await text()).includes('Change plan'));
});
