// S33: every built route a second time in Norwegian, dark and compact (C3), with no English text left;
// every form refused in Norwegian; an invoice paid in Norwegian and dark (J11); the reconciliation and
// the close with keys only (J12); and dialogs that give the focus back to what opened them.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { after, before, test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, frames, problems, see, sessionCookie, startApp } from './server.mjs';

const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };
const KARI = { email: 'kari.controller@ledger.example', password: 'ledger-controller-1' };
const INGRID = { email: 'ingrid.admin@ledger.example', password: 'ledger-admin-1' };

let app;
let page;
const cookies = {};

const prefer = (person, locale, mode, density) => api(app.url, cookies[person.email], 'PUT', '/api/preferences', { locale, mode, density });

before(async () => {
  app = await startApp({ name: 'ledger' });
  for (const person of [ANNA, KARI, INGRID]) {
    cookies[person.email] = await sessionCookie(app.url, person);
    assert.equal((await prefer(person, 'nb', 'dark', 'compact')).status, 200);
  }
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'nb-NO' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'nb-NO,nb' });
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function as(person) {
  await page.navigate(app.url + '/');
  await page.send('Network.clearBrowserCookies');
  await page.navigate(app.url + '/');
  await page.wait(`!!document.querySelector('input[type=email]')`, 'the sign-in form');
  await page.evaluate(`document.querySelector('input[type=email]').focus()`);
  await page.send('Input.insertText', { text: person.email });
  await page.evaluate(`document.querySelector('input[type=password]').focus()`);
  await page.send('Input.insertText', { text: person.password });
  await page.key('Enter');
  await page.wait(`!document.querySelector('#sign-in') && document.querySelector('h1')?.textContent.trim() === 'Dashbord'`, 'the dashboard in Norwegian');
}

async function open(address) {
  const pathname = new URL(app.url + address).pathname;
  await page.send('Page.navigate', { url: app.url + address });
  await page.wait(`location.pathname === ${JSON.stringify(pathname)} && document.readyState === 'complete' && !!document.querySelector('h1')`, `a heading at ${address}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]') && !/Laster|Loading/.test(document.body.innerText)`, `${address} to load`);
  await frames(page);
}

async function shoot(name) {
  if (!process.env.LEDGER_SHOTS) return;
  for (const [width, height] of [[1280, 1000], [390, 1100]]) {
    await page.send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: false });
    await new Promise(done => setTimeout(done, 500));
    const picture = await page.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: true });
    fs.writeFileSync(path.join(process.env.LEDGER_SHOTS, `${name}-${width}.png`), Buffer.from(picture.data, 'base64'));
  }
  await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
  await frames(page);
}

// The English texts of src/Copy that differ from their Norwegian: none of them may stand on a page.
const src = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'src');
const english = new Set();
const norwegian = new Set();
for (const file of [...fs.readdirSync(path.join(src, 'Copy')).map(name => path.join(src, 'Copy', name)), path.join(src, 'Copy.elm')]) {
  const text = fs.readFileSync(file, 'utf8');
  const word = '"((?:[^"\\\\]|\\\\.)*)"';
  const pair = (en, nb) => { english.add(en); norwegian.add(nb); };
  for (const m of text.matchAll(new RegExp(`nb = ${word}\\s*,\\s*en =\\s*${word}`, 'g'))) pair(m[2], m[1]);
  for (const m of text.matchAll(new RegExp(`en = ${word}\\s*,\\s*nb =\\s*${word}`, 'g'))) pair(m[1], m[2]);
  for (const m of text.matchAll(new RegExp(`\\bt ${word}\\s+${word}`, 'g'))) pair(m[1], m[2]);
  for (const m of text.matchAll(new RegExp(`\\bpick(?: locale)? ${word}\\s+${word}`, 'g'))) pair(m[2], m[1]);
}
const leftovers = [...english].filter(text => text.length > 2 && !norwegian.has(text));

/** The English texts on the page: whole lines, labels, placeholders and tooltips. */
async function englishOnPage() {
  const shown = await page.evaluate(`(() => {
    const out = document.body.innerText.split('\\n').map(l => l.trim());
    for (const e of document.querySelectorAll('[aria-label],[placeholder],[title]')) for (const a of ['aria-label', 'placeholder', 'title']) if (e.getAttribute(a)) out.push(e.getAttribute(a).trim());
    return out;
  })()`);
  const known = new Set(leftovers);
  return [...new Set(shown)].filter(text => known.has(text) || /^(Line|Row) \d+\b/.test(text));
}

const dark = `(() => { const m = getComputedStyle(document.body).backgroundColor.match(/\\d+/g).map(Number); return (m[0] + m[1] + m[2]) / 3 < 100; })()`;

test('C3 again: every route in Norwegian, dark and compact is clean and has no English text', { timeout: 60000 * 10 }, async () => {
  assert.ok(leftovers.length > 400, `${leftovers.length} English texts are known`);
  const first = async (address, person = KARI) => (await api(app.url, cookies[person.email], 'GET', address)).body.items[0].id;
  const invoice = await first('/api/invoices?status=issued&kind=invoice');
  const note = await first('/api/invoices?kind=credit_note');
  const draft = await first('/api/invoices?status=draft');
  const customer = await first('/api/customers');
  const supplier = await first('/api/suppliers');
  const account = await first('/api/accounts?q=1920');
  const period = await first('/api/periods');
  const bill = await first('/api/bills');
  const routes = {
    [KARI.email]: ['/', '/accounts', '/accounts/new', `/accounts/${account}`, `/accounts/${account}/edit`, '/journal', '/journal/new', `/journal/${await first('/api/journal')}`,
      '/customers', '/customers/new', `/customers/${customer}`, `/customers/${customer}?tab=statement`, `/customers/${customer}?tab=history`, `/customers/${customer}/edit`,
      '/suppliers', '/suppliers/new', `/suppliers/${supplier}`, `/suppliers/${supplier}/edit`,
      '/invoices', '/invoices/new', `/invoices/${invoice}`, `/invoices/${invoice}/credit`, `/invoices/${note}`, `/invoices/${draft}/edit`, '/reminders',
      '/bills', '/bills/new', `/bills/${bill}`, '/products', '/bank', '/bank/import', '/bank/reconcile/1', '/bank/rules', '/periods', `/periods/${period}`,
      '/reports/trial-balance', '/reports/profit-loss', '/reports/balance-sheet', '/reports/vat', '/reports/vat/2026-T5', '/reports/aged', '/reports/aged?side=payables',
      '/budget', '/budget/2025', '/admin/rates', '/audit', '/notifications', '/search?q=nord', '/settings', '/settings/profile', '/no-such-page'],
    [INGRID.email]: ['/admin/company', '/admin/users', '/admin/roles'],
  };
  const bad = [];
  for (const person of [KARI, INGRID]) {
    await as(person);
    for (const address of routes[person.email]) {
      await open(address);
      if (/Noe gikk galt|kunne ikke lastes|Decode/i.test(await page.evaluate('document.body.innerText'))) bad.push(`${address}: an error state is shown`);
      if (!await page.evaluate(dark)) bad.push(`${address}: not dark`);
      for (const problem of await checkPage(page)) bad.push(`${address}: ${problem}`);
      for (const text of await englishOnPage()) bad.push(`${address}: English "${text}"`);
    }
  }
  assert.deepEqual(bad, []);
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('every form that is refused says so in Norwegian, with its fields named in Norwegian', { timeout: 60000 * 5 }, async () => {
  await as(INGRID);
  const bad = [];
  const refuse = async (name, submit) => {
    await submit();
    await page.wait(`!!document.querySelector('[aria-invalid="true"], [role=alert]')`, `${name} is refused`);
    for (const text of await englishOnPage()) bad.push(`${name}: English "${text}"`);
    // The summary writes "field: message", so the field is looked up in front of the colon.
    const fields = await page.evaluate(`[...document.querySelectorAll('[id$=summary] a, [id$=summary] button, [role=alert] a, [role=alert] button')].map(e => e.textContent.trim())`);
    for (const text of fields) for (const part of text.split(/[:,]/).map(s => s.trim())) if (leftovers.includes(part)) bad.push(`${name}: English "${part}" in "${text}"`);
    for (const problem of await checkPage(page)) bad.push(`${name}: ${problem}`);
  };
  for (const address of ['/accounts/new', '/customers/new', '/suppliers/new', '/bills/new', '/invoices/new']) {
    await open(address);
    await refuse(address, () => page.evaluate(`document.querySelector('main form').requestSubmit()`));
    if (address === '/bills/new') await shoot('bill-refused-nb');
  }
  await open('/products');
  await page.click('#product-new');
  await page.wait(`!!document.getElementById('product-form')`, 'the product form');
  await refuse('product', () => page.click('#product-save'));
  await open('/bank/rules');
  await page.click('#bank-rule-new');
  await page.wait(`!!document.getElementById('bank-rule-form')`, 'the rule form');
  await refuse('bank rule', () => page.click('#bank-rule-save'));
  assert.deepEqual(bad, []);
});

test('J11 an invoice is issued and paid in two parts in Norwegian and dark; the English customer gets a light, English document', { timeout: 60000 * 5 }, async () => {
  await as(ANNA);
  const cookie = cookies[ANNA.email];
  const seven = (await api(app.url, cookie, 'GET', '/api/customers?pageSize=100')).body.items.find(customer => customer.number === 'C-00007');
  const abroad = (await api(app.url, cookie, 'GET', '/api/customers?pageSize=100')).body.items.find(customer => customer.language === 'en' && customer.active) || seven;
  const draft = await api(app.url, cookie, 'POST', '/api/invoices', { customerId: abroad.id, issueDate: '2026-12-01', currency: 'NOK', lines: [{ description: 'Repair', quantity: 2, unitPrice: 123456, vatBp: 2500 }] });
  assert.equal(draft.status, 201, draft.text);
  await open(`/invoices/${draft.body.id}`);
  await page.click('#invoice-issue');
  await page.click('#invoice-issue-dialog-confirm');
  await page.wait(`document.getElementById('invoice-pay')?.getAttribute('aria-disabled') !== 'true'`, 'issued');
  const get = async () => (await api(app.url, cookie, 'GET', `/api/invoices/${draft.body.id}`)).body;
  const pay = async amount => {
    await page.click('#invoice-pay');
    await page.wait(`!!document.getElementById('payment-amount')`, 'the payment form');
    if (amount) {
      await page.evaluate(`(() => { const e = document.getElementById('payment-amount'); e.focus(); e.select(); })()`);
      await page.send('Input.insertText', { text: amount });
    }
    await page.evaluate(`(() => { const e = document.getElementById('payment-payment-date'); e.focus(); e.select(); })()`);
    await page.send('Input.insertText', { text: '12.12.2026' });
    await page.key('Tab');
    await page.click('#payment-form-save');
    await page.wait(`!document.getElementById('payment-amount')`, 'the payment is registered');
  };
  await pay('1 000,50');
  assert.equal((await get()).paid, 100050, 'the comma is the decimal sign');
  await pay();
  assert.equal((await get()).status, 'paid');
  const text = await page.evaluate(`document.querySelector('main').innerText.replace(/\\s/g, ' ')`);
  assert.match(text, /3 086,40/, 'a space between thousands and a comma before the decimals');
  assert.doesNotMatch(text, /\d\.\d\d\b(?!\.)/, 'no decimal point');
  await shoot('invoice-nb-dark');
  await open(`/print/invoice/${draft.body.id}`);
  assert.equal(await page.evaluate(dark), false, 'paper is light');
  if (abroad.language === 'en') await see(page, 'Invoice');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

/** Tab until the element has the focus: nothing is clicked. */
async function tabTo(selector, most = 120) {
  for (let i = 0; i < most; i += 1) {
    if (await page.evaluate(`!!document.activeElement?.matches(${JSON.stringify(selector)})`)) return;
    await page.key('Tab');
  }
  assert.fail(`Tab does not reach ${selector}`);
}

test('J12 keys only: exact matches are accepted and undone, and the close is approved', { timeout: 60000 * 6 }, async () => {
  const cookie = cookies[ANNA.email];
  const customer = (await api(app.url, cookie, 'GET', '/api/customers?pageSize=5&country=NO&currency=NOK')).body.items[0];
  const draft = (await api(app.url, cookie, 'POST', '/api/invoices', { customerId: customer.id, issueDate: '2026-12-10', currency: 'NOK', lines: [{ description: 'Vare', quantity: 1, unitPrice: 77700, vatBp: 2500 }] })).body;
  const invoice = (await api(app.url, cookie, 'POST', `/api/invoices/${draft.id}/issue`, {})).body;
  const form = new FormData();
  form.set('bankAccountId', '2');
  form.set('file', new Blob([`date,text,amount,reference,kid\n2026-12-11,Betaling,${(invoice.gross / 100).toFixed(2)},,${invoice.kid}\n`], { type: 'text/csv' }), 'keys.csv');
  const staged = await (await fetch(`${app.url}/api/bank/imports`, { method: 'POST', body: form, headers: { Cookie: cookie, 'Idempotency-Key': 'keys-1' } })).json();
  assert.equal((await api(app.url, cookie, 'POST', `/api/bank/imports/${staged.id}/commit`, { acceptExact: false })).status, 200);
  const status = async () => (await api(app.url, cookie, 'GET', `/api/invoices/${invoice.id}`)).body.status;
  await as(ANNA);
  await open('/bank/reconcile/2');
  await tabTo('#reconcile-accept-exact');
  await page.key('Enter');
  await page.wait(`document.getElementById('reconcile-exact-dialog')?.contains(document.activeElement) || document.activeElement?.closest('[role=alertdialog],[role=dialog]')`, 'the confirmation has the focus');
  await tabTo('#reconcile-exact-dialog-confirm', 10);
  await page.key('Enter');
  await page.wait(`[...document.querySelectorAll('button')].some(b => b.textContent.trim() === 'Angre alle')`, 'the toast');
  assert.equal(await status(), 'paid');
  for (let i = 0; i < 150 && !await page.evaluate(`document.activeElement?.textContent.trim() === 'Angre alle'`); i += 1) await page.key('Tab');
  await page.key('Enter');
  await page.wait(`!!document.getElementById('reconcile-accept-exact')`, 'the lines are open again');
  assert.equal(await status(), 'issued');

  // The close: Anna asked for it, Kari approves with the keyboard.
  const period = (await api(app.url, cookie, 'GET', '/api/periods?pageSize=100')).body.items.find(p => p.label === '2026-11');
  for (const line of (await api(app.url, cookie, 'GET', '/api/bank/transactions?status=open&pageSize=200')).body.items.filter(l => l.date.startsWith('2026-11'))) {
    await api(app.url, cookie, 'POST', `/api/bank/transactions/${line.id}/ignore`, {});
  }
  const asked = await api(app.url, cookie, 'POST', `/api/periods/${period.id}/request-close`, { note: '' });
  assert.ok(asked.status < 300, asked.text);
  await as(KARI);
  await open(`/periods/${period.id}`);
  await tabTo('#period-approve');
  await page.key('Enter');
  await page.wait(`!!document.getElementById('period-dialog-confirm')`, 'the dialog');
  await tabTo('#period-dialog-confirm', 10);
  await page.key('Enter');
  await page.wait(`document.body.innerText.includes('Totalene er uendret siden lukking') || !document.getElementById('period-approve')`, 'closed');
  assert.equal((await api(app.url, cookie, 'GET', `/api/periods/${period.id}`)).body.status, 'closed');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('six dialogs give the focus back to the button that opened them', { timeout: 60000 * 4 }, async () => {
  await as(INGRID);
  const cookie = cookies[ANNA.email];
  const invoice = (await api(app.url, cookie, 'GET', '/api/invoices?status=issued&kind=invoice&currency=NOK')).body.items.find(i => !i.overdue).id;
  const draft = (await api(app.url, cookie, 'GET', '/api/invoices?status=draft')).body.items[0].id;
  for (const [address, opener] of [[`/invoices/${invoice}`, 'invoice-pay'], [`/invoices/${invoice}`, 'invoice-write-off'], [`/invoices/${invoice}`, 'invoice-hold'],
    [`/invoices/${draft}`, 'invoice-issue'], ['/products', 'product-new'], ['/bank/rules', 'bank-rule-new']]) {
    await open(address);
    await page.wait(`!!document.getElementById('${opener}')`, opener);
    await page.evaluate(`document.getElementById('${opener}').focus()`);
    await page.key('Enter');
    await page.wait(`!!document.activeElement?.closest('[role=dialog],[role=alertdialog],dialog')`, `${opener} opens a dialog with the focus in it`);
    await page.key('Escape');
    await page.wait(`document.activeElement?.id === '${opener}'`, `the focus is on ${opener} again`);
  }
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});
