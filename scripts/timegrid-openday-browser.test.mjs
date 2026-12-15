// Klar.TimeGrid.onOpenDay, TimeGrid.category and AppShell.pageKey on the website gallery, in a
// real browser with real key and mouse events (CDP):
//   1. onOpenDay (gallery page "Scheduling", loaded twice; the cases run as 1b, 1c, 2, 1e, 1f, 1d, 1a: the week demo shows the opened day, the month
//      demo writes "onOpenDay <iso>" into #timegrid-month-read):
//      a. a click on a day header button of the week opens that day;
//      b. the accessible name of every header and day-number button starts with its visible text;
//      c. the Tab stops of the week and of the month are unchanged (the events, then the
//         slots or days; the header and number buttons are not Tab stops);
//      d. Shift+Enter on the focused time slot opens that slot's day;
//      e. month: a click on a day number, and Enter on a focused day-number button, open the day;
//      f. month: Shift+Enter on the focused day opens it.
//   2. category: the gallery's events with a category carry klar-time-grid__event--category-n
//      (n in 1..8), and the coloured edge of one equals the chart slot --klar-chart-n.
//   3. AppShell page keying (gallery page "AppShell", the frame demo and its pageKey
//      playground control): the page element (.klar-app-shell__page) and its content keep
//      their identity across a switch between two pages without a key; a new key replaces the
//      content (the page element itself stays, as AppShell.pageKey documents), and the same
//      key across a page switch keeps it.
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
const SHIFT = 8;
const week = '#timegrid-week';
const month = '#timegrid-month';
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
async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 60))))'); }
async function press(b, key, modifiers = 0) { await b.key(key, modifiers); await frames(b); }

async function open(b, base, slug, ready) {
  await b.send('Emulation.setDeviceMetricsOverride', { width: 1500, height: 1000, deviceScaleFactor: 1, mobile: false });
  await b.navigate('about:blank');
  await b.navigate(`${base}/#/components/${slug}`);
  await b.wait(ready, slug);
  await frames(b);
}
const openScheduling = (b, base) => open(b, base, 'scheduling', `!!document.querySelector(${q(week + ' .klar-time-grid__day-open')}) && !!document.querySelector(${q(month + ' .klar-time-grid__month-number')})`);

const text = (b, selector) => b.evaluate(`(document.querySelector(${q(selector)}) || {}).textContent`);

// "onOpenDay 2020-10-21" names the day that a label such as "Open Wednesday 21 October" or
// "Wednesday 21 October, 1 event" names.
const MONTHS = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
function assertOpened(read, label, what) {
  const m = /^onOpenDay (\d{4})-(\d\d)-(\d\d)$/.exec((read || '').trim());
  assert.ok(m, `${what}: the page read an onOpenDay: ${JSON.stringify(read)}`);
  const words = `${Number(m[3])} ${MONTHS[Number(m[2]) - 1]}`;
  assert.ok(new RegExp(`\\b${words}\\b`).test(label), `${what}: ${read} is the day of "${label}"`);
}

// The accessible names of the elements that match, from the browser's accessibility tree.
async function accessibleNames(b, selector) {
  const { root } = await b.send('DOM.getDocument', { depth: 0 });
  const { nodeIds } = await b.send('DOM.querySelectorAll', { nodeId: root.nodeId, selector });
  const names = [];
  for (const nodeId of nodeIds) {
    const { nodes } = await b.send('Accessibility.getPartialAXTree', { nodeId, fetchRelatives: false });
    const { node } = await b.send('DOM.describeNode', { nodeId });
    const visible = await b.send('DOM.resolveNode', { nodeId }).then(({ object }) =>
      b.send('Runtime.callFunctionOn', { objectId: object.objectId, functionDeclaration: 'function () { return this.innerText; }', returnByValue: true }));
    names.push({ name: nodes[0]?.name?.value ?? '', visible: visible.result.value, tag: node.localName });
  }
  return names;
}

// Tabs from the last Tab stop before the grid until the focus leaves it; the ids met inside.
async function tabStops(b, grid) {
  await b.evaluate(`(() => {
    const grid = document.querySelector(${q(grid)});
    const all = [...document.querySelectorAll('a[href], button, input, select, textarea, [tabindex]')]
      .filter(e => e.tabIndex >= 0 && !e.disabled && e.offsetParent !== null && !grid.contains(e)
        && (grid.compareDocumentPosition(e) & Node.DOCUMENT_POSITION_PRECEDING));
    all[all.length - 1].focus();
  })()`);
  const stops = [];
  for (let i = 0; i < 10; i++) {
    await press(b, 'Tab');
    const at = await b.evaluate(`(() => { const a = document.activeElement, g = document.querySelector(${q(grid)});
      return g.contains(a) ? { id: a.id, cls: a.className, role: a.getAttribute('role') } : null; })()`);
    if (!at) break;
    stops.push(at);
  }
  return stops;
}

test('TimeGrid onOpenDay and category, AppShell page keying, on the gallery', { timeout: 300000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser({ waitMs: 60000, commandMs: 60000 });
  t.after(() => b.close());
  await b.send('DOM.enable');
  await b.send('Accessibility.enable');

  await t.test('1b. the name of a header or day-number button starts with its visible text', async () => {
    await openScheduling(b, base);
    const names = [...await accessibleNames(b, `${week} .klar-time-grid__day-open`), ...await accessibleNames(b, `${month} .klar-time-grid__month-number`)];
    assert.ok(names.length >= 7 + 28, `found the buttons: ${names.length}`);
    for (const { name, visible } of names) {
      const shown = visible.replace(/\s+/g, ' ').trim();
      assert.ok(shown.length > 0, `visible text: ${JSON.stringify({ name, visible })}`);
      // The header draws "Mo" and "19" as two boxes: compare without the white space between them.
      assert.ok(name.replace(/\s+/g, '').startsWith(shown.replace(/\s+/g, '')), `"${name}" starts with "${shown}"`);
      assert.match(name, /, Open \w+day \d+ \w+$/, `then names the day: "${name}"`);
    }
  });

  await t.test('1c. Tab order: the header and number buttons are not Tab stops', async () => {
    const w = await tabStops(b, week);
    assert.deepEqual(w.map(s => s.role === 'gridcell' ? 'slot' : s.cls.split(' ')[0]), ['klar-time-grid__event', 'slot'], `week Tab stops: ${JSON.stringify(w)}`);
    assert.ok(w[1].cls.includes('klar-time-grid__cell'), JSON.stringify(w));
    const m = await tabStops(b, month);
    assert.deepEqual(m.map(s => s.role === 'gridcell' ? 'day' : s.cls.split(' ')[0]), ['klar-time-grid__event', 'day'], `month Tab stops: ${JSON.stringify(m)}`);
    assert.equal(await b.evaluate(`[...document.querySelectorAll('.klar-time-grid__day-open, .klar-time-grid__month-number')].filter(e => e.tabIndex >= 0).length`), 0, 'no header or number button has tabindex >= 0');
  });

  await t.test('2. category: classes category-1..8 and the chart slot colour', async () => {
    const found = await b.evaluate(`[...document.querySelectorAll('.klar-time-grid__event')].map(e => (e.className.match(/klar-time-grid__event--category-(\\d+)/) || [])[1]).filter(Boolean)`);
    assert.ok(found.length >= 5, `events with a category: ${found}`);
    for (const n of found) assert.ok(Number(n) >= 1 && Number(n) <= 8, `category ${n} in 1..8`);
    // b2 "Pick-up, Harbor Freight" is TimeGrid.category 3 in the gallery data.
    const colours = await b.evaluate(`(() => {
      const e = document.getElementById('timegrid-week-event-b2');
      const probe = document.createElement('span');
      probe.style.color = 'var(--klar-chart-3)';
      e.parentElement.appendChild(probe);
      const chart = getComputedStyle(probe).color;
      probe.remove();
      const s = getComputedStyle(e);
      return { cls: e.className, edge: s.borderInlineStartColor || s.borderLeftColor, chart, background: s.backgroundColor };
    })()`);
    assert.match(colours.cls, /\bklar-time-grid__event--category-3\b/);
    assert.notEqual(colours.chart, 'rgba(0, 0, 0, 0)', JSON.stringify(colours));
    assert.equal(colours.edge, colours.chart, `the coloured edge is --klar-chart-3: ${JSON.stringify(colours)}`);
    assert.notEqual(colours.background, colours.chart, `the fill is a tint, not the slot colour: ${JSON.stringify(colours)}`);
  });

  await t.test('1e. month: a click, and Enter on a focused day-number button, open the day', async () => {
    const numbers = `${month} .klar-time-grid__month-number`;
    await b.evaluate(`document.querySelectorAll(${q(numbers)})[9].setAttribute('data-test-a', ''); document.querySelectorAll(${q(numbers)})[16].setAttribute('data-test-b', '')`);
    const labelA = await b.evaluate(`document.querySelector('[data-test-a]').getAttribute('aria-label')`);
    const labelB = await b.evaluate(`document.querySelector('[data-test-b]').getAttribute('aria-label')`);
    await b.click(`${numbers}[data-test-a]`);
    await frames(b);
    assertOpened(await text(b, '#timegrid-month-read'), labelA, 'click on a number');
    await b.evaluate(`document.querySelector('[data-test-b]').focus()`);
    await frames(b);
    assert.ok(await b.evaluate(`document.activeElement.matches('[data-test-b]')`), 'the number button has the focus');
    await press(b, 'Enter');
    assertOpened(await text(b, '#timegrid-month-read'), labelB, 'Enter on a number');
  });

  await t.test('1f. month: Shift+Enter on the focused day opens it', async () => {
    const stops = await tabStops(b, month);
    assert.equal(stops.length, 2);
    await b.evaluate(`document.getElementById(${q(stops[0].id)}).focus()`);
    await press(b, 'Tab');
    await press(b, 'ArrowDown'); // a week later
    const day = await b.evaluate(`(() => { const a = document.activeElement; return { role: a.getAttribute('role'), label: a.getAttribute('aria-label') }; })()`);
    assert.equal(day.role, 'gridcell', JSON.stringify(day));
    await press(b, 'Enter', SHIFT);
    assertOpened(await text(b, '#timegrid-month-read'), day.label, 'Shift+Enter on a day');
  });

  await t.test('1d. week: Shift+Enter on the focused slot opens its day', async () => {
    const stops = await tabStops(b, week); // ends with the focus after the grid
    assert.equal(stops.length, 2);
    await b.evaluate(`document.getElementById(${q(stops[0].id)}).focus()`);
    await press(b, 'Tab'); // a real Tab onto the slots
    await press(b, 'ArrowRight'); // the next day
    const slot = await b.evaluate(`(() => { const a = document.activeElement; return { id: a.id, role: a.getAttribute('role'), label: a.getAttribute('aria-label') || '', column: a.closest('[data-column]') && a.closest('[data-column]').getAttribute('aria-label') }; })()`);
    assert.equal(slot.role, 'gridcell', JSON.stringify(slot));
    const dayLabel = slot.column || slot.label;
    await press(b, 'Enter', SHIFT);
    assertOpened(await text(b, '#timegrid-read'), dayLabel, 'Shift+Enter on a slot');
    assert.equal(await b.evaluate(`getComputedStyle(document.querySelector(${q(week)})).getPropertyValue('--klar-time-grid-columns').trim()`), '1');
    assert.ok(await b.evaluate(`document.querySelector(${q(week)}).contains(document.activeElement)`), 'the focus stays in the grid');
  });

  await t.test('1a. week: a click on a day header button opens that day', async () => {
    await openScheduling(b, base);
    const header = `${week} .klar-time-grid__day-open`;
    const label = await b.evaluate(`document.querySelectorAll(${q(header)})[2].getAttribute('aria-label')`);
    await b.evaluate(`document.querySelectorAll(${q(header)})[2].setAttribute('data-test-header', '')`);
    await b.click(`${header}[data-test-header]`);
    await frames(b);
    assertOpened(await text(b, '#timegrid-read'), label, 'header click');
    const columns = await b.evaluate(`getComputedStyle(document.querySelector(${q(week)})).getPropertyValue('--klar-time-grid-columns').trim()`);
    assert.equal(columns, '1', 'the week demo now shows one day');
  });

  await t.test('3. AppShell: pages without a key keep the page element; a new key replaces the content', async () => {
    const shell = '#nav-demo-shell';
    const page = `${shell} .klar-app-shell__page`;
    await open(b, base, 'app-shell', `!!document.querySelector(${q(page)}) && !!document.getElementById('option-AppShell-pageKey')`);
    const mark = name => b.evaluate(`(() => { const p = document.querySelector(${q(page)}); window[${q('page' + name)}] = p; window[${q('child' + name)}] = p.firstElementChild; })()`);
    const same = name => b.evaluate(`(() => { const p = document.querySelector(${q(page)}); return { page: p === window[${q('page' + name)}], child: p.firstElementChild === window[${q('child' + name)}], text: p.innerText.slice(0, 80) }; })()`);
    // A mouse click on the demo's menu link.
    const go = async key => {
      const link = `${shell} nav a[href="#demo/${key}"]`;
      // The frame is narrower than 900 px beside the playground: its menu is a drawer.
      const toggle = `${shell} .klar-app-shell__toggle--narrow`;
      const drawer = `document.querySelector(${q(shell)}).classList.contains('klar-app-shell--drawer-open')`;
      const narrow = `(() => { const t = document.querySelector(${q(toggle)}); return !!t && t.offsetParent !== null && getComputedStyle(t).visibility !== 'hidden'; })()`;
      if (await b.evaluate(narrow) && !(await b.evaluate(drawer))) {
        await b.click(toggle);
        await b.wait(drawer, 'the demo drawer to open');
      }
      // Until the drawer has slid in, the point under the link is something else.
      await b.wait(`(() => { const a = document.querySelector(${q(link)}); a.scrollIntoView({ block: 'center' });
        const r = a.getBoundingClientRect(), hit = document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2);
        return !!hit && a.contains(hit); })()`, `the ${key} link to be under the mouse`);
      await b.click(link);
      await frames(b);
      assert.equal(await b.evaluate(`document.querySelector(${q(link)}).getAttribute('aria-current')`), 'page', `${key} is the current page`);
    };

    // Overview -> Orders -> Customers, no key (the demo starts on Orders).
    await go('overview');
    await mark('A');
    const before = (await same('A')).text;
    await go('orders');
    let s = await same('A');
    assert.notEqual(s.text, before, `the page changed: ${JSON.stringify(s)}`);
    assert.ok(s.page, `the page element is the same element: ${JSON.stringify(s)}`);
    assert.ok(s.child, `its content is patched in place, not replaced: ${JSON.stringify(s)}`);
    await go('customers');
    s = await same('A');
    assert.ok(s.page && s.child, `still the same elements: ${JSON.stringify(s)}`);

    // A control: another playground option (pageTitle) redraws the demo but keeps the content.
    await mark('T');
    await b.text('#option-AppShell-pageTitle', 'Customers');
    await frames(b);
    s = await same('T');
    assert.ok(s.page && s.child, `a pageTitle change does not replace the content: ${JSON.stringify(s)}`);

    // A key typed into the playground's pageKey control: the content is replaced.
    await mark('B');
    await b.text('#option-AppShell-pageKey', 'customers');
    await frames(b);
    await b.wait(`document.querySelector(${q(page)}) && document.querySelector(${q(page)}).firstElementChild !== window.childB`, 'the content to be replaced').catch(() => {});
    s = await same('B');
    assert.ok(s.page, `the page element itself stays (focus target, id): ${JSON.stringify(s)}`);
    assert.equal(s.child, false, `a new key replaces the content: ${JSON.stringify(s)}`);

    // The same key across a page switch: patched in place again.
    await mark('C');
    await go('orders');
    s = await same('C');
    assert.ok(s.page && s.child, `the same key keeps the content element: ${JSON.stringify(s)}`);

    // Another key: replaced again.
    await mark('D');
    await b.text('#option-AppShell-pageKey', 'orders');
    await frames(b);
    s = await same('D');
    assert.ok(s.page, JSON.stringify(s));
    assert.equal(s.child, false, `a changed key replaces the content: ${JSON.stringify(s)}`);
  });

  await t.test('no page errors', () => {
    // The website's playground asks a dev-server endpoint that this static server does not have.
    assert.deepEqual(b.errors.filter(e => !(e && e.source === 'network' && String(e.url).includes('/__playground/'))), []);
  });
});
