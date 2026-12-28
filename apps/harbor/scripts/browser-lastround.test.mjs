import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, signOut, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// What the last round of the role test found on the pages (harbor-f1-1 … f1-12, harbor-f2-1 … f2-8, harbor-f3-1 … f3-7): a refusal is seen and has the
// focus, the focus stays with the work, nobody waits for a step no one was told of, and the words fit the reader.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const person = (name, role) => ({ email: name + '@harborsupply.example', password: 'harbor-' + role, name: name[0].toUpperCase() + name.slice(1) });
const ingrid = person('ingrid', 'warehouse-2'), jamie = person('jamie', 'quality-1'), priya = person('priya', 'finance-1'), alex = person('alex', 'planner-1');
const drew = person('drew', 'admin-1'), lin = person('lin', 'procurement-1'), taylor = person('taylor', 'manager-1'), ellis = person('ellis', 'auditor-1');
const QUIET = /status of (401|422)/;
const ok = r => { assert.equal(r.status, 200, JSON.stringify(r.body)); return r.body; };
const focusOn = (page, id) => page.wait('document.activeElement?.id === ' + JSON.stringify(id), 'the focus on ' + id);

const typed = (page, text) => page.send('Input.insertText', { text });

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

// harbor-f1-1 and harbor-f1-2.
test('Receiving: a refused receipt is brought into view with the focus, and a posted one gives the focus to the list, also when it holds one purchase', { timeout: 200000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, ingrid);
  const purchases = ok(await getApi(server.url, session, 'receiving')).items.filter(i => i.kind === 'purchases');
  assert.equal(purchases.length, 1, 'Ingrid expects one purchase');
  await page.setViewport(1280, 850);
  await harborSignIn(page, server.url, ingrid, '/#/harbor/receiving');
  await page.click('#receiving-item-' + purchases[0].id);
  const cell = column => '#receiving-purchase [role=gridcell][id$="_-_' + column + '"]';
  await page.wait('!!document.querySelector(' + JSON.stringify(cell('received')) + ')', 'the received cell');
  const seen = 'document.activeElement === document.querySelector("#receiving-notice") && (r => document.querySelector("#receiving-notice").contains(document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2)))(document.querySelector("#receiving-notice").getBoundingClientRect())';
  await page.click('#receiving-post');
  await page.wait(seen, 'an empty receipt is refused in view');
  assert.match(await page.evaluate('document.activeElement.innerText'), /Enter how many were received/);
  await page.text(cell('received'), '3');
  await page.key('Enter');
  await page.text(cell('damaged'), '1');
  await page.key('Enter');
  await page.click('#receiving-post');
  await page.wait(seen + ' && document.activeElement.innerText.includes("Damaged goods need evidence")', 'the refusal in view');
  assert.equal((await page.evaluate('document.activeElement.innerText')).match(/Damaged goods/g).length, 1, 'said once');
  const file = path.join(os.tmpdir(), 'harbor-damage-' + Date.now() + '.txt');
  fs.writeFileSync(file, 'a photo of the damaged box');
  try {
    await page.setFileInputFiles('#receiving-purchase input[type=file]', [file]);
    await see(page, path.basename(file));
    await page.wait('!document.querySelector("#receiving-post")?.disabled', 'the file is there');
    await page.click('#receiving-post');
    await see(page, 'Receipt posted');
  } finally {
    fs.rmSync(file, { force: true });
  }
  await focusOn(page, 'receiving-item-' + purchases[0].id);
  assert.equal(await page.evaluate('document.querySelector("#receiving-notice") === null'), true);
  await page.evaluate('location.hash = "#/harbor/movements"');
  await page.wait('[...document.querySelectorAll("main tbody tr")].some(r => /Ingrid/.test(r.innerText))', 'harbor-f1-9: who took it in');
  assert.deepEqual(problems(page, QUIET), []);
}));

// harbor-f1-3.
test('Finance has an inspected return in My work and credits it there', { timeout: 200000 }, () => withPage(async page => {
  const quality = await apiLogin(server.url, jamie);
  const goods = ok(await getApi(server.url, quality, 'returns/harbor-return-007'));
  const line = goods.view.lines[0];
  const lines = JSON.stringify([{ id: line.id, restock: line.quantity, scrap: 0, replace: 0, credit: line.quantity }]);
  ok(await command(server.url, quality, 'returns', 'harbor-return-007', 'set-dispositions', { lines, reason: 'Dry and whole' }));
  await harborSignIn(page, server.url, priya, '/#/harbor/work');
  await page.click('#work-queue-item-harbor-return-007');
  await page.wait('!!document.querySelector("#work-credit")', 'the way to credit it');
  await see(page, 'Return to credit');
  await page.click('#work-credit');
  await page.text('#field-reason', 'The goods are back.');
  await page.click('button', 'Review and submit');
  await page.wait('!document.querySelector("#work-queue-item-harbor-return-007")', 'it is out of the queue');
  assert.notEqual(ok(await getApi(server.url, quality, 'returns/harbor-return-007')).record.status, 'inspected');
  assert.deepEqual(problems(page, QUIET), []);
}));

// harbor-f1-4 and harbor-f1-5.
test('The first drawer opened with the mouse gives the focus back to its row, and an entry without a record offers none', { timeout: 200000 }, () => withPage(async page => {
  const buyer = await apiLogin(server.url, lin), manager = await apiLogin(server.url, taylor);
  // A small purchase for an order that is short: the amounts of the seeded ones depend on the day.
  let made;
  const due = new Date(Date.now() + 10 * 86400000).toISOString().slice(0, 10);
  for (const row of ok(await getApi(server.url, buyer, 'orders?status=confirmed&pageSize=100')).items) {
    const { status, body } = await command(server.url, buyer, 'orders', row.id, 'purchase', { supplier: 'harbor-supplier-north', quantity: '3', cost: '10000', due });
    if (status === 200) { made = body.record; break; }
  }
  assert.ok(made, 'an order that can be bought for');
  ok(await command(server.url, buyer, 'purchases', made, 'submit'));
  const purchase = ok(await getApi(server.url, manager, 'work')).items.find(i => i.why === 'approve' && i.kind === 'purchases' && i.id === made);
  assert.ok(purchase, 'a purchase the manager decides alone');
  ok(await command(server.url, manager, 'purchases', purchase.id, 'approve', { reason: 'Checked.' }));
  ok(await command(server.url, buyer, 'purchases', purchase.id, 'place'));
  const openAndClose = async row => {
    await page.click('#' + row + ' td');
    await page.wait('!!document.querySelector("[role=dialog]")', 'the drawer');
    await page.key('Escape');
    await page.wait('!document.querySelector("[role=dialog]")', 'the drawer is closed');
    await focusOn(page, row);
  };
  await harborSignIn(page, server.url, drew, '/#/harbor/outbox');
  await page.wait('!!document.querySelector("#outbox-row-0")', 'a message');
  await openAndClose('outbox-row-0');
  await page.evaluate('location.hash = "#/harbor/audit"');
  await page.wait('!!document.querySelector("#audit-row-0")', 'the log');
  await openAndClose('audit-row-0');
  // An entry about a purchase opens it; a change of person is about no record.
  await page.click('main tbody tr td', 'Place purchase');
  await page.wait('document.querySelector("#audit-open-record")?.getAttribute("href") === ' + JSON.stringify('#/harbor/purchases/' + purchase.id), 'the way to the purchase');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]")', 'the drawer is closed');
  await page.click('button[aria-label="Account menu"]');
  await page.click('[role=menuitem]', 'Switch demo user');
  await page.click('[role=menuitemcheckbox],[role=menuitemradio],[role=menuitem]', 'Ellis · Auditor');
  await page.wait('/Ellis/.test(document.querySelector("header, body").innerText)', 'Ellis');
  await page.evaluate('location.hash = "#/harbor/audit"');
  await page.wait('[...document.querySelectorAll("main tbody tr")].some(r => /Switch person/.test(r.innerText))', 'the change of person');
  await page.click('main tbody tr td', 'Switch person');
  await page.wait('!!document.querySelector("[role=dialog]")', 'the drawer');
  assert.equal(await page.evaluate('!!document.querySelector("#audit-open-record")'), false);
  assert.deepEqual(problems(page, QUIET), []);
}));

// harbor-f1-6, f1-7 and f1-8.
test('A customer reads its own words on a request, and staff read whose it is', { timeout: 200000 }, async () => {
  const riley = await apiLogin(server.url, users.riley);
  const due = new Date(Date.now() + 40 * 86400000).toISOString().slice(0, 10);
  const id = ok(await command(server.url, riley, 'requests', '', 'create', { customer: 'harbor-customer-beacon', title: 'Ten kits', product: 'harbor-product-dock', quantity: '10', due, notes: 'For the floor' })).record;
  await withPage(async page => {
    await harborSignIn(page, server.url, users.riley, '/#/harbor/requests/' + id);
    await see(page, 'We have not made you an offer yet.');
    await page.click('#action-edit');
    await page.wait('document.querySelector("#field-title")?.value === "Ten kits"', 'the title without the number');
    assert.doesNotMatch(await page.evaluate('document.querySelector("main").innerText'), /Prepare a draft|as the customer wrote it|uncertainties explicit/);
    await page.text('#field-title', 'Eleven kits');
    await page.click('button', 'Review and submit');
    await see(page, 'Your request is changed (REQ-');
    await page.evaluate('location.hash = "#/harbor/requests"');
    await page.wait('[...document.querySelectorAll("main tbody tr")].some(r => /^REQ-\\d+\\s+Eleven kits/.test(r.innerText))', 'number and title');
    assert.deepEqual(await page.evaluate('[...document.querySelectorAll("main thead th")].slice(0, 3).map(e => e.innerText.trim())'), ['Number', 'Request', 'Amount']);
    assert.deepEqual(problems(page, QUIET), []);
  });
  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, '/#/harbor/requests');
    await page.wait('[...document.querySelectorAll("main tbody tr")].some(r => /Eleven kits\\s+Beacon Offices/.test(r.innerText))', 'whose request it is');
    assert.deepEqual(problems(page, QUIET), []);
  });
});

// harbor-f1-11 and harbor-f1-12.
test('Freight that was not ordered is marked in the comparison, and an untouched workflow draft has no errors', { timeout: 200000 }, async () => {
  await withPage(async page => {
    await harborSignIn(page, server.url, priya, '/#/harbor/invoices/harbor-invoice-open-s001');
    await page.wait('!!document.querySelector("#match-compare")', 'the comparison');
    const text = await page.evaluate('document.querySelector("#match-compare").innerText');
    assert.match(text, /1 of 4 fields differs from the baseline/);
    assert.match(text, /Not on a receipt[\s\S]*Differs from baseline:\s*NOK\s2,950\.00/);
    assert.deepEqual(problems(page, QUIET), []);
  });
  await withPage(async page => {
    await harborSignIn(page, server.url, alex, '/#/harbor/workflow-definitions/harbor-W01');
    await page.click('#action-edit');
    await page.wait('!!document.querySelector("#process-builder")', 'the builder');
    assert.equal(await page.evaluate('document.querySelectorAll("#process-builder [role=status] li").length'), 0);
    assert.equal(await page.evaluate('!!document.querySelector("#process-unfinished")'), false);
    await page.click('#process-builder button', 'Branch');
    await page.wait('!!document.querySelector("#process-unfinished")', 'what stands in the way of publishing');
    assert.deepEqual(problems(page, QUIET), []);
  });
});

// harbor-f2-1 and harbor-f2-4. On Morgan's own pages: the refusal has the focus, and a customer without terms says so.
test('Lines the server refuses give the focus to the summary, and payment terms left empty are the standard ones', { timeout: 200000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, users.morgan);
  await page.setViewport(1280, 850);
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/quotations');
  await page.click('#quotation-new');
  await page.wait('!!document.querySelector("#field-customer")', 'the form');
  await page.click('#field-customer');
  await typed(page, 'Nordlys Kontor AS');
  await page.wait('[...document.querySelectorAll("[role=option]")].some(o => o.innerText.includes("Nordlys Kontor AS"))', 'the customer');
  await page.key('Enter');
  await page.click('button', 'Review and submit');
  await page.wait('!!document.querySelector("#quotation-lines-product")', 'the editor of the lines');
  await page.click('#quotation-lines-product');
  await typed(page, 'clamp lamp standard, gra');
  await page.wait('[...document.querySelectorAll("[role=option]")].some(o => o.innerText.includes("clamp lamp"))', 'the product that is discontinued');
  await page.key('Enter');
  const cell = 'main [role=gridcell][id$="quantity"]';
  await page.wait('!!document.querySelector(' + JSON.stringify(cell) + ')', 'the new line');
  await page.text(cell, '3');
  await page.key('Enter');
  await page.click('#lines-save-main');
  await focusOn(page, 'lines-problems--summary');

  const made = ok(await command(server.url, session, 'customers', '', 'create', { title: 'QA Rader AS', orgNumber: '974760673', paymentTerms: '' })).record;
  const terms = async wanted => { await page.wait('/Payment terms \\(days\\)\\s+' + wanted + '/.test(document.querySelector("main").innerText)', 'the terms ' + wanted); };
  await page.navigate(server.url + '/#/harbor/customers/' + made);
  if (await page.evaluate('!!document.querySelector("#leave-harbor-stay")')) await page.click('button', 'Leave');
  await terms('30 \\(standard\\)');
  assert.deepEqual(problems(page, QUIET), []);
}));

// harbor-f2-2, harbor-f2-5 and harbor-f2-6.
test('Save prices keeps the focus, a new price change starts without a day, and a product cannot be sold below cost', { timeout: 200000 }, () => withPage(async page => {
  const later = new Date(Date.now() + 40 * 86400000).toISOString().slice(0, 10);
  await harborSignIn(page, server.url, users.noor, '/#/harbor/price-lists/harbor-pricelist-standard');
  await page.click('#action-change-prices');
  await page.wait('!!document.querySelector("#field-validFrom")', 'the day');
  assert.equal(await page.evaluate('document.querySelector("#field-validFrom").value'), '');
  await page.text('#field-validFrom', later);
  await page.key('Tab');
  await page.click('button', 'Review and submit');
  const cell = '[role=gridcell][id$="_-_next"]';
  await page.wait('location.hash.startsWith("#/harbor/price-changes/") && !!document.querySelector(' + JSON.stringify(cell) + ')', 'the grid');
  for (const next of ['9999', '9500']) {
    await page.text(cell, next);
    await page.key('Enter');
    await page.click('#price-save');
    await page.wait('(b => b.getAttribute("aria-disabled") === "true" && b.getAttribute("aria-busy") !== "true")(document.querySelector("#price-save"))', 'saved');
    await new Promise(done => setTimeout(done, 1200));
    assert.equal(await page.evaluate('document.activeElement.id'), 'price-save', 'the focus after ' + next);
  }
  await signOut(page);

  await harborSignIn(page, server.url, lin, '/#/harbor/products/new');
  await page.wait('!!document.querySelector("#product-name")', 'the product form');
  await page.text('#product-name', 'QA lamp');
  await page.text('#product-sku', 'QA-LMP-1');
  await page.click('#product-category');
  await typed(page, 'uplight');
  await new Promise(done => setTimeout(done, 500));
  for (const key of ['ArrowDown', 'ArrowDown', 'Enter']) await page.key(key);
  await page.text('#product-price', '100');
  await page.text('#product-unit-cost', '250');
  await page.key('Tab');
  await page.click('#product-save');
  await focusOn(page, 'product--summary');
  await see(page, 'Below cost');
  assert.deepEqual(problems(page, QUIET), []);
}));

// harbor-f2-3 and harbor-f2-7.
test('The next person in the tab reads its own language, and the Norwegian pages have Norwegian words', { timeout: 200000 }, () => withPage(async page => {
  const lang = wanted => page.wait('document.documentElement.lang === ' + JSON.stringify(wanted), 'the language ' + wanted);
  await harborSignIn(page, server.url, taylor);
  await page.click('button', 'Norsk');
  await lang('nb');
  await page.click('button[aria-label="Kontomeny"]');
  await page.click('[role=menuitem]', 'Logg ut');
  await page.wait('!!document.querySelector("#sign-in")', 'the sign-in page');
  await harborSignIn(page, server.url, jamie, '/#/harbor/returns/harbor-return-007');
  await see(page, 'RMA-1007');
  await lang('en');
  await see(page, 'Returns');
  await page.click('button', 'Norsk');
  await lang('nb');
  await page.navigate(server.url + '/#/harbor/incidents');
  await page.click('#incident-new');
  await see(page, 'Lav, middels eller høy.');
  await page.navigate(server.url + '/#/harbor/documents/harbor-document-001');
  await page.wait('/Synlighet\\s+Intern\\b/.test(document.querySelector("main").innerText)', 'who may read the document');
  assert.deepEqual(problems(page, QUIET), []);
}));

// harbor-f2-8. The toast belongs to its page: one that was under the pointer when the page was left is not there on return.
test('A receipt toast that is left while the pointer is on it does not cover Post receipt later', { timeout: 200000 }, () => withPage(async page => {
  await page.setViewport(1280, 850);
  await harborSignIn(page, server.url, ingrid, '/#/harbor/home');
  await page.navigate(server.url + '/#/harbor/receiving');
  await page.wait('!!document.querySelector("[id^=receiving-item-]")', 'something to receive');
  await page.click('[id^=receiving-item-]');
  const cell = '#receiving-purchase [role=gridcell][id$="_-_received"]';
  await page.wait('!!document.querySelector(' + JSON.stringify(cell) + ')', 'the received cell');
  await page.text(cell, '1');
  await page.key('Enter');
  await page.click('#receiving-post');
  await page.wait('!!document.querySelector(".klar-toast")', 'the toast');
  await page.evaluate('history.back()');
  await page.wait('location.hash.startsWith("#/harbor/home") && !document.querySelector(".klar-toast")', 'another page');
  await page.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: 300, y: 400 });
  await page.evaluate('history.forward()');
  await page.wait('!!document.querySelector("#receiving-post")', 'the page again');
  assert.equal(await page.evaluate('document.querySelector(".klar-toast") === null'), true);
  assert.deepEqual(problems(page, QUIET), []);
}));

// Another case may have left a person with Norwegian.
const english = async page => {
  if (await page.evaluate('document.documentElement.lang') === 'nb') await page.click('button', 'English');
  await page.wait('document.documentElement.lang === "en"', 'English');
};

// harbor-f3-1. The number in the Batch column is the code on the shelf.
test('Picking counts a unit when the number of the batch is typed', { timeout: 200000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, ingrid);
  const planned = ok(await getApi(server.url, session, 'shipments?status=planned&pageSize=100')).items;
  let chosen;
  for (const { id } of planned) {
    if ((await command(server.url, session, 'shipments', id, 'start-pick')).status !== 200) continue; // nothing reserved, or another warehouse
    const line = ok(await getApi(server.url, session, 'shipments/' + id)).record.data.pickLines.find(l => l.toPick > 0 && !l.held);
    if (line) { chosen = { id, line }; break; }
  }
  assert.ok(chosen, 'a shipment with something to pick');
  await harborSignIn(page, server.url, ingrid, '/#/harbor/shipments/' + chosen.id);
  await page.wait('!!document.querySelector("#shipment-scan")', 'the picking');
  assert.match(chosen.line.batchNumber, /^LOT-\d+$/);
  await page.click('#shipment-scan');
  await typed(page, chosen.line.batchNumber);
  await page.key('Enter');
  await see(page, 'Counted 1 of ' + chosen.line.batchNumber);
  await focusOn(page, 'shipment-scan');
  assert.deepEqual(problems(page, QUIET), []);
}));

// harbor-f3-2 and harbor-f3-7. The button that was pressed keeps the focus, and one batch is one.
test('An action the server refuses without naming a field keeps the focus', { timeout: 200000 }, () => withPage(async page => {
  const refused = async text => {
    await page.click('button', 'Review and submit');
    await page.wait('!!document.querySelector("#command-form--status [role=alert]") && document.querySelector("#command-form--status").innerText.includes(' + JSON.stringify(text) + ')', text);
    await new Promise(done => setTimeout(done, 500));
    assert.deepEqual(await page.evaluate('[document.activeElement.tagName, document.activeElement.innerText.trim(), document.activeElement.type]'), ['BUTTON', 'Review and submit', 'submit'], text);
  };
  const seller = await apiLogin(server.url, users.morgan);
  const customer = ok(await getApi(server.url, seller, 'customers?q=Nordlys&pageSize=5')).items[0].id;
  const due = new Date(Date.now() + 40 * 86400000).toISOString().slice(0, 10);
  const order = ok(await command(server.url, seller, 'orders', '', 'create', { customer, due })).record;
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/orders/' + order);
  for (const [action, text] of [['copy', 'This order has no lines to copy.'], ['confirm', 'Add at least one line.']]) {
    await page.click('#action-' + action);
    await page.wait('!!document.querySelector("#command-form")', 'the form');
    await refused(text);
    await page.click('button', 'Cancel editing');
    await page.wait('!document.querySelector("#command-form")', 'the form closed');
  }
  await signOut(page);
  const quality = await apiLogin(server.url, jamie);
  // Which batches have goods in them depends on the day.
  const batch = ok(await getApi(server.url, quality, 'stock?status=available&pageSize=100')).items[0]?.id;
  assert.ok(batch, 'an available batch');
  ok(await command(server.url, quality, 'incidents', 'harbor-incident-demo', 'hold-batch', { batch, reason: 'Wet' }));
  await harborSignIn(page, server.url, jamie, '/#/harbor/incidents/harbor-incident-demo');
  await english(page);
  await page.click('#action-resolve');
  await page.text('#field-reason', 'Done');
  await refused('1 batch is still on hold for this incident. Release it first.');
  await page.evaluate(`location.hash = "#/harbor/stock/${batch}"`);
  await page.click('button', 'Leave'); // what was typed is not saved, so the page asks first
  // harbor-f3-4.
  await page.wait('/^Available\\s+0$/.test(document.querySelector("#batch-available")?.innerText.trim() ?? "")', 'nothing of a held batch is available');
  assert.deepEqual(problems(page, /status of (401|409|422)/), []);
}));

// harbor-f3-3.
test('A supplier delay for a day that is not later is refused at the day', { timeout: 200000 }, () => withPage(async page => {
  const buyer = await apiLogin(server.url, lin);
  const purchase = ok(await getApi(server.url, buyer, 'purchases?status=placed,acknowledged&pageSize=5')).items[0].id;
  const before = ok(await getApi(server.url, buyer, 'purchases/' + purchase)).record;
  await harborSignIn(page, server.url, lin, '/#/harbor/purchases/' + purchase);
  await page.click('#action-delay');
  await page.wait('document.querySelector("#field-due")?.value === ""', 'no day is filled in');
  await page.text('#field-due', new Date(Date.now() - 20 * 86400000).toISOString().slice(0, 10));
  await page.key('Tab');
  await page.text('#field-reason', 'Short of parts');
  await page.click('button', 'Review and submit');
  await focusOn(page, 'command-form--summary');
  await see(page, 'Give a day after the promised one');
  const after = ok(await getApi(server.url, buyer, 'purchases/' + purchase)).record;
  assert.deepEqual([after.status, after.revision], [before.status, before.revision]);
  assert.deepEqual(problems(page, QUIET), []);
}));

// harbor-f3-5, and the same fault in the other forms and messages.
test('A form with errors gives the focus to the first one, and a message that is closed gives it to the page', { timeout: 200000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, drew, '/#/harbor/policies');
  await page.click('#policy-new');
  await page.wait('!!document.querySelector("#policy-title")', 'the dialog');
  await page.click('#policy-save');
  await focusOn(page, 'policy-title');
  await typed(page, 'QA');
  await page.click('#policy-save');
  await focusOn(page, 'policy-role');
  await page.click('[role=dialog] button', 'Cancel');
  await page.wait('!document.querySelector("#policy-title")', 'the dialog closed');
  await page.evaluate('location.hash = "#/harbor/outbox"');
  await page.wait('!!document.querySelector("#limit-amount")', 'the limits');
  await page.text('#limit-amount', '20000');
  await page.key('Tab');
  // The error moves the button, so a press waits for it.
  await page.wait('(e => !!e && getComputedStyle(e).position !== "absolute")(document.querySelector("#limit-amount-error"))', 'the error under the amount');
  await page.click('#limits-save');
  await focusOn(page, 'limit-amount');
  await page.text('#limit-amount', '750');
  await page.key('Tab');
  await page.click('#limits-save');
  await see(page, 'saved');
  await signOut(page);
  const goods = ok(await getApi(server.url, await apiLogin(server.url, jamie), 'stock?status=available&pageSize=100')).items;
  assert.ok(goods.length > 0, 'an available batch');
  await harborSignIn(page, server.url, jamie, '/#/harbor/stock/' + goods[0].id);
  await english(page);
  await page.click('#action-hold');
  await page.text('#field-reason', 'Wet');
  await page.click('button', 'Review and submit');
  await see(page, 'Saved: ');
  await page.click('main button[aria-label="Close"]');
  await focusOn(page, 'harbor-content');
  assert.deepEqual(problems(page, QUIET), []);
}));

// harbor-f3-6 and harbor-f3-7.
test('Processes, preparations and one chosen suggestion read as Norwegian', { timeout: 200000 }, () => withPage(async page => {
  const norwegian = async () => { if (await page.evaluate('document.documentElement.lang') !== 'nb') await page.click('button', 'Norsk'); await page.wait('document.documentElement.lang === "nb"', 'Norwegian'); };
  await harborSignIn(page, server.url, taylor, '/#/harbor/workflow-definitions/harbor-W02');
  await norwegian();
  await see(page, 'Låste prosesstrinn');
  await see(page, 'En mal å begynne med');
  assert.doesNotMatch(await page.evaluate('document.querySelector("main").innerText'), /record-evidence|\b(input|review|output)\b/);
  await page.click('button[aria-label="Kontomeny"]');
  await page.click('[role=menuitem]', 'Logg ut');
  await page.wait('!!document.querySelector("#sign-in")', 'the sign-in page');
  await harborSignIn(page, server.url, lin, '/#/harbor/replenishment');
  await norwegian();
  await page.wait('!!document.querySelector("main tbody input[type=checkbox]")', 'the suggestions');
  await page.click('main tbody input[type=checkbox]');
  await page.click('#replenishment-create');
  await see(page, 'Det valgte forslaget blir et innkjøpsutkast.');
  assert.deepEqual(problems(page, QUIET), []);
}));
