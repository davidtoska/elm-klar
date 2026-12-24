// S18 Dashboard: the six tiles and what a click does, one tile that fails alone and retries, Sara's
// three tiles, and J13: a company with no data (server of its own on --seed-size empty).
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { checkPage, click, frames, problems, see, signIn, startApp } from './server.mjs';

const KARI = { email: 'kari.controller@ledger.example', password: 'ledger-controller-1' };
const SARA = { email: 'sara.sales@ledger.example', password: 'ledger-sales-1' };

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

async function signInAs(url, user, heading = 'Dashboard') {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, url, user, heading);
  await settled();
}

const tileText = id => page.evaluate(`document.getElementById(${JSON.stringify(id)})?.innerText ?? ''`);

test('S18 tiles: seven tiles with figures, the bank tile says 14, a click on a bar opens its invoices', { timeout: 120000 }, async () => {
  await signInAs(app.url, KARI);
  for (const [id, label] of [['tile-cash', 'Cash at bank'], ['tile-receivables', 'Receivables'], ['tile-payables', 'Accounts payable'], ['tile-vat', 'VAT payable'], ['tile-result', 'Result this month'],
    ['tile-bank', 'Bank lines to reconcile'], ['tile-invoiced', 'Invoiced this month']]) {
    await page.wait(`(document.getElementById(${JSON.stringify(id)})?.innerText ?? '').includes(${JSON.stringify(label)})`, `tile ${label}`);
  }
  for (const id of ['tile-result', 'tile-invoiced']) assert.match(await tileText(id), /kr\s?[\d,]+\.\d\d/, `${id} shows the amount, not only the change`);
  assert.match(await tileText('tile-bank'), /\b14\b/, 'the small seed has 14 bank lines to reconcile');
  assert.match(await tileText('tile-receivables'), /overdue on \d+/);
  for (const id of ['dashboard-revenue', 'dashboard-aged', 'dashboard-forecast', 'dashboard-classes']) {
    await page.wait(`!!document.getElementById(${JSON.stringify(id)})`, `chart ${id}`);
  }
  assert.deepEqual(await checkPage(page), [], 'the dashboard is clean');
  // The second bar of the aged chart (1-30 days) opens the invoices due in that range.
  await page.wait(`document.querySelectorAll('#dashboard-aged button').length >= 2`, 'the bars are buttons');
  await page.evaluate(`document.querySelectorAll('#dashboard-aged button')[1].click()`);
  await page.wait(`location.pathname === '/invoices' && location.search.includes('dueFrom=') && location.search.includes('dueTo=')`, 'the invoice list filtered by due date');
  await settled();
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('S18 one tile fails alone: the others are drawn and its retry brings it back', { timeout: 120000 }, async () => {
  await signInAs(app.url, KARI);
  await page.send('Network.enable');
  await page.send('Network.setBlockedURLs', { urls: ['*/api/reports/dashboard/cash'] });
  await page.send('Page.reload');
  await page.wait(`(document.getElementById('tile-receivables')?.innerText ?? '').includes('overdue on')`, 'the receivables tile is drawn');
  await page.wait(`(document.getElementById('tile-bank')?.innerText ?? '').match(/\\d/)`, 'the bank tile is drawn');
  await page.wait(`document.getElementById('tile-cash')?.innerText.includes('Try again')`, 'the cash tile offers a retry');
  assert.ok(!(await tileText('tile-receivables')).includes('Try again'), 'the others did not fail');
  await page.send('Network.setBlockedURLs', { urls: [] });
  await click(page, 'button', 'Try again');
  await page.wait(`!(document.getElementById('tile-cash')?.innerText ?? '').includes('Try again') && /\\d/.test(document.getElementById('tile-cash')?.innerText ?? '')`, 'the cash tile has its figure');
});

test('S18 Sara sees three tiles and no ledger figure', { timeout: 120000 }, async () => {
  await signInAs(app.url, SARA, null);
  await page.wait(`!!document.querySelector('h1')`, 'a heading');
  assert.equal(await page.evaluate(`document.querySelector('h1').textContent.trim()`), 'Dashboard', 'Sara lands on the dashboard');
  for (const id of ['tile-receivables', 'tile-drafts', 'tile-overdue-customers']) {
    await page.wait(`!!document.getElementById(${JSON.stringify(id)}) && /\\d/.test(document.getElementById(${JSON.stringify(id)}).innerText)`, `tile ${id}`);
  }
  const text = await page.evaluate('document.body.innerText');
  for (const absent of ['Cash at bank', 'VAT payable', 'Result this month', 'Bank lines to reconcile', 'Invoiced this month']) {
    assert.ok(!text.includes(absent), `Sara does not see "${absent}"`);
  }
  assert.equal(await page.evaluate(`document.getElementById('dashboard-revenue')`), null);
  assert.deepEqual(problems(page, /401|403|Failed to load resource/), []);
});

test('J13 empty company: every route has an empty state and no error, the dashboard draws no chart', { timeout: 60000 * 5 }, async () => {
  const empty = await startApp({ name: 'ledger', seedSize: 'empty' });
  try {
    await page.send('Network.setBlockedURLs', { urls: [] });
    await signInAs(empty.url, KARI);
    await page.wait(`document.body.innerText.includes('Nothing is booked yet')`, 'the empty state');
    assert.equal(await page.evaluate(`document.querySelectorAll('#dashboard-revenue, #dashboard-aged, #dashboard-forecast, #dashboard-classes').length`), 0, 'no chart');
    await see(page, 'Import a bank statement');
    await see(page, 'Create the first invoice');
    const bad = [];
    for (const path of ['/', '/accounts', '/journal', '/journal/new', '/customers', '/customers/new', '/invoices', '/invoices/new', '/bank', '/bank/import', '/periods', '/audit', '/settings']) {
      await page.send('Page.navigate', { url: empty.url + path });
      await page.wait(`location.pathname === ${JSON.stringify(path)} && document.readyState === 'complete' && !!document.querySelector('h1')`, `the page ${path}`);
      await settled();
      const found = await checkPage(page);
      const text = await page.evaluate('document.body.innerText');
      if (found.length) bad.push(`${path}: ${found.join('; ')}`);
      if (/Try again|Something went wrong|Not found/.test(text)) bad.push(`${path}: shows an error state`);
    }
    assert.deepEqual(bad, []);
    assert.deepEqual(problems(page, /401|Failed to load resource/), []);
  } finally {
    await empty.close();
  }
});
