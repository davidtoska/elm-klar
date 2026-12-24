// Tracker browser cases for the import of issues from a CSV file (E6): JE4 a file of six rows with one
// unknown priority, corrected in the grid and imported once; another mapping, a removed row and triage in
// Norwegian; and who has no import.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, gone, goto, signIn, problems, checkPage } from './server.mjs';

let server;
let page;
let dir;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 40000 });
  dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-tracker-import-'));
}, { timeout: 560000 });

after(async () => {
  const within = (work, ms) => Promise.race([work, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
  if (dir) fs.rmSync(dir, { recursive: true, force: true });
}, { timeout: 120000 });

const file = (name, content) => { const at = path.join(dir, name); fs.writeFileSync(at, content); return at; };
const heading = text => page.wait(`Array.from(document.querySelectorAll('h1')).some(h => h.textContent.trim() === ${JSON.stringify(text)})`, `the heading ${text}`);
async function press(selector, text) {
  const find = `Array.from(document.querySelectorAll(${JSON.stringify(selector)})).find(e => (e.getAttribute('aria-label') || e.textContent).trim().startsWith(${JSON.stringify(text)}) && e.getClientRects().length)`;
  await page.wait(`!!(${find})`, `${selector} ${text}`);
  await page.evaluate(`document.querySelectorAll('[data-tap]').forEach(e => e.removeAttribute('data-tap')); (${find}).setAttribute('data-tap', '')`);
  await page.click('[data-tap]');
}
async function pick(id, option) {
  await page.click('#' + id);
  await page.wait(`document.querySelectorAll('[role=option]').length > 0`, `the options of ${id}`);
  await press('[role=option]', option);
}
const total = async (cookie, query) => (await api(server.url, cookie, 'GET', '/api/issues?pageSize=1' + query)).body.total;
const invalid = `Array.from(document.querySelectorAll('#import-grid [role=gridcell][aria-invalid=true]'))`;

const six = 'Title;Type;Priority;Points;Assignee;Due date\n'
  + 'JE4 alpha;Bug;High;3;Mia Dahl;2026-12-20\nJE4 beta;Task;Blocker;;;\nJE4 gamma;Story;Low;5;Ola Haugen;24.12.2026\n'
  + 'JE4 delta;Task;Medium;1;;\nJE4 epsilon;Epic;Urgent;;;\nJE4 zeta;Bug;Low;0;;\n';

test('JE4 import: an unknown priority is corrected in the grid, and six issues are made once', { timeout: 300000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ivar);
  const start = await total(cookie, '&project=WEB');
  await signIn(page, server.url, people.ivar);
  await page.wait('!!document.querySelector("main")', 'the first page');
  await page.key('g');
  await page.key('i');
  await heading('Import issues');
  await page.wait(`!!document.querySelector('nav a[href="/import"][aria-current]')`, 'the entry of the navigation');
  await page.click('#import-read');
  await see(page, 'Choose a CSV file.');
  await pick('import-project', 'WEB');
  await page.setFileInputFiles('input[type=file]', [file('plan.csv', six)]);
  await see(page, 'plan.csv');
  assert.deepEqual(await checkPage(page), []);

  // The connection breaks: the file stays chosen and the next try sends the same key.
  await page.send('Network.enable');
  await page.send('Network.setBlockedURLs', { urls: ['*/imports/preview*'] });
  await page.click('#import-read');
  await page.wait('!!document.querySelector("#import-problem")', 'the failure');
  await page.send('Network.setBlockedURLs', { urls: [] });
  await page.click('#import-read');

  // Every column was recognised by its name.
  await see(page, 'Example: JE4 alpha');
  await see(page, 'Example: Mia Dahl');
  assert.deepEqual(await checkPage(page), []);
  await page.click('#import-to-review');
  await see(page, 'plan.csv gives 6 issues in WEB');
  await see(page, '1 cell must be corrected before the import');
  await see(page, 'Line 3, Priority');
  assert.equal(await page.evaluate(`${invalid}.length`), 1);
  assert.match(await page.evaluate(`${invalid}[0].innerText`), /Blocker/);
  assert.deepEqual(await checkPage(page), []);

  // Import does not send a grid with a problem; it leads to the cell, and the correction is typed there.
  await page.click('#import-run');
  await page.wait(`document.activeElement.closest('[aria-invalid=true]') !== null || document.activeElement.getAttribute('aria-invalid') === 'true'`, 'the focus in the marked cell');
  assert.equal(await total(cookie, '&project=WEB'), start);
  await page.send('Input.insertText', { text: 'Urgent' });
  await page.key('Enter');
  await gone(page, 'must be corrected before the import');

  // The correction is work: leaving asks first.
  await press('nav a', 'Projects');
  await page.wait('!!document.querySelector("[role=dialog], [role=alertdialog]")', 'the question before leaving');
  await press('[role=dialog] button, [role=alertdialog] button', 'Stay');
  await page.click('#import-run');
  await see(page, '6 issues are imported into WEB');
  assert.equal(await total(cookie, '&project=WEB'), start + 6);
  const found = (await api(server.url, cookie, 'GET', '/api/issues?project=WEB&pageSize=10&sort=key&dir=desc&q=JE4')).body.items;
  assert.deepEqual(found.map(i => [i.title, i.type, i.priority, i.estimate, i.assigneeName, i.dueDate]).reverse(), [
    ['JE4 alpha', 'bug', 'high', 3, 'Mia Dahl', '2026-12-20'], ['JE4 beta', 'task', 'urgent', 0, '', ''], ['JE4 gamma', 'story', 'low', 5, 'Ola Haugen', '2026-12-24'],
    ['JE4 delta', 'task', 'medium', 1, '', ''], ['JE4 epsilon', 'epic', 'urgent', 0, '', ''], ['JE4 zeta', 'bug', 'low', 0, '', '']]);
  assert.deepEqual(await checkPage(page), []);
  await page.click('#import-done-show');
  await heading('All issues');
  await see(page, 'JE4 alpha');
  assert.deepEqual(problems(page, /Failed to load resource|ERR_BLOCKED/), []);
});

test('E6 in Norwegian at 390 px: another mapping, a row removed, the rest to triage; a file that is refused', { timeout: 300000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ivar);
  await api(server.url, cookie, 'PUT', '/api/preferences', { locale: 'nb', mode: 'dark', density: 'comfortable' });
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: false });
  const waiting = await total(cookie, '&project=WEB&triaged=0');
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.ivar);
  await goto(page, server.url + '/import');
  await heading('Importer saker');
  await pick('import-project', 'WEB');
  await page.setFileInputFiles('input[type=file]', [file('tom.csv', 'tittel\n')]);
  await page.click('#import-read');
  await see(page, 'Filen har kolonnenavn og ingen rader.');
  await press('button', 'Fjern tom.csv');
  await page.setFileInputFiles('input[type=file]', [file('ønsker.csv', 'Hva,Hvem\nE6 en,Mia Dahl\nE6 to,Mia Dahl\nJE4 alpha,\n')]);
  await page.click('#import-read');
  await see(page, 'Velg hvilken kolonne i ønsker.csv');
  await page.click('#import-to-review');
  await see(page, 'Velg kolonnen som har tittelen.');
  await pick('import-map-title', 'Hva');
  await pick('import-map-assigneeId', 'Hvem');
  assert.deepEqual(await checkPage(page), []);
  await page.click('#import-to-review');
  await see(page, 'ønsker.csv gir 3 saker i WEB');
  await see(page, '1 rad har tittelen til en sak prosjektet allerede har.');
  assert.deepEqual(await checkPage(page), []);
  await press('#import-grid button', 'Fjern rad: JE4 alpha');
  await see(page, 'gir 2 saker i WEB');
  await page.click('#import-triage');
  await press('button', 'Importer 2 saker');
  await see(page, '2 saker er importert til WEB');
  assert.equal(await total(cookie, '&project=WEB&triaged=0'), waiting + 2);
  await page.click('#import-done-show');
  await page.wait('location.pathname === "/triage"', 'the triage queue');
  await page.send('Emulation.clearDeviceMetricsOverride');
  assert.deepEqual(problems(page, /status of (401|422)/), []);
});

test('E6 roles: a member, a viewer and a customer have no entry and no page, and the API refuses', { timeout: 200000 }, async () => {
  for (const person of [people.mia, people.vera, people.gus]) {
    await page.send('Network.clearBrowserCookies');
    await signIn(page, server.url, person);
    await goto(page, server.url + '/import');
    await see(page, 'issue.import');
    assert.equal(await page.evaluate(`!!document.querySelector('nav a[href="/import"], input[type=file]')`), false);
    assert.equal((await api(server.url, await apiSignIn(server.url, person), 'POST', '/api/imports', { id: 1 })).status, 403);
  }
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.ada);
  await goto(page, server.url + '/import');
  await heading('Import issues');
});
