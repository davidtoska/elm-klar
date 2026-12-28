// Northstar browser cases of N18b, the reports: J20 (the table, the chart and the API agree), the CSV of
// a report (C15), a period that is too long, and who may read them (C8). Own file, own server.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { startApp } from './server.mjs';

let app;
let page;

before(async () => {
  app = await startApp({ prefix: '/calendar-app' });
  page = await browser({ waitMs: 20000 });
  await page.send('Emulation.setTimezoneOverride', { timezoneId: 'Europe/Oslo' });
  await page.setViewport(1280, 1000);
});

after(async () => {
  await page?.close();
  await app?.close();
});

const problems = () => page.errors.splice(0).filter(e => !/\/auth\/me/.test(e.url || ''));
const get = path => page.evaluate(`fetch(${JSON.stringify(path)}).then(async r => ({ status: r.status, body: await r.json() }))`);
async function load(hash) {
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/${hash}` });
}
async function open(email, hash) {
  await page.send('Page.navigate', { url: `${app.url}/` });
  await page.wait('document.readyState === "complete" && location.pathname === "/calendar-app/"', 'the app');
  assert.equal(await page.evaluate(`fetch('auth/demo', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email: '${email}' }) }).then(r => r.status)`), 200);
  await load(hash);
  await page.wait('!!document.querySelector(\'a[href="#/workplace"]\')', `${email} signed in`);
}
const heading = 'document.querySelector("main h1")?.textContent';
// The report's table is the last one of the page: a chart carries its numbers as a table too.
const cells = part => page.evaluate(`[...[...document.querySelectorAll('main table')].at(-1).querySelectorAll('${part} tr')].map(r => [...r.children].map(c => c.innerText.trim()))`);
const number = text => Number(String(text).replace(/[^0-9.]/g, ''));
const rows = count => page.wait(`[...document.querySelectorAll('main table')].at(-1)?.querySelectorAll('tbody tr').length === ${count}`, `${count} rows`);
const choose = async (field, text) => {
  await page.click(field);
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.trim() === ${JSON.stringify(text)})`, `the option ${text}`);
  await page.click('[role=option]', text);
};

test('J20 the meeting report: the footer, the chart and the API agree, also for one department', { timeout: 150000 }, async () => {
  await open('bob@example.com', 'dashboard');
  await page.click('a[href="#/reports/meetings"]');
  await page.wait(`${heading} === 'Meeting load' && location.hash.includes('from=')`, 'the period in the address');
  const query = await page.evaluate('location.hash.split("?")[1]');
  const from = new URLSearchParams(query).get('from');
  assert.equal(new Date(`${from}T00:00:00Z`).getUTCDay(), 1, `the period starts on a Monday: ${from}`);
  const report = (await get(`api/reports/meetings?${query}`)).body;
  assert.equal(report.weeks.length, 12, 'the last twelve weeks');
  await rows(report.items.length);
  const total = report.items.reduce((sum, item) => sum + item.minutes, 0);
  assert.equal(total, report.total.minutes, 'the rows of the API make its total');
  const footer = (await cells('tfoot'))[0];
  assert.equal(number(footer[2]), report.total.meetings, `the meetings in the footer: ${footer}`);
  assert.ok(Math.abs(number(footer[3]) - total / 60) < 0.051, `the hours in the footer: ${footer}`);
  const chart = await page.evaluate(`[...document.querySelectorAll('#meetings-report-weeks table tbody tr')].map(r => [...r.children].at(-1).textContent)`);
  assert.equal(chart.length, report.weeks.length, 'a row for each week behind the chart');
  chart.forEach((text, week) => assert.ok(Math.abs(number(text) - report.items.reduce((sum, item) => sum + item.weekMinutes[week], 0) / 60) < 0.051, `week ${week}: ${text}`));
  await checkPage(page);

  await choose('#meetings-report-department', 'Finance');
  await page.wait('location.hash.includes("department=Finance")', 'the department in the address');
  await rows(1);
  const finance = (await cells('tbody'))[0];
  assert.equal(number(finance[2]), report.items.find(item => item.department === 'Finance').meetings, 'the same row as before');
  await page.evaluate('history.back()');
  await page.wait(`${heading} === 'Dashboard'`, 'one step back leaves the report');
  assert.deepEqual(problems(), []);
});

test('the rooms: the table and the API agree, a site is chosen, the CSV follows', { timeout: 150000 }, async () => {
  await open('employee5000@example.test', 'reports/rooms');
  await page.wait(`${heading} === 'Room utilisation'`, 'the report of Gro, who runs the rooms');
  await page.wait('location.hash.includes("from=")', 'the period in the address');
  const query = await page.evaluate('location.hash.split("?")[1]');
  const report = (await get(`api/reports/rooms?${query}`)).body;
  await rows(Math.min(report.items.length, 25));
  const footer = (await cells('tfoot'))[0];
  assert.ok(Math.abs(number(footer[2]) - report.total.bookedMinutes / 60) < 0.1, `the booked hours: ${footer}`);
  assert.ok(await page.evaluate(`!!document.querySelector('#rooms-report-heat') && !!document.querySelector('#rooms-report-sites')`), 'both charts');
  await checkPage(page);
  const site = report.sites.find(s => s.bookedMinutes > 0);
  await choose('#rooms-report-site', site.name);
  await rows(report.items.filter(item => item.siteId === site.id).length);
  assert.ok((await cells('tbody')).every(row => row[1] === site.name), 'the rooms of that site');
  await page.click('#rooms-report-export');
  await page.wait(`!!document.querySelector('a[download="rooms.csv"]')`, 'the file');
  const file = await page.evaluate(`decodeURIComponent(document.querySelector('a[download="rooms.csv"]').href.replace(/^[^,]*,/, ''))`);
  assert.equal(file.trim().split('\n').length, 1 + report.items.filter(item => item.siteId === site.id).length, 'a header and the rooms of the site');
  assert.match(file, /Room,Site,Seats,Booked hours,Bookable hours/);
  assert.deepEqual(problems(), []);
});

test('a period of 367 days is refused at the field, by the server; a shorter one brings the report', { timeout: 120000 }, async () => {
  await open('ada@example.com', 'reports/rooms?from=2026-01-01&to=2027-01-02');
  await page.wait(`document.querySelector('main').innerText.includes('A report covers at most 366 days.')`, 'the error at the period');
  assert.equal(await page.evaluate(`document.querySelectorAll('main table').length`), 0, 'and no report');
  problems(); // the refused request itself
  await load('reports/rooms?from=2026-01-01&to=2027-01-01');
  await page.wait(`!!document.querySelector('#rooms-report-heat')`, '366 days are allowed');
  assert.deepEqual(problems(), []);
});

test('who may read them: the auditor does, an employee neither sees nor gets them; in Norwegian on a phone', { timeout: 120000 }, async () => {
  await open('cleo@example.com', 'reports/meetings');
  await page.wait(`document.querySelector('main').innerText.includes('No access') || document.querySelector('main').innerText.includes('may not')`, 'no access for an employee');
  assert.equal(await page.evaluate(`document.querySelectorAll('a[href^="#/reports/"]').length`), 0, 'and no entry');
  assert.equal((await get('api/reports/meetings?from=2026-12-01&to=2026-12-31')).status, 403);
  problems();
  await open('evan@example.com', 'reports/meetings');
  await page.wait(`${heading} === 'Meeting load' && !!document.querySelector('#meetings-report-weeks')`, 'the auditor reads it');
  assert.equal(await page.evaluate(`fetch('api/preferences', { method: 'PUT', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'reports-nb' }, body: JSON.stringify({ locale: 'nb', mode: 'light' }) }).then(r => r.status)`), 200);
  await page.setViewport(390, 844);
  await load('reports/rooms');
  await page.wait(`${heading} === 'Rombruk' && !!document.querySelector('#rooms-report-heat')`, 'the rooms in Norwegian');
  await checkPage(page);
  await page.setViewport(1280, 1000);
  assert.deepEqual(problems(), []);
});
