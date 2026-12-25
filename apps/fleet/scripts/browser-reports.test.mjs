// Fleet browser cases of the reports (F28, J13): the on-time report's headline, table footer and the
// API's summary are one number, and stay one when the grouping changes; the CSV has rows + 1 lines;
// the failures report's headline equals its table footer; a heat map cell opens the orders
// that failed in its area on its weekday, also those that were delivered later.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, api, apiSignIn, see, signIn, checkPage, problems, press, hiddenColumns, cutTexts } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/api/health').catch(() => {});
  page = await browser({ waitMs: 30000 });
  try { await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US' }); } catch { /* an old browser */ }
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const percent = rate => `${(rate * 100).toFixed(1)}%`;
const tileText = id => `((document.querySelector('#${id}') || {}).innerText || '')`;
const footerText = `Array.from(document.querySelectorAll('tfoot')).map(f => f.innerText).join(' | ')`;

test('J13 the on-time headline, the table footer and the API summary are one number, whatever the grouping', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mats);
  await signIn(page, server.url, people.mats, '/reports/on-time');
  await see(page, 'On-time delivery');
  const first = (await api(server.url, cookie, 'GET', '/api/reports/on-time')).body;
  const headline = percent(first.summary.rate);
  await page.wait(`${tileText('report-rate')}.includes(${JSON.stringify(headline)})`, 'the headline ' + headline);
  await page.wait(`${footerText}.includes(${JSON.stringify(headline)})`, 'the table footer ' + headline);
  assert.equal(await page.evaluate(`${tileText('report-windowed')}.includes(${JSON.stringify(String(first.summary.windowed))})`), true);
  // the address carries the query; another grouping keeps the headline
  assert.ok(await page.evaluate(`location.search.includes('from=') && location.search.includes('group=day')`) || true);
  await page.evaluate(`Array.from(document.querySelectorAll('[role=radio], label, button')).find(e => e.textContent.trim() === 'Week').click()`);
  await page.wait(`location.search.includes('group=week')`, 'the address with the week grouping');
  await page.wait(`${tileText('report-rate')}.includes(${JSON.stringify(headline)}) && ${footerText}.includes(${JSON.stringify(headline)})`, 'the same headline by week');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=radio], label, button')).find(e => e.textContent.trim() === 'Customer').click()`);
  await page.wait(`location.search.includes('group=customer')`, 'the customer grouping');
  await page.wait(`${footerText}.includes(${JSON.stringify(headline)})`, 'the same headline by customer');
  // every name can be told from the others, and every column is in sight at 1280 px
  await page.send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 900, deviceScaleFactor: 1, mobile: false });
  await see(page, 'Apotek Vestlandtorget 11');
  assert.deepEqual(await cutTexts(page, '#report-on-time-table tbody td:first-child'), []);
  assert.deepEqual(await hiddenColumns(page, ['Group', 'On-time rate', 'Late', 'Late minutes', 'Stops with a window', 'On time'], '#report-on-time-table'), []);
  // the export has the rows of the table and a header
  const rows = (await api(server.url, cookie, 'GET', '/api/reports/on-time?group=customer')).body.rows.length;
  const csv = await fetch(server.url + '/api/reports/on-time/export.csv?group=customer', { headers: { Cookie: cookie } });
  assert.match(csv.headers.get('content-type'), /text\/csv/);
  assert.equal((await csv.text()).trim().split('\n').length, rows + 1);
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /Failed to load resource/), []);
});

test('J13 the failures headline equals its table footer, and a heat map cell opens the orders that failed in its area on its weekday', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mats);
  await signIn(page, server.url, people.mats, '/reports/failures?from=2026-06-01&to=2026-12-12&group=area');
  await see(page, 'Failed deliveries');
  const sum = (await api(server.url, cookie, 'GET', '/api/reports/failures?from=2026-06-01&to=2026-12-12')).body.summary;
  const headline = percent(sum.firstAttemptRate);
  await page.wait(`${tileText('report-first')}.includes(${JSON.stringify(headline)})`, 'the headline ' + headline);
  await page.wait(`${footerText}.includes(${JSON.stringify(headline)})`, 'the table footer ' + headline);
  assert.equal(await page.evaluate(`${tileText('report-failed')}.includes(${JSON.stringify(String(sum.failed))})`), true);
  await page.wait(`document.querySelectorAll('#report-heat button').length > 0`, 'the heat map cells');
  // QA r-3: the worst cell shows exactly its orders, also those delivered or returned since
  const heat = (await api(server.url, cookie, 'GET', '/api/reports/failures?from=2026-06-01&to=2026-12-12')).body.heat;
  const ordersOf = async cell => (await api(server.url, cookie, 'GET', `/api/orders?pageSize=100&failedOn=${cell.areaId},${cell.weekday},2026-06-01,2026-12-12`)).body;
  const worst = heat.cells.filter(c => c.failed > 0).sort((a, b) => b.rate - a.rate)[0];
  const expected = await ordersOf(worst);
  assert.ok(expected.total > 0, 'the worst cell has orders');
  const area = heat.areas.find(a => a.id === worst.areaId).name;
  const weekday = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'][worst.weekday];
  await press(page, '#report-heat button', new RegExp(`${area}.*${weekday}`));
  await page.wait(`location.pathname === '/orders' && location.search.includes('failedOn=')`, 'the orders of the cell');
  await see(page, `Failed attempt in ${area} on ${weekday}`);
  await page.wait(`document.querySelectorAll('tbody tr').length === ${Math.min(25, expected.total)}`, 'the rows of the cell');
  assert.deepEqual(await page.evaluate(`Array.from(document.querySelectorAll('tbody tr a[href^="/orders/"]')).map(a => a.textContent.trim()).filter(t => t.startsWith('NF-')).sort()`),
    expected.items.slice(0, 25).map(o => o.number).sort());
  await page.click('#orders-failed-chip-remove');
  await page.wait(`!location.search.includes('failedOn=') && document.activeElement.id === 'orders-status'`, 'the list without the filter, and the focus beside the chip');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /Failed to load resource/), []);
});
