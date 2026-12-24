// J14: the eight steps of the demo script (plan section 1; the guided tour of the README) as one run
// through the browser, in English and again in Norwegian, signed in as Anna Berg and then as Kari
// Hansen. The texts of the second run are looked up in src/Copy, so the two runs press the same controls.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, byRole, checkPage, copyPairs, click, fill, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };
const KARI = { email: 'kari.controller@ledger.example', password: 'ledger-controller-1' };
const CTRL = process.platform === 'darwin' ? 4 : 2;

let app;
let page;
let cookie;
let lang;

const pairs = copyPairs();
/** An English text of the app in the language of the run. */
function t(english) {
  if (lang === 'en') return english;
  const found = pairs.find(([en]) => en === english);
  assert.ok(found, `src/Copy has no text "${english}"`);
  return found[1];
}
const either = (en, nb) => lang === 'en' ? en : nb;
/** The text the app writes for an amount: Norwegian has a space and a comma. */
const spaces = text => text.replace(/[\u00a0\u202f]/g, ' ');

before(async () => {
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
});

after(async () => {
  await page?.close();
});

async function settled() {
  await page.wait(`!document.querySelector('[aria-busy="true"]') && !/Loading|Laster/.test(document.body.innerText)`, 'loading to end');
  await frames(page);
}

async function chord(first, second) {
  await page.evaluate(`document.activeElement && document.activeElement.blur && document.activeElement.blur()`);
  await page.key(first);
  await page.key(second);
  await frames(page);
}

// Type into a searching select and click the option that carries the text.
async function pick(label, search, optionText) {
  await click(page, 'combobox', label);
  await page.send('Input.insertText', { text: search });
  await frames(page);
  const option = `Array.from(document.querySelectorAll('[role=option]')).find(e => e.textContent.includes(${JSON.stringify(optionText)}))`;
  await page.wait(`!!(${option})`, `the option ${optionText}`);
  // The typed search is answered after its pause: click only when the option has stopped moving.
  await page.wait(`(async () => { const top = () => (${option})?.getBoundingClientRect().top; const first = top();
    await new Promise(r => setTimeout(r, 700)); return first !== undefined && top() === first; })()`, `the option ${optionText} at rest`);
  const at = await page.evaluate(`(() => { const e = ${option}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...at, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...at, button: 'left', clickCount: 1 });
  await frames(page);
}

// Click the visible button whose whole text is `text` inside the open dialog.
async function clickInDialog(label) {
  const target = `Array.from(document.querySelectorAll('[role=dialog] button,[role=alertdialog] button,dialog button')).find(b => b.textContent.trim() === ${JSON.stringify(label)} && b.getBoundingClientRect().width > 0)`;
  await page.wait(`!!(${target})`, `the dialog button ${label}`);
  const at = await page.evaluate(`(() => { const e = ${target}; const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...at, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...at, button: 'left', clickCount: 1 });
  await frames(page);
}

const gridCell = (row, column) => `entry-grid_-_c_-_${row}_-_${column}`;

async function clickElement(id) {
  const position = await page.evaluate(`(() => { const e = document.getElementById(${JSON.stringify(id)}); e.scrollIntoView({ block: 'center' });
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

const cellText = (row, column) => page.evaluate(`document.getElementById(${JSON.stringify(gridCell(row, column))}).textContent.replace(/\\s*\\((changed|endret)\\)\\s*$/, '').trim()`);

/** Follows a link of the side navigation and waits for its page. */
async function go(address, heading) {
  const target = `document.querySelector('nav a[href=${JSON.stringify(address)}]')`;
  await page.wait(`!!${target}`, `the link to ${address}`);
  await page.evaluate(`${target}.click()`);
  await page.wait(`location.pathname === ${JSON.stringify(address)} && document.querySelector('h1')?.textContent.trim() === ${JSON.stringify(t(heading))}`, `the page ${heading}`);
  await settled();
}

const pathIs = (re, what) => page.wait(`${re}.test(location.pathname)`, what);
const text = () => page.evaluate('document.body.innerText');

const line = (n, label) => `${either('Line', 'Linje')} ${n}, ${t(label)}`;

async function demo() {
  // 1. The dashboard. The sign-in page follows the browser, the rest the person's own choice.
  await signIn(page, app.url, ANNA, t('Dashboard'));
  await settled();
  for (const label of ['Cash at bank', 'Receivables', 'VAT payable', 'Bank lines to reconcile'])
    await page.wait(`${JSON.stringify(either([label], pairs.filter(([en]) => en === label).map(([, nb]) => nb)))}.some(l => document.getElementById('main-content')?.innerText.includes(l) ?? document.body.innerText.includes(l))`, `the tile ${label}`);
  assert.match(await page.evaluate(`document.getElementById('tile-bank').innerText`), /\b14\b/, '14 bank lines to reconcile');
  assert.match(await page.evaluate(`document.getElementById('tile-receivables').innerText`), either(/overdue/, /forfalt/i), 'receivables with the overdue part');
  await page.wait(`!!document.getElementById('dashboard-forecast')`, 'the cash forecast');

  // 2. The workbench (the `g b` chord belongs to S24; the nav link does the same).
  await go('/bank', 'Bank accounts');
  await page.evaluate(`document.querySelector('a[href="/bank/reconcile/1"]').click()`);
  await pathIs('/^\\/bank\\/reconcile\\/1/', 'the workbench');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === ${JSON.stringify(t('Reconciliation'))}`, 'the heading');
  await settled();
  const open = async () => (await api(app.url, cookie, 'GET', '/api/bank/accounts')).body.items.find(a => a.id === 1).openCount;
  assert.equal(await open(), 14);
  await click(page, 'button', either('Accept 9 exact matches', 'Godta 9 eksakte treff'));
  await page.wait(`/whose KID and amount equal|linjer med KID/.test(document.querySelector('[role=dialog],[role=alertdialog],dialog')?.innerText ?? '')`, 'the confirmation');
  const confirmation = await page.evaluate(`document.querySelector('[role=dialog],[role=alertdialog],dialog')?.innerText ?? ''`);
  assert.match(confirmation, /9/, 'the confirmation names the count');
  assert.match(spaces(confirmation), either(/176,685\.53/, /176 685,53/), 'and the sum');
  await page.click('#reconcile-exact-dialog-confirm');
  await see(page, t('Exact matches accepted'));
  assert.equal(await open(), 5, 'the counter fell to 5');
  const left = (await api(app.url, cookie, 'GET', '/api/bank/transactions?account=1&status=open&pageSize=50&sort=date&dir=asc')).body.items;
  await page.click(`#reconcile-line-${left[0].id}`);
  await page.key('j');
  await frames(page);
  assert.equal(await page.evaluate(`document.activeElement?.id`), 'reconcile-line-394', 'j moved to the two-invoice line');
  await see(page, either('Accept suggestion 1', 'Godta forslag 1'));
  await see(page, either('2 invoices', '2 fakturaer'));
  await page.key('m');
  await page.wait(`!document.getElementById('reconcile-line-394')`, 'the two invoices are paid');
  assert.equal(await open(), 4);
  // Telenor: c opens the entry dialog.
  await page.key('c');
  await page.wait(`!!document.querySelector('[role=dialog],[role=alertdialog],dialog')`, 'the entry dialog');
  await pick(t('Account'), '6900', '6900');
  await pick(t('VAT code'), '1', '1');
  await clickInDialog(t('Create entry'));
  await page.wait(`!document.getElementById('reconcile-line-395')`, 'the Telenor line is booked');
  assert.equal(await open(), 3);
  // The line that equals a payment registered by hand: "Already in the ledger"; m links it, posts nothing.
  const entries = async () => (await api(app.url, cookie, 'GET', '/api/journal?pageSize=1')).body.total;
  await page.click('#reconcile-line-396');
  await page.wait(`/Posts nothing|Bokfører ingenting|Bokfører ikke/.test(document.body.innerText)`, 'the link suggestion');
  const before = await entries();
  await page.key('m');
  await page.wait(`!document.getElementById('reconcile-line-396')`, 'the linked line leaves');
  assert.equal(await entries(), before, 'nothing was posted');
  assert.equal(await open(), 2);

  // 3. The journal: a new entry from the example, in EUR, balanced on the last line, posted with Mod+Enter.
  await go('/journal', 'Journal');
  // (the `g j` and `n` shortcuts belong to S24; the button does the same)
  await click(page, 'link', t('New journal entry'));
  await page.wait(`location.pathname === '/journal/new'`, 'the new entry');
  await page.wait(`!!document.getElementById('entry-grid-grid')`, 'the grid');
  await page.wait(`!document.getElementById('post-reason')?.textContent.match(/loading|lastes/)`, 'the chart');
  await fill(page, t('Memo'), 'Demo EUR-bilag');
  await click(page, 'button', t('Example to paste'));
  await page.wait(`!!document.getElementById('paste-example-text')`, 'the example');
  const example = await page.evaluate(`document.getElementById('paste-example-text').value`);
  await page.key('Escape');
  assert.equal(example.split('\n').length, 6, 'six lines to paste');
  await clickElement(gridCell(1, 'account'));
  await page.evaluate(`(() => { const box = document.activeElement; box.value = ${JSON.stringify(example)};
    box.dispatchEvent(new InputEvent('input', { inputType: 'insertFromPaste', data: null, bubbles: true })); })()`);
  await frames(page);
  await page.wait(`document.getElementById(${JSON.stringify(gridCell(6, 'credit'))}).textContent.trim() !== ''`, 'the pasted rows');
  await clickElement('entry-currency');
  await click(page, 'option', 'EUR');
  await page.wait(`document.getElementById('entry-rate') && document.getElementById('entry-rate').value !== ''`, 'the rate');
  await page.wait(`!!document.getElementById('total-difference') && !!document.getElementById('base-debit')`, 'debit, credit and difference with NOK beside EUR');
  // Take the last credit away: the difference shows, and the button fills it.
  const last = await cellText(6, 'credit');
  await clickElement(gridCell(6, 'credit'));
  await page.key('Backspace');
  await page.key('Enter');
  await page.wait(`document.getElementById('post-entry').getAttribute('aria-disabled') === 'true'`, 'Save disabled with a difference');
  await page.wait(`(document.getElementById('total-difference')?.textContent ?? '').replace(/[\\u00a0\\u202f]/g, ' ').includes(${JSON.stringify(either('1,250.50', '1 250,50'))})`, 'the difference');
  for (let attempt = 0; attempt < 3 && await page.evaluate(`document.getElementById('post-entry').getAttribute('aria-disabled') === 'true'`); attempt++) {
    await click(page, 'button', t('Balance on last line'));
    await new Promise(r => setTimeout(r, 400));
  }
  await page.wait(`document.getElementById('post-entry').getAttribute('aria-disabled') !== 'true'`, 'balanced');
  assert.equal(await cellText(6, 'credit'), last, 'the last line took the difference');
  await clickElement(gridCell(1, 'memo'));
  await page.key('Enter', CTRL);
  await page.wait(`/^\\/journal\\/\\d+$/.test(location.pathname)`, 'the posted entry');
  await see(page, t('Debit NOK'));
  assert.match(await text(), /EUR/, 'the entry page shows EUR');

  // 4. An invoice in EUR for the German customer C-00007.
  const customers = (await api(app.url, cookie, 'GET', '/api/customers?pageSize=100')).body.items;
  const german = customers.find(c => c.number === 'C-00007');
  assert.ok(german, 'the seed has the German customer');
  const products = (await api(app.url, cookie, 'GET', '/api/products?pageSize=5&active=true')).body.items;
  await go('/invoices', 'Invoices');
  await click(page, 'link', t('New invoice'));
  await page.wait(`!!document.querySelector('#invoice-form')`, 'the editor');
  await pick(t('Customer'), german.name.slice(0, 12), german.name);
  await pick(line(1, 'Product'), products[0].sku, products[0].sku);
  await click(page, 'button', t('Add line'));
  await pick(line(2, 'Product'), products[1].sku, products[1].sku);
  await fill(page, line(1, 'Discount %'), '10');
  await see(page, t('Export, zero-rated'));
  assert.deepEqual(await page.evaluate(`${JSON.stringify([line(1, 'VAT code'), line(2, 'VAT code')])}.map(l => [...document.querySelectorAll('label')].some(e => e.getClientRects().length && e.textContent.trim().startsWith(l)) ? '' : l)`), ['', '']);
  await click(page, 'button', t('Save draft'));
  await page.wait(`/^\\/invoices\\/\\d+$/.test(location.pathname)`, 'the draft page');
  const draftId = Number(await page.evaluate('location.pathname.split("/").pop()'));
  const draft = (await api(app.url, cookie, 'GET', `/api/invoices/${draftId}`)).body;
  assert.deepEqual(draft.lines.map(l => l.vatCode), ['52', '52'], 'both lines are code 52');
  assert.ok(draft.lines[0].discountBp > 0, 'a discount');
  assert.equal(draft.currency, 'EUR');
  await click(page, 'button', t('Issue invoice'));
  await see(page, t('Issue the invoice?'));
  await clickInDialog(t('Post and issue'));
  await page.wait(`/INV-\\d+/.test(document.querySelector('h1')?.textContent ?? '')`, 'the number in the heading');
  const issued = (await api(app.url, cookie, 'GET', `/api/invoices/${draftId}`)).body;
  assert.match(issued.number, /^INV-\d{6}$/, 'a number');
  assert.match(issued.kid, /^\d{14}$/, 'a KID');
  await see(page, issued.kid);
  // Print opens a new tab; the same address is opened here.
  const href = await page.evaluate(`document.getElementById('invoice-print').getAttribute('href')`);
  assert.match(href, /^\/print\/invoice\/\d+/, 'the print link');
  await page.navigate(app.url + href);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(issued.number)})`, 'the print text');
  const printed = await text();
  assert.match(printed, /Invoice/, 'the print view is in English, the customer\'s language');
  assert.doesNotMatch(printed, /Faktura|Forfall/, 'no Norwegian words');
  assert.match(printed, /zero-rated/i, 'the export line says zero-rated');

  await page.navigate(app.url + '/');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === ${JSON.stringify(t('Dashboard'))}`, 'the dashboard again');
  await settled();

  // 5. Profit and loss, this year against last year: a revenue amount, its ledger, a line, the invoice.
  await go('/reports/profit-loss', 'Profit and loss');
  await page.wait(`!!document.querySelector('table tbody a[href^="/accounts/"]')`, 'amount links');
  const links = await page.evaluate(`[...document.querySelectorAll('table tbody a[href^="/accounts/"]')].map(a => ({ href: a.getAttribute('href'), text: a.textContent.trim() }))`);
  const revenue = links[0];
  await page.evaluate(`document.querySelector('table tbody a[href=${JSON.stringify(revenue.href)}]').click()`);
  await page.wait(`location.pathname === ${JSON.stringify(revenue.href.split('?')[0])}`, 'the account ledger');
  await page.wait(`!!document.querySelector('a[href^="/journal/"]')`, 'ledger lines');
  const ledgerLines = (await api(app.url, cookie, 'GET', `/api${revenue.href.split('?')[0]}/lines?pageSize=100&${revenue.href.split('?')[1] ?? ''}`)).body.items;
  let invoiceNumber = '';
  for (const line of ledgerLines) {
    const entry = (await api(app.url, cookie, 'GET', `/api/journal/${line.entryId}`)).body;
    if (entry.source === 'invoice') { invoiceNumber = entry.number; break; }
  }
  assert.ok(invoiceNumber, 'an entry posted by an invoice on the revenue account');
  await page.evaluate(`[...document.querySelectorAll('a[href^="/journal/"]')].find(a => a.textContent.trim() === ${JSON.stringify(invoiceNumber)}).click()`);
  await page.wait(`!!document.querySelector('main a[href^="/invoices/"]')`, 'the source link to the invoice');
  await page.evaluate(`document.querySelector('main a[href^="/invoices/"]').click()`);
  await page.wait(`/^\\/invoices\\/\\d+$/.test(location.pathname)`, 'the invoice');
  await see(page, t('Issued'));

  // 6. VAT: the last ended term, the reconciliation box at 0, code 3 and its lines.
  await go('/reports/vat', 'VAT terms');
  await click(page, 'link', '2026-T5');
  await page.wait(`location.pathname === '/reports/vat/2026-T5'`, 'the return of T5');
  await page.wait(`(document.getElementById('vat-difference')?.innerText ?? '').includes(${JSON.stringify(t('Reconciles'))})`, 'the box reconciles');
  await click(page, 'button', '3');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(either('Lines with VAT code 3', 'Linjer med mva-kode 3'))}) && !!document.querySelector('#vat-lines-body a[href^="/journal/"]')`, 'the lines of code 3');

  // 7. Periods: last month, one failing item, fix it from the bank screen, request, approve as Kari, post into it.
  await go('/periods', 'Periods');
  await click(page, 'link', '2026-11');
  await page.wait(`/^\\/periods\\/\\d+$/.test(location.pathname)`, 'the workspace of November');
  const periodPath = await page.evaluate('location.pathname');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(t('Close checklist'))}) && document.body.innerText.includes(${JSON.stringify(either('1 to fix', '1 å rette'))})`, 'one failing item');
  assert.match(await text(), /bank line|banklinje/i, 'the failing item is about the bank line');
  // The failing item links to the bank lines; the workbench takes Bank charges to 7770.
  const itemLink = await page.evaluate(`[...document.querySelectorAll('main a[href]')].map(a => a.getAttribute('href')).find(h => h.startsWith('/bank'))`);
  assert.ok(itemLink, 'the failing item has a link to the bank lines');
  await page.evaluate(`[...document.querySelectorAll('main a[href]')].find(a => a.getAttribute('href').startsWith('/bank')).click()`);
  await page.wait(`location.pathname.startsWith('/bank')`, 'the bank screen');
  await page.navigate(app.url + '/bank/reconcile/1');
  await page.wait(`!!document.getElementById('reconcile-line-384')`, 'the Bank charges line');
  await page.click('#reconcile-line-384');
  await see(page, t('No suggestions'));
  await page.key('c');
  await page.wait(`!!document.querySelector('[role=dialog],[role=alertdialog],dialog')`, 'the entry dialog');
  await pick(t('Account'), '7770', '7770');
  await clickInDialog(t('Create entry'));
  await page.wait(`!document.getElementById('reconcile-line-384')`, 'Bank charges is booked');
  await page.navigate(app.url + periodPath);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(t('Close checklist'))}) && !/to fix|å rette/.test(document.body.innerText)
    && document.getElementById('period-request')?.getAttribute('aria-disabled') !== 'true'`, 'the checklist is green and the request is enabled');
  await click(page, 'button', t('Request close'));
  await page.wait(`!!document.querySelector('[role=dialog],[role=alertdialog],dialog')`, 'the request dialog');
  await clickInDialog(t('Request close'));
  await page.wait(`document.body.innerText.includes(${JSON.stringify(t('Awaiting approval'))})`, 'the request is in');

  // Kari Hansen approves.
  await page.send('Network.clearBrowserCookies');
  await page.evaluate('localStorage.clear()');
  await signIn(page, app.url, KARI, t('Dashboard'));
  await settled();
  await page.navigate(app.url + periodPath);
  await page.wait(`!!document.getElementById('period-approve')`, 'the approve button');
  await click(page, 'button', t('Approve close'));
  await page.wait(`!!document.querySelector('[role=dialog],[role=alertdialog],dialog')`, 'the approve dialog');
  await clickInDialog(t('Approve close'));
  await page.wait(`document.body.innerText.includes(${JSON.stringify(t('Totals unchanged since close'))})`, 'the period is closed');

  // Posting into the closed month is refused with a message that names the period.
  await page.navigate(app.url + '/journal/new');
  await page.wait(`!!document.getElementById('entry-grid-grid')`, 'the grid');
  await page.wait(`!document.getElementById('post-reason')?.textContent.match(/loading|lastes/)`, 'the chart');
  await fill(page, t('Memo'), 'Demo i lukket periode');
  await fill(page, t('Date'), '2026-11-20');
  await click(page, 'button', t('Example to paste'));
  await page.wait(`!!document.getElementById('paste-example-text')`, 'the example');
  const again = await page.evaluate(`document.getElementById('paste-example-text').value`);
  await page.key('Escape');
  await clickElement(gridCell(1, 'account'));
  await page.evaluate(`(() => { const box = document.activeElement; box.value = ${JSON.stringify(again)};
    box.dispatchEvent(new InputEvent('input', { inputType: 'insertFromPaste', data: null, bubbles: true })); })()`);
  await frames(page);
  await page.wait(`document.getElementById('post-entry').getAttribute('aria-disabled') !== 'true'`, 'the entry balances');
  await clickElement(gridCell(1, 'memo'));
  await page.key('Enter', CTRL);
  await page.wait(`/The period 2026-11 is closed|Perioden 2026-11 er lukket/.test(document.body.innerText)`, 'a refusal that names the period');
  assert.equal(await page.evaluate('location.pathname'), '/journal/new', 'nothing was posted');

  // 8. Settings: Norwegian and dark. The invoice of step 4 still prints light and in English.
  page.errors.length = 0;
  await page.navigate(app.url + '/settings');
  await page.wait(`!!document.getElementById('settings-language')`, 'the settings');
  await choose('settings-language', t('Norwegian'));
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Innstillinger'`, 'the settings in Norwegian');
  await choose('settings-mode', 'Mørk');
  await page.wait(`getComputedStyle(document.body).colorScheme === 'dark' || ${lightness('document.body')} < 80`, 'the dark page');
  await page.navigate(app.url + href);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(issued.number)})`, 'the print text');
  // The first line is the print button, which speaks the reader's language.
  const paper = whole => whole.split('\n').slice(1).join('\n');
  assert.equal(paper(await text()), paper(printed), 'the document did not change with the reader\'s settings');
  assert.ok(await page.evaluate(`${lightness('document.body')} > 200`), 'and is light');
}

// How light the background behind an element is, 0 to 255.
const lightness = element => `(() => { for (let e = ${element}; e; e = e.parentElement) {
  const c = getComputedStyle(e).backgroundColor.match(/[\\d.]+/g); if (c && (c.length < 4 || Number(c[3]) > 0)) return (Number(c[0]) + Number(c[1]) + Number(c[2])) / 3; }
  return 255; })()`;

// A SegmentedControl is a group of radio inputs that share the control's id as their name.
async function choose(id, label) {
  const target = `[...document.querySelectorAll('input[type=radio][name=${JSON.stringify(id)}]')].find(i => [...i.labels].some(l => l.textContent.trim() === ${JSON.stringify(label)}))`;
  await page.wait(`!!(${target})`, `the choice ${label}`);
  await page.evaluate(`(${target}).click()`);
  await frames(page);
}

for (const language of ['en', 'nb'])
  test(`J14 the eight demo steps, ${language === 'en' ? 'in English' : 'in Norwegian'}`, { timeout: 60000 * 10 }, async () => {
    lang = language;
    app = await startApp({ name: 'ledger' });
    try {
      cookie = await sessionCookie(app.url, ANNA);
      for (const person of [ANNA, KARI])
        assert.equal((await api(app.url, await sessionCookie(app.url, person), 'PUT', '/api/preferences', { locale: lang, mode: 'light', density: 'comfortable' })).status, 200);
      await page.navigate(app.url + '/');
      await page.send('Network.clearBrowserCookies');
      await page.evaluate('localStorage.clear()');
      await demo();
    } finally {
      await app.close();
    }
  });
