// Real-browser check of Tree.virtual (website, Tree section, "A large tree drawn in a window"),
// with real CDP key and mouse events: few rows drawn, rows exactly 32px, End/Home/ArrowDown keep the
// focused row inside the scroll box, scrolling draws new rows, the filter works, no console errors.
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

async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 150))))'); }
const codes = { Home: 36, End: 35, ArrowDown: 40, ArrowUp: 38 };
async function press(b, key, times = 1) {
  for (let i = 0; i < times; i++) {
    await b.send('Input.dispatchKeyEvent', { type: 'rawKeyDown', key, code: key, windowsVirtualKeyCode: codes[key] });
    await b.send('Input.dispatchKeyEvent', { type: 'keyUp', key, code: key, windowsVirtualKeyCode: codes[key] });
    await frames(b);
  }
}

const tree = `document.querySelector('[aria-label="Regions and warehouses"][role=tree]')`;
const rows = `[...${tree}.querySelectorAll('[role=treeitem]')]`;
// The scroll box of the virtual tree.
const box = `${tree}.querySelector('[role=treeitem]').closest('.klar-tree__scroll')`;
const inside = `(() => { const bx = ${box}.getBoundingClientRect(); const r = document.activeElement.getBoundingClientRect(); return { top: r.top, bottom: r.bottom, boxTop: bx.top, boxBottom: bx.bottom, ok: r.top >= bx.top - 0.5 && r.bottom <= bx.bottom + 0.5 }; })()`;

test('Tree.virtual in a real browser', { timeout: 180000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser();
  t.after(() => b.close());
  await b.navigate('about:blank');
  await b.navigate(base + '/#/components/tree');
  await b.wait(`!!${tree}`);
  await b.evaluate(`${tree}.closest('.klar-tree-wrap').scrollIntoView({block: 'center'})`);
  await frames(b);

  await t.test('only the rows in view are drawn, each 32px high', async () => {
    const n = await b.evaluate(`${rows}.length`);
    console.log('rows drawn:', n);
    assert.ok(n > 0 && n <= 40, `at most 40 rows drawn, got ${n}`);
    const heights = await b.evaluate(`${rows}.map(r => r.getBoundingClientRect().height)`);
    assert.ok(heights.every(h => h === 32), 'heights: ' + [...new Set(heights)]);
    const clip = await b.evaluate(`${rows}.map(r => r.scrollHeight)`);
    console.log('row scrollHeight values:', [...new Set(clip)]);
    assert.ok(clip.every(h => h <= 32), 'rows do not overflow 32px');
    assert.equal(await b.evaluate(`${rows}[0].getAttribute('aria-setsize')`), '200');
  });

  await t.test('End and Home keep the focused row visible', async () => {
    await b.evaluate(`${rows}[0].focus()`);
    await frames(b);
    await press(b, 'End');
    await b.wait(`document.activeElement.textContent.includes('Warehouse 200-50')`, 'last row focused');
    const r = await b.evaluate(inside);
    console.log('End:', JSON.stringify(r), 'drawn:', await b.evaluate(`${rows}.length`));
    assert.ok(r.ok, 'last row inside the box');
    assert.equal(await b.evaluate(`document.activeElement.getAttribute('role')`), 'treeitem');
    await press(b, 'Home');
    await b.wait(`document.activeElement.getAttribute('aria-level') === '1' && document.activeElement.getAttribute('aria-posinset') === '1'`, 'first row focused');
    assert.ok((await b.evaluate(inside)).ok, 'first row inside the box');
  });

  await t.test('ArrowDown x20 from the top keeps the row visible', async () => {
    for (let i = 1; i <= 20; i++) {
      await press(b, 'ArrowDown');
      const r = await b.evaluate(inside);
      assert.ok(r.ok, `after ${i} presses: ${JSON.stringify(r)}`);
    }
    assert.equal(await b.evaluate(`document.activeElement.getAttribute('aria-level') + ':' + document.activeElement.getAttribute('aria-posinset')`), '2:20');
    assert.ok(await b.evaluate(`${rows}.length`) <= 40);
  });

  await t.test('scrolling to the middle draws other rows', async () => {
    const before = await b.evaluate(`${rows}.map(r => r.textContent).join('|')`);
    await b.evaluate(`(() => { const bx = ${box}; bx.scrollTop = (bx.scrollHeight - bx.clientHeight) / 2; bx.dispatchEvent(new Event('scroll')); })()`);
    await b.wait(`${rows}.map(r => r.textContent).join('|') !== ${JSON.stringify(before)}`, 'new rows drawn');
    await frames(b);
    const n = await b.evaluate(`${rows}.length`);
    const pos = await b.evaluate(`Number(${rows}[0].getAttribute('aria-posinset')) + ':' + ${rows}[0].textContent.trim().slice(0, 20)`);
    console.log('middle: drawn', n, 'first', pos);
    assert.ok(n > 0 && n <= 40);
    assert.ok((await b.evaluate(`${rows}.map(r => r.getBoundingClientRect().height)`)).every(h => h === 32));
  });

  await t.test('the filter shows the matches', async () => {
    const input = `${tree}.closest('section, div[class]').parentElement.querySelector('input[type=search], input')`;
    const selector = await b.evaluate(`(() => { let e = ${tree}; while (e && !e.querySelector('input')) e = e.parentElement; const i = e.querySelector('input'); i.id = i.id || 'virtual-filter'; return '#' + i.id; })()`);
    void input;
    await b.text(selector, 'Region 120');
    await b.wait(`${rows}.some(r => /Region 120/.test(r.textContent))`, 'matches shown');
    const texts = await b.evaluate(`${rows}.map(r => r.textContent.trim())`);
    console.log('filter rows:', texts.length, texts.slice(0, 3));
    assert.ok(texts.length <= 40 && texts.every(x => /Region 120/.test(x)), 'only matches: ' + texts.slice(0, 5));
  });

  await t.test('compact density, if the page has the toggle', async () => {
    const info = await b.evaluate(`({ buttons: [...document.querySelectorAll('button, [role=radio], [role=tab]')].map(e => e.textContent.trim()).filter(x => /compact/i.test(x)).slice(0, 5) })`);
    console.log('density controls:', JSON.stringify(info));
  });

  await t.test('no console errors', () => {
    // The static server has no playground backend: that 404 is not a page error.
    const real = b.errors.filter(e => !/__playground/.test(JSON.stringify(e)));
    assert.deepEqual(real, []);
  });
});
