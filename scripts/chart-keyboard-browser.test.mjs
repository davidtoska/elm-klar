// The keyboard path of a chart in a real browser (Klar.Chart.Keys): a chart is one Tab
// stop, the arrow keys move from category to category through hidden native radios, the
// category under the keyboard is drawn as on hover with its tooltip, the arrow keys never
// select, and Tab leaves the chart. Runs on the built website (npm run build:website).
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

async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 100))))'); }

// The bar chart "Orders per warehouse" of the chart gallery (it has onSelect).
const chart = `Array.from(document.querySelectorAll('figure.klar-chart--bar')).find(f => f.textContent.includes('Orders per warehouse'))`;
const here = b => b.evaluate(`(() => {
  const a = document.activeElement;
  const slot = a.classList.contains('klar-chart__key') ? a.nextElementSibling : null;
  const tip = slot ? getComputedStyle(slot, '::after') : null;
  return {
    key: a.classList.contains('klar-chart__key'),
    inChart: (${chart}).contains(a),
    label: a.getAttribute('aria-label'),
    tip: tip ? tip.content : null,
    tipShown: tip ? tip.display !== 'none' : false,
    washed: slot ? getComputedStyle(slot).backgroundColor !== 'rgba(0, 0, 0, 0)' : false,
  };
})()`);

test('a chart is one Tab stop that the arrow keys walk', { timeout: 120000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser();
  t.after(() => b.close());
  await b.navigate(base + '/#/components/chart');
  await b.wait(`!!(${chart}) && !!(${chart}).querySelector('.klar-chart__key')`, 'the warehouse bar chart');
  await frames(b);

  const shape = await b.evaluate(`(() => {
    const f = ${chart};
    const keys = Array.from(f.querySelectorAll('input.klar-chart__key'));
    const buttons = Array.from(f.querySelectorAll('button.klar-chart__slot'));
    return {
      keys: keys.length,
      groups: new Set(keys.map(k => k.name)).size,
      buttons: buttons.length,
      tabbableButtons: buttons.filter(e => e.tabIndex >= 0).length,
      labels: keys.map(k => k.getAttribute('aria-label')),
    };
  })()`);
  assert.ok(shape.keys >= 2, `radios: ${JSON.stringify(shape)}`);
  assert.equal(shape.groups, 1, 'all radios of one plot share one name');
  assert.equal(shape.buttons, shape.keys, 'a radio per category');
  assert.equal(shape.tabbableButtons, 0, 'the category buttons are out of the Tab order');

  // Into the chart with Tab from the element before its first radio.
  await b.evaluate(`(() => {
    const first = (${chart}).querySelector('.klar-chart__key');
    const all = Array.from(document.querySelectorAll('a[href], button, input, select, textarea, [tabindex]'))
      .filter(e => e.tabIndex >= 0 && !e.disabled && e.getClientRects().length > 0);
    const before = all[all.indexOf(first) - 1];
    before.focus();
    return true;
  })()`);
  await b.key('Tab');
  await frames(b);
  let now = await here(b);
  assert.equal(now.key, true, `Tab lands on a radio: ${JSON.stringify(now)}`);
  assert.equal(now.label, shape.labels[0], 'the first category');
  assert.ok(now.tipShown && now.tip.includes(shape.labels[0].split('. ')[0]), `its tooltip shows: ${JSON.stringify(now)}`);
  assert.ok(now.washed, 'its slot is washed as on hover');

  await b.key('ArrowRight');
  await b.key('ArrowRight');
  await frames(b);
  now = await here(b);
  assert.equal(now.label, shape.labels[2], `two arrows on: ${JSON.stringify(now)}`);
  assert.ok(now.tipShown && now.tip.includes(shape.labels[2].split('. ')[0]), `its tooltip shows: ${JSON.stringify(now)}`);

  await b.key('ArrowLeft');
  await frames(b);
  assert.equal((await here(b)).label, shape.labels[1], 'ArrowLeft goes back');

  // Tab leaves the chart, Shift+Tab comes back to the same category.
  await b.key('Tab');
  await frames(b);
  assert.equal((await here(b)).inChart, false, 'one Tab leaves the chart');
  await b.key('Tab', 8);
  await frames(b);
  now = await here(b);
  assert.equal(now.label, shape.labels[1], `Shift+Tab comes back to where the keyboard was: ${JSON.stringify(now)}`);

  // The labels under every chart of the page, at desktop and phone widths: none cut, none
  // closer than 7 px to the next, none past the chart, and the page does not scroll sideways.
  for (const width of [1600, 1280, 390]) {
    await b.setViewport(width, 900);
    await frames(b);
    const labels = await b.evaluate(`(() => {
      const problems = [];
      let count = 0;
      for (const axis of document.querySelectorAll('.klar-chart__x')) {
        const chart = axis.closest('.klar-chart').getBoundingClientRect();
        if (chart.width === 0) continue;
        const shown = Array.from(axis.querySelectorAll('.klar-chart__xlabel'))
          .filter(e => getComputedStyle(e).display !== 'none')
          .map(e => ({ text: e.textContent, box: e.getBoundingClientRect(), cut: e.scrollWidth > e.clientWidth + 1 }))
          .sort((p, q) => p.box.left - q.box.left);
        count += shown.length;
        shown.forEach((l, i) => {
          if (l.cut && l.box.width < 159) problems.push('cut: ' + l.text);
          if (l.box.right > chart.right + 1 || l.box.left < chart.left - 1) problems.push('outside: ' + l.text);
          if (i > 0 && l.box.left - shown[i - 1].box.right < 7) problems.push('close: ' + shown[i - 1].text + ' ' + l.text);
        });
      }
      const page = document.documentElement;
      if (page.scrollWidth > page.clientWidth) problems.push('the page scrolls sideways');
      return { problems, count };
    })()`);
    assert.ok(labels.count > 20, `labels at ${width}: ${JSON.stringify(labels)}`);
    assert.deepEqual(labels.problems, [], `the axis labels at ${width} px`);
  }
  await b.resetViewport();
  // The playground asks the local compiler, which a static server does not have.
  assert.deepEqual(b.errors.filter(e => !String(e.url || '').includes('/__playground/')), []);
});
