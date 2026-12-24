// Focus recovery in a real browser: an element with focus that goes away drops focus to
// BODY, and a keyboard user is then back at the top of the page. Each case here ends on a
// live element and never on BODY: a dialog whose opener is gone falls back to
// #klar-page-start, a drawer or a confirm dialog goes back to its opener, a toast action
// goes back to where the user was, and an AppShell route change lands on '<shell id>-content'.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from './lib/browser.mjs';

const site = fileURLToPath(new URL('../website/', import.meta.url));
const sink = fileURLToPath(new URL('../apps/kitchen-sink/public/', import.meta.url));
const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json', '.svg': 'image/svg+xml' };

function serve(root) {
  const server = http.createServer((request, response) => {
    const name = decodeURIComponent(new URL(request.url, 'http://localhost').pathname);
    const file = path.join(root, name === '/' ? 'index.html' : name);
    if (!file.startsWith(root) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) { response.writeHead(404); response.end(); return; }
    response.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'application/octet-stream', 'Cache-Control': 'no-store' });
    response.end(fs.readFileSync(file));
  });
  return new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(server)));
}

async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 150))))'); }

const where = b => b.evaluate('({ tag: document.activeElement.tagName, id: document.activeElement.id, text: (document.activeElement.textContent || "").trim().slice(0, 40) })');
async function assertFocus(b, id, message) {
  const now = await where(b);
  assert.notEqual(now.tag, 'BODY', `${message}: focus fell to BODY`);
  assert.equal(now.id, id, `${message}: focus is on ${JSON.stringify(now)}`);
}
// Buttons inside the open overlay, by label (a page can have the same label outside it).
const overlay = '[role=dialog], [role=alertdialog], dialog';
async function clickIn(b, label) {
  await b.click(overlay.split(', ').map(s => `${s} button`).join(', '), label);
  await frames(b);
}
async function open(b, base) {
  await b.navigate('about:blank');
  await b.navigate(`${base}/#/components/overlays`);
  await b.wait('!!document.getElementById("open-right-drawer") || !!document.getElementById("open-neutral")');
  await frames(b);
}
async function toolbarOpen(b, id) {
  await b.click('#' + id);
  await b.wait(`!!document.querySelector(${JSON.stringify(overlay)})`, `the overlay of ${id}`);
  await frames(b);
}

test('focus never falls to BODY in dialogs, drawers and toasts', { timeout: 240000 }, async t => {
  const server = await serve(site);
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser();
  t.after(() => b.close());

  await t.test('a dialog whose opener vanished gives focus to #klar-page-start', async () => {
    await open(b, base);
    // The example simulates a failing server by default: let the delete through.
    await b.click('label', 'Simulate a failure from the server');
    await frames(b);
    assert.equal(await b.evaluate('[...document.querySelectorAll("label")].find(e => e.textContent.trim() === "Simulate a failure from the server").querySelector("input").checked'), false);
    const opener = await b.evaluate('document.querySelector(\'[id^="delete-ORD"]\').id');
    await toolbarOpen(b, opener);
    await clickIn(b, 'Delete order');
    // The "server" works for 1.5 seconds, then the dialog closes and the row is gone.
    await b.wait(`!document.querySelector(${JSON.stringify(overlay)}) && !document.getElementById(${JSON.stringify(opener)})`, 'the dialog closed and the order is deleted');
    await frames(b);
    await assertFocus(b, 'klar-page-start', 'after the delete dialog closed');
  });

  await t.test('a drawer with its opener present gives focus back to the opener', async () => {
    await open(b, base);
    await toolbarOpen(b, 'open-right-drawer');
    await b.key('Escape');
    await b.wait(`!document.querySelector(${JSON.stringify(overlay)})`, 'the drawer closed');
    await frames(b);
    await assertFocus(b, 'open-right-drawer', 'after Escape in the drawer');
  });

  await t.test('a drawer opened without an opener gives focus back along the trail (the palette button)', async () => {
    await open(b, base);
    await b.click('#open-palette');
    await b.wait('!!document.querySelector("[role=dialog] input, dialog input")');
    await frames(b);
    await b.send('Input.insertText', { text: 'Willow' });
    // The remote hits arrive after a pause in the typing; Enter on the first order opens
    // the drawer one update after the palette closed, with no opener.
    await b.wait('document.getElementById("drawer-right") === null && [...document.querySelectorAll("[role=option]")].some(e => e.textContent.includes("Willow"))', 'the order hits');
    await frames(b);
    await b.key('Enter');
    await b.wait(`!!document.querySelector(${JSON.stringify(overlay)}) && document.getElementById("drawer-right")?.contains(document.activeElement)`, 'the drawer has focus');
    await frames(b);
    await b.key('Escape');
    await b.wait(`!document.querySelector(${JSON.stringify(overlay)})`, 'the drawer closed');
    await frames(b);
    // No opener of its own: the drawer falls back along the trail, to the button that
    // opened the palette (Modal's trail), and to #klar-page-start only if that is gone too.
    await assertFocus(b, 'open-palette', 'after a drawer without opener closed');
  });

  await t.test('cancelling a confirm dialog gives focus back to its opener', async () => {
    await open(b, base);
    await toolbarOpen(b, 'open-warning');
    await clickIn(b, 'Cancel');
    await b.wait(`!document.querySelector(${JSON.stringify(overlay)})`, 'the dialog closed');
    await frames(b);
    await assertFocus(b, 'open-warning', 'after Cancel');
    // Escape does the same.
    await toolbarOpen(b, 'open-neutral');
    await b.key('Escape');
    await b.wait(`!document.querySelector(${JSON.stringify(overlay)})`, 'the dialog closed');
    await frames(b);
    await assertFocus(b, 'open-neutral', 'after Escape');
  });

  await t.test('a toast action keeps focus alive: F8, Enter on Undo, never BODY', async () => {
    await open(b, base);
    const button = await b.evaluate(`(() => {
      const target = [...document.querySelectorAll('button')].find(e => e.textContent.trim() === 'With Undo');
      target.id = target.id || 'focus-test-with-undo';
      return target.id;
    })()`);
    await b.evaluate(`document.getElementById(${JSON.stringify(button)}).focus()`);
    await b.key('Enter');
    await b.wait('!!document.querySelector("[aria-live] button, [role=status] button, [role=region] button") && [...document.querySelectorAll("button")].some(e => e.textContent.trim() === "Undo")', 'the toast with Undo');
    await frames(b);
    await b.evaluate(`document.getElementById(${JSON.stringify(button)}).focus()`);
    await b.key('F8');
    await b.wait('document.activeElement.tagName === "BUTTON" && document.activeElement.textContent.trim() === "Undo"', 'F8 goes to the Undo action');
    assert.notEqual((await where(b)).tag, 'BODY');
    await b.key('Enter');
    await frames(b);
    await frames(b);
    const after = await where(b);
    assert.notEqual(after.tag, 'BODY', `after Undo focus is on ${JSON.stringify(after)}`);
    assert.ok(after.id === button || after.id === 'klar-page-start' || after.tag === 'BUTTON', `after Undo focus is on ${JSON.stringify(after)}`);
    // Undo replaces the toast with a new one; focus goes back to the button, or to the close
    // button of a toast that is still there. Both are live elements.
    assert.ok(after.id === button || /^gallery-toasts-\d+-close$/.test(after.id), `after Undo focus is on ${JSON.stringify(after)}`);
  });

  await t.test('closing the only toast with its own button never leaves focus on BODY', async () => {
    await open(b, base);
    await b.click('button', 'Info');
    await b.wait('[...document.querySelectorAll("button")].some(e => /dismiss|close/i.test(e.getAttribute("aria-label") || ""))', 'the toast close button');
    await frames(b);
    await b.key('F8');
    await b.wait('/dismiss|close/i.test(document.activeElement.getAttribute("aria-label") || "")', 'F8 goes to the close button');
    await b.key('Enter');
    await frames(b);
    await frames(b);
    const after = await where(b);
    assert.notEqual(after.tag, 'BODY', `after closing the toast focus is on ${JSON.stringify(after)}`);
  });
});

test('AppShell sends focus to the content after a route change', { timeout: 240000 }, async t => {
  const server = await serve(sink);
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser();
  t.after(() => b.close());
  const content = 'kitchen-shell-content';
  const links = '#kitchen-shell-nav a[href^="#/"], nav a[href^="#/"]';

  async function start() {
    await b.navigate('about:blank');
    await b.navigate(`${base}/#/Foundations`);
    await b.wait(`!!document.getElementById(${JSON.stringify(content)}) && document.querySelectorAll(${JSON.stringify(links)}).length > 2`, 'the shell');
    await frames(b);
  }
  async function otherLink() {
    return b.evaluate(`(() => { const here = location.hash; const a = [...document.querySelectorAll(${JSON.stringify(links)})].filter(e => e.offsetParent && e.getAttribute('href') !== here)[0]; a.id = a.id || 'focus-test-link'; return { id: a.id, href: a.getAttribute('href') }; })()`);
  }

  await t.test('a click on a side menu link and then history.back() focus the content', async () => {
    await start();
    const first = await b.evaluate('location.hash');
    const link = await otherLink();
    await b.click('#' + link.id);
    await b.wait(`location.hash === ${JSON.stringify(link.href)}`, 'the new route');
    await frames(b);
    await b.wait(`document.activeElement.id === ${JSON.stringify(content)}`, 'focus on the content after the click');
    await assertFocus(b, content, 'after a link click');
    assert.equal(await b.evaluate(`document.getElementById(${JSON.stringify(content)}).scrollTop`), 0);
    await b.evaluate('history.back()');
    await b.wait(`location.hash === ${JSON.stringify(first)}`, 'back');
    await frames(b);
    await frames(b);
    await assertFocus(b, content, 'after history.back()');
  });

  await t.test('Enter on a side menu link keeps focus on that link', async () => {
    await start();
    const link = await otherLink();
    await b.evaluate(`document.getElementById(${JSON.stringify(link.id)}).focus()`);
    await b.key('Enter');
    await b.wait(`location.hash === ${JSON.stringify(link.href)}`, 'the new route');
    await frames(b);
    await frames(b);
    const now = await where(b);
    assert.notEqual(now.tag, 'BODY', 'focus fell to BODY');
    assert.equal(now.id, link.id);
  });

  await t.test('a field the new page focuses in the frame of the shell\'s own signal keeps focus', async () => {
    await start();
    // Focus is on the body and a new page comes without a link. `Klar.focus` waits one frame,
    // so a page that focuses a field just then does it right before the shell's own focus.
    await b.evaluate(`(() => {
      const field = document.createElement('input');
      field.id = 'focus-test-field';
      document.body.append(field);
      addEventListener('animationstart', event => {
        if (event.animationName === 'klar-focus-lost' && !window.focusSignal) { window.focusSignal = true; requestAnimationFrame(() => field.focus()); }
      }, true);
      document.activeElement.blur();
    })()`);
    const link = await otherLink();
    await b.evaluate(`location.hash = ${JSON.stringify(link.href)}`);
    await b.wait('window.focusSignal === true', 'the signal that nothing has focus');
    await frames(b);
    await frames(b);
    await assertFocus(b, 'focus-test-field', 'after the page focused its own field');
  });

  await t.test('narrow viewport: a link in the open drawer closes it and focuses the content', async () => {
    await b.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 800, deviceScaleFactor: 1, mobile: false });
    try {
      await b.navigate('about:blank');
      await b.navigate(`${base}/#/Foundations`);
      await b.wait(`!!document.getElementById(${JSON.stringify(content)})`, 'the shell');
      await frames(b);
      const visibleLinks = '[...document.querySelectorAll("#kitchen-shell-nav a[href^=\'#/\'], nav a[href^=\'#/\']")].filter(e => getComputedStyle(e).visibility === "visible")';
      assert.equal(await b.evaluate(`${visibleLinks}.length`), 0, 'the menu is closed at 390px');
      await b.click('#kitchen-shell-menu');
      await b.wait(`${visibleLinks}.length > 2`, 'the drawer with the menu');
      await frames(b);
      const picked = await b.evaluate(`(() => { const a = ${visibleLinks}.find(e => e.getAttribute('href') !== location.hash); a.id = a.id || 'focus-test-drawer-link'; return a.getAttribute('href') + '|' + a.id; })()`);
      const [target, id] = picked.split('|');
      await b.click('#' + id);
      await b.wait(`location.hash === ${JSON.stringify(target)}`, 'the new route');
      await frames(b);
      await b.wait(`${visibleLinks}.length === 0`, 'the drawer closed');
      await assertFocus(b, content, 'after a link in the drawer');
    } finally {
      await b.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
    }
  });
});
