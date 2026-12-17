// Browser cases of slice S22: the staff dashboard (tiles that fail on their own, charts, the
// attention list, the order by role) and the organisation home of a member. One server and one
// browser for the file, on port 0.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const INGRID = { email: 'ingrid@fjordbase.example', password: 'console-support-1' };
const JONAS = { email: 'jonas@fjordbase.example', password: 'console-billing-1' };
const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };
const EMMA = { email: 'emma@nordlys.example', password: 'console-member-1' };

let app;
let page;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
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

async function signedInAs(who, name) {
  await page.send('Network.clearBrowserCookies');
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + '/' });
  await page.wait(`!window.__old && document.readyState === 'complete'`, 'the page to load');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, who);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(name)}) && !document.querySelector('#sign-in')`, 'the shell with the name');
}

const textOf = (selector) => page.evaluate(`(document.querySelector(${JSON.stringify(selector)}) || {}).innerText || ''`);

test('the staff dashboard draws six tiles, four charts and the attention list, and every figure agrees with the API', { timeout: 240000 }, async () => {
  await signedInAs(INGRID, 'Ingrid Solberg');
  await settled('Dashboard');
  const cookie = await sessionCookie(app.url, INGRID);
  for (const id of ['tile-mrr', 'tile-overdue', 'tile-webhooks', 'tile-requests', 'tile-/api/dashboard/tenants', 'tile-/api/dashboard/trials']) {
    await page.wait(`!!document.getElementById(${JSON.stringify(id)})`, id);
  }
  for (const id of ['dashboard-mrr', 'dashboard-signups', 'dashboard-deliveries', 'dashboard-overdue']) {
    await page.wait(`!!document.getElementById(${JSON.stringify(id)})`, `chart ${id}`);
  }
  await see(page, 'Needs attention');
  // The attention list holds at most twelve rows, each a link to where it is fixed.
  const rows = await page.evaluate(`Array.from(document.querySelectorAll('#attention a[href]')).map(a => a.getAttribute('href'))`);
  assert.ok(rows.length >= 1 && rows.length <= 12, `attention rows: ${rows.length}`);
  assert.ok(rows.every(href => href.startsWith('/tenants/')), 'every row opens a tenant page');
  const attention = (await api(app.url, cookie, 'GET', '/api/attention')).body;
  assert.equal(rows.length, Math.min(12, attention.items.length));
  // The MRR tile shows the figure of the API.
  const mrr = (await api(app.url, cookie, 'GET', '/api/dashboard/mrr')).body.mrrNokMinor;
  const digits = String(Math.floor(mrr / 100)).replace(/\B(?=(\d{3})+(?!\d))/g, '[\\s\\u00a0,.]?');
  assert.match(await textOf('#tile-mrr'), new RegExp(digits), 'the MRR tile has the MRR');
  assert.deepEqual(problems(page, /Failed to load resource/), []);
  await checkPage(page);
});

test('one tile that cannot load fails on its own and retries; the charts stay drawn', { timeout: 240000 }, async () => {
  const blocker = await page.send('Page.addScriptToEvaluateOnNewDocument', { source: `(() => { window.__block = true; const open = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function (m, u, ...r) { if (window.__block && String(u).includes('/api/dashboard/webhooks')) u = 'http://127.0.0.1:1/blocked'; return open.call(this, m, u, ...r); }; })()` });
  await signedInAs(INGRID, 'Ingrid Solberg');
  await settled('Dashboard');
  await page.wait(`document.getElementById('tile-webhooks') && document.getElementById('tile-webhooks').innerText.includes('Try again')`, 'the failed tile');
  assert.ok(!(await textOf('#tile-mrr')).includes('Try again'), 'the MRR tile is drawn');
  assert.ok((await page.evaluate(`!!document.getElementById('dashboard-mrr')`)), 'the MRR chart is drawn');
  await page.evaluate('window.__block = false');
  await page.evaluate(`Array.from(document.querySelectorAll('#tile-webhooks button')).find(b => b.textContent.includes('Try again')).click()`);
  await page.wait(`!document.getElementById('tile-webhooks').innerText.includes('Try again')`, 'the tile to retry');
  assert.match(await textOf('#tile-webhooks'), /%/, 'the success rate');
  await page.send('Page.removeScriptToEvaluateOnNewDocument', { identifier: blocker.identifier });
});

test('the order of the sections follows the role: attention first for support, the overdue chart first for billing', { timeout: 240000 }, async () => {
  const firstCard = () => page.evaluate(`(() => { const ids = ['attention', 'tile-mrr', 'chart-overdue', 'chart-deliveries'];
    const top = id => { const e = document.getElementById(id); return e ? e.getBoundingClientRect().top + window.scrollY : Infinity; };
    return ids.slice().sort((a, b) => top(a) - top(b))[0]; })()`);
  await signedInAs(INGRID, 'Ingrid Solberg');
  await settled('Dashboard');
  assert.equal(await firstCard(), 'attention');
  await signedInAs(JONAS, 'Jonas Berg');
  await settled('Dashboard');
  assert.equal(await firstCard(), 'tile-mrr', 'billing starts with the figures');
  const overdue = await page.evaluate(`document.getElementById('chart-overdue').getBoundingClientRect().top`);
  const attention = await page.evaluate(`document.getElementById('attention').getBoundingClientRect().top`);
  assert.ok(overdue < attention, 'the overdue chart is above the attention list for billing');
});

test('the overdue chart opens the invoices of its dunning step', { timeout: 240000 }, async () => {
  await signedInAs(JONAS, 'Jonas Berg');
  await settled('Dashboard');
  await page.wait(`document.querySelectorAll('#chart-overdue button.klar-chart__slot--button').length === 4`, 'the chart categories');
  const picked = await page.evaluate(`(() => { const buttons = Array.from(document.querySelectorAll('#chart-overdue button.klar-chart__slot--button')); buttons[2].click(); return buttons.length; })()`);
  assert.ok(picked >= 3, 'four steps');
  await page.wait(`location.pathname === '/invoices'`, 'the invoices list');
  const search = decodeURIComponent(await page.evaluate('location.search'));
  assert.ok(search.includes('dunning') && search.includes('"2"'), `the step is in the address: ${search}`);
  await settled('Invoices');
  const rows = await page.evaluate(`document.querySelectorAll('tbody tr').length`);
  const api2 = (await api(app.url, await sessionCookie(app.url, JONAS), 'GET', '/api/invoices?overdue=true&dunning=2&pageSize=100')).body;
  assert.equal(rows, Math.min(api2.items.length, 25), 'the list agrees with the API');
});

test('the home of an Owner shows the meters, the next invoice and the rows to act on; a Member sees fewer', { timeout: 240000 }, async () => {
  await signedInAs(KARI, 'Kari Nordmann');
  await settled('Home');
  const session = (await api(app.url, await sessionCookie(app.url, KARI), 'GET', '/api/session')).body;
  const cookie = await sessionCookie(app.url, KARI);
  const home = (await api(app.url, cookie, 'GET', `/api/tenants/${session.tenantId}/home`)).body;
  const calls = home.usage.meters.find(m => m.metric === 'api_calls');
  assert.match(await textOf('#usage-text-api_calls'), new RegExp(`^(${Math.floor(calls.percent)}|${Math.round(calls.percent)})\\s?%`), 'the API call meter agrees');
  const upcoming = (await api(app.url, cookie, 'GET', `/api/tenants/${session.tenantId}/billing/upcoming`)).body;
  assert.equal(home.upcoming.totalMinor, upcoming.totalMinor, 'the API agrees with itself');
  const shown = await textOf('#home-next-invoice');
  const major = String(Math.floor(upcoming.totalMinor / 100)).replace(/\B(?=(\d{3})+(?!\d))/g, '[\\s\\u00a0,.]?');
  assert.match(shown, new RegExp(major), 'the next invoice amount is on the page');
  assert.ok(home.attention.some(a => a.kind === 'keyExpiring'), 'a key that expires is listed');
  assert.ok((await textOf('#home-attention')).includes('expires in'), 'the key row is drawn');
  assert.deepEqual(problems(page, /Failed to load resource|Content Security Policy/), []);
  await checkPage(page);
  await signedInAs(EMMA, 'Emma Dahl');
  await settled('Home');
  const text = await textOf('#home-attention');
  assert.ok(!/expires in|is overdue|disabled|invitation/i.test(text), `rows she cannot act on are absent: ${text}`);
});
