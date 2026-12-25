// Browser cases for the journal entry grid (S11): J1 six lines in EUR, J2 paste and errors, copy to new.
// Split from browser.test.mjs (RB). One server and one browser for the file.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, byRole, click, fill, frames, problems, see, sessionCookie, shoot, startApp } from './server.mjs';

const HASH = process.env.LEDGER_HASH === '1';
const route = path => (HASH ? '/#' + path : path);
const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };
const KARI = { email: 'kari.controller@ledger.example', password: 'ledger-controller-1' };

let app;
let page;
let cookie;

before(async () => {
  app = await startApp({ name: 'ledger' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  cookie = await sessionCookie(app.url, KARI);
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function settled(heading) {
  await page.wait(`document.querySelector('h1') && ${heading ? `document.querySelector('h1').textContent.trim() === ${JSON.stringify(heading)}` : 'true'}`, `heading ${heading || ''}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]') && !document.body.innerText.includes('Loading')`, 'loading to end');
  await frames(page);
}

async function visit(path) {
  const pathname = new URL(app.url + path).pathname;
  await page.send('Page.navigate', { url: app.url + route(path) });
  await page.wait(`location.pathname === ${JSON.stringify(HASH ? '/' : pathname)} && document.readyState === 'complete'`, `the address ${path}`);
  await page.wait(`document.querySelector('h1')`, `a heading at ${path}`);
}

// ---- S11: the journal entry grid ----

const gridCell = (row, column) => `entry-grid_-_c_-_${row}_-_${column}`;

async function clickElement(id) {
  const position = await page.evaluate(`(() => { const e = document.getElementById(${JSON.stringify(id)}); e.scrollIntoView({ block: 'center' });
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

// Click a cell, start editing it with an empty text (Backspace, as in a spreadsheet), type, and
// commit (Enter): as a person does.
async function typeCell(row, column, text, { commit = true } = {}) {
  await clickElement(gridCell(row, column));
  await page.key('Backspace');
  await page.send('Input.insertText', { text });
  if (commit) await page.key('Enter');
}

const cellText = (row, column) => page.evaluate(`document.getElementById(${JSON.stringify(gridCell(row, column))}).textContent.replace(/\\s*\\((changed|endret)\\)\\s*$/, '').trim()`);
const postDisabled = () => page.evaluate(`document.getElementById('post-entry').getAttribute('aria-disabled') === 'true'`);
const CTRL = process.platform === 'darwin' ? 4 : 2;

async function signInAsOn(user, path, { grid = true } = {}) {
  await page.send('Network.clearBrowserCookies');
  await visit(path);
  await page.wait(`!!document.querySelector('input[type=email],input[autocomplete=username]')`, 'the sign-in form');
  await fill(page, 'Email', user.email);
  await fill(page, 'Password', user.password);
  await page.key('Enter');
  if (!grid) return;
  await page.wait(`!!document.getElementById('entry-grid-grid')`, 'the grid');
  await page.wait(`!document.getElementById('post-reason')?.textContent.includes('loading')`, 'the chart');
}

async function chooseCurrency(code) {
  await clickElement('entry-currency');
  await page.wait(`!!${byRole('option', code)}`, `the option ${code}`);
  await click(page, 'option', code);
  await page.wait(`document.getElementById('entry-rate') && document.getElementById('entry-rate').value !== ''`, 'the rate from the table');
}

// J1: six lines typed in EUR; unbalanced shows the difference and a disabled Save; Balance on last
// line; `?` and `n` typed in a memo cell stay in the cell; Mod+Enter on a cell that is not being
// edited posts the entry; the entry balances in NOK and so does the trial balance.
test('J1 journal entry: six lines in EUR, the difference, balance on last line, ? and n in a memo, Mod+Enter', { timeout: 60000 * 6 }, async () => {
  await signInAsOn(ANNA, '/journal/new');
  await fill(page, 'Memo', 'J1 seks linjer');
  await chooseCurrency('EUR');
  assert.ok(await postDisabled(), 'Save is disabled on an empty entry');
  const lines = [
    ['1920', 'Bank', '800', '', ''], ['1910', 'Cash', '200', '', ''], ['3100', 'Sale', '', '300', '3'],
    ['3110', 'Consulting', '', '200', ''], ['6540', 'Software', '100', '', '1'], ['1930', 'Savings', '', '500', ''],
  ];
  for (const [i, [account, memo, debit, credit, vat]] of lines.entries()) {
    const row = i + 1;
    await typeCell(row, 'account', account);
    await typeCell(row, 'memo', memo);
    if (debit) await typeCell(row, 'debit', debit);
    if (credit) await typeCell(row, 'credit', credit);
    if (vat) await typeCell(row, 'vat', vat);
  }
  assert.equal(await cellText(1, 'name'), 'Operating bank account', 'the account name is looked up');
  await see(page, 'Debit and credit differ by');
  assert.ok(await postDisabled(), 'Save is disabled while the entry does not balance');
  assert.match(await page.evaluate(`document.getElementById('total-difference').textContent`), /100\.00/, 'the difference is shown');
  assert.match(await page.evaluate(`document.getElementById('vat-preview').textContent`), /Line 3: 3100 .*net.*VAT/, 'the VAT preview names the generated lines');
  assert.ok(await page.evaluate(`!!document.getElementById('base-debit')`), 'the NOK totals are shown beside EUR');
  await click(page, 'button', 'Balance on last line');
  await page.wait(`document.getElementById('post-entry').getAttribute('aria-disabled') !== 'true'`, 'Save enabled once balanced');
  assert.equal(await cellText(6, 'credit'), '600.00', 'the last line took the difference');
  // A printable key on a cell starts editing it: `?` and `n` are text, no overlay opens.
  await clickElement(gridCell(7, 'memo'));
  await page.key('?');
  await page.send('Input.insertText', { text: 'n' });
  await page.key('Enter');
  assert.equal(await cellText(7, 'memo'), '?n', '? and n ended up in the memo cell');
  assert.ok(await page.evaluate(`!document.querySelector('[role=dialog]')`), 'no overlay opened');
  await clickElement(gridCell(7, 'memo'));
  await page.key('Delete');
  assert.equal(await cellText(7, 'memo'), '', 'Delete empties the cell');
  // The focus is on a cell that is not being edited: Mod+Enter goes past the grid to the page.
  await clickElement(gridCell(1, 'memo'));
  await page.key('Enter', CTRL);
  await page.wait(`/^\\/journal\\/\\d+$/.test(location.pathname)`, 'the posted entry');
  const id = Number(await page.evaluate('location.pathname.split("/")[2]'));
  const entry = (await api(app.url, cookie, 'GET', `/api/journal/${id}`)).body;
  assert.equal(entry.currency, 'EUR');
  assert.ok(entry.ratePpm > 0 && entry.ratePpm !== 1000000, 'the rate came from the table');
  assert.equal(entry.lineItems.filter(l => l.generated).length, 2, 'two generated VAT lines');
  const sum = key => entry.lineItems.reduce((total, l) => total + l[key], 0);
  assert.equal(sum('baseDebit'), sum('baseCredit'), 'base debit equals base credit');
  assert.equal(sum('debit'), sum('credit'), 'debit equals credit');
  const trial = (await api(app.url, cookie, 'GET', '/api/reports/trial-balance')).body;
  assert.equal(trial.debit, trial.credit, 'the trial balance still balances');
  assert.deepEqual(problems(page, /401|403|422|Failed to load resource/), []);
});

// J2: the example pasted in English and in Norwegian; an unknown code is listed with a button that
// focuses its cell; an account deactivated by someone else comes back as the server's 422 on the
// cell; Mod+Enter posts while a cell is being edited.
test('J2 grid paste and errors: example in two languages, unknown code, server 422 on a cell, Mod+Enter while editing', { timeout: 60000 * 8 }, async () => {
  const exampleText = async () => {
    await click(page, 'button', 'Example to paste');
    await page.wait(`!!document.getElementById('paste-example-text')`, 'the example');
    const text = await page.evaluate(`document.getElementById('paste-example-text').value`);
    await page.key('Escape');
    return text;
  };
  const pasteExample = async text => {
    await clickElement(gridCell(1, 'account'));
    // The grid reads a paste from the `input` event (`insertFromPaste`) of its hidden box, not from
    // the `paste` event, so a synthetic ClipboardEvent (page.paste) only types the text. The same
    // event the browser sends for Ctrl+V is made here (FINDINGS 20).
    await page.evaluate(`(() => { const box = document.activeElement; box.value = ${JSON.stringify(text)};
      box.dispatchEvent(new InputEvent('input', { inputType: 'insertFromPaste', data: null, bubbles: true })); })()`);
    await frames(page);
    await page.wait(`document.getElementById(${JSON.stringify(gridCell(6, 'credit'))}).textContent.trim() !== ''`, 'the pasted rows');
  };
  await signInAsOn(ANNA, '/journal/new');
  await fill(page, 'Memo', 'J2 innliming');
  const english = await exampleText();
  assert.equal(english.split('\n').length, 6, 'six lines to paste');
  assert.match(english, /1,250\.50/, 'amounts in the English number format');
  await pasteExample(english);
  assert.equal(await cellText(1, 'account'), '1920');
  assert.equal(await cellText(3, 'vat'), '3', 'a pasted VAT code is one of the labels');
  await page.wait(`document.getElementById('post-entry').getAttribute('aria-disabled') !== 'true'`, 'the pasted example balances');

  // An unknown code is listed, and its button focuses the cell.
  await typeCell(3, 'account', '9999');
  await page.wait(`document.getElementById('entry-problems')?.textContent.includes('No account has the code 9999')`, 'the problem is listed');
  assert.ok(await postDisabled(), 'Save is disabled with a problem');
  await click(page, 'button', 'Go to the cell: Line 3, Account');
  assert.ok(await page.evaluate(`document.getElementById(${JSON.stringify(gridCell(3, 'account'))}).contains(document.activeElement)`), 'the button focused the cell');
  await typeCell(3, 'account', '3100');
  await page.wait(`!document.getElementById('entry-problems')`, 'the problem is gone');

  // Someone else deactivates a used account: the server's 422 lands on the cell.
  const bank = (await api(app.url, cookie, 'GET', '/api/accounts?pageSize=200')).body.items.find(a => a.code === '6540');
  const deactivated = await api(app.url, cookie, 'PUT', `/api/accounts/${bank.id}`, { code: bank.code, name: bank.name, kind: bank.kind, parentId: bank.parentId, active: false, version: bank.version });
  assert.equal(deactivated.status, 200, JSON.stringify(deactivated.body));
  await clickElement(gridCell(1, 'memo'));
  await page.key('Enter', CTRL);
  await page.wait(`document.getElementById('entry-problems')?.textContent.includes('inactive')`, 'the server problem on the cell');
  assert.match(await page.evaluate(`document.getElementById('entry-problems').textContent`), /Line 5, Account/, 'it names the line');
  await click(page, 'button', 'Go to the cell: Line 5, Account');
  assert.ok(await page.evaluate(`document.getElementById(${JSON.stringify(gridCell(5, 'account'))}).contains(document.activeElement)`), 'its button focuses the cell');
  // The fix is typed and left being edited: Mod+Enter posts with the text of the cell.
  await typeCell(5, 'account', '6800', { commit: false });
  await page.key('Enter', CTRL);
  await page.wait(`/^\\/journal\\/\\d+$/.test(location.pathname)`, 'the posted entry');
  const id = Number(await page.evaluate('location.pathname.split("/")[2]'));
  const entry = (await api(app.url, cookie, 'GET', `/api/journal/${id}`)).body;
  assert.ok(entry.lineItems.some(l => l.accountCode === '6800'), 'the text of the cell being edited was posted');
  assert.equal(entry.lineItems.filter(l => !l.generated).length, 6);

  // The same example in Norwegian.
  const choose = async (group, text) => {
    const target = `Array.from(document.querySelectorAll('input[type=radio][name="${group}"]')).find(i => (Array.from(i.labels || []).map(l => l.textContent).join(' ') || i.getAttribute('aria-label') || '').trim() === ${JSON.stringify(text)})`;
    await page.wait(`!!${target}`, `the option ${text}`);
    await page.evaluate(`${target}.click()`);
    await frames(page);
  };
  await visit('/settings');
  await choose('settings-language', 'Norwegian');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Innstillinger'`, 'Norwegian');
  await visit('/journal/new');
  await page.wait(`!!document.getElementById('entry-grid-grid')`, 'the grid in Norwegian');
  await fill(page, 'Tekst', 'J2 innliming nb');
  const norwegian = await (async () => {
    await click(page, 'button', 'Eksempel å lime inn');
    await page.wait(`!!document.getElementById('paste-example-text')`, 'the example');
    const text = await page.evaluate(`document.getElementById('paste-example-text').value`);
    await page.key('Escape');
    return text;
  })();
  assert.match(norwegian, /1\s250,50/, 'amounts in the Norwegian number format');
  await pasteExample(norwegian);
  assert.equal(await cellText(3, 'vat'), '3');
  // The Norwegian numbers were read: the entry balances, and the only problem is the account that was
  // deactivated above, which the freshly loaded chart now knows (in Norwegian).
  await page.wait(`/^0,00/.test(document.getElementById('total-difference').textContent.replace(/^\\D+/, '')) && /13\\s750,50/.test(document.getElementById('total-debit').textContent)`, 'the Norwegian example balances');
  assert.match(await page.evaluate(`document.getElementById('entry-problems').textContent`), /Linje 5, Konto: Konto 6540 er inaktiv/);
  await visit('/settings');
  await choose('settings-language', 'Engelsk');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Settings'`, 'back in English');
  assert.deepEqual(problems(page, /401|403|422|Failed to load resource/), []);
});

// A currency change keeps what was typed, the grid's undo steps and the leave guard, there and back.
test('a currency change keeps the typed amounts, undo and the unsaved mark', { timeout: 60000 * 3 }, async () => {
  await signInAsOn(ANNA, '/journal/new');
  await typeCell(1, 'account', '6800');
  await typeCell(1, 'debit', '12.50');
  await chooseCurrency('EUR');
  assert.equal(await cellText(1, 'debit'), '12.50', 'the typed amount is read in EUR');
  assert.match(await page.evaluate(`document.getElementById('total-debit').textContent`), /EUR\s12\.50/, 'the total follows');
  await clickElement('entry-currency');
  await page.wait(`!!${byRole('option', 'NOK')}`, 'the option NOK');
  await click(page, 'option', 'NOK');
  await frames(page);
  await clickElement(gridCell(1, 'debit'));
  await page.key('z', CTRL);
  assert.equal(await cellText(1, 'debit'), '', 'undo takes the amount back');
  // only the grid holds typing now; leaving still asks
  await click(page, 'link', 'Customers');
  await page.wait(`!!document.querySelector('[role=alertdialog],[role=dialog]')`, 'the question before leaving');
  assert.equal(await page.evaluate('location.pathname'), '/journal/new');
  await page.key('Escape');
  assert.deepEqual(problems(page, /401|403|422|Failed to load resource/), []);
});

// S11: "Copy to new" on the entry page starts a new entry from an old one: the generated VAT line is
// folded back into the gross amount, the currency and the memo come with it, the date is today's.
test('S11 copy to new: the entry page copies a gross line with its VAT code into the grid', { timeout: 60000 * 3 }, async () => {
  const accounts = (await api(app.url, cookie, 'GET', '/api/accounts?pageSize=200')).body.items;
  const id = code => accounts.find(a => a.code === code).id;
  const today = new Date().toISOString().slice(0, 10);
  const source = (await api(app.url, cookie, 'POST', '/api/journal', { date: today, memo: 'S11 kilde', currency: 'EUR', ratePpm: 11650000,
    lines: [{ accountId: id('6800'), debit: 12500, credit: 0, vatCode: '1' }, { accountId: id('1920'), debit: 0, credit: 12500 }] })).body;
  assert.equal(source.lineItems.length, 3, 'the source has a generated line');
  await signInAsOn(ANNA, `/journal/${source.id}`, { grid: false });
  await settled(source.number);
  await click(page, 'link', 'Copy to new');
  await page.wait(`!!document.getElementById('entry-grid-grid') && document.getElementById('entry-copied')`, 'the copied entry');
  await page.wait(`document.getElementById(${JSON.stringify(gridCell(1, 'account'))})?.textContent.includes('6800')`, 'the lines');
  assert.equal(await cellText(1, 'debit'), '125.00', 'the gross amount, not the net');
  assert.equal(await cellText(1, 'vat'), '1');
  assert.equal(await cellText(2, 'credit'), '125.00');
  assert.equal(await page.evaluate(`document.getElementById('entry-memo').value`), 'S11 kilde');
  assert.match(await page.evaluate(`document.getElementById('entry-currency').textContent`), /EUR/);
  assert.equal(await postDisabled(), false, 'the copy balances and can be posted');
  assert.deepEqual(problems(page, /401|403|422|Failed to load resource/), []);
});

// RB (S10 left): the author and number-range filters live in the address and survive a reload;
// a changed filter asks the server again.
test('S10 journal filters: number range and author live in the address, a saved view keeps them', { timeout: 60000 * 4 }, async () => {
  await signInAsOn(KARI, '/journal?numberFrom=3&numberTo=JE-000005', { grid: false });
  await settled('Journal');
  await page.wait(`document.querySelectorAll('tbody tr').length === 3`, 'three entries in the range');
  // the bar shows the conditions as chips and the address carries the rule
  await see(page, 'Number from');
  await see(page, 'Number to');
  assert.match(decodeURIComponent(await page.evaluate('location.search')), /numberFrom[\s\S]*JE-000005/, 'the rule is in the address');
  await page.send('Page.reload');
  await settled('Journal');
  await page.wait(`document.querySelectorAll('tbody tr').length === 3`, 'three entries after a reload');
  // a narrower range, asked through the old address, asks the server again
  await visit('/journal?numberFrom=3&numberTo=4');
  await settled('Journal');
  await page.wait(`document.querySelectorAll('tbody tr').length === 2`, 'two entries in the narrower range');
  // the author: the list of authors is the people who posted, and the address picks one
  const authors = (await api(app.url, cookie, 'GET', '/api/journal/authors')).body.items;
  assert.ok(authors.length > 0, 'there are authors');
  await visit(`/journal?author=${authors[0].id}`);
  await settled('Journal');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(authors[0].name)})`, 'the author is shown');
  const rows = (await api(app.url, cookie, 'GET', `/api/journal?author=${authors[0].id}&pageSize=200`)).body;
  assert.ok(rows.total > 0);
  assert.deepEqual(problems(page, /401|403|422|Failed to load resource/), []);
});

// RB (S7 left): a saved view keeps the table's query, not only the filters.
test('S7 journal saved view: the page size and the filters come back when the view is applied', { timeout: 60000 * 4 }, async () => {
  await signInAsOn(KARI, '/journal?source=manual&size=50', { grid: false });
  await settled('Journal');
  await page.wait(`location.search.includes('size=50') && decodeURIComponent(location.search).includes('manual')`, 'the page size and the rule in the address');
  await click(page, 'button', 'Views');
  await click(page, 'button', 'Save current');
  await fill(page, 'Name of the view', 'RB manuelle 50');
  await page.key('Enter');
  await see(page, 'RB manuelle 50');
  await visit('/journal');
  await settled('Journal');
  assert.doesNotMatch(decodeURIComponent(await page.evaluate('location.search')), /manual/);
  await click(page, 'button', 'Views');
  await click(page, 'button', 'RB manuelle 50');
  await page.wait(`decodeURIComponent(location.search).includes('manual') && location.search.includes('size=50')`, 'the view applied: filters and page size');
  assert.deepEqual(problems(page, /401|403|422|Failed to load resource/), []);
});

test('ledger-f3-3: at 1280 px debit and credit of an entry are readable without scrolling the lines', { timeout: 180000 }, async () => {
  const accounts = (await api(app.url, cookie, 'GET', '/api/accounts?pageSize=200')).body.items;
  const id = code => accounts.find(a => a.code === code).id;
  const post = async currency => {
    const made = await api(app.url, cookie, 'POST', '/api/journal', { date: '2026-12-10', memo: 'Lines with a memo', currency, ...(currency === 'NOK' ? {} : { ratePpm: 11650000 }),
      lines: [{ accountId: id('6900'), debit: 123456789, credit: 0, memo: 'A memo of a line that is rather long' }, { accountId: id('1920'), debit: 0, credit: 123456789, memo: '' }] });
    assert.equal(made.status, 201, made.text);
    return made.body.id;
  };
  const entries = (await api(app.url, cookie, 'GET', '/api/journal?pageSize=200')).body.items;
  const seeded = [entries.find(e => e.source === 'invoice' && e.currency === 'NOK'), entries.find(e => e.source === 'invoice' && e.currency !== 'NOK')];
  const cases = [...seeded.map(e => [e.id, false]), [await post('NOK'), true], [await post('EUR'), true]];
  await page.send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 900, deviceScaleFactor: 1, mobile: false });
  try {
    for (const [entry, memo] of cases) {
      await signInAsOn(KARI, `/journal/${entry}`, { grid: false });
      await settled();
      const lines = await page.evaluate(`(() => { const t = document.querySelector('main table[aria-label=Lines]') || [...document.querySelectorAll('main table')][0];
        let box = t.parentElement; while (!/auto|scroll/.test(getComputedStyle(box).overflowX)) box = box.parentElement;
        return { heads: [...t.querySelectorAll('thead th')].map(h => h.innerText.trim()), wide: box.scrollWidth, room: box.clientWidth }; })()`);
      assert.ok(lines.wide <= lines.room, `/journal/${entry}: ${JSON.stringify(lines)}`);
      assert.ok(lines.heads.includes('Debit') && lines.heads.includes('Credit'), lines.heads.join());
      assert.equal(lines.heads.includes('Memo'), memo, 'the memo has a column when a line has one');
      await shoot(page, `entry-lines-${entry}`);
    }
  } finally {
    await page.send('Emulation.clearDeviceMetricsOverride');
  }
});
