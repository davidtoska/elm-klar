// S19 Statements with drill-down: the three statements, J10 (profit and loss amount -> account ledger
// -> entry -> invoice), three sampled amounts whose ledger shows the same sum, "Balanced" at a date in
// each seeded year, "same period last year" with figures, and the print view of the trial balance.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const KARI = { email: 'kari.controller@ledger.example', password: 'ledger-controller-1' };

let app;
let page;
let cookie;

before(async () => {
  app = await startApp({ name: 'ledger' });
  cookie = await sessionCookie(app.url, KARI);
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  await signIn(page, app.url, KARI, 'Dashboard');
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function open(path, heading) {
  await page.navigate(app.url + path);
  await page.wait(`document.querySelector('h1')?.textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]') && !!document.querySelector('table tbody a[href^="/accounts/"]')`, 'figures drawn');
  await frames(page);
}

// The amount links of the table: text and address.
const amountLinks = () => page.evaluate(`[...document.querySelectorAll('table tbody a[href^="/accounts/"]')].map(a => ({ text: a.textContent.trim(), href: a.getAttribute('href') }))`);
const number = text => Number(text.replace(/[^0-9.-]/g, '').replace(/^-?$/, '0'));

// What the account ledger of the link's range says, as the pair (debit, credit) in NOK.
async function ledgerOf(href) {
  const [path, query] = href.split('?');
  const answer = (await api(app.url, cookie, 'GET', `/api${path}/lines?pageSize=1${query ? '&' + query : ''}`)).body;
  return { debit: answer.debit / 100, credit: answer.credit / 100, closing: answer.closing / 100 };
}

test('J10 drill-down: profit and loss -> account ledger -> entry -> invoice, and three amounts equal their ledgers', { timeout: 120000 }, async () => {
  await open('/reports/profit-loss?from=2026-01-01&to=2026-12-13&compare=lastYear', 'Profit and loss');
  assert.deepEqual(await checkPage(page), [], 'profit and loss is clean');
  const links = await amountLinks();
  assert.ok(links.length >= 6, `amount links: ${links.length}`);
  // Three samples: the displayed amount is the ledger's debit-credit difference, one way or the other.
  for (const link of [links[0], links[Math.floor(links.length / 2)], links[links.length - 2]]) {
    const shown = Math.abs(number(link.text));
    const ledger = await ledgerOf(link.href);
    assert.ok(Math.abs(Math.abs(ledger.credit - ledger.debit) - shown) < 0.005, `${link.href}: shown ${link.text}, ledger ${ledger.debit} / ${ledger.credit}`);
  }
  // Follow the first revenue amount into its ledger, an entry that an invoice posted, and the invoice.
  const first = links[0];
  await page.evaluate(`document.querySelector('table tbody a[href=${JSON.stringify(first.href)}]').click()`);
  await page.wait(`location.pathname === ${JSON.stringify(first.href.split('?')[0])} && location.search.includes('from=2026-01-01')`, 'the account ledger of the range');
  await page.wait(`!!document.querySelector('a[href^="/journal/"]')`, 'ledger lines');
  const lines = (await api(app.url, cookie, 'GET', `/api${first.href.split('?')[0]}/lines?pageSize=100&from=2026-01-01&to=2026-12-13`)).body.items;
  let invoiceNumber = '';
  for (const line of lines) {
    const entry = (await api(app.url, cookie, 'GET', `/api/journal/${line.entryId}`)).body;
    if (entry.source === 'invoice') { invoiceNumber = entry.number; break; }
  }
  assert.ok(invoiceNumber, 'an entry posted by an invoice on the first revenue account');
  await page.evaluate(`[...document.querySelectorAll('a[href^="/journal/"]')].find(a => a.textContent.trim() === ${JSON.stringify(invoiceNumber)}).click()`);
  await page.wait(`/^\\/journal\\/\\d+$/.test(location.pathname)`, 'the entry');
  await page.wait(`!!document.querySelector('main a[href^="/invoices/"]')`, 'the source link to the invoice');
  await page.evaluate(`document.querySelector('main a[href^="/invoices/"]').click()`);
  await page.wait(`/^\\/invoices\\/\\d+$/.test(location.pathname)`, 'the invoice');
  await see(page, 'Issued');
  assert.deepEqual(problems(page, /401|403|Failed to load resource/), []);
});

test('S19 same period last year shows last year, not zeros; the comparison is a choice in the address', { timeout: 120000 }, async () => {
  await open('/reports/profit-loss?from=2026-01-01&to=2026-12-13&compare=lastYear', 'Profit and loss');
  const text = await page.evaluate('document.querySelector("main").innerText');
  assert.ok(text.includes('Comparison'), 'the comparison column');
  const shown = await page.evaluate(`[...document.querySelectorAll('table tbody tr')].map(r => [...r.querySelectorAll('td')].map(c => c.innerText.trim()))`);
  assert.ok(shown.some(cells => cells.some(c => /[1-9]/.test(c)) && cells.length >= 5), 'rows with figures');
  const answer = (await api(app.url, cookie, 'GET', '/api/reports/profit-loss?from=2026-01-01&to=2026-12-13&compare=lastYear')).body;
  assert.ok(answer.compareTotals.revenue > 0, 'last year has revenue');
  assert.equal(answer.compareFrom, '2025-01-01');
  await page.evaluate(`[...document.querySelectorAll('label,button,[role=radio]')].find(e => e.textContent.trim() === 'None')?.click()`);
  await page.wait(`location.search.includes('compare=none')`, 'the comparison in the address');
  await page.wait(`!document.querySelector('main').innerText.includes('Comparison')`, 'no comparison column');
});

// The words of the tiles and cells that show less than they hold, and the tiles without an amount.
test('ledger-f1-3: with the budget chosen, a range that is not whole months is shown without a comparison', { timeout: 120000 }, async () => {
  const seen = () => page.evaluate(`({ from: document.getElementById('pl-range-from').value, to: document.getElementById('pl-range-to').value, address: location.search,
    chosen: [...document.querySelectorAll('input[type=radio]')].find(e => e.checked)?.closest('label')?.innerText.trim() })`);
  await open('/reports/profit-loss?from=2026-11-01&to=2026-11-30', 'Profit and loss');
  await page.click('main label', 'Budget');
  await page.wait(`location.search.includes('compare=budget') && [...document.querySelectorAll('th')].some(t => t.innerText.trim() === 'Budget')`, 'the budget');
  const whole = await seen();
  await page.text('#pl-range-to', '2026-11-15');
  await page.key('Enter');
  await page.wait(`location.search.includes('to=2026-11-15') && document.querySelectorAll('table tbody a').length > 0 && !document.querySelector('[aria-busy="true"]')`, 'the report of the new range');
  const part = await seen();
  assert.ok(part.address.includes('compare=none'), part.address);
  assert.equal(part.chosen, 'None');
  assert.equal(part.from, whole.from);
  assert.ok(part.to && part.to !== whole.to, 'the period stays in the field');
  const text = await page.evaluate('document.body.innerText');
  assert.ok(text.includes('whole months') && !text.includes('was rejected'), 'the caption explains, nothing failed');
  // an address someone kept
  await open('/reports/profit-loss?from=2026-11-01&to=2026-11-15&compare=budget', 'Profit and loss');
  await page.wait(`document.querySelectorAll('table tbody a').length > 0`, 'the report');
  assert.equal((await seen()).chosen, 'None');
});

const unreadable = () => page.evaluate(`(() => {
  const out = [];
  for (const id of ['pl-revenue', 'pl-gross', 'pl-operating', 'pl-result', 'bs-assets', 'bs-liabilities', 'bs-equity']) {
    const tile = document.getElementById(id);
    if (tile && !/NOK\\s[\\d,]+\\.\\d\\d/.test(tile.innerText)) out.push(id + ': ' + tile.innerText.replace(/\\s+/g, ' '));
  }
  for (const e of document.querySelectorAll('table *')) {
    if (/\\d\\.\\d\\d/.test(e.textContent) && getComputedStyle(e).overflowX !== 'visible' && e.scrollWidth > e.clientWidth + 1) out.push(e.textContent.trim().slice(0, 60));
  }
  return out;
})()`);

test('with a comparison every tile keeps its amount, and no sum is cut at 1280 px', { timeout: 120000 }, async () => {
  await page.send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 900, deviceScaleFactor: 1, mobile: false });
  for (const [path, heading, tiles] of [['/reports/profit-loss?from=2026-01-01&to=2026-12-13&compare=previous', 'Profit and loss', 4], ['/reports/balance-sheet?at=2026-12-13&compare=lastYear', 'Balance sheet', 3], ['/reports/trial-balance', 'Trial balance', 0]]) {
    await open(path, heading);
    assert.equal(await page.evaluate(`document.querySelectorAll('[id^="pl-"][id$="revenue"],#pl-gross,#pl-operating,#pl-result,#bs-assets,#bs-liabilities,#bs-equity').length`), tiles, `the tiles of ${heading}`);
    assert.deepEqual(await unreadable(), [], heading);
  }
});

// The totals row of a statement of several sections is its result, not revenue and costs added up.
test('the totals row says the result of the profit and loss, and 0 under a balance sheet', { timeout: 120000 }, async () => {
  const totals = () => page.evaluate(`(() => { const rows = [...document.querySelectorAll('table tr')]; const row = rows.find(r => /^total/i.test(r.innerText.trim())); return [...row.querySelectorAll('td,th')].map(c => (c.innerText.match(/−?NOK\\s[\\d,.]+/) || [''])[0].replace(/\\s/g, ' ')).filter(Boolean); })()`);
  await open('/reports/profit-loss?from=2026-01-01&to=2026-12-13&compare=lastYear', 'Profit and loss');
  const result = (await page.evaluate(`document.getElementById('pl-result').innerText`)).match(/−?NOK\s[\d,.]+/)[0].replace(/\s/g, ' ');
  const shown = await totals();
  assert.equal(shown.length, 3, 'amount, comparison and change');
  assert.equal(shown[0], result);
  await open('/reports/balance-sheet?at=2026-12-13&compare=lastYear', 'Balance sheet');
  assert.deepEqual(await totals(), ['NOK 0.00', 'NOK 0.00']);
});

test('S19 trial balance is Balanced, exports and prints; the balance sheet is Balanced in each seeded year', { timeout: 180000 }, async () => {
  await open('/reports/trial-balance', 'Trial balance');
  await see(page, 'Balanced');
  assert.deepEqual(await checkPage(page), [], 'the trial balance is clean');
  assert.equal((await api(app.url, cookie, 'GET', '/api/reports/trial-balance/export.csv')).status, 200);
  for (const at of ['2025-12-31', '2026-06-30', '2026-12-13']) {
    await open(`/reports/balance-sheet?at=${at}&compare=lastYear`, 'Balance sheet');
    await see(page, 'Balanced');
    await see(page, 'Result this year');
    await see(page, 'Retained earnings, prior years');
  }
  assert.deepEqual(await checkPage(page), [], 'the balance sheet is clean');
  // The print view: no shell, the figures of the same range.
  await page.navigate(app.url + '/print/report/trial-balance?from=2026-01-01&to=2026-12-13');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Trial balance' && document.querySelectorAll('.print-lines tbody tr').length > 5`, 'the printed trial balance');
  assert.equal(await page.evaluate(`document.querySelector('nav')`), null, 'no navigation on the printed page');
  assert.deepEqual(problems(page, /401|403|Failed to load resource/), []);
});

test('S19 the reports are in the navigation for the controller and not for sales', { timeout: 120000 }, async () => {
  await page.navigate(app.url + '/');
  await page.wait(`!!document.querySelector('nav a[href="/reports/profit-loss"]')`, 'Profit and loss in the navigation');
  assert.ok(await page.evaluate(`!!document.querySelector('nav a[href="/reports/balance-sheet"]') && !!document.querySelector('nav a[href="/reports/trial-balance"]')`));
  const sales = await sessionCookie(app.url, { email: 'sara.sales@ledger.example', password: 'ledger-sales-1' });
  assert.equal((await api(app.url, sales, 'GET', '/api/reports/profit-loss')).status, 403);
});
