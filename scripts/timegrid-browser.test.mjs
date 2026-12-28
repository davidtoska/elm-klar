// Klar.TimeGrid in a real browser, with real key and mouse events (CDP): the ARIA of the
// grid (roles, counts, references that name ids that exist, no duplicate ids), a new event
// made from the slots with the keyboard (Enter, Shift+Down, Enter) and by a mouse click on a
// slot, a selection that Tab drops, an event picked up with Space, moved with the arrows and
// dropped with Enter (the focus stays on it after the page applied the change), Escape that
// puts a held event back, a mouse drag that moves an event, a day of twelve docks whose hours
// and header stay put while it scrolls both ways (also right to left), working hours to the minute and
// per resource, a held event carried into the next week with the keyboard and a mouse drag held
// past the first day (its note drawn and said, then the previous week shown), arrows that
// follow the screen in a right-to-left page, the actions menu of an event (Shift+F10, the
// context menu key, a right click; the focus back on the event after Escape and a pick; on an
// all-day event the arrows wrap past the separator, Tab closes it and Delete keeps the focus in
// the grid), an
// all-day event moved in a month with the keyboard (the focus kept across weeks and after
// Escape; Space opens an event at a time), and the states
// of the events (loading busy, failed with Try again, Norwegian text).
//
// The page is the gallery page `website/src/Page/Gallery/TimeGrid.elm`, compiled here on its
// own with a small main module in a temporary directory (it needs no wiring in the website), and
// served from that directory. Elm draws in requestAnimationFrame: every read waits two frames.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from './lib/browser.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));
const elm = path.join(root, 'node_modules', '.bin', process.platform === 'win32' ? 'elm.cmd' : 'elm');

const main = `module TimeGridHarness exposing (main)

import Browser
import Html
import Klar
import Klar.Locale as Locale
import Page.Gallery.TimeGrid as Page
import Showcase.Config as Config


main : Program () Page.Model Page.Msg
main =
    Browser.element
        { init = \\_ -> Page.init
        , update = Page.update
        , subscriptions = Page.subscriptions
        , view = \\model -> Html.main_ [] [ Klar.stylesheet, Page.view Config.empty Locale.en model, Html.button [] [ Html.text "After the page" ] ]
        }
`;

const html = `<!doctype html><html lang="en"><meta charset="utf-8"><title>TimeGrid</title><link rel="icon" href="data:,">
<body><div id="app"></div><script src="main.js"></script><script>Elm.TimeGridHarness.init({ node: document.getElementById('app') });</script></body></html>`;

// Compiles the page with a Main of its own into a fresh temporary directory.
function build() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-timegrid-'));
  const outline = JSON.parse(fs.readFileSync(path.join(root, 'website', 'elm.json'), 'utf8'));
  outline['source-directories'] = ['src', path.join(root, 'website', 'src'), path.join(root, 'src')];
  fs.mkdirSync(path.join(dir, 'src'));
  fs.writeFileSync(path.join(dir, 'elm.json'), JSON.stringify(outline, null, 4));
  fs.writeFileSync(path.join(dir, 'src', 'TimeGridHarness.elm'), main);
  fs.writeFileSync(path.join(dir, 'index.html'), html);
  const run = spawnSync(`"${elm}" make src/TimeGridHarness.elm --output=main.js`, { cwd: dir, shell: true, encoding: 'utf8' });
  if (run.status !== 0) {
    fs.rmSync(dir, { recursive: true, force: true });
    throw new Error('The time grid page did not compile:\n' + run.stdout + run.stderr);
  }
  return dir;
}

function serve(dir) {
  const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8' };
  const server = http.createServer((request, response) => {
    const name = decodeURIComponent(new URL(request.url, 'http://localhost').pathname);
    const file = path.join(dir, name === '/' ? 'index.html' : name);
    if (!file.startsWith(dir) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) { response.writeHead(404); response.end(); return; }
    response.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'application/octet-stream', 'Cache-Control': 'no-store' });
    response.end(fs.readFileSync(file));
  });
  return new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(server)));
}

async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 120))))'); }
// Waits until the focus and every scroll position are the same two reads in a row: the grid
// scrolls a focused slot or event into view in a task after the focus, which on a busy
// machine lands more than two frames later.
async function settle(b) {
  const now = () => b.evaluate(`JSON.stringify([document.activeElement && document.activeElement.id, document.scrollingElement.scrollTop,
    ...[...document.querySelectorAll('.klar-time-grid__body')].map(e => e.scrollLeft + ',' + e.scrollTop)])`);
  let last = await now();
  for (let i = 0; i < 25; i++) {
    await frames(b);
    const next = await now();
    if (next === last) return;
    last = next;
  }
}

const shift = 8;
const codes = { ' ': 32, Enter: 13, Tab: 9, Escape: 27, ArrowDown: 40, ArrowUp: 38, ArrowLeft: 37, ArrowRight: 39, PageDown: 34, PageUp: 33, F10: 121, ContextMenu: 93 };
const places = { ' ': 'Space' };
// A key as a real keyboard sends it: a key that types nothing goes down as a
// `rawKeyDown` (CDP's `keyDown` is the legacy keydown-with-keypress, which a keyboard
// never sends). It matters for the context menu key and Shift+F10: Chrome answers
// them with a `contextmenu` event after a raw keydown on Linux and macOS (and Shift+F10
// on Windows), and after the context menu key's keyup on Windows.
async function press(b, key, modifiers = 0) {
  const text = key === 'Enter' ? '\r' : key === ' ' ? ' ' : undefined;
  const common = { key, code: places[key] || key, modifiers, windowsVirtualKeyCode: codes[key] || 0 };
  await b.send('Input.dispatchKeyEvent', { type: text ? 'keyDown' : 'rawKeyDown', ...common, ...(text ? { text, unmodifiedText: text } : {}) });
  await b.send('Input.dispatchKeyEvent', { type: 'keyUp', ...common });
  await frames(b);
}
async function focus(b, selector) {
  await b.evaluate(`(() => { const e = document.querySelector(${JSON.stringify(selector)}); e.scrollIntoView({ block: 'center' }); e.focus(); })()`);
  await settle(b);
}
const active = b => b.evaluate('({ tag: document.activeElement.tagName, id: document.activeElement.id, cls: document.activeElement.className })');
const read = b => b.evaluate('document.getElementById("timegrid-read").textContent');
const count = (b, selector) => b.evaluate(`document.querySelectorAll(${JSON.stringify(selector)}).length`);
const stop = '#timegrid-week-grid [role=gridcell][tabindex="0"]';
async function center(b, selector) {
  await settle(b);
  await b.evaluate(`document.querySelector(${JSON.stringify(selector)}).scrollIntoView({ block: 'center' })`);
  await settle(b);
  return b.evaluate(`(() => { const e = document.querySelector(${JSON.stringify(selector)});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + Math.min(r.height / 2, 12), h: r.height }; })()`);
}
async function mouse(b, type, at, buttons) {
  await b.send('Input.dispatchMouseEvent', { type, x: at.x, y: at.y, button: type === 'mouseMoved' ? 'none' : 'left', buttons, clickCount: type === 'mouseMoved' ? 0 : 1 });
}

test('the time grid with the keyboard, the mouse and the screen reader', { timeout: 300000 }, async t => {
  const dir = build();
  t.after(() => fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 200 }));
  const server = await serve(dir);
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}/`;
  const b = await browser();
  t.after(() => b.close());
  await b.navigate(base);
  await b.wait('!!document.getElementById("timegrid-week-grid")', 'the week grid');
  await frames(b);

  await t.test('roles, counts and references', async () => {
    const aria = await b.evaluate(`(() => {
      const grid = document.getElementById('timegrid-week-grid');
      const ids = [...document.querySelectorAll('[id]')].map(e => e.id);
      const dupes = ids.filter((id, i) => ids.indexOf(id) !== i);
      const refs = [...document.querySelectorAll('[aria-describedby], [aria-labelledby], [aria-controls]')]
        .flatMap(e => ['aria-describedby', 'aria-labelledby', 'aria-controls'].flatMap(a => (e.getAttribute(a) || '').split(' ').filter(Boolean)))
        .filter(id => !document.getElementById(id));
      return {
        role: grid.getAttribute('role'), label: grid.getAttribute('aria-label'),
        rowcount: grid.getAttribute('aria-rowcount'), colcount: grid.getAttribute('aria-colcount'),
        rows: grid.querySelectorAll(':scope > [role=row]').length,
        headers: grid.querySelectorAll('[role=columnheader]').length,
        rowheaders: grid.querySelectorAll('[role=rowheader]').length,
        stops: grid.querySelectorAll('[tabindex="0"]').length,
        eventStops: document.querySelectorAll('#timegrid-week .klar-time-grid__events [tabindex="0"]').length,
        today: document.querySelectorAll('#timegrid-week [aria-current=date]').length,
        status: document.querySelectorAll('#timegrid-week [role=status]').length,
        allDayFocusable: grid.querySelectorAll('.klar-time-grid__cell--all-day[tabindex]').length,
        dupes, refs };
    })()`);
    assert.equal(aria.role, 'grid');
    assert.equal(aria.label, 'Dock bookings');
    // a header row, the all-day row and 28 half hours from 06:00 to 20:00; the gutter and 7 days
    assert.equal(aria.rowcount, '30');
    assert.equal(aria.rows, 30);
    assert.equal(aria.colcount, '8');
    assert.equal(aria.headers, 8);
    assert.equal(aria.rowheaders, 29);
    assert.equal(aria.stops, 1, 'one Tab stop in the slots');
    assert.equal(aria.eventStops, 1, 'one Tab stop in the events');
    assert.equal(aria.today, 1);
    assert.ok(aria.status >= 1, 'a live region');
    assert.equal(aria.allDayFocusable, 0, 'the all-day cells are not focusable');
    assert.deepEqual(aria.dupes, [], 'no duplicate ids');
    assert.deepEqual(aria.refs, [], 'every ARIA reference names an id that exists');
    const event = await b.evaluate('(() => { const e = document.getElementById("timegrid-week-event-b1"); return { tag: e.tagName, label: e.getAttribute("aria-label"), described: e.getAttribute("aria-describedby") }; })()');
    assert.equal(event.tag, 'BUTTON');
    assert.match(event.label, /^Delivery, Nordic Supply, Monday 19 October, 08:00 to 09:30/);
    assert.equal(event.described, 'timegrid-week-help');
  });

  await t.test('a new event from the slots with the keyboard', async () => {
    await focus(b, stop);
    assert.match((await active(b)).id, /^timegrid-week-cell-/);
    await press(b, 'ArrowDown');
    await press(b, 'ArrowDown');
    const label = await b.evaluate('document.activeElement.getAttribute("aria-label")');
    assert.match(label, /^Monday 19 October, 07:00, no events$/);
    await press(b, 'Enter');
    assert.equal(await count(b, '#timegrid-week-grid [aria-selected=true]'), 1, 'Enter selects the slot');
    await press(b, 'ArrowDown', shift);
    assert.equal(await count(b, '#timegrid-week-grid [aria-selected=true]'), 2, 'Shift+Down stretches it');
    await press(b, 'Enter');
    assert.match(await read(b), /^change: a new event, 2026-10-19 07:00–08:00$/);
    assert.equal(await count(b, '#timegrid-week-grid [aria-selected=true]'), 0);
    assert.equal(await b.evaluate('[...document.querySelectorAll("#timegrid-week button")].filter(e => e.textContent.includes("New booking")).length'), 1);
    assert.notEqual((await active(b)).tag, 'BODY', 'the focus stays in the grid');
  });

  await t.test('Tab drops a selection', async () => {
    await focus(b, stop);
    await press(b, 'Enter');
    assert.equal(await count(b, '#timegrid-week-grid [aria-selected=true]'), 1);
    await press(b, 'Tab');
    assert.doesNotMatch((await active(b)).id, /^timegrid-week-cell-/, 'Tab left the grid');
    assert.equal(await count(b, '#timegrid-week-grid [aria-selected=true]'), 0, 'the selection is gone');
  });

  await t.test('an event picked up with Space, moved with the arrows and dropped with Enter', async () => {
    await focus(b, '#timegrid-week-event-b1');
    assert.equal((await active(b)).id, 'timegrid-week-event-b1');
    await press(b, ' ');
    assert.match((await active(b)).cls, /klar-time-grid__event--grabbed/, 'Space picks it up');
    await press(b, 'ArrowDown');
    await press(b, 'ArrowDown');
    await press(b, 'ArrowRight');
    await press(b, 'Enter');
    assert.match(await read(b), /^change: b1 moved to 2026-10-20 09:00–10:30$/);
    const now = await active(b);
    assert.equal(now.id, 'timegrid-week-event-b1', 'the moved event keeps the focus');
    assert.doesNotMatch(now.cls, /--grabbed/);
    const label = await b.evaluate('document.getElementById("timegrid-week-event-b1").getAttribute("aria-label")');
    assert.match(label, /Tuesday 20 October, 09:00 to 10:30/);
  });

  await t.test('Escape puts a held event back', async () => {
    const before = await read(b);
    await focus(b, '#timegrid-week-event-b5');
    await press(b, ' ');
    await press(b, 'ArrowDown');
    await press(b, 'Escape');
    assert.equal(await read(b), before, 'nothing changed');
    const now = await active(b);
    assert.equal(now.id, 'timegrid-week-event-b5');
    assert.doesNotMatch(now.cls, /--grabbed/);
  });

  await t.test('the actions menu of an event (TimeGrid.menu): opened, closed and picked, the focus back on the event', async () => {
    const inMenu = () => b.evaluate('(() => { const e = document.activeElement; return { menu: !!e.closest(".klar-context"), role: e.getAttribute("role") }; })()');
    await focus(b, '#timegrid-week-event-b1');
    assert.equal(await b.evaluate('document.getElementById("timegrid-week-event-b1").getAttribute("aria-keyshortcuts")'), 'Shift+F10');
    await press(b, 'F10', shift);
    await settle(b);
    assert.equal(await count(b, '#timegrid-week .klar-context'), 1, 'Shift+F10 opens one menu');
    const where = await inMenu();
    assert.ok(where.menu && ['menu', 'menuitem'].includes(where.role), 'the focus is in the menu: ' + JSON.stringify(where));
    assert.match(await b.evaluate('document.querySelector("#timegrid-week .klar-context").textContent'), /Actions for Delivery, Nordic Supply/, 'the menu is named after the event');
    assert.match(await b.evaluate('document.getElementById("timegrid-week-event-b1").className'), /--menu-open/, 'the event is marked');
    await press(b, 'Escape');
    await settle(b);
    assert.equal(await count(b, '#timegrid-week .klar-context'), 0, 'Escape closes it');
    assert.equal((await active(b)).id, 'timegrid-week-event-b1', 'and the focus is back on the event');

    await press(b, 'ContextMenu');
    await settle(b);
    assert.equal(await count(b, '#timegrid-week .klar-context'), 1, 'the context menu key opens it');
    await press(b, 'Enter');
    await settle(b);
    assert.equal(await read(b), 'menu: Duplicate b1', 'Enter picks the first item');
    assert.equal(await count(b, '#timegrid-week .klar-context'), 0, 'and closes the menu');
    assert.equal((await active(b)).id, 'timegrid-week-event-b1', 'the focus is back on the event after a pick');

    // a browser that answers the key with its own `contextmenu` (no pointer, button 0)
    // and none of its keydown opens the menu too, once
    await b.evaluate(`document.getElementById("timegrid-week-event-b1").dispatchEvent(new PointerEvent("contextmenu", { bubbles: true, cancelable: true, pointerType: "", button: 0 }))`);
    await settle(b);
    assert.equal(await count(b, '#timegrid-week .klar-context'), 1, 'a contextmenu event from the keyboard opens it');
    // the key pressed again in the open menu (keydown, and keyup where Windows answers it) leaves it open
    await press(b, 'ContextMenu');
    await settle(b);
    assert.equal(await count(b, '#timegrid-week .klar-context'), 1, 'the context menu key in the menu leaves one menu');
    assert.ok((await inMenu()).menu, 'and the focus in it');
    await press(b, 'Escape');
    await settle(b);
    assert.equal((await active(b)).id, 'timegrid-week-event-b1', 'Escape gives the focus back');

    const at = await center(b, '#timegrid-week-event-b1');
    await b.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: at.x, y: at.y, button: 'none', buttons: 0 });
    await b.send('Input.dispatchMouseEvent', { type: 'mousePressed', x: at.x, y: at.y, button: 'right', buttons: 2, clickCount: 1 });
    await b.send('Input.dispatchMouseEvent', { type: 'mouseReleased', x: at.x, y: at.y, button: 'right', buttons: 0, clickCount: 1 });
    await settle(b);
    assert.equal(await count(b, '#timegrid-week .klar-context'), 1, 'a right click opens it');
    await press(b, 'Escape');
    await settle(b);
    assert.equal((await active(b)).id, 'timegrid-week-event-b1', 'Escape gives the focus back to the event');
  });

  await t.test('a mouse click on an empty slot makes an event of one slot', async () => {
    // Friday 18:00, a slot with nothing in it
    const cell = '#timegrid-week-grid [role=gridcell][data-column="4"][data-minute="1080"]';
    const at = await center(b, cell);
    // the mouse goes there first, as a real one does: a press with no move before it
    // is sometimes not delivered to the page by headless Chromium
    await mouse(b, 'mouseMoved', at, 0);
    await frames(b);
    await mouse(b, 'mousePressed', at, 1);
    await mouse(b, 'mouseReleased', at, 0);
    await frames(b);
    assert.match(await read(b), /^change: a new event, 2026-10-23 18:00–18:30$/);
  });

  await t.test('a mouse drag moves an event', async () => {
    const from = await center(b, '#timegrid-week-event-b9');
    const slot = await b.evaluate('document.querySelector("#timegrid-week-grid [role=gridcell][data-minute=\\"600\\"]").getBoundingClientRect().height');
    await mouse(b, 'mousePressed', from, 1);
    for (let i = 1; i <= 4; i++) await mouse(b, 'mouseMoved', { x: from.x, y: from.y + (slot * 2 * i) / 4 }, 1);
    await frames(b);
    assert.ok(await count(b, '#timegrid-week .klar-time-grid__preview') === 1, 'a preview shows where it lands');
    await mouse(b, 'mouseReleased', { x: from.x, y: from.y + slot * 2 }, 0);
    await frames(b);
    assert.match(await read(b), /^change: b9 moved to 2026-10-23 15:00–16:00$/);
  });

  await t.test('a day of twelve docks: the hours and the header stay while the body scrolls both ways', async () => {
    await b.evaluate('document.getElementById("timegrid-docks").scrollIntoView()');
    await settle(b);
    // the rects of the hours (a row's rowheader), the header and the body, and whether
    // the sticky parts are opaque
    const parts = () => b.evaluate(`(() => {
      const scroller = document.getElementById('timegrid-docks-body');
      const body = scroller.getBoundingClientRect();
      const gutterCell = document.querySelector('#timegrid-docks-grid .klar-time-grid__row:not(.klar-time-grid__row--all-day) [role=rowheader]');
      const headRow = document.querySelector('#timegrid-docks-grid .klar-time-grid__head');
      const gutter = gutterCell.getBoundingClientRect(), head = headRow.getBoundingClientRect();
      const opaque = e => !/rgba\\(.*, 0\\)|transparent/.test(getComputedStyle(e).backgroundColor);
      return { scrollLeft: scroller.scrollLeft, scrollTop: scroller.scrollTop,
        wide: scroller.scrollWidth > scroller.clientWidth + 100, tall: scroller.scrollHeight > scroller.clientHeight + 100,
        colcount: document.getElementById('timegrid-docks-grid').getAttribute('aria-colcount'),
        gutterStart: gutter.left - body.left, gutterEnd: body.right - gutter.right, headTop: head.top - body.top,
        opaque: opaque(gutterCell) && opaque(headRow) };
    })()`);
    const start = await parts();
    assert.equal(start.colcount, '13', 'the hours and twelve docks');
    // TimeGrid.reveal (7 * 60), sent before the page was drawn: 07:00 is the first hour, whole,
    // right under the sticky header and the all-day row
    const revealed = await b.evaluate(`(() => {
      // the all-day row stays under the header while the hours scroll
      const head = (document.querySelector('#timegrid-docks-grid .klar-time-grid__row--all-day') || document.querySelector('#timegrid-docks-grid .klar-time-grid__head')).getBoundingClientRect();
      const row = document.getElementById('timegrid-docks-time-420').getBoundingClientRect();
      return { gap: row.top - head.bottom, scrollTop: document.getElementById('timegrid-docks-body').scrollTop };
    })()`);
    assert.ok(Math.abs(revealed.gap) < 1.5 && revealed.scrollTop > 0, 'reveal puts 07:00 right under the header: ' + JSON.stringify(revealed));
    // one day of docks: the date once, at the start, also when the docks scroll sideways
    const date = () => b.evaluate(`(() => {
      const all = document.querySelectorAll('#timegrid-docks-grid .klar-time-grid__day-number');
      const body = document.getElementById('timegrid-docks-body').getBoundingClientRect();
      const corner = document.querySelector('#timegrid-docks-grid .klar-time-grid__corner').getBoundingClientRect();
      const box = all[0].getBoundingClientRect();
      return { count: all.length, inView: box.left >= corner.right - 1 && box.right <= body.right };
    })()`);
    assert.deepEqual(await date(), { count: 1, inView: true }, 'the date stands once');
    assert.ok(start.wide, 'twelve docks are wider than the grid: it scrolls sideways');
    assert.ok(start.tall, 'and down');
    assert.ok(start.opaque, 'the hours and the header have an opaque background');
    await b.evaluate('(() => { const s = document.getElementById("timegrid-docks-body"); s.scrollLeft = s.scrollWidth; s.scrollTop = 300; })()');
    await settle(b);
    const scrolled = await parts();
    assert.ok(scrolled.scrollLeft > 0 && scrolled.scrollTop > 0, 'the body scrolled right and down');
    assert.ok(Math.abs(scrolled.gutterStart - start.gutterStart) < 1.5 && scrolled.gutterStart < 2, 'the hours stay at the start: ' + JSON.stringify(scrolled));
    assert.ok(Math.abs(scrolled.headTop - start.headTop) < 1.5 && scrolled.headTop < 2, 'the header stays at the top: ' + JSON.stringify(scrolled));
    assert.deepEqual(await date(), { count: 1, inView: true }, 'and the date is still in view');

    // the arrow keys to the last dock and back, the focus clear of the sticky hours and header
    const where = () => settle(b).then(() => b.evaluate(`(() => {
      const body = document.getElementById('timegrid-docks-body').getBoundingClientRect();
      const cell = document.activeElement.getBoundingClientRect();
      const gutter = document.querySelector('#timegrid-docks-grid .klar-time-grid__row:not(.klar-time-grid__row--all-day) [role=rowheader]').getBoundingClientRect();
      const head = document.querySelector('#timegrid-docks-grid .klar-time-grid__head').getBoundingClientRect();
      return { column: document.activeElement.dataset.column,
        clear: cell.left >= gutter.right - 1 && cell.right <= body.right + 1 && cell.top >= head.bottom - 1 && cell.bottom <= body.bottom + 1,
        rects: [cell.left, cell.right, cell.top, cell.bottom, gutter.right, body.right, head.bottom, body.bottom].map(Math.round) };
    })()`));
    await focus(b, '#timegrid-docks-grid [role=gridcell][data-column="0"][data-minute="420"]');
    await b.evaluate('(() => { const s = document.getElementById("timegrid-docks-body"); s.scrollLeft = 0; })()');
    for (let i = 0; i < 11; i++) await press(b, 'ArrowRight');
    const last = await where();
    assert.equal(last.column, '11');
    assert.ok(last.clear, 'at the last dock, clear of the hours and header: ' + JSON.stringify(last));
    for (let i = 0; i < 11; i++) await press(b, 'ArrowLeft');
    for (let i = 0; i < 4; i++) await press(b, 'ArrowUp');
    const back = await where();
    assert.equal(back.column, '0');
    assert.ok(back.clear, 'back at the first dock and up an hour, clear of the hours and header: ' + JSON.stringify(back));

    // right to left: the hours stay on the right
    await b.evaluate('document.getElementById("timegrid-docks").parentElement.setAttribute("dir", "rtl")');
    try {
      await b.evaluate('(() => { const s = document.getElementById("timegrid-docks-body"); s.scrollLeft = -s.scrollWidth; })()');
      await settle(b);
      const rtl = await parts();
      assert.ok(rtl.scrollLeft < 0, 'the body scrolled to the far end');
      assert.ok(rtl.gutterEnd < 2, 'the hours stay at the start, on the right: ' + JSON.stringify(rtl));
      assert.ok(rtl.headTop < 2, 'the header stays at the top');
    } finally {
      await b.evaluate('document.getElementById("timegrid-docks").parentElement.removeAttribute("dir")');
      await frames(b);
    }
  });

  await t.test('a week of five docks: a header of days over docks, sideways scroll, working hours', async () => {
    await b.evaluate('document.getElementById("timegrid-dock-week").scrollIntoView()');
    await frames(b);
    const aria = await b.evaluate(`(() => {
      const grid = document.getElementById('timegrid-dock-week-grid');
      const ids = [...document.querySelectorAll('[id]')].map(e => e.id);
      const refs = [...document.querySelectorAll('#timegrid-dock-week [aria-describedby], #timegrid-dock-week [aria-labelledby], #timegrid-dock-week [aria-controls]')]
        .flatMap(e => ['aria-describedby', 'aria-labelledby', 'aria-controls'].flatMap(a => (e.getAttribute(a) || '').split(' ').filter(Boolean)))
        .filter(id => !document.getElementById(id));
      const head = grid.querySelector(':scope > [role=rowgroup]');
      const days = [...head.querySelectorAll('.klar-time-grid__day--span')];
      const docks = [...head.querySelectorAll('.klar-time-grid__resource-head')];
      // a day header lines up with its five dock headers
      const tuesday = days[1].getBoundingClientRect();
      const first = docks[5].getBoundingClientRect(), last = docks[9].getBoundingClientRect();
      return {
        rowcount: grid.getAttribute('aria-rowcount'), colcount: grid.getAttribute('aria-colcount'),
        headRows: head.querySelectorAll(':scope > [role=row]').length,
        rows: grid.querySelectorAll(':scope > [role=row]').length,
        days: days.length, colspans: days.map(d => d.getAttribute('aria-colspan')),
        colindexes: days.map(d => d.getAttribute('aria-colindex')),
        docks: docks.length, lastIndex: docks[34].getAttribute('aria-colindex'),
        lined: Math.abs(tuesday.left - first.left) < 1.5 && Math.abs(tuesday.right - last.right) < 1.5,
        offHours: grid.querySelectorAll('.klar-time-grid__cell--off-hours').length,
        dupes: ids.filter((id, i) => ids.indexOf(id) !== i), refs };
    })()`);
    // two header rows, the all-day row and 24 half hours from 06:00 to 18:00
    assert.equal(aria.rowcount, '27');
    assert.equal(aria.headRows, 2);
    assert.equal(aria.rows + aria.headRows, 27);
    assert.equal(aria.colcount, '36');
    assert.equal(aria.days, 7);
    assert.deepEqual(aria.colspans, ['5', '5', '5', '5', '5', '5', '5']);
    assert.deepEqual(aria.colindexes, ['2', '7', '12', '17', '22', '27', '32']);
    assert.equal(aria.docks, 35);
    assert.equal(aria.lastIndex, '36');
    assert.ok(aria.lined, 'a day spans its docks');
    assert.ok(aria.offHours > 0, 'slots outside the working hours are shaded');
    assert.deepEqual(aria.dupes, [], 'no duplicate ids');
    assert.deepEqual(aria.refs, [], 'every ARIA reference names an id that exists');

    const where = () => settle(b).then(() => b.evaluate(`(() => {
      const body = document.getElementById('timegrid-dock-week-body').getBoundingClientRect();
      const scroller = document.getElementById('timegrid-dock-week-body');
      const cell = document.activeElement.getBoundingClientRect();
      const gutter = document.querySelector('#timegrid-dock-week-grid .klar-time-grid__row:not(.klar-time-grid__row--all-day) [role=rowheader]').getBoundingClientRect();
      const head = document.querySelector('#timegrid-dock-week-grid > [role=rowgroup]').getBoundingClientRect();
      return { scrollLeft: scroller.scrollLeft, wide: scroller.scrollWidth > scroller.clientWidth + 100,
        clear: cell.left >= gutter.right - 1 && cell.right <= body.right + 1 && cell.top >= head.bottom - 1 && cell.bottom <= body.bottom + 1,
        gutterAtStart: Math.abs(gutter.left - body.left) < 2, headAtTop: Math.abs(head.top - body.top) < 2,
        column: document.activeElement.dataset.column, label: document.activeElement.getAttribute('aria-label'),
        rects: [cell.left, cell.right, cell.top, cell.bottom, gutter.right, body.right, head.bottom, body.bottom].map(Math.round) };
    })()`));
    // Monday 06:00 at Dock 1, before the working hours
    await focus(b, '#timegrid-dock-week-grid [role=gridcell][data-column="0"][data-minute="360"]');
    await b.evaluate('document.getElementById("timegrid-dock-week-body").scrollLeft = 0');
    await frames(b);
    const start = await where();
    assert.ok(start.wide, 'the week of docks is wider than the grid: it scrolls sideways');
    assert.equal(start.column, '0');
    for (let i = 0; i < 27; i++) await press(b, 'ArrowRight');
    const right = await where();
    assert.equal(right.column, '27');
    assert.ok(right.scrollLeft > 0, 'the body scrolled sideways to the focus');
    assert.ok(right.clear, 'the focused slot is in view, clear of the sticky hours and header');
    assert.ok(right.gutterAtStart, 'the hours stay at the start');
    assert.ok(right.headAtTop, 'the header stays at the top');
    assert.match(right.label, /^Saturday \d+ \w+, Dock 3, \d\d:\d\d, \w+ events?, outside working hours$/);
    for (let i = 0; i < 27; i++) await press(b, 'ArrowLeft');
    const back = await where();
    assert.equal(back.column, '0');
    assert.ok(back.clear, 'back at the first dock, clear of the sticky hours: ' + JSON.stringify(back));

    // the hours paint over the events that scroll under them
    const covered = await b.evaluate(`(() => {
      const scroller = document.getElementById('timegrid-dock-week-body');
      scroller.scrollLeft = 40;
      const event = document.getElementById('timegrid-dock-week-event-w1').getBoundingClientRect();
      const gutter = document.querySelector('#timegrid-dock-week-grid .klar-time-grid__row:not(.klar-time-grid__row--all-day) [role=rowheader]').getBoundingClientRect();
      const x = (gutter.left + gutter.right) / 2, y = event.top + event.height / 2;
      const under = event.left < x;
      const hit = document.elementFromPoint(x, y);
      scroller.scrollLeft = 0;
      return { under, rowheader: !!(hit && hit.closest('[role=rowheader]')), hit: hit && hit.className };
    })()`);
    assert.ok(covered.under, 'the event is under the hours');
    assert.ok(covered.rowheader, 'the hours are on top: ' + covered.hit);
  });

  await t.test('a week of five docks: working hours to the minute and per dock, a move held at the last day', async () => {
    await b.evaluate('document.getElementById("timegrid-dock-week").scrollIntoView()');
    await frames(b);
    const shade = await b.evaluate(`(() => {
      const grid = document.getElementById('timegrid-dock-week-grid');
      const cell = (column, minute) => grid.querySelector('[role=gridcell][data-column="' + column + '"][data-minute="' + minute + '"]');
      const has = (e, name) => e.classList.contains('klar-time-grid__cell--' + name);
      // Monday is columns 0 to 4 (Dock 1 to Dock 5), Saturday 25 to 29
      const quarter = cell(3, 840);
      const r = quarter.getBoundingClientRect();
      return {
        quarterPart: has(quarter, 'off-part'), quarterImage: getComputedStyle(quarter).backgroundImage,
        quarterWhole: has(quarter, 'off-hours'), quarterHeight: r.height,
        dock4Early: has(cell(3, 360), 'off-hours'), dock1Early: has(cell(0, 420), 'off-hours'),
        dock1HalfPast: has(cell(0, 450), 'off-hours') || has(cell(0, 450), 'off-part'),
        dock5Saturday: has(cell(29, 600), 'off-hours'), dock3Saturday: has(cell(27, 600), 'off-hours') };
    })()`);
    assert.ok(shade.quarterPart, 'Dock 4 works to 14:15: its 14:00 slot is partly shaded');
    assert.ok(!shade.quarterWhole, 'and not shaded whole');
    assert.match(shade.quarterImage, /^linear-gradient\(/, 'a band to the minute: ' + shade.quarterImage);
    assert.ok(!shade.dock4Early, 'Dock 4 works from 06:00, not the hours of all');
    assert.ok(shade.dock1Early, 'Dock 1 starts at 07:30: 07:00 is outside');
    assert.ok(!shade.dock1HalfPast, 'and 07:30 is inside');
    assert.ok(shade.dock5Saturday, 'Dock 5 is closed on Saturday');
    assert.ok(!shade.dock3Saturday, 'Dock 3 works on Saturday morning');

    await focus(b, '#timegrid-dock-week-grid [role=gridcell][data-column="3"][data-minute="840"]');
    assert.match(await b.evaluate('document.activeElement.getAttribute("aria-label")'), /, Dock 4, 14:00, \w+ events?, partly outside working hours$/);

    // Friday's pick-up at Dock 5 (column 24), carried right to Sunday's Dock 5 (34), then past
    // it into the next week: Monday's Dock 1 (column 0), still held and focused
    // the first day's header (the first columnheader is the corner over the hours, "Time")
    const weekOf = () => b.evaluate('document.querySelector("#timegrid-dock-week-grid .klar-time-grid__day--span").textContent');
    const thisWeek = await weekOf();
    await focus(b, '#timegrid-dock-week-event-w6');
    await press(b, ' ');
    for (let i = 0; i < 11; i++) await press(b, 'ArrowRight');
    const carried = await b.evaluate(`(() => {
      const e = document.getElementById('timegrid-dock-week-event-w6');
      return { focus: document.activeElement.id, grabbed: !!e && e.classList.contains('klar-time-grid__event--grabbed'),
        column: e && e.closest('[role=group]').dataset.column,
        hints: document.querySelectorAll('#timegrid-dock-week .klar-time-grid__edge-hint').length,
        spoken: document.querySelector('#timegrid-dock-week [role=status]').textContent };
    })()`);
    assert.notEqual(await weekOf(), thisWeek, 'Right past the last dock shows the next week');
    assert.equal(carried.focus, 'timegrid-dock-week-event-w6', 'the held event keeps the focus');
    assert.ok(carried.grabbed, 'and is still held');
    assert.equal(carried.column, '0', 'on the first dock of the first day');
    assert.equal(carried.hints, 0, 'no note of an edge');
    assert.match(carried.spoken, /^Showing .*Enter to drop, Escape to put it back\.$/, 'the week and the time are said');
    await press(b, 'ArrowRight');
    assert.equal(await b.evaluate('document.activeElement.id'), 'timegrid-dock-week-event-w6', 'it moves on in the new week');
    await press(b, 'Escape');
    assert.equal(await weekOf(), thisWeek, 'Escape shows the week it was picked up in');
    assert.equal(await b.evaluate('document.activeElement.id'), 'timegrid-dock-week-event-w6', 'with the focus on it');

    // Monday's first delivery at Dock 1 (column 0), dragged with the mouse past the first day:
    // the note spills over the next columns and is on top of them, clear of the sticky header;
    // held there, the previous week is shown, and Escape ends the drag in this week
    const from = await center(b, '#timegrid-dock-week-event-w1');
    await mouse(b, 'mouseMoved', from, 0);
    await mouse(b, 'mousePressed', from, 1);
    try {
      for (let i = 1; i <= 4; i++) await mouse(b, 'mouseMoved', { x: from.x - ((from.x - 5) * i) / 4, y: from.y }, 1);
      await frames(b);
      const first = await b.evaluate(`(() => {
        const hint = document.querySelector('#timegrid-dock-week .klar-time-grid__edge-hint');
        if (!hint) return { text: null };
        const r = hint.getBoundingClientRect();
        const head = document.querySelector('#timegrid-dock-week-grid > [role=rowgroup]').getBoundingClientRect();
        // the note takes no pointer events, and the drag's layer over the window takes
        // them all; let the note be hit, and the layer not, for this one reading
        const layer = document.querySelector('#timegrid-dock-week .klar-time-grid__layer');
        hint.style.pointerEvents = 'auto';
        if (layer) layer.style.pointerEvents = 'none';
        const points = [[r.left + r.width / 2, r.top + r.height / 2], [r.right - 4, r.top + r.height / 2]];
        const onTop = points.map(([x, y]) => { const e = document.elementFromPoint(x, y); return !!e && hint.contains(e); });
        hint.style.removeProperty('pointer-events');
        if (layer) layer.style.removeProperty('pointer-events');
        return { text: hint.textContent, hidden: hint.getAttribute('aria-hidden'), onTop, belowHead: r.top >= head.bottom - 1,
          spoken: document.querySelector('#timegrid-dock-week [role=status]').textContent };
      })()`);
      assert.match(first.text || '', /^First day shown: hold here to show the previous period/);
      assert.equal(first.hidden, 'true');
      // on a busy machine the 600 ms hold may already have shown the previous week, which
      // the live region says first
      assert.match(first.spoken, /^(Showing [^.]*\. )?First day shown/, 'and it is said');
      assert.deepEqual(first.onTop, [true, true], 'the note is on top of the events and cells it covers');
      assert.ok(first.belowHead, 'the note is not under the sticky header');
      await b.evaluate('new Promise(r => setTimeout(r, 900))');
      await frames(b);
      assert.notEqual(await weekOf(), thisWeek, 'held past the edge, the mouse shows the previous week');
      await press(b, 'Escape');
    } finally {
      // never leave the button down for the cases after this one
      await mouse(b, 'mouseReleased', { x: 5, y: from.y }, 0);
      await frames(b);
    }
    assert.equal(await weekOf(), thisWeek, 'Escape ends the drag in the week it began in');
  });

  await t.test('a week of five docks right to left: the focus stays clear of the hours on the right', async () => {
    await b.evaluate('document.getElementById("timegrid-dock-week").parentElement.setAttribute("dir", "rtl")');
    await frames(b);
    const where = () => settle(b).then(() => b.evaluate(`(() => {
      const body = document.getElementById('timegrid-dock-week-body').getBoundingClientRect();
      const cell = document.activeElement.getBoundingClientRect();
      const gutter = document.querySelector('#timegrid-dock-week-grid .klar-time-grid__row:not(.klar-time-grid__row--all-day) [role=rowheader]').getBoundingClientRect();
      return { column: document.activeElement.dataset.column, gutterRight: gutter.left > body.left + body.width / 2,
        clear: cell.right <= gutter.left + 1 && cell.left >= body.left - 1,
        rects: [cell.left, cell.right, gutter.left, body.left].map(Math.round) };
    })()`));
    try {
      await focus(b, '#timegrid-dock-week-grid [role=gridcell][data-column="0"][data-minute="360"]');
      const start = await where();
      assert.ok(start.gutterRight, 'the hours are on the right');
      assert.equal(start.column, '0');
      // the arrows follow the screen: in a right-to-left page Left goes to the next column
      for (let i = 0; i < 27; i++) await press(b, 'ArrowLeft');
      const now = await where();
      assert.equal(now.column, '27');
      assert.ok(now.clear, 'far along, the focus is in view and clear of the hours: ' + JSON.stringify(now));
      for (let i = 0; i < 27; i++) await press(b, 'ArrowRight');
      const back = await where();
      assert.equal(back.column, '0');
      assert.ok(back.clear, 'back at the first dock, clear of the hours: ' + JSON.stringify(back));

      // a mouse drag follows the page: to the left is the next dock (Dock 3 to Dock 4)
      const from = await center(b, '#timegrid-dock-week-event-w2');
      const width = await b.evaluate('document.querySelector("#timegrid-dock-week-grid [role=gridcell][data-column=\\"2\\"]").getBoundingClientRect().width');
      await mouse(b, 'mousePressed', from, 1);
      for (let i = 1; i <= 4; i++) await mouse(b, 'mouseMoved', { x: from.x - (width * i) / 4, y: from.y }, 1);
      await frames(b);
      await mouse(b, 'mouseReleased', { x: from.x - width, y: from.y }, 0);
      await frames(b);
      assert.match(await b.evaluate('document.getElementById("timegrid-dock-week-read").textContent'), /^change: w2 moved to \S+ 09:00–10:00, Dock 4$/);
    } finally {
      await b.evaluate('document.getElementById("timegrid-dock-week").parentElement.removeAttribute("dir")');
      await frames(b);
    }
  });

  await t.test('the states of the events', async () => {
    await b.evaluate('document.getElementById("timegrid-states").scrollIntoView()');
    assert.equal(await b.evaluate('document.querySelector("#timegrid-states .klar-time-grid__events").getAttribute("aria-busy")'), 'true', 'loading is busy');
    await b.click('#timegrid-state-group label', 'Failed');
    await frames(b);
    const failed = await b.evaluate('document.getElementById("timegrid-states").innerText');
    assert.match(failed, /Events could not be loaded/);
    await b.click('#timegrid-states button', 'Try again');
    await frames(b);
    assert.equal(await count(b, '#timegrid-states button.klar-time-grid__event--timed'), 5, 'Try again shows the data');
    assert.match(await b.evaluate('document.getElementById("timegrid-norwegian-help").textContent'), /^Hendelser: piltastene går mellom hendelser\. Tidsluker: /, 'a read-only grid without onOpen promises no Enter');
  });

  await t.test('a month: roles, a bar named once, the "+n more" list and the day keys', async () => {
    await b.evaluate('document.getElementById("timegrid-month").scrollIntoView()');
    const aria = await b.evaluate(`(() => {
      const grid = document.getElementById('timegrid-month-grid');
      const ids = [...document.querySelectorAll('[id]')].map(e => e.id);
      return {
        role: grid.getAttribute('role'), label: grid.getAttribute('aria-label'),
        rows: grid.querySelectorAll(':scope > [role=row]').length,
        headers: grid.querySelectorAll('[role=columnheader]').length,
        cells: grid.querySelectorAll('[role=gridcell]').length,
        stops: grid.querySelectorAll('[tabindex="0"]').length,
        eventStops: document.querySelectorAll('#timegrid-month .klar-time-grid__month-events [tabindex="0"]').length,
        today: grid.querySelectorAll('[aria-current=date]').length,
        bars: [...document.querySelectorAll('#timegrid-month button')].filter(e => (e.getAttribute('aria-label') || '').startsWith('Quarterly stock count')).map(e => e.getAttribute('aria-label')),
        hiddenPieces: [...document.querySelectorAll('#timegrid-month [aria-hidden=true].klar-time-grid__event')].filter(e => e.textContent.includes('Quarterly stock count')).length,
        dupes: ids.filter((id, i) => ids.indexOf(id) !== i),
        aligned: (() => {
          // a lane of a week lines up with the day cells under it
          const week = document.querySelectorAll('#timegrid-month .klar-time-grid__week-events')[1].getBoundingClientRect();
          const row = grid.querySelectorAll(':scope > [role=row]')[2].getBoundingClientRect();
          return Math.abs(week.top - row.top) < 1.5 && Math.abs(week.height - row.height) < 1.5;
        })() };
    })()`);
    assert.equal(aria.role, 'grid');
    assert.equal(aria.label, 'Dock bookings, October 2026');
    // a header row and the five weeks from Monday 28 September to Sunday 1 November
    assert.equal(aria.rows, 6);
    assert.equal(aria.headers, 7);
    assert.equal(aria.cells, 35);
    assert.equal(aria.stops, 1, 'one Tab stop in the days');
    assert.equal(aria.eventStops, 1, 'one Tab stop in the events');
    assert.equal(aria.today, 1);
    assert.deepEqual(aria.bars, ['Quarterly stock count, Saturday 3 October to Friday 9 October, all day'], 'a bar over two weeks is named once');
    assert.equal(aria.hiddenPieces, 1, 'its piece in the next week is for the eye only');
    assert.deepEqual(aria.dupes, [], 'no duplicate ids');
    assert.ok(aria.aligned, 'the events of a week line up with its days');

    const more = await b.evaluate('document.querySelector("#timegrid-month .klar-time-grid__month-more-button").id');
    await focus(b, `[id="${more}"]`);
    assert.equal((await active(b)).id, more);
    await press(b, 'Enter');
    assert.equal((await active(b)).id, 'timegrid-month-more-list', 'the list is focused on open');
    assert.equal(await count(b, '#timegrid-month-more-list button'), 5, 'the list holds every event of the day');
    await press(b, 'Escape');
    assert.equal((await active(b)).id, more, 'Escape gives the focus back to "+2 more"');
    await press(b, 'Enter');
    await press(b, 'Tab');
    await press(b, 'Enter');
    assert.equal(await b.evaluate('document.getElementById("timegrid-month-read").textContent'), 'onOpen m4', 'a pick opens the event');
    assert.equal(await count(b, '#timegrid-month-more-list'), 0, 'and closes the list');

    await focus(b, '#timegrid-month-grid [role=gridcell][tabindex="0"]');
    const first = await b.evaluate('document.activeElement.getAttribute("aria-label")');
    await press(b, 'ArrowRight');
    const next = await b.evaluate('document.activeElement.getAttribute("aria-label")');
    assert.notEqual(next, first, 'ArrowRight moves to the next day');
    await press(b, 'PageDown');
    assert.equal(await b.evaluate('document.getElementById("timegrid-month-grid").getAttribute("aria-label")'), 'Dock bookings, November 2026', 'PageDown shows the next month');
    assert.match(await b.evaluate('document.activeElement.getAttribute("aria-label")'), / November, /, 'the focus is on the same day of November');
    await press(b, 'PageUp');
    assert.equal(await b.evaluate('document.activeElement.getAttribute("aria-label")'), next, 'PageUp comes back');
  });

  await t.test('a month: an all-day event moved with the keyboard, the focus kept across weeks', async () => {
    const monthRead = () => b.evaluate('document.getElementById("timegrid-month-read").textContent');
    const supplier = '#timegrid-month-event-m9';
    // Space on an event at a time presses the button: it opens
    await focus(b, '#timegrid-month-event-m2');
    await press(b, ' ');
    assert.equal(await monthRead(), 'onOpen m2', 'Space opens an event at a time');

    await focus(b, supplier);
    await press(b, ' ');
    assert.match((await active(b)).cls, /--grabbed/, 'Space picks up an all-day event');
    await press(b, 'ArrowDown');
    await settle(b);
    let now = await active(b);
    assert.equal(now.id, 'timegrid-month-event-m9', 'moved to the next week, it keeps the focus');
    assert.match(now.cls, /--grabbed/, 'and is still held');
    assert.match(await b.evaluate(`document.querySelector("${supplier}").getAttribute("aria-label")`), /Wednesday 21 October/);
    await press(b, 'Escape');
    await settle(b);
    now = await active(b);
    assert.equal(now.id, 'timegrid-month-event-m9', 'Escape puts it back in its own week with the focus');
    assert.doesNotMatch(now.cls, /--grabbed/);
    assert.equal(await monthRead(), 'onOpen m2', 'and changes nothing');

    await press(b, ' ');
    await press(b, 'ArrowRight');
    await press(b, 'ArrowRight', shift);
    await press(b, 'Enter');
    await settle(b);
    assert.equal(await monthRead(), 'change: m9 moved to 2026-10-15 to 2026-10-16, all day', 'Enter drops it: a Change of whole days');
    now = await active(b);
    assert.equal(now.id, 'timegrid-month-event-m9', 'the dropped event keeps the focus');
    assert.doesNotMatch(now.cls, /--grabbed/);
  });

  await t.test('the states of a month', async () => {
    await b.click('#timegrid-month-state-group label', 'Loading');
    await frames(b);
    assert.equal(await b.evaluate('document.querySelector("#timegrid-month .klar-time-grid__month-events").getAttribute("aria-busy")'), 'true', 'loading is busy');
    await b.click('#timegrid-month-state-group label', 'Empty');
    await frames(b);
    assert.match(await b.evaluate('document.getElementById("timegrid-month").innerText'), /No events this month/);
    await b.click('#timegrid-month-state-group label', 'Failed');
    await frames(b);
    assert.match(await b.evaluate('document.getElementById("timegrid-month").innerText'), /Events could not be loaded/);
    await b.click('#timegrid-month button', 'Try again');
    await frames(b);
    assert.ok(await count(b, '#timegrid-month .klar-time-grid__event') > 5, 'Try again shows the data');
    assert.notEqual((await active(b)).tag, 'BODY', 'the focus is not lost with the Try again button');
  });

  await t.test('the actions menu with the keyboard on an all-day event: the context menu key, the arrows, Delete', async () => {
    const event = 'timegrid-week-event-b11';
    // the focus stays on the menu, which names the highlighted item with aria-activedescendant
    const where = () => b.evaluate(`(() => { const e = document.activeElement; const at = e.getAttribute("aria-activedescendant"); const item = at && document.getElementById(at);
      return { menu: !!e.closest(".klar-context"), role: e.getAttribute("role"), item: item ? item.getAttribute("role") : null, text: item ? item.textContent.trim() : null }; })()`);
    await b.evaluate('document.getElementById("timegrid-week").scrollIntoView()');
    await focus(b, `#${event}`);
    assert.equal((await active(b)).id, event);
    assert.equal(await b.evaluate(`document.getElementById("${event}").getAttribute("aria-keyshortcuts")`), 'Shift+F10', 'an all-day event says its menu key too');

    await press(b, 'ContextMenu');
    await settle(b);
    assert.equal(await count(b, '#timegrid-week .klar-context'), 1, 'the context menu key opens one menu');
    assert.match(await b.evaluate('document.querySelector("#timegrid-week .klar-context").textContent'), /Actions for Inventory week/, 'the menu is named after the event');
    // every item has a name, and the separator is not an item
    const items = await b.evaluate('[...document.querySelectorAll("#timegrid-week .klar-context [role=menuitem]")].map(e => e.textContent.trim())');
    assert.deepEqual(items, ['Duplicate', 'Delete'], JSON.stringify(items));
    let now = await where();
    assert.deepEqual([now.menu, now.role, now.item, now.text], [true, 'menu', 'menuitem', 'Duplicate'], 'the focus is on the menu, its first item highlighted: ' + JSON.stringify(now));
    // a second Shift+F10 inside the menu opens no second menu
    await press(b, 'F10', shift);
    await settle(b);
    assert.equal(await count(b, '#timegrid-week .klar-context'), 1, 'still one menu');
    now = await where();
    assert.ok(now.menu, 'the focus stays in the menu: ' + JSON.stringify(now));
    await press(b, 'ArrowDown');
    now = await where();
    assert.deepEqual([now.item, now.text], ['menuitem', 'Delete'], 'ArrowDown passes the separator to Delete: ' + JSON.stringify(now));
    await press(b, 'ArrowDown');
    now = await where();
    assert.equal(now.text, 'Duplicate', 'ArrowDown at the last item wraps to the first: ' + JSON.stringify(now));
    await press(b, 'ArrowUp');
    now = await where();
    assert.equal(now.text, 'Delete', 'ArrowUp at the first item wraps to the last: ' + JSON.stringify(now));

    // Tab closes the menu (a menu holds no Tab stop) and the focus does not fall to the page
    await press(b, 'Tab');
    await settle(b);
    assert.equal(await count(b, '#timegrid-week .klar-context'), 0, 'Tab closes the menu');
    assert.notEqual((await active(b)).tag, 'BODY', 'the focus is not lost after Tab');

    await focus(b, `#${event}`);
    await press(b, 'F10', shift);
    await settle(b);
    assert.equal((await where()).text, 'Duplicate', 'the menu opens at its first item again');
    await press(b, 'ArrowDown');
    assert.equal((await where()).text, 'Delete');
    await press(b, 'Enter');
    await settle(b);
    assert.equal(await read(b), 'menu: Delete b11', 'Enter on Delete picks it');
    assert.equal(await count(b, '#timegrid-week .klar-context'), 0, 'and closes the menu');
    assert.equal(await count(b, `#${event}`), 0, 'the event is gone');
    now = await active(b);
    assert.notEqual(now.tag, 'BODY', 'the focus is not lost with the deleted event');
    assert.ok(await b.evaluate('!!document.activeElement.closest("#timegrid-week")'), 'the focus is in the grid: ' + JSON.stringify(now));
    const ids = await b.evaluate('(() => { const ids = [...document.querySelectorAll("[id]")].map(e => e.id); return ids.filter((id, i) => ids.indexOf(id) !== i); })()');
    assert.deepEqual(ids, [], 'no duplicate ids');
  });

  assert.deepEqual(b.errors, [], 'no console errors');
});
