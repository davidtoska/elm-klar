// Klar.Kanban, Klar.FilterBar and Klar.RuleBuilder in a real browser, with real key events
// (CDP), on the website gallery.
// Kanban.allowOverLimit: without it a move passes over the full Picking stage and says so
// (the destination list marks it full); with the gallery's Lead switch on, a card can be moved
// into Picking, the status says it is over the limit and the stage shows "2 / 1" and "WIP
// limit exceeded"; with Lead off again Picking is passed over once more.
// FilterBar and RuleBuilder: every control has an accessible name (read from Chromium's
// accessibility tree, not guessed from attributes), also in the "Add filter" and "Edit filter"
// editors and the JSON panels; the names of a condition's controls ("Field, condition 2") are
// unique within their group; the documented ids exist; no id is used twice on the page, and
// every ARIA reference names an id that exists.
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
async function press(b, key, modifiers = 0) { await b.key(key, modifiers); await frames(b); }

// The controls inside the elements matching `scope` (and those elements themselves when they
// are controls), each with its role and accessible name from the accessibility tree.
const controlSelector = 'input, select, textarea, button, a[href], [role=combobox], [role=checkbox], [role=switch], [role=radio], [role=radiogroup], [role=menuitem], [role=option], [role=listbox], [role=tab], [role=dialog], [role=menu], [contenteditable=true], [tabindex]:not([tabindex="-1"])';
async function controls(b, scope) {
  const count = await b.evaluate(`(() => {
    document.querySelectorAll('[data-qa-control]').forEach(e => e.removeAttribute('data-qa-control'));
    const found = new Set();
    for (const root of document.querySelectorAll(${JSON.stringify(scope)})) {
      if (root.matches(${JSON.stringify(controlSelector)})) found.add(root);
      root.querySelectorAll(${JSON.stringify(controlSelector)}).forEach(e => found.add(e));
    }
    let i = 0;
    for (const e of found) { if (e.getClientRects().length === 0 || e.type === 'hidden') continue; e.setAttribute('data-qa-control', i++); }
    return i;
  })()`);
  await b.send('Accessibility.enable');
  const { root } = await b.send('DOM.getDocument', { depth: -1 });
  const backend = new Map();
  (function walk(node) {
    const a = node.attributes || [];
    for (let i = 0; i < a.length; i += 2) if (a[i] === 'data-qa-control') backend.set(node.backendNodeId, Number(a[i + 1]));
    (node.children || []).forEach(walk);
  })(root);
  const { nodes } = await b.send('Accessibility.getFullAXTree');
  const found = [];
  for (const x of nodes) if (backend.has(x.backendDOMNodeId)) found[backend.get(x.backendDOMNodeId)] = { role: x.role?.value, name: (x.name?.value || '').trim(), ignored: !!x.ignored };
  const html = await b.evaluate(`[...document.querySelectorAll('[data-qa-control]')].map(e => ({ id: e.id, html: e.outerHTML.slice(0, 160) }))`);
  return { count, list: html.map((h, i) => ({ ...(found[i] || { missing: true }), ...h })) };
}
function assertNamed(found, where) {
  assert.ok(found.count > 0, `controls in ${where}`);
  const missing = found.list.filter(c => c.missing);
  assert.deepEqual(missing, [], `every control of ${where} is in the accessibility tree`);
  const nameless = found.list.filter(c => !c.ignored && !c.name && !['generic', 'none', 'presentation'].includes(c.role));
  assert.deepEqual(nameless, [], `every control of ${where} has an accessible name`);
}
const page = b => b.evaluate(`(() => {
  const ids = [...document.querySelectorAll('[id]')].map(e => e.id);
  const refs = [...document.querySelectorAll('[aria-describedby], [aria-labelledby], [aria-controls], [aria-activedescendant], [aria-owns]')]
    .flatMap(e => ['aria-describedby', 'aria-labelledby', 'aria-controls', 'aria-activedescendant', 'aria-owns'].flatMap(a => (e.getAttribute(a) || '').split(' ').filter(Boolean).map(id => a + ' ' + id)))
    .filter(r => !document.getElementById(r.split(' ')[1]));
  return { dupes: [...new Set(ids.filter((id, i) => ids.indexOf(id) !== i))], refs };
})()`);

test('Kanban, FilterBar and RuleBuilder in a real browser', { timeout: 300000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser({ waitMs: 30000, commandMs: 60000 });
  t.after(() => b.close());

  await t.test('Kanban.allowOverLimit: a lead may move into a full stage, others are refused with a reason', async () => {
    await b.navigate('about:blank');
    await b.navigate(`${base}/#/components/kanban`, { until: '!!document.getElementById("dispatch-board-move-1042")' });
    await frames(b);
    const status = () => b.evaluate(`[...document.querySelectorAll('#dispatch-board > [role=status]')].map(e => e.textContent).join(' ')`);
    const head = stage => b.evaluate(`(() => { const h = [...document.querySelectorAll('#dispatch-board .klar-kanban__column')].find(c => c.querySelector('h3')?.textContent === ${JSON.stringify(stage)}); return h ? h.querySelector('.klar-kanban__column-head').textContent : null; })()`);
    const stageOf = card => b.evaluate(`document.getElementById('dispatch-board-move-${card}')?.closest('.klar-kanban__column')?.querySelector('h3')?.textContent`);
    const picking = () => b.evaluate(`(() => { const o = [...document.querySelectorAll('#dispatch-board select option')].find(o => o.value === 'picking'); return o ? { text: o.textContent, disabled: o.disabled } : null; })()`);
    assert.match(await head('Picking'), /1 \/ 1/, 'Picking is full');
    const lead = await b.evaluate(`[...document.querySelectorAll('button')].filter(e => e.textContent.trim() === 'Lead').length`);
    assert.equal(lead, 1, 'the gallery has one Lead switch');
    assert.equal(await b.evaluate(`[...document.querySelectorAll('button')].find(e => e.textContent.trim() === 'Lead').getAttribute('aria-pressed')`), 'false');

    // not a lead: ArrowRight passes over Picking and says why; the list marks it full
    await b.evaluate(`document.getElementById('dispatch-board-move-1042').focus()`);
    await press(b, 'Enter');
    assert.match(await status(), /ORD-1042 selected for moving from Waiting/);
    await press(b, 'ArrowRight');
    assert.match(await status(), /Proposed: Dispatched.*Skipped full stages: Picking\./, 'Picking is passed over, with the reason');
    assert.deepEqual(await picking(), { text: 'Picking (1 / 1, full)', disabled: true }, 'the destination list refuses Picking');
    await press(b, 'Escape');
    assert.equal(await stageOf(1042), 'Waiting', 'Escape: the card stays');
    assert.equal(await b.evaluate('document.activeElement.id'), 'dispatch-board-move-1042', 'the focus stays on its move button');

    // a lead: Picking is a destination, over its limit
    await b.click('button', 'Lead');
    assert.equal(await b.evaluate(`[...document.querySelectorAll('button')].find(e => e.textContent.trim() === 'Lead').getAttribute('aria-pressed')`), 'true');
    await b.evaluate(`document.getElementById('dispatch-board-move-1042').focus()`);
    await press(b, 'Enter');
    await press(b, 'ArrowRight');
    const proposed = await status();
    assert.match(proposed, /Proposed: Picking/, 'ArrowRight proposes the full stage');
    assert.match(proposed, /Over the work-in-progress limit of 1\./, 'and says it is over the limit');
    const option = await picking();
    assert.equal(option.disabled, false, `the destination list offers Picking: ${JSON.stringify(option)}`);
    assert.match(option.text, /over limit if chosen/, JSON.stringify(option));
    await press(b, 'Enter');
    await b.wait(`document.getElementById('dispatch-board-move-1042')?.closest('.klar-kanban__column')?.querySelector('h3')?.textContent === 'Picking'`, 'the card in Picking');
    assert.match(await status(), /ORD-1042: move requested to Picking/);
    const full = await head('Picking');
    assert.match(full, /2 \/ 1/, `Picking shows its count over the limit: ${full}`);
    assert.match(await b.evaluate(`[...document.querySelectorAll('#dispatch-board .klar-kanban__column')].find(c => c.querySelector('h3')?.textContent === 'Picking').textContent`), /WIP limit exceeded/, 'and says the limit is exceeded');
    await b.wait(`document.activeElement.id === 'dispatch-board-move-1042'`, 'the focus on the moved card');
    // the pretend server saves the move
    await b.wait(`!document.querySelector('#dispatch-board [aria-busy=true]')`, 'the save to end');
    assert.equal(await stageOf(1042), 'Picking', 'the move is kept');

    // not a lead again: Picking (now over its limit) is passed over
    await b.click('button', 'Lead');
    await b.evaluate(`document.getElementById('dispatch-board-move-1043').focus()`);
    await press(b, 'Enter');
    await press(b, 'ArrowRight');
    assert.match(await status(), /Proposed: Dispatched.*Skipped full stages: Picking\./, 'without Lead Picking is refused again');
    assert.equal((await picking()).disabled, true);
    await press(b, 'Escape');
    assert.equal(await stageOf(1043), 'Waiting');
  });

  async function openRules() {
    await b.navigate('about:blank');
    await b.navigate(`${base}/#/components/rules`, { until: '!!document.getElementById("rules-bench") && !!document.getElementById("rules-quick-add")' });
    await frames(b);
  }

  await t.test('FilterBar and RuleBuilder: every control has a name, and the ids are unique', async () => {
    await openRules();
    const found = await controls(b, '.klar-filterbar, .klar-rules');
    assertNamed(found, 'the filter bars and rule builders');
    assert.ok(await b.evaluate('document.querySelectorAll(".klar-filterbar").length') >= 3 && await b.evaluate('document.querySelectorAll(".klar-rules").length') >= 3, 'several of each on the page');
    const { dupes, refs } = await page(b);
    assert.deepEqual(dupes, [], 'no id is used twice');
    assert.deepEqual(refs, [], 'every ARIA reference names an id that exists');

    // RuleBuilder: the names of a condition's controls are unique in their group, and
    // follow "Field, condition N"
    const groups = await b.evaluate(`[...document.querySelectorAll('#rules-bench .klar-rules__group')].map(g => g.id || g.getAttribute('aria-label') || '')`);
    assert.ok(groups.length >= 2, 'the bench rule has a nested group');
    const byGroup = await controls(b, '#rules-bench');
    const owner = await b.evaluate(`[...document.querySelectorAll('[data-qa-control]')].map(e => { const g = e.closest('.klar-rules__group'); return g ? [...document.querySelectorAll('#rules-bench .klar-rules__group')].indexOf(g) : -1; })`);
    const names = new Map();
    byGroup.list.forEach((c, i) => {
      if (!['combobox', 'textbox', 'spinbutton', 'listbox'].includes(c.role)) return;
      const key = owner[i] + ' ' + c.name;
      names.set(key, (names.get(key) || 0) + 1);
    });
    const twice = [...names].filter(([, n]) => n > 1).map(([k]) => k);
    assert.deepEqual(twice, [], 'a name is used once in its group');
    const fieldNames = byGroup.list.filter(c => c.role === 'combobox' && /^Field/.test(c.name)).map(c => c.name);
    assert.ok(fieldNames.length >= 3, JSON.stringify(fieldNames));
    for (const name of fieldNames) assert.match(name, /^Field, condition \d+$/);
    // the documented ids: id-n<node>-field, -op, -v0 for each condition
    const documented = await b.evaluate(`[...document.querySelectorAll('#rules-bench [id$="-field"]')].map(e => e.id).filter(id => /^rules-bench-n\\d+-field$/.test(id)).map(id => [id, !!document.getElementById(id.replace(/-field$/, '-op')), !!document.getElementById(id.replace(/-field$/, '-v0'))])`);
    assert.ok(documented.length >= 3, JSON.stringify(documented));
    for (const [id, op, value] of documented) assert.ok(op && value, `${id} has its operator and value: ${JSON.stringify(documented)}`);
  });

  await t.test('FilterBar editors: "Add filter" and "Edit filter" name their dialog and every control', async () => {
    await openRules();
    await b.click('#rules-quick-add');
    await b.wait('!!document.getElementById("rules-quick-popup")', 'the editor');
    await frames(b);
    let dialog = await controls(b, '#rules-quick-popup');
    assertNamed(dialog, 'the "Add filter" editor');
    assert.deepEqual([dialog.list[0].role, dialog.list[0].name], ['dialog', 'Add filter'], JSON.stringify(dialog.list[0]));
    assert.ok(dialog.list.some(c => c.role === 'combobox' && c.name === 'Field'), 'a Field picker');
    // pick a field with the keyboard: the Operator and Value controls come, named
    assert.match(await b.evaluate('document.activeElement.id'), /^rules-quick-draft-n\d+-field$/, 'the focus is on the field picker');
    await press(b, 'ArrowDown');
    await press(b, 'ArrowDown');
    await press(b, 'Enter');
    await b.wait('!!document.querySelector("#rules-quick-popup [id$=\\"-op\\"]")', 'the operator picker');
    dialog = await controls(b, '#rules-quick-popup');
    assertNamed(dialog, 'the "Add filter" editor with a field');
    const roles = dialog.list.map(c => c.name);
    for (const name of ['Field', 'Operator', 'Value']) assert.ok(roles.includes(name), `a control named ${name}: ${JSON.stringify(roles)}`);
    assert.deepEqual((await page(b)).dupes, [], 'no id is used twice with the editor open');
    await press(b, 'Escape');
    await b.wait('!document.getElementById("rules-quick-popup")', 'the editor to close');

    // edit a chip of the bench's filter bar
    const chip = await b.evaluate(`[...document.querySelectorAll('#rules-bench-filters [id^="rules-bench-filters-chip-"]')].find(e => !/-remove$/.test(e.id))?.id`);
    assert.ok(chip, 'the bench has a chip');
    await b.click(`[id="${chip}"]`);
    await b.wait('!!document.getElementById("rules-bench-filters-popup")', 'the editor of a chip');
    await frames(b);
    const edit = await controls(b, '#rules-bench-filters-popup');
    assertNamed(edit, 'the "Edit filter" editor');
    assert.equal(edit.list[0].role, 'dialog');
    assert.match(edit.list[0].name, /^Edit filter/, JSON.stringify(edit.list[0]));
    const { dupes, refs } = await page(b);
    assert.deepEqual(dupes, [], 'no id is used twice with the chip editor open');
    assert.deepEqual(refs, [], 'every ARIA reference names an id that exists');
    await press(b, 'Escape');
  });

  await t.test('RuleBuilder panels: Show JSON and Import JSON have named controls', async () => {
    await openRules();
    for (const button of ['Show JSON', 'Import JSON']) {
      await b.click('#rules-bench button', button);
      await frames(b);
      const found = await controls(b, '#rules-bench');
      assertNamed(found, `the rule builder with ${button} open`);
      const boxes = found.list.filter(c => ['textbox'].includes(c.role));
      assert.ok(boxes.length >= 1, `${button} shows a text box: ${JSON.stringify(found.list.map(c => c.role + ':' + c.name))}`);
      const { dupes, refs } = await page(b);
      assert.deepEqual(dupes, [], `no id is used twice with ${button} open`);
      assert.deepEqual(refs, [], `every ARIA reference names an id that exists with ${button} open`);
    }
  });

  await t.test('no console errors', async () => {
    const errors = b.errors.filter(e => !String(e.url || '').includes('/__playground/'));
    assert.deepEqual(errors, [], JSON.stringify(errors, null, 2));
  });
});
