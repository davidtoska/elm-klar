import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, api, sessionCookie, checkPage, problems } from './server.mjs';

// X1: a team lead imports customers from a CSV file: the check, the problems, the import.
let server;
let page;
let dir;
let org;
const file = {};
const DROP = '#import-file';

before(async () => {
  server = await startApp();
  const cookie = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  org = (await api(server.url, cookie, 'GET', '/api/organisations?pageSize=25')).body.items[0].name;
  dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-helpdesk-import-'));
  const write = (name, text) => { file[name] = path.join(dir, name); fs.writeFileSync(file[name], text); };
  write('mixed.csv', `name,email,organisation,language\nX1 Good,good@x1.test,${org},en\nX1 Nowhere,nowhere@x1.test,No Such Company,en\nX1 Also,also@x1.test,${org},nb\n`);
  write('norsk.csv', `\ufeffNavn;E-post;Organisasjon;Språk\r\nX1 Kåre;kare@x1.test;${org};norsk\r\n`);
  write('wrong.csv', 'just,some,words\n1,2,3\n');
  page = await browser({ waitMs: 30000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
  if (dir) fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
});

async function openAs(role, route) {
  const cookie = await sessionCookie(server.url, `${role}@helpdesk.test`, `helpdesk-${role}-1`);
  const [name, value] = cookie.split('=');
  await page.send('Network.clearBrowserCookies');
  await page.send('Network.setCookie', { name, value, url: server.url });
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait(`location.origin === ${JSON.stringify(new URL(server.url).origin)} && document.readyState === "complete" && !!document.querySelector("h1")`, 'the page');
  return cookie;
}

const see = words => page.wait(`document.body.innerText.includes(${JSON.stringify(words)})`, words);
const customers = async (cookie, q) => (await api(server.url, cookie, 'GET', `/api/customers?q=${q}`)).body.total;

async function choose(name) {
  await page.setFileInputFiles(DROP, [file[name]]);
  await page.wait('!document.querySelector("#import-check").disabled', 'the file is chosen');
  await page.click('#import-check');
}

test('X1: a file with one bad row shows it, imports the others once, and the list has them', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  await page.setViewport(1280, 1000, { mobile: false });
  const cookie = await openAs('lead', '/customers');
  await page.click('#customer-import');
  await see('Check the file');
  assert.equal(await page.evaluate('document.querySelector("#import-check").disabled'), true, 'no file yet');
  assert.deepEqual(await checkPage(page), []);

  // A file that is no customer list says why and stays where it is.
  await choose('wrong.csv');
  await see('The first line must name the columns name, email and organisation.');

  await choose('mixed.csv');
  await see('There is no organisation with this name.');
  await page.wait('document.querySelector("#import-rows-ready").innerText.includes("2") && document.querySelector("#import-rows-wrong").innerText.includes("1")', 'the counts');
  await page.wait('document.activeElement !== document.body', 'focus on the result');
  assert.equal(await customers(cookie, 'x1.test'), 0, 'the check creates nobody');
  assert.deepEqual(await checkPage(page), []);
  await page.evaluate('(() => { const b = document.querySelector("#import-confirm"); b.click(); b.click(); })()');
  await see('2 customers imported');
  await see('1 row with problems was left out.');
  assert.equal(await customers(cookie, 'x1.test'), 2);
  await page.click('#import-to-list');
  await see('X1 Good');
  assert.deepEqual(problems(page, /422/), []);
});

test('X1: an agent has no import button and gets No access', { timeout: 60000 }, async () => {
  await openAs('agent', '/customers');
  await see('New customer');
  assert.equal(await page.evaluate('!!document.querySelector("#customer-import")'), false);
  await openAs('agent', '/customers/import');
  await see('No access');
  assert.equal(await page.evaluate(`!!document.querySelector('${DROP}')`), false);
});

test('X1: a Norwegian spreadsheet on a phone, in Norwegian', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  await page.setViewport(390, 844, { mobile: true });
  const cookie = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  await api(server.url, cookie, 'PUT', '/api/preferences', { locale: 'nb', mode: 'light', density: 'normal' });
  await openAs('lead', '/customers/import');
  await see('Kontroller filen');
  assert.ok(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), 'no sideways scroll');
  await choose('norsk.csv');
  await see('Importer 1 kunde');
  assert.ok(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), 'no sideways scroll with the rows');
  await page.click('#import-confirm');
  await see('1 kunde importert');
  assert.equal(await customers(cookie, 'kare'), 1);
  await api(server.url, cookie, 'PUT', '/api/preferences', { locale: 'en', mode: 'light', density: 'normal' });
  await page.setViewport(1280, 1000, { mobile: false });
  assert.deepEqual(problems(page), []);
});
