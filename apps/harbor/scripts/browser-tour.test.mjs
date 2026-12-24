import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, see, problems, apiLogin, getApi } from './lib-harbor.mjs';

// J0, the guided tour of the README on the small seed, in one browser: the people are changed with
// "Switch demo user" and every step is pressed on the page. The API is only read, to check what
// the page says. The other files hold the details of each step.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const HERE = '#/harbor/';
const go = (page, address) => page.evaluate(`location.hash = ${JSON.stringify(HERE + address)}`);
const at = (page, start) => page.wait(`location.hash.startsWith(${JSON.stringify(HERE + start)})`, `the address ${start}`);
const has = (page, selector) => page.wait(`!!document.querySelector(${JSON.stringify(selector)})`, selector);

// Presses the element whose text has these words (page.click wants the whole text).
async function pick(page, selector, words) {
  const text = `[...document.querySelectorAll(${JSON.stringify(selector)})].map(e => e.textContent.trim()).find(t => t.includes(${JSON.stringify(words)}))`;
  await page.wait(`!!(${text})`, `${selector} with ${words}`);
  await page.click(selector, await page.evaluate(text));
}

async function switchTo(page, name) {
  await page.click('button[aria-label="Account menu"]');
  await page.click('[role="menuitem"]', 'Switch demo user');
  await pick(page, '[role="menuitemcheckbox"]', name);
  await page.wait(`/ · ${name} · [^\\n]*Synthetic data/.test(document.body.innerText)`, `${name} is signed in`);
}

// With HARBOR_SHOTS=<directory>: pictures at 1280 and 390 px.
async function shoot(page, name) {
  if (!process.env.HARBOR_SHOTS) return;
  for (const width of [390, 1280]) {
    await page.setViewport(width, 900);
    await page.evaluate('document.querySelector("#portal-events").scrollIntoView()');
    const { data } = await page.send('Page.captureScreenshot', { format: 'png' });
    fs.writeFileSync(path.join(process.env.HARBOR_SHOTS, `${name}-${width}.png`), Buffer.from(data, 'base64'));
  }
}

async function act(page, action, fields = {}) {
  await has(page, `#action-${action}`);
  await page.click(`#action-${action}`);
  await has(page, '#command-form');
  for (const [id, value] of Object.entries(fields)) await page.text(`#field-${id}`, value);
  await page.click('button', 'Review and submit');
  await page.wait('!document.querySelector("#command-form")', `${action} is sent`);
}

async function choose(page, field, text) {
  await page.click(`#field-${field}`);
  await pick(page, '[role="option"]', text);
}

test('J0 The guided tour: from the request of Beacon Offices to the goods, the match and the audit log, then from the start again', { timeout: 420000 }, async () => {
  const page = await browser({ waitMs: 20000 });
  try {
    const morgan = await apiLogin(server.url, users.morgan);

    // 1 Morgan's home, 2 the palette finds Beacon Offices.
    await harborSignIn(page, server.url, users.morgan);
    await see(page, 'Orders at risk');
    await page.key('k', 2);
    await has(page, '[role="dialog"] input');
    await page.text('[role="dialog"] input', 'beacon');
    await page.wait(`document.querySelector('[role="dialog"] [role="option"]')?.innerText.includes('Beacon Offices')`, 'the customer is the first hit');
    await page.key('Enter');
    await at(page, 'customers/harbor-customer-beacon');

    // The twelfth site has no contact yet; without one the quotation is refused.
    await has(page, '#action-edit-site');
    await page.click('#action-edit-site');
    await has(page, '#command-form');
    await choose(page, 'site', 'Location 12');
    await page.text('#field-contact', 'Ada, facilities');
    await page.text('#field-access', 'Weekdays 09:00-16:00');
    await page.click('button', 'Review and submit');
    await page.wait('!document.querySelector("#command-form")', 'the contact is saved');

    await go(page, 'requests/harbor-request-beacon');
    await act(page, 'quote', { discount: '5' });
    await page.wait('document.querySelector("#lines-net")?.innerText.includes("228,000.00")', 'net 228 000,00');
    const totals = await page.evaluate('document.querySelector("main").innerText');
    assert.match(totals, /57,000\.00/, 'the VAT');
    assert.match(totals, /285,000\.00/, 'to pay');
    const quotation = await page.evaluate('location.hash.split("/").pop().split("?")[0]');

    // 3 Review by Noor, sent by Morgan, accepted by Riley.
    await act(page, 'submit');
    await switchTo(page, 'Noor');
    await act(page, 'approve', { reason: 'Reviewed all twelve sites and the price.' });
    await switchTo(page, 'Morgan');
    await act(page, 'send');
    await switchTo(page, 'Riley');
    await go(page, 'portal');
    await page.click('a[href*="portal/offers/"]');
    await has(page, '#portal-lines');
    assert.match(await page.evaluate('document.querySelector("main").innerText'), /285,000\.00/, 'the customer reads the amount with VAT');
    await page.click('#portal-accept');
    await has(page, '#command-form');
    await page.text('#field-reason', 'Accepted for all twelve locations.');
    await page.click('button', 'Review and submit');
    await has(page, '#portal-events');
    assert.match(await page.evaluate('document.querySelector("#portal-events").innerText'), /Order placed/);
    await shoot(page, 'portal-order');
    const order = (await getApi(server.url, morgan, `orders?parent=${quotation}`)).body.items[0];
    assert.equal((await getApi(server.url, morgan, `orders/${order.id}`)).body.view.reserved, 80, '80 of 120 are reserved');

    // 4 Lin buys the 40 that are short; Taylor approves; Lin places the purchase.
    await switchTo(page, 'Lin');
    await go(page, `orders/${order.id}`);
    await has(page, '#action-purchase');
    await page.click('#action-purchase');
    await has(page, '#command-form');
    await choose(page, 'supplier', 'Supplier North');
    await page.text('#field-quantity', '40');
    await page.text('#field-cost', '1400');
    await page.text('#field-due', new Date(Date.now() + 12 * 86400000).toISOString().slice(0, 10));
    await page.key('Tab');
    await page.click('button', 'Review and submit');
    await at(page, 'purchases/');
    const purchase = await page.evaluate('location.hash.split("/").pop().split("?")[0]');
    await act(page, 'submit');
    await switchTo(page, 'Taylor');
    await act(page, 'approve', { reason: 'Forty kits for the Beacon order.' });
    await switchTo(page, 'Lin');
    await act(page, 'place');

    // 5 Sam receives 40 at the desk, five of them damaged: 35 may be used.
    await switchTo(page, 'Sam');
    await go(page, 'receiving');
    await has(page, `#receiving-item-${purchase}`);
    await page.click(`#receiving-item-${purchase}`);
    const cell = column => `#receiving-purchase [role=gridcell][id$="_-_${column}"]`;
    await has(page, cell('received'));
    await page.text(cell('received'), '40');
    await page.key('Enter');
    await page.text(cell('damaged'), '5');
    await page.key('Enter');
    // Damaged goods need evidence.
    const file = path.join(os.tmpdir(), `harbor-tour-${Date.now()}.txt`);
    fs.writeFileSync(file, 'a photo of the five damaged kits');
    try {
      await page.setFileInputFiles('#receiving-purchase input[type=file]', [file]);
      await see(page, path.basename(file));
      await page.wait('!document.querySelector("#receiving-post")?.disabled', 'the file is staged');
      await page.click('#receiving-post');
      await see(page, 'Receipt posted');
    } finally {
      fs.rmSync(file, { force: true });
    }
    await go(page, `orders/${order.id}`);
    await act(page, 'reserve');
    assert.equal((await getApi(server.url, morgan, `orders/${order.id}`)).body.view.reserved, 115, 'five are still short');

    // 6 The delivery board of the day.
    await go(page, 'shipments/board');
    await see(page, 'Picking');

    // 7 Priya: an invoice that differs from the purchase, and what is overdue.
    await switchTo(page, 'Priya');
    await go(page, 'matching');
    await has(page, '#matching-detail h2');
    await go(page, 'reports/receivables');
    await see(page, 'Total');

    // 8 Ellis reads every step of the order.
    await switchTo(page, 'Ellis');
    const bought = (await getApi(server.url, await apiLogin(server.url, { email: 'lin@harborsupply.example', password: 'harbor-procurement-1', name: 'Lin' }), 'purchases?sort=updated&dir=desc&pageSize=25')).body.items.find(p => p.id === purchase);
    for (const [number, names] of [[order.number, ['Riley', 'Sam']], [bought.number, ['Lin', 'Taylor', 'Sam']]]) {
      assert.ok(number, 'the record has a number');
      await go(page, `audit?search=${number}`);
      await page.wait(`(t => ${JSON.stringify(names)}.every(n => t.includes(n)))(document.querySelector('main table')?.innerText || '')`, `${names} in the log of ${number}`);
    }

    // The next round: a new copy of the request, for the same amount.
    await switchTo(page, 'Morgan');
    await go(page, 'customers/harbor-customer-beacon');
    await act(page, 'start-tour');
    await at(page, 'requests/');
    const copy = await page.evaluate('location.hash.split("/").pop().split("?")[0]');
    assert.notEqual(copy, 'harbor-request-beacon');
    await see(page, 'Twelve locations');
    await act(page, 'quote', { discount: '5' });
    await page.wait('document.querySelector("#lines-net")?.innerText.includes("228,000.00")', 'the same amount again');
    assert.deepEqual(problems(page, /status of 401/), []);
  } finally { await page.close(); }
});
