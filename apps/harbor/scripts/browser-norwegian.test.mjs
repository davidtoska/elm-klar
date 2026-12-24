import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, fillSignIn, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// The Norwegian run (H33): C9 (the language switched by hand, texts, messages, a date and an
// amount, after a reload and a new sign-in) and the first half of J1 in Norwegian and dark.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

async function withPage(run, options = {}) {
  const page = await browser({ waitMs: 20000, ...options });
  try { await run(page); } finally { await page.close(); }
}

const ok = r => { assert.equal(r.status, 200, JSON.stringify(r.body)); return r.body; };
const reads = (page, text) => page.wait(`document.body.innerText.includes(${JSON.stringify(text)})`, `the text ${text}`);

// The id of the control under a visible label, which may be marked as required.
async function field(page, label) {
  const id = `[...document.querySelectorAll('label')].find(l => l.textContent.replace('*', '').trim() === ${JSON.stringify(label)})?.htmlFor`;
  await page.wait(`!!${id}`, `the label ${label}`);
  return page.evaluate(id);
}

// Rough lightness of the page's background, 0 to 255, whatever colour syntax the browser reports.
const lightness = page => page.evaluate(`(() => {
  const canvas = document.createElement('canvas').getContext('2d', { willReadFrequently: true });
  let e = document.querySelector('main');
  while (e && /^(transparent|rgba\\(0, 0, 0, 0\\))$/.test(getComputedStyle(e).backgroundColor)) e = e.parentElement;
  canvas.fillStyle = e ? getComputedStyle(e).backgroundColor : 'white';
  canvas.fillRect(0, 0, 1, 1);
  const [r, g, b] = canvas.getImageData(0, 0, 1, 1).data;
  return (r + g + b) / 3;
})()`);

test('C9 Norwegian: the settings page switches it; navigation, headings, client and server messages, a date and an amount; kept over a reload and a new sign-in', { timeout: 180000 }, () => withPage(async page => {
  const morgan = await apiLogin(server.url, users.morgan);
  const beacon = ok(await getApi(server.url, morgan, 'customers/harbor-customer-beacon'));
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/settings');
  await page.click('#language-nb');
  await page.wait(`document.querySelector('h1')?.textContent === 'Innstillinger' && document.documentElement.lang === 'nb'`, 'the heading and the page language');
  const menu = await page.evaluate(`document.querySelector('nav').innerText`);
  for (const name of ['Kunder', 'Tilbud', 'Ordrer']) assert.ok(menu.includes(name), `${name} in ${menu}`);
  // A message of the client: the required name. Then one of the server: the number is taken.
  await page.navigate(server.url + '/#/harbor/customers/new');
  await page.wait('!!document.querySelector("#customer-save")', 'the customer form');
  await page.click('#customer-save');
  await page.wait(`[...document.querySelectorAll('[aria-invalid=true]')].length > 0`, 'the form refuses an empty name');
  const refused = await page.evaluate(`document.querySelector('main').innerText`);
  assert.match(refused, /fylles ut|må ha|Skriv|påkrevd/i);
  assert.doesNotMatch(refused, /is required|Enter a/i);
  await page.text('#' + await field(page, 'Navn'), 'Et navn til');
  await page.text('#' + await field(page, 'Organisasjonsnummer'), beacon.record.data.orgNumber);
  await page.click('#customer-save');
  await reads(page, 'En annen kunde har alt dette organisasjonsnummeret.');
  // Leaving asks about the unsaved form, in Norwegian. The invoices have a date and an amount.
  await page.navigate(server.url + '/#/harbor/invoices');
  await page.click('dialog button, [role=alertdialog] button, [role=dialog] button', 'Forlat');
  await page.wait(`document.querySelector('h1')?.textContent === 'Fakturaer' && !document.querySelector('[aria-busy=true]') && /,\\d{2}/.test(document.querySelector('main table tbody')?.innerText || '')`, 'the invoices');
  const table = await page.evaluate(`document.querySelector('main table tbody').innerText`);
  assert.match(table, /\d{1,3}(\s\d{3})*,\d{2}/, 'an amount with a decimal comma');
  assert.match(table, /\d{1,2}\.\s?(\d{1,2}|jan|feb|mars?|apr|mai|juni?|juli?|aug|sep|okt|nov|des)/, 'a Norwegian date');
  // The choice is kept: over a reload, and for the person after signing out and in again.
  await page.navigate(server.url + '/#/harbor/customers');
  await page.send('Page.reload');
  await page.wait(`document.querySelector('h1')?.textContent === 'Kunder'`, 'Norwegian after a reload');
  await page.click('button[aria-label="Kontomeny"]');
  await page.click('[role="menuitem"]', 'Logg ut');
  await page.wait('!!document.querySelector("#sign-in") && !document.querySelector("#sign-in").getAttribute("aria-busy")', 'signed out');
  await fillSignIn(page, users.morgan.email, 'wrong-password');
  await page.wait(`/E-postadressen eller passordet/.test(document.body.innerText)`, 'the refused sign-in in Norwegian');
  await fillSignIn(page, users.morgan.email, users.morgan.password);
  await page.wait(`document.querySelector('nav')?.innerText.includes('Kunder')`, 'Norwegian after signing in again');
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

test('J1, first half, in Norwegian and dark: the twelve lines, 228 000,00 net, the refused submit names the site, the price under cost, then Noor has it for review', { timeout: 180000 }, () => withPage(async page => {
  const morgan = await apiLogin(server.url, users.morgan);
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/settings');
  if (!await page.evaluate(`document.documentElement.lang === 'nb'`)) await page.click('#language-nb');
  const light = await lightness(page);
  await page.click('#mode-dark');
  await page.wait(`document.querySelector('#mode-dark')?.getAttribute('aria-pressed') === 'true'`, 'dark chosen');
  await page.navigate(server.url + '/#/harbor/requests/harbor-request-beacon');
  await page.click('#action-quote');
  await page.wait('!!document.querySelector("#field-discount")', 'the quote form');
  await page.click('button', 'Kontroller og send inn');
  await page.wait(`/228\\s000,00/.test(document.querySelector('#lines-net')?.innerText || '')`, 'the Norwegian net total');
  assert.match(await page.evaluate(`document.querySelector('#lines-gross').innerText`), /285\s000,00/);
  assert.match(await page.evaluate(`document.querySelector('#quotation-availability').innerText`), /på lager/);
  const dark = await lightness(page);
  assert.ok(light > 200 && dark < 80, `the page background is dark: ${light} then ${dark}`);
  const id = await page.evaluate(`location.hash.split('/').pop()`);
  // The server refuses the submit: one site has no contact.
  await page.click('#action-submit');
  await page.click('button', 'Kontroller og send inn');
  await reads(page, 'Legg til en stedskontakt for');
  assert.equal(ok(await getApi(server.url, morgan, `quotations/${id}`)).record.status, 'draft');
  await page.click('button', 'Avbryt redigering');
  ok(await command(server.url, morgan, 'customers', 'harbor-customer-beacon', 'edit-site', { site: 'site-12', contact: 'Ada, drift', access: 'Hverdager 09:00-16:00' }));
  await page.click('#action-submit');
  await page.click('button', 'Kontroller og send inn');
  await page.wait(`/til godkjenning/.test(document.querySelector('main').innerText)`, 'in review, in Norwegian');
  const noor = await apiLogin(server.url, users.noor);
  const waiting = ok(await getApi(server.url, noor, `quotations/${id}`));
  assert.equal(waiting.record.status, 'in review');
  assert.ok(waiting.actions.some(a => a.id === 'approve'), 'Noor may approve');
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));
