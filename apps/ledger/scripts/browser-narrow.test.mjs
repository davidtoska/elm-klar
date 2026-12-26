// Route sweep at 390 x 844 (COMMON C14) and in Norwegian (C9) for the screens built so far: nothing
// scrolls sideways except a table inside its own container, every page passes checkPage, and in
// Norwegian the heading of a screen is not the English one. One server and one browser for the file.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, frames, problems, signIn, sessionCookie, shoot, startApp } from './server.mjs';

const KARI = { email: 'kari.controller@ledger.example', password: 'ledger-controller-1' };

let app;
let page;
let cookie;

before(async () => {
  app = await startApp({ name: 'ledger' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  cookie = await sessionCookie(app.url, KARI);
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function visit(path) {
  const pathname = new URL(app.url + path).pathname;
  await page.send('Page.navigate', { url: app.url + path });
  await page.wait(`location.pathname === ${JSON.stringify(pathname)} && document.readyState === 'complete'`, `the address ${path}`);
  await page.wait(`document.querySelector('h1')`, `a heading at ${path}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]') && !document.body.innerText.includes('Loading') && !document.body.innerText.includes('Laster')`, 'loading to end');
  await frames(page);
}

async function routes() {
  const first = async path => (await api(app.url, cookie, 'GET', path)).body.items[0].id;
  const invoice = await first('/api/invoices');
  const issued = await first('/api/invoices?status=issued&kind=invoice');
  const supplier = await first('/api/suppliers');
  const account = await first('/api/accounts');
  return ['/', '/accounts', '/journal', '/journal/new', '/customers', '/customers/new', '/invoices', '/invoices/new', `/invoices/${invoice}`,
    `/journal/${await first('/api/journal')}`, `/customers/${await first('/api/customers')}`, '/bank', '/bank/import', '/periods', '/audit', '/settings',
    `/invoices/${issued}`, `/invoices/${issued}/credit`, `/accounts/${account}`, `/accounts/${account}/edit`, '/suppliers', '/suppliers/new', `/suppliers/${supplier}`, '/bills', '/bills/new', '/bills/pay', '/bills/pay/1', `/bills/${await first('/api/bills')}`,
    '/products', '/reminders', '/bank/rules', '/bank/reconcile/1', `/periods/${await first('/api/periods')}`, '/reports/trial-balance', '/reports/profit-loss', '/reports/balance-sheet',
    '/reports/vat', '/reports/vat/2026-T5', '/reports/aged', '/budget', '/admin/rates', '/notifications', '/search?q=nord', '/settings/profile'];
}

async function signedIn() {
  await page.navigate(app.url + '/');
  await page.wait(`!!document.querySelector('#sign-in') || document.body.innerText.includes('Kari Hansen')`, 'the sign-in card or the shell');
  if (await page.evaluate(`!document.querySelector('#sign-in')`)) return;
  await signIn(page, app.url, KARI);
  await page.wait(`document.body.innerText.includes('Kari Hansen') && !document.querySelector('#sign-in')`, 'the signed-in shell');
}

test('C14 narrow: 390 px, no route scrolls sideways outside a table and every page is clean', { timeout: 60000 * 5 }, async () => {
  await signedIn();
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
  const wide = [];
  const bad = [];
  const cut = [];
  for (const path of await routes()) {
    await visit(path);
    const over = await page.evaluate(`document.documentElement.scrollWidth - window.innerWidth`);
    if (over > 1) wide.push(`${path} +${over}px`);
    const found = await checkPage(page);
    if (found.length) bad.push(`${path}: ${found.join('; ')}`);
    for (const word of await page.evaluate(`[...document.querySelectorAll('[role=radiogroup] *')].filter(e => getComputedStyle(e).textOverflow === 'ellipsis' && e.clientWidth > 1 && e.scrollWidth > e.clientWidth + 1).map(e => e.textContent.trim())`)) cut.push(`${path}: ${word}`);
  }
  // Back to the size browser() starts with: clearing the override leaves a 500 px window in headless Chrome.
  await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
  await new Promise(done => setTimeout(done, 500)); // the page settles at its width before the next click
  assert.deepEqual(wide, [], 'nothing scrolls sideways');
  assert.deepEqual(cut, [], 'every choice can be read');
  assert.deepEqual(bad, [], 'every route passes the page checks');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});

test('ledger-1-19, 2-7: at 390 px a tapped bank line brings its suggestion into view, and a button leads back', { timeout: 60000 * 2 }, async () => {
  await signedIn();
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
  try {
    await visit('/bank/reconcile/1');
    const first = (await api(app.url, cookie, 'GET', '/api/bank/transactions?account=1&status=open&pageSize=50&sort=date&dir=asc')).body.items.find(l => l.kid);
    await page.click(`#reconcile-line-${first.id}`);
    await page.wait(`!!document.getElementById('reconcile-accept-1')`, 'the suggestion');
    const top = `document.getElementById('reconcile-accept-1').getBoundingClientRect()`;
    await page.wait(`${top}.top >= 0 && ${top}.bottom <= innerHeight`, 'Accept inside the window');
    assert.equal(await page.evaluate(`document.activeElement.id`), 'reconcile-detail', 'the details have the focus');
    await shoot(page, 'narrow-reconcile-detail');
    await page.click('#reconcile-back');
    const row = `document.getElementById('reconcile-line-${first.id}').getBoundingClientRect()`;
    await page.wait(`document.activeElement.id === 'reconcile-line-${first.id}' && ${row}.top >= 0 && ${row}.bottom <= innerHeight`, 'back at the line');
    await shoot(page, 'narrow-reconcile-back');
  } finally {
    await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
    await new Promise(done => setTimeout(done, 500));
  }
});

test('ledger-g1-3: at 390 px a print page has a margin, and a table wider than the page scrolls in its own frame', { timeout: 60000 * 3 }, async () => {
  await signedIn();
  const get = async path => (await api(app.url, cookie, 'GET', path)).body;
  const post = async (path, body) => { const answer = await api(app.url, cookie, 'POST', path, body); assert.ok(answer.status < 300, answer.text); return answer.body; };
  const customer = (await get('/api/customers?active=true&currency=NOK&pageSize=1&sort=name')).items[0];
  const invoice = await post('/api/invoices', { customerId: customer.id, issueDate: '2026-11-02', dueDate: '2026-11-16', currency: 'NOK', note: 'Late', lines: [{ description: 'Late vare', quantity: 1, unitPrice: 100000, vatBp: 2500 }] });
  await post(`/api/invoices/${invoice.id}/issue`, {});
  await post('/api/reminders/runs', { ids: [invoice.id], fee: 0 });
  const reminder = (await get(`/api/invoices/${invoice.id}`)).reminders[0];
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
  const bad = [];
  try {
    for (const path of [`/print/invoice/${invoice.id}`, `/print/statement/${customer.id}`, `/print/reminder/${reminder.id}`, '/print/vat/2026-T4', '/print/report/trial-balance']) {
      await page.navigate(app.url + path);
      await page.wait(`!!document.querySelector('.print-doc table, .print-doc dl') && !document.querySelector('[aria-busy="true"]')`, `the document at ${path}`);
      await frames(page);
      const over = await page.evaluate('document.documentElement.scrollWidth - innerWidth');
      if (over > 0) bad.push(`${path}: the page is ${over}px wider than the screen`);
      // What stands at the edge: everything outside a table's frame, and the frames themselves.
      bad.push(...await page.evaluate(`[...document.querySelectorAll('.print-page *')].filter(e => !e.parentElement.closest('[role=region]') && !e.matches('.print-hide, .print-hide > *, .print-doc'))
        .map(e => [e, e.getBoundingClientRect()]).filter(([, r]) => r.width > 1 && (r.left < 12 || r.right > innerWidth - 12))
        .map(([e, r]) => ${JSON.stringify(path)} + ': <' + e.tagName.toLowerCase() + '> from ' + Math.round(r.left) + ' to ' + Math.round(r.right)).slice(0, 3)`));
      // A frame shows all of its table when it is scrolled to the end, and is reached with the keyboard.
      bad.push(...await page.evaluate(`[...document.querySelectorAll('.print-doc table')].filter(t => { const f = t.closest('[role=region]'); if (!f || f.tabIndex !== 0 || !f.getAttribute('aria-label')) return true;
        f.scrollLeft = 9999; const right = t.getBoundingClientRect().right > f.getBoundingClientRect().right + 1; f.scrollLeft = 0; return right; }).map(() => ${JSON.stringify(path)} + ': a table outside a frame')`));
      await page.send('Emulation.setEmulatedMedia', { media: 'print' });
      bad.push(...await page.evaluate(`[...document.querySelectorAll('.print-doc [role=region]')].filter(f => getComputedStyle(f).overflowX !== 'visible').map(() => ${JSON.stringify(path)} + ': a frame on paper')`));
      if (await page.evaluate(`parseFloat(getComputedStyle(document.querySelector('.print-doc')).paddingLeft)`) !== 0) bad.push(`${path}: a second margin on paper`);
      await page.send('Emulation.setEmulatedMedia', { media: '' });
      await shoot(page, `narrow-print${path.replace(/^.print/, '').replace(/\W/g, '-')}`);
    }
  } finally {
    await page.send('Emulation.setEmulatedMedia', { media: '' });
    await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
    await new Promise(done => setTimeout(done, 500));
  }
  assert.deepEqual(bad, []);
});

test('C9 Norwegian sweep: the same routes in Norwegian have their own headings and are clean', { timeout: 60000 * 5 }, async () => {
  await signedIn();
  const list = await routes();
  const english = {};
  for (const path of list) {
    await visit(path);
    english[path] = await page.evaluate(`document.querySelector('h1').textContent.trim()`);
  }
  const put = await page.evaluate(`fetch('/api/preferences', { method: 'PUT', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'narrow-nb-1' }, body: JSON.stringify({ locale: 'nb', mode: 'light', density: 'normal' }) }).then(r => r.status)`);
  assert.ok(put === 200 || put === 204, `preferences saved: ${put}`);
  await page.send('Page.reload');
  await page.wait(`document.documentElement.lang === 'nb' || document.body.innerText.includes('Kari Hansen')`, 'the shell in Norwegian');
  const same = [];
  const bad = [];
  for (const path of list) {
    await visit(path);
    const heading = await page.evaluate(`document.querySelector('h1').textContent.trim()`);
    if (heading === english[path] && !/\d/.test(heading) && !/^\/(suppliers|customers)\/\d/.test(path)) // a record is headed by its name
      same.push(`${path}: ${heading}`);
    const found = await checkPage(page);
    if (found.length) bad.push(`${path}: ${found.join('; ')}`);
  }
  assert.deepEqual(bad, [], 'every route passes the page checks in Norwegian');
  assert.deepEqual(same, [], 'headings that are still English');
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});
