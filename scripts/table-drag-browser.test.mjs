// Klar.Table header drag (Table.columnMenu) in a real browser: holding a dragged header
// in the strip at the edge of the scroll area keeps scrolling the table with NO further
// pointer events (the loop runs a step a frame), moving back to the middle stops it,
// Escape ends the drag and puts the columns back, and a pinned column never scrolls the table.
// Uses the gallery table "Resizable and pinned columns" (id resizable-orders: Order and
// Customer pinned at the start, Email and City scroll, Status and Total pinned at the end).
// The events are dispatched on the page (pointerdown on the header's sort button, mousemove
// on the table), because the table follows the mouse through those DOM events.
// KLAR_WEBSITE_MAIN (a path) serves another main.js than website/main.js.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { test } from 'node:test';
import { setTimeout as delay } from 'node:timers/promises';
import { fileURLToPath } from 'node:url';
import { browser } from './lib/browser.mjs';

const site = fileURLToPath(new URL('../website/', import.meta.url));
const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json', '.svg': 'image/svg+xml' };
const tableId = 'resizable-orders';
const scroll = `#${tableId}-scroll`;

function serve() {
  const server = http.createServer((request, response) => {
    const name = decodeURIComponent(new URL(request.url, 'http://localhost').pathname);
    const file = name === '/main.js' && process.env.KLAR_WEBSITE_MAIN
      ? path.resolve(process.env.KLAR_WEBSITE_MAIN)
      : path.join(site, name === '/' ? 'index.html' : name);
    if (!fs.existsSync(file) || fs.statSync(file).isDirectory() || (!file.startsWith(site) && file !== path.resolve(process.env.KLAR_WEBSITE_MAIN || '-'))) { response.writeHead(404); response.end(); return; }
    response.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'application/octet-stream', 'Cache-Control': 'no-store' });
    response.end(fs.readFileSync(file));
  });
  return new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(server)));
}

// Two animation frames and a short pause: Elm draws in requestAnimationFrame.
async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 60))))'); }
const left = b => b.evaluate(`document.querySelector(${JSON.stringify(scroll)}).scrollLeft`);
const moving = b => b.evaluate(`document.getElementById(${JSON.stringify(tableId)}).classList.contains('klar-table--moving')`);
// The header titles in the order they are drawn.
const order = b => b.evaluate(`Array.from(document.querySelectorAll('#${tableId} thead th'))
  .map(th => (th.querySelector('.klar-table__label, button[id*="-sort-"]') || th).textContent.trim()).filter(Boolean)`);
// The sort button of the column with this title.
const sortButton = title => `Array.from(document.querySelectorAll('#${tableId} [id^="${tableId}-sort-"]')).find(e => e.textContent.trim().startsWith(${JSON.stringify(title)}))`;

async function press(b, title) {
  const point = await b.evaluate(`(() => {
    const e = ${sortButton(title)};
    if (!e) return null;
    const r = e.getBoundingClientRect();
    const x = r.x + Math.min(r.width / 2, 20), y = r.y + r.height / 2;
    e.dispatchEvent(new PointerEvent('pointerdown', { pointerType: 'mouse', button: 0, buttons: 1, isPrimary: true, bubbles: true, cancelable: true, clientX: x, clientY: y }));
    return { x, y };
  })()`);
  assert.ok(point, `a sort button for ${title}`);
  await frames(b);
  return point;
}
// One mousemove, dispatched on the scroll area of the table.
async function moveTo(b, x, y) {
  await b.evaluate(`document.querySelector(${JSON.stringify(scroll)}).dispatchEvent(new MouseEvent('mousemove', { buttons: 1, bubbles: true, clientX: ${x}, clientY: ${y} }))`);
  await frames(b);
}
// Where the part of the scroll area that scrolls begins and ends, in client pixels (the
// pinned cells are sticky over its sides).
const part = b => b.evaluate(`(() => {
  const area = document.querySelector(${JSON.stringify(scroll)}).getBoundingClientRect();
  const heads = Array.from(document.querySelectorAll('#${tableId} thead th'));
  const start = heads.filter(th => th.classList.contains('klar-table__cell--pinned')).map(th => th.getBoundingClientRect().right);
  const end = heads.filter(th => th.classList.contains('klar-table__cell--pinned-end')).map(th => th.getBoundingClientRect().left);
  return { left: start.length ? Math.max(...start) : area.left, right: end.length ? Math.min(...end) : area.right,
           top: area.top, height: area.height, areaLeft: area.left, areaRight: area.right };
})()`);

async function open(b, base) {
  await b.send('Emulation.setDeviceMetricsOverride', { width: 1500, height: 900, deviceScaleFactor: 1, mobile: false });
  await b.navigate('about:blank');
  await b.navigate(`${base}/#/components/table`);
  await b.wait(`!!document.querySelector(${JSON.stringify(scroll + ' tbody tr')})`, 'the resizable table');
  await b.evaluate(`document.getElementById(${JSON.stringify(tableId)}).scrollIntoView({ block: 'center' })`);
  await frames(b);
  // Rows can arrive after the first draw (the table is remote): wait for the columns to have their widths.
  await b.wait(`(() => { const e = document.querySelector(${JSON.stringify(scroll)}); return e && e.scrollWidth > e.clientWidth; })()`, 'a table wider than its box');
}

// The totals of footer, group and subtotal rows (Klar.Table.Footer) with the real stylesheet and
// the markup the table draws: whatever the width of the column no digit is outside its cell, the
// word goes before the amount does, and it stays in the page for a screen reader. (3 px up and
// down: the box of a text is taller than its line in a virtual table. There a value of more than two
// lines ends in an ellipsis, since every row has the same height.)
test('a total in a narrow column is never cut', { timeout: 120000 }, async t => {
  const css = ['Tokens', 'Base', 'Table'].map(name => fs.readFileSync(fileURLToPath(new URL(`../css/${name}.css`, import.meta.url)), 'utf8')).join('\n');
  const total = amount => `<span class="klar-table__aggregate-label">Sum</span> <span class="klar-table__aggregate">${amount}</span>`;
  const cell = (kind, amount) => `<td class="klar-table__td klar-table__td--right klar-tabular"><div class="klar-table__cell ${kind}">${total(amount)}</div></td>`;
  const amounts = ['−NOK 6,952,620.35', '−6\u00a0952\u00a0620,35 NOK', 'EUR\u00a0300.00 · NOK\u00a01,229.80', 'NOK\u00a012.00'];
  const table = (width, virtual) => `<div class="klar-table ${virtual ? 'klar-table--virtual' : ''}" style="width:${width}px"><table class="klar-table__table"><tbody>${amounts.map(a => `<tr class="klar-table__row klar-table__subtotal-row">${cell('klar-table__group-aggregate', a)}</tr>`).join('')}</tbody><tfoot class="klar-table__foot">${amounts.map(a => `<tr>${cell('', a)}</tr>`).join('')}</tfoot></table></div>`;
  const widths = [90, 104, 136, 144, 220];
  const server = http.createServer((request, response) => {
    response.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
    response.end(`<!doctype html><style>${css}</style><body>${widths.map(w => table(w, false) + table(w, true)).join('')}`);
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise(resolve => server.close(resolve)));
  const b = await browser();
  t.after(() => b.close());
  await b.navigate(`http://127.0.0.1:${server.address().port}/`);
  const cells = await b.evaluate(`Array.from(document.querySelectorAll('td')).map(td => {
    const box = td.querySelector('.klar-table__cell').getBoundingClientRect(), c = td.getBoundingClientRect(), range = document.createRange();
    range.selectNodeContents(td.querySelector('.klar-table__aggregate'));
    const value = range.getBoundingClientRect(), word = td.querySelector('.klar-table__aggregate-label').getBoundingClientRect();
    const lines = new Set(Array.from(range.getClientRects(), r => Math.round(r.top))).size;
    return { width: Math.round(c.width), text: td.textContent, long: !!td.closest('tbody') && !!td.closest('.klar-table--virtual') && lines > 2, group: !!td.closest('tbody'),
      inside: value.left >= box.left - 1 && value.right <= box.right + 1 && value.top >= c.top - 3 && value.bottom <= c.bottom + 3,
      wordSeen: word.top < box.bottom - 2, apart: word.top >= value.bottom - 1 || word.bottom <= value.top + 1 || word.right <= value.left - 4 };
  })`);
  assert.equal(cells.length, widths.length * 2 * 2 * amounts.length);
  assert.deepEqual(cells.filter(c => !c.inside && !c.long), [], 'every digit is inside its cell');
  assert.ok(cells.filter(c => c.long).every(c => c.width < 134), 'only a very narrow column has a value of more than two lines');
  assert.deepEqual(cells.filter(c => c.wordSeen && !c.apart), [], 'a word in sight keeps its distance to the amount');
  assert.ok(cells.every(c => c.text.startsWith('Sum ')), 'the word is there for a screen reader, with a space');
  const seen = (width, text) => cells.find(c => c.group && c.width === width && c.text.includes(text)).wordSeen;
  assert.equal(seen(134, '6,952'), false, 'the word gives way in a narrow column');
  assert.equal(seen(218, '6,952'), true, 'and is shown where there is room');
});

// Every row of a table that scrolls (Table.virtual) has the row height, whatever its aggregates
// hold: the spacers and the range in view count on it. In the name cell (a first column with a
// footer) the word gives way before the value moves to a line of its own.
test('group and subtotal rows keep their height', { timeout: 120000 }, async t => {
  const css = ['Tokens', 'Base', 'Core', 'Table'].map(name => fs.readFileSync(fileURLToPath(new URL(`../css/${name}.css`, import.meta.url)), 'utf8')).join('\n');
  const three = 'EUR\u00a02,000,000.00 · NOK\u00a04,952,620.35 · USD\u00a06,952,620.35';
  const values = { three: `<span class="klar-table__aggregate-label">Sum</span> <span class="klar-table__aggregate">${three}</span>`,
    custom: '<span class="klar-table__aggregate">3 accounts of 65 in this ledger, all counted</span>',
    one: '<span class="klar-table__aggregate-label">Sum</span> <span class="klar-table__aggregate">NOK\u00a012,345,678.00</span>' };
  const row = cell => `<tr class="klar-table__row klar-table__subtotal-row">${cell}</tr>`;
  const under = value => row(`<td class="klar-table__td klar-table__td--right"><div class="klar-table__cell klar-table__group-aggregate">${value}</div></td>`);
  const inName = (name, value) => row(`<td class="klar-table__td klar-table__group"><div class="klar-table__group-inner"><span class="klar-table__group-title">${name}</span><span class="klar-table__group-aggregate klar-table__group-aggregate--inline">${value}</span></div></td>`);
  const table = (width, kind) => `<div class="klar-table ${kind}" data-width="${width}" style="width:${width}px"><table class="klar-table__table"><tbody>${Object.values(values).map(under).join('')}${Object.values(values).map(v => inName('Subtotal: Assets', v)).join('')}</tbody></table></div>`;
  const heights = { 'klar-table--virtual': 36, 'klar-table--virtual klar-table--compact': 28, 'klar-table--virtual klar-table--comfortable': 46 };
  const link = text => `<button class="klar-button klar-button--link klar-button--sm">${text}</button>`;
  const server = http.createServer((request, response) => {
    response.writeHead(200, { 'Content-Type': 'text/html; charset=utf-8' });
    response.end(`<!doctype html><style>${css}</style><body>${[144, 250, 400].flatMap(w => [...Object.keys(heights), ''].map(k => table(w, k))).join('')}
      <table class="klar-table"><tr><td class="klar-table__td"><div class="klar-table__cell" id="links"><div class="klar-table__controls">${link('Edit')}${link('Delete')}</div></div></td></tr></table>`);
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise(resolve => server.close(resolve)));
  const b = await browser();
  t.after(() => b.close());
  await b.navigate(`http://127.0.0.1:${server.address().port}/`);
  const tables = await b.evaluate(`Array.from(document.querySelectorAll('div.klar-table')).map(table => ({
    kind: table.className.replace(/^klar-table ?/, ''), width: +table.dataset.width,
    rows: Array.from(table.querySelectorAll('tr')).map(tr => tr.getBoundingClientRect().height),
    // the last row: one amount in the name cell
    last: (() => { const tr = Array.from(table.querySelectorAll('tr')).pop(), at = s => tr.querySelector(s).getBoundingClientRect();
      const name = at('.klar-table__group-title'), value = at('.klar-table__aggregate'), word = at('.klar-table__aggregate-label'), cell = at('.klar-table__group-aggregate');
      return { beside: value.top < name.bottom, word: word.top < cell.bottom - 2, name: name.width }; })(),
  }))`);
  for (const { kind, width, rows } of tables.filter(x => x.kind)) {
    assert.deepEqual(rows, rows.map(() => heights[kind]), `${kind} at ${width} px`);
  }
  const plain = width => tables.find(x => !x.kind && x.width === width).last;
  assert.deepEqual([plain(250).beside, plain(250).word], [true, false], 'the word gives way before the value moves');
  assert.deepEqual([plain(400).beside, plain(400).word], [true, true], 'and is shown where there is room');
  assert.equal(plain(144).beside, false, 'a value with no room beside the name has a line of its own');
  assert.ok(tables.filter(x => x.kind && x.width === 250).every(x => x.last.name > 40), 'the name stays in sight');
  const gap = await b.evaluate(`(() => { const [a, c] = Array.from(document.querySelectorAll('#links button')).map(e => e.getBoundingClientRect()); return c.left - a.right; })()`);
  assert.ok(gap >= 12, `two link buttons in a cell keep their distance: ${gap}`);
});

test('a dragged table header scrolls the table at its edge', { timeout: 240000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser({ waitMs: 60000, commandMs: 60000 });
  t.after(() => b.close());

  await t.test('holding the header at the right edge keeps scrolling, the middle stops, Escape puts it back', async () => {
    await open(b, base);
    const wide = await b.evaluate(`(() => { const e = document.querySelector(${JSON.stringify(scroll)}); return { scrollWidth: e.scrollWidth, clientWidth: e.clientWidth, scrollLeft: e.scrollLeft }; })()`);
    assert.ok(wide.scrollWidth > wide.clientWidth, `the table scrolls sideways: ${JSON.stringify(wide)}`);
    const before = await order(b);
    assert.ok(before.includes('Email') && before.includes('City'), `the columns are there: ${before}`);
    const start = await left(b);

    const down = await press(b, 'Email');
    assert.equal(await moving(b), false, 'a press alone does not lift the header');
    const p = await part(b);
    assert.ok(p.right - p.left > 120, `the scrolling part is wide enough to hold the pointer in: ${JSON.stringify(p)}`);
    const y = p.top + Math.min(p.height / 2, 60);
    // More than 4 px away, in the middle of the scrolling part.
    const middle = (p.left + p.right) / 2;
    await moveTo(b, middle, y);
    assert.equal(await moving(b), true, `the table gets klar-table--moving (pressed at ${down.x},${down.y})`);
    await delay(300);
    assert.equal(await left(b), start, 'in the middle the table does not scroll');

    // One move into the right strip (within 40 px of the edge of the scrolling part), then no more events.
    await moveTo(b, p.right - 12, y);
    const samples = [];
    for (let i = 0; i < 6; i++) { await delay(180); samples.push(await left(b)); }
    const rising = samples.filter((value, i) => value > (i === 0 ? start : samples[i - 1]));
    assert.ok(samples[0] > start, `scrollLeft rose after one move: ${start} -> ${samples}`);
    assert.ok(rising.length >= 3, `scrollLeft kept rising with no more events: ${start} -> ${samples}`);
    assert.equal(await moving(b), true, 'still dragging');

    // Back to the middle: the scroll stops.
    await moveTo(b, middle, y);
    await delay(150);
    const stopped = await left(b);
    await delay(500);
    assert.equal(await left(b), stopped, `moving back to the middle stops the scroll at ${stopped}`);
    assert.ok(stopped > start, 'and it stopped further right than it began');

    // The loop starts again from the middle: one move into the right strip scrolls on.
    await moveTo(b, p.right - 12, y);
    await delay(400);
    assert.ok(await left(b) > stopped, 'a new move into the strip scrolls again');

    // Escape: the drag ends, the order is back.
    await moveTo(b, middle, y);
    await b.key('Escape');
    await frames(b);
    assert.equal(await moving(b), false, 'Escape ends the drag');
    assert.deepEqual(await order(b), before, 'the columns are in their old order');
    const after = await left(b);
    await delay(300);
    assert.equal(await left(b), after, 'and nothing keeps scrolling');
    // (the gallery asks a dev server for /__playground/describe, which the static server lacks)
    assert.deepEqual(b.errors.filter(e => !String(e.url || '').includes('/__playground/')), [], 'no errors in the page');
  });

  await t.test('holding the header at the left edge scrolls back', async () => {
    await open(b, base);
    await b.evaluate(`document.querySelector(${JSON.stringify(scroll)}).scrollLeft = 1e6`);
    await frames(b);
    const end = await left(b);
    assert.ok(end > 0, 'the table is scrolled to its end');
    const p = await part(b);
    const y = p.top + Math.min(p.height / 2, 60);
    await press(b, 'City');
    await moveTo(b, (p.left + p.right) / 2, y);
    assert.equal(await moving(b), true, 'lifted');
    await moveTo(b, p.left + 12, y);
    await delay(700);
    assert.ok(await left(b) < end, `scrollLeft fell with no more events: ${end} -> ${await left(b)}`);
    await b.key('Escape');
    await frames(b);
    assert.equal(await moving(b), false);
  });

  await t.test('dragging a column pinned at the start never scrolls the table', async () => {
    await open(b, base);
    const pinned = await b.evaluate(`!!(${sortButton('Order')}) && ${sortButton('Order')}.closest('th').classList.contains('klar-table__cell--pinned')`);
    if (!pinned) { t.diagnostic('skipped: no start-pinned column with a sort button in this table'); return; }
    const before = await order(b);
    const start = await left(b);
    const p = await part(b);
    const y = p.top + Math.min(p.height / 2, 60);
    await press(b, 'Order');
    await moveTo(b, (p.left + p.right) / 2, y);
    assert.equal(await moving(b), true, 'the pinned header lifts');
    await moveTo(b, p.right - 12, y);
    await delay(700);
    assert.equal(await left(b), start, 'the table does not scroll for a pinned column');
    await b.key('Escape');
    await frames(b);
    assert.equal(await moving(b), false, 'Escape ends the drag');
    assert.deepEqual(await order(b), before, 'the columns are in their old order');
  });
});
