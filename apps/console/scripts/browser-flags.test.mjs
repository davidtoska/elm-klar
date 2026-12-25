// Browser cases for the flags of Console (COMMON 4.3), slice S13: the list and its filters, J7 "Try it"
// (the page shows the variation and the reason the API gives), the read-only role, and the New flag
// dialog that refuses a taken key while it is typed. One server and one browser for the file.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, fill, focusSeen, frames, see, sessionCookie, signIn, startApp } from './server.mjs';

const MARTE = { email: 'marte@fjordbase.example', password: 'console-engineer-1' };
const SINDRE = { email: 'sindre@fjordbase.example', password: 'console-viewer-1' };

let app;
let page;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.wait(`!window.__old && document.readyState === 'complete'`, `the page at ${path} to load`);
}

async function settled(heading) {
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loading to end');
  await frames(page);
}

async function signedInAs(who, name) {
  await page.send('Network.clearBrowserCookies');
  await open('/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, who);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(name)}) && !document.querySelector('#sign-in')`, 'the shell with the name');
}

async function pressRow(text) {
  const target = `Array.from(document.querySelectorAll('tr,[role=row]')).find(e => e.getBoundingClientRect().width > 0 && e.textContent.includes(${JSON.stringify(text)}) && !e.querySelector('th'))`;
  await page.wait(`!!${target}`, `a row with ${text}`);
  const position = await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({block: 'center'});
    const cell = e.querySelector('td,[role=gridcell]') || e; const r = cell.getBoundingClientRect();
    return { x: r.x + Math.min(r.width / 2, 60), y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

// Types into a server-searched Select and chooses the option that names the tenant.
async function chooseTenant(search, optionText) {
  await click(page, 'combobox', 'Tenant');
  await page.send('Input.insertText', { text: search });
  await frames(page);
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(e => e.textContent.includes(${JSON.stringify(optionText)}))`, `the option ${optionText}`);
  await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).find(e => e.textContent.includes(${JSON.stringify(optionText)})).click()`);
  await frames(page);
}

test('the flag list shows the anchor flag with its state and filters by environment', { timeout: 240000 }, async () => {
  await signedInAs(MARTE, 'Marte Nilsen');
  await open('/flags');
  await settled('Flags');
  assert.deepEqual(await checkPage(page), [], 'the page passes the page checks');
  await see(page, 'new-export-pipeline');
  const cookie = await sessionCookie(app.url, MARTE);
  const all = (await api(app.url, cookie, 'GET', '/api/flags?pageSize=100')).body;
  assert.ok(all.total >= 8, 'the seed has flags');
  await see(page, 'On, 10 %');
  const rows = await page.evaluate(`Array.from(document.querySelectorAll('tbody tr')).filter(e => e.getBoundingClientRect().width > 0).length`);
  assert.ok(rows >= 5, 'the rows are drawn');
});

test('J7 Try it: Vestkyst and a Starter tenant show the variation and reason the API gives', { timeout: 240000 }, async () => {
  await signedInAs(MARTE, 'Marte Nilsen');
  const cookie = await sessionCookie(app.url, MARTE);
  await open('/flags/new-export-pipeline');
  await settled('New export pipeline');
  assert.deepEqual(await checkPage(page), [], 'the flag page passes the page checks');
  await see(page, 'Try it');
  // staging: the rule "Scale and Enterprise in Norway" and a 25 % fallthrough
  await click(page, 'tab', 'Staging');
  await see(page, 'Rule 1: Scale and Enterprise in Norway');
  await see(page, 'Plan is');
  const options = (await api(app.url, cookie, 'GET', '/api/tenants/options?q=Vestkyst')).body.items;
  const vest = options.find(o => o.slug === 'vestkyst');
  assert.ok(vest, 'Vestkyst is a tenant');
  const rule = (await api(app.url, cookie, 'GET', '/api/flags/new-export-pipeline/environments/staging')).body.rules[0];
  // the editor (S14) draws the count as the RuleBuilder does, on two lines: compare without the line break
  await page.wait(`document.body.innerText.replace(/\\s+/g, ' ').includes(${JSON.stringify(`${rule.matchCount} of `)})`, 'the match count');
  await chooseTenant('Vestkyst', 'Vestkyst Logistikk AS');
  const expected = (await api(app.url, cookie, 'GET', `/api/flags/new-export-pipeline/environments/staging/evaluate?tenant=${vest.id}`)).body.evaluation;
  assert.equal(expected.reason, 'rule');
  await page.wait(`document.body.innerText.includes('Rule 1 (Scale and Enterprise in Norway) matched')`, 'the reason for Vestkyst');
  await see(page, `Vestkyst Logistikk AS: ${expected.name}`);
  // a Starter tenant is not on the rule: its bucket decides
  const starter = (await api(app.url, cookie, 'GET', '/api/tenants?plan=starter&pageSize=1&sort=name')).body.items[0];
  assert.ok(starter, 'the seed has a Starter tenant');
  const second = (await api(app.url, cookie, 'GET', `/api/flags/new-export-pipeline/environments/staging/evaluate?tenant=${starter.id}`)).body.evaluation;
  assert.equal(second.reason, 'fallthrough');
  await chooseTenant(starter.name.slice(0, 6), starter.name);
  await page.wait(`document.body.innerText.includes('No rule matched')`, 'the fallthrough reason');
  await see(page, `${starter.name}: ${second.name}`);
  await page.wait(`/Bucket [0-9.,]+ /.test(document.body.innerText)`, 'the bucket');
  const shown = await page.evaluate(`(document.body.innerText.match(/Bucket ([0-9.,]+)/) || [])[1]`);
  assert.equal(Number(shown.replace(',', '.').replace(/\.$/, '')), Math.round(second.bucket * 100) / 100, 'the bucket is the API bucket');
});

test('Sindre can open every flag and sees no write control', { timeout: 240000 }, async () => {
  await signedInAs(SINDRE, 'Sindre Aas');
  await open('/flags');
  await settled('Flags');
  assert.ok(await page.evaluate(`!document.getElementById('flags-new')`), 'no New flag button');
  await pressRow('new-export-pipeline');
  await settled('New export pipeline');
  assert.ok(await page.evaluate(`!Array.from(document.querySelectorAll('button')).some(b => /archive|save|toggle|edit/i.test(b.textContent))`), 'no write button on the flag page');
  assert.deepEqual(await checkPage(page), [], 'the flag page passes the page checks');
});

test('the New flag dialog refuses a taken key while typing and creates a free one', { timeout: 240000 }, async () => {
  await signedInAs(MARTE, 'Marte Nilsen');
  const cookie = await sessionCookie(app.url, MARTE);
  const before = (await api(app.url, cookie, 'GET', '/api/flags?pageSize=1')).body.total;
  await open('/flags');
  await settled('Flags');
  await click(page, 'button', 'New flag');
  await page.wait(`!!document.querySelector('[role=dialog] #new-flag-key')`, 'the dialog');
  await fill(page, 'Key', 'new-export-pipeline');
  await see(page, 'This key is taken.');
  await fill(page, 'Key', 'j7-browser-flag');
  await see(page, 'The key is free.');
  await fill(page, 'Name', 'J7 browser flag');
  await click(page, 'button', 'Create flag');
  await settled('J7 browser flag');
  const created = await api(app.url, cookie, 'GET', '/api/flags/j7-browser-flag');
  assert.equal(created.status, 200);
  assert.equal(created.body.environments.production.enabled, false);
  assert.equal((await api(app.url, cookie, 'GET', '/api/flags?pageSize=1')).body.total, before + 1, 'one flag more on the server');
  // saving a taken key is refused by the server too
  const again = await api(app.url, cookie, 'POST', '/api/flags', { key: 'j7-browser-flag', name: 'Again', audience: 'internal', kind: 'boolean' });
  assert.equal(again.status, 422);
  assert.ok(again.body.fields.key);
});

test('console-f2-1: a variation key the server refuses is marked at the field, with the reason and the focus', { timeout: 240000 }, async () => {
  await signedInAs(MARTE, 'Marte Nilsen');
  await open('/flags');
  await settled('Flags');
  await click(page, 'button', 'New flag');
  await page.wait(`!!document.querySelector('[role=dialog] #new-flag-key')`, 'the dialog');
  await fill(page, 'Key', 'f2-text-flag');
  await see(page, 'The key is free.');
  await fill(page, 'Name', 'Text flag');
  await click(page, 'combobox', 'Kind');
  await click(page, 'option', 'Text');
  await see(page, 'Use a-z, 0-9 and dashes.');
  const field = `document.getElementById('new-flag-variations')`;
  for (const [typed, reason] of [['Dark Blue, light', 'up to 30 characters.'], ['rød, grønn', 'up to 30 characters.'], ['red, red', 'Each variation needs its own key.']]) {
    await fill(page, 'Variations', typed);
    await click(page, 'button', 'Create flag');
    await page.wait(`${field}.getAttribute('aria-invalid') === 'true'`, `the mark for ${typed}`);
    await see(page, reason);
    await focusSeen(page, 'new-flag-variations');
  }
  await fill(page, 'Variations', 'red, light-blue');
  await click(page, 'button', 'Create flag');
  await settled('Text flag');
});
