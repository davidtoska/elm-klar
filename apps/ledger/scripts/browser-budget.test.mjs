// S24b Budget per account, journey T0: open this year's budget, change Q1 of account 3100, the
// sheet's total follows, save, reload (the value is there and the API agrees); the profit and loss
// for January-March with the comparison Budget shows that budget; as Vera the sheets have no
// inputs; an emptied amount blocks Save; next year shows the empty state with both fill buttons.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, fill, frames, see, sessionCookie, signIn, startApp } from './server.mjs';

const KARI = { email: 'kari.controller@ledger.example', password: 'ledger-controller-1' };
const VERA = { email: 'vera.auditor@ledger.example', password: 'ledger-auditor-1' };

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

async function open(path) {
  await page.navigate(app.url + path);
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Budget'`, 'heading Budget');
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loaded');
  await frames(page);
}

const text = id => page.evaluate(`document.getElementById(${JSON.stringify(id)})?.innerText ?? ''`);

async function type(id, value) {
  await page.wait(`!!document.getElementById(${JSON.stringify(id)})`, id);
  await page.evaluate(`(() => { const e = document.getElementById(${JSON.stringify(id)}); e.focus(); e.select(); })()`);
  await page.send('Input.insertText', { text: value });
  await frames(page);
}

test('T0 budget: change Q1 of 3100, the totals follow, save, reload, and the profit and loss reads it', { timeout: 180000 }, async () => {
  const before = (await api(app.url, cookie, 'GET', '/api/budgets/2026')).body;
  assert.equal(before.version, 1);
  const line = before.lines.find(l => l.code === '3100');
  assert.ok(line, 'the seed has a line for 3100');

  await open('/budget');
  assert.equal(await page.evaluate('location.pathname'), '/budget');
  await page.wait(`document.getElementById('budget-income-r0-c0')?.value.startsWith('3100')`, 'first income line is 3100');
  const incomeBefore = await text('budget-income-total');
  await type('budget-income-r0-c1', '150000.00');
  await page.wait(`document.getElementById('budget-income-total')?.innerText !== ${JSON.stringify(incomeBefore)}`, 'the income total follows');

  // An emptied amount blocks Save with the sheet's own message.
  await type('budget-income-r0-c2', '');
  await page.wait(`document.getElementById('budget-save')?.getAttribute('aria-disabled') === 'true'`, 'Save blocked');
  await type('budget-income-r0-c2', (line.q2 / 100).toFixed(2));
  await page.wait(`document.getElementById('budget-save')?.getAttribute('aria-disabled') !== 'true'`, 'Save open again');

  await page.click('#budget-save');
  await see(page, 'Budget saved.');
  const saved = (await api(app.url, cookie, 'GET', '/api/budgets/2026')).body;
  assert.equal(saved.version, 2);
  assert.equal(saved.lines.find(l => l.code === '3100').q1, 15000000);

  await open('/budget');
  assert.equal(await page.evaluate(`document.getElementById('budget-income-r0-c1').value`), '150,000.00');
  assert.deepEqual(await checkPage(page), [], 'the budget page is clean');

  // The profit and loss of January-March against the budget: the budget of 3100 is the saved Q1.
  const pl = (await api(app.url, cookie, 'GET', '/api/reports/profit-loss?from=2026-01-01&to=2026-03-31&compare=budget')).body;
  assert.equal(pl.rows.find(r => r.code === '3100').compare, 15000000);
  await page.navigate(app.url + '/reports/profit-loss?from=2026-01-01&to=2026-03-31&compare=budget');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Profit and loss'`, 'heading');
  await page.wait(`!!document.querySelector('table tbody a[href="/budget/2026"]')`, 'budget amounts link to the budget page');
  const body = await page.evaluate('document.body.innerText');
  assert.ok(body.includes('150,000.00'), 'the budget of 3100 is on the page');
  assert.ok(/ (over|under)/.test(body), 'a variance carries its word');
  assert.deepEqual(await checkPage(page), [], 'profit and loss with the budget is clean');

  // Not whole months: the choice is refused by the server.
  assert.equal((await api(app.url, cookie, 'GET', '/api/reports/profit-loss?from=2026-01-05&to=2026-03-31&compare=budget')).status, 422);
});

test('ledger-f2-3: a cell that is not an amount is named by its account and quarter beside Save', { timeout: 120000 }, async () => {
  await open('/budget/2026');
  const row = await page.evaluate(`document.getElementById('budget-costs-r2-c0').value`);
  await type('budget-costs-r2-c3', '1x');
  await see(page, `${row}, Q3: `);
  assert.equal(await page.evaluate(`/\\bq3\\b/.test(document.body.innerText)`), false, 'the name of the field is not shown');
  await type('budget-costs-r2-c3', '');
  await see(page, `${row}, Q3: Enter an amount`);
});

test('the server refuses a balance sheet account by its line', { timeout: 60000 }, async () => {
  const current = (await api(app.url, cookie, 'GET', '/api/budgets/2026')).body;
  const refused = await api(app.url, cookie, 'PUT', '/api/budgets/2026', { version: current.version, lines: [{ account: '1920', q1: 1, q2: 1, q3: 1, q4: 1 }] });
  assert.equal(refused.status, 422);
  assert.ok(refused.body.fields['lines.0.account']);
});

test('next year has no budget: the empty state offers both fills', { timeout: 120000 }, async () => {
  await open('/budget/2027');
  await see(page, 'No budget for 2027 yet');
  await page.wait(`!!document.getElementById('budget-fill-actuals') && !!document.getElementById('budget-copy-last')`, 'both fill buttons');
  await page.click('#budget-fill-actuals');
  await page.wait(`!!document.getElementById('budget-income-r0-c0')`, 'the sheets with lines from last year');
  assert.ok(await page.evaluate(`document.getElementById('budget-save') !== null`));
});

test('as Vera the sheets have no inputs', { timeout: 120000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, VERA);
  await page.wait(`document.body.innerText.includes('Vera Lund') && !document.querySelector('#sign-in')`, 'signed in');
  await open('/budget');
  await page.wait(`document.querySelectorAll('main table').length > 0`, 'the sheets');
  assert.equal(await page.evaluate(`document.querySelectorAll('main table input').length`), 0);
  assert.equal(await page.evaluate(`!!document.getElementById('budget-save')`), false);
});

// The fault is in the library (FINDINGS, "The third final test"): .klar-budget__scroll has no scroll-padding for its
// sticky column. The case runs and is reported as todo until the library has it; then the option goes.
test('ledger-f3-1: at 390 px a cell the keyboard comes to is not under the account column', { timeout: 120000, todo: 'Klar.Budget needs scroll-padding for its sticky column' }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, KARI, 'Dashboard');
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
  try {
    await open('/budget/2026');
    await page.click('#budget-income-r0-c1');
    const covered = [];
    for (const shift of [0, 0, 0, 0, 0, 8, 8, 8, 8, 8]) {
      await page.key('Tab', shift);
      await frames(page);
      const hidden = await page.evaluate(`(() => { const e = document.activeElement, r = e.getBoundingClientRect(), y = r.y + r.height / 2;
        const free = x => e.contains(document.elementFromPoint(x, y)); return free(r.left + 3) && free(r.right - 3) ? null : e.getAttribute('aria-label') || e.id; })()`);
      if (hidden) covered.push(`${shift ? 'back' : 'forward'}: ${hidden}`);
    }
    assert.deepEqual(covered, []);
  } finally {
    await page.send('Emulation.clearDeviceMetricsOverride');
  }
});
