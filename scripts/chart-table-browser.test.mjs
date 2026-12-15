// Two accessibility checks in a real browser (CDP, real key events) on the gallery:
//   1. Klar.Chart's hidden data table (the screen-reader alternative) on the Data display
//      page: the chart "Warehouse utilization per day" has 365 points (more than 120), so its
//      table must be one <table> with a caption and 365 body rows, and no <details> disclosure
//      (an earlier version split the rows past 120 into a second table behind a <details>);
//   2. Klar.SegmentedControl on the Forms page ("Period"): role radiogroup with an accessible
//      name, ArrowRight/ArrowLeft move the checked radio (the disabled "Year" is skipped), Tab
//      leaves the group.
// KLAR_WEBSITE_MAIN (a path) serves another main.js than website/main.js.
// Run alone: node --test scripts/chart-table-browser.test.mjs (after npm run build:website:
// a stale website/main.js predates the one-table change and fails case 1).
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

async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 50))))'); }

async function load(b, base, page, ready) {
  await b.navigate('about:blank');
  await b.navigate(`${base}/#/components/${page}`, { until: `location.hash === "#/components/${page}"` });
  await b.wait(ready, `the ${page} page`);
  await frames(b);
}

test('Chart data table and SegmentedControl keyboard, in a browser', { timeout: 300000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser({ waitMs: 30000, commandMs: 60000 });
  t.after(() => b.close());

  await t.test('1. a chart with 365 points has one captioned table with 365 rows and no <details>', async () => {
    const caption = 'Warehouse utilization per day';
    await load(b, base, 'data-display', `[...document.querySelectorAll('.klar-sr-only table caption')].some(c => c.textContent.trim() === ${JSON.stringify(caption)})`);
    const s = await b.evaluate(`(() => {
      const tables = [...document.querySelectorAll('.klar-sr-only table')].filter(t => t.caption && t.caption.textContent.trim().startsWith(${JSON.stringify(caption)}));
      const table = tables[0];
      // the chart's own block: the wrapper of the table and its siblings
      const block = table.closest('.klar-sr-only').parentElement;
      return {
        tables: tables.map(t => t.caption.textContent.trim()),
        caption: table.caption.textContent.trim(),
        tbodies: table.tBodies.length,
        rows: table.tBodies[0].rows.length,
        firstRow: table.tBodies[0].rows[0].textContent.trim(),
        details: block.querySelectorAll('details').length,
        foot: !!table.tFoot,
        anyDetailsInTable: !!table.closest('details'),
      };
    })()`);
    assert.deepEqual(s.tables, [caption], `the 365 points must be ONE table (a second "Rows 121 to 365" table means the table is still split, or main.js is stale): ${JSON.stringify(s)}`);
    assert.equal(s.caption, caption);
    assert.equal(s.tbodies, 1, JSON.stringify(s));
    assert.equal(s.rows, 365, `the body has a row for every one of the 365 points: ${JSON.stringify(s)}`);
    assert.ok(s.firstRow.includes('Day 1'), JSON.stringify(s));
    assert.equal(s.foot, false, 'nothing is left out, so no truncation note');
    assert.equal(s.details, 0, `no <details> disclosure beside the table: ${JSON.stringify(s)}`);
    assert.equal(s.anyDetailsInTable, false);
    assert.deepEqual(b.errors, [], 'no console errors');
  });

  await t.test('2. SegmentedControl: role radiogroup with a name, arrows move the checked radio, Tab leaves', async () => {
    await load(b, base, 'forms', '!!document.querySelector("#seg-period-group")');
    const info = await b.evaluate(`(() => {
      const g = document.querySelector('#seg-period-group');
      const label = document.getElementById(g.getAttribute('aria-labelledby'));
      const radios = [...g.querySelectorAll('input[type=radio]')];
      return { role: g.getAttribute('role'), name: label ? label.textContent.trim() : null,
        radios: radios.map(r => r.parentElement.textContent.trim()), checked: radios.findIndex(r => r.checked),
        disabled: radios.map(r => r.disabled) };
    })()`);
    assert.equal(info.role, 'radiogroup', JSON.stringify(info));
    assert.equal(info.name, 'Period', `the group is named by its label: ${JSON.stringify(info)}`);
    assert.deepEqual(info.radios, ['Day', 'Week', 'Month', 'Year']);
    assert.equal(info.checked, 1, `Week starts checked: ${JSON.stringify(info)}`);

    const state = () => b.evaluate(`(() => {
      const g = document.querySelector('#seg-period-group');
      const radios = [...g.querySelectorAll('input[type=radio]')];
      const a = document.activeElement;
      return { checked: radios.findIndex(r => r.checked), focused: radios.indexOf(a), inGroup: g.contains(a), active: a && (a.id || a.tagName) };
    })()`);
    // Focus the checked radio as Tab into the group would, then use real key events.
    await b.evaluate(`document.querySelectorAll('#seg-period-group input[type=radio]')[1].focus()`);
    await frames(b);
    let s = await state();
    assert.deepEqual([s.checked, s.focused], [1, 1], JSON.stringify(s));
    await b.key('ArrowRight');
    s = await state();
    assert.deepEqual([s.checked, s.focused], [2, 2], `ArrowRight checks Month: ${JSON.stringify(s)}`);
    await b.key('ArrowRight');
    s = await state();
    assert.ok(s.checked === 0 || s.checked === 2, `the disabled Year is never checked: ${JSON.stringify(s)}`);
    assert.notEqual(s.checked, 3, JSON.stringify(s));
    await b.key('ArrowLeft');
    s = await state();
    assert.equal(s.focused, s.checked, `focus and the checked radio stay together: ${JSON.stringify(s)}`);
    assert.equal(s.inGroup, true);
    // Land on Week, then Tab out.
    await b.evaluate(`document.querySelectorAll('#seg-period-group input[type=radio]')[1].click()`);
    await b.evaluate(`document.querySelectorAll('#seg-period-group input[type=radio]')[1].focus()`);
    await frames(b);
    await b.key('ArrowRight');
    s = await state();
    assert.equal(s.checked, 2, JSON.stringify(s));
    await b.key('Tab');
    s = await state();
    assert.equal(s.inGroup, false, `Tab leaves the group in one press: ${JSON.stringify(s)}`);
    assert.equal(s.checked, 2, 'Tab does not change the choice');
    assert.deepEqual(b.errors, [], 'no console errors');
  });
});
