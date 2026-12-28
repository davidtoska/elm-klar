// Klar.CommandPalette with a `remote` section whose answer arrives after the palette opened,
// in a real browser (CDP, real key events), on the gallery's Overlays page: its palette has
// static sections (Navigation, Actions, Help: items with keywords) and a remote "Orders"
// section that the page fills 700 ms after the query settles (Process.sleep).
// The question (apps/campus/FINDINGS.md, "Palette remote section"): is the first remote hit
// highlighted when it arrives, so Enter runs it without an ArrowDown first?
//   1. static sections match nothing: when the hits arrive the first one is the
//      aria-activedescendant and Enter at once (no ArrowDown) opens that order;
//   2. the Campus pattern: the query typed key by key before the answer, Enter as soon as the
//      hits are drawn;
//   3. a static item matches too: it comes first, is highlighted while the remote loads and
//      stays highlighted when the hits arrive (Enter runs it, not a hit);
//   4. the highlight follows the answer to a changed query (new hits, the first one highlighted);
//   5. Enter in the same task as the answer, before Elm has drawn it (within a frame): the
//      handlers of the last drawn view decide; with nothing runnable drawn, Enter runs nothing
//      and the palette stays open, and the next Enter (one frame later) runs the first hit.
// KLAR_WEBSITE_MAIN (a path) serves another main.js than website/main.js.
// Run alone: node --test scripts/palette-browser.test.mjs (after npm run build:website).
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from './lib/browser.mjs';

const site = fileURLToPath(new URL('../website/', import.meta.url));
const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json', '.svg': 'image/svg+xml' };
const main = process.env.KLAR_WEBSITE_MAIN ? path.resolve(process.env.KLAR_WEBSITE_MAIN) : null;

function serve() {
  const server = http.createServer((request, response) => {
    const name = decodeURIComponent(new URL(request.url, 'http://localhost').pathname);
    const file = name === '/main.js' && main ? main : path.join(site, name === '/' ? 'index.html' : name);
    if ((file !== main && !file.startsWith(site)) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) { response.writeHead(404); response.end(); return; }
    response.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'application/octet-stream', 'Cache-Control': 'no-store' });
    response.end(fs.readFileSync(file));
  });
  return new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(server)));
}

const q = s => JSON.stringify(s);
const input = '#demo-palette-input';
// Two animation frames and a short pause: Elm draws in requestAnimationFrame.
async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 50))))'); }

// What the palette shows: open or not, the highlighted option, the sections, the drawer.
const state = b => b.evaluate(`(() => {
  const box = document.querySelector(${q(input)});
  const active = box && box.getAttribute('aria-activedescendant');
  const option = active && document.getElementById(active);
  const drawer = [...document.querySelectorAll('[role=dialog]')].find(d => !d.closest('.klar-palette') && /ORD-\\d+/.test(d.textContent));
  const toasts = [...document.querySelectorAll('.klar-toast')].map(t => t.textContent.trim());
  return {
    open: !!box,
    query: box ? box.value : null,
    active,
    activeText: option ? option.textContent.trim() : null,
    activeSelected: option ? option.getAttribute('aria-selected') : null,
    groups: [...document.querySelectorAll('.klar-palette [role=group]')].map(g => (g.getAttribute('aria-label') || g.textContent.slice(0, 20))),
    options: [...document.querySelectorAll('.klar-palette [role=option]')].map(o => o.id + ' ' + o.textContent.trim().slice(0, 40)),
    loading: !!document.querySelector('.klar-palette .klar-skeleton, .klar-palette [aria-busy=true]'),
    drawer: drawer ? drawer.textContent.match(/ORD-\\d+/)[0] : null,
    toasts,
    focus: document.activeElement && document.activeElement.id,
  };
})()`);

async function load(b, base) {
  await b.navigate('about:blank');
  await b.navigate(`${base}/#/components/overlays`, { until: 'location.hash === "#/components/overlays"' });
  await b.wait('!!document.querySelector("#open-palette")', 'the palette button');
  await frames(b);
}

// Closes what is open (the palette, an order's drawer), then opens the palette with its button.
async function reopen(b) {
  for (let i = 0; i < 4; i++) {
    const s = await state(b);
    if (!s.open && !s.drawer) break;
    await b.key('Escape');
    await frames(b);
  }
  await b.click('#open-palette');
  await b.wait(`document.activeElement && document.activeElement.id === ${q(input.slice(1))}`, 'focus in the search box');
  await frames(b);
}

// Types the text as one input event (as a paste or a fast typist would).
async function type(b, text) { await b.send('Input.insertText', { text }); await frames(b); }

// Types the text key by key, with real key events, a little faster than the pause the
// palette waits for.
async function typeKeys(b, text) {
  for (const ch of text) {
    await b.send('Input.dispatchKeyEvent', { type: 'keyDown', key: ch, text: ch, unmodifiedText: ch });
    await b.send('Input.dispatchKeyEvent', { type: 'keyUp', key: ch });
    await new Promise(r => setTimeout(r, 60));
  }
  await frames(b);
}

async function replaceQuery(b, text) {
  await b.evaluate(`document.querySelector(${q(input)}).select()`);
  await type(b, text);
}

// The hits of the Orders section are drawn and every one has `name` in it: the answer to
// this query, not the one before.
const hitsFor = name => `(() => {
  const hits = [...document.querySelectorAll('.klar-palette [role=option]')].filter(o => /ORD-\\d+/.test(o.textContent));
  return hits.length > 0 && hits.every(o => o.textContent.toLowerCase().includes(${q(name.toLowerCase())}));
})()`;
const orderOf = text => (text.match(/ORD-\d+/) || [null])[0];

test('CommandPalette: a remote hit that arrives after the palette opened is highlighted, and Enter runs it', { timeout: 300000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser({ waitMs: 30000, commandMs: 60000 });
  t.after(() => b.close());
  await load(b, base);

  await t.test('1. no static match: the first hit is highlighted when it arrives, Enter at once opens it', async () => {
    await reopen(b);
    await type(b, 'cobalt');
    let s = await state(b);
    assert.equal(s.open, true);
    assert.equal(s.active, null, `nothing can run while the Orders section loads: ${JSON.stringify(s)}`);
    await b.wait(hitsFor('cobalt'), 'the hits for "cobalt"');
    s = await state(b);
    assert.equal(s.active, 'demo-palette-option-0', `the first hit is the aria-activedescendant: ${JSON.stringify(s)}`);
    assert.equal(s.activeSelected, 'true', JSON.stringify(s));
    const order = orderOf(s.activeText);
    assert.ok(order && s.options[0].includes(order), JSON.stringify(s));
    // Enter at once, no ArrowDown
    await b.key('Enter');
    await b.wait(`!document.querySelector(${q(input)})`, 'the palette to close');
    await b.wait(`[...document.querySelectorAll('[role=dialog]')].some(d => d.textContent.includes(${q(order)}))`, `the drawer of ${order}`);
    s = await state(b);
    assert.equal(s.drawer, order, JSON.stringify(s));
  });

  await t.test('2. typed key by key before the answer (the Campus pattern): Enter as soon as the hits are drawn', async () => {
    await reopen(b);
    await typeKeys(b, 'Cobalt');
    await b.wait(hitsFor('cobalt'), 'the hits for "Cobalt"');
    const s = await state(b);
    assert.equal(s.active, 'demo-palette-option-0', JSON.stringify(s));
    const order = orderOf(s.activeText);
    assert.ok(order, JSON.stringify(s));
    await b.key('Enter');
    await b.wait(`[...document.querySelectorAll('[role=dialog]')].some(d => !d.closest('.klar-palette') && d.textContent.includes(${q(order)}))`, `the drawer of ${order}`);
    assert.equal((await state(b)).open, false);
  });

  await t.test('3. a static item matches too: it comes first, is highlighted before and after the answer, and Enter runs it', async () => {
    await reopen(b);
    await type(b, 'go to order cobalt');
    let s = await state(b);
    assert.equal(s.active, 'demo-palette-option-0', JSON.stringify(s));
    assert.match(s.activeText, /^Go to order \.\.\./, JSON.stringify(s));
    await b.wait(hitsFor('cobalt'), 'the hits for "cobalt"');
    s = await state(b);
    assert.equal(s.active, 'demo-palette-option-0', `the static item keeps the highlight: ${JSON.stringify(s)}`);
    assert.match(s.activeText, /^Go to order \.\.\./, JSON.stringify(s));
    await b.key('Enter');
    await b.wait(`[...document.querySelectorAll('.klar-toast')].some(t => t.textContent.includes('Go to orders (a demonstration only)'))`, 'the navigation toast');
    s = await state(b);
    assert.equal(s.open, false, JSON.stringify(s));
    assert.equal(s.drawer, null, `no hit ran: ${JSON.stringify(s)}`);
  });

  await t.test('4. a chosen hit that is gone from the next answer: the first new hit is highlighted', async () => {
    await reopen(b);
    await type(b, 'cobalt');
    await b.wait(hitsFor('cobalt'), 'the hits for "cobalt"');
    await b.key('ArrowDown');
    await frames(b);
    let s = await state(b);
    assert.equal(s.active, 'demo-palette-option-1', JSON.stringify(s));
    const chosen = orderOf(s.activeText);
    await replaceQuery(b, 'cobalt energy');
    await b.wait(hitsFor('cobalt energy'), 'the hits for "cobalt energy"');
    s = await state(b);
    assert.ok(!s.options.some(o => o.includes(chosen)), `the chosen ${chosen} is not in the new hits: ${JSON.stringify(s)}`);
    assert.equal(s.active, 'demo-palette-option-0', JSON.stringify(s));
    const order = orderOf(s.activeText);
    await b.key('Enter');
    await b.wait(`[...document.querySelectorAll('[role=dialog]')].some(d => !d.closest('.klar-palette') && d.textContent.includes(${q(order)}))`, `the drawer of ${order}`);
  });

  await t.test('5. Enter in the same task as the answer, before Elm draws it: the last drawn view decides', async () => {
    await reopen(b);
    // The page's pretend backend answers with Process.sleep 700 (a setTimeout of 700 ms):
    // right after that timer's callback (the model has the hits, the view is not drawn yet)
    // a keydown Enter goes to the search box.
    await b.evaluate(`(() => {
      const original = window.__klarSetTimeout || window.setTimeout;
      window.__klarSetTimeout = original;
      window.__palette = { armed: true, result: null };
      window.setTimeout = function (fn, ms, ...rest) {
        if (ms === 700 && window.__palette.armed && typeof fn === 'function') {
          window.__palette.armed = false;
          return original.call(this, function () {
            fn.apply(this, arguments);
            const box = document.querySelector(${q(input)});
            const drawnHits = [...document.querySelectorAll('.klar-palette [role=option]')].filter(o => /ORD-\\d+/.test(o.textContent)).length;
            const before = { active: box && box.getAttribute('aria-activedescendant'), drawnHits };
            box.dispatchEvent(new KeyboardEvent('keydown', { key: 'Enter', code: 'Enter', bubbles: true, cancelable: true }));
            window.__palette.result = { before, stillOpen: !!document.querySelector(${q(input)}) };
            window.setTimeout = original;
          }, ms, ...rest);
        }
        return original.call(this, fn, ms, ...rest);
      };
    })()`);
    try {
      await type(b, 'cobalt');
      await b.wait('!!(window.__palette && window.__palette.result)', 'the answer and the Enter in its task');
      const result = await b.evaluate('window.__palette.result');
      assert.equal(result.before.drawnHits, 0, `the Enter came before the hits were drawn: ${JSON.stringify(result)}`);
      assert.equal(result.before.active, null, JSON.stringify(result));
      // Nothing could run in the drawn view (the section was loading): Enter did nothing.
      assert.equal(result.stillOpen, true, JSON.stringify(result));
      await frames(b);
      const s = await state(b);
      assert.equal(s.open, true, `the palette stays open: ${JSON.stringify(s)}`);
      assert.equal(s.drawer, null, JSON.stringify(s));
      assert.equal(s.active, 'demo-palette-option-0', `one frame later the first hit is highlighted: ${JSON.stringify(s)}`);
      const order = orderOf(s.activeText);
      await b.key('Enter');
      await b.wait(`[...document.querySelectorAll('[role=dialog]')].some(d => !d.closest('.klar-palette') && d.textContent.includes(${q(order)}))`, `the drawer of ${order}`);
    } finally {
      await b.evaluate('window.__klarSetTimeout && (window.setTimeout = window.__klarSetTimeout)');
    }
  });

  await t.test('no script errors', () => {
    assert.deepEqual(b.errors, []);
  });
});
