// Klar.Menu.link in a real browser with real key events (CDP), on the "More actions" kebab menu
// of the gallery page "Basics" (website/src/Page/Gallery/Basics.elm): "Open" 0 (a link to the
// Tables page), "Archive" 1 (an action), a separator 2, "Download summary" 3 (a download link)
// and "Elm guide" 4 (a link to another site).
//   1. the keys that move the highlight onto a link move document.activeElement onto that <a>;
//      onto an action, focus goes back to the menu ([role=menu]);
//   2. Enter on a focused link follows it (the browser's click on the <a>), closes the menu and
//      gives focus back to the button; Enter on the "Open" link changes the page;
//   3. Escape from a focused link closes the menu and gives focus back to the button; Tab
//      closes it and moves focus on, out of the menu;
//   4. the pointer highlights a link without taking focus to it; Enter then moves focus to the
//      link, and a second Enter follows it.
// KLAR_WEBSITE_MAIN (a path) serves another main.js than website/main.js.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from './lib/browser.mjs';

const site = fileURLToPath(new URL('../website/', import.meta.url));
const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json', '.svg': 'image/svg+xml' };
const menu = 'basics-menu-kebab';
const trigger = `${menu}-trigger`;
const item = i => `${menu}-item-${i}`;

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

// Two animation frames and a short pause: Elm draws in requestAnimationFrame, and the menu moves
// focus in one more frame (Browser.Dom.focus).
async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 60))))'); }
async function press(b, key, modifiers = 0) { await b.key(key, modifiers); await frames(b); await frames(b); }

const active = b => b.evaluate(`(() => { const a = document.activeElement; return { id: a.id, tag: a.tagName, role: a.getAttribute('role') }; })()`);
const isOpen = b => b.evaluate(`!!document.getElementById(${JSON.stringify(menu + '-popup')})`);

async function openPage(b, base) {
  await b.navigate('about:blank');
  await b.navigate(`${base}/#/components/basics`);
  await b.wait(`!!document.getElementById(${JSON.stringify(trigger)})`, 'the kebab menu');
  await frames(b);
  // Every click on a link is recorded before the browser acts on it: what Enter followed.
  await b.evaluate(`(() => { window.__followed = []; document.addEventListener('click', e => { const a = e.target.closest && e.target.closest('a[href]'); if (a) window.__followed.push(a.id); }, true); })()`);
}

async function openMenu(b) {
  await b.evaluate(`(() => { const e = document.getElementById(${JSON.stringify(trigger)}); e.scrollIntoView({ block: 'center' }); e.focus(); })()`);
  await frames(b);
  await press(b, 'ArrowDown');
  await b.wait(`!!document.getElementById(${JSON.stringify(menu + '-popup')})`, 'the menu is open');
  await frames(b);
}

test('Menu.link on the gallery kebab menu', { timeout: 180000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser({ waitMs: 30000, commandMs: 30000 });
  t.after(() => b.close());
  // A followed download link saves nothing.
  await b.send('Browser.setDownloadBehavior', { behavior: 'deny' }).catch(() => {});

  await t.test('1. focus follows the keyboard highlight onto a link, and back to the menu on an action', async () => {
    await openPage(b, base);
    await openMenu(b);
    assert.deepEqual(await active(b), { id: item(0), tag: 'A', role: 'menuitem' }, 'opened at the first item, the Open link has focus');
    await press(b, 'End');
    assert.deepEqual(await active(b), { id: item(4), tag: 'A', role: 'menuitem' }, 'End: the last link has focus');
    assert.deepEqual(await b.evaluate(`(() => { const s = getComputedStyle(document.activeElement); return { outline: s.outlineStyle, underline: s.textDecorationLine, highlighted: document.activeElement.classList.contains('klar-menu__item--highlighted') }; })()`),
      { outline: 'none', underline: 'none', highlighted: true }, 'the focused link looks like a highlighted item: no focus ring, no underline');
    await press(b, 'ArrowUp');
    assert.equal((await active(b)).id, item(3), 'ArrowUp: the download link has focus');
    await press(b, 'ArrowUp');
    const onAction = await active(b);
    assert.equal(onAction.role, 'menu', `ArrowUp onto Archive: focus is back on the menu (${JSON.stringify(onAction)})`);
    assert.equal(await b.evaluate(`document.activeElement.getAttribute('aria-activedescendant')`), item(1), 'the menu names Archive');
    await press(b, 'ArrowDown');
    assert.equal((await active(b)).id, item(3), 'ArrowDown past the separator: the download link has focus');
  });

  await t.test('2. Enter on a focused link follows it, closes the menu and gives focus back to the button', async () => {
    await press(b, 'Enter');
    assert.deepEqual(await b.evaluate('window.__followed'), [item(3)], 'the browser clicked the download link');
    assert.equal(await isOpen(b), false, 'the menu closed');
    assert.equal((await active(b)).id, trigger, 'focus is back on the button');
  });

  await t.test('3. Escape and Tab from a focused link', async () => {
    await openMenu(b);
    await press(b, 'End');
    assert.equal((await active(b)).id, item(4), 'the last link has focus');
    await press(b, 'Escape');
    assert.equal(await isOpen(b), false, 'Escape closed the menu');
    assert.equal((await active(b)).id, trigger, 'Escape gave focus back to the button');
    await openMenu(b);
    await press(b, 'End');
    assert.equal((await active(b)).id, item(4), 'the last link has focus again');
    await press(b, 'Tab');
    assert.equal(await isOpen(b), false, 'Tab closed the menu');
    const after = await active(b);
    assert.ok(!after.id.startsWith(menu + '-item-') && after.id !== menu + '-popup', `Tab moved focus out of the menu: ${JSON.stringify(after)}`);
    assert.deepEqual(await b.evaluate('window.__followed'), [item(3)], 'nothing else was followed');
  });

  await t.test('4. the pointer highlights a link without focusing it; Enter focuses it, a second Enter follows it', async () => {
    await openMenu(b);
    await press(b, 'ArrowDown');
    assert.equal((await active(b)).role, 'menu', 'Archive highlighted: focus on the menu');
    const box = await b.evaluate(`(() => { const r = document.getElementById(${JSON.stringify(item(0))}).getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
    await b.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: box.x, y: box.y });
    await frames(b); await frames(b);
    assert.equal(await b.evaluate(`document.getElementById(${JSON.stringify(menu + '-popup')}).getAttribute('aria-activedescendant')`), item(0), 'the pointer highlighted Open');
    assert.equal((await active(b)).role, 'menu', 'the pointer did not move focus to the link');
    await press(b, 'Enter');
    assert.equal(await isOpen(b), true, 'the first Enter keeps the menu open');
    assert.equal((await active(b)).id, item(0), 'the first Enter moved focus to the link');
    await press(b, 'Enter');
    await b.wait(`location.hash === '#/components/tables'`, 'the Open link went to the Tables page');
    assert.deepEqual(await b.evaluate('window.__followed'), [item(3), item(0)], 'the browser clicked the Open link');
  });

  assert.deepEqual(b.errors.filter(e => !String(e.url || '').includes('/__playground/') && !/download/i.test(JSON.stringify(e))), [], 'no console errors');
});
