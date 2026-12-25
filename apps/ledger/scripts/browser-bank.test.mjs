// Browser cases for the bank of slice S14: the accounts with their four figures, who may import,
// and J6, the statement import (upload the Windows-1252 sample, see the letters right, correct a
// mapping, import; the same file again brings no new line). One server and one browser; the
// clock is fixed by server.mjs (2026-12-13).
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, click, fill, frames, problems, see, sessionCookie, shoot, startApp } from './server.mjs';

const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };
const VERA = { email: 'vera.auditor@ledger.example', password: 'ledger-auditor-1' };

let app;
let page;
let cookie;
let folder;

before(async () => {
  app = await startApp({ name: 'ledger' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  cookie = await sessionCookie(app.url, ANNA);
  folder = fs.mkdtempSync(path.join(os.tmpdir(), 'ledger-bank-'));
});

after(async () => {
  await page?.close();
  await app?.close();
  if (folder) try { fs.rmSync(folder, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 }); } catch {}
});

async function visit(url) {
  const pathname = new URL(app.url + url).pathname;
  await page.send('Page.navigate', { url: app.url + url });
  await page.wait(`location.pathname === ${JSON.stringify(pathname)} && document.readyState === 'complete'`, `the address ${url}`);
}

async function signInAt(url, who) {
  await page.send('Network.clearBrowserCookies');
  await visit(url);
  await page.wait(`!!document.querySelector('input[type=email],input[autocomplete=username]')`, 'the sign-in form');
  await fill(page, 'Email', who.email);
  await fill(page, 'Password', who.password);
  await page.key('Enter');
  await page.wait(`document.querySelector('h1')`, 'a heading');
  await frames(page);
}

// The sample statement as the bytes the server sent, written to a file the browser can choose.
async function sampleFile(variant) {
  const response = await fetch(`${app.url}/api/bank/sample.csv?variant=${variant}`, { headers: { Cookie: cookie } });
  assert.equal(response.status, 200);
  const file = path.join(folder, `${variant}-${Date.now()}.csv`);
  fs.writeFileSync(file, Buffer.from(await response.arrayBuffer()));
  return file;
}

// Open a `Select` by its label and click the option that carries the text.
async function choose(label, optionText) {
  await click(page, 'combobox', label);
  const option = `Array.from(document.querySelectorAll('[role=option]')).find(e => e.textContent.trim() === ${JSON.stringify(optionText)})`;
  await page.wait(`!!(${option})`, `the option ${optionText}`);
  const at = await page.evaluate(`(() => { const e = ${option}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...at, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...at, button: 'left', clickCount: 1 });
  await frames(page);
}

async function upload(file) {
  await page.wait(`!!document.getElementById('bank-import-choose')`, 'the first step');
  await page.setFileInputFiles('input[type=file]', [file]);
  await page.wait(`!!document.getElementById('bank-import-columns')`, 'the columns step');
}

async function lastImport() {
  const list = await api(app.url, cookie, 'GET', '/api/bank/imports?pageSize=5');
  assert.equal(list.status, 200, list.text);
  return list.body.items[0];
}

test('S14 bank page: every account shows the four figures and the imports list says none yet', { timeout: 60000 * 3 }, async () => {
  const accounts = (await api(app.url, cookie, 'GET', '/api/bank/accounts')).body.items;
  assert.equal(accounts.length, 3);
  await signInAt('/bank', ANNA);
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Bank accounts'`, 'the heading');
  for (const a of accounts) await page.wait(`!!document.getElementById('bank-account-${a.id}')`, `the card of account ${a.id}`);
  for (const text of ['In the ledger', 'On the statement', 'On statement, not in ledger', 'In ledger, not on statement', 'No statement imported yet'])
    await see(page, text);
  const open = accounts[0].openCount;
  await see(page, `${open} ${open === 1 ? 'line' : 'lines'} to reconcile`);
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('S14 J6: the Windows-1252 sample is read right, a wrong mapping shows its problems, then it is imported once', { timeout: 60000 * 5 }, async () => {
  await signInAt('/bank/import', ANNA);
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Import statement'`, 'the heading');
  const before = (await api(app.url, cookie, 'GET', '/api/bank/transactions?pageSize=1')).body.total;
  await upload(await sampleFile('cp1252'));
  await see(page, 'Bjørnsgård Sjømat & Fiskeri AS');
  await see(page, 'Windows-1252');
  const staged = await lastImport();
  assert.equal(staged.status, 'staged');
  assert.equal(staged.errorCount, 0);

  // A wrong choice: the sample has day-first dates, so ISO makes every row a problem on its row.
  await choose('Date format', '2026-12-31');
  await page.wait(`!!document.getElementById('bank-import-problems')`, 'the problems alert');
  await see(page, 'is not a date in this format');
  assert.equal((await lastImport()).errorCount, staged.rowCount);
  await choose('Date format', '31.12.2026');
  await page.wait(`!document.getElementById('bank-import-problems')`, 'the problems are gone');
  assert.equal((await lastImport()).errorCount, 0);

  await click(page, 'button', 'Continue to review');
  await page.wait(`!!document.getElementById('bank-import-review')`, 'the review step');
  await page.click('#bank-import-commit');
  await page.wait(`!!document.getElementById('bank-import-result')`, 'the result');
  const done = await lastImport();
  assert.equal(done.status, 'committed');
  assert.equal(done.newCount, staged.rowCount);
  const total = (await api(app.url, cookie, 'GET', '/api/bank/transactions?pageSize=1')).body.total;
  assert.equal(total, before + staged.rowCount, 'the server holds the new lines');
  const lines = (await api(app.url, cookie, 'GET', `/api/bank/transactions?import=${done.id}&pageSize=50`)).body.items;
  assert.ok(lines.some(l => l.counterparty === 'Bjørnsgård Sjømat & Fiskeri AS'), 'æøå in the stored counterparty');

  // The same file again: nothing new.
  await click(page, 'button', 'Import another');
  await upload(await sampleFile('cp1252'));
  await click(page, 'button', 'Continue to review');
  await page.wait(`!!document.getElementById('bank-import-review')`, 'the second review');
  await page.wait(`/0/.test(document.getElementById('bank-import-new')?.innerText || '')`, 'no new lines');
  const again = await lastImport();
  assert.equal(again.status, 'staged');
  assert.equal(again.newCount, 0);
  assert.equal(again.duplicateCount, staged.rowCount);
  await click(page, 'button', 'Discard import');
  await page.wait(`!!document.getElementById('bank-import-choose')`, 'back at the first step');
  assert.equal((await api(app.url, cookie, 'GET', '/api/bank/transactions?pageSize=1')).body.total, total);
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('S14 roles: an auditor reads the bank and has no import button; the import route says No access', { timeout: 60000 * 3 }, async () => {
  await signInAt('/bank', VERA);
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Bank accounts'`, 'the heading');
  await page.wait(`!!document.getElementById('bank-account-1')`, 'the accounts');
  assert.equal(await page.evaluate(`!!document.getElementById('bank-import')`), false);
  await visit('/bank/import');
  await page.wait(`document.body.innerText.includes('bank.import')`, 'the permission named');
  const auditor = await sessionCookie(app.url, VERA);
  const refused = await fetch(`${app.url}/api/bank/imports/1/commit`, { method: 'POST',
    headers: { Cookie: auditor, 'Content-Type': 'application/json', 'Idempotency-Key': 'vera-1' }, body: '{}' });
  assert.equal(refused.status, 403);
});

test('ledger-r-2: an import that was left is continued or discarded from the list', { timeout: 60000 * 4 }, async () => {
  const files = ['first', 'second'].map((name, i) => {
    const file = path.join(folder, `left-${name}.csv`);
    fs.writeFileSync(file, `date,text,amount,reference,kid\n2026-12-1${i},Left ${name},-10.00,,\n2026-12-12,Left twice,-20.00,,\n`);
    return file;
  });
  await signInAt('/bank/import', ANNA);
  const ids = [];
  for (const file of files) {
    await upload(file);
    ids.push((await lastImport()).id);
    await click(page, 'link', 'Bank accounts');
    await page.wait(`!!document.getElementById('bank-import-continue-${ids.at(-1)}')`, 'Continue on the waiting import');
    if (file === files[0]) await click(page, 'link', 'Import statement');
  }
  // The buttons are in view, not at the end of a table that has to be scrolled.
  assert.ok(await page.evaluate(`(() => { const e = document.getElementById('bank-import-discard-${ids[0]}'); e.scrollIntoView({ block: 'center', inline: 'nearest' });
    const r = e.getBoundingClientRect(); return e.contains(document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2)); })()`), 'Discard can be pressed');
  await shoot(page, 'bank-imports-waiting');

  await page.click(`#bank-import-continue-${ids[0]}`);
  await page.wait(`location.pathname === '/bank/import/${ids[0]}' && !!document.getElementById('bank-import-columns')`, 'the columns step of that import');
  await see(page, 'left-first.csv');
  await see(page, 'Left first');
  await click(page, 'button', 'Continue to review');
  await page.click('#bank-import-commit');
  await page.wait(`!!document.getElementById('bank-import-result')`, 'the result');

  // The other one has a line that is imported now, and it can be dropped.
  await click(page, 'link', 'Go to the bank page');
  await page.wait(`!!document.getElementById('bank-import-discard-${ids[1]}')`, 'Discard on the other');
  const other = (await api(app.url, cookie, 'GET', `/api/bank/imports/${ids[1]}`)).body;
  assert.deepEqual([other.newCount, other.duplicateCount], [1, 1]);
  await page.click(`#bank-import-discard-${ids[1]}`);
  await see(page, 'Discard the import?');
  await page.click('[role=alertdialog] button, [role=dialog] button', 'Discard import');
  await page.wait(`!document.getElementById('bank-import-discard-${ids[1]}')`, 'the row is gone');
  assert.equal((await api(app.url, cookie, 'GET', `/api/bank/imports/${ids[1]}`)).body.status, 'discarded');

  await visit(`/bank/import/${ids[0]}`);
  await see(page, 'This file is imported already.');
  await visit('/bank/import/99999');
  await see(page, 'There is nothing at this address.');

  // The auditor reads the list and is offered nothing.
  const waiting = await api(app.url, cookie, 'GET', '/api/bank/imports?status=staged');
  assert.equal(waiting.status, 200);
  await signInAt('/bank', VERA);
  await see(page, 'left-first.csv');
  assert.equal(await page.evaluate(`document.querySelectorAll('[id^="bank-import-continue-"],[id^="bank-import-discard-"]').length`), 0);
  await visit(`/bank/import/${ids[0]}`);
  await page.wait(`document.body.innerText.includes('bank.import')`, 'No access for the auditor');
  assert.deepEqual(problems(page, /401|404|Failed to load resource/), []);
});
