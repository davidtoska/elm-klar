// Fleet: the walk of F34. Each role opens every navigation entry and the pages behind the lists, on a
// Sunday and on a Wednesday, in both languages, light and dark: no dead entry, no raw value, no English
// left in Norwegian, and the page checks of COMMON 2.8 hold everywhere.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, goto, signIn, signOut, press, checkPage, problems } from './server.mjs';

const refusals = /status of 40[0-9]|status of 422|Failed to load resource/;
let page;
const size = (width, height) => page.send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 600 });

async function shot(name) {
  if (!process.env.FLEET_SHOTS) return;
  const { data } = await page.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: true });
  fs.writeFileSync(path.join(process.env.FLEET_SHOTS, name + '.png'), Buffer.from(data, 'base64'));
}

before(async () => {
  page = await browser({ waitMs: 20000 });
  try { await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US' }); } catch { /* the cases then run in the browser's language */ }
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
}, { timeout: 120000 });


// Each role with its landing page. The lists of the walk: every entry of the role's navigation, and the pages behind them.
const roles = { ada: 'admin', mats: 'manager', dana: 'dispatcher', mona: 'mechanic', ola: 'driver', vera: 'viewer' };
const languages = { en: { button: /^English$/, light: /^Light$/, dark: /^Dark$/, lost: /Page not found|not available for your role/ }, nb: { button: /^Norsk$/, light: /^Lyst?$/, dark: /^Mørk$/, lost: /Siden finnes ikke|ikke tilgjengelig for din rolle/ } };
const english = /\b(the|and|of|with|created|orders|routes|vehicles|drivers|customers|published|delivered|failed|cancelled|signed|due|late|yes|all|new|search|rows|stop|route|order|vehicle|driver)\b/i;
// record data of the seed and names that are the same in both languages: not texts of the application
const data = /^(Repair|Scheduled service|Labour, workshop hours|Parts|Customer reference|PO-|REF-)|@fleet\.test|\.csv/;

async function details(url, cookie) {
  const first = async (route, pick = () => true) => (await api(url, cookie, 'GET', route)).body.items.find(pick)?.id;
  const order = async status => first('/api/orders?window=all&pageSize=100&status=' + status);
  const route = async status => first('/api/routes?window=all&pageSize=100&status=' + status);
  const [fresh, delivered, failed, draft, published, out, completed] = [await order('new'), await order('delivered'), await order('failed'), await route('draft'), await route('published'), await route('out'), await route('completed')];
  const customer = await first('/api/customers?pageSize=5');
  const driver = await first('/api/drivers?pageSize=5');
  const vehicle = await first('/api/vehicles?pageSize=5');
  const work = await first('/api/work-orders?filter=all&pageSize=5');
  const exception = await first('/api/exceptions?pageSize=5');
  return [`/orders/${fresh}`, `/orders/${delivered}`, `/orders/${failed}`, '/orders/new', `/orders/${fresh}/edit`, `/orders/${delivered}/duplicate`, '/orders/import', `/routes/${draft}`, `/routes/${published}`,
    `/routes/${out}`, `/routes/${completed}`, `/routes/${draft}/sequence`, `/routes/${published}/check`, `/routes/${completed}/close-out`, `/customers/${customer}`, `/customers/${customer}/edit`, '/customers/new',
    `/drivers/${driver}`, `/drivers/${driver}/edit`, '/drivers/new', `/vehicles/${vehicle}`, `/vehicles/${vehicle}/edit`, '/vehicles/new', `/work-orders/${work}`, '/work-orders/new', `/exceptions/${exception}`,
    '/search?q=NF-1', `/print/delivery-note/${delivered}`, `/print/run-sheet/${published}`];
}

async function walk(moment, language, mode, width) {
  const words = languages[language];
  const server = await startApp({ args: ['--clock', moment] });
  const found = [];
  try {
    const all = await details(server.url, await apiSignIn(server.url, people.ada));
    await size(width, 900);
    for (const [who, role] of Object.entries(roles)) {
      await signIn(page, server.url, people[who], '/settings');
      await press(page, 'main button', words.button);
      await press(page, 'main button', words[mode]);
      await page.wait(`document.documentElement.lang === '${language}'`, 'the language');
      const entries = await page.evaluate("Array.from(document.querySelectorAll('nav a')).map(a => a.getAttribute('href'))");
      const cookie = await apiSignIn(server.url, people[who]);
      const extra = role === 'driver' ? ['/my-route/check', ...((await api(server.url, cookie, 'GET', '/api/my/route')).body.stops ?? []).slice(0, 1).map(s => '/my-route/stops/' + s.id)] : role === 'manager' ? [] : all; // a manager's pages are the administrator's
      for (const address of ['/', ...entries, ...extra]) {
        const offered = address === '/' || entries.includes(address) || role === 'admin' || role === 'driver';
        await goto(page, server.url + address);
        await page.wait('!document.querySelector("[aria-busy=true]") && document.querySelectorAll("h1").length > 0', `${who} ${address} to load`);
        const text = await page.evaluate('(document.querySelector("main") || document.body).innerText');
        if (offered && words.lost.test(text)) found.push(`${who} ${address} leads nowhere: ${words.lost.exec(text)[0]}`);
        for (const issue of await checkPage(page)) found.push(`${who} ${address}: ${issue}`);
        if (/[a-zæøå](Recipient|Mottaker):/.test(text)) found.push(`${who} ${address}: two facts without a space between them`);
        for (const code of new Set(text.match(/\b[a-z]+[A-Z][a-z]+\b/g) ?? [])) if (!address.startsWith('/admin/roles')) found.push(`${who} ${address}: the raw code ${code}`);
        if (/undefined|NaN|\[object|Invalid/.test(text)) found.push(`${who} ${address}: a raw value in the text`);
        if (language === 'nb') for (const line of text.split(/[\n\t]+/).map(s => s.trim())) if (english.test(line) && !data.test(line)) found.push(`${who} ${address}: English text "${line.slice(0, 90)}"`);
        if (who === 'ada' || role === 'driver') await shot(`walk-${language}-${mode}-${width}${address.replace(/[^a-z0-9]+/gi, '-')}`);
      }
      await signOut(page);
    }
  } finally {
    await server.close();
  }
  assert.deepEqual([...new Set(found)], []);
  assert.deepEqual(problems(page, refusals), []);
}

const sunday = '2026-12-13T10:30:00+01:00';
const wednesday = '2026-12-16T10:30:00+01:00';

test('F34 a Sunday, English and light: every role opens every page it is offered and the pages behind them', { timeout: 600000 }, () => walk(sunday, 'en', 'light', 1280));

test('F34 a Wednesday, Norwegian and dark: the same walk, with no English left in the texts', { timeout: 600000 }, () => walk(wednesday, 'nb', 'dark', 1280));

// the two other pairs, by hand: FLEET_WALK=all node --test scripts/browser-walk.test.mjs
if (process.env.FLEET_WALK === 'all') {
  test('F34 a Sunday, Norwegian and light, 390 px', { timeout: 600000 }, () => walk(sunday, 'nb', 'light', 390));
  test('F34 a Wednesday, English and dark, 390 px', { timeout: 600000 }, () => walk(wednesday, 'en', 'dark', 390));
}
