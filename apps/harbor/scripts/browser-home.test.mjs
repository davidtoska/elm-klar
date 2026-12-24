import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, harborSignIn, see, problems, users } from './lib-harbor.mjs';

// The dashboard (H22). J10: every role's row of tiles, a tile opens the list it counts, a bar opens
// its orders, and one tile that fails leaves the others and comes back with its own "Try again".
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const person = (name, password) => ({ email: `${name}@harborsupply.example`, password, name: name[0].toUpperCase() + name.slice(1) });
const priya = person('priya', 'harbor-finance-1');
const sam = person('sam', 'harbor-warehouse-1');

async function withPage(run) {
  const page = await browser({ waitMs: 40000 });
  try { await run(page); } finally { await page.close(); }
}

const settled = page => page.wait('document.querySelectorAll("[id^=tile-]").length === 4 && document.querySelectorAll("a[id^=tile-], [id^=tile-] a").length >= 4 && !document.querySelector("main [aria-busy=true]")', 'four tiles with their numbers');
const number = (page, id) => page.evaluate(`document.querySelector("#tile-${id}").innerText.match(/\\n\\s*([\\d.,]+)/)?.[1]`);
const total = page => page.evaluate('document.querySelector("main").innerText.match(/of (\\d+)/)?.[1]');

test('J10 Home: three roles see four tiles each, and a tile opens the list with its number', { timeout: 180000 }, async () => {
  for (const [user, tile, count, hash] of [[users.morgan, 'orders-at-risk', true, 'quick=at-risk'], [priya, 'invoices-to-match', true, 'direction=supplier'], [sam, 'picks-today', false, 'quick=pick-today']]) {
    await withPage(async page => {
      await harborSignIn(page, server.url, user);
      await settled(page);
      const shown = await number(page, tile);
      await page.click(`#tile-${tile}`);
      await page.wait(`location.hash.includes(${JSON.stringify(hash)})`, 'the list of the tile');
      if (count && Number(shown) > 0) {
        await page.wait(`document.querySelector("main").innerText.includes("of ${shown}")`, `the list has ${shown} rows`);
        assert.equal(await total(page), shown);
      }
      assert.deepEqual(problems(page, /401/), []);
    });
  }
});

test('J10 Home: a tile that fails says so alone and comes back with Try again', { timeout: 120000 }, () => withPage(async page => {
  await page.send('Network.enable');
  await page.send('Network.setBlockedURLs', { urls: ['*/dashboard/orders-at-risk*'] });
  await harborSignIn(page, server.url, users.morgan);
  await page.wait('document.querySelector("#tile-orders-at-risk")?.innerText.includes("Try again")', 'the failed tile');
  await page.wait('document.querySelector("#tile-open-orders").innerText.includes("kr")', 'the other tile has its number');
  assert.equal(await page.evaluate('[...document.querySelectorAll("[id^=tile-]")].filter(e => e.innerText.includes("Try again")).length'), 1);
  await page.send('Network.setBlockedURLs', { urls: [] });
  await page.click('#tile-orders-at-risk button, #tile-orders-at-risk a', 'Try again');
  await page.wait('/\\n\\s*\\d+/.test(document.querySelector("#tile-orders-at-risk").innerText) && !document.querySelector("#tile-orders-at-risk").innerText.includes("Try again")', 'the number is back');
  assert.deepEqual(problems(page, /401|BLOCKED|Failed to load/i), []);
}));

test('J10 Home: a bar of the late orders opens exactly those orders; Show all clears the filter', { timeout: 120000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan);
  await settled(page);
  await page.click('#chart-late-reasons button');
  await page.wait('location.hash.includes("reason=")', 'the orders of one reason');
  await see(page, 'late or incomplete: ');
  const narrowed = Number(await page.wait('document.querySelector("main").innerText.match(/of (\\d+)/)?.[1]', 'the total') ?? await total(page));
  await page.click('#narrowed-clear');
  await page.wait(`!location.hash.includes("reason=") && Number(document.querySelector("main").innerText.match(/of (\\d+)/)?.[1]) > ${narrowed}`, 'every order');
  assert.deepEqual(problems(page, /401/), []);
}));
