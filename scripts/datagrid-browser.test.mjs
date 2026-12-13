// Klar.DataGrid in a real browser, with real key events (CDP): one Tab stop, the arrows,
// editing (Enter, typing, Escape), a text that is not valid, a choice column with its
// datalist, and a long (virtual) grid: Mod+End reaches the last row and keeps the cell in
// view, and a focused cell survives scrolling its row out of the window.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from './lib/browser.mjs';

const site = fileURLToPath(new URL('../website/', import.meta.url));
const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json', '.svg': 'image/svg+xml' };

function serve() {
  const server = http.createServer((request, response) => {
    const name = decodeURIComponent(new URL(request.url, 'http://localhost').pathname);
    const file = path.join(site, name === '/' ? 'index.html' : name);
    if (!file.startsWith(site) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) { response.writeHead(404); response.end(); return; }
    response.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'application/octet-stream', 'Cache-Control': 'no-store' });
    response.end(fs.readFileSync(file));
  });
  return new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(server)));
}

async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 150))))'); }
async function press(b, key, modifiers = 0) { await b.key(key, modifiers); await frames(b); }
const ctrl = 2;

// The cell at a data row (1 is the first product) and a column (1 is the first column).
const cell = (grid, row, column) => `document.querySelector('#${grid} [role=row][aria-rowindex="${row + 1}"] [role=gridcell][aria-colindex="${column}"]')`;
const focused = b => b.evaluate(`(() => {
  const e = document.activeElement;
  const row = e.closest('[role=row]');
  return { tag: e.tagName, id: e.id, role: e.getAttribute('role'), row: row && row.getAttribute('aria-rowindex'),
           column: e.getAttribute('aria-colindex'), text: (e.textContent || '').trim().slice(0, 40) };
})()`);
async function focusCell(b, grid, row, column) {
  await b.evaluate(`${cell(grid, row, column)}.focus()`);
  await frames(b);
}
// Replace the text of the cell being edited, as typing does.
async function typeOver(b, text) {
  await b.key('a', ctrl);
  await b.send('Input.insertText', { text });
  await frames(b);
}
async function open(b, base) {
  await b.navigate('about:blank');
  await b.navigate(`${base}/#/components/data-grid`);
  await b.wait('!!document.querySelector("#price-list-grid [role=gridcell]") && !!document.querySelector("#long-grid [role=gridcell]")', 'both grids');
  await frames(b);
}

test('the data grid in a real browser', { timeout: 240000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser();
  t.after(() => b.close());

  await t.test('a: Tab lands on one cell, the arrows move, editing writes the text and moves down', async () => {
    await open(b, base);
    // Put focus on the last tabbable element before the grid, then Tab into it.
    await b.evaluate(`(() => {
      const grid = document.getElementById('price-list-grid');
      const tabbable = [...document.querySelectorAll('a[href], button, input, select, textarea, [tabindex]')]
        .filter(e => e.tabIndex >= 0 && !e.disabled && e.getClientRects().length > 0);
      const before = tabbable.filter(e => !grid.contains(e) && (grid.compareDocumentPosition(e) & Node.DOCUMENT_POSITION_PRECEDING));
      before[before.length - 1].focus();
    })()`);
    await press(b, 'Tab');
    const first = await focused(b);
    assert.equal(first.role, 'gridcell', `Tab lands on a cell: ${JSON.stringify(first)}`);
    assert.equal(await b.evaluate('!!document.activeElement.closest("#price-list-grid")'), true, 'the cell is in the price grid');
    assert.equal(await b.evaluate('document.querySelectorAll("#price-list-grid [role=gridcell][tabindex=\\"0\\"]").length'), 1, 'one Tab stop');

    await press(b, 'ArrowRight');
    const right = await focused(b);
    assert.equal(right.role, 'gridcell');
    assert.equal(right.column, String(Number(first.column) + 1), 'ArrowRight moved one column');
    await press(b, 'ArrowDown');
    const down = await focused(b);
    assert.equal(down.role, 'gridcell');
    assert.equal(down.row, String(Number(first.row) + 1), 'ArrowDown moved one row');
    assert.equal(down.column, right.column);

    // Make sure we are in the product column of the first product, and edit it.
    await focusCell(b, 'price-list-grid', 1, 2);
    const old = await b.evaluate(`${cell('price-list-grid', 1, 2)}.textContent.trim()`);
    await press(b, 'Enter');
    assert.equal(await b.evaluate('document.activeElement.tagName'), 'INPUT', 'Enter opens a text box');
    await typeOver(b, 'Renamed pallet jack');
    await press(b, 'Enter');
    const after = await focused(b);
    assert.equal(after.role, 'gridcell', `focus is on a cell: ${JSON.stringify(after)}`);
    assert.equal(after.row, '3', 'focus moved to the cell below');
    assert.equal(after.column, '2');
    assert.notEqual(old, 'Renamed pallet jack');
    assert.equal(await b.evaluate(`${cell('price-list-grid', 1, 2)}.textContent.includes("Renamed pallet jack")`), true, 'the old cell shows the new text');
    assert.equal(await b.evaluate(`${cell('price-list-grid', 1, 2)}.classList.contains("klar-data-grid__cell--changed")`), true, 'the cell is marked changed');
  });

  await t.test('b: Escape while editing puts the text back and keeps focus on the cell', async () => {
    await open(b, base);
    await focusCell(b, 'price-list-grid', 2, 2);
    const old = await b.evaluate(`${cell('price-list-grid', 2, 2)}.textContent.trim()`);
    await press(b, 'Enter');
    await typeOver(b, 'Something else');
    await press(b, 'Escape');
    const now = await focused(b);
    assert.notEqual(now.tag, 'BODY', 'focus did not fall to BODY');
    assert.equal(now.role, 'gridcell', `focus is on the cell: ${JSON.stringify(now)}`);
    assert.equal(now.row, '3');
    assert.equal(now.column, '2');
    assert.equal(now.text, old.slice(0, 40), 'the text is back');
    assert.equal(await b.evaluate(`${cell('price-list-grid', 2, 2)}.classList.contains("klar-data-grid__cell--changed")`), false, 'not changed');
  });

  await t.test('c: a price that is not a number is invalid and described', async () => {
    await open(b, base);
    await focusCell(b, 'price-list-grid', 3, 3);
    await press(b, 'Enter');
    await typeOver(b, 'abc');
    await press(b, 'Enter');
    const state = await b.evaluate(`(() => {
      const e = ${cell('price-list-grid', 3, 3)};
      const id = e.getAttribute('aria-describedby');
      return { invalid: e.getAttribute('aria-invalid'), id, exists: !!id && !!document.getElementById(id), text: id && document.getElementById(id) ? document.getElementById(id).textContent : null };
    })()`);
    assert.equal(state.invalid, 'true', JSON.stringify(state));
    assert.ok(state.id, 'aria-describedby is set');
    assert.equal(state.exists, true, `the description element exists: ${JSON.stringify(state)}`);
    assert.ok(state.text && state.text.length > 0, 'the description has a text');
  });

  await t.test('d: a choice column edits with a text box that names a datalist', async () => {
    await open(b, base);
    await focusCell(b, 'price-list-grid', 1, 6);
    await press(b, 'Enter');
    const state = await b.evaluate(`(() => {
      const e = document.activeElement;
      const list = e.getAttribute('list');
      return { tag: e.tagName, list, exists: !!list && document.getElementById(list)?.tagName === 'DATALIST',
               options: list && document.getElementById(list) ? document.getElementById(list).options.length : 0 };
    })()`);
    assert.equal(state.tag, 'INPUT');
    assert.ok(state.list, 'the input has a list attribute');
    assert.equal(state.exists, true, `the datalist exists: ${JSON.stringify(state)}`);
    assert.ok(state.options >= 2, 'the datalist has options');
    await press(b, 'Escape');
  });

  await t.test('e: Mod+End in the long grid reaches the last row and keeps it in view', async () => {
    await open(b, base);
    await b.evaluate(`${cell('long-grid', 1, 1)}.scrollIntoView({block: 'center'})`);
    await focusCell(b, 'long-grid', 1, 1);
    assert.equal((await focused(b)).role, 'gridcell');
    await press(b, 'End', ctrl);
    await b.wait('document.activeElement.closest("[role=row]")?.getAttribute("aria-rowindex") === "10001"', 'focus on the last row');
    await frames(b);
    const state = await b.evaluate(`(() => {
      const e = document.activeElement;
      const box = document.getElementById('long-grid-grid').getBoundingClientRect();
      const head = document.querySelector('#long-grid [role=columnheader]').getBoundingClientRect();
      const r = e.getBoundingClientRect();
      return { role: e.getAttribute('role'), row: e.closest('[role=row]').getAttribute('aria-rowindex'),
               cell: { top: r.top, bottom: r.bottom, left: r.left, right: r.right },
               box: { top: box.top, bottom: box.bottom, left: box.left, right: box.right }, headBottom: head.bottom,
               rows: document.querySelectorAll('#long-grid [role=row]').length };
    })()`);
    assert.equal(state.role, 'gridcell', JSON.stringify(state));
    assert.equal(state.row, '10001');
    assert.ok(state.cell.top >= state.headBottom - 1, `the cell is below the header row: ${JSON.stringify(state)}`);
    assert.ok(state.cell.bottom <= state.box.bottom + 1, `the cell is inside the box: ${JSON.stringify(state)}`);
    assert.ok(state.cell.left >= state.box.left - 1 && state.cell.right <= state.box.right + 1, `the cell is inside the box sideways: ${JSON.stringify(state)}`);
    assert.ok(state.rows < 80, `only the rows in view are drawn: ${state.rows}`);
  });

  await t.test('f: a focused cell scrolled far out of the window stays drawn and focused', async () => {
    await open(b, base);
    await b.evaluate(`${cell('long-grid', 1, 2)}.scrollIntoView({block: 'center'})`);
    await focusCell(b, 'long-grid', 1, 2);
    const before = await focused(b);
    assert.equal(before.role, 'gridcell');
    assert.ok(before.id, 'the cell has an id');
    await b.evaluate(`document.getElementById('long-grid-grid').scrollTop = 180000`);
    await frames(b);
    await frames(b);
    const state = await b.evaluate(`(() => ({
      same: document.activeElement.id === ${JSON.stringify(before.id)},
      connected: !!document.getElementById(${JSON.stringify(before.id)}),
      tag: document.activeElement.tagName,
      scrollTop: document.getElementById('long-grid-grid').scrollTop,
      rows: document.querySelectorAll('#long-grid [role=row]').length,
      first: document.querySelector('#long-grid .klar-data-grid__body [role=row]')?.getAttribute('aria-rowindex') }))()`);
    assert.ok(state.scrollTop > 100000, `the box scrolled: ${JSON.stringify(state)}`);
    assert.equal(state.connected, true, `the focused cell is still drawn: ${JSON.stringify(state)}`);
    assert.equal(state.same, true, `the cell still has focus: ${JSON.stringify(state)}`);
    assert.ok(state.rows < 80, `still only a window of rows: ${state.rows}`);
  });

  await t.test('g: no console errors', async () => {
    // The static server has no /__playground endpoint: its 404s are expected, nothing else is.
    const errors = b.errors.filter(e => !String(e.url || '').includes('/__playground/'));
    assert.deepEqual(errors, [], JSON.stringify(errors, null, 2));
  });
});
