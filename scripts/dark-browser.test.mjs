// Dark-mode sweep in a real browser: every component page of the website is opened with the
// Dark colour mode selected and checked for (1) console errors, (2) inline hard-coded light
// backgrounds and (3) low-contrast text (computed colour against the nearest opaque background,
// threshold 3:1, sampled and capped per page). Findings fail the test unless listed in `known`
// (page + key + reason); stale entries fail too. Set KLAR_SITE to test another build directory.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from './lib/browser.mjs';

const site = path.resolve(process.env.KLAR_SITE || fileURLToPath(new URL('../website/', import.meta.url))) + path.sep;
const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json', '.svg': 'image/svg+xml' };
const minimumContrast = 3;
const textSampleCap = 150;

// Known findings: { page, kind, key, source: 'library' | 'website' | 'false-positive', reason }.
// `key` is matched as a substring of the finding's key (selector and colours).
const known = [
  ...['klar', 'theme', 'color', 'settings', 'locale'].flatMap(page => [
    { page, kind: 'inline-light', key: 'swatch-color inline background #ffffff', source: 'false-positive', reason: 'the palette swatch deliberately shows the white token' },
    { page, kind: 'low-contrast', key: 'swatch-color #eef0f1 on #d29b2d', source: 'website', reason: 'the amber-500 palette swatch labels itself with the light dark-mode text colour (2.17:1)' },
  ]),
];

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

// Like b.wait, with a longer deadline: the first load of the large website bundle can be slow on a busy machine.
async function patient(b, expression, description, seconds = 45) {
  const deadline = Date.now() + seconds * 1000;
  while (Date.now() < deadline) {
    try { if (await b.evaluate(expression)) return; } catch { /* the page is still loading */ }
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  throw new Error(`Timed out waiting for ${description}`);
}

const frames = b => b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 60))))');

const domChecks = `(() => {
  const cap = ${textSampleCap}, min = ${minimumContrast};
  const canvas = document.createElement('canvas'); canvas.width = canvas.height = 1;
  const ctx = canvas.getContext('2d', { willReadFrequently: true });
  const cache = new Map();
  const parse = s => {
    if (cache.has(s)) return cache.get(s);
    ctx.clearRect(0, 0, 1, 1); ctx.fillStyle = '#000'; ctx.fillStyle = s; ctx.fillRect(0, 0, 1, 1);
    const d = ctx.getImageData(0, 0, 1, 1).data;
    // Premultiplied round trip loses precision at low alpha; fine for a 3:1 check.
    const c = [d[0], d[1], d[2], d[3] / 255]; cache.set(s, c); return c;
  };
  const lum = c => { const f = v => { v /= 255; return v <= 0.03928 ? v / 12.92 : Math.pow((v + 0.055) / 1.055, 2.4); }; return 0.2126 * f(c[0]) + 0.7152 * f(c[1]) + 0.0722 * f(c[2]); };
  const ratio = (a, b) => { const x = lum(a), y = lum(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); };
  const over = (top, under) => { const a = top[3]; return [0, 1, 2].map(i => top[i] * a + under[i] * (1 - a)).concat([1]); };
  const hex = c => '#' + [0, 1, 2].map(i => Math.round(c[i]).toString(16).padStart(2, '0')).join('');
  const sel = e => { let s = e.localName; if (e.id) s += '#' + e.id; if (typeof e.className === 'string' && e.className.trim()) s += '.' + e.className.trim().split(/\\s+/)[0]; return s; };
  const visible = e => { const r = e.getBoundingClientRect(); if (r.width < 1 || r.height < 1) return false; const s = getComputedStyle(e); return s.visibility === 'visible' && s.display !== 'none'; };
  // Nearest opaque background, compositing translucent layers; null when an image/gradient is in the way.
  const background = e => {
    const layers = [];
    for (let n = e; n && n.nodeType === 1; n = n.parentElement) {
      const s = getComputedStyle(n);
      if (s.backgroundImage !== 'none') return null;
      const c = parse(s.backgroundColor);
      if (c[3] > 0) { layers.push(c); if (c[3] >= 0.99) break; }
    }
    let base = [255, 255, 255, 1];
    if (!layers.length || layers[layers.length - 1][3] < 0.99) base = parse(getComputedStyle(document.documentElement).colorScheme.includes('dark') ? '#121212' : '#ffffff');
    return layers.reverse().reduce((under, top) => over(top, under), base);
  };
  const out = [];
  const seen = new Set();
  // (2) inline style hard-coded light backgrounds.
  for (const e of document.querySelectorAll('[style]')) {
    const st = e.style;
    for (const prop of ['backgroundColor', 'background']) {
      const v = st[prop];
      if (!v || !visible(e)) continue;
      const m = v.match(/#[0-9a-f]{3,8}\\b|rgba?\\([^)]*\\)|\\b(white|snow|ivory|whitesmoke)\\b/i);
      if (!m) continue;
      const c = parse(m[0]);
      if (c[3] > 0.5 && lum(c) > 0.7) {
        const key = sel(e) + ' inline ' + prop + ' ' + hex(c);
        if (!seen.has(key)) { seen.add(key); out.push({ kind: 'inline-light', key, html: e.outerHTML.slice(0, 150) }); }
      }
    }
  }
  // (3) low-contrast text, sampled across the page in document order.
  const walker = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  const elements = [], taken = new Set();
  for (let n = walker.nextNode(); n; n = walker.nextNode()) {
    if (!n.nodeValue.trim()) continue;
    const e = n.parentElement;
    if (!e || ['SCRIPT', 'STYLE', 'NOSCRIPT', 'OPTION'].includes(e.tagName) || taken.has(e)) continue;
    taken.add(e); elements.push(e);
  }
  const step = Math.max(1, Math.ceil(elements.length / cap));
  for (let i = 0; i < elements.length; i += step) {
    const e = elements[i];
    if (!visible(e) || e.closest('[disabled],[aria-disabled="true"],[inert]')) continue;
    const s = getComputedStyle(e);
    if (parseFloat(s.opacity) < 1 || parseFloat(s.fontSize) < 3 || parse(s.color)[3] < 0.05) continue; // deliberately invisible text
    const bg = background(e);
    if (!bg) continue;
    const fg = over(parse(s.color), bg);
    const r = ratio(fg, bg);
    if (r < min) {
      const key = sel(e) + ' ' + hex(fg) + ' on ' + hex(bg);
      if (!seen.has(key)) { seen.add(key); out.push({ kind: 'low-contrast', key, ratio: Math.round(r * 100) / 100, html: e.outerHTML.slice(0, 150) }); }
    }
  }
  return { findings: out, sampled: Math.ceil(elements.length / step), total: elements.length, dark: lum(background(document.body) || [255, 255, 255]) };
})()`;

test('component pages in dark mode: console errors, inline light colours, text contrast', { timeout: 150000 }, async t => {
  const started = Date.now();
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser();
  t.after(() => b.close());

  await b.send('Page.navigate', { url: `${base}/#/components` });
  await patient(b, 'document.querySelectorAll("a[href^=\\"#/components/\\"]").length > 5', 'the component links');
  const pages = await b.evaluate('[...new Set([...document.querySelectorAll("a[href^=\\"#/components/\\"]")].map(a => a.getAttribute("href").slice("#/components/".length)))]');
  assert.ok(pages.length > 20, `component pages found: ${pages.length}`);

  await b.click('label.klar-segmented__item', 'Dark');
  await b.wait('(() => { const c = getComputedStyle(document.body).backgroundColor.match(/\\d+/g).map(Number); return c[0] + c[1] + c[2] < 200; })()', 'the dark page background');

  const findings = [];
  let sampled = 0;
  for (const page of pages) {
    const before = b.errors.length;
    await b.evaluate(`location.hash = "#/components/${page}"`);
    await b.wait(`location.hash === "#/components/${page}" && document.getElementById("klar-website-content")?.textContent.length > 50`, page);
    await frames(b);
    const t0 = Date.now();
    const result = await b.evaluate(domChecks);
    if (process.env.KLAR_DEBUG) console.log(page, Date.now() - t0, result.total, result.findings.length);
    sampled += result.sampled;
    if (result.dark > 0.2) findings.push({ page, kind: 'not-dark', key: 'page background is light after selecting Dark' });
    for (const f of result.findings) findings.push({ page, ...f });
    // The static server has no /__playground endpoint: its 404s are expected.
    for (const error of b.errors.slice(before)) {
      const text = JSON.stringify(error);
      if (/__playground|Failed to load resource/.test(text)) continue;
      findings.push({ page, kind: 'console-error', key: text.slice(0, 200) });
    }
  }

  const used = new Set();
  const fresh = findings.filter(f => {
    const i = known.findIndex(k => k.page === f.page && k.kind === f.kind && f.key.includes(k.key));
    if (i < 0) return true;
    used.add(i);
    return false;
  });
  const stale = known.filter((k, i) => !used.has(i));
  const seconds = ((Date.now() - started) / 1000).toFixed(1);
  console.log(`dark sweep: ${pages.length} pages, ${sampled} text samples in ${seconds}s, ${findings.length} findings, ${fresh.length} new`);
  assert.deepEqual(fresh, [], 'new dark-mode findings:\n' + JSON.stringify(fresh, null, 1));
  assert.deepEqual(stale, [], 'known entries that no longer occur - remove them');
});
