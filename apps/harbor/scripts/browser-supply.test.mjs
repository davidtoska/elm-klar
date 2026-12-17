import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, harborSignIn, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// Supply (H17), J4 Replenishment: Lin selects suggestions, creates the purchases; the footer sum
// of the selection is the API's total of the purchases; Taylor (and Priya over NOK 250 000)
// approve, Lin places. And the empty state of a filter that matches nothing.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const people = {
  lin: { email: 'lin@harborsupply.example', password: 'harbor-procurement-1', name: 'Lin' },
  taylor: { email: 'taylor@harborsupply.example', password: 'harbor-manager-1', name: 'Taylor' },
  priya: { email: 'priya@harborsupply.example', password: 'harbor-finance-1', name: 'Priya' },
};

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

const digits = text => Number(text.replace(/[^0-9-]/g, ''));

test('J4 Replenishment: three suggestions of two suppliers become draft purchases; the footer sum equals their totals; approved and placed', { timeout: 240000 }, () => withPage(async page => {
  const lin = await apiLogin(server.url, people.lin);
  const all = (await getApi(server.url, lin, 'replenishment')).body.items;
  assert.ok(all.length >= 3, `the seed has suggestions: ${all.length}`);
  // Three NOK rows of two suppliers (the footer is in NOK).
  const nok = all.filter(s => s.currency === 'NOK' && all.filter(x => x.title === s.title).length === 1);
  const key = s => s.supplier + '|' + s.warehouse;
  const pair = nok.find(s => nok.some(x => x.id !== s.id && key(x) === key(s)));
  assert.ok(pair, 'two NOK rows of one supplier and warehouse');
  const first = pair;
  const same = nok.find(s => s.id !== first.id && key(s) === key(first));
  const other = nok.find(s => s.supplier !== first.supplier);
  assert.ok(other, 'a second supplier');
  const chosen = [first, same, other];
  const draftsBefore = (await getApi(server.url, lin, 'purchases?pageSize=1&status=draft')).body.total;

  await harborSignIn(page, server.url, people.lin, '/#/harbor/replenishment');
  await page.wait('!!document.querySelector("#replenishment-rows, table, [role=grid]")', 'the table');
  await page.wait('!!document.querySelector("#replenishment-pagination-size") && !!document.querySelector("#replenishment-select-page")', 'the table with its rows');
  // One page of 100 rows holds every suggestion.
  await page.evaluate("(() => { const s = document.querySelector('#replenishment-pagination-size'); s.value = '100'; s.dispatchEvent(new Event('change', { bubbles: true })); })()");
  await page.wait(`document.body.innerText.includes('of ${all.length}')`, 'all rows on one page');
  for (const s of chosen) {
    await page.wait(`!!Array.from(document.querySelectorAll('input[type=checkbox]')).find(c => (c.getAttribute('aria-label') || '') === ${JSON.stringify('Select ' + s.title)})`, `checkbox of ${s.title}`);
    await page.evaluate(`Array.from(document.querySelectorAll('input[type=checkbox]')).find(c => (c.getAttribute('aria-label') || '') === ${JSON.stringify('Select ' + s.title)}).click()`);
  }
  await page.wait('!document.querySelector("#replenishment-create")?.disabled', 'Create purchases enabled');
  await page.click('#replenishment-create');
  await page.wait('!!document.querySelector("[role=alertdialog]")', 'the confirm dialog');
  const dialog = await page.evaluate('document.querySelector("[role=alertdialog]").innerText');
  assert.ok(dialog.includes('Create 2 purchases?'), dialog);
  // The totals the dialog announces, in minor units, add up to what the API will hold.
  const announced = [...dialog.matchAll(/NOK\s([\d,]+\.\d\d)/g)].reduce((sum, m) => sum + digits(m[1]), 0);
  await page.click('[role=alertdialog] button', 'Create');
  await page.wait('!!document.querySelector("#replenishment-created")', 'the created notice');
  assert.match(await page.evaluate('document.querySelector("#replenishment-created").innerText'), /Created 2 draft purchases/);

  const drafts = (await getApi(server.url, lin, 'purchases?pageSize=50&status=draft&sort=updated&dir=desc')).body;
  assert.equal(drafts.total, draftsBefore + 2);
  const mine = drafts.items.slice(0, 2);
  let total = 0, lines = 0;
  for (const p of mine) {
    const d = (await getApi(server.url, lin, `purchases/${p.id}`)).body;
    total += d.view.total;
    lines += d.view.lines.length;
  }
  assert.equal(lines, 3, 'three lines in two purchases');
  assert.equal(total, announced, 'the dialog announced the totals the purchases got');
  assert.equal(total, chosen.reduce((sum, s) => sum + s.amountNok, 0), 'the totals are the selected suggestions summed');

  // A purchase page: the lines, the footer sum, the approval panel; Lin submits, Taylor approves, Lin places.
  const purchase = mine.find(p => true);
  await page.navigate(`${server.url}/#/harbor/purchases/${purchase.id}`);
  await page.wait('!!document.querySelector("#purchase-lines")', 'the lines card');
  await page.wait('!!document.querySelector("#purchase-approval")', 'the approval card');
  await see(page, 'Purchase lines');
  for (const p of mine) {
    assert.equal((await command(server.url, lin, 'purchases', p.id, 'submit')).status, 200);
    const taylor = await apiLogin(server.url, people.taylor);
    assert.equal((await command(server.url, taylor, 'purchases', p.id, 'approve', { reason: 'Reviewed lines and price.' })).status, 200);
    let state = (await getApi(server.url, lin, `purchases/${p.id}`)).body;
    if (state.record.status !== 'approved') {
      const priya = await apiLogin(server.url, people.priya);
      assert.equal((await command(server.url, priya, 'purchases', p.id, 'approve', { reason: 'Over the limit, reviewed.' })).status, 200);
      state = (await getApi(server.url, lin, `purchases/${p.id}`)).body;
    }
    assert.equal(state.record.status, 'approved');
    assert.equal((await command(server.url, lin, 'purchases', p.id, 'place')).status, 200);
  }
  await page.navigate(`${server.url}/#/harbor/purchases/${purchase.id}`);
  await see(page, 'placed');
  assert.deepEqual(problems(page, /status of 401/), []);
}));

test('A suggestion list with nothing below its point shows the empty state', { timeout: 120000 }, () => withPage(async page => {
  const lin = await apiLogin(server.url, people.lin);
  const none = (await getApi(server.url, lin, 'replenishment?product=harbor-product-none')).body;
  assert.equal(none.total, 0);
  await harborSignIn(page, server.url, people.lin, '/#/harbor/replenishment?product=harbor-product-none');
  await see(page, 'Nothing is below its reorder point');
  assert.deepEqual(problems(page, /status of 401/), []);
}));
