// Keyboard regression test for menus, with real key events (CDP Input.dispatchKeyEvent).
// elm/json compares two Decode.oneOf decoders as equal whatever they contain, so Elm kept
// the keydown handler of the first view of a Menu: Enter on any highlighted item ran the
// item that was highlighted when the menu opened (the Table column menu ran "Sort ascending").
// Klar.Internal.Event now renews the decoder on every view; this test keeps it that way.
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
    const name = new URL(request.url, 'http://localhost').pathname;
    const file = path.join(site, name === '/' ? 'index.html' : name);
    if (!file.startsWith(site) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) { response.writeHead(404); response.end(); return; }
    response.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'application/octet-stream', 'Cache-Control': 'no-store' });
    response.end(fs.readFileSync(file));
  });
  return new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(server)));
}

// An id as a CSS selector (row ids can hold a percent sign).
const escapeId = id => id.replace(/[^\w-]/g, c => '\\' + c);
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));
async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 150))))'); }

// The harness key() has no Space, so Space is sent here the same way: real CDP key events.
async function space(b) {
  await b.send('Input.dispatchKeyEvent', { type: 'keyDown', key: ' ', code: 'Space', windowsVirtualKeyCode: 32, text: ' ', unmodifiedText: ' ' });
  await b.send('Input.dispatchKeyEvent', { type: 'keyUp', key: ' ', code: 'Space', windowsVirtualKeyCode: 32 });
  await frames(b);
}
async function press(b, key, times = 1) {
  for (let i = 0; i < times; i++) { await b.key(key); await frames(b); }
}

const table = 'resizable-orders-colmenu';
const headers = '[...document.querySelectorAll(\'[aria-label="Orders with resizable columns"] th\')].map(e => e.textContent.trim())';

async function openTable(b, base) {
  await b.navigate('about:blank');
  await b.navigate(base + '/#/components/table');
  await b.wait(`!!document.querySelector("#${table}-email-trigger")`);
  await frames(b);
}
async function openMenu(b, id) {
  await b.evaluate(`document.getElementById(${JSON.stringify(id)}).scrollIntoView({block: 'center'}); document.getElementById(${JSON.stringify(id)}).focus()`);
  await frames(b);
  assert.equal(await b.evaluate('document.activeElement.id'), id, 'the trigger has focus');
  await press(b, 'Enter');
  await b.wait(`!!document.querySelector('[role=menu]') && document.activeElement.getAttribute('role') === 'menu'`, 'the menu popup has focus');
  assert.equal(await b.evaluate('document.activeElement.getAttribute("aria-activedescendant")'), `${table}-email-item-0`);
}

test('menus run the highlighted item on the keyboard, not the first one', { timeout: 180000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser();
  t.after(() => b.close());

  await t.test('Table column menu: ArrowDown x2 + Enter moves the column right, it does not sort', async () => {
    await openTable(b, base);
    await openMenu(b, `${table}-email-trigger`);
    // Sort ascending, Sort descending, Move right (Customer is pinned, so no Move left), Pin to start, Pin to end, Hide
    await press(b, 'ArrowDown', 2);
    assert.equal(await b.evaluate('document.activeElement.getAttribute("aria-activedescendant")'), `${table}-email-item-2`);
    await press(b, 'Enter');
    await b.wait(`${headers}.join() === 'Order,Customer,City,Email,Status,Total'`, 'Email moved after City');
    assert.equal(await b.evaluate('[...document.querySelectorAll(\'[aria-label="Orders with resizable columns"] th[aria-sort]\')].filter(e => /^(ascending|descending)$/.test(e.getAttribute("aria-sort"))).length'), 0, 'no column is sorted');
    assert.equal(await b.evaluate('document.activeElement.id'), `${table}-email-trigger`, 'focus returns to the Email trigger');
  });

  await t.test('Table column menu: ArrowDown + Space sorts descending', async () => {
    await openTable(b, base);
    await openMenu(b, `${table}-email-trigger`);
    await press(b, 'ArrowDown');
    await space(b);
    await b.wait(`(() => { const h = [...document.querySelectorAll('[aria-label="Orders with resizable columns"] th')].find(e => e.textContent.trim() === 'Email'); return h && h.getAttribute('aria-sort') === 'descending'; })()`, 'Email sorted descending');
    assert.deepEqual(await b.evaluate(headers), ['Order', 'Customer', 'Email', 'City', 'Status', 'Total']);
  });

  await t.test('Table column menu: ArrowDown x5 + Enter hides the column', async () => {
    await openTable(b, base);
    await openMenu(b, `${table}-email-trigger`);
    await press(b, 'ArrowDown', 5);
    await press(b, 'Enter');
    await b.wait(`!${headers}.includes('Email')`, 'Email column hidden');
    assert.deepEqual(await b.evaluate(headers), ['Order', 'Customer', 'City', 'Status', 'Total']);
    assert.equal(await b.evaluate('document.activeElement.id'), `${table}-city-trigger`, 'focus moves to the City trigger');
  });

  await t.test('Basics page Actions menu: the second item runs, not the first', async () => {
    await b.navigate('about:blank');
    await b.navigate(base + '/#/components/basics');
    await b.wait('!!document.getElementById("basics-menu-actions-trigger")');
    await frames(b);
    await b.evaluate('(() => { const e = document.getElementById("basics-menu-actions-trigger"); e.scrollIntoView({block: "center"}); e.focus(); })()');
    await frames(b);
    await press(b, 'Enter');
    await b.wait('!!document.querySelector("[role=menu]") && document.activeElement.getAttribute("role") === "menu"', 'the menu popup has focus');
    const first = await b.evaluate('document.activeElement.getAttribute("aria-activedescendant")');
    await press(b, 'ArrowDown');
    const second = await b.evaluate('document.activeElement.getAttribute("aria-activedescendant")');
    assert.notEqual(second, first, 'ArrowDown moved the highlight');
    await press(b, 'Enter');
    await b.wait('document.body.innerText.includes("Picked:")', 'an item was picked');
    const picked = await b.evaluate('(document.body.innerText.match(/Picked: [^\\n]*/) || [""])[0]');
    assert.equal(picked, 'Picked: Duplicate', 'the highlighted second item runs, not Edit (highlighted at open)');
  });

  await t.test('Basics page Menubar: roving names, menus beside each other, Escape back to the name', async () => {
    const active = () => b.evaluate('document.activeElement.id');
    const activeItem = () => b.evaluate('document.activeElement.getAttribute("aria-activedescendant")');
    await b.navigate('about:blank');
    await b.navigate(base + '/#/components/basics');
    await b.wait('!!document.getElementById("gallery-menubar-0-trigger")');
    await frames(b);
    await b.evaluate('(() => { const e = document.getElementById("gallery-menubar-0-trigger"); e.scrollIntoView({block: "center"}); e.focus(); })()');
    await frames(b);
    assert.equal(await b.evaluate('[...document.querySelectorAll("[role=menubar] [tabindex=\'0\']")].length'), 1, 'one Tab stop');
    await press(b, 'ArrowRight');
    assert.equal(await active(), 'gallery-menubar-1-trigger', 'ArrowRight moves to Edit');
    await press(b, 'End');
    assert.equal(await active(), 'gallery-menubar-3-trigger', 'End moves to Help');
    await press(b, 'Home');
    await press(b, 'ArrowDown');
    await b.wait('document.activeElement.id === "gallery-menubar-0-popup"', 'the File menu has focus');
    assert.equal(await activeItem(), 'gallery-menubar-0-item-0');
    await press(b, 'ArrowRight');
    await b.wait('document.activeElement.id === "gallery-menubar-1-popup"', 'ArrowRight on a leaf opens Edit');
    assert.equal(await b.evaluate('document.querySelectorAll("[role=menubar] [role=menu]").length'), 1, 'one menu open');
    await press(b, 'ArrowLeft');
    await b.wait('document.activeElement.id === "gallery-menubar-0-popup"', 'ArrowLeft opens File again');
    await press(b, 'ArrowDown', 2);
    assert.equal(await activeItem(), 'gallery-menubar-0-item-3', 'Export is highlighted');
    await press(b, 'ArrowRight');
    assert.equal(await activeItem(), 'gallery-menubar-0-item-3-0', 'ArrowRight on Export opens its submenu');
    await press(b, 'ArrowDown');
    await press(b, 'Enter');
    await b.wait('document.body.innerText.includes("Picked: Export as Excel")', 'the submenu item ran');
    assert.equal(await active(), 'gallery-menubar-0-trigger', 'focus returns to File');
    await press(b, 'ArrowDown');
    await b.wait('document.activeElement.id === "gallery-menubar-0-popup"', 'File opens again');
    await press(b, 'Escape');
    await b.wait('document.activeElement.id === "gallery-menubar-0-trigger"', 'Escape gives focus back to File');
    assert.equal(await b.evaluate('document.querySelectorAll("[role=menubar] [role=menu]").length'), 0, 'no menu open');
  });

  await t.test('WorkQueue on a phone: the list or the detail, and the focus is never lost', async () => {
    const active = () => b.evaluate('document.activeElement.id');
    const shown = id => b.evaluate(`document.getElementById(${JSON.stringify(id)}).getClientRects().length > 0`);
    const row = n => b.evaluate(`document.querySelectorAll('#review-queue .klar-work-queue__item')[${n}].id`);
    // the element with focus in every frame, so a focus that falls to the page for one is seen
    const watch = () => b.evaluate('(() => { window.focusSeen = []; const look = () => { focusSeen.push(document.activeElement.id || document.activeElement.tagName); if (window.focusSeen) requestAnimationFrame(look); }; look(); })()');
    const lost = () => b.evaluate('(() => { const seen = focusSeen; window.focusSeen = null; return seen.includes("BODY"); })()');
    await b.setViewport(390, 844);
    try {
      await b.navigate('about:blank');
      await b.navigate(base + '/#/components/workbench');
      await b.wait('document.querySelectorAll("#review-queue .klar-work-queue__item").length > 1');
      await frames(b);
      const [first, second] = [await row(0), await row(1)];
      assert.deepEqual([await shown(first), await shown('review-queue-detail')], [true, false], 'starts with the list');
      await b.evaluate(`document.getElementById(${JSON.stringify(first)}).focus()`);
      await press(b, 'ArrowDown');
      assert.deepEqual([await active(), await shown('review-queue-detail')], [second, false], 'an arrow stays in the list');
      await watch();
      await space(b);
      assert.deepEqual([await active(), await shown(second)], ['review-queue-detail', false], 'Space shows the detail');
      assert.equal(await lost(), false);
      await b.evaluate('document.getElementById("review-queue-back").focus()');
      await watch();
      await press(b, 'Enter');
      assert.deepEqual([await active(), await shown('review-queue-detail')], [second, false], 'Back to the list returns to the row');
      assert.equal(await lost(), false);
      await watch();
      await b.click('#' + escapeId(first));
      await frames(b);
      assert.equal(await active(), 'review-queue-detail', 'a click shows the detail');
      await b.click('#review-queue-back');
      await frames(b);
      assert.equal(await active(), first, 'and a click goes back');
      assert.equal(await lost(), false);
    } finally {
      await b.resetViewport();
    }
  });

  for (const [name, width, height] of [['wide', 1280, 900], ['on a phone', 390, 844]]) {
    await t.test(`WorkQueue ${name}: focusSelected after a decision, focusDetail when a record is opened`, async () => {
      const active = () => b.evaluate('document.activeElement.id');
      const rows = () => b.evaluate('[...document.querySelectorAll("#review-queue .klar-work-queue__item")].map(e => e.id)');
      const shown = id => b.evaluate(`document.getElementById(${JSON.stringify(id)}).getClientRects().length > 0`);
      const approve = async () => {
        await b.evaluate('[...document.querySelectorAll("#review-queue-detail button")].find(e => e.textContent.trim() === "Approve order").focus()');
        await press(b, 'Enter');
      };
      await b.setViewport(width, height);
      try {
        await b.navigate('about:blank');
        await b.navigate(base + '/#/components/workbench');
        await b.wait('document.querySelectorAll("#review-queue .klar-work-queue__item").length === 2');
        await frames(b);
        const [first, second] = await rows();
        await b.click('#' + escapeId(first));
        await frames(b);
        await approve();
        assert.deepEqual([await active(), await rows(), await shown(second)], [second, [second], true], 'focus lands on the next row');
        // the title button of the card opens the same record in the queue
        await b.evaluate('document.querySelector("#review-cards .klar-workbench__title-button").focus()');
        await press(b, 'Enter');
        assert.deepEqual([await active(), await shown('review-queue-detail')], ['review-queue-detail', true], 'focusDetail lands on the detail');
        assert.equal(await b.evaluate(`document.getElementById(${JSON.stringify(second)}).getAttribute('aria-current')`), 'true');
        await approve();
        assert.deepEqual([await active(), await rows()], ['review-queue', []], 'after the last record the queue itself has focus');
      } finally {
        await b.resetViewport();
      }
    });
  }
});
