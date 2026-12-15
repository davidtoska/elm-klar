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
