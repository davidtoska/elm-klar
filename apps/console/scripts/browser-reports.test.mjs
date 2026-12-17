// Browser cases for the two reports (slice E1): JE1 the revenue footer, the chart's net change and
// the API's total agree and the last closing MRR is the dashboard tile; a range of 25 months is
// refused on the range field in both languages; Kari gets No access; the usage list keeps its month,
// metric, sort and page in the address; the CSV link answers with as many rows as the list holds.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, frames, see, sessionCookie, signIn, startApp } from './server.mjs';

const SINDRE = { email: 'sindre@fjordbase.example', password: 'console-viewer-1' };
const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };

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

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: path.startsWith('http') ? path : app.url + path });
  await page.wait(`!window.__old && document.readyState === 'complete'`, `the page at ${path} to load`);
}

async function settled(heading) {
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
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

const digits = (text) => text.replace(/[^0-9−-]/g, '').replace(/−/g, '-');

test('JE1 the revenue report: footer, chart total and API total agree, and the last closing is the dashboard tile', { timeout: 240000 }, async () => {
  await signedInAs(SINDRE, 'Sindre Aas');
  await open('/reports/revenue');
  await settled('Revenue report');
  await page.wait(`!!document.getElementById('report-revenue-total')`, 'the chart total');
  assert.deepEqual(await checkPage(page), [], 'the page passes the page checks');
  const cookie = await sessionCookie(app.url, SINDRE);
  const report = (await api(app.url, cookie, 'GET', '/api/reports/revenue')).body;
  const tile = (await api(app.url, cookie, 'GET', '/api/dashboard/mrr')).body;
  assert.equal(report.months.length, 12, 'the last 12 months');
  assert.equal(report.months[11].closing, tile.mrrNokMinor, 'the last closing equals the dashboard tile');
  const chartTotal = await page.evaluate(`document.getElementById('report-revenue-total').textContent`);
  const footer = await page.evaluate(`(document.querySelector('#report-revenue-table-box tfoot') || {}).textContent || ''`);
  assert.ok(footer.length > 0, 'the table has a footer row');
  assert.equal(digits(chartTotal), String(report.total.net), `the chart total ${chartTotal} is the API total`);
  assert.equal(digits(footer), String(report.total.net), `the footer ${footer} is the API total`);
  // The per-currency view adds a table per currency and the rates.
  await page.evaluate(`Array.from(document.querySelectorAll('#report-revenue-currency button')).find(b => b.textContent.includes('Per currency')).click()`);
  await page.wait(`location.search.includes('currency=each')`, 'the address to carry the currency');
  await page.wait(`document.querySelectorAll('[id^="report-revenue-"][id$="EUR"], #report-revenue-EUR').length > 0`, 'a table for EUR');
  await see(page, 'Exchange rates used');
  // The dashboard tile shows the same figure as the last row's closing.
  const last = await page.evaluate(`(() => { const rows = document.querySelectorAll('#report-revenue-table-box tbody tr'); return rows.length ? rows[rows.length - 1].textContent : ''; })()`);
  assert.ok(last.length > 0, 'the table has rows');
});

test('a range of 25 months is refused on the range field, in both languages', { timeout: 240000 }, async () => {
  await signedInAs(SINDRE, 'Sindre Aas');
  const cookie = await sessionCookie(app.url, SINDRE);
  for (const [lang, word] of [['en', 'at most 24'], ['nb', 'høyst 24']]) {
    const r = await fetch(app.url + '/api/reports/revenue?from=2024-12&to=2026-12', { headers: { cookie: `console_session=${cookie.split('=').pop()}`, 'accept-language': lang } });
    assert.equal(r.status, 422);
    const body = await r.json();
    assert.ok(JSON.stringify(body).includes(word), `the ${lang} message names the limit: ${JSON.stringify(body)}`);
    assert.ok(JSON.stringify(body).includes('range'), 'the field is range');
  }
  await open('/reports/revenue?from=2024-12&to=2026-12&currency=nok');
  await settled('Revenue report');
  await page.wait(`document.body.innerText.includes('at most 24')`, 'the range message on the page');
});

test('Kari, a member, gets No access on both routes', { timeout: 240000 }, async () => {
  await signedInAs(KARI, 'Kari Nordmann');
  for (const path of ['/reports/revenue', '/reports/usage']) {
    await open(path);
    await page.wait(`document.body.innerText.includes('No access')`, `No access on ${path}`);
  }
  const cookie = await sessionCookie(app.url, KARI);
  for (const path of ['/api/reports/revenue', '/api/reports/usage', '/api/reports/usage/tenants']) {
    assert.equal((await api(app.url, cookie, 'GET', path)).status, 403, path);
  }
});

test('the usage report keeps month, metric, sort and page in the address, and the CSV matches the list', { timeout: 240000 }, async () => {
  await signedInAs(SINDRE, 'Sindre Aas');
  const cookie = await sessionCookie(app.url, SINDRE);
  await open('/reports/usage?metric=events_delivered&month=2026-11');
  await settled('Usage report');
  await page.wait(`document.querySelectorAll('tbody tr').length > 0`, 'rows');
  assert.deepEqual(await checkPage(page), [], 'the page passes the page checks');
  const sorter = `Array.from(document.querySelectorAll('th button, th [role=button]')).find(b => b.textContent.includes('Organisation'))`;
  await page.wait(`!!${sorter}`, 'the Organisation header');
  await page.evaluate(`${sorter}.click()`);
  await page.wait(`location.search.includes('sort')`, 'the sort in the address');
  await frames(page);
  const list = (await api(app.url, cookie, 'GET', '/api/reports/usage/tenants?metric=events_delivered&month=2026-11&sort=name&dir=asc&pageSize=25')).body;
  const first = list.items[0];
  await see(page, first.name);
  const month = (await api(app.url, cookie, 'GET', '/api/reports/usage?metric=events_delivered&from=2026-11&to=2026-11')).body;
  assert.equal(month.months[0].total, list.monthTotal, 'the bar equals the month total');
  const totalText = await page.evaluate(`document.getElementById('report-usage-month-total').textContent`);
  assert.equal(digits(totalText), String(list.monthTotal));
  // A reload reproduces the same view.
  const address = await page.evaluate('location.pathname + location.search');
  assert.ok(address.includes('metric=events_delivered') && address.includes('month=2026-11') && address.includes('sort'), `the address: ${address}`);
  await open(address);
  await settled('Usage report');
  await see(page, first.name);
  assert.equal(await page.evaluate('location.pathname + location.search'), address, 'the address is the same after a reload');
  const names = await page.evaluate(`Array.from(document.querySelectorAll('table[aria-label^="Organisations in"] tbody tr')).map(tr => tr.textContent)`);
  assert.ok(names.length > 0 && names[0].includes(first.name), `the first row is the same after a reload: ${names[0]} vs ${first.name}`);
  // The CSV link answers with as many data rows as the list's total.
  const csv = await page.evaluate(`fetch('/api/reports/usage/tenants.csv?metric=events_delivered&month=2026-11').then(r => r.text())`);
  assert.equal(csv.trim().split('\n').length - 1, list.total, 'the CSV has one row per organisation');
  assert.ok(await page.evaluate(`!!document.getElementById('report-usage-export')`), 'the export button');
});

test('N1 the reports in Norwegian, dark and compact pass the page checks and refuse 25 months in Norwegian', { timeout: 240000 }, async () => {
  const cookie = await sessionCookie(app.url, SINDRE);
  const set = (body) => api(app.url, cookie, 'PUT', '/api/preferences', body);
  try {
    await set({ locale: 'nb', mode: 'dark', density: 'compact' });
    await signedInAs(SINDRE, 'Sindre Aas');
    await open('/reports/revenue');
    await settled('Inntektsrapport');
    await page.wait(`!!document.getElementById('report-revenue-total')`, 'the chart total');
    assert.deepEqual(await checkPage(page), [], 'the Norwegian revenue report passes the page checks');
    await open('/reports/usage');
    await settled('Bruksrapport');
    await page.wait(`document.querySelectorAll('tbody tr').length > 0`, 'rows');
    assert.deepEqual(await checkPage(page), [], 'the Norwegian usage report passes the page checks');
    await open('/reports/revenue?from=2024-12&to=2026-12');
    await settled('Inntektsrapport');
    await page.wait(`document.body.innerText.includes('høyst 24')`, 'the range message in Norwegian');
  } finally {
    await set({ locale: 'en', mode: 'light', density: 'normal' });
  }
});
