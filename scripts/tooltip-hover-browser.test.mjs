// WCAG 1.4.13 "Hoverable" in a real browser: a tip made by Tooltip.wrap stays visible while
// the pointer moves from the element across the gap onto the tip itself, and goes when the
// pointer leaves both. Headless Chrome over CDP; the only process started is the browser
// (closed by the test) and a static server (closed too).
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

async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 150))))'); }
// Two animation frames after the Elm app has rendered, so layout is settled before geometry is read.
async function open(b, base, page, ready) {
  // The page sometimes renders a route after the first paint only; one reload settles it.
  for (let attempt = 0; ; attempt++) {
    await b.navigate('about:blank');
    // Not b.navigate for the page: it waits for the exact URL, which the site may rewrite.
    await b.send('Page.navigate', { url: `${base}/#/components/${page}` });
    // `document.body` is null while a slow machine still parses the new document.
    try { await b.wait(`!!document.body && document.body.innerText.length > 50 && ${ready}`, 'the page to render'); break; } catch (error) { if (attempt === 2) throw error; }
  }
  await frames(b);
}

test('a wrapped tooltip stays while the pointer moves from the element onto the tip', { timeout: 120000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser({ waitMs: 45000 });
  t.after(() => b.close());

  // The tip shows on hover only where the primary pointer can hover (`@media (hover: hover)`).
  // Headless Chrome on a Linux runner without a mouse (GitHub CI) reports `hover: none`, a
  // touch screen: there is no hover to test (`--blink-settings=primaryHoverType=2,...` at the
  // launch gives it one).
  if (!(await b.evaluate('matchMedia("(hover: hover)").matches'))) {
    t.skip('the browser reports (hover: none): no mouse to hover with');
    return;
  }

  await open(b, base, 'overlays', '!!document.querySelector(".klar-tip-wrap")');
  const wrap = '(document.querySelector(".klar-tip-wrap"))';
  const geometry = await b.evaluate(`(() => {
    const w = ${wrap}; w.scrollIntoView({ block: 'center' });
    const r = w.getBoundingClientRect(); return { x: r.x + r.width / 2, top: r.top, bottom: r.bottom };
  })()`);
  const move = (x, y) => b.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y });
  const shown = () => b.evaluate(`(() => { const t = ${wrap}.querySelector(".klar-tip-bubble"); const s = getComputedStyle(t);
    return s.display !== 'none' && s.opacity === '1'; })()`);
  const settle = () => b.evaluate('new Promise(r => setTimeout(r, 700))');

  await move(geometry.x, (geometry.top + geometry.bottom) / 2);
  await settle();
  assert.equal(await shown(), true, 'the tip shows on hover');

  const bubble = await b.evaluate(`(() => { const r = ${wrap}.querySelector(".klar-tip-bubble").getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2, top: r.top, bottom: r.bottom }; })()`);
  // Walk in small steps across the gap (above or below the element) onto the middle of the tip.
  const from = (geometry.top + geometry.bottom) / 2;
  const steps = 24;
  for (let i = 1; i <= steps; i++) {
    await move(geometry.x + (bubble.x - geometry.x) * i / steps, from + (bubble.y - from) * i / steps);
    assert.equal(await b.evaluate(`getComputedStyle(${wrap}.querySelector(".klar-tip-bubble")).display`), 'block', `the tip is still there at step ${i}`);
  }
  await settle();
  assert.equal(await shown(), true, 'the tip stays while the pointer is on it');
  assert.equal(await b.evaluate(`${wrap}.matches(":hover")`), true, 'the wrap is hovered through the tip');

  await move(5, 5);
  await settle();
  assert.equal(await shown(), false, 'the tip goes when the pointer leaves both');
  assert.deepEqual(b.errors, []);
});
