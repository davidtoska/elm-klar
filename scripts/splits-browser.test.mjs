// Smoke tests, in a real browser (CDP), for components whose modules were split into
// submodules (DateRangePicker, MultiSelect, ApprovalFlow, JsonViewer) and for
// SegmentedControl, on their website gallery pages. Each case loads its page, checks that
// it renders without console errors and uses the component with real key and mouse events:
//   1. DateRangePicker ("Date and time", field "range-default"): the button opens the popup
//      with the focus on a day; arrows and Enter choose the start and the end; the popup
//      closes, the focus returns to the "from" field and both fields hold the period;
//   2. MultiSelect ("Choosing", "multi-teams"): a chip's remove button removes that chip;
//      ArrowDown opens the list, arrows and Enter add a chip, Escape closes it and puts the
//      focus back on the trigger;
//   3. ApprovalFlow ("Roles and approvals", "credit-note-flow"): Approve by keyboard goes busy
//      with the focus kept, then the flow takes the step: step 2 approved, step 3 current, the
//      focus on the flow and its live line says step 3 of 3;
//   4. JsonViewer ("Data display", "json-response"): ArrowLeft collapses the focused root,
//      ArrowRight expands it, then ArrowRight on a collapsed node expands it and ArrowLeft
//      collapses it again; Home goes to the root;
//   5. SegmentedControl ("Forms", "seg-period-group"): ArrowRight/ArrowLeft move the checked
//      radio and the focus together.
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
const q = s => JSON.stringify(s);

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

// Two animation frames and a short pause: Elm draws in requestAnimationFrame.
async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 80))))'); }
async function press(b, key) { await b.key(key); await frames(b); }

async function open(b, base, slug, ready) {
  await b.send('Emulation.setDeviceMetricsOverride', { width: 1500, height: 1000, deviceScaleFactor: 1, mobile: false });
  await b.navigate('about:blank');
  await b.navigate(`${base}/#/components/${slug}`);
  await b.wait(ready, `${slug} page`);
  await frames(b);
}
const focus = b => b.evaluate('(() => { const a = document.activeElement; return a ? { id: a.id, tag: a.tagName, label: a.getAttribute("aria-label") || (a.textContent || "").trim().slice(0, 60) } : null; })()');

test('Split component modules on their gallery pages', { timeout: 300000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser({ waitMs: 60000, commandMs: 60000 });
  t.after(() => b.close());

  await t.test('1. DateRangePicker: choose a period with the keyboard', async () => {
    await open(b, base, 'date-and-time', '!!document.getElementById("range-default-from")');
    const values = () => b.evaluate('({ from: document.getElementById("range-default-from").value, to: document.getElementById("range-default-to").value, open: document.getElementById("range-default-button").getAttribute("aria-expanded") })');
    assert.deepEqual(await values(), { from: '', to: '', open: 'false' });
    await b.click('#range-default-button'); await frames(b);
    assert.equal((await values()).open, 'true');
    assert.ok(await b.evaluate('!!document.getElementById("range-default-popup")'), 'the popup is shown');
    let f = await focus(b);
    assert.match(f.id, /^range-default-popup-cal-d-\d{4}-\d\d-\d\d$/, `the focus is on a day: ${JSON.stringify(f)}`);
    const start = f.id;
    await press(b, 'ArrowRight');
    await press(b, 'Enter');
    let v = await values();
    assert.match(v.from, /^\d{4}-\d\d-\d\d$/, `Enter on a day sets the start: ${JSON.stringify(v)}`);
    assert.equal(v.to, '', 'the end is still open');
    assert.equal(v.open, 'true', 'the popup waits for the end');
    assert.notEqual((await focus(b)).id, start, 'the arrow moved the focus');
    await press(b, 'ArrowRight'); await press(b, 'ArrowRight');
    await press(b, 'Enter');
    v = await values();
    assert.match(v.to, /^\d{4}-\d\d-\d\d$/, `Enter again sets the end: ${JSON.stringify(v)}`);
    assert.ok(v.to > v.from, `the period runs forward: ${JSON.stringify(v)}`);
    assert.equal(v.open, 'false', 'the popup closes');
    assert.equal((await focus(b)).id, 'range-default-from', 'the focus returns to the "from" field');
    assert.deepEqual(b.errors, [], 'no console errors');
  });

  await t.test('2. MultiSelect: remove a chip, add one from the list with the keyboard', async () => {
    await open(b, base, 'choosing', '!!document.getElementById("multi-teams")');
    const info = () => b.evaluate(`({
      chips: [...document.querySelectorAll('[id^="multi-teams-chip-"]')].map(x => x.getAttribute('aria-label')),
      open: document.getElementById('multi-teams').getAttribute('aria-expanded'),
      selected: [...document.querySelectorAll('#multi-teams-listbox [role=option][aria-selected=true], [id^="multi-teams-opt-"][aria-selected=true]')].length
    })`);
    let s = await info();
    assert.deepEqual(s.chips, ['Remove Operations', 'Remove Sales', 'Remove Miscellaneous']);
    await b.click('#multi-teams-chip-1'); await frames(b);
    s = await info();
    assert.deepEqual(s.chips, ['Remove Operations', 'Remove Miscellaneous'], 'Sales is gone');
    assert.equal(s.open, 'false');
    await b.evaluate('document.getElementById("multi-teams").focus()');
    await press(b, 'ArrowDown');
    s = await info();
    assert.equal(s.open, 'true', 'ArrowDown opens the list');
    assert.equal((await focus(b)).id, 'multi-teams-search', 'the focus goes to the search box');
    await press(b, 'ArrowDown');
    await press(b, 'Enter');
    s = await info();
    assert.deepEqual(s.chips, ['Remove Operations', 'Remove Miscellaneous', 'Remove Sales'], `Enter adds the highlighted option: ${JSON.stringify(s)}`);
    assert.equal(s.open, 'true', 'a multiple choice stays open');
    await press(b, 'Escape');
    s = await info();
    assert.equal(s.open, 'false', 'Escape closes the list');
    assert.equal((await focus(b)).id, 'multi-teams', 'the focus returns to the trigger');
    assert.deepEqual(b.errors, [], 'no console errors');
  });

  await t.test('3. ApprovalFlow: Approve by keyboard moves the flow to the next step', async () => {
    await open(b, base, 'access', '!!document.getElementById("credit-note-flow")');
    const flow = () => b.evaluate(`(() => {
      const f = document.getElementById('credit-note-flow');
      return { summary: f.querySelector('.klar-approval__summary').innerText.trim(),
        steps: [...f.querySelectorAll('.klar-approval__step')].map(x => x.className.replace('klar-approval__step ', '').replace(/klar-approval__step--/g, '')),
        buttons: [...f.querySelectorAll('button')].map(x => x.textContent.trim()) };
    })()`);
    let s = await flow();
    assert.equal(s.summary, 'In progress: step 2 of 3 (Finance)');
    assert.deepEqual(s.buttons, ['Approve', 'Return for changes', 'Reject']);
    await b.evaluate('[...document.getElementById("credit-note-flow").querySelectorAll("button")].find(x => x.textContent.trim() === "Approve").focus()');
    await press(b, 'Enter');
    await b.wait('document.getElementById("credit-note-flow").querySelector(".klar-approval__summary").innerText.includes("step 3 of 3")', 'step 3 of 3');
    await frames(b);
    s = await flow();
    assert.equal(s.summary, 'In progress: step 3 of 3 (Director)');
    assert.deepEqual(s.steps.map(x => x.split(' ')[0]), ['approved', 'approved', 'in-progress']);
    assert.deepEqual(s.buttons, [], 'the viewer is no longer a pending approver');
    assert.equal((await focus(b)).id, 'credit-note-flow', 'the focus moves to the flow when its button goes away');
    assert.deepEqual(b.errors, [], 'no console errors');
  });

  await t.test('4. JsonViewer: expand and collapse nodes with the arrow keys', async () => {
    await open(b, base, 'data-display', '!!document.querySelector("#json-response [role=tree]")');
    const tree = () => b.evaluate(`(() => {
      const items = [...document.querySelectorAll('#json-response [role=treeitem]')];
      const a = document.activeElement;
      return { count: items.length, focus: a && a.id, level: a && a.getAttribute('aria-level'), expanded: a && a.getAttribute('aria-expanded'),
        keys: items.map(x => x.querySelector('.klar-json__key') && x.querySelector('.klar-json__key').textContent) };
    })()`);
    const before = await tree();
    assert.ok(before.count > 5, JSON.stringify(before));
    assert.ok(before.keys.includes('"order"'), 'the order node is a row');
    await b.evaluate('document.querySelector("#json-response [role=treeitem]").focus()');
    await press(b, 'ArrowLeft');
    let s = await tree();
    assert.deepEqual([s.count, s.expanded], [1, 'false'], `ArrowLeft collapses the root: ${JSON.stringify(s)}`);
    await press(b, 'ArrowRight');
    s = await tree();
    assert.deepEqual([s.count, s.expanded], [before.count, 'true'], `ArrowRight expands it: ${JSON.stringify(s)}`);
    // The collapsed "order" node (a '+' in the tree): focus it, expand it, collapse it.
    await b.evaluate(`[...document.querySelectorAll('#json-response [role=treeitem]')].find(x => x.querySelector('.klar-json__key') && x.querySelector('.klar-json__key').textContent === '"order"').focus()`);
    s = await tree();
    assert.equal(s.expanded, 'false', 'the order node starts collapsed');
    await press(b, 'ArrowRight');
    const opened = await tree();
    assert.equal(opened.expanded, 'true', `ArrowRight expands the order node: ${JSON.stringify(opened)}`);
    assert.ok(opened.count > before.count, `its children show: ${before.count} then ${opened.count}`);
    assert.equal(opened.focus, s.focus, 'the focus stays on the node');
    await press(b, 'ArrowLeft');
    s = await tree();
    assert.deepEqual([s.count, s.expanded], [before.count, 'false'], `ArrowLeft collapses it again: ${JSON.stringify(s)}`);
    await press(b, 'Home');
    s = await tree();
    assert.equal(s.level, '1', `Home goes to the root: ${JSON.stringify(s)}`);
    assert.deepEqual(b.errors, [], 'no console errors');
  });

  await t.test('5. SegmentedControl: arrow keys move the checked radio with the focus', async () => {
    await open(b, base, 'forms', '!!document.querySelector("#seg-period-group")');
    const s = () => b.evaluate(`(() => {
      const g = document.querySelector('#seg-period-group');
      const radios = [...g.querySelectorAll('input[type=radio]')];
      return { labels: radios.map(r => r.parentElement.textContent.trim()), checked: radios.findIndex(r => r.checked), focused: radios.indexOf(document.activeElement) };
    })()`);
    let v = await s();
    assert.deepEqual(v.labels.slice(0, 3), ['Day', 'Week', 'Month']);
    assert.equal(v.checked, 1, 'Week starts checked');
    await b.evaluate('document.querySelectorAll("#seg-period-group input[type=radio]")[1].focus()');
    await press(b, 'ArrowRight');
    v = await s();
    assert.deepEqual([v.checked, v.focused], [2, 2], `ArrowRight checks Month: ${JSON.stringify(v)}`);
    await press(b, 'ArrowLeft'); await press(b, 'ArrowLeft');
    v = await s();
    assert.deepEqual([v.checked, v.focused], [0, 0], `two ArrowLeft check Day: ${JSON.stringify(v)}`);
    assert.deepEqual(b.errors, [], 'no console errors');
  });
});
