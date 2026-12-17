import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, harborSignIn, see, apiLogin, getApi } from './lib-harbor.mjs';

// The delivery board and the print document (H19, J7 first half): Sam opens the board for a day
// that has a planned delivery, sees its card in the Planned column and its pick lines in bin
// order below; the delivery note opens without the shell and names batch numbers.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const sam = { email: 'sam@harborsupply.example', password: 'harbor-warehouse-1', name: 'Sam' };

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

test('J7 Delivery board: a planned delivery is on its day, its pick lines are listed, the delivery note prints batch numbers', { timeout: 180000 }, () => withPage(async page => {
  const session = await apiLogin(server.url, sam);
  let day = '';
  let card = null;
  for (let i = 0; i < 10 && !card; i += 1) {
    const d = new Date(Date.now() + i * 86400000).toISOString().slice(0, 10);
    const board = (await getApi(server.url, session, `shipments/board?date=${d}`)).body;
    card = board.groups.find(g => g.status === 'planned') || null;
    day = d;
  }
  assert.ok(card, 'a planned delivery exists in the next ten days');
  const picks = (await getApi(server.url, session, `shipments/pick?date=${day}`)).body;
  assert.ok(picks.total > 0, 'the pick list has lines');

  await harborSignIn(page, server.url, sam, '/#/harbor/shipments/board');
  await page.wait('!!document.querySelector("#delivery-day")', 'the day field');
  await page.text('#delivery-day', day);
  await page.key('Enter');
  await see(page, card.delivery);
  await see(page, 'Pick list');

  const note = await getApi(server.url, session, `deliveries/${card.delivery}`);
  assert.equal(note.status, 200, JSON.stringify(note.body));
  await page.navigate(`${server.url}/#/harbor/print/delivery-note/${card.delivery}`);
  await page.wait('!!document.querySelector("#print-document")', 'the delivery note');
  const text = await page.evaluate('document.body.innerText');
  assert.match(text, /Delivery note|Følgeseddel/);
  assert.match(text, /Batch numbers|Partinumre/);
  assert.ok(!(await page.evaluate('!!document.querySelector("nav, [role=navigation]")')), 'no navigation on the document');
}));
