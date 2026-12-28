// Klar.DataGrid in a real browser, with real key events (CDP): one Tab stop, the arrows,
// editing (Enter, typing, Escape), a text that is not valid, a choice column with its
// datalist, and a long (virtual) grid: Mod+End reaches the last row and keeps the cell in
// view, a focused cell survives scrolling its row out of the window and a mouse-wheel scroll
// that moves the window of drawn rows (also while it is edited), and a key that moves to a
// cell below the bottom of the page scrolls the page to it. The focus is held by
// the clipboard box (a hidden textarea) inside the focused cell: copy and paste go through it.
// The fill handle is dragged with a mouse and with a finger (touch emulation), and Escape
// cancels its drag. Mod+A, Shift+Space and Mod+Space select with the focus kept, Enter
// moves inside a range, and a range drag near the bottom of the long grid scrolls it.
// The journal: its pinned first column stays in view while the grid scrolls sideways
// (moving in it keeps the scroll, a focused pinned cell is on top), and a serverChoice
// code committed with a fast Enter settles when the pretend server answers. Its Remove column
// (onRemove) is pinned to the end while it scrolls sideways (a data cell focused beside it
// scrolls clear of it), and a range that ends in it (Shift+End) has a fill handle on its
// last column of data, which fills by drag.
// The totals grid (virtual, SKU pinned, a footer of totals): the footer stays at the bottom
// of the box with no row drawn over it, the arrows, Mod+End, Home and End go into and along it
// and ArrowUp back, a footer cell holds no Tab stop; the pinned cells (header, body, footer)
// stay at the start while it scrolls sideways, and under 480px they scroll with the rest.
// A serverChoice cell opened with Enter, searched ("Searching…", "No matches", the answer in
// its datalist) and picked with the keyboard. Mod+Enter and Mod+Shift+Enter reach the page
// unprevented (a save shortcut), on a cell and while editing. Keys sent without a pause, on a
// page that draws late, land in the cells they are for: 19, Enter, 46 fills two cells, and so
// does 19, Tab, 46, with no digit in a field outside the grid. A key right after a paste or a
// cut does what it does with a pause before it.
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
// The focused cell: the active element, or the cell around the clipboard box that has the focus.
const focused = b => b.evaluate(`(() => {
  const active = document.activeElement;
  const e = active.classList.contains('klar-data-grid__clipboard') ? active.closest('[role=gridcell]') : active;
  const row = e.closest('[role=row]');
  return { tag: active.tagName, id: e.id, role: e.getAttribute('role'), row: row && row.getAttribute('aria-rowindex'),
           column: e.getAttribute('aria-colindex'), text: (e.textContent || '').trim().slice(0, 40) };
})()`);
const status = grid => `document.querySelector('#${grid} .klar-data-grid__status').textContent`;
// A key with an editing command, as the browser runs it for Ctrl+C, Ctrl+X and Ctrl+V.
async function command(b, key, code, name) {
  await b.send('Input.dispatchKeyEvent', { type: 'keyDown', key, modifiers: ctrl, windowsVirtualKeyCode: code, commands: [name] });
  await b.send('Input.dispatchKeyEvent', { type: 'keyUp', key, modifiers: ctrl, windowsVirtualKeyCode: code });
  await frames(b);
}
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

test('the data grid in a real browser', { timeout: 360000 }, async t => {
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
    assert.equal(first.tag, 'TEXTAREA', 'the clipboard box in the cell has the focus');
    assert.equal(await b.evaluate('!!document.activeElement.closest("#price-list-grid")'), true, 'the cell is in the price grid');
    assert.equal(await b.evaluate('document.querySelectorAll("#price-list-grid [tabindex=\\"0\\"]").length'), 1, 'one Tab stop');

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
      const e = document.activeElement.closest('[role=gridcell]') || document.activeElement;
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
      same: document.activeElement.closest('[role=gridcell]')?.id === ${JSON.stringify(before.id)},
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

  // The window of drawn rows moves 16 rows at a time; a move must not take the rows that stay
  // out of the page and put them back (a row taken out loses the focus of its cell).
  async function wheel(b, grid, deltaY) {
    const at = await b.evaluate(`(() => { const r = document.getElementById('${grid}-grid').getBoundingClientRect();
      return { x: Math.round(r.left + r.width / 2), y: Math.round(r.top + r.height / 2) }; })()`);
    await b.send('Input.dispatchMouseEvent', { type: 'mouseWheel', x: at.x, y: at.y, deltaX: 0, deltaY });
    // a wheel scroll may be animated: wait until the box stops moving
    let last = -1;
    for (let i = 0; i < 40; i++) {
      await frames(b);
      const now = await b.evaluate(`document.getElementById('${grid}-grid').scrollTop`);
      if (now === last) break;
      last = now;
    }
    await frames(b);
  }
  const inGrid = (grid, id) => `(() => ({
    tag: document.activeElement.tagName,
    inGrid: !!document.activeElement.closest('#${grid}'),
    same: document.activeElement.closest('[role=gridcell]')?.id === ${JSON.stringify(id)},
    scrollTop: document.getElementById('${grid}-grid').scrollTop,
    first: document.querySelector('#${grid} .klar-data-grid__body [role=row]')?.getAttribute('aria-rowindex') }))()`;

  await t.test('j: a mouse-wheel scroll of the long grid keeps the focus in the focused cell', async () => {
    await open(b, base);
    await b.evaluate(`document.getElementById('long-grid').scrollIntoView({block: 'start'})`);
    await frames(b);
    // a row a little down, still in view after the window has moved 16 rows
    await b.evaluate(`document.getElementById('long-grid-grid').scrollTop = 26 * 36`);
    await frames(b);
    await frames(b);
    await focusCell(b, 'long-grid', 30, 2);
    const before = await focused(b);
    assert.equal(before.role, 'gridcell', JSON.stringify(before));
    assert.equal(before.row, '31');
    const top = await b.evaluate(`document.getElementById('long-grid-grid').scrollTop`);
    // more than 16 rows down: the first drawn row moves from 16 to 32 or further
    await wheel(b, 'long-grid', 20 * 36);
    const down = await b.evaluate(inGrid('long-grid', before.id));
    assert.ok(down.scrollTop >= top + 16 * 36, `the box scrolled more than 16 rows: ${JSON.stringify({ top, down })}`);
    assert.notEqual(down.tag, 'BODY', `focus did not fall to BODY: ${JSON.stringify(down)}`);
    assert.equal(down.same, true, `the cell keeps the focus: ${JSON.stringify(down)}`);
    // and back up past it: the pinned row joins the window again
    await wheel(b, 'long-grid', -30 * 36);
    const up = await b.evaluate(inGrid('long-grid', before.id));
    assert.equal(up.same, true, `the cell keeps the focus after scrolling back: ${JSON.stringify(up)}`);
    await press(b, 'ArrowDown');
    const next = await focused(b);
    assert.equal(next.role, 'gridcell', `the arrow still moves: ${JSON.stringify(next)}`);
    assert.equal(next.row, '32', 'ArrowDown moved one row');
  });

  await t.test('k: a cell being edited keeps its text box through a wheel scroll', async () => {
    await open(b, base);
    await b.evaluate(`document.getElementById('long-grid').scrollIntoView({block: 'start'})`);
    await b.evaluate(`document.getElementById('long-grid-grid').scrollTop = 26 * 36`);
    await frames(b);
    await frames(b);
    await focusCell(b, 'long-grid', 30, 2);
    await press(b, 'Enter');
    assert.equal(await b.evaluate('document.activeElement.tagName'), 'INPUT', 'Enter opens a text box');
    await wheel(b, 'long-grid', 20 * 36);
    assert.equal(await b.evaluate('document.activeElement.tagName'), 'INPUT', 'the text box keeps the focus');
    await b.send('Input.insertText', { text: ' plus' });
    await frames(b);
    await press(b, 'Escape');
    const now = await focused(b);
    assert.equal(now.role, 'gridcell', `Escape leaves the focus on the cell: ${JSON.stringify(now)}`);
    assert.equal(now.row, '31');
  });

  await t.test('m: a real double click on a cell of another chunk of rows starts editing it', async () => {
    // the focused row's chunk has its own place in the body: a click in another chunk moves
    // chunks, and the second click of the double click must still reach the cell. Moving
    // chunks draws the cell anew: when that draw comes between the second press and its
    // release the browser sends no dblclick, and the second press must start the edit.
    for (const drawBeforeRelease of [false, true]) {
      await open(b, base);
      await b.evaluate(`document.getElementById('long-grid').scrollIntoView({block: 'start'})`);
      await frames(b);
      await focusCell(b, 'long-grid', 1, 2);
      await b.evaluate(`document.getElementById('long-grid-grid').scrollTop = 10 * 36`);
      await frames(b);
      await frames(b);
      const at = await b.evaluate(`(() => { const r = ${cell('long-grid', 20, 2)}.getBoundingClientRect();
        return { x: Math.round(r.left + r.width / 2), y: Math.round(r.top + r.height / 2) }; })()`);
      for (const clickCount of [1, 2]) {
        await b.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...at, button: 'left', clickCount });
        if (drawBeforeRelease && clickCount === 2) await frames(b);
        await b.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...at, button: 'left', clickCount });
      }
      await frames(b);
      const state = await b.evaluate(`(() => ({ tag: document.activeElement.tagName,
        row: document.activeElement.closest('[role=row]')?.getAttribute('aria-rowindex') }))()`);
      assert.deepEqual(state, { tag: 'INPUT', row: '21' }, `draw before release ${drawBeforeRelease}: ${JSON.stringify(state)}`);
      await press(b, 'Escape');
    }
  });

  await t.test('l: a key that moves to a cell below the page scrolls the page to it', async () => {
    await open(b, base);
    for (const [grid, row] of [['price-list-grid', 1], ['long-grid', 1]]) {
      await focusCell(b, grid, row, 2);
      // the box runs below the bottom of the page: the focused row is the last one in view
      // (the site scrolls in its main element, not the window)
      await b.evaluate(`(() => {
        const e = ${cell(grid, row, 2)};
        let scroller = e.parentElement;
        while (scroller && !(/(auto|scroll)/.test(getComputedStyle(scroller).overflowY) && scroller.scrollHeight > scroller.clientHeight && !scroller.matches('[role=grid]'))) scroller = scroller.parentElement;
        (scroller || document.scrollingElement).scrollTop += e.getBoundingClientRect().bottom - window.innerHeight + 2;
      })()`);
      await frames(b);
      await press(b, 'ArrowDown');
      await press(b, 'ArrowDown');
      const state = await b.evaluate(`(() => {
        const e = document.activeElement.closest('[role=gridcell]');
        const r = e.getBoundingClientRect();
        return { row: e.closest('[role=row]').getAttribute('aria-rowindex'), top: r.top, bottom: r.bottom, height: window.innerHeight };
      })()`);
      assert.equal(state.row, String(row + 3), `${grid}: two rows down: ${JSON.stringify(state)}`);
      assert.ok(state.bottom <= state.height + 1 && state.top >= 0, `${grid}: the cell is in the page's view: ${JSON.stringify(state)}`);
    }
  });

  await t.test('h: copy a range, paste it elsewhere, undo the paste', async () => {
    await open(b, base);
    await focusCell(b, 'price-list-grid', 1, 2);
    const names = await b.evaluate(`[1, 2, 3, 4].map(r => document.querySelector('#price-list-grid [role=row][aria-rowindex="' + (r + 1) + '"] [role=gridcell][aria-colindex="2"]').firstChild.textContent)`);
    await press(b, 'ArrowDown', 8);
    const box = await b.evaluate(`(() => { const t = document.activeElement; return { cls: t.className.trim(), value: t.value, label: t.getAttribute('aria-label'), start: t.selectionStart, end: t.selectionEnd }; })()`);
    assert.equal(box.cls, 'klar-data-grid__clipboard', JSON.stringify(box));
    // between copies the box holds only the focused cell (short for a screen reader, and the
    // range is not formatted on every view); its name says how many cells are selected
    assert.equal(box.value, names[1], 'the box holds the focused cell');
    assert.match(box.label, /, 2 cells selected$/, JSON.stringify(box));
    // What the copy takes is the box's selection when the copy event comes: the copy key
    // puts the range there first, drawn at once (its handler stops propagation).
    await b.evaluate(`window.__copied = null; document.addEventListener('copy', e => {
      const t = e.target; window.__copied = t.value.slice(t.selectionStart, t.selectionEnd);
    }, { capture: true, once: true })`);
    await command(b, 'c', 67, 'copy');
    assert.equal(await b.evaluate('window.__copied'), `${names[0]}\n${names[1]}`, 'the copy takes the range as rows of text');
    assert.match(await b.evaluate(status('price-list-grid')), /Copied 2 cells/);
    assert.equal(await b.evaluate('document.activeElement.value'), names[1], 'after the copy the box holds the focused cell again');
    await press(b, 'Escape');
    await press(b, 'ArrowDown');
    await command(b, 'v', 86, 'paste');
    const pasted = await b.evaluate(`[3, 4].map(r => document.querySelector('#price-list-grid [role=row][aria-rowindex="' + (r + 1) + '"] [role=gridcell][aria-colindex="2"]').firstChild.textContent)`);
    assert.deepEqual(pasted, [names[0], names[1]], `rows 3 and 4 hold the copied names: ${JSON.stringify({ names, pasted })}`);
    assert.match(await b.evaluate(status('price-list-grid')), /Pasted 2 cells/);
    const after = await b.evaluate(`(() => { const t = document.activeElement; return { cls: t.className.trim(), value: t.value, start: t.selectionStart, end: t.selectionEnd }; })()`);
    assert.equal(after.cls, 'klar-data-grid__clipboard', 'the box keeps the focus after the paste');
    assert.equal(after.value, names[0], 'the box holds the cell again, not the pasted text');
    assert.deepEqual([after.start, after.end], [0, after.value.length], 'and has it selected again');
    await press(b, 'z', ctrl);
    const undone = await b.evaluate(`[3, 4].map(r => document.querySelector('#price-list-grid [role=row][aria-rowindex="' + (r + 1) + '"] [role=gridcell][aria-colindex="2"]').firstChild.textContent)`);
    assert.deepEqual(undone, [names[2], names[3]], 'one undo takes the whole paste back');
  });

  await t.test('i: a pasted block from a spreadsheet is checked like typed text', async () => {
    await open(b, base);
    await focusCell(b, 'price-list-grid', 1, 3);
    // A stand-in for a paste from another application: the input event the browser sends.
    // A spreadsheet ends its rows with \r\n, but a textarea keeps line breaks as \n (setting
    // `value` turns \r\n into \n), so the grid reads '12.50\tabc\n' here; the \r\n of a real
    // paste is read by Klar.Internal.Tsv and covered by the elm-test paste tests.
    // JSON.stringify writes the escapes into the page's script: a raw line break inside
    // its quotes would be a SyntaxError.
    await b.evaluate(`(() => {
      const t = document.activeElement;
      t.value = ${JSON.stringify('12.50\tabc\r\n')};
      t.dispatchEvent(new InputEvent('input', { inputType: 'insertFromPaste', bubbles: true }));
    })()`);
    await frames(b);
    const state = await b.evaluate(`(() => {
      const price = ${cell('price-list-grid', 1, 3)};
      const stock = ${cell('price-list-grid', 1, 4)};
      return { price: price.firstChild.textContent, priceChanged: price.classList.contains('klar-data-grid__cell--changed'),
               stock: stock.firstChild.textContent, invalid: stock.getAttribute('aria-invalid'), focus: document.activeElement.className.trim() };
    })()`);
    assert.deepEqual(state, { price: '12.50', priceChanged: true, stock: 'abc', invalid: 'true', focus: 'klar-data-grid__clipboard' }, JSON.stringify(state));
    assert.match(await b.evaluate(status('price-list-grid')), /Pasted 2 cells/);
  });

  await t.test('n: the fill handle fills by mouse and by finger; Escape cancels', async () => {
    await open(b, base);
    const handle = `document.querySelector('#price-list-grid .klar-data-grid__fill-handle')`;
    const name = row => b.evaluate(`${cell('price-list-grid', row, 2)}.firstChild.textContent`);
    const center = expression => b.evaluate(`(() => { const r = ${expression}.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
    const mouse = (type, at, buttons) => b.send('Input.dispatchMouseEvent', { type, x: at.x, y: at.y, button: type === 'mouseMoved' && !buttons ? 'none' : 'left', buttons, clickCount: 1 });
    const outlined = () => b.evaluate(`document.querySelectorAll('#price-list-grid .klar-data-grid__fill-target').length`);
    await b.evaluate(`${cell('price-list-grid', 1, 2)}.scrollIntoView({ block: 'center' })`);
    await focusCell(b, 'price-list-grid', 1, 2);
    const drawn = await b.evaluate(`(() => { const h = ${handle}; const c = ${cell('price-list-grid', 1, 2)};
      return { inCell: c.contains(h), hidden: h.getAttribute('aria-hidden'), tab: h.tabIndex, touch: getComputedStyle(h).touchAction,
               right: Math.round(c.getBoundingClientRect().right - h.getBoundingClientRect().right), bottom: Math.round(c.getBoundingClientRect().bottom - h.getBoundingClientRect().bottom) }; })()`);
    assert.deepEqual([drawn.inCell, drawn.hidden, drawn.tab, drawn.touch], [true, 'true', -1, 'none'], `in the focused cell, aria-hidden, no Tab stop, no scrolling: ${JSON.stringify(drawn)}`);
    assert.ok(drawn.right <= 1 && drawn.bottom <= 1, `in the cell's corner: ${JSON.stringify(drawn)}`);
    const names = [await name(1), await name(2), await name(3)];
    const to = await center(cell('price-list-grid', 3, 2));

    // a mouse: press the handle, move to row 3, let go
    const from = await center(handle);
    await mouse('mouseMoved', from, 0);
    await mouse('mousePressed', from, 1);
    await frames(b);
    await mouse('mouseMoved', { x: from.x, y: (from.y + to.y) / 2 }, 1);
    await mouse('mouseMoved', to, 1);
    await frames(b);
    assert.equal(await outlined(), 2, 'the two cells it will fill are outlined');
    assert.equal(await b.evaluate('document.activeElement.className.trim()'), 'klar-data-grid__clipboard', 'the clipboard box keeps the focus');
    await mouse('mouseReleased', to, 0);
    await frames(b);
    assert.deepEqual([await name(2), await name(3)], [names[0], names[0]], 'rows 2 and 3 take the name of row 1');
    assert.match(await b.evaluate(status('price-list-grid')), /Filled 2 cells/);
    assert.equal(await b.evaluate(`document.querySelectorAll('#price-list-grid [aria-selected=true]').length`), 3, 'the range covers the source and the filled cells');
    await press(b, 'z', ctrl);
    assert.deepEqual([await name(2), await name(3)], [names[1], names[2]], 'one undo takes the fill back');

    // Escape during the drag cancels it
    await press(b, 'Escape');
    await focusCell(b, 'price-list-grid', 1, 2);
    const again = await center(handle);
    await mouse('mouseMoved', again, 0);
    await mouse('mousePressed', again, 1);
    await frames(b);
    await mouse('mouseMoved', to, 1);
    await frames(b);
    await press(b, 'Escape');
    await mouse('mouseReleased', to, 0);
    await frames(b);
    assert.equal(await name(3), names[2], 'nothing is filled after Escape');
    assert.equal(await outlined(), 0, 'and the outline is gone');

    // a finger: the handle holds the pointer (implicit capture), the cell comes from geometry
    await b.send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 });
    try {
      await focusCell(b, 'price-list-grid', 1, 2);
      const touch = await center(handle);
      await b.send('Input.dispatchTouchEvent', { type: 'touchStart', touchPoints: [{ x: touch.x, y: touch.y }] });
      await frames(b);
      await b.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x: touch.x, y: (touch.y + to.y) / 2 }] });
      await b.send('Input.dispatchTouchEvent', { type: 'touchMove', touchPoints: [{ x: to.x, y: to.y }] });
      await frames(b);
      assert.equal(await outlined(), 2, 'a finger outlines the cells too');
      await b.send('Input.dispatchTouchEvent', { type: 'touchEnd', touchPoints: [] });
      await frames(b);
      assert.deepEqual([await name(2), await name(3)], [names[0], names[0]], 'a finger fills down');
      await press(b, 'z', ctrl);
    } finally {
      await b.send('Emulation.setTouchEmulationEnabled', { enabled: false });
    }
  });

  await t.test('o: Mod+A, Shift+Space and Mod+Space keep the focus; Enter moves inside a range', async () => {
    await open(b, base);
    const shift = 8;
    const selected = () => b.evaluate(`document.querySelectorAll('#price-list-grid [role=gridcell][aria-selected=true]').length`);
    // the body's cells: Mod+A selects them, not the footer totals
    const cells = await b.evaluate(`document.querySelectorAll('#price-list-grid .klar-data-grid__body [role=gridcell]').length`);
    const rows = await b.evaluate(`document.querySelectorAll('#price-list-grid .klar-data-grid__body [role=row]').length`);
    const columns = await b.evaluate(`document.querySelectorAll('#price-list-grid [role=columnheader]').length`);
    await b.evaluate(`${cell('price-list-grid', 2, 2)}.scrollIntoView({ block: 'center' })`);
    await focusCell(b, 'price-list-grid', 2, 2);
    const place = async () => { const f = await focused(b); return [f.tag, f.row, f.column]; };
    assert.deepEqual(await place(), ['TEXTAREA', '3', '2']);

    await press(b, 'a', ctrl);
    assert.deepEqual(await place(), ['TEXTAREA', '3', '2'], 'Mod+A keeps the focus on its cell');
    assert.equal(await selected(), cells, 'every cell is selected');
    assert.match(await b.evaluate(status('price-list-grid')), new RegExp(`${cells} cells selected`));
    await press(b, 'Escape');
    assert.equal(await selected(), 0, 'Escape ends the range');

    await press(b, ' ', shift);
    assert.deepEqual(await place(), ['TEXTAREA', '3', '2'], 'Shift+Space keeps the focus');
    assert.equal(await selected(), columns, 'Shift+Space selects the row');
    await press(b, 'Escape');
    await press(b, ' ', ctrl);
    assert.deepEqual(await place(), ['TEXTAREA', '3', '2'], 'Mod+Space keeps the focus');
    assert.equal(await selected(), rows, 'Mod+Space selects the column');
    await press(b, 'Escape');

    await press(b, 'ArrowDown', shift);
    assert.deepEqual(await place(), ['TEXTAREA', '4', '2']);
    await press(b, 'Enter');
    assert.deepEqual(await place(), ['TEXTAREA', '3', '2'], 'Enter in a range wraps to its first cell and edits nothing');
    await press(b, 'Enter');
    assert.deepEqual(await place(), ['TEXTAREA', '4', '2'], 'Enter goes down the range');
    assert.equal(await selected(), 2, 'the range stays');
    await press(b, 'Escape');
    await press(b, 'Enter');
    assert.equal(await b.evaluate('document.activeElement.tagName'), 'INPUT', 'without a range Enter edits');
    await press(b, 'Escape');
  });

  await t.test('p: a mouse drag held near the bottom of the long grid scrolls it and grows the range', async () => {
    await open(b, base);
    await b.evaluate(`document.getElementById('long-grid-grid').scrollIntoView({ block: 'center' })`);
    await b.evaluate(`document.getElementById('long-grid-grid').scrollTop = 0`);
    await frames(b);
    const at = await b.evaluate(`(() => { const r = ${cell('long-grid', 1, 2)}.getBoundingClientRect(); const box = document.getElementById('long-grid-grid').getBoundingClientRect();
      return { x: r.x + r.width / 2, y: r.y + r.height / 2, bottom: box.bottom }; })()`);
    const mouse = (type, x, y, buttons) => b.send('Input.dispatchMouseEvent', { type, x, y, button: type === 'mouseMoved' && !buttons ? 'none' : 'left', buttons, clickCount: 1 });
    await mouse('mouseMoved', at.x, at.y, 0);
    await mouse('mousePressed', at.x, at.y, 1);
    await frames(b);
    for (let i = 0; i < 30; i++) {
      await mouse('mouseMoved', at.x, at.bottom - 20 - (i % 2), 1);
      await frames(b);
    }
    const state = await b.evaluate(`(() => ({
      scrollTop: document.getElementById('long-grid-grid').scrollTop,
      under: document.elementFromPoint(${at.x}, ${at.bottom - 20})?.className,
      last: Math.max(...[...document.querySelectorAll('#long-grid [role=gridcell][aria-selected=true]')].map(c => Number(c.closest('[role=row]').getAttribute('aria-rowindex')))) }))()`);
    await mouse('mouseReleased', at.x, at.bottom - 20, 0);
    await frames(b);
    assert.ok(state.scrollTop > 100, `the grid scrolled: ${JSON.stringify(state)}`);
    assert.ok(state.last > 15, `the range grew past the rows first in view: ${JSON.stringify(state)}`);
    await press(b, 'Escape');
  });

  // The journal: its first column (Line) is pinned, Account is a serverChoice column.
  const journal = `document.getElementById('journal-grid-grid')`;
  async function openJournal() {
    await open(b, base);
    await b.wait('!!document.querySelector("#journal-grid [role=gridcell]")', 'the journal');
    await b.evaluate(`document.getElementById('journal-grid').scrollIntoView({ block: 'center' })`);
    // narrow enough to scroll sideways, wider than the 480px below which nothing is
    // pinned (the gallery's stage, beside the playground panel, can be narrower)
    await b.evaluate(`document.getElementById('journal-grid').style.width = '560px'`);
    await frames(b);
  }
  const box = (row, column) => b.evaluate(`(() => { const r = ${cell('journal-grid', row, column)}.getBoundingClientRect(); return { left: r.left, right: r.right, top: r.top, bottom: r.bottom }; })()`);

  await t.test('q: the pinned first column stays in view while the grid scrolls sideways, and moving in it keeps the scroll', async () => {
    await openJournal();
    assert.ok(await b.evaluate(`${journal}.scrollWidth - ${journal}.clientWidth > 100`), 'the journal scrolls sideways');
    assert.equal(await b.evaluate(`${cell('journal-grid', 1, 1)}.classList.contains('klar-data-grid__cell--pinned')`), true, 'Line is pinned');
    await focusCell(b, 'journal-grid', 1, 1);
    await b.evaluate(`${journal}.scrollLeft = ${journal}.scrollWidth`);
    await frames(b);
    const scrolled = await b.evaluate(`${journal}.scrollLeft`);
    assert.ok(scrolled > 100, `scrolled to the right: ${scrolled}`);
    const left = await b.evaluate(`${journal}.getBoundingClientRect().left`);
    const pin = await box(1, 1);
    assert.ok(Math.abs(pin.left - left) <= 2, `the pinned cell stays at the left edge: ${JSON.stringify({ pin, left })}`);

    await press(b, 'ArrowDown');
    await press(b, 'ArrowDown');
    const now = await focused(b);
    assert.deepEqual([now.row, now.column], ['4', '1'], `the focus moved down the pinned column: ${JSON.stringify(now)}`);
    assert.ok(Math.abs(await b.evaluate(`${journal}.scrollLeft`) - scrolled) <= 1, 'moving in the pinned column keeps the sideways scroll');
    const below = await box(3, 1);
    assert.ok(Math.abs(below.left - left) <= 2, `the focused pinned cell is at the left edge: ${JSON.stringify(below)}`);

    // ArrowRight goes to Account, which scrolls into view beside the pin, not under it
    await press(b, 'ArrowRight');
    const account = await box(3, 2);
    const pinNow = await box(3, 1);
    assert.equal((await focused(b)).column, '2');
    assert.ok(account.left >= pinNow.right - 1, `Account is beside the pin: ${JSON.stringify({ account, pinNow })}`);
  });

  await t.test('r: a focused pinned cell is drawn above the cells around it', async () => {
    await openJournal();
    await focusCell(b, 'journal-grid', 2, 1);
    await b.evaluate(`${journal}.scrollLeft = ${journal}.scrollWidth`);
    await frames(b);
    const state = await b.evaluate(`(() => {
      const focusedCell = ${cell('journal-grid', 2, 1)};
      const other = ${cell('journal-grid', 3, 1)};
      const scrolledCell = ${cell('journal-grid', 2, 4)};
      const r = focusedCell.getBoundingClientRect();
      const top = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
      return {
        top: top && top.closest('[role=gridcell]') === focusedCell,
        focused: Number(getComputedStyle(focusedCell).zIndex),
        other: Number(getComputedStyle(other).zIndex),
        scrolled: getComputedStyle(scrolledCell).zIndex,
        within: focusedCell.matches(':focus-within')
      };
    })()`);
    assert.equal(state.within, true, JSON.stringify(state));
    assert.equal(state.top, true, `the focused pinned cell is on top at its middle: ${JSON.stringify(state)}`);
    assert.ok(state.focused > state.other, `above the other pinned cells: ${JSON.stringify(state)}`);
  });

  // the 560px journal runs past the gallery's stage, under the playground panel beside it:
  // the panel is hidden, so what is on top at a point is the grid's
  const uncover = async () => {
    await b.evaluate(`document.querySelectorAll('.playground-panel').forEach(p => { p.style.visibility = 'hidden'; })`);
    await frames(b);
  };

  await t.test('x: the Remove column is pinned to the end while the grid scrolls sideways; a cell focused beside it is not under it', async () => {
    await openJournal();
    await uncover();
    const last = Number(await b.evaluate(`${journal}.getAttribute('aria-colcount')`));
    const remove = row => b.evaluate(`(() => { const c = ${cell('journal-grid', row, last)}; const r = c.getBoundingClientRect(); const g = ${journal};
      const top = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
      return { pinned: c.classList.contains('klar-data-grid__cell--pinned-end'), button: !!c.querySelector('.klar-data-grid__remove'),
               left: r.left, right: r.right, edge: g.getBoundingClientRect().left + g.clientLeft + g.clientWidth, onTop: !!top && top.closest('[role=gridcell]') === c }; })()`);
    assert.ok(await b.evaluate(`${journal}.scrollWidth - ${journal}.clientWidth > 100`), 'the journal scrolls sideways');
    for (const scroll of [0, 150, 100000]) {
      await b.evaluate(`${journal}.scrollLeft = ${scroll}`);
      await frames(b);
      const at = await remove(1);
      assert.ok(at.pinned && at.button, `a Remove cell, pinned to the end: ${JSON.stringify(at)}`);
      assert.ok(Math.abs(at.right - at.edge) <= 2, `at the right edge of the box (scrollLeft ${scroll}): ${JSON.stringify(at)}`);
      assert.ok(at.onTop, `drawn over the cells scrolled under it (scrollLeft ${scroll}): ${JSON.stringify(at)}`);
    }
    const header = await b.evaluate(`(() => { const h = document.querySelector('#journal-grid [role=columnheader][aria-colindex="${last}"]'); return h.classList.contains('klar-data-grid__cell--pinned-end') && getComputedStyle(h).position; })()`);
    assert.equal(header, 'sticky', 'its header sticks too');

    // the last column of data, focused from the start, scrolls into view beside the Remove column
    await b.evaluate(`${journal}.scrollLeft = 0`);
    await focusCell(b, 'journal-grid', 1, 3);
    const column = () => b.evaluate(`document.activeElement.closest('[role=gridcell]').getAttribute('aria-colindex')`);
    await press(b, 'End');
    assert.equal(await column(), String(last), 'End reaches the Remove cell');
    await press(b, 'ArrowLeft');
    assert.equal(await column(), String(last - 1));
    const beside = await b.evaluate(`${cell('journal-grid', 1, last - 1)}.getBoundingClientRect().right`);
    const pin = await remove(1);
    assert.ok(beside <= pin.left + 1, `the last data cell is beside the Remove column, not under it: ${JSON.stringify({ beside, pin })}`);
  });

  await t.test('y: a range that ends in the Remove column has a fill handle on its last column of data', async () => {
    await openJournal();
    await uncover();
    const last = Number(await b.evaluate(`${journal}.getAttribute('aria-colcount')`));
    const handle = `document.querySelector('#journal-grid .klar-data-grid__fill-handle')`;
    await focusCell(b, 'journal-grid', 1, 3);
    await press(b, 'End', 8);
    assert.equal(await b.evaluate(`document.activeElement.closest('[role=gridcell]').getAttribute('aria-colindex')`), String(last), 'Shift+End ends the range in the Remove column');
    // the focused Remove cell is pinned, so it is in view without a scroll: scroll to the range's end
    await b.evaluate(`${journal}.scrollLeft = ${journal}.scrollWidth`);
    await b.evaluate(`${cell('journal-grid', 2, last - 1)}.scrollIntoView({ block: 'center', inline: 'nearest' })`);
    await frames(b);
    const drawn = await b.evaluate(`(() => { const h = ${handle}; if (!h) return null; const c = h.closest('[role=gridcell]'); const r = h.getBoundingClientRect();
      const top = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2);
      return { column: c.getAttribute('aria-colindex'), row: c.closest('[role=row]').getAttribute('aria-rowindex'), onTop: top === h, top: top && top.className, x: r.left + r.width / 2, y: r.top + r.height / 2 }; })()`);
    assert.ok(drawn, 'a fill handle is drawn');
    assert.deepEqual([drawn.row, drawn.column], ['2', String(last - 1)], `on the last data cell of the range: ${JSON.stringify(drawn)}`);
    assert.ok(drawn.onTop, `not under the pinned Remove column: ${JSON.stringify(drawn)}`);

    // drag it one row down: the row's cells of data are filled, the Remove column is not
    const description = row => b.evaluate(`${cell('journal-grid', row, 3)}.firstChild.textContent`);
    const before = [await description(1), await description(2)];
    const to = await b.evaluate(`(() => { const r = ${cell('journal-grid', 2, last - 1)}.getBoundingClientRect(); return { x: r.left + r.width / 2, y: r.top + r.height / 2 }; })()`);
    const mouse = (type, at, buttons) => b.send('Input.dispatchMouseEvent', { type, x: at.x, y: at.y, button: type === 'mouseMoved' && !buttons ? 'none' : 'left', buttons, clickCount: 1 });
    await mouse('mouseMoved', drawn, 0);
    await mouse('mousePressed', drawn, 1);
    await frames(b);
    await mouse('mouseMoved', to, 1);
    await frames(b);
    assert.equal(await b.evaluate(`!!${cell('journal-grid', 2, last)}.querySelector('.klar-data-grid__fill-target')`), false, 'the Remove cell is not outlined');
    await mouse('mouseReleased', to, 0);
    await frames(b);
    assert.match(await b.evaluate(status('journal-grid')), /Filled/);
    assert.equal(await description(2), before[0], 'row 2 takes the description of row 1');
    await press(b, 'z', ctrl);
    assert.equal(await description(2), before[1], 'undo takes the fill back');
    await press(b, 'Escape');
  });

  await t.test('s: a serverChoice code typed and committed with a fast Enter settles when the answer comes', async () => {
    await openJournal();
    await b.evaluate(`${journal}.scrollLeft = 0`);
    await focusCell(b, 'journal-grid', 1, 2);
    await press(b, 'Enter');
    assert.equal(await b.evaluate('document.activeElement.tagName'), 'INPUT', 'Enter opens a text box');
    // typed and committed well inside the 300 ms pause: the grid searches the committed text
    await b.key('a', ctrl);
    await b.send('Input.insertText', { text: '1920' });
    await press(b, 'Enter');
    const after = await focused(b);
    assert.deepEqual([after.row, after.column], ['3', '2'], `Enter moved down: ${JSON.stringify(after)}`);
    // the pretend server answers after 400 ms
    await b.wait(`(() => { const c = ${cell('journal-grid', 1, 2)}; return c.getAttribute('aria-invalid') !== 'true' && !document.querySelector('#journal-grid .klar-data-grid__search-note')?.textContent; })()`, 'the committed code to settle on its answer');
    const settled = await b.evaluate(`(() => { const c = ${cell('journal-grid', 1, 2)}; return { text: c.textContent.trim(), changed: c.classList.contains('klar-data-grid__cell--changed'), invalid: c.getAttribute('aria-invalid') }; })()`);
    assert.equal(settled.changed, true, JSON.stringify(settled));
    assert.match(settled.text, /1920/, JSON.stringify(settled));
    assert.doesNotMatch(await b.evaluate(status('journal-grid')), /Choose one/, 'no problem in the status line');
  });

  // The totals grid: virtual, SKU pinned, a footer of totals (Avg price, Sum stock).
  const totals = `document.getElementById('totals-grid-grid')`;
  const foot = column => `document.getElementById('totals-grid_-_foot_-_${column}')`;
  async function openTotals(width = 560) {
    await open(b, base);
    await b.wait('!!document.querySelector("#totals-grid [role=gridcell]") && !!document.querySelector("#totals-grid .klar-data-grid__row--foot")', 'the totals grid');
    await b.evaluate(`document.getElementById('totals-grid').scrollIntoView({ block: 'center' })`);
    // narrow enough to scroll sideways; 560px keeps the pin (under 480px nothing is pinned)
    await b.evaluate(`document.getElementById('totals-grid').style.width = '${width}px'`);
    await frames(b);
  }
  const rect = expression => b.evaluate(`(() => { const r = (${expression}).getBoundingClientRect(); return { left: r.left, right: r.right, top: r.top, bottom: r.bottom }; })()`);
  // the box the rows show in: the grid less its scroll bars
  const inside = () => b.evaluate(`(() => { const g = ${totals}; const r = g.getBoundingClientRect();
    return { left: r.left + g.clientLeft, top: r.top + g.clientTop, right: r.left + g.clientLeft + g.clientWidth, bottom: r.top + g.clientTop + g.clientHeight }; })()`);

  await t.test('t: a virtual grid with totals: the footer stays at the bottom, the arrows go into it and back', async () => {
    await openTotals();
    assert.equal(await b.evaluate(`${totals}.getAttribute('aria-rowcount')`), '2002', 'the header, 2000 rows and the footer');
    assert.equal(await b.evaluate(`document.querySelector('#totals-grid .klar-data-grid__row--foot').getAttribute('aria-rowindex')`), '2002');
    assert.match(await b.evaluate(`${foot('stock')}.textContent`), /^Sum\s+\S/, 'the stock total says what it is');
    assert.match(await b.evaluate(`${foot('price')}.textContent`), /^Avg\s+\S/, 'the price total says what it is');
    // the footer is at the bottom of the box at the top of the list and in its middle
    for (const top of [0, 30000]) {
      await b.evaluate(`${totals}.scrollTop = ${top}`);
      await frames(b);
      const view = await inside();
      const f = await rect(foot('stock'));
      assert.ok(Math.abs(f.bottom - view.bottom) <= 2, `the footer is at the bottom of the box (scrollTop ${top}): ${JSON.stringify({ f, view })}`);
      const over = await b.evaluate(`(() => { const r = ${foot('stock')}.getBoundingClientRect(); const e = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2); return !!e && ${foot('stock')}.contains(e); })()`);
      assert.equal(over, true, `no row is drawn over the footer (scrollTop ${top})`);
    }
    await b.evaluate(`${totals}.scrollTop = 0`);
    await frames(b);

    // ArrowDown down the page: the focused cell is never under the footer
    await focusCell(b, 'totals-grid', 1, 2);
    for (let i = 0; i < 14; i++) {
      await press(b, 'ArrowDown');
      const c = await rect(`document.activeElement.closest('[role=gridcell]')`);
      const f = await rect(foot('name'));
      assert.ok(c.bottom <= f.top + 1, `row ${i + 3} is above the footer: ${JSON.stringify({ c, f })}`);
    }
    assert.deepEqual([(await focused(b)).row, (await focused(b)).column], ['16', '2']);

    // Mod+End goes to the footer; along it with the arrows, Home and End; no edit there
    await press(b, 'End', ctrl);
    await b.wait(`document.activeElement.closest('[role=row]')?.getAttribute('aria-rowindex') === '2002'`, 'the focus in the footer');
    let now = await focused(b);
    assert.equal(now.role, 'gridcell', JSON.stringify(now));
    assert.equal(now.id, 'totals-grid_-_foot_-_note', `Mod+End: the last footer cell: ${JSON.stringify(now)}`);
    await press(b, 'Home');
    assert.equal((await focused(b)).id, 'totals-grid_-_foot_-_sku', 'Home: the first footer cell');
    await press(b, 'ArrowRight');
    await press(b, 'ArrowRight');
    await press(b, 'ArrowRight');
    assert.equal((await focused(b)).id, 'totals-grid_-_foot_-_stock', 'ArrowRight along the footer');
    await press(b, 'ArrowLeft');
    assert.equal((await focused(b)).id, 'totals-grid_-_foot_-_price', 'ArrowLeft along the footer');
    const stock = await b.evaluate(`${foot('stock')}.textContent`);
    await press(b, 'Enter');
    assert.notEqual(await b.evaluate('document.activeElement.tagName'), 'INPUT', 'Enter edits nothing in the footer');
    assert.equal((await focused(b)).id, 'totals-grid_-_foot_-_price');
    const footCell = await rect(foot('price'));
    const view = await inside();
    assert.ok(footCell.bottom <= view.bottom + 2 && footCell.top >= view.top, `the focused footer cell is in the box: ${JSON.stringify({ footCell, view })}`);

    // ArrowUp goes back to the last row, which is drawn and above the footer
    await press(b, 'ArrowUp');
    await b.wait(`document.activeElement.closest('[role=row]')?.getAttribute('aria-rowindex') === '2001'`, 'the focus on the last row');
    now = await focused(b);
    assert.deepEqual([now.tag, now.column], ['TEXTAREA', '3'], `ArrowUp: the last row, same column: ${JSON.stringify(now)}`);
    const last = await rect(`document.activeElement.closest('[role=gridcell]')`);
    const f = await rect(foot('price'));
    assert.ok(last.bottom <= f.top + 1 && last.top >= view.top - 1, `the last row shows above the footer: ${JSON.stringify({ last, f, view })}`);
    // and ArrowDown from the last row reaches the footer again
    await press(b, 'ArrowDown');
    assert.equal((await focused(b)).id, 'totals-grid_-_foot_-_price', 'ArrowDown from the last row: the footer');

    // a footer cell holds no Tab stop: Tab leaves the grid, which keeps one Tab stop
    await press(b, 'Tab');
    assert.equal(await b.evaluate(`!!document.activeElement.closest('#totals-grid-grid')`), false, 'Tab from the footer leaves the grid');
    assert.equal(await b.evaluate(`document.querySelectorAll('#totals-grid-grid [tabindex="0"]').length`), 1, 'one Tab stop');
    assert.equal(await b.evaluate(`document.querySelectorAll('#totals-grid .klar-data-grid__row--foot [tabindex="0"]').length`), 0, 'not in the footer');
    assert.equal(await b.evaluate(`${foot('stock')}.textContent`), stock, 'the totals did not change');
  });

  await t.test('u: the pinned column of the virtual grid with totals stays at the start, with its header and footer cells', async () => {
    await openTotals();
    assert.ok(await b.evaluate(`${totals}.scrollWidth - ${totals}.clientWidth > 100`), 'the grid scrolls sideways');
    await b.evaluate(`${totals}.scrollTop = 30000`);
    await b.evaluate(`${totals}.scrollLeft = ${totals}.scrollWidth`);
    await frames(b);
    assert.ok(await b.evaluate(`${totals}.scrollLeft`) > 100, 'scrolled to the right');
    const view = await inside();
    const pinnedBody = await b.evaluate(`(() => {
      const rows = [...document.querySelectorAll('#totals-grid .klar-data-grid__body [role=row]')];
      const box = ${totals}.getBoundingClientRect();
      const shown = rows.map(r => r.querySelector('[aria-colindex="1"]')).filter(c => { const r = c.getBoundingClientRect(); return r.bottom > box.top + 40 && r.top < box.bottom - 50; });
      return shown.map(c => c.getBoundingClientRect().left);
    })()`);
    assert.ok(pinnedBody.length > 3, 'pinned body cells are in view');
    for (const left of pinnedBody) assert.ok(Math.abs(left - view.left) <= 2, `a pinned body cell stays at the start: ${JSON.stringify({ pinnedBody, view })}`);
    const head = await rect(`document.querySelector('#totals-grid [role=columnheader][aria-colindex="1"]')`);
    assert.ok(Math.abs(head.left - view.left) <= 2, `the pinned header stays at the start: ${JSON.stringify(head)}`);
    const pinFoot = await rect(foot('sku'));
    assert.ok(Math.abs(pinFoot.left - view.left) <= 2, `the pinned footer cell stays at the start: ${JSON.stringify(pinFoot)}`);
    assert.ok(Math.abs(pinFoot.bottom - view.bottom) <= 2, `and at the bottom: ${JSON.stringify({ pinFoot, view })}`);
    // the pinned footer cell is drawn over the pinned body cells scrolled under it
    const top = await b.evaluate(`(() => { const r = ${foot('sku')}.getBoundingClientRect(); const e = document.elementFromPoint(r.left + r.width / 2, r.top + r.height / 2); return !!e && ${foot('sku')}.contains(e); })()`);
    assert.equal(top, true, 'the pinned footer cell is on top');

    // a move to a scrolled column from the pin scrolls it clear of the pin
    const row = await b.evaluate(`(() => { const box = ${totals}.getBoundingClientRect(); return [...document.querySelectorAll('#totals-grid .klar-data-grid__body [role=row]')].find(r => r.getBoundingClientRect().top > box.top + 80).getAttribute('aria-rowindex'); })()`);
    await focusCell(b, 'totals-grid', Number(row) - 1, 1);
    await press(b, 'End');
    await press(b, 'Home');
    assert.equal((await focused(b)).column, '1');
    await press(b, 'ArrowRight');
    const pin = await rect(`document.activeElement.closest('[role=row]').querySelector('[aria-colindex="1"]')`);
    const product = await rect(`document.activeElement.closest('[role=gridcell]')`);
    assert.equal((await focused(b)).column, '2');
    assert.ok(product.left >= pin.right - 1, `Product is beside the pin, not under it: ${JSON.stringify({ pin, product })}`);
  });

  await t.test('v: in a grid under 480px wide the pinned column scrolls with the rest', async () => {
    await openTotals(400);
    assert.ok(await b.evaluate(`${totals}.scrollWidth - ${totals}.clientWidth > 100`), 'the grid scrolls sideways');
    await focusCell(b, 'totals-grid', 3, 4);
    await b.evaluate(`${totals}.scrollLeft = ${totals}.scrollWidth`);
    await frames(b);
    const view = await inside();
    const pin = await rect(cell('totals-grid', 3, 1));
    const pinFoot = await rect(foot('sku'));
    assert.ok(pin.right <= view.left + 1, `the pinned cell scrolled out at the start: ${JSON.stringify({ pin, view })}`);
    assert.ok(pinFoot.right <= view.left + 1, `so did its footer cell: ${JSON.stringify(pinFoot)}`);
    assert.equal(await b.evaluate(`getComputedStyle(${cell('totals-grid', 3, 1)}).position`), 'relative', 'not sticky');
    // Home goes to SKU and brings it back into view, whole
    await press(b, 'Home');
    assert.equal((await focused(b)).column, '1');
    const back = await rect(cell('totals-grid', 3, 1));
    assert.ok(back.left >= view.left - 1 && back.right <= view.right + 1, `SKU is in view again: ${JSON.stringify({ back, view })}`);
    // End: the last column is in view, nothing pinned covers the start of the box
    await press(b, 'End');
    const end = await rect(cell('totals-grid', 3, 6));
    assert.ok(end.left >= view.left - 1 && end.right <= view.right + 1, `the last column is in view: ${JSON.stringify({ end, view })}`);
    const atStart = await b.evaluate(`(() => { const g = ${totals}.getBoundingClientRect(); const c = ${cell('totals-grid', 3, 6)}.getBoundingClientRect(); const e = document.elementFromPoint(g.left + 20, c.top + c.height / 2); const x = e && e.closest('[role=gridcell]'); return x ? x.getAttribute('aria-colindex') : null; })()`);
    assert.notEqual(atStart, '1', 'the start of the row is not covered by the pinned cell');
  });

  await t.test('w: a serverChoice cell opened, searched and picked with the keyboard', async () => {
    await openJournal();
    await b.evaluate(`${journal}.scrollLeft = 0`);
    await focusCell(b, 'journal-grid', 2, 2);
    const old = await b.evaluate(`${cell('journal-grid', 2, 2)}.textContent.trim()`);
    await press(b, 'Enter');
    const box = await b.evaluate(`(() => { const e = document.activeElement; const list = e.getAttribute('list');
      return { tag: e.tagName, list, datalist: !!list && document.getElementById(list)?.tagName === 'DATALIST' }; })()`);
    assert.equal(box.tag, 'INPUT', 'Enter opens a text box');
    assert.equal(box.datalist, true, `the text box suggests from a datalist: ${JSON.stringify(box)}`);

    // a text no account has: "No matches", and Escape puts the account back
    await typeOver(b, 'zzqx');
    await b.wait(`/No matches/.test(${status('journal-grid')})`, '"No matches"');
    await press(b, 'Escape');
    assert.equal((await focused(b)).tag, 'TEXTAREA', 'Escape ends the edit');
    assert.equal(await b.evaluate(`${cell('journal-grid', 2, 2)}.textContent.trim()`), old, 'the account is back');

    // search: "Searching…" while the server is asked, then the answer is suggested
    await press(b, 'Enter');
    await typeOver(b, 'rent');
    await b.wait(`/Searching/.test(${status('journal-grid')})`, '"Searching…"');
    await b.wait(`[...(document.activeElement.list?.options || [])].some(o => o.value === '6300 Rent')`, 'the answer in the suggestions');
    assert.doesNotMatch(await b.evaluate(status('journal-grid')), /Searching/, 'the status line is done searching');
    // ArrowDown belongs to the suggestions: the text box stays open
    await press(b, 'ArrowDown');
    assert.equal(await b.evaluate('document.activeElement.tagName'), 'INPUT', 'ArrowDown keeps the text box open');
    // a pick from the suggestions writes its label into the box (headless Chrome draws no
    // suggestion list, so the label is written as the browser does), and Enter commits it
    await typeOver(b, '6300 Rent');
    await press(b, 'Enter');
    const after = await focused(b);
    assert.deepEqual([after.tag, after.row, after.column], ['TEXTAREA', '4', '2'], `Enter commits and moves down: ${JSON.stringify(after)}`);
    const picked = await b.evaluate(`(() => { const c = ${cell('journal-grid', 2, 2)}; return { text: c.textContent.trim(), changed: c.classList.contains('klar-data-grid__cell--changed'), invalid: c.getAttribute('aria-invalid') }; })()`);
    assert.match(picked.text, /^6300 Rent/, JSON.stringify(picked));
    assert.equal(picked.changed, true, JSON.stringify(picked));
    assert.notEqual(picked.invalid, 'true', `the picked account is valid: ${JSON.stringify(picked)}`);
    assert.doesNotMatch(await b.evaluate(status('journal-grid')), /Choose one|needs attention/, 'no problem in the status line');
    // a later search in another cell does not change the picked account
    await press(b, 'Enter');
    await typeOver(b, '19');
    await b.wait(`(document.activeElement.list?.options.length || 0) > 1`, 'suggestions for "19"');
    await press(b, 'Escape');
    assert.match(await b.evaluate(`${cell('journal-grid', 2, 2)}.textContent.trim()`), /^6300 Rent/, 'the picked account keeps its text');
    assert.notEqual(await b.evaluate(`${cell('journal-grid', 2, 2)}.getAttribute('aria-invalid')`), 'true', 'and stays valid');
  });

  await t.test('t: Mod+Enter and Mod+Shift+Enter are left to the page, on a cell and while editing', async () => {
    await open(b, base);
    // what the page (a Klar.Shortcut on the window) would see: the key, and whether a handler prevented it
    await b.evaluate(`window.__enters = []; window.addEventListener('keydown', e => {
      if (e.key === 'Enter') window.__enters.push({ ctrl: e.ctrlKey, shift: e.shiftKey, prevented: e.defaultPrevented });
    })`);
    await focusCell(b, 'price-list-grid', 2, 2);
    const text = await b.evaluate(`${cell('price-list-grid', 2, 2)}.firstChild.textContent`);
    await press(b, 'Enter', ctrl);
    await press(b, 'Enter', ctrl | 8);
    const onCell = await focused(b);
    assert.deepEqual([onCell.tag, onCell.row, onCell.column], ['TEXTAREA', '3', '2'], `no edit started, the focus stays: ${JSON.stringify(onCell)}`);
    assert.equal(await b.evaluate(`${cell('price-list-grid', 2, 2)}.firstChild.textContent`), text, 'the cell is unchanged');
    assert.deepEqual(await b.evaluate('window.__enters'), [{ ctrl: true, shift: false, prevented: false }, { ctrl: true, shift: true, prevented: false }], 'the page sees both, not prevented');
    // a plain Enter is still the grid's: it edits, and the page does not hear it
    await b.evaluate('window.__enters = []');
    await press(b, 'Enter');
    assert.equal(await b.evaluate('document.activeElement.tagName'), 'INPUT', 'Enter opens a text box');
    assert.deepEqual(await b.evaluate('window.__enters'), []);
    await typeOver(b, 'Typed before the save');
    await b.evaluate('window.__enters = []');
    await press(b, 'Enter', ctrl);
    assert.equal(await b.evaluate('document.activeElement.tagName'), 'INPUT', 'Mod+Enter keeps the edit open');
    assert.equal(await b.evaluate('document.activeElement.value'), 'Typed before the save', 'and its text');
    assert.deepEqual(await b.evaluate('window.__enters'), [{ ctrl: true, shift: false, prevented: false }], 'the page sees it, not prevented');
    await press(b, 'Escape');
  });

  await t.test('v: keys that come faster than the page is drawn (a scanner, a keypad, a slow machine) land in the cells they are for', async () => {
    // Every frame of Elm comes late, so the keys below are pressed on views that are out of date.
    const { identifier } = await b.send('Page.addScriptToEvaluateOnNewDocument', { source: `(() => {
      const frame = window.requestAnimationFrame.bind(window);
      window.__lag = 0;
      window.requestAnimationFrame = f => window.__lag ? setTimeout(() => frame(f), window.__lag) : frame(f);
    })()` });
    const codes = { Enter: 13, Tab: 9, Escape: 27, Backspace: 8, ArrowDown: 40 };
    // No pause and no answer awaited between the keys: 19, then Enter, then 46.
    const rush = async keys => {
      const sent = [];
      for (const pressed of keys) {
        if (edits[pressed]) {
          const key = edits[pressed];
          const code = key.toUpperCase().charCodeAt(0);
          sent.push(b.send('Input.dispatchKeyEvent', { type: 'keyDown', key, modifiers: ctrl, windowsVirtualKeyCode: code, commands: [pressed.toLowerCase()] }));
          sent.push(b.send('Input.dispatchKeyEvent', { type: 'keyUp', key, modifiers: ctrl, windowsVirtualKeyCode: code }));
          continue;
        }
        const [shift, key] = pressed.startsWith('Shift+') ? [8, pressed.slice(6)] : [0, pressed];
        const text = key === 'Enter' ? '\r' : key.length === 1 ? key : undefined;
        const code = codes[key] || key.toUpperCase().charCodeAt(0);
        sent.push(b.send('Input.dispatchKeyEvent', { type: 'keyDown', key, modifiers: shift, windowsVirtualKeyCode: code, ...(text ? { text, unmodifiedText: text } : {}) }));
        sent.push(b.send('Input.dispatchKeyEvent', { type: 'keyUp', key, modifiers: shift, windowsVirtualKeyCode: code }));
      }
      await Promise.all(sent);
    };
    // Ctrl+X and Ctrl+V as the browser runs them, sent without waiting for an answer.
    const edits = { Cut: 'x', Paste: 'v' };
    const settle = async lag => { await new Promise(resolve => setTimeout(resolve, 12 * lag + 600)); await frames(b); };
    const shown = (grid, row, column) => b.evaluate(`${cell(grid, row, column)}.firstChild.textContent.trim()`);
    try {
      for (const lag of [0, 40, 150]) {
        await open(b, base);
        await focusCell(b, 'price-list-grid', 1, 4);
        await b.evaluate(`window.__lag = ${lag}`);
        await rush(['1', '9', 'Enter', '4', '6', 'Enter']);
        await settle(lag);
        assert.deepEqual([await shown('price-list-grid', 1, 4), await shown('price-list-grid', 2, 4)], ['19', '46'], `two quantities in two cells (${lag} ms late)`);
        const after = await focused(b);
        assert.deepEqual([after.tag, after.row, after.column], ['TEXTAREA', '4', '4'], `the focus is on the third row (${lag} ms late)`);

        // in the text box that is drawn: Escape, Shift+Enter and Tab, with keys right after
        await focusCell(b, 'price-list-grid', 2, 4);
        await rush(['7', '7', 'Escape', '8', 'Backspace', '5', 'Shift+Enter', '3', 'Tab']);
        await settle(lag);
        assert.deepEqual([await shown('price-list-grid', 1, 4), await shown('price-list-grid', 2, 4)], ['3', '5'], `Escape, Backspace and Shift+Enter (${lag} ms late)`);
        const beside = await focused(b);
        assert.deepEqual([beside.tag, beside.row, beside.column], ['TEXTAREA', '2', '5'], `Tab went sideways (${lag} ms late)`);

        // Tab between the digits: nothing outside the grid gets the focus, whether the Tab follows
        // digits, an arrow and digits, or Shift+Arrow
        await focusCell(b, 'price-list-grid', 1, 3);
        await b.evaluate(`window.__outside = []; document.addEventListener('focusin', window.__watch = e => {
          if (!e.target.closest('#price-list-grid')) window.__outside.push(e.target.outerHTML.slice(0, 80)); })`);
        await rush(['2', '1', 'Tab', '3', '8', 'Enter', '4', '7', 'Shift+Tab', '5', '2', 'Tab']);
        await settle(lag);
        assert.deepEqual([await shown('price-list-grid', 1, 3), await shown('price-list-grid', 1, 4), await shown('price-list-grid', 2, 4), await shown('price-list-grid', 2, 3)],
          ['21', '38', '47', '52'], `Tab between the digits (${lag} ms late)`);
        await focusCell(b, 'price-list-grid', 4, 3);
        await rush(['ArrowRight', '6', '1', 'Shift+Tab', '6', '2', 'Enter']);
        await settle(lag);
        assert.deepEqual([await shown('price-list-grid', 4, 3), await shown('price-list-grid', 4, 4)], ['62', '61'], `an arrow, digits and Shift+Tab (${lag} ms late)`);
        await focusCell(b, 'price-list-grid', 1, 3);
        await rush(['Shift+ArrowDown', 'Tab', 'Tab']);
        await settle(lag);
        const inside = await focused(b);
        assert.deepEqual([inside.tag, inside.column], ['TEXTAREA', '3'], `Tab goes round inside the range (${lag} ms late): ${JSON.stringify(inside)}`);
        assert.deepEqual(await b.evaluate('window.__outside'), [], `the focus never left the grid (${lag} ms late)`);
        await b.evaluate(`document.removeEventListener('focusin', window.__watch)`);
        await press(b, 'Escape');

        // a key right after a cut or a paste (the focus stays in its cell, so no focus event comes)
        await focusCell(b, 'price-list-grid', 1, 4);
        await rush(['Cut', 'ArrowDown']);
        await settle(lag);
        assert.deepEqual([await shown('price-list-grid', 1, 4), (await focused(b)).row], ['', '3'], `a cut, then ArrowDown (${lag} ms late)`);
        await rush(['Paste', 'ArrowDown']);
        await settle(lag);
        assert.deepEqual([await shown('price-list-grid', 2, 4), (await focused(b)).row], ['38', '4'], `a paste, then ArrowDown (${lag} ms late)`);
        await rush(['Paste', '5', '6', 'Enter']);
        await settle(lag);
        assert.deepEqual([await shown('price-list-grid', 3, 4), (await focused(b)).row], ['56', '5'], `a paste, then digits (${lag} ms late)`);

        // the edit started in one chunk of rows from a key pressed in another (rows 16 and 17)
        await b.evaluate(`${cell('long-grid', 1, 3)}.scrollIntoView({block: 'center'})`);
        await focusCell(b, 'long-grid', 16, 3);
        await settle(lag);
        await rush(['ArrowDown', '3', '1', '4', 'Enter']);
        await settle(lag);
        assert.match(await shown('long-grid', 17, 3), /^314/, `digits right after an arrow into the next chunk (${lag} ms late)`);
        assert.equal((await focused(b)).row, '19');

        // a column of a long list, past the bottom of the box
        await b.evaluate(`${cell('long-grid', 1, 3)}.scrollIntoView({block: 'center'})`);
        await focusCell(b, 'long-grid', 1, 3);
        const prices = Array.from({ length: 14 }, (_, i) => String(200 + i));
        await rush(prices.flatMap(price => [...price, 'Enter']));
        await b.wait(`document.activeElement.closest('#long-grid [role=row]')?.getAttribute('aria-rowindex') === '16'`, `the focus below the fourteen prices (${lag} ms late)`);
        await settle(lag);
        const read = [];
        for (let row = 1; row <= 14; row++) read.push(await b.evaluate(`${cell('long-grid', row, 3)}?.firstChild.textContent.trim() ?? 'not drawn'`));
        assert.deepEqual(read.map(text => text === 'not drawn' ? text : text.replace(/\.00$/, '')), prices, `fourteen prices in fourteen rows (${lag} ms late)`);
        const last = await b.evaluate(`(() => {
          const box = document.getElementById('long-grid-grid').getBoundingClientRect();
          const e = document.activeElement.closest('[role=gridcell]').getBoundingClientRect();
          return { row: document.activeElement.closest('[role=row]').getAttribute('aria-rowindex'), inside: e.top >= box.top && e.bottom <= box.bottom + 1 };
        })()`);
        assert.deepEqual(last, { row: '16', inside: true }, `the focus is below them, in view (${lag} ms late)`);
      }
    } finally {
      await b.send('Page.removeScriptToEvaluateOnNewDocument', { identifier });
    }
  });

  await t.test('u: switching the currency of the price column keeps the typed price and the undo history', async () => {
    await open(b, base);
    const priceCell = cell('price-list-grid', 1, 3);
    const header = `document.querySelector('#price-list-grid [role=columnheader][aria-colindex="3"]').textContent`;
    const before = await b.evaluate(`${priceCell}.firstChild.textContent`);
    await focusCell(b, 'price-list-grid', 1, 3);
    await press(b, 'Enter');
    await typeOver(b, '12.50');
    await press(b, 'Enter');
    assert.match(await b.evaluate(header), /NOK/);
    await b.evaluate(`[...document.querySelectorAll('button')].find(x => x.textContent.trim() === 'Prices in EUR').click()`);
    await frames(b);
    assert.match(await b.evaluate(header), /EUR/, 'the column follows the currency');
    const typed = await b.evaluate(`(() => { const c = ${priceCell}; return { text: c.firstChild.textContent, changed: c.classList.contains('klar-data-grid__cell--changed') }; })()`);
    assert.deepEqual(typed, { text: '12.50', changed: true }, `the typed price stays: ${JSON.stringify(typed)}`);
    await focusCell(b, 'price-list-grid', 1, 3);
    await press(b, 'z', ctrl);
    assert.equal(await b.evaluate(`${priceCell}.classList.contains('klar-data-grid__cell--changed')`), false, 'Mod+Z still undoes the typed price');
    assert.equal(await b.evaluate(`${priceCell}.firstChild.textContent`), before, "the row's own amount, in the new currency");
    await b.evaluate(`[...document.querySelectorAll('button')].find(x => x.textContent.trim() === 'Prices in NOK').click()`);
    await frames(b);
  });

  await t.test('g: no console errors', async () => {
    // The static server has no /__playground endpoint: its 404s are expected, nothing else is.
    const errors = b.errors.filter(e => !String(e.url || '').includes('/__playground/'));
    assert.deepEqual(errors, [], JSON.stringify(errors, null, 2));
  });
});
