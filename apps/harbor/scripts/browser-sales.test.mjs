import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// The quotation workspace (H13): J2 grid entry and errors, C7 one write on Save, the flagship
// totals in English and Norwegian. Split from browser.test.mjs at 600 lines (plan section 9).
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

async function withPage(run, options = {}) {
  const page = await browser({ waitMs: 20000, ...options });
  try { await run(page); } finally { await page.close(); }
}

const ok = r => { assert.equal(r.status, 200, JSON.stringify(r.body)); return r.body; };

// A new quotation through the create action (no record to read first).
async function createQuotation(url, session, customer) {
  const key = `browser-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
  const response = await fetch(`${url}/api/v1/scope/${session.org}/${session.actor}/quotations`, {
    method: 'POST',
    headers: { cookie: session.cookie, 'Content-Type': 'application/json', 'X-Harbor-Request': '1', 'Idempotency-Key': key },
    body: JSON.stringify({ id: key, action: 'create', revision: 0, fields: { customer } }),
  });
  return ok({ status: response.status, body: await response.json() }).record;
}

// Marks the grid cell of data row `row` (0 = first data row) under the header starting with
// `header` with data-test=`mark`, so page.click can reach it.
const markCell = (page, row, header, mark) => page.wait(`(() => {
  const grid = document.querySelector('[role=grid]');
  if (!grid) return false;
  const headers = [...grid.querySelectorAll('[role=columnheader]')];
  const column = headers.findIndex(h => h.textContent.trim().startsWith(${JSON.stringify(header)}));
  const rows = [...grid.querySelectorAll('[role=rowgroup]')[1].querySelectorAll('[role=row]')];
  const cell = rows[${row}] && rows[${row}].querySelectorAll('[role=gridcell],[role=rowheader]')[column];
  document.querySelectorAll('[data-test=${mark}]').forEach(e => e.removeAttribute('data-test'));
  if (cell) cell.setAttribute('data-test', ${JSON.stringify(mark)});
  return !!cell && column >= 0;
})()`, `row ${row}, ${header}`);

const cellText = (page, row, header) => page.evaluate(`(() => {
  const grid = document.querySelector('[role=grid]');
  const headers = [...grid.querySelectorAll('[role=columnheader]')];
  const column = headers.findIndex(h => h.textContent.trim().startsWith(${JSON.stringify(header)}));
  const rows = [...grid.querySelectorAll('[role=rowgroup]')[1].querySelectorAll('[role=row]')];
  const cell = rows[${row}].querySelectorAll('[role=gridcell],[role=rowheader]')[column];
  return { text: cell.textContent.trim(), invalid: cell.getAttribute('aria-invalid') === 'true' || !!cell.querySelector('[aria-invalid=true]') };
})()`);

// Reads the API until `check` holds (at most 10 s): a save in flight is not yet committed.
async function untilApi(read, check) {
  let last;
  for (let i = 0; i < 40; i++) {
    last = await read();
    if (check(last)) return last;
    await new Promise(r => setTimeout(r, 250));
  }
  return last;
}

// A paste into the grid's focused cell as the browser delivers one: the text in the grid's
// clipboard box and an `input` of type insertFromPaste. page.paste() inserts the text as typed
// (insertText), which DataGrid takes as typing into one cell (FINDINGS, H13).
const gridPaste = (page, text) => page.evaluate(`(() => {
  const box = document.activeElement;
  box.value = ${JSON.stringify(text)};
  box.dispatchEvent(new InputEvent('input', { inputType: 'insertFromPaste', bubbles: true }));
  return box.id;
})()`).then(() => page.wait('true'));

// Save is the main part of the SplitButton "Save" / "Save and request review" (aria-disabled, never disabled).
const SAVE = '.klar-split > .klar-button';
const SAVE_JS = JSON.stringify(SAVE);

// "Add product": the server search of the line part, typed and chosen with Enter.
async function addProduct(page, text) {
  await page.click('#quotation-lines-product');
  await page.send('Input.insertText', { text });
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.toLowerCase().includes(${JSON.stringify(text)}))`, 'product hits for ' + text);
  await page.wait('!!document.activeElement?.getAttribute("aria-activedescendant")', 'the answer to the search: before it, Enter chooses nothing');
  await page.key('Enter');
}

const digits = text => (text || '').replace(/[^0-9]/g, '');

test('J2 Grid entry and errors: three added rows take a pasted block; quantity 0 and a price under cost are caught; the API has the lines', { timeout: 120000 }, () => withPage(async page => {
  const morgan = await apiLogin(server.url, users.morgan);
  const id = await createQuotation(server.url, morgan, 'harbor-customer-beacon');
  ok(await command(server.url, morgan, 'quotations', id, 'set-lines', { lines: JSON.stringify([{ id: 'new-1', product: 'harbor-product-dock', site: 'site-01', quantity: 10, discount: 500 }]) }));
  await harborSignIn(page, server.url, users.morgan, `/#/harbor/quotations/${id}`);
  await page.wait('!!document.querySelector("#quotation-lines-product") && document.querySelectorAll("[role=grid] [role=row]").length >= 2', 'the line grid');
  // Each chosen product becomes a row and focuses its quantity; two rows up is the first new one.
  for (let i = 0; i < 3; i++) {
    await addProduct(page, 'kit-0000');
    await page.wait(`document.querySelectorAll("[role=grid] [role=rowgroup]")[1]?.querySelectorAll("[role=row]").length === ${2 + i}`, `row ${i + 1} added`);
  }
  await page.wait('document.querySelectorAll("[role=grid] [role=rowgroup]")[1]?.querySelectorAll("[role=row]").length === 4', 'three new rows');
  await page.key('ArrowUp');
  await page.key('ArrowUp');
  await page.wait(`document.activeElement?.closest('[role=gridcell]')?.id.endsWith('new-1_-_quantity')`, 'the first new quantity cell focused');
  await gridPaste(page, '5\t2400\t0\n0\t1000\t0\n7\t2500\t5');
  await page.wait(`document.querySelector(${SAVE_JS})?.getAttribute('aria-disabled') === 'true'`, 'Save disabled by quantity 0');
  const zero = await cellText(page, 2, 'Quantity');
  assert.ok(zero.invalid, `the 0 cell is marked by the grid: ${JSON.stringify(zero)} ${await page.evaluate(`[...document.querySelectorAll('[role=grid] [role=rowgroup]')[1].querySelectorAll('[role=row]')].map(r => [...r.children].map(c => c.textContent + (c.className.includes('invalid') ? '!' : '')).join('|')).join(' // ') + ' focus ' + document.activeElement.id + ' status ' + document.querySelector('[role=grid]').parentElement.innerText.slice(-300)`)}`);
  assert.match(zero.text, /^0(?!\d)/, `the typed value is kept: ${zero.text}`);
  assert.equal(digits((await cellText(page, 3, 'Quantity')).text), '7');
  // Fix the quantity, save: the server refuses the price under cost on line 3 (the first line is the saved one).
  await markCell(page, 2, 'Quantity', 'zero');
  await page.click('[data-test=zero]');
  await gridPaste(page, '3');
  await page.wait(`document.querySelector(${SAVE_JS})?.getAttribute('aria-disabled') !== 'true'`, 'Save enabled again');
  await page.click(SAVE);
  await page.wait(`document.body.innerText.includes('Line 3, Unit price: Below cost')`, 'the error summary names line 3, Unit price');
  assert.equal(await page.evaluate(`document.querySelector(${SAVE_JS}).getAttribute('aria-disabled')`), 'true', 'Save waits for the refused price');
  await page.evaluate(`[...document.querySelectorAll('button, a')].find(b => b.textContent.trim().startsWith('Line 3, Unit price'))?.click()`);
  await page.wait(`(() => { const cell = document.activeElement && document.activeElement.closest('[role=gridcell]'); return !!cell && cell.id.endsWith('new-2_-_price'); })()`, 'the summary entry focuses the price cell');
  await gridPaste(page, '2500');
  await page.wait(`document.querySelector(${SAVE_JS})?.getAttribute('aria-disabled') !== 'true'`, 'Save enabled after the fix');
  await page.click(SAVE);
  await page.wait(`!document.body.innerText.includes('Line 3, Unit price') && document.querySelector(${SAVE_JS})?.getAttribute('aria-disabled') === 'true'`, 'saved');
  const saved = await untilApi(async () => (await getApi(server.url, morgan, `quotations/${id}`)).body, b => b.view.lines.length === 4);
  const lines = saved.view.lines;
  assert.deepEqual(lines.map(l => l.quantity), [10, 5, 3, 7]);
  assert.deepEqual(lines.map(l => l.price), [200000, 240000, 250000, 250000]);
  assert.equal(lines[3].discount, 500);
  assert.ok(lines.every(l => !l.id.startsWith('new-')), 'the server replaced the client ids');
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

test('C7 One write: two fast presses on Save send one set-lines', { timeout: 90000 }, () => withPage(async page => {
  const morgan = await apiLogin(server.url, users.morgan);
  const id = await createQuotation(server.url, morgan, 'harbor-customer-beacon');
  ok(await command(server.url, morgan, 'quotations', id, 'set-lines', { lines: JSON.stringify([{ id: 'new-1', product: 'harbor-product-dock', site: 'site-01', quantity: 10, discount: 0 }]) }));
  const before = (await getApi(server.url, morgan, `quotations/${id}`)).body.record.revision;
  await harborSignIn(page, server.url, users.morgan, `/#/harbor/quotations/${id}`);
  await page.wait('document.querySelectorAll("[role=grid] [role=gridcell]").length > 0', 'the line grid');
  await markCell(page, 0, 'Quantity', 'quantity');
  await page.click('[data-test=quantity]');
  await gridPaste(page, '12');
  await page.wait(`document.querySelector(${SAVE_JS})?.getAttribute('aria-disabled') !== 'true'`, 'Save enabled');
  await page.evaluate(`(() => { const b = document.querySelector(${SAVE_JS}); b.click(); b.click(); })()`);
  await page.wait(`document.querySelector(${SAVE_JS})?.getAttribute('aria-disabled') === 'true' && !document.querySelector('[aria-busy=true]')`, 'saved');
  const after = await untilApi(async () => (await getApi(server.url, morgan, `quotations/${id}`)).body, b => b.view.lines[0].quantity === 12);
  await new Promise(r => setTimeout(r, 500)); // a second write would land now
  const settled = (await getApi(server.url, morgan, `quotations/${id}`)).body;
  assert.equal(settled.record.revision, after.record.revision, 'no second write');
  assert.equal(after.record.revision, before + 1, 'one write');
  assert.equal(after.view.lines[0].quantity, 12);
  const writes = after.history.filter(h => JSON.stringify(h).includes('set-lines'));
  assert.ok(writes.length <= 2, `set-lines in history: ${writes.length}`);
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

test('Flagship totals: 228 000,00 net, 57 000,00 VAT, 285 000,00 to pay, 30,0 % in English and Norwegian; an approved quotation says an edit returns it to draft', { timeout: 120000 }, async () => {
  const own = await startHarbor();
  const page = await browser({ waitMs: 20000 });
  try {
    const morgan = await apiLogin(own.url, users.morgan);
    const noor = await apiLogin(own.url, users.noor);
    ok(await command(own.url, morgan, 'customers', 'harbor-customer-beacon', 'edit-site', { site: 'site-12', contact: 'Ada, facilities', access: 'Weekdays 09:00–16:00' }));
    const quote = ok(await command(own.url, morgan, 'requests', 'harbor-request-beacon', 'quote', { discount: '500' })).record;
    await harborSignIn(page, own.url, users.morgan, `/#/harbor/quotations/${quote}`);
    await page.wait(`!!document.querySelector('#lines-net') && document.querySelector('#quotation-availability')?.innerText.includes('in stock')`, 'the totals and availability');
    const read = sel => page.evaluate(`document.querySelector('${sel}').innerText`);
    assert.equal(digits(await read('#lines-net')), '22800000');
    assert.match(await read('#lines-vat-2500'), /57,000\.00/);
    assert.equal(digits(await read('#lines-gross')), '28500000');
    assert.match(await read('#lines-margin'), /30\.0/);
    assert.match(await read('#lines-net'), /228,000\.00/);
    // Norwegian formatting: the settings page, then back.
    await page.navigate(own.url + '/#/harbor/settings');
    await page.click('#language-nb');
    await page.navigate(own.url + `/#/harbor/quotations/${quote}`);
    await page.wait(`!!document.querySelector('#lines-net') && /228\\s000,00/.test(document.querySelector('#lines-net').innerText)`, 'the Norwegian net');
    assert.match(await read('#lines-gross'), /285\s000,00/);
    assert.match(await read('#lines-margin'), /30,0/);
    assert.match(await read('#lines-vat-2500'), /57\s000,00/);
    await page.navigate(own.url + '/#/harbor/settings');
    await page.click('#language-en');
    // Approved: the page says an edit returns it to draft, and Save says so.
    ok(await command(own.url, morgan, 'quotations', quote, 'submit'));
    ok(await command(own.url, noor, 'quotations', quote, 'approve', { reason: 'Reviewed all twelve sites and exact price.' }));
    await page.navigate(own.url + `/#/harbor/quotations/${quote}`);
    await see(page, 'Saving returns this quotation to draft');
    assert.equal(await page.evaluate(`document.querySelector(${SAVE_JS}).textContent.trim()`), 'Save and return to draft');
    assert.deepEqual(problems(page, /status of (401|422)/), []);
  } finally { await page.close(); await own.close(); }
});

test('Quotations list: a pipeline filter in the address; the count is the API total; a row opens the workspace', { timeout: 90000 }, () => withPage(async page => {
  const morgan = await apiLogin(server.url, users.morgan);
  const lost = (await getApi(server.url, morgan, 'quotations?quick=lost&pageSize=25')).body.total;
  assert.ok(lost > 0, 'the seed has lost quotations');
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/quotations?quick=lost');
  await page.wait(`document.querySelector('h1')?.textContent === 'Quotations' && document.body.innerText.replace(/[\\s\\u00a0,]/g, '').includes('of${lost}')`, `the count ${lost}`);
  assert.ok((await page.evaluate('location.hash')).includes('quick=lost'));
  await page.evaluate(`document.querySelector('table[aria-label="Quotation list"] tbody a')?.click()`);
  await page.wait(`location.hash.startsWith('#/harbor/quotations/') && !!document.querySelector('[role=grid]')`, 'the workspace');
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

test('H13 workspace keys and menus: Mod+S saves; the price source is a tooltip; "Save and request review" opens the submit form; the list has "New quotation" and Margin %', { timeout: 120000 }, () => withPage(async page => {
  const morgan = await apiLogin(server.url, users.morgan);
  const id = await createQuotation(server.url, morgan, 'harbor-customer-beacon');
  ok(await command(server.url, morgan, 'quotations', id, 'set-lines', { lines: JSON.stringify([{ id: 'new-1', product: 'harbor-product-dock', site: 'site-01', quantity: 10, discount: 0 }]) }));
  const first = (await getApi(server.url, morgan, `quotations/${id}`)).body;
  await harborSignIn(page, server.url, users.morgan, `/#/harbor/quotations/${id}`);
  await page.wait('document.querySelectorAll("[role=grid] [role=gridcell]").length > 0', 'the line grid');
  // The price source: a tooltip on the line's info button, read by screen readers as its description.
  const line = first.view.lines[0].id;
  await page.wait(`document.getElementById('price-source-tip-${line}')?.textContent.trim().length > 0`, 'the price source tip');
  assert.equal(await page.evaluate(`document.getElementById('price-source-${line}').getAttribute('aria-describedby')`), `price-source-tip-${line}`);
  // Mod+S from inside the grid cell.
  await markCell(page, 0, 'Quantity', 'quantity');
  await page.click('[data-test=quantity]');
  await gridPaste(page, '11');
  await page.wait(`document.querySelector(${SAVE_JS})?.getAttribute('aria-disabled') !== 'true'`, 'Save enabled');
  await page.key('s', 2);
  const saved = await untilApi(async () => (await getApi(server.url, morgan, `quotations/${id}`)).body, b => b.view.lines[0].quantity === 11);
  assert.equal(saved.record.revision, first.record.revision + 1, 'Ctrl+S saved once');
  // "Save and request review": the save, then the server's submit form for the new revision.
  await page.wait(`document.querySelector(${SAVE_JS})?.getAttribute('aria-disabled') === 'true' && !document.querySelector('[aria-busy=true]')`, 'saved');
  await markCell(page, 0, 'Quantity', 'quantity');
  await page.click('[data-test=quantity]');
  await gridPaste(page, '12');
  await page.wait(`document.querySelector(${SAVE_JS})?.getAttribute('aria-disabled') !== 'true'`, 'Save enabled again');
  await page.click('.klar-split > .klar-menu .klar-button');
  await page.wait(`[...document.querySelectorAll('[role=menuitem]')].some(i => i.textContent.includes('Save and request review'))`, 'the menu');
  await page.evaluate(`[...document.querySelectorAll('[role=menuitem]')].find(i => i.textContent.includes('Save and request review')).click()`);
  await page.wait(`!!document.querySelector('#command-form') && document.querySelector('#command-form').closest('section, div').innerText.includes('Request independent review')`, 'the submit form');
  const reviewed = (await getApi(server.url, morgan, `quotations/${id}`)).body;
  assert.equal(reviewed.view.lines[0].quantity, 12);
  // The list: the create action as a button, the margin column for a role with margin.read.
  await page.navigate(server.url + '/#/harbor/quotations');
  await page.wait(`!!document.querySelector('#quotation-new') && [...document.querySelectorAll('th')].some(h => h.textContent.includes('Margin %'))`, 'New quotation and Margin %');
  await page.wait(`/\\d+\\.\\d %/.test(document.querySelector('table[aria-label="Quotation list"] tbody')?.innerText || '')`, 'a margin cell');
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));
