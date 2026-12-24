// J21: applicants from a CSV file (S33). The sample file of the app is chosen, two cells are corrected in the
// grid, and the rows are imported all together.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, checkPage, englishBrowser, goto, people, problems, see, signIn } from './server.mjs';

const sample = path.join(path.dirname(fileURLToPath(import.meta.url)), '..', 'public', 'sample-applicants.csv');
let server;
let page;
let folder;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  folder = fs.mkdtempSync(path.join(os.tmpdir(), 'campus-import-'));
  await englishBrowser(page);
});

after(async () => {
  await page?.close();
  await server?.close();
  if (folder) fs.rmSync(folder, { recursive: true, force: true });
});

const expected = /status of 40[1349]|status of 422|Failed to load resource/;
const present = (selector) => page.wait(`!!document.querySelector(${JSON.stringify(selector)})`, selector);
const says = (selector, text) => page.wait(`(document.querySelector(${JSON.stringify(selector)})?.innerText ?? '').includes(${JSON.stringify(text)})`, `${selector} to say ${text}`);
const enabled = (selector) => page.wait(`document.querySelector(${JSON.stringify(selector)})?.disabled === false`, `${selector} to open`);
const closed = (selector) => page.evaluate(`document.querySelector(${JSON.stringify(selector)}).disabled`);
const cell = async (text, column) => {
  // the cell of a row (by its first name) under a heading, by where it stands
  const found = await page.evaluate(`(() => {
    const at = (c) => Number(c.getAttribute('aria-colindex'));
    const head = [...document.querySelectorAll('#import-grid [role=columnheader]')].find((h) => h.innerText.trim().startsWith(${JSON.stringify(column)}));
    const row = [...document.querySelectorAll('#import-grid [role=row]')].find((r) => r.innerText.includes(${JSON.stringify(text)}));
    const cells = [...row.querySelectorAll('[role=gridcell], [role=rowheader]')];
    const hit = at(head) ? cells.find((c) => at(c) === at(head)) : cells[[...head.parentElement.children].indexOf(head)];
    document.querySelectorAll('[data-cell]').forEach((c) => c.removeAttribute('data-cell'));
    hit.setAttribute('data-cell', '');
    return (hit.querySelector('textarea') ?? hit).getAttribute('aria-invalid'); // the cell with the Tab stop has it on its text box
  })()`);
  return found;
};
const correct = async (row, column, value) => {
  assert.equal(await cell(row, column), 'true', `${row}: ${column} is marked`);
  await page.click('[data-cell]');
  await page.key('F2');
  await present('#import-grid input:focus');
  await page.text('#import-grid input:focus', value);
  await page.key('Enter');
};

test('J21 the sample file shows two problems, they are corrected in the grid, and all rows are applied', { timeout: 180000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  await signIn(page, server.url, people.marte, '/admissions');
  await present('#applications-import');
  await page.click('#applications-import');
  await present('#import-read');
  assert.equal(await closed('#import-read'), true, 'nothing to read yet');
  assert.deepEqual(await checkPage(page), []);
  await page.setFileInputFiles('input[type=file]', [sample]);
  await enabled('#import-read');
  await page.click('#import-read');
  await says('#import-summary', 'Cells to correct: 2, on 2 of 5 lines');
  assert.equal(await closed('#import-run'), true, 'closed with problems');
  assert.deepEqual(await checkPage(page), []);

  await correct('Oskar', 'Date of birth', '2014-06-17');
  await correct('Hedda', 'Year', '9');
  assert.equal(await closed('#import-run'), true, 'closed until the server has looked again');
  await page.click('#import-check');
  await says('#import-summary', 'No problems');
  await enabled('#import-run');

  // a cell typed after the check closes the import again
  await cell('Samuel', 'Phone');
  await page.click('[data-cell]');
  await page.key('F2');
  await present('#import-grid input:focus');
  await page.text('#import-grid input:focus', '+47 400 10 005');
  await page.key('Enter');
  await says('#import-summary', 'have changed since the last check');
  assert.equal(await closed('#import-run'), true);
  await page.click('#import-check');
  await enabled('#import-run');
  await page.click('#import-run');
  await see(page, '5 applicants imported');

  const board = (await api(server.url, marte, 'GET', '/api/applications?yearLevel=8')).body;
  const applied = board.stages.find((s) => s.stage === 'applied' || s.id === 'applied').cards.map((c) => c.name ?? `${c.firstName} ${c.lastName}`);
  for (const name of ['Tuva Lindqvist', 'Noor Haddad', 'Oskar Vik']) assert.ok(applied.includes(name), `${name} is applied`);
  await page.click('#import-board');
  await see(page, 'Tuva Lindqvist');
  assert.deepEqual(problems(page, expected), []);
});

test('J21 the same file again is named row by row, a file too large is refused in the page, and a teacher has no import', { timeout: 120000 }, async () => {
  await goto(page, `${server.url}/admissions/import`);
  await present('input[type=file]');
  const big = path.join(folder, 'big.csv');
  fs.writeFileSync(big, 'x'.repeat(600 * 1024));
  await page.setFileInputFiles('input[type=file]', [big]);
  await see(page, 'too large');
  assert.equal(await closed('#import-read'), true);

  await goto(page, `${server.url}/admissions/import`);
  await present('input[type=file]');
  const wrong = path.join(folder, 'wrong.csv');
  fs.writeFileSync(wrong, 'firstName,shoe size\nA,38\n');
  await page.setFileInputFiles('input[type=file]', [wrong]);
  await enabled('#import-read');
  await page.click('#import-read');
  await says('#import-problem', 'shoe size');

  await goto(page, `${server.url}/admissions/import`);
  await present('input[type=file]');
  await page.setFileInputFiles('input[type=file]', [sample]);
  await enabled('#import-read');
  await page.click('#import-read');
  await says('#import-summary', 'Cells to correct');
  assert.equal(await cell('Tuva', 'First name'), 'true', 'Tuva has an application');
  await page.click('a[href="/students"]');
  await see(page, 'without saving');
  assert.deepEqual(problems(page, expected), []);

  await signIn(page, server.url, people.ingrid, '/admissions/import');
  await see(page, 'access');
  assert.equal(await page.evaluate('!!document.querySelector("input[type=file]")'), false);
});
