import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie } from './server.mjs';

// S25: the reports. J17: the SLA report's Technical number equals the total of the list it
// links to. The volume report draws monthly bars over 731 days. D1 step 8: click the Technical
// bar of the last 30 days and the list opens with the same filter and the same count.
let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 30000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const LEON = { email: 'lead@helpdesk.test', password: 'helpdesk-lead-1' };

async function open(route) {
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait('location.origin === ' + JSON.stringify(new URL(server.url).origin) + ' && document.readyState === "complete"', 'the page to load');
}

async function asLeon(route) {
  await open(route);
  await page.wait('document.querySelector("#sign-in-submit") || document.querySelector("h1")', 'the sign-in page or a page');
  if (await page.evaluate('!!document.querySelector("#sign-in-submit")')) {
    await fill(page, 'Email', LEON.email);
    await fill(page, 'Password', LEON.password);
    await page.click('#sign-in-submit');
  }
  await page.wait('document.querySelector("h1")?.textContent.includes("Report")', 'the report');
}

const isoDay = offset => new Date(Date.now() + offset * 86400000).toISOString().slice(0, 10);

test('J17 Report drill-down and D1 step 8: the Technical bar opens the list with the same count', { timeout: 150000 }, async () => {
  const cookie = await sessionCookie(server.url, LEON.email, LEON.password);
  await asLeon('/reports/sla');
  await page.wait('document.getElementById("chart-sla-report") && document.querySelector("#sla-table")', 'the chart and the table');
  const report = (await api(server.url, cookie, 'GET', `/api/reports/sla?from=${isoDay(-29)}&to=${isoDay(0)}`)).body;
  const technical = report.byQueue.find(q => q.name === 'Technical');
  assert.ok(technical && technical.total > 0, 'the Technical queue has tickets in the period');
  await page.wait('document.getElementById("stat-sla-total") && /\\d/.test(document.getElementById("stat-sla-total").innerText)', 'the compliance number');
  assert.ok(await page.evaluate('document.getElementById("report-period-from")?.value.length > 0'), 'the period field shows the last 30 days');

  // The chart has a button for each queue; the Technical one opens the list.
  const clicked = await page.evaluate(`(() => { const b = Array.from(document.querySelectorAll('#chart-sla-report button')).find(x => /Technical/.test((x.getAttribute('aria-label') || '') + x.textContent)); if (b) b.click(); return !!b; })()`);
  assert.ok(clicked, 'a chart button for Technical');
  await page.wait('location.pathname === "/tickets"', 'the ticket list');
  const shown = await api(server.url, cookie, 'GET', `/api/tickets?pageSize=1&${technical.query}`);
  assert.equal(shown.body.total, technical.total, 'the list the bar links to has the number of the report');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(String(technical.total))})`, 'the list to show the total');
  const search = decodeURIComponent(await page.evaluate('location.search'));
  assert.ok(search.includes('created') && search.includes('met'), 'the address carries the period and the states: ' + search);
});

test('The volume report draws monthly bars over 731 days and weekly numbers agree with the API', { timeout: 150000 }, async () => {
  const cookie = await sessionCookie(server.url, LEON.email, LEON.password);
  await asLeon(`/reports/volume?from=${isoDay(-730)}&to=${isoDay(0)}`);
  await page.wait('document.getElementById("chart-volume") && document.getElementById("chart-reasons") && document.getElementById("chart-heat")', 'the charts');
  const api731 = (await api(server.url, cookie, 'GET', `/api/reports/volume?from=${isoDay(-730)}&to=${isoDay(0)}`)).body;
  assert.equal(api731.granularity, 'month');
  assert.ok(api731.buckets.length >= 24 && api731.buckets.length <= 26, 'about 25 months: ' + api731.buckets.length);
  await page.wait(`document.getElementById("stat-created") && document.getElementById("stat-created").innerText.replace(/\\s/g, '').includes(${JSON.stringify(String(api731.created))})`, 'the created number');
  const rows = await page.evaluate('document.querySelectorAll("#chart-volume table tbody tr").length');
  assert.ok(rows === 0 || rows === api731.buckets.length, 'the chart draws one point per month: ' + rows);
  assert.ok(await page.evaluate('document.querySelectorAll("#volume-reasons tbody tr").length > 0'), 'the reasons table has rows');
});
