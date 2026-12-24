import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, harborSignIn, see, problems, apiLogin, getApi, users } from './lib-harbor.mjs';

// The live company (H21). C16: with the simulation running, a dialog and the focus in it stay across
// two polls while the page behind it is read again. The bell shows the API's unread number and one
// fewer after a notification is opened. A change from another session appears by itself, and not while paused.
let quiet;
let busy;
before(async () => { quiet = await startHarbor(); busy = await startHarbor({ args: ['--simulate', '--simulate-interval', '500ms'] }); });
after(async () => { if (quiet) await quiet.close(); if (busy) await busy.close(); });

const sam = { email: 'sam@harborsupply.example', password: 'harbor-warehouse-1', name: 'Sam' };

async function withPage(run) {
  const page = await browser({ waitMs: 40000 });
  try { await run(page); } finally { await page.close(); }
}

const polls = page => page.evaluate('performance.getEntriesByType("resource").filter(e => e.name.includes("/changes?since=")).length');

test('C16 Live: a dialog stays open with its focus across two polls while the company moves', { timeout: 180000 }, () => withPage(async page => {
  await harborSignIn(page, busy.url, sam, '/#/harbor/orders');
  await page.wait('!!document.querySelector("table tbody input[type=checkbox]")', 'a row checkbox');
  await page.evaluate('document.querySelector("table tbody input[type=checkbox]").click()');
  await page.click('#orders-release');
  await page.wait('!!document.querySelector("#orders-release-dialog-confirm")', 'the dialog');
  await page.evaluate('document.querySelector("#orders-release-dialog-confirm").focus()');
  const start = await polls(page);
  const session = await apiLogin(busy.url, users.morgan);
  const before = (await getApi(busy.url, session, 'changes?since=0')).body.latest;
  await page.wait(`performance.getEntriesByType("resource").filter(e => e.name.includes("/changes?since=")).length >= ${start + 2}`, 'two polls');
  await new Promise(resolve => setTimeout(resolve, 800));
  const moved = (await getApi(busy.url, session, `changes?since=${before}`)).body;
  assert.ok(moved.kinds.length > 0, 'the simulation changed something meanwhile');
  assert.equal(await page.evaluate('document.activeElement?.id'), 'orders-release-dialog-confirm', 'the focus stayed');
  assert.ok(await page.evaluate('!!document.querySelector("#orders-release-dialog-confirm")'), 'the dialog stayed');
  assert.deepEqual(problems(page, /401/), []);
}));

test('C16 Bell: the unread number is the API\'s; opening a notification goes to its record and leaves one fewer', { timeout: 180000 }, () => withPage(async page => {
  const session = await apiLogin(quiet.url, users.morgan);
  const before = (await getApi(quiet.url, session, 'my-notifications')).body;
  assert.ok(before.unread > 0, 'the seed has an unread notification for Morgan');
  await harborSignIn(page, quiet.url, users.morgan, '/#/harbor/requests');
  await page.wait(`document.querySelector("#notifications-unread")?.innerText.includes("${before.unread}") || [...document.querySelectorAll("header *, .klar-indicator *")].some(e => e.textContent.includes("${before.unread} unread"))`, 'the unread number');
  await page.click('button[aria-label^="Notifications"], #notifications-trigger');
  await page.wait('!!document.querySelector("#notification-list")', 'the inbox');
  await see(page, before.items[0].title);
  await page.evaluate(`[...document.querySelectorAll('#notification-list button')].find(b => b.innerText.includes(${JSON.stringify(before.items[0].title)})).click()`);
  await page.wait(`location.hash.includes(${JSON.stringify(before.items[0].target)})`, 'the record');
  let left = before.unread;
  for (let i = 0; i < 50 && left === before.unread; i += 1) {
    await new Promise(resolve => setTimeout(resolve, 100));
    left = (await getApi(quiet.url, session, 'my-notifications')).body.unread;
  }
  assert.equal(left, before.unread - 1, 'one fewer');
  assert.deepEqual(problems(page, /401/), []);
}));

test('C16 A change made in another session appears by itself; paused, it waits until Resume', { timeout: 180000 }, () => withPage(async page => {
  const other = await apiLogin(quiet.url, users.morgan);
  const add = async title => {
    const customer = (await getApi(quiet.url, other, 'lookup/customers?q=')).body.items[0].id;
    const product = (await getApi(quiet.url, other, 'lookup/products?q=')).body.items[0].id;
    const id = `live-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
    const response = await fetch(`${quiet.url}/api/v1/scope/${other.org}/${other.actor}/requests`, {
      method: 'POST',
      headers: { cookie: other.cookie, 'Content-Type': 'application/json', 'X-Harbor-Request': '1', 'Idempotency-Key': id },
      body: JSON.stringify({ id, action: 'create', revision: 0, fields: { title, customer, product, quantity: '5', due: '2027-06-01', notes: 'Live test' } }),
    });
    assert.ok(response.ok, await response.text());
  };
  await harborSignIn(page, quiet.url, users.morgan, '/#/harbor/requests');
  await page.wait('document.querySelectorAll("table tbody tr").length > 0', 'rows');
  await add('AAA live one');
  await see(page, 'AAA live one');
  await page.click('#live-toggle');
  await see(page, 'Paused');
  await add('AAA live two');
  await new Promise(resolve => setTimeout(resolve, 12000));
  assert.ok(!(await page.evaluate('document.body.innerText.includes("AAA live two")')), 'nothing moves while paused');
  await page.click('#live-toggle');
  await see(page, 'AAA live two');
  assert.deepEqual(problems(page, /401/), []);
}));
