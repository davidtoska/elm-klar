// Tracker browser cases for the attachments of an issue (E5): JE5 upload, a failed upload retried with
// the same key, download and delete, and what a reader and a customer get.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, gone, goto, signIn, problems } from './server.mjs';

let server;
let page;
let dir;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 40000 });
  dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-tracker-files-'));
}, { timeout: 560000 });

after(async () => {
  const within = (work, ms) => Promise.race([work, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
  if (dir) fs.rmSync(dir, { recursive: true, force: true });
}, { timeout: 120000 });

const file = (name, content) => { const at = path.join(dir, name); fs.writeFileSync(at, content); return at; };
const card = 'document.getElementById("issue-files-card")';
const choose = async (...paths) => {
  await page.wait(`!!${card}?.querySelector('input[type=file]')`, 'the file chooser');
  await page.setFileInputFiles('#issue-files-card input[type=file]', paths);
};
const inCard = text => page.wait(`${card}?.innerText.includes(${JSON.stringify(text)})`, `"${text}" in the attachments`);
async function press(selector, text) {
  const find = `Array.from(document.querySelectorAll(${JSON.stringify(selector)})).find(e => (e.getAttribute('aria-label') || e.textContent).trim().startsWith(${JSON.stringify(text)}) && e.getClientRects().length)`;
  await page.wait(`!!(${find})`, `the button ${text}`);
  await page.evaluate(`document.querySelectorAll('[data-tap]').forEach(e => e.removeAttribute('data-tap')); (${find}).setAttribute('data-tap', '')`);
  await page.click('[data-tap]');
}
async function as(person, where) {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, person);
  await goto(page, server.url + where);
}

test('JE5 attachments: upload, a failed upload retried with its key, download, delete', { timeout: 300000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mia);
  const issue = (await api(server.url, cookie, 'GET', '/api/issue-keys/WEB-14')).body;
  const id = issue.id ?? issue.issue.id;
  const files = async () => (await api(server.url, cookie, 'GET', `/api/issues/${id}/attachments`)).body.items;
  const start = (await files()).length;

  await as(people.mia, '/issues/WEB-14');
  await choose(file('notes one.txt', 'first note'), file('table.csv', 'a,b\n1,2\n'));
  await inCard('notes one.txt');
  await inCard('table.csv');
  await inCard(`Attachments (${start + 2})`);
  assert.equal((await files()).length, start + 2);

  // The connection breaks during the upload: the row says so, and Retry sends the same key.
  await page.send('Network.enable');
  await page.evaluate(`(() => { const real = XMLHttpRequest.prototype.setRequestHeader; window.sentKeys = []; XMLHttpRequest.prototype.setRequestHeader = function (n, v) { if (n === 'Idempotency-Key') window.sentKeys.push(v); return real.call(this, n, v); }; })()`);
  await page.send('Network.setBlockedURLs', { urls: ['*/attachments'] });
  await choose(file('late.txt', 'arrived late'));
  await page.wait(`!!${card} && Array.from(${card}.querySelectorAll('button')).some(b => /retry/i.test(b.textContent + b.getAttribute('aria-label')))`, 'the retry');
  await page.send('Network.setBlockedURLs', { urls: [] });
  await page.evaluate(`Array.from(${card}.querySelectorAll('button')).find(b => /-retry$/.test(b.id)).setAttribute('data-again', '')`);
  await page.click('[data-again]');
  await page.wait(`Array.from(${card}.querySelectorAll('a[download]')).some(a => a.textContent.includes('late.txt'))`, 'the file in the list');
  const keys = await page.evaluate('window.sentKeys');
  assert.equal(keys.length, 2);
  assert.equal(keys[0], keys[1], 'the retry has the key of the first try');
  assert.equal((await files()).filter(f => f.name === 'late.txt').length, 1);

  // The link gives the bytes back, as a file.
  const link = await page.evaluate(`Array.from(${card}.querySelectorAll('a[download]')).find(a => a.textContent.includes('late.txt')).getAttribute('href')`);
  const got = await fetch(server.url + link, { headers: { Cookie: cookie } });
  assert.match(got.headers.get('content-disposition'), /attachment; filename=late\.txt/);
  assert.equal(await got.text(), 'arrived late');

  // A file over the limit stays in the chooser with its reason; nothing is sent.
  await choose(file('big.bin', Buffer.alloc(2 * 1024 * 1024 + 10)));
  await inCard('big.bin');
  await page.wait(`/larger|too large|too big|at most/i.test(${card}.innerText)`, 'the reason');
  assert.equal((await files()).length, start + 3);

  await press('#issue-files-card button', 'Delete late.txt');
  await see(page, 'Delete late.txt?');
  await press('[role=alertdialog] button, [role=dialog] button', 'Delete');
  await gone(page, 'Delete late.txt?');
  await page.wait(`!Array.from(${card}.querySelectorAll('a[download]')).some(a => a.textContent.includes('late.txt'))`, 'the file to go');
  assert.equal((await files()).length, start + 2);
  await goto(page, server.url + '/issues/WEB-14');
  await see(page, 'Mia Dahl deleted the attachment late.txt');
  await see(page, 'Mia Dahl attached table.csv');
  assert.deepEqual(problems(page, /Failed to load resource|ERR_BLOCKED/), []);
});

test('E5 roles: a viewer downloads only, a lead deletes another person\'s file, a customer attaches to a request', { timeout: 300000 }, async () => {
  await as(people.vera, '/issues/WEB-14');
  await inCard('table.csv');
  assert.equal(await page.evaluate(`${card}.querySelectorAll('input[type=file], button').length`), 0);
  await as(people.ivar, '/issues/WEB-14');
  await press('#issue-files-card button', 'Delete table.csv');
  await press('[role=alertdialog] button, [role=dialog] button', 'Delete');
  await page.wait(`!Array.from(${card}.querySelectorAll('a[download]')).some(a => a.textContent.includes('table.csv'))`, 'the file to go');
  const guest = await apiSignIn(server.url, people.gus);
  const mine = (await api(server.url, guest, 'GET', '/api/issues?pageSize=1')).body.items[0];
  await as(people.gus, '/issues/' + mine.key);
  await choose(file('screen.txt', 'what I see'));
  await page.wait(`Array.from(${card}.querySelectorAll('a[download]')).some(a => a.textContent.includes('screen.txt'))`, 'the file of the customer');
  assert.deepEqual(problems(page, /Failed to load resource/), []);
});
