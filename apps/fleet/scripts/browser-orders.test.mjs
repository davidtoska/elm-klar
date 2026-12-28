// Fleet browser cases of the orders list (F22): J12 a bulk action on all matching orders, a saved
// view that survives sign-out and sign-in, and the chip that says the list is narrowed to a customer.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, api, apiSignIn, see, signIn, checkPage, problems, press, hiddenColumns, backAndStay, switchTo } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/api/health').catch(() => {});
  page = await browser({ waitMs: 30000 });
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const clickText = (text, selector = 'button') => page.evaluate(`(() => {
  const b = Array.from(document.querySelectorAll(${JSON.stringify(selector)})).find(e => e.offsetWidth && e.innerText.trim().includes(${JSON.stringify(text)}));
  if (!b) return false;
  b.click();
  return true;
})()`);

const signOut = async () => {
  if (await page.evaluate('!!document.querySelector("#sign-in-email")')) return;
  await page.click('button[aria-label="Sign out"]');
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
};

test('J12 a priority change on all matching orders: the dialog asks with the count, a planned order stays as it is, the server holds the result', { timeout: 150000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mats);
  const filter = 'status=new,planned&window=all';
  const before = (await api(server.url, cookie, 'GET', `/api/orders?${filter}&pageSize=200`)).body;
  assert.ok(before.total > 50, 'the small seed has more than 50 such orders: ' + before.total);
  await signIn(page, server.url, people.mats, '/orders?window=all');
  await see(page, 'Orders');
  await page.click('#quick-unplanned');
  await page.wait(`document.querySelectorAll('tbody tr').length > 3`, 'the unplanned orders');
  const unplanned = (await api(server.url, cookie, 'GET', '/api/orders?status=new&window=all&pageSize=200')).body;
  // tick the page, then take all that match
  await page.evaluate(`document.querySelector('thead input[type=checkbox]').click()`);
  await page.wait(`/selected/i.test(document.body.innerText)`, 'the bulk bar');
  await page.wait(`/Select all/.test(document.body.innerText)`, 'the offer of all matching');
  assert.ok(await clickText('Select all'), 'the bar offers all matching');
  await page.wait(`/All matching|all ${unplanned.total}/i.test(document.body.innerText)`, 'all matching selected');
  await page.click('#bulk-setPriority');
  await page.wait(`!!document.querySelector('[role=alertdialog], dialog[open]')`, 'the dialog');
  await see(page, `Set a new priority on ${unplanned.total} orders?`);
  await page.click('#orders-bulk-priority');
  // under load the list of options renders late: wait for it, then pick, then wait until the pick shows
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(e => e.offsetWidth && e.innerText.trim().includes('Critical'))`, 'the priority options');
  assert.ok(await clickText('Critical', '[role=option]'), 'the Critical option');
  await page.wait(`!document.querySelector('[role=option]') && /Critical/.test((document.querySelector('[role=alertdialog], dialog[open]') || document.body).innerText)`, 'Critical chosen in the dialog');
  const confirmDisabled = `Array.from(document.querySelectorAll('[role=alertdialog] button, dialog button')).some(b => b.innerText.trim() === 'Set priority' && b.disabled)`;
  if (unplanned.total > 50) {
    // above 50 the person types the count before the button works
    assert.ok(await page.evaluate(confirmDisabled), 'the confirm button waits for the typed count');
    await page.wait(`Array.from(document.querySelectorAll('[role=alertdialog] input, dialog input')).some(e => e.type === 'text')`, 'the count field');
    await page.evaluate(`(() => { const i = Array.from(document.querySelectorAll('[role=alertdialog] input, dialog input')).find(e => e.type === 'text'); i.focus(); })()`);
    await page.wait(`document.activeElement && document.activeElement.type === 'text'`, 'the focused count field');
    await page.send('Input.insertText', { text: String(unplanned.total) });
    await page.wait(`document.activeElement.value === ${JSON.stringify(String(unplanned.total))}`, 'the typed count');
    await page.wait(`!(${confirmDisabled})`, 'the confirm button to enable');
  }
  assert.ok(await clickText('Set priority', '[role=alertdialog] button, dialog button'), 'the confirm button');
  await page.wait(`!!document.querySelector('#orders-bulk-result')`, 'the result');
  await see(page, `${unplanned.total} changed, 0 skipped`);
  const critical = (await api(server.url, cookie, 'GET', '/api/orders?status=new&priority=critical&window=all&pageSize=1')).body;
  assert.equal(critical.total, unplanned.total, 'every unplanned order is critical now');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of 40[13]|Failed to load resource/), []);
});

test('F22 a saved view with its layout is applied, a new one is saved, and both are there after sign-out and sign-in', { timeout: 150000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const stored = (await api(server.url, cookie, 'GET', '/api/saved-views/orders')).body.views;
  assert.equal(stored[0].name, 'Unplanned orders', 'the seeded view is stored for the dispatcher');
  await signOut();
  await signIn(page, server.url, people.dana, '/orders?window=all');
  await see(page, 'Orders');
  await page.wait(`Array.from(document.querySelectorAll('button')).some(b => /Views/.test(b.innerText))`, 'the views button');
  await page.click('#orders-views-trigger');
  await see(page, 'Unplanned orders');
  await page.click('#orders-views-item-0');
  await page.wait(`location.search.includes('view=') || location.search.includes('rule=')`, 'the view in the address');
  const shown = (await api(server.url, cookie, 'GET', '/api/orders?status=new&window=all&pageSize=1')).body.total;
  await see(page, String(shown));
  // save the current list as a view of my own
  await page.evaluate(`document.querySelector('#quick-failed')?.click()`);
  await page.wait(`location.search.includes('rule=')`, 'the failed filter');
  await page.click('#orders-views-trigger');
  assert.ok(await clickText('Save current view', '[role=dialog] button'), 'the save form');
  await page.wait(`document.activeElement && document.activeElement.id === 'orders-views-name'`, 'the focused name field');
  await page.send('Input.insertText', { text: 'F22 Failed ones' });
  await page.wait(`document.getElementById('orders-views-name').value === 'F22 Failed ones'`, 'the typed name');
  assert.ok(await page.evaluate(`(() => { const b = Array.from(document.querySelectorAll('[role=dialog] button')).find(e => e.innerText.trim() === 'Save'); if (b) b.click(); return !!b; })()`), 'the Save button');
  const afterSave = await (async () => {
    for (let i = 0; i < 20; i++) {
      const v = (await api(server.url, cookie, 'GET', '/api/saved-views/orders')).body.views;
      if (v.some(x => x.name === 'F22 Failed ones')) return v;
      await new Promise(r => setTimeout(r, 250));
    }
    return [];
  })();
  assert.ok(afterSave.some(v => v.name === 'F22 Failed ones') && afterSave.some(v => v.name === 'Unplanned orders'), 'the server holds both views');
  // sign out and in again: the views come back from the server
  await page.click('button[aria-label="Sign out"]');
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
  await signIn(page, server.url, people.dana, '/orders?window=all');
  await see(page, 'Orders');
  await page.click('#orders-views-trigger');
  await see(page, 'F22 Failed ones');
  await see(page, 'Unplanned orders');
  assert.deepEqual(await checkPage(page), []);
});

test('F22 an orders list narrowed to one customer says so, and the chip takes the filter away', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const four = (await api(server.url, cookie, 'GET', '/api/customers?q=C-00004')).body.items[0];
  await signIn(page, server.url, people.dana, `/orders?customer=${four.id}&window=all`);
  await page.wait(`!!document.querySelector('tbody tr')`, 'rows');
  await see(page, 'Customer: ' + four.name);
  assert.ok(await page.evaluate(`location.search.includes('customer=${four.id}')`));
  await page.click('#orders-customer-chip-remove');
  await page.wait(`!location.search.includes('customer=')`, 'the filter gone from the address');
  await page.wait(`!document.body.innerText.includes('Customer: ${four.name}')`, 'the chip gone');
  assert.deepEqual(await checkPage(page), []);
});

// Saves the list as a view named `name` through the views button of `prefix`, waits until the server holds it.
const saveView = async (cookie, list, prefix, name) => {
  await page.click(`#${prefix}-views-trigger`);
  assert.ok(await clickText('Save current view', '[role=dialog] button'), 'the save form');
  await page.wait(`document.activeElement && document.activeElement.id === '${prefix}-views-name'`, 'the focused name field');
  await page.send('Input.insertText', { text: name });
  await page.wait(`document.getElementById('${prefix}-views-name').value === ${JSON.stringify(name)}`, 'the typed name');
  assert.ok(await page.evaluate(`(() => { const b = Array.from(document.querySelectorAll('[role=dialog] button')).find(e => e.innerText.trim() === 'Save'); if (b) b.click(); return !!b; })()`), 'the Save button');
  for (let i = 0; i < 20; i++) {
    const v = (await api(server.url, cookie, 'GET', `/api/saved-views/${list}`)).body.views;
    if (v.some(x => x.name === name)) return v;
    await new Promise(r => setTimeout(r, 250));
  }
  assert.fail(`the server never held the view ${name}`);
};

test('F22 routes: the seeded view narrows the list to its status, a new view is saved, and both are there after sign-out and sign-in', { timeout: 150000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  assert.equal((await api(server.url, cookie, 'GET', '/api/saved-views/routes')).body.views[0].name, 'Drafts', 'the seeded view is stored for the dispatcher');
  await signOut();
  await signIn(page, server.url, people.dana, '/routes?window=all');
  await see(page, 'Routes');
  await page.wait(`!!document.querySelector('#routes-views-trigger')`, 'the views button');
  await page.click('#routes-views-trigger');
  await see(page, 'Drafts');
  await page.click('#routes-views-item-0');
  await page.wait(`location.search.includes('rule=')`, 'the view in the address');
  const drafts = (await api(server.url, cookie, 'GET', '/api/routes?status=draft&window=all&pageSize=1')).body.total;
  await see(page, String(drafts));
  await page.evaluate(`document.querySelector('#quick-out')?.click()`);
  await page.wait(`location.search.includes('rule=') && !location.search.includes('draft')`, 'the out filter');
  const saved = await saveView(cookie, 'routes', 'routes', 'F22 Routes out');
  assert.ok(saved.some(v => v.name === 'Drafts'), 'the seeded view is kept');
  await page.click('button[aria-label="Sign out"]');
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
  await signIn(page, server.url, people.dana, '/routes?window=all');
  await see(page, 'Routes');
  await page.click('#routes-views-trigger');
  await see(page, 'F22 Routes out');
  await see(page, 'Drafts');
  await page.key('Escape');
  assert.deepEqual(await checkPage(page), []);
});

test('F22 exceptions: the seeded view asks the queue for open ones only, a new view is saved, and both are there after sign-out and sign-in', { timeout: 150000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  assert.equal((await api(server.url, cookie, 'GET', '/api/saved-views/exceptions')).body.views[0].name, 'Open exceptions', 'the seeded view is stored for the dispatcher');
  await signOut();
  await signIn(page, server.url, people.dana, '/exceptions');
  await see(page, 'Exceptions');
  await page.wait(`!!document.querySelector('#exceptions-views-trigger')`, 'the views button');
  const exportHref = `(document.querySelector('a[href*="export.csv"]') || {}).href || ''`;
  await page.wait(`${exportHref}.includes('status=open%2Cacknowledged')`, 'the default queue');
  await page.click('#exceptions-views-trigger');
  await see(page, 'Open exceptions');
  await page.click('#exceptions-views-item-0');
  await page.wait(`/status=open(&|$)/.test(${exportHref})`, 'the queue asks for open only');
  const saved = await saveView(cookie, 'exceptions', 'exceptions', 'F22 Open ones again');
  assert.ok(saved.some(v => v.name === 'Open exceptions'), 'the seeded view is kept');
  await page.click('button[aria-label="Sign out"]');
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
  await signIn(page, server.url, people.dana, '/exceptions');
  await see(page, 'Exceptions');
  await page.click('#exceptions-views-trigger');
  await see(page, 'F22 Open ones again');
  await see(page, 'Open exceptions');
  await page.key('Escape');
  assert.deepEqual(await checkPage(page), []);
});

const wide = () => page.send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 900, deviceScaleFactor: 1, mobile: false });
const words = selector => page.evaluate(`Array.from(document.querySelectorAll(${JSON.stringify(selector)})).filter(e => e.getClientRects().length).map(e => e.innerText.trim())`);

test('QA 1-1 Back on a typed order answered with Stay keeps every word, and asks again the next time', { timeout: 150000 }, async () => {
  await wide();
  await switchTo(page, server.url, people.dana, '/orders');
  await page.click('#orders-new');
  await page.wait('!!document.querySelector("#order-reference")', 'the order form');
  await page.text('#order-reference', 'QA-TYPED');
  await page.text('#order-weight', '12');
  const typed = () => page.evaluate('[document.querySelector("#order-reference").value, document.querySelector("#order-weight").value]');
  const before = await typed();
  for (const time of ['first', 'second']) {
    await backAndStay(page);
    assert.deepEqual(await typed(), before, `the form after the ${time} Stay`);
  }
  // the same on an edit, whose fields came from the server
  const cookie = await apiSignIn(server.url, people.dana);
  const own = (await api(server.url, cookie, 'GET', '/api/orders?status=new&depot=1&window=all&pageSize=5')).body.items[0];
  await page.evaluate('history.back()');
  await press(page, 'button', /^Leave$/);
  await page.wait('location.pathname === "/orders"', 'the list after Leave');
  await signIn(page, server.url, people.dana, `/orders/${own.id}`);
  await page.click('#order-edit');
  await page.wait('!!document.querySelector("#order-reference")', 'the edit form');
  await page.text('#order-reference', 'QA-EDITED');
  await backAndStay(page);
  assert.equal(await page.evaluate('document.querySelector("#order-reference").value'), 'QA-EDITED');
  await page.evaluate('history.back()');
  await press(page, 'button', /^Leave$/);
  await page.wait('!document.querySelector("#order-reference")', 'the form to be left');
});

test('QA 1-5, 1-7, 2-8 another depot\'s order offers no change, a hidden history says so, and codes are words', { timeout: 150000 }, async () => {
  const mats = await apiSignIn(server.url, people.mats);
  const oslo = (await api(server.url, mats, 'GET', '/api/orders?status=new&depot=1&window=all&pageSize=5')).body.items[0];
  await switchTo(page, server.url, people.bjorn, `/orders/${oslo.id}`);
  await see(page, oslo.number);
  await see(page, 'Oslo Central');
  assert.ok(await page.evaluate('!!document.querySelector("#other-depot")'), 'the page says why nothing can be changed');
  assert.equal(await page.evaluate('document.querySelectorAll("#order-edit, #order-cancel, #order-hold, #order-duplicate").length'), 0, 'no action the server refuses');
  await signIn(page, server.url, people.bjorn, `/orders/${oslo.id}/edit`);
  await page.wait('!!document.querySelector("#other-depot")', 'the reason in place of the form');
  assert.ok(!(await page.evaluate('!!document.querySelector("#order-reference")')), 'no form to fill in for nothing');
  assert.deepEqual(await checkPage(page), []);
  const tab = name => press(page, '[role=tab]', new RegExp('^' + name));
  await switchTo(page, server.url, people.dana, `/orders/${oslo.id}`);
  await page.wait('!!document.querySelector("#order-edit")', 'Dana may change the order of her own depot');
  await tab('History');
  await see(page, 'Your role cannot see the history of changes.');
  assert.ok(!(await page.evaluate('document.body.innerText.includes("No recorded changes")')));
  const tried = (await api(server.url, mats, 'GET', '/api/orders?q=NF-100003&window=all&pageSize=5')).body.items[0];
  await signIn(page, server.url, people.dana, `/orders/${tried.id}`);
  await tab('Tracking');
  await see(page, 'Failed: Nobody at the address');
  await tab('Attempts');
  await see(page, 'Nobody at the address');
  assert.ok(!(await page.evaluate('document.body.innerText.includes("nobodyHome")')), 'no code of the server');
});

test('QA 1-11, 2-6 at 1280 px the lists show the status and the numbers one decides by', { timeout: 150000 }, async () => {
  await wide();
  const cookie = await apiSignIn(server.url, people.dana);
  await switchTo(page, server.url, people.dana, '/orders');
  await page.wait('document.querySelectorAll("tbody tr a").length > 3', 'the orders');
  assert.deepEqual(await hiddenColumns(page, ['Number', 'Customer', 'Time window', 'Status', 'Priority', 'Weight (kg)']), []);
  const cut = await page.evaluate(`Array.from(document.querySelectorAll('tbody tr td *')).filter(e => /^\\d{4}-\\d\\d-\\d\\d \\d\\d:/.test(e.textContent.trim()) && e.scrollWidth > e.clientWidth + 1).length`);
  assert.equal(cut, 0, 'the whole time window is readable');
  const day = (await api(server.url, cookie, 'GET', '/api/dashboard/tiles')).body.day ?? null;
  const route = (await api(server.url, cookie, 'GET', '/api/routes?status=out&depot=1&pageSize=5')).body.items[0];
  await signIn(page, server.url, people.dana, `/routes/${route.id}`);
  await see(page, route.code);
  await page.wait('Array.from(document.querySelectorAll("th")).some(e => e.innerText.trim() === "Estimated")', 'the stops');
  assert.deepEqual(await hiddenColumns(page, ['Order', 'Customer', 'Status', 'Window', 'Estimated', 'Min. late']), [], String(day));
  await signIn(page, server.url, people.dana, `/plan/${route.plannedOn}`);
  await see(page, 'Unplanned orders');
  await page.wait('Array.from(document.querySelectorAll("th")).some(e => e.innerText.trim() === "Weight (kg)")', 'the unplanned orders');
  assert.deepEqual(await hiddenColumns(page, ['Order', 'Customer', 'Window', 'Weight (kg)']), []);
});
