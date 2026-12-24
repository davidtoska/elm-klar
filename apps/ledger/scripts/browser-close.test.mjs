// S21 period close workspace, J8: last month's checklist has one failing item (open bank lines);
// the item links to the offending rows; once fixed the accountant requests the close, the
// controller approves it, and the closed period shows "Totals unchanged since close".
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const KARI = { email: 'kari.controller@ledger.example', password: 'ledger-controller-1' };
const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };

let app;
let page;

before(async () => {
  app = await startApp({ name: 'ledger' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function settled() {
  await page.wait(`!document.querySelector('[aria-busy="true"]') && !document.body.innerText.includes('Loading')`, 'loading to end');
  await frames(page);
}

async function signInAs(user) {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, user, 'Dashboard');
  await settled();
}

async function open(path, heading) {
  await page.navigate(app.url + path);
  await page.wait(`document.querySelector('h1')?.textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
  await settled();
}

test('the dashboard shows the close status of last month', { timeout: 240000 }, async () => {
  const cookie = await sessionCookie(app.url, ANNA);
  const periods = (await api(app.url, cookie, 'GET', '/api/periods?pageSize=100')).body.items;
  const nov = periods.find(p => p.label === '2026-11');
  await signInAs(KARI);
  await page.wait(`document.getElementById('dashboard-close')?.innerText.includes('1 of')`, 'the close card names the failing check');
  const href = await page.evaluate(`document.querySelector('#dashboard-close a')?.getAttribute('href')`);
  assert.equal(href, `/periods/${nov.id}`, 'the card links the period');
  assert.deepEqual(await checkPage(page), [], 'the dashboard is clean');
});

test('J8 the checklist of last month has one failing item, the link opens the rows, fixing it enables the request, the controller approves', { timeout: 240000 }, async () => {
  const cookie = await sessionCookie(app.url, ANNA);
  const periods = (await api(app.url, cookie, 'GET', '/api/periods?pageSize=100')).body.items;
  const nov = periods.find(p => p.label === '2026-11');
  await signInAs(ANNA);
  await open('/periods', 'Periods');
  await click(page, 'link', '2026-11');
  await page.wait(`location.pathname === '/periods/${nov.id}'`, 'the workspace of November');
  await page.wait(`document.body.innerText.includes('Close checklist') && document.body.innerText.includes('1 to fix')`, 'one failing item');
  assert.equal(await page.evaluate(`document.getElementById('period-request').getAttribute('aria-disabled')`), 'true', 'Request close is disabled');
  assert.deepEqual(await checkPage(page), [], 'the workspace is clean');
  const link = await page.evaluate(`[...document.querySelectorAll('#period-checklist-card a')].map(a => a.getAttribute('href'))[0]`);
  assert.equal(link, '/bank', 'the failing item links to the bank lines');

  // Fix it: ignore the open lines of November (a statement fix is the user's job; the API does it here).
  const lines = (await api(app.url, cookie, 'GET', '/api/bank/transactions?status=open&pageSize=200')).body.items.filter(l => l.date?.startsWith?.('2026-11') || l.txnDate?.startsWith?.('2026-11'));
  assert.ok(lines.length > 0, 'November has open bank lines');
  for (const l of lines) assert.equal((await api(app.url, cookie, 'POST', `/api/bank/transactions/${l.id}/ignore`, {})).status, 200);
  await open(`/periods/${nov.id}`, 'Period 2026-11');
  await page.wait(`document.getElementById('period-request')?.getAttribute('aria-disabled') !== 'true'`, 'Request close enabled');
  await click(page, 'button', 'Request close');
  await page.wait(`!!document.getElementById('period-dialog-confirm') || [...document.querySelectorAll('button')].some(b => b.textContent.trim() === 'Request close' && b.id !== 'period-request')`, 'the dialog');
  await page.evaluate(`[...document.querySelectorAll('button')].filter(b => b.textContent.trim() === 'Request close').pop().click()`);
  await page.wait(`document.body.innerText.includes('Awaiting approval')`, 'the request is in');

  await signInAs(KARI);
  await page.wait(`document.getElementById('dashboard-for-you')?.innerText.includes('periods wait for your approval')`, 'For you names the close');
  assert.equal(await page.evaluate(`document.querySelector('#dashboard-for-you a[href^="/periods/"]')?.getAttribute('href')`), `/periods/${nov.id}`, 'For you links the period');
  await open(`/periods/${nov.id}`, 'Period 2026-11');
  await page.wait(`!!document.getElementById('period-approve')`, 'the approve button');
  await see(page, 'Prepared by');
  await click(page, 'button', 'Approve close');
  await page.wait(`!!document.getElementById('period-dialog-confirm') || document.querySelectorAll('button').length > 0`, 'dialog');
  await page.evaluate(`[...document.querySelectorAll('button')].filter(b => b.textContent.trim() === 'Approve close').pop().click()`);
  await page.wait(`document.body.innerText.includes('Totals unchanged since close')`, 'the closed period says the totals are unchanged');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});
