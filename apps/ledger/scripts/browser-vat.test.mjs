// S20 VAT return per term, J9: the dashboard tile opens the open term, the terms list opens a return,
// the reconciliation box reads 0, a code opens its lines, and filing (type the term to confirm) locks
// the term: a coded posting into it is refused.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const KARI = { email: 'kari.controller@ledger.example', password: 'ledger-controller-1' };

let app;
let page;
let cookie;

before(async () => {
  app = await startApp({ name: 'ledger' });
  cookie = await sessionCookie(app.url, KARI);
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  await signIn(page, app.url, KARI, 'Dashboard');
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function open(path, heading) {
  await page.navigate(app.url + path);
  await page.wait(`document.querySelector('h1')?.textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]') && !document.body.innerText.includes('Loading')`, 'loaded');
  await frames(page);
}

test('J9 the dashboard tile opens the open term, the list opens a return, the box reads 0, a code opens its lines', { timeout: 120000 }, async () => {
  await page.wait(`(document.getElementById('tile-vat')?.innerText ?? '').includes('VAT payable') && /\\d/.test(document.getElementById('tile-vat')?.innerText ?? '')`, 'the VAT tile has its figure');
  await page.evaluate(`(document.getElementById('tile-vat').closest('a') || document.querySelector('#tile-vat a') || document.getElementById('tile-vat')).click()`);
  await page.wait(`location.pathname === '/reports/vat/2026-T6'`, 'the open term');
  await page.wait(`document.querySelector('h1')?.textContent.includes('2026-T6')`, 'its heading');

  await open('/reports/vat', 'VAT terms');
  await see(page, '2026-T5');
  assert.deepEqual(await checkPage(page), [], 'the terms list is clean');
  await click(page, 'link', '2026-T5');
  await page.wait(`location.pathname === '/reports/vat/2026-T5'`, 'the return of T5');
  await page.wait(`(document.getElementById('vat-difference')?.innerText ?? '').includes('Reconciles')`, 'the box reconciles');
  await see(page, 'Ledger does not submit anything to the tax authority');
  assert.deepEqual(await checkPage(page), [], 'the return page is clean');
  await click(page, 'button', '3');
  await page.wait(`document.body.innerText.includes('Lines with VAT code 3') && !!document.querySelector('#vat-lines-body a[href^="/journal/"]')`, 'the lines of code 3');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('J9 filing a term: earlier terms first, then T5 with the term typed to confirm; the term is locked', { timeout: 180000 }, async () => {
  const terms = (await api(app.url, cookie, 'GET', '/api/vat/terms')).body.rows;
  for (const t of [...terms].reverse()) {
    if (t.term === '2026-T5') break;
    if (t.status === 'open') assert.equal((await api(app.url, cookie, 'POST', `/api/vat/terms/${t.term}/file`, {})).status, 201, `filing ${t.term}`);
  }
  await open('/reports/vat/2026-T5', 'VAT return 2026-T5');
  await page.wait(`!!document.getElementById('vat-file') && document.getElementById('vat-file').getAttribute('aria-disabled') !== 'true'`, 'File return is enabled');
  await click(page, 'button', 'File return');
  await page.wait(`!!document.getElementById('vat-file-dialog-phrase')`, 'the dialog asks for the term');
  await page.evaluate(`(() => { const e = document.getElementById('vat-file-dialog-phrase'); e.focus(); })()`);
  await page.send('Input.insertText', { text: '2026-T5' });
  await frames(page);
  await page.evaluate(`[...document.querySelectorAll('button')].filter(b => b.textContent.trim() === 'File return').pop().click()`);
  await page.wait(`document.body.innerText.includes('Filed by')`, 'the return is filed');
  assert.ok(!(await page.evaluate(`!!document.getElementById('vat-file')`)), 'no File button on a filed term');
  const entry = { date: '2026-10-15', memo: 'Late cost', currency: 'NOK', lines: [] };
  const accounts = (await api(app.url, cookie, 'GET', '/api/meta')).body.chart;
  const id = code => accounts.find(a => a.code === code).id;
  entry.lines = [{ accountId: id('6800'), debit: 12500, vatCode: '1' }, { accountId: id('1920'), credit: 12500 }];
  const refused = await api(app.url, cookie, 'POST', '/api/journal', entry);
  assert.equal(refused.status, 409);
  assert.equal(refused.body.code, 'vatTermFiled');
});

test('S20 the print page of a term has the return and no navigation; the seed filed T4 and paid it', { timeout: 120000 }, async () => {
  const t4 = (await api(app.url, cookie, 'GET', '/api/vat/terms/2026-T4')).body;
  assert.equal(t4.status, 'filed', 'the seed filed T4');
  await page.navigate(app.url + '/print/vat/2026-T5');
  await page.wait(`document.querySelector('h1')?.textContent.includes('2026-T5') && !!document.querySelector('table.print-lines')`, 'the print document');
  assert.ok(await page.evaluate(`!document.querySelector('nav') && document.body.innerText.includes('does not submit anything')`), 'no navigation, and it says nothing is sent');
});

// T6: a filed term is reopened with a reason, a late cost is posted, and the second filing settles the difference.
test('T6 a filed return is corrected: reopen with a reason, post, see the change, file revision 2', { timeout: 180000 }, async () => {
  await open('/reports/vat/2026-T5', 'VAT return 2026-T5');
  await click(page, 'button', 'Reopen for correction');
  await page.wait(`!!document.getElementById('vat-reason')`, 'the reason');
  const confirm = `[...document.querySelectorAll('button')].filter(b => b.textContent.trim() === 'Reopen for correction').pop()`;
  await page.evaluate(`${confirm}.click()`);
  await see(page, 'Say what the correction is for.');
  await page.evaluate(`document.getElementById('vat-reason').focus()`);
  await page.send('Input.insertText', { text: 'A cost was missing' });
  await frames(page);
  await page.evaluate(`${confirm}.click()`);
  await see(page, 'Open for correction');
  await see(page, 'Nothing has changed yet.');
  const october = (await api(app.url, cookie, 'GET', '/api/periods')).body.items.find(p => p.label === '2026-10');
  if (october.status !== 'open') {
    const ingrid = await sessionCookie(app.url, { email: 'ingrid.admin@ledger.example', password: 'ledger-admin-1' });
    const reopened = await api(app.url, ingrid, 'POST', `/api/periods/${october.id}/reopen`, { reason: 'A cost was missing' });
    assert.equal(reopened.status, 200, reopened.text);
  }
  const chart = (await api(app.url, cookie, 'GET', '/api/meta')).body.chart;
  const id = code => chart.find(a => a.code === code).id;
  const posted = await api(app.url, cookie, 'POST', '/api/journal', { date: '2026-10-15', memo: 'Late cost', currency: 'NOK',
    lines: [{ accountId: id('6800'), debit: 12500, vatCode: '1' }, { accountId: id('1920'), credit: 12500 }] });
  assert.equal(posted.status, 201, posted.text);
  await open('/reports/vat/2026-T5', 'VAT return 2026-T5');
  await page.wait(`document.getElementById('vat-changes')?.innerText.includes('Input VAT')`, 'the changed code');
  assert.deepEqual(await checkPage(page), [], 'the reopened return is clean');
  await click(page, 'button', 'File return');
  await page.wait(`!!document.getElementById('vat-file-dialog-phrase')`, 'the dialog asks for the term');
  await page.evaluate(`document.getElementById('vat-file-dialog-phrase').focus()`);
  await page.send('Input.insertText', { text: '2026-T5' });
  await frames(page);
  await page.evaluate(`[...document.querySelectorAll('button')].filter(b => b.textContent.trim() === 'File return').pop().click()`);
  await page.wait(`document.body.innerText.includes('Revision 2') && document.body.innerText.includes('What the correction changed')`, 'the second revision');
  const versions = (await api(app.url, cookie, 'GET', '/api/vat/terms/2026-T5')).body.versions;
  assert.equal(versions.length, 2);
  assert.equal(versions[1].amount, -2500, 'only the difference is settled');
  if (process.env.LEDGER_SHOTS) for (const width of [1280, 390]) {
    await page.send('Emulation.setDeviceMetricsOverride', { width, height: 1700, deviceScaleFactor: 1, mobile: false });
    await frames(page);
    fs.writeFileSync(path.join(process.env.LEDGER_SHOTS, `vat-corrected-${width}.png`), Buffer.from((await page.send('Page.captureScreenshot', { format: 'png' })).data, 'base64'));
  }
});
