// S28 T2: a line coded by hand gives "Create rule from this"; the drawer is filled in, counts the open
// lines, saves, and the rule is applied and undone. The order is kept, only the operators the
// server knows are offered, a stale save offers the other version, and the auditor only reads.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, fill, frames, gone, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const ANNA = { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' };
const VERA = { email: 'vera.auditor@ledger.example', password: 'ledger-auditor-1' };

let app;
let page;
let anna;

before(async () => {
  app = await startApp({ name: 'ledger' });
  anna = await sessionCookie(app.url, ANNA);
  const form = new FormData();
  form.set('bankAccountId', '2');
  form.set('file', new Blob([['date,text,counterparty,amount,reference,kid',
    '2026-12-10,Kaffe desember,Havnebua Kaffe AS,-250.00,,',
    '2026-12-11,Kaffe til styret,Havnebua Kaffe AS,-125.00,,',
    '2026-12-12,Kaffe og kake,Havnebua Kaffe AS,-500.00,,'].join('\n') + '\n'], { type: 'text/csv' }), 'coffee.csv');
  const staged = await fetch(`${app.url}/api/bank/imports`, { method: 'POST', body: form, headers: { Cookie: anna, 'Idempotency-Key': 'rules-up' } });
  const body = await staged.json();
  assert.equal(staged.status, 201, JSON.stringify(body));
  const commit = await api(app.url, anna, 'POST', `/api/bank/imports/${body.id}/commit`, {});
  assert.equal(commit.status, 200, commit.text);
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  await signIn(page, app.url, ANNA, 'Dashboard');
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function open(address, heading) {
  await page.navigate(app.url + address);
  await page.wait(`document.querySelector('h1')?.textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loaded');
  await frames(page);
}

async function shoot(name) {
  if (!process.env.LEDGER_SHOTS) return;
  for (const [width, height] of [[1280, 1000], [390, 1100]]) {
    await page.send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: false });
    await new Promise(done => setTimeout(done, 500));
    const picture = await page.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: true });
    fs.writeFileSync(path.join(process.env.LEDGER_SHOTS, `${name}-${width}.png`), Buffer.from(picture.data, 'base64'));
  }
  await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
  await new Promise(done => setTimeout(done, 500)); // the page settles at its width before the next click
  await frames(page);
}

const openLines = async () => (await api(app.url, anna, 'GET', '/api/bank/transactions?account=2&status=open&pageSize=50&sort=date&dir=asc')).body.items.filter(l => l.counterparty.startsWith('Havnebua'));
const rules = async () => (await api(app.url, anna, 'GET', '/api/bank/rules')).body.items;
const drawer = `!!document.getElementById('bank-rule-form')`;

async function choose(label, option) {
  const field = `[...document.querySelectorAll('[role=combobox]')].find(e => [...(e.labels || [])].some(l => l.textContent.trim().startsWith(${JSON.stringify(label)})) || (e.getAttribute('aria-label') || '').startsWith(${JSON.stringify(label)}) || (document.getElementById((e.getAttribute('aria-labelledby') || '').split(' ')[0])?.textContent || '').trim().startsWith(${JSON.stringify(label)}))`;
  await page.wait(`!!${field}`, `the field ${label}`);
  await page.evaluate(`${field}.click()`);
  await page.wait(`document.querySelectorAll('[role=option]').length > 0`, `the options of ${label}`);
  if (await page.evaluate(`document.activeElement?.id.endsWith('-search')`)) await page.send('Input.insertText', { text: option });
  await page.wait(`(() => { const o = [...document.querySelectorAll('[role=option]')].find(o => o.innerText.trim().startsWith(${JSON.stringify(option)})); if (o) o.click(); return !!o; })()`, `${option} in ${label}`);
  await frames(page);
}

test('T2 a line coded by hand becomes a rule that is counted, saved, applied and undone', { timeout: 300000 }, async () => {
  const [line] = await openLines();
  await open('/bank/reconcile/2', 'Reconciliation');
  await page.wait(`!!document.getElementById('reconcile-line-${line.id}')`, 'the line');
  await page.click(`#reconcile-line-${line.id}`);
  await page.click('#reconcile-create');
  await choose('Account', '6900');
  await choose('VAT code', '1');
  await page.click('#reconcile-dialog-submit');
  await see(page, 'Create rule from this');
  await shoot('rule-offer');
  await click(page, 'button', 'Create rule from this');
  await page.wait(drawer, 'the drawer');
  await page.wait(`[...document.querySelectorAll('#bank-rule-form input')].some(i => i.value === 'Havnebua Kaffe AS')`, 'the counterparty in the form');
  await page.wait(`/\\b2\\b/.test(document.querySelector('#bank-rule-form').innerText.match(/.*match.*/i)?.[0] || '')`, 'the two open lines are counted');
  assert.deepEqual(await checkPage(page), [], 'the drawer is clean');
  await shoot('rule-drawer');
  await fill(page, 'Name', 'Coffee');
  await click(page, 'button', 'Save');
  await page.wait(`!${drawer}`, 'saved');
  await see(page, 'Coffee');
  const saved = (await rules()).find(r => r.name === 'Coffee');
  assert.equal(saved.accountCode, '6900');
  assert.equal(saved.vatCode, '1');
  assert.equal(saved.direction, 'out');

  // The workbench names the rule on its card.
  await open('/bank/reconcile/2', 'Reconciliation');
  const [next] = await openLines();
  await page.wait(`!!document.getElementById('reconcile-line-${next.id}')`, 'the next line');
  await page.click(`#reconcile-line-${next.id}`);
  await see(page, 'From the bank rule Coffee');
  await shoot('rule-card');

  // Only this rule is active while it is applied, so the batch is its two lines.
  for (const r of await rules()) if (r.active && r.name !== 'Coffee') {
    const { id, accountCode, hits, lastHitAt, ...body } = r;
    assert.equal((await api(app.url, anna, 'PUT', `/api/bank/rules/${id}`, { ...body, active: false })).status, 200);
  }
  await open('/bank/rules', 'Bank rules');
  await page.click('#bank-rules-apply');
  await see(page, '2 lines posted');
  assert.equal((await openLines()).length, 0);
  await click(page, 'button', 'Undo all');
  await see(page, '2 lines are open again');
  assert.equal((await openLines()).length, 2);
});

test('S28 the order of the rules is kept, and only the operators of the server are offered', { timeout: 240000 }, async () => {
  await open('/bank/rules', 'Bank rules');
  const before = (await rules()).map(r => r.id);
  await shoot('rules');
  assert.deepEqual(await checkPage(page), [], 'the page is clean');
  await page.click(`#bank-rules-down-${before[0]}`);
  await page.wait(`fetch('/api/bank/rules').then(r => r.json()).then(b => b.items[1].id === ${before[0]})`, 'the server has the new order');
  await open('/bank/rules', 'Bank rules');
  await page.wait(`document.querySelector('[id^=bank-rule-edit-]').id === 'bank-rule-edit-${before[1]}'`, 'the new order after a reload');

  await page.click(`#bank-rule-edit-${before[1]}`);
  await page.wait(drawer, 'the drawer');
  const offered = await page.evaluate(`(async () => {
    const selects = [...document.querySelectorAll('#bank-rule-form select')];
    if (selects.length) return selects.map(s => [...s.options].map(o => o.textContent.trim()));
    const out = [];
    for (const c of document.querySelectorAll('#bank-rule-form [role=combobox]')) { c.click(); await new Promise(r => setTimeout(r, 200)); out.push([...document.querySelectorAll('[role=option]')].map(o => o.innerText.trim())); c.click(); await new Promise(r => setTimeout(r, 200)); }
    return out;
  })()`);
  const operators = offered.find(list => list.some(o => /contains/i.test(o)));
  assert.ok(operators, `the operators: ${JSON.stringify(offered)}`);
  assert.equal(operators.length, 4, `four operators for a text: ${JSON.stringify(operators)}`);
  assert.ok(!operators.some(o => /ends/i.test(o)));
});

test('S28 a rule without a condition is refused in the form; a stale save offers the other version; delete asks', { timeout: 240000 }, async () => {
  await open('/bank/rules', 'Bank rules');
  await page.click('#bank-rule-new');
  await page.wait(drawer, 'the drawer');
  await fill(page, 'Name', 'Empty');
  await click(page, 'button', 'Save');
  await see(page, 'Add at least one condition');
  await click(page, 'button', 'Cancel');
  await page.wait(`!${drawer}`, 'closed');

  const coffee = (await rules()).find(r => r.name === 'Coffee');
  await page.click(`#bank-rule-edit-${coffee.id}`);
  await page.wait(drawer, 'the drawer');
  const { id, accountCode, hits, lastHitAt, ...body } = coffee;
  assert.equal((await api(app.url, anna, 'PUT', `/api/bank/rules/${id}`, { ...body, name: 'Coffee and cake' })).status, 200);
  await fill(page, 'Name', 'Coffee mine');
  await click(page, 'button', 'Save');
  await see(page, 'Someone else changed this rule');
  await click(page, 'button', 'Load their version');
  await page.wait(`[...document.querySelectorAll('#bank-rule-form input')].some(i => i.value === 'Coffee and cake')`, 'their version');
  await click(page, 'button', 'Cancel');
  await page.wait(`!${drawer}`, 'closed');

  await page.click(`#bank-rule-delete-${id}`);
  await see(page, 'What it has posted stays as it is.');
  await page.click('#bank-rule-delete-dialog-confirm');
  await page.wait(`!document.getElementById('bank-rule-edit-${id}')`, 'the rule is gone');
  assert.ok(!(await rules()).some(r => r.id === id));
  assert.deepEqual(problems(page, /401|409|422|Failed to load resource/), []);
});

test('S28 the auditor reads the rules and changes nothing', { timeout: 180000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, VERA, 'Dashboard');
  await open('/bank/rules', 'Bank rules');
  await see(page, 'Telenor');
  await gone(page, 'New rule');
  assert.equal(await page.evaluate(`[...document.querySelectorAll('#bank-rules-card button')].filter(b => !b.disabled && b.getAttribute('aria-disabled') !== 'true').length`), 0);
});
