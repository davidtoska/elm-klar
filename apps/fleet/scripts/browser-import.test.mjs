// Fleet browser cases of the CSV import (F30): J11, a file with one bad row and two unknown
// addresses is corrected in the grid and imported once, and a file that is refused as a whole.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, api, apiSignIn, see, goto, signIn, press, checkPage, problems, dayAt } from './server.mjs';

let server;
let page;
let folder;

before(async () => {
  folder = fs.mkdtempSync(path.join(os.tmpdir(), 'fleet-import-'));
  server = await startApp();
  page = await browser({ waitMs: 30000 });
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
  if (folder) fs.rmSync(folder, { recursive: true, force: true });
}, { timeout: 120000 });

const refusals = /status of 40[1-9]|status of 422/;
const heading = text => page.wait(`Array.from(document.querySelectorAll('h1')).some(h => h.textContent.trim() === ${JSON.stringify(text)})`, `the heading ${text}`);
const write = (name, text) => { const file = path.join(folder, name); fs.writeFileSync(file, text); return file; };

// The shipper: a customer served by Oslo, with one of its own addresses.
async function shipper(cookie) {
  const customers = (await api(server.url, cookie, 'GET', '/api/customers/search?q=')).body.items;
  for (const customer of customers) {
    const sites = (await api(server.url, cookie, 'GET', `/api/addresses?kind=site&customer=${customer.id}`)).body.items;
    if (sites[0]?.depotId === 1) return { ...customer, site: sites[0] };
  }
  throw new Error('no Oslo customer in the search');
}

async function chooseShipper(name) {
  await page.click('#import-shipper');
  await page.send('Input.insertText', { text: name });
  await press(page, '[role=option]', new RegExp('^' + name.replace(/[^\p{L}\p{N} ]/gu, '.')));
  await page.wait('!!document.querySelector("input[type=file]:not([disabled])")', 'the file chooser to open up');
}

test('J11 import: one bad row and two new addresses, corrected in the grid, imported once', { timeout: 240000 }, async () => {
  const dana = await apiSignIn(server.url, people.dana);
  const from = await shipper(dana);
  const total = async query => (await api(server.url, dana, 'GET', '/api/orders?pageSize=1' + query)).body.total;
  const before = await total('');
  const row = (name, street, weight) => `${name};;${street};${from.site.postalCode};15.12.2026;08.00;12.00;${weight};1;nei`;
  const file = write('monday.csv', '\uFEFFMottaker;Telefon;Gateadresse;Postnummer;Leveringsdato;Vindu fra;Vindu til;Vekt (kg);Kolli;Kjølt\r\n'
    + [row('J11 A', from.site.street, '12,5'), row('J11 B', from.site.street, '3'), row('J11 C', 'Nyveien 71', '4'), row('J11 D', 'Nyveien 72', '5'), row('J11 E', from.site.street, '1.234'), row('J11 F', from.site.street, '7')].join('\r\n'));
  await signIn(page, server.url, people.dana, '/orders');
  await heading('Orders');
  await page.click('#orders-import');
  await heading('Import orders');
  await see(page, 'Choose the shipper first.');
  assert.deepEqual(await checkPage(page), []);
  await chooseShipper(from.name);
  await page.setFileInputFiles('input[type=file]', [file]);
  await heading('monday.csv');
  const id = Number((await page.evaluate('location.pathname')).split('/').pop());
  const stats = async (rows, ready, bad, fresh) => page.wait(`(t => /Rows\\s*${rows}\\s*Ready\\s*${ready}\\s*With problems\\s*${bad}\\s*New addresses\\s*${fresh}/.test(t))(document.querySelector('main').innerText)`, `the counts ${rows} ${ready} ${bad} ${fresh}`);
  await stats(6, 5, 1, 2);
  await see(page, 'Line 6: Weight (kg): "1.234" is unclear.');
  assert.deepEqual(await checkPage(page), []);
  assert.equal(await page.evaluate('document.querySelector("#import-commit-open").textContent.trim()'), 'Import 5 orders');

  // Correct the weight in the grid; leaving with the correction unsaved asks first.
  const cell = `Array.from(document.querySelectorAll('#import-grid [role=gridcell][aria-invalid=true]'))`;
  await page.wait(`${cell}.length === 1`, 'the marked cell');
  await page.evaluate(`${cell}[0].setAttribute('data-probe', 'cell')`);
  await page.click('[data-probe="cell"]');
  await page.send('Input.insertText', { text: '1.5' });
  await page.key('Enter');
  await see(page, 'Save your corrections before you import.');
  assert.ok(await page.evaluate('document.querySelector("#import-commit-open").disabled'), 'no import with unsaved corrections');
  await press(page, 'nav a', /^Customers/);
  await page.wait('!!document.querySelector("[role=dialog], [role=alertdialog]")', 'the question before leaving');
  await press(page, '[role=dialog] button, [role=alertdialog] button', /stay|keep/i);
  await page.click('#import-save');
  await see(page, 'The corrections are saved');
  await stats(6, 6, 0, 2);
  await page.wait('document.activeElement?.id === "import-notice"', 'the focus on the notice when the grid is gone');

  await page.click('#import-commit-open');
  await see(page, 'New addresses created: 2.');
  await press(page, '[role=dialog] button, [role=alertdialog] button', /^Import 6 orders$/);
  await see(page, '6 orders imported.');
  await page.wait('document.activeElement?.id === "import-done"', 'the focus on the result');
  assert.ok(!(await page.evaluate('!!document.querySelector("#import-commit-open")')), 'no second import is offered');
  assert.equal(await total(''), before + 6);
  const batch = (await api(server.url, dana, 'GET', `/api/imports/${id}`)).body.batch;
  const again = await api(server.url, dana, 'POST', `/api/imports/${id}/commit`, { version: batch.version });
  assert.equal(again.status, 409);
  assert.equal(again.body.code, 'alreadyCommitted');

  await page.click('#import-orders');
  await heading('Orders');
  await page.wait('/1–6 of 6/.test(document.body.innerText)', 'exactly the imported orders');
  await page.click('#orders-import-chip-remove');
  await page.wait('!location.search.includes("import=")', 'the filter taken away');
  await goto(page, server.url + '/orders/import');
  await see(page, 'monday.csv');
  assert.deepEqual(problems(page, refusals), []);
});

test('F30 a file of 2 001 rows is refused with the reason, and a viewer has no import', { timeout: 180000 }, async () => {
  const dana = await apiSignIn(server.url, people.dana);
  const from = await shipper(dana);
  const batches = async () => (await api(server.url, dana, 'GET', '/api/imports')).body.items.length;
  const had = await batches();
  const header = 'Street,Postal code,Due,Window from,Window to,Weight,Parcels\n';
  const file = write('big.csv', header + `${from.site.street.replace(/,/g, ' ')},${from.site.postalCode},${dayAt(2)},08:00,12:00,5,1\n`.repeat(2001));
  await signIn(page, server.url, people.dana, '/orders/import');
  await goto(page, server.url + '/orders/import');
  await heading('Import orders');
  await chooseShipper(from.name);
  await page.setFileInputFiles('input[type=file]', [file]);
  await see(page, 'The file has more than 2000 rows');
  assert.equal(await batches(), had, 'nothing is kept of a refused file');
  const vera = await apiSignIn(server.url, people.vera);
  assert.equal((await api(server.url, vera, 'GET', '/api/imports')).status, 403);
  assert.deepEqual(problems(page, refusals), []);
});
