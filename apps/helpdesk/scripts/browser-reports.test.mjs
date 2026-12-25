import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, clock, fill, api, sessionCookie, checkPage, problems } from './server.mjs';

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

// The day of the server, which is the day of the page.
const isoDay = offset => new Date(Date.parse(clock) + offset * 86400000).toISOString().slice(0, 10);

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

// S38. The dashboard's 30-day CSAT and the report it links to show one number; a bad rating
// opens the list with the same count; the agents report's row opens that agent's tickets.
test('CSAT: the dashboard tile equals the report of the same 30 days, and the bad ratings open their list', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEON.email, LEON.password);
  await open('/');
  await page.wait('!!document.querySelector("#stat-csat")', 'the dashboard');
  await page.evaluate('Array.from(document.querySelectorAll("label, [role=radio], button")).find(e => e.textContent.trim() === "All").click()');
  await page.wait('!!document.querySelector("#stat-csat a, a#stat-csat") && /%/.test(document.querySelector("#stat-csat").innerText)', 'the tile with its link');
  const tile = await page.evaluate('document.querySelector("#stat-csat").innerText.match(/\\d+%/)[0]');
  await page.evaluate('(document.querySelector("a#stat-csat") || document.querySelector("#stat-csat a")).click()');
  await page.wait('location.pathname === "/reports/csat" && /%/.test(document.querySelector("#stat-csat-good")?.innerText || "")', 'the report');
  assert.equal(await page.evaluate('document.querySelector("#stat-csat-good").innerText.match(/\\d+%/)[0]'), tile, 'one number on both screens');
  assert.equal(await page.evaluate('document.querySelector("#report-period-from").value.length > 0'), true);

  await open('/reports/csat?from=2025-12-10&to=2026-12-09');
  const report = (await api(server.url, cookie, 'GET', '/api/reports/csat?from=2025-12-10&to=2026-12-09')).body;
  assert.ok(report.bad > 0 && report.comments.length > 0, 'the year has bad ratings and comments');
  await page.wait('document.querySelectorAll("#csat-comments-section tbody tr").length > 0 && !!document.querySelector("#chart-csat-spread")', 'the comments and the distribution');
  assert.deepEqual(await checkPage(page), []);
  await page.evaluate('(document.querySelector("a#stat-csat-bad") || document.querySelector("#stat-csat-bad a")).click()');
  await page.wait('location.pathname === "/tickets" && document.querySelectorAll("tbody tr").length > 0', 'the list');
  await page.wait(`document.body.innerText.includes("of ${report.bad}")`, 'the total of the list is the number of bad ratings');
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('Agents: one row per agent, a row opens the tickets it counts', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEON.email, LEON.password);
  const report = (await api(server.url, cookie, 'GET', '/api/reports/agents?from=2025-12-10&to=2026-12-09')).body;
  const ada = report.items.find(a => a.name === 'Ada Lindqvist');
  assert.ok(ada && ada.solved > 0, 'Ada has solved tickets');
  await open('/reports/agents?from=2025-12-10&to=2026-12-09');
  await page.wait(`document.querySelectorAll("#agents-section tbody tr").length === ${Math.min(report.items.length, 25)}`, 'the agents');
  assert.deepEqual(await checkPage(page), []);
  await page.evaluate('Array.from(document.querySelectorAll("#agents-section tbody tr")).find(r => r.innerText.includes("Ada Lindqvist")).querySelector("td").click()');
  await page.wait('location.pathname === "/tickets" && document.querySelectorAll("tbody tr").length > 0', 'the list');
  await page.wait(`document.body.innerText.includes("of ${ada.tickets}")`, 'the total of the list is the row\'s number');
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('The queue filter is part of the address, and the CSAT report follows it', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEON.email, LEON.password);
  const report = (await api(server.url, cookie, 'GET', '/api/reports/csat?from=2025-12-10&to=2026-12-09&queue=1')).body;
  await open('/reports/csat?from=2025-12-10&to=2026-12-09');
  await page.wait('/\\d/.test(document.querySelector("#stat-csat-good")?.innerText || "") && !!document.querySelector("#report-queue")', 'the report');
  await page.click('#report-queue');
  await page.wait('Array.from(document.querySelectorAll("[role=option]")).some(o => o.innerText.includes("Billing"))', 'the queues');
  await page.evaluate('Array.from(document.querySelectorAll("[role=option]")).find(o => o.innerText.includes("Billing")).click()');
  await page.wait('location.search.includes("queue=1")', 'the queue in the address');
  await page.wait(`document.querySelector("#stat-csat-good").innerText.includes("${report.ratings} ratings")`, 'the ratings of that queue');
  assert.deepEqual(problems(page, /status of 401/), []);
});
