import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, see, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// The equality statement (S21b): payroll reads a year's pay by level group and gender, a group
// with fewer than five women or men has no figure on the page, in the chart or in the file, the
// printed page is light with the definitions, and the auditor and the manager have no access.
let server;
let page;
const users = {
  payroll: { email: 'payroll@people.example', password: 'people-payroll-1' },
  auditor: { email: 'auditor@people.example', password: 'people-auditor-1' },
  manager: { email: 'manager@people.example', password: 'people-manager-1' },
};
const allowed = /status of (401|403)/;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  await page.navigate(server.url + '/');
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

async function signOutAndIn(who) {
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-out") || document.querySelector("#sign-in")', 'the shell or the sign-in page');
  if (await page.evaluate('!!document.querySelector("#sign-out")')) {
    await page.click('#sign-out');
    await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  }
  await signIn(page, server.url, users[who], 'Home');
}

const looks = async () => { assert.deepEqual(await checkPage(page), []); assert.deepEqual(problems(page, allowed), []); };
const text = selector => page.evaluate(`document.querySelector(${JSON.stringify(selector)}).innerText`);

test('payroll reads the statement; a small group has no figures on the page or in the file', { timeout: 180000 }, async () => {
  await signOutAndIn('payroll');
  await page.click('nav a[href="/reports/equality"]');
  await page.wait('document.querySelector("#equality-table-card")', 'the statement');
  const cookie = await sessionCookie(server.url, users.payroll.email, users.payroll.password);
  const report = (await api(server.url, cookie, 'GET', '/api/reports/equality')).body;
  assert.equal(report.year, 2026);
  const withheld = report.groups.filter(g => g.withheld && g.group !== 'all');
  const shown = report.groups.filter(g => !g.withheld);
  assert.ok(withheld.length > 0 && shown.length > 0, `the small seed has both kinds of group: ${JSON.stringify(report.groups)}`);
  const table = await text('#equality-table-card');
  for (const g of withheld) {
    assert.ok(table.includes(`Level ${g.group}`) && table.includes('Fewer than 5'), table);
    assert.equal((await text('#equality-chart-card')).includes(`Level ${g.group}`), false, 'not in the chart');
    assert.deepEqual([g.women, g.men, g.averagePercent], [null, null, null]);
  }
  for (const g of shown.filter(g => g.averagePercent)) assert.ok(table.includes(g.averagePercent.toFixed(1) + ' %'), `${g.group}: ${table}`);
  const csv = await (await fetch(server.url + '/api/reports/equality/export.csv?year=2026', { headers: { Cookie: cookie } })).text();
  assert.match(csv, /Fewer than 5/);
  await looks();
  // Another year is another statement.
  await page.click('#equality-year');
  await page.wait('document.querySelector("#equality-year-opt-1")', 'the years');
  await page.click('#equality-year-opt-1');
  await see(page, '2025-12-31');
  await looks();
});

test('the printed statement is light in dark mode, has the definitions and a Print button', { timeout: 120000 }, async () => {
  const cookie = await sessionCookie(server.url, users.payroll.email, users.payroll.password);
  await api(server.url, cookie, 'PUT', '/api/me/preferences', { locale: 'en', mode: 'dark', density: 'normal' });
  await page.navigate(server.url + '/print/equality/2025');
  await page.wait('document.querySelector("#print-equality table, #print-equality [role=table], #print-equality [role=grid]")', 'the printed table');
  await see(page, 'Equality statement 2025');
  await see(page, 'Definitions');
  assert.equal(await page.evaluate('!!document.querySelector("nav")'), false, 'no shell');
  assert.equal(await page.evaluate(`getComputedStyle(document.documentElement).colorScheme.includes('dark')`), false, 'light mode');
  await page.evaluate('window.printed = 0; window.print = () => { window.printed++ }');
  await page.click('#print-page');
  await page.wait('window.printed === 1', 'the print dialog');
  await looks();
  await api(server.url, cookie, 'PUT', '/api/me/preferences', { locale: 'en', mode: 'light', density: 'normal' });
});

test('the auditor and the manager have no access', { timeout: 120000 }, async () => {
  for (const who of ['auditor', 'manager']) {
    await signOutAndIn(who);
    assert.equal(await page.evaluate(`!!document.querySelector('nav a[href="/reports/equality"]')`), false, who);
    for (const path of ['/reports/equality', '/print/equality/2026']) {
      await page.navigate(server.url + path);
      await see(page, 'No access');
    }
    const cookie = await sessionCookie(server.url, users[who].email, users[who].password);
    assert.equal((await api(server.url, cookie, 'GET', '/api/reports/equality')).status, 403);
  }
});
