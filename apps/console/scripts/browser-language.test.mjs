// Browser cases of slice S23, the language, dark, compact, narrow and keyboard pass: ten routes at
// 390 px, once in Norwegian + dark + compact and once in English + light + comfortable. Each has one
// heading in the person's language, passes the page checks (C14 clean), has no sideways scroll, and
// leaves a screenshot in screenshots/ (ignored by git) for the reader. Then N1 in Norwegian + dark +
// compact at full width: C4 (search, sort, reload, the count is the API's), J1 (invite with a server
// message on its row), J6 (a production rule needs a comment) and J11 (an upgrade, whose invoice lines
// are written in Norwegian). One server and one browser; J11 runs last, it changes Nordlys' plan.
import assert from 'node:assert/strict';
import { mkdirSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { after, before, test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, fill, frames, see, sessionCookie, signIn, startApp } from './server.mjs';
import { driver } from './drive.mjs';

const ASTRID = { email: 'astrid@fjordbase.example', password: 'console-admin-1' };
const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };
const MARTE = { email: 'marte@fjordbase.example', password: 'console-engineer-1' };
const JONAS = { email: 'jonas@fjordbase.example', password: 'console-billing-1' };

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
    // C3 in each language: no failure state on any of the ten routes.
    if (/Something went wrong|could not be loaded|noe gikk galt|kunne ikke (lastes|hentes)/i.test(await page.evaluate('document.body.innerText'))) bad.push(`${path}: an error state is shown`);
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

// N1: the person's preferences are Norwegian, dark and compact on the server; the sign-in page starts
// from a clean browser (English), and the shell switches after sign-in. The preferences are put back.
async function inNorwegian(who, name, body) {
  const cookie = await sessionCookie(app.url, who);
  const set = (prefs) => api(app.url, cookie, 'PUT', '/api/preferences', prefs);
  await set({ locale: 'nb', mode: 'dark', density: 'compact' });
  try {
    await open('/');
    await page.evaluate(`localStorage.clear()`);
    await signedInAs(who, name);
    await page.wait(dark, 'a dark page background');
    await body(cookie);
  } finally {
    await set({ locale: 'en', mode: 'light', density: 'normal' });
    await page.evaluate(`localStorage.clear()`).catch(() => {});
  }
}

async function heading(text) {
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim().startsWith(${JSON.stringify(text)})`, `the heading ${text}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loading to end');
  await frames(page);
}

const SEARCH = `document.querySelector('input[type=search], input[id$="-search"]')`;

test('N1 C4 in Norwegian: search and sort go into the address, a reload keeps them, the rows are the API total', { timeout: 240000 }, async () => {
  await inNorwegian(ASTRID, 'Astrid Lund', async (cookie) => {
    await open('/tenants');
    await heading('Kunder');
    await page.wait(`!!${SEARCH}`, 'the search box');
    await page.evaluate(`${SEARCH}.focus()`);
    await page.send('Input.insertText', { text: 'nord' });
    await page.wait(`location.search.includes('search=nord')`, 'the search in the address');
    await see(page, 'Nordlys Energi AS');
    await click(page, 'button', 'MRR');
    await page.wait(`location.search.includes('sort=')`, 'the sort in the address');
    const query = await page.evaluate('location.search');
    await page.evaluate('window.__old = true');
    await page.send('Page.reload');
    await page.wait(`!window.__old && document.readyState === 'complete'`, 'the reloaded page');
    await heading('Kunder');
    await see(page, 'Nordlys Energi AS');
    assert.equal(await page.evaluate('location.search'), query, 'a reload keeps the query');
    const total = (await api(app.url, cookie, 'GET', '/api/tenants?q=nord&pageSize=1')).body.total;
    assert.ok(total > 0 && total <= 25, `one page holds the hits (${total})`);
    await page.wait(`document.querySelectorAll('main tbody tr, [role=main] tbody tr').length === ${total}`, `${total} rows, the API total`);
    assert.deepEqual(await checkPage(page), [], 'the Norwegian list passes the page checks');
  });
});

test('N1 J1 in Norwegian: the server message is on its row, the invitations are made, roles read in Norwegian', { timeout: 240000 }, async () => {
  await inNorwegian(KARI, 'Kari Nordmann', async (cookie) => {
    const tenantId = (await api(app.url, cookie, 'GET', '/api/session')).body.tenantId;
    const list = async () => (await api(app.url, cookie, 'GET', `/api/tenants/${tenantId}/invitations?pageSize=100`)).body;
    const before = (await list()).total;
    await open(`/tenants/${tenantId}/invitations/new`);
    await heading('Inviter medlemmer');
    const email = async (n, text) => {
      const target = `document.querySelectorAll('#invite-form input[type=text], #invite-form input[type=email]')[${n}]`;
      await page.wait(`!!${target}`, `email field ${n}`);
      await page.evaluate(`(() => { const e = ${target}; e.focus(); e.select && e.select(); })()`);
      await page.send('Input.insertText', { text });
      await frames(page);
    };
    await email(0, 'n1.en@nordlys.example');
    await click(page, 'button', 'Legg til en person');
    await email(1, 'emma@nordlys.example');
    await click(page, 'button', 'Send invitasjoner');
    await see(page, 'Denne adressen har allerede en konto.');
    assert.equal((await list()).total, before, 'nothing was made while a row is wrong');
    await email(1, 'n1.to@nordlys.example');
    await click(page, 'button', 'Send invitasjoner');
    await see(page, 'Invitasjonene er opprettet');
    const after = await list();
    assert.equal(after.total, before + 2, 'the API total rose by two');
    const made = after.items.find((i) => i.email === 'n1.to@nordlys.example');
    const nb = { Owner: 'Eier', Admin: 'Administrator', Developer: 'Utvikler', Billing: 'Fakturering', Member: 'Medlem' };
    await open(`/tenants/${tenantId}/invitations`);
    await heading('Invitasjoner');
    await see(page, 'n1.to@nordlys.example');
    if (nb[made.roleName]) {
      const row = `Array.from(document.querySelectorAll('tr')).find(r => r.innerText.includes('n1.to@nordlys.example'))`;
      await page.wait(`${row}.innerText.includes(${JSON.stringify(nb[made.roleName])})`, `the role ${made.roleName} in Norwegian`);
    }
  });
});

test('N1 J6 in Norwegian: a production rule is refused without a comment and saved with one', { timeout: 240000 }, async () => {
  await inNorwegian(MARTE, 'Marte Nilsen', async (cookie) => {
    const FLAG = '/api/flags/new-export-pipeline/environments/production';
    const before = (await api(app.url, cookie, 'GET', FLAG)).body;
    await open('/flags/new-export-pipeline');
    await heading('New export pipeline');
    await page.wait(`!!document.querySelector('[id^="flag-production-switch"]')`, 'the editor');
    await click(page, 'button', 'Legg til regel');
    await see(page, `Regel ${before.rules.length + 1}`);
    await click(page, 'button', 'Lagre');
    await see(page, 'Produksjon krever en kommentar på minst 5 tegn.');
    assert.equal((await api(app.url, cookie, 'GET', FLAG)).body.version, before.version, 'nothing was saved');
    await fill(page, 'Kommentar', 'En regel lagt til i N1');
    await click(page, 'button', 'Lagre');
    await see(page, `Lagret som versjon ${before.version + 1}`);
    assert.equal((await api(app.url, cookie, 'GET', FLAG)).body.version, before.version + 1, 'the version rose');
  });
});

test('N1 J11 in Norwegian: the upgrade says Gjelder nå with a kr amount, and its invoice lines are Norwegian', { timeout: 240000 }, async () => {
  await inNorwegian(JONAS, 'Jonas Berg', async (cookie) => {
    const sub = (await api(app.url, cookie, 'GET', `/api/tenants/${nordlys.id}/subscription`)).body;
    assert.equal(sub.planKey, 'growth');
    const invoices = async () => (await api(app.url, cookie, 'GET', `/api/tenants/${nordlys.id}/invoices?pageSize=1`)).body;
    const count = (await invoices()).total;
    await open(`/tenants/${nordlys.id}/billing`);
    await heading('Fakturering');
    await click(page, 'button', 'Endre plan');
    await page.wait(`!!document.querySelector('#change-plan-plan')`, 'the plan choice');
    const scale = `Array.from(document.querySelectorAll('#change-plan-plan input[type=radio], [role=dialog] input[type=radio]')).find(e => Array.from(e.labels || []).some(l => l.textContent.trim().startsWith('Scale')))`;
    await page.wait(`!!${scale}`, 'the Scale choice');
    await page.evaluate(`${scale}.click()`);
    await frames(page);
    await page.wait(`!!document.querySelector('#change-plan-preview') && document.querySelector('#change-plan-preview').innerText.includes('Gjelder nå')`, 'the preview in Norwegian');
    const paid = await page.evaluate(`document.querySelector('#change-plan-preview').innerText.match(/Å betale nå: ([^\\n]*)/)[1]`);
    assert.match(paid, /\d,\d\d/, `a Norwegian amount with a decimal comma: ${paid}`);
    await click(page, 'button', 'Bekreft endring');
    await see(page, 'Planen er endret.');
    assert.equal((await invoices()).total, count + 1, 'a proration invoice was booked');
    const list = (await api(app.url, cookie, 'GET', `/api/tenants/${nordlys.id}/invoices?pageSize=100`)).body.items;
    const newest = list.reduce((a, b) => (b.id > a.id ? b : a));
    const lines = (await api(app.url, cookie, 'GET', `/api/tenants/${nordlys.id}/invoices/${newest.id}`)).body.lines.map((l) => l.description);
    assert.ok(lines.some((d) => d.startsWith('Kreditt for ubrukt')) && lines.some((d) => / seter \(/.test(d)), `Norwegian lines: ${lines.join(' | ')}`);
  });
});

const go = driver(() => ({ page, app }));

test('console-2-11: the audit log, the roles and the deliveries chart are Norwegian for a Norwegian reader', { timeout: 240000 }, async () => {
  await go.as('kari');
  await go.open('/settings/appearance');
  await go.press('Norsk');
  await page.wait(`document.documentElement.lang === 'nb' || document.querySelector('h1').textContent.trim() === 'Utseende'`, 'the Norwegian page');
  const id = await page.evaluate(`fetch('/api/session').then(r => r.json()).then(s => s.tenantId)`);
  await go.open(`/tenants/${id}/audit`);
  assert.match(await go.main(), /inviterte /);
  assert.doesNotMatch(await go.main(), / (invited|edited|changed|signed in|created|started viewing|stopped viewing) /, 'no English sentence');
  await go.open(`/tenants/${id}/roles`);
  assert.match(await go.main(), /Utvikler/);
  assert.doesNotMatch(await go.main(), /\b(Developer|Billing|Member)\b/, 'the inherited cells name the roles as the columns do');
  const endpoint = await page.evaluate(`fetch('/api/tenants/${id}/webhooks').then(r => r.json()).then(s => (s.items || s)[0].id)`);
  await go.open(`/tenants/${id}/webhooks/${endpoint}`);
  assert.match(await go.main(), /Levert/);
  assert.doesNotMatch(await go.main(), /\b(delivered|failed|waiting)\b/);
  await go.open('/settings/appearance');
  await go.press('English');
  await page.wait(`document.querySelector('h1').textContent.trim() === 'Appearance'`, 'back in English');
});
