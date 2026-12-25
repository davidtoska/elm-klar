import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// What the last round of the role test found on the pages (harbor-f1-1 … f1-12): a refusal is seen and has the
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
  const purchase = ok(await getApi(server.url, manager, 'work')).items.find(i => i.why === 'approve' && i.kind === 'purchases' && i.currency === 'NOK' && i.amount < 5000000);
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
