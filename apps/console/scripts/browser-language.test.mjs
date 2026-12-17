// Browser cases of slice S23, the language, dark, compact, narrow and keyboard pass: ten routes at
// 390 px, once in Norwegian + dark + compact and once in English + light + comfortable. Each has one
// heading in the person's language, passes the page checks (C14 clean), has no sideways scroll, and
// leaves a screenshot in screenshots/ (ignored by git) for the reader. One server and one browser.
import assert from 'node:assert/strict';
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { after, before, test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, frames, sessionCookie, signIn, startApp } from './server.mjs';

const ASTRID = { email: 'astrid@fjordbase.example', password: 'console-admin-1' };

let app;
let page;
let astrid;
let nordlys;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  astrid = await sessionCookie(app.url, ASTRID);
  nordlys = (await api(app.url, astrid, 'GET', '/api/tenants?q=nordlys')).body.items[0];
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

async function signedInAs(who, name) {
  await page.send('Network.clearBrowserCookies');
  await open('/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, who);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(name)}) && !document.querySelector('#sign-in')`, 'the shell with the name');
}

// The route and the start of its English heading (null: the heading is a record's name).
const TEN = (n) => [
  ['/', 'Dashboard'], ['/tenants', 'Tenants'], [`/tenants/${n}`, null], [`/tenants/${n}/members`, 'Members'],
  [`/tenants/${n}/billing`, 'Billing'], ['/flags', 'Flags'], ['/deliveries', 'Delivery log'],
  ['/invoices', 'Invoices'], ['/audit', 'Audit log'], ['/reports/revenue', 'Revenue'],
];

async function tenRoutes(setup) {
  const english = setup.locale === 'en';
  const bad = [];
  const shots = join(dirname(fileURLToPath(import.meta.url)), '..', 'screenshots');
  mkdirSync(shots, { recursive: true });
  for (const [path, en] of TEN(nordlys.id)) {
    await open(path);
    const inLanguage = en ? `document.querySelector('h1').textContent.trim().startsWith(${JSON.stringify(en)}) === ${english}` : 'true';
    await page.wait(`document.querySelectorAll('h1').length === 1 && !document.querySelector('[aria-busy="true"]') && ${inLanguage}`, `one ${setup.locale} heading at ${path}`);
    await frames(page);
    for (const p of await checkPage(page)) bad.push(`${path}: ${p}`);
    const wide = await page.evaluate(`document.documentElement.scrollWidth - document.documentElement.clientWidth`);
    if (wide > 1) bad.push(`${path}: ${wide}px too wide`);
    for (const p of await page.evaluate(clipped)) bad.push(`${path}: ${p}`);
    const shot = await page.send('Page.captureScreenshot', { format: 'png' });
    const name = `${setup.locale}-${setup.mode}-${path.replace(/[^a-z0-9]+/gi, '-').replace(/^-|-$/g, '') || 'home'}.png`;
    writeFileSync(join(shots, name), Buffer.from(shot.data, 'base64'));
  }
  return bad;
}

// The page header's actions wrap instead of running past the right edge, and a chart's axis text
// thins out instead of being cut ("20…"): both were library answers to this slice (B29).
const clipped = `(() => {
  const out = [];
  // The header is the nearest of the h1's three ancestors that holds a button or link.
  let head = document.querySelector('h1');
  for (let up = 0; head && up < 3 && !head.querySelector('button, a[href]'); up++) head = head.parentElement;
  if (head && head.tagName !== 'MAIN' && head.querySelector('h1') && head.querySelectorAll('h1, table').length === 1) for (const b of head.querySelectorAll('button, a[href]')) {
    const r = b.getBoundingClientRect();
    if (r.width > 0 && (r.right > document.documentElement.clientWidth + 1 || r.left < -1)) out.push('header action "' + b.textContent.trim() + '" is cut at the edge');
  }
  for (const t of document.querySelectorAll('svg text')) {
    const s = t.textContent.trim();
    if (/(\\u2026|\\.\\.\\.)$/.test(s)) out.push('chart text "' + s + '" is cut');
  }
  return out; })()`;

const dark = `(() => { let e = document.elementFromPoint(innerWidth - 40, innerHeight / 2);
  while (e) { const c = getComputedStyle(e).backgroundColor.match(/[\\d.]+/g).map(Number);
    if ((c[3] ?? 1) > 0) return (c[0] + c[1] + c[2]) / 3 < 100; e = e.parentElement; } return false; })()`;

test('S23 ten routes at 390 px in nb + dark + compact and in en + light + comfortable: headings, page checks, no sideways scroll', { timeout: 300000 }, async () => {
  const set = (body) => api(app.url, astrid, 'PUT', '/api/preferences', body);
  // Signed in at full width (the narrow shell hides the name in its menu), then narrowed.
  const narrow = () => page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
  try {
    await set({ locale: 'nb', mode: 'dark', density: 'compact' });
    await signedInAs(ASTRID, 'Astrid Lund');
    await narrow();
    await page.wait(dark, 'a dark page background');
    assert.deepEqual(await tenRoutes({ locale: 'nb', mode: 'dark' }), [], 'Norwegian, dark, compact');
    await page.send('Emulation.clearDeviceMetricsOverride');
    await set({ locale: 'en', mode: 'light', density: 'normal' });
    // The browser keeps the last person's preferences for the sign-in page: forget them.
    await page.evaluate(`localStorage.clear()`);
    await signedInAs(ASTRID, 'Astrid Lund');
    await narrow();
    assert.deepEqual(await tenRoutes({ locale: 'en', mode: 'light' }), [], 'English, light, comfortable');
  } finally {
    await set({ locale: 'en', mode: 'light', density: 'normal' });
    await page.evaluate(`localStorage.clear()`).catch(() => {});
    await page.send('Emulation.clearDeviceMetricsOverride');
  }
});
