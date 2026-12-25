// Every role through the whole application: each of the five signs in with the form, opens every item
// of its own menu with the mouse, and then every address of the application. A page either stands
// complete and clean, or is the No access page; nothing answers 403 behind a page that is shown, and no
// page links to an address its reader may not open.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, frames, problems, sessionCookie, signIn, startApp } from './server.mjs';

const admins = ['/admin/users', '/admin/roles', '/admin/company'];
const accounting = ['/accounts', '/accounts/N', '/accounts/N/edit', '/journal', '/journal/new', '/journal/N', '/invoices/N/credit', '/bank', '/bank/import', '/bank/rules', '/bank/reconcile/N',
  '/suppliers', '/suppliers/new', '/suppliers/N', '/bills', '/bills/new', '/bills/N', '/bills/pay', '/bills/pay/N', '/reports/trial-balance', '/reports/profit-loss', '/reports/balance-sheet',
  '/reports/vat', '/reports/vat/2026-TN', '/reports/aged', '/budget', '/periods', '/periods/N', '/audit', '/admin/rates'];
const forms = ['/accounts/N/edit', '/journal/new', '/customers/new', '/customers/N/edit', '/invoices/new', '/invoices/N/edit', '/invoices/N/credit', '/bank/import', '/suppliers/new', '/bills/new'];

// denied: the addresses that say No access, with N for a number.
const ROLES = {
  admin: { email: 'ingrid.admin@ledger.example', password: 'ledger-admin-1', denied: [] },
  controller: { email: 'kari.controller@ledger.example', password: 'ledger-controller-1', denied: admins },
  accountant: { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1', denied: ['/audit', ...admins] },
  sales: { email: 'sara.sales@ledger.example', password: 'ledger-sales-1', denied: [...accounting, ...admins] },
  auditor: { email: 'vera.auditor@ledger.example', password: 'ledger-auditor-1', denied: [...forms, ...admins] },
};

let app;
let page;
let addresses;

before(async () => {
  app = await startApp({ name: 'ledger' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 900, deviceScaleFactor: 1, mobile: false });
  await page.send('Network.enable');
  const cookie = await sessionCookie(app.url, ROLES.admin);
  const first = async target => (await api(app.url, cookie, 'GET', target)).body.items[0].id;
  const [invoice, issued, draft, supplier, account, entry, customer, bill, period] = [await first('/api/invoices'), await first('/api/invoices?status=issued&kind=invoice'),
    await first('/api/invoices?status=draft'), await first('/api/suppliers'), await first('/api/accounts?postable=true'), await first('/api/journal'), await first('/api/customers'), await first('/api/bills'), await first('/api/periods')];
  addresses = ['/', '/accounts', `/accounts/${account}`, `/accounts/${account}/edit`, '/journal', '/journal/new', `/journal/${entry}`,
    '/customers', '/customers/new', `/customers/${customer}`, `/customers/${customer}/edit`, '/invoices', '/invoices/new', `/invoices/${invoice}`, `/invoices/${draft}/edit`, `/invoices/${issued}/credit`,
    '/reminders', '/products', '/bank', '/bank/import', '/bank/rules', '/bank/reconcile/1', '/suppliers', '/suppliers/new', `/suppliers/${supplier}`,
    '/bills', '/bills/new', `/bills/${bill}`, '/bills/pay', '/bills/pay/1', '/reports/trial-balance', '/reports/profit-loss', '/reports/balance-sheet', '/reports/vat', '/reports/vat/2026-T5', '/reports/aged',
    '/budget', '/periods', `/periods/${period}`, '/audit', '/admin/users', '/admin/roles', '/admin/company', '/admin/rates', '/notifications', '/search?q=nord', '/settings', '/settings/profile'];
});

after(async () => {
  await page?.close();
  await app?.close();
});

const settled = `document.readyState === 'complete' && !!document.querySelector('h1') && !document.querySelector('[aria-busy="true"]') && !/Loading/.test(document.body.innerText)`;
const menu = `[...document.querySelectorAll('nav a[href^="/"]')].filter(a => a.getBoundingClientRect().height > 0)`;
const shape = address => address.split(/[?#]/)[0].replace(/\d+(?=\/|$)/g, 'N');
const heading = () => page.evaluate(`document.querySelector('h1').textContent.trim()`);

async function shoot(name) {
  if (!process.env.LEDGER_SHOTS) return;
  const picture = await page.send('Page.captureScreenshot', { format: 'png' });
  fs.writeFileSync(path.join(process.env.LEDGER_SHOTS, `role-${name}.png`), Buffer.from(picture.data, 'base64'));
}

for (const [role, person] of Object.entries(ROLES)) {
  test(`${role}: every item of the menu, then every address, is a whole page or No access`, { timeout: 60000 * 5 }, async () => {
    await page.send('Network.clearBrowserCookies');
    await signIn(page, app.url, person);
    await page.wait(`!document.querySelector('#sign-in') && ${settled}`, 'the shell');
    await shoot(role);
    const wrong = [];
    const clean = async place => { for (const problem of await checkPage(page)) wrong.push(`${place}: ${problem}`); };

    const items = await page.evaluate(`${menu}.map(a => a.getAttribute('href'))`);
    assert.ok(items.length >= 4, `the menu of ${role}: ${items}`);
    for (const href of items) {
      const at = await page.evaluate(`(() => { const a = ${menu}.find(a => a.getAttribute('href') === ${JSON.stringify(href)}); a.scrollIntoView({ block: 'center' });
        const r = a.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
      for (const type of ['mousePressed', 'mouseReleased']) await page.send('Input.dispatchMouseEvent', { type, ...at, button: 'left', clickCount: 1 });
      await page.wait(`location.pathname === ${JSON.stringify(href.split('?')[0])} && ${settled}`, `${href} from the menu`);
      if (await heading() === 'No access') wrong.push(`the menu offers ${href}, which says No access`);
      await clean(`menu ${href}`);
    }

    const denied = [];
    const links = new Map(); // the shape of each link, and a page it stands on
    for (const address of addresses) {
      await page.send('Page.navigate', { url: app.url + address });
      await page.wait(`location.pathname === ${JSON.stringify(address.split('?')[0])} && ${settled}`, address);
      await frames(page);
      if (await heading() === 'No access') denied.push(shape(address));
      for (const href of await page.evaluate(`[...document.querySelectorAll('a[href^="/"]')].filter(a => a.getBoundingClientRect().height > 0).map(a => a.getAttribute('href'))`)) links.set(shape(href), address);
      await clean(address);
    }
    assert.deepEqual(denied.toSorted(), person.denied.toSorted(), 'the addresses that say No access');
    for (const href of denied) if (links.has(href)) wrong.push(`${links.get(href)} links to ${href}, which says No access`);
    assert.deepEqual(wrong, []);
    assert.deepEqual(problems(page, /401/), [], 'no refused request and no error behind a page');
  });
}

test('ledger-1-7: the auditor\'s keys on the reconciliation do nothing, and the page does not promise them', { timeout: 120000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, ROLES.auditor);
  await page.wait(`!document.querySelector('#sign-in') && ${settled}`, 'the shell');
  await page.send('Page.navigate', { url: app.url + '/bank/reconcile/1' });
  await page.wait(`location.pathname === '/bank/reconcile/1' && ${settled} && !!document.querySelector('[id^="reconcile-line-"]')`, 'the lines');
  const id = await page.evaluate(`document.querySelector('[id^="reconcile-line-"]').id`);
  await page.click('#' + id);
  await frames(page);
  const before = await page.evaluate('document.body.innerText');
  assert.doesNotMatch(before, /i ignores|m accepts/i);
  for (const key of ['m', 'i', 'c', 's', 'f', 'u']) await page.key(key);
  await new Promise(done => setTimeout(done, 400));
  assert.equal(await page.evaluate(`!!document.querySelector('[role=dialog]')`), false, 'no dialog');
  assert.doesNotMatch(await page.evaluate('document.body.innerText'), /That did not work/);
  assert.equal(await page.evaluate(`!!document.getElementById('${id}')`), true, 'the line is still open');
  await shoot('auditor-reconcile');
  await page.key('j');
  await page.wait(`document.activeElement?.id?.startsWith('reconcile-line-') && document.activeElement.id !== '${id}'`, 'j still moves');
  assert.deepEqual(problems(page, /401/), [], 'nothing was sent and refused');
});

test('ledger-1-15: sales reads an issued invoice with no link to the journal', { timeout: 120000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, ROLES.sales);
  await page.wait(`!document.querySelector('#sign-in') && ${settled}`, 'the shell');
  const cookie = await sessionCookie(app.url, ROLES.sales);
  const issued = (await api(app.url, cookie, 'GET', '/api/invoices?status=issued&kind=invoice')).body.items[0];
  await page.send('Page.navigate', { url: app.url + '/invoices/' + issued.id });
  await page.wait(`document.querySelector('h1')?.textContent.trim() === ${JSON.stringify(issued.number)} && ${settled}`, 'the invoice');
  assert.equal(await page.evaluate(`document.querySelectorAll('a[href^="/journal"]').length`), 0);
});
