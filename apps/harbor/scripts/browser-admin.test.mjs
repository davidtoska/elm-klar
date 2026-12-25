import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, harborSignIn, see, gone, problems, apiLogin, getApi, command, users } from './lib-harbor.mjs';

// People and roles, and the audit log (H25). J12: Ellis finds the history of an order by its
// number and reads what changed; Morgan has no access to the same address.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

async function withPage(run) {
  const page = await browser({ waitMs: 40000 });
  try { await run(page); } finally { await page.close(); }
}

const rows = 'main [role="tabpanel"] tbody tr, main table tbody tr';
const settled = page => page.wait(`document.querySelectorAll(${JSON.stringify(rows)}).length > 0 && !document.querySelector("main table [aria-busy=true], main table[aria-busy=true]")`, 'the rows');
const choose = async (page, id, text) => {
  await page.click(`#${id}`);
  await page.click('[role="option"]', text);
};
// The menu of a person's row, by its label.
const rowMenu = async (page, name, item) => {
  await page.wait(`[...document.querySelectorAll("main table tbody tr")].some(r => r.cells[0]?.innerText.trim() === ${JSON.stringify(name)})`, `the row of ${name}`);
  await page.evaluate(`[...document.querySelectorAll("main table tbody tr")].find(r => r.cells[0].innerText.trim() === ${JSON.stringify(name)}).querySelector("button").id = "row-menu-under-test"`);
  await page.click('#row-menu-under-test');
  await page.click('[role="menuitem"]', item);
};

test('J12 Audit log: Ellis finds an order by its number and reads the change; Morgan has no access', { timeout: 180000 }, async () => {
  const session = await apiLogin(server.url, users.ellis);
  const entry = (await getApi(server.url, session, 'audit?kind=orders&action=confirm')).body.items[0];
  await withPage(async page => {
    await harborSignIn(page, server.url, users.ellis, '/#/harbor/audit');
    await settled(page);
    await page.text('#audit-search', entry.number);
    await page.wait(`location.hash.includes("search=${entry.number}")`, 'the search in the address');
    await page.wait(`[...document.querySelectorAll("main table tbody tr")].every(r => r.innerText.includes("${entry.number}"))`, 'only the order');
    await page.evaluate('[...document.querySelectorAll("main table tbody tr")].find(r => r.innerText.includes("Confirm")).cells[1].click()');
    await page.wait('document.querySelector("[role=dialog]")?.innerText.includes("draft") && document.querySelector("[role=dialog]").innerText.includes("confirmed")', 'the values before and after');
    const link = await page.evaluate('document.querySelector("#audit-open-record").getAttribute("href")');
    assert.equal(link, `#/harbor/orders/${entry.record}`);
    await page.click('#audit-open-record');
    await page.wait('location.hash.startsWith("#/harbor/orders/")', 'the order');
    await see(page, entry.number);
    // The filters are in the address, and the export asks for the same rows.
    await page.evaluate('location.hash = "#/harbor/audit?actor=noor&origin=human"');
    await settled(page);
    await page.wait('document.querySelector("#audit-actor")?.innerText.includes("Noor") || document.querySelector("#audit-actor")?.value === "Noor"', 'the person of the address');
    const href = await page.evaluate('document.querySelector("#audit-export").getAttribute("href")');
    assert.ok(href.includes('audit/export.csv?') && href.includes('actor=noor') && href.includes('origin=human'), href);
    const csv = await page.evaluate(`fetch(${JSON.stringify(href)}).then(r => r.text())`);
    assert.equal(csv.trim().split('\n').length - 1, (await getApi(server.url, session, 'audit?actor=noor&origin=human')).body.total);
    assert.deepEqual(problems(page, /401/), []);
  });
  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, '/#/harbor/audit');
    await see(page, 'See the audit log');
    assert.equal(await page.evaluate('[...document.querySelectorAll("nav a")].some(a => a.innerText.trim() === "Audit log")'), false);
  });
});

test('People: Drew adds a warehouse worker, chooses the warehouses, changes the role and the limit', { timeout: 180000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.drew, '/#/harbor/memberships');
  await settled(page);
  await page.click('#person-add');
  await page.wait('!!document.querySelector("#person-save")', 'the dialog');
  await page.click('#person-save');
  await page.wait('document.querySelectorAll("[role=dialog] [aria-invalid=true]").length >= 4', 'the required fields');
  await page.text('#person-name', 'Kari Vik');
  await page.text('#person-email', 'morgan@harborsupply.example');
  await page.text('#person-first-password', 'kari-first-password');
  await choose(page, 'person-role', 'Warehouse');
  await page.click('#person-save');
  await see(page, 'already has this address');
  await page.text('#person-email', 'kari@harborsupply.example');
  await page.click('#person-save');
  await page.wait('!document.querySelector("#person-save")', 'the dialog closed');
  await see(page, 'Warehouse (All warehouses)');

  await rowMenu(page, 'Kari Vik', 'Choose warehouses');
  await page.wait('document.querySelector("[role=dialog]")?.innerText.includes("Drammen")', 'the warehouses');
  await page.evaluate('[...document.querySelectorAll("[role=dialog] [role=option], [role=dialog] li")].find(o => o.innerText.trim() === "Drammen").dispatchEvent(new MouseEvent("dblclick", { bubbles: true }))');
  await page.text('#person-reason', 'Works in Drammen');
  await page.click('#person-save');
  await see(page, 'Warehouse (Drammen)');

  await rowMenu(page, 'Kari Vik', 'Change role');
  await page.wait('!!document.querySelector("#person-role")', 'the role');
  await choose(page, 'person-role', 'Finance');
  await page.text('#person-reason', 'Moved to finance');
  await page.click('#person-save');
  await see(page, 'May not approve');
  await rowMenu(page, 'Kari Vik', 'Change approval limit');
  await page.wait('!!document.querySelector("#person-largest-total-to-approve")', 'the limit');
  await page.text('#person-largest-total-to-approve', '25000');
  await page.text('#person-reason', 'Trained');
  await page.click('#person-save');
  await gone(page, 'May not approve');
  const session = await apiLogin(server.url, users.drew);
  const kari = (await getApi(server.url, session, 'memberships?q=kari')).body.items[0];
  assert.equal(kari.limit, 2500000);
  assert.equal(kari.role, 'finance');
  assert.deepEqual(problems(page, /401|422/), []);
}));

test('Deactivating ends an open session at once, and the matrix shows the twelve roles', { timeout: 180000 }, () => withPage(async page => {
  const alex = await apiLogin(server.url, users.alex);
  assert.equal((await getApi(server.url, alex, 'work-items')).status, 200);
  await harborSignIn(page, server.url, users.drew, '/#/harbor/memberships');
  await settled(page);
  // Nobody changes their own access.
  await page.evaluate('[...document.querySelectorAll("main table tbody tr")].find(r => r.cells[0].innerText.trim() === "Drew").querySelector("button").click()');
  await see(page, 'another administrator must change your access');
  await page.key('Escape');
  await rowMenu(page, 'Alex', 'Deactivate');
  await see(page, 'Deactivate Alex?');
  await page.text('#person-reason', 'Left the company');
  await page.click('[role="alertdialog"] button', 'Deactivate');
  await page.wait('!document.querySelector("[role=alertdialog]")', 'the dialog closed');
  await page.wait('[...document.querySelectorAll("main table tbody tr")].find(r => r.cells[0].innerText.trim() === "Alex").innerText.includes("Deactivated")', 'the state');
  assert.equal((await getApi(server.url, alex, 'work-items')).status, 401);
  await rowMenu(page, 'Alex', 'Reactivate');
  await page.text('#person-reason', 'Came back');
  await page.click('[role="alertdialog"] button', 'Reactivate');
  await page.wait('[...document.querySelectorAll("main table tbody tr")].find(r => r.cells[0].innerText.trim() === "Alex").innerText.includes("Active")', 'active again');
  assert.equal((await getApi(server.url, alex, 'work-items')).status, 401, 'the old session does not come back');

  await page.click('[role="tab"]', 'Roles and permissions');
  await page.wait('!!document.querySelector("#role-matrix [role=columnheader], #role-matrix th")', 'the matrix');
  const heads = await page.evaluate('[...document.querySelectorAll("#role-matrix [role=columnheader], #role-matrix thead th")].map(h => h.innerText.trim()).filter(Boolean)');
  for (const role of ['Sales', 'Commercial manager', 'Auditor', 'Administrator', 'Customer contact', 'Supplier contact']) assert.ok(heads.some(h => h.startsWith(role)), `${role} in ${heads}`);
  assert.equal(heads.length, 13, heads.join('|'));
  assert.ok(!heads.some(h => /system/i.test(h)));
  assert.deepEqual(problems(page, /401/), []);
}));

test('C8 The external and the reading roles: Riley and Ellis see no administration and are refused', { timeout: 180000 }, async () => {
  for (const who of ['riley', 'ellis']) {
    const session = await apiLogin(server.url, users[who]);
    for (const path of ['memberships', 'permissions', 'people/options']) assert.equal((await getApi(server.url, session, path)).status, 403, `${who} ${path}`);
    assert.equal((await getApi(server.url, session, 'audit')).status, who === 'ellis' ? 200 : 403);
    const write = await command(server.url, session, 'memberships', '', 'create', { name: 'X', email: 'x@y.example', password: 'long enough password', role: 'sales' });
    assert.equal(write.status, 403);
    await withPage(async page => {
      await harborSignIn(page, server.url, users[who], '/#/harbor/memberships');
      await page.wait('document.querySelector("h1")?.textContent === "No access"', 'no access');
      assert.equal(await page.evaluate('[...document.querySelectorAll("nav a")].some(a => a.getAttribute("href").endsWith("/memberships"))'), false);
      assert.equal(await page.evaluate('[...document.querySelectorAll("nav a")].some(a => a.getAttribute("href").endsWith("/audit"))'), who === 'ellis');
    });
  }
});
