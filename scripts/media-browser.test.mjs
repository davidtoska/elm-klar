// Media-query behaviour in a real browser (T205): with prefers-reduced-motion the library
// stops time-based motion but everything still opens; with forced-colors the focus ring and
// the selected state stay visible (system colours drop backgrounds and shadows).
// Emulation.setEmulatedMedia is sent through the raw `send` of scripts/lib/browser.mjs.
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
const media = (b, features) => b.send('Emulation.setEmulatedMedia', { features });
async function open(b, base, page, ready) {
  await b.navigate('about:blank');
  await b.navigate(`${base}/#/components/${page}`);
  await b.wait(ready);
  await frames(b);
}

// Every element's transition-duration entries, in seconds (a list such as "0.2s, 150ms").
const slowTransitions = `(() => {
  const seconds = value => value.endsWith('ms') ? parseFloat(value) / 1000 : parseFloat(value);
  const slow = [];
  for (const e of document.querySelectorAll('*')) {
    const style = getComputedStyle(e);
    for (const entry of style.transitionDuration.split(',').map(s => s.trim()))
      if (seconds(entry) > 0.001) { slow.push(e.tagName + '.' + String(e.className).slice(0, 60) + ' ' + style.transitionDuration); break; }
  }
  return slow.slice(0, 10);
})()`;
const runningAnimations = `document.getAnimations().map(a => {
  const t = a.effect && a.effect.target;
  return { name: a.animationName || a.constructor.name, target: t ? t.tagName + '.' + String(t.className) : '' };
}).filter(a => !/spinner|progress|ring/.test(a.target))`;

test('reduced motion: no slow transitions or stray animations, popups still open', { timeout: 60000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser();
  t.after(() => b.close());
  await media(b, [{ name: 'prefers-reduced-motion', value: 'reduce' }]);

  await open(b, base, 'overlays', '!!document.getElementById("open-right-drawer")');
  assert.equal(await b.evaluate('matchMedia("(prefers-reduced-motion: reduce)").matches'), true);
  assert.deepEqual(await b.evaluate(slowTransitions), [], 'transition-duration must be <= 1ms for every element');

  await b.click('#open-right-drawer');
  await b.wait('!!document.querySelector("[role=dialog], dialog")', 'the drawer');
  await frames(b);
  assert.equal(await b.evaluate('(() => { const d = document.querySelector("[role=dialog], dialog"); const r = d.getBoundingClientRect(); const s = getComputedStyle(d); return r.width > 0 && r.height > 0 && s.visibility === "visible" && s.display !== "none"; })()'), true, 'the drawer is visible');
  assert.deepEqual(await b.evaluate(runningAnimations), [], 'only spinner/progress animations may run');
  assert.deepEqual(await b.evaluate(slowTransitions), [], 'transition-duration with the drawer open');

  await open(b, base, 'navigation', '!!document.querySelector("button[aria-expanded]:not(.klar-app-shell__toggle)")');
  assert.deepEqual(await b.evaluate(slowTransitions), [], 'transition-duration on the navigation page');
  const group = 'button.klar-side-nav__link--group';
  const before = await b.evaluate(`document.querySelector(${JSON.stringify(group)}).getAttribute('aria-expanded')`);
  await b.click(group);
  await frames(b);
  assert.notEqual(await b.evaluate(`document.querySelector(${JSON.stringify(group)}).getAttribute('aria-expanded')`), before, 'the group toggles');
  assert.deepEqual(await b.evaluate(runningAnimations), [], 'no stray animations after toggling a group');
  assert.deepEqual(b.errors, []);
});

test('forced colors: focus ring and selected state stay visible', { timeout: 60000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser();
  t.after(() => b.close());
  await media(b, [{ name: 'forced-colors', value: 'active' }]);

  await open(b, base, 'navigation', '!!document.querySelector("[role=tab][aria-selected=true]")');
  assert.equal(await b.evaluate('matchMedia("(forced-colors: active)").matches'), true);

  await t.test('keyboard focus draws an outline of at least 2px', async () => {
    await b.evaluate('document.body.focus(); document.activeElement.blur()');
    let seen = 0;
    for (let i = 0; i < 6; i++) {
      await b.key('Tab');
      const ring = await b.evaluate(`(() => { const e = document.activeElement; if (!e || e === document.body) return null;
        const s = getComputedStyle(e); return { tag: e.tagName, style: s.outlineStyle, width: parseFloat(s.outlineWidth), visible: e.matches(':focus-visible') }; })()`);
      assert.ok(ring, 'Tab reaches an element');
      assert.equal(ring.visible, true, 'keyboard focus matches :focus-visible');
      assert.notEqual(ring.style, 'none', JSON.stringify(ring));
      assert.ok(ring.width >= 2, JSON.stringify(ring));
      seen++;
    }
    assert.equal(seen, 6);
  });

  await t.test('a selected tab differs from an unselected sibling by outline or border', async () => {
    const pair = await b.evaluate(`(() => {
      const probe = e => { const s = getComputedStyle(e); return [s.outlineStyle, s.outlineWidth, s.outlineColor, s.borderTopWidth, s.borderBottomWidth, s.borderInlineStartWidth, s.borderBottomStyle, s.borderBottomColor, s.borderInlineEndColor, s.color, s.textDecorationLine, s.fontWeight].join('|'); };
      for (const list of document.querySelectorAll('[role=tablist]')) {
        const selected = list.querySelector('[role=tab][aria-selected=true]'), other = list.querySelector('[role=tab][aria-selected=false]');
        if (selected && other) return { selected: probe(selected), other: probe(other), cls: String(selected.className) };
      }
      return null; })()`);
    assert.ok(pair, 'a tablist with a selected and an unselected tab exists');
    assert.notEqual(pair.selected, pair.other, `the selected tab must look different in forced colors: ${JSON.stringify(pair)}`);
  });
  assert.deepEqual(b.errors, []);
});

// WCAG 1.4.13: a tip can be dismissed without moving the pointer or the focus. In an
// AppShell an unused Escape hides the tips until the pointer or the focus moves.
test('Escape hides a tooltip until the pointer moves', { timeout: 60000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser();
  t.after(() => b.close());

  await open(b, base, 'overlays', '!!document.querySelector("button[data-tip]")');
  await b.key('Tab');
  await b.evaluate('document.querySelector("button[data-tip]").focus()');
  await frames(b);
  const tip = 'getComputedStyle(document.querySelector("button[data-tip]"), "::after").display';
  const hidden = '!!document.querySelector("[data-klar-tips-hidden]")';
  assert.equal(await b.evaluate('document.activeElement.matches("button[data-tip]:focus-visible")'), true, 'the button has keyboard focus');
  assert.equal(await b.evaluate(tip), 'block', 'the tip shows on keyboard focus');

  await b.key('Escape');
  await frames(b);
  assert.equal(await b.evaluate(hidden), true, 'Escape marks the tips hidden');
  assert.equal(await b.evaluate(tip), 'none', 'the tip is gone');
  assert.equal(await b.evaluate('document.activeElement.matches("button[data-tip]")'), true, 'focus stays');

  await b.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: 300, y: 300 });
  await frames(b);
  assert.equal(await b.evaluate(hidden), false, 'a pointer move brings the tips back');
  assert.equal(await b.evaluate(tip), 'block', 'the tip shows again while the button has focus');
  assert.deepEqual(b.errors, []);
});

// A long press opens a context menu on a touch screen (iOS sends no contextmenu).
test('touch: a long press opens the context menu when the finger lifts, a tap or a drag does not', { timeout: 60000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser();
  t.after(() => b.close());
  await b.send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 });

  await open(b, base, 'overlays', '!!document.querySelector(".klar-context-area")');
  const point = await b.evaluate(`(() => { const e = document.querySelector(".klar-context-area"); e.scrollIntoView({ block: "center" });
    const r = e.getBoundingClientRect(); return { x: Math.round(r.x + r.width / 2), y: Math.round(r.y + r.height / 2) }; })()`);
  const menuOpen = '!!document.querySelector("[role=menu]")';
  const sleep = ms => b.evaluate(`new Promise(r => setTimeout(r, ${ms}))`);
  const touch = (type, at) => b.send('Input.dispatchTouchEvent', { type, touchPoints: at ? [{ x: at.x, y: at.y }] : [] });

  await touch('touchStart', point);
  await sleep(150);
  await touch('touchEnd');
  await sleep(800);
  assert.equal(await b.evaluate(menuOpen), false, 'a tap opens no menu');

  await touch('touchStart', point);
  await sleep(100);
  await touch('touchMove', { x: point.x, y: point.y + 40 });
  await sleep(800);
  await touch('touchEnd');
  assert.equal(await b.evaluate(menuOpen), false, 'a finger that moved opens no menu');

  await touch('touchStart', point);
  await sleep(900);
  await frames(b);
  assert.equal(await b.evaluate('!!document.querySelector(".klar-context-area--active")'), true, 'a held finger marks the area');
  await touch('touchEnd');
  await frames(b);
  await sleep(300);
  assert.equal(await b.evaluate(menuOpen), true, 'lifting the finger opens the menu, and no click closes it');
  assert.deepEqual(b.errors, []);
});

// Controls that a mouse reveals on hover must be there without hover (hover: none, coarse pointer).
test('touch device: the inline-edit pencil is visible without hover', { timeout: 60000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser();
  t.after(() => b.close());
  await b.send('Emulation.setTouchEmulationEnabled', { enabled: true, maxTouchPoints: 5 });
  await media(b, [{ name: 'hover', value: 'none' }, { name: 'pointer', value: 'coarse' }, { name: 'any-hover', value: 'none' }, { name: 'any-pointer', value: 'coarse' }]);

  await open(b, base, 'forms', '!!document.querySelector(".klar-inline-edit__pencil")');
  const seen = await b.evaluate(`(() => { const e = document.querySelector(".klar-inline-edit__pencil"); const s = getComputedStyle(e);
    return { opacity: s.opacity, visibility: s.visibility, display: s.display, hover: matchMedia("(hover: none)").matches }; })()`);
  assert.equal(seen.hover, true, 'the page sees a device without hover');
  assert.equal(seen.opacity, '1', 'the pencil is opaque without hover');
  assert.equal(seen.visibility, 'visible');
  assert.notEqual(seen.display, 'none');
  assert.deepEqual(b.errors, []);
});
