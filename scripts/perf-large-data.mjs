// T301: large-data checks. Builds perf/ (elm make --optimize), serves it, drives headless Chrome
// over CDP and prints the median of 5 samples per operation as a markdown table.
//
//   node scripts/perf-large-data.mjs [--cases=table,select] [--n=100000] [--runs=5] [--no-build]
//
// Time = from the dispatched DOM event to two animation frames later (Elm draws in
// requestAnimationFrame). Work that runs later (a debounce) is caught by watching long tasks for
// 700 ms afterwards; the number is the larger of the two. Two animation frames cost about 33 ms
// of every number on a 60 Hz screen ("frame floor" is printed).

import http from 'node:http';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const perfDir = path.join(root, 'perf');
const arg = (name, dflt) => {
  const hit = process.argv.find((a) => a.startsWith(`--${name}=`));
  return hit ? hit.slice(name.length + 3) : dflt;
};
const N = parseInt(arg('n', '100000'), 10);
const RUNS = parseInt(arg('runs', '5'), 10);
const OP_TIMEOUT = parseInt(arg('timeout', '60000'), 10);
const ALL = ['table', 'table-virtual', 'tree-top', 'tree-all', 'tree-virtual', 'select', 'multiselect', 'treeselect', 'matrix', 'tree-keys'];
// `matrix` is six pages (500 roles x 25 or 100 permissions, with and without `saved`; 500 x 100 also
// with PermissionMatrix.virtual).
const MATRIX = ['matrix-25', 'matrix-25-saved', 'matrix-100', 'matrix-100-saved', 'matrix-100-virtual', 'matrix-100-saved-virtual'];
// Cases from --cases=a,b or as bare words: node scripts/perf-large-data.mjs matrix tree-keys
const bare = process.argv.slice(2).filter((a) => !a.startsWith('--'));
const CASES = (bare.length ? bare : arg('cases', ALL.join(',')).split(',')).flatMap((c) => (c === 'matrix' ? MATRIX : [c]));
const PORT = parseInt(arg('port', '8765'), 10);
const DEBUG_PORT = parseInt(arg('debug-port', '9444'), 10);

if (!process.argv.includes('--no-build')) {
  console.error('elm make --optimize ...');
  execFileSync(
    path.join(root, 'node_modules', '.bin', process.platform === 'win32' ? 'elm.cmd' : 'elm'),
    ['make', '--optimize', 'src/Main.elm', '--output=build/main.js'],
    { cwd: perfDir, stdio: ['ignore', 'ignore', 'inherit'], shell: process.platform === 'win32' },
  );
}

const server = http
  .createServer((req, res) => {
    const p = new URL(req.url, 'http://x').pathname;
    const file = path.join(perfDir, p === '/' ? 'index.html' : p);
    fs.readFile(file, (err, data) => {
      if (err) {
        res.writeHead(404);
        res.end();
        return;
      }
      res.writeHead(200, { 'content-type': file.endsWith('.js') ? 'text/javascript' : 'text/html' });
      res.end(data);
    });
  })
  .listen(PORT);

const profile = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-perf-'));
const ps = (cmd) => execFileSync('powershell', ['-NoProfile', '-Command', cmd]).toString().trim();
const chromePath = process.env.CHROME || 'C:\\Program Files\\Google\\Chrome\\Application\\chrome.exe';
const pid = ps(
  `(Start-Process -PassThru -WindowStyle Hidden -FilePath '${chromePath}' -ArgumentList '--headless=new','--remote-debugging-port=${DEBUG_PORT}','--remote-allow-origins=*','--user-data-dir=${profile}','about:blank').Id`,
);

const sleep = (ms) => new Promise((r) => setTimeout(r, ms));
const median = (xs) => {
  const s = [...xs].sort((a, b) => a - b);
  return s.length ? s[Math.floor(s.length / 2)] : NaN;
};

async function waitForChrome() {
  for (let i = 0; i < 60; i++) {
    try {
      await fetch(`http://127.0.0.1:${DEBUG_PORT}/json/version`);
      return;
    } catch {
      await sleep(250);
    }
  }
  throw new Error('Chrome did not start');
}

async function openTab(url) {
  const res = await fetch(`http://127.0.0.1:${DEBUG_PORT}/json/new?${encodeURIComponent(url)}`, { method: 'PUT' });
  const tab = await res.json();
  const ws = new WebSocket(tab.webSocketDebuggerUrl);
  await new Promise((r) => (ws.onopen = r));
  let id = 0;
  const pending = new Map();
  ws.onmessage = (e) => {
    const m = JSON.parse(e.data);
    if (m.id && pending.has(m.id)) {
      pending.get(m.id)(m);
      pending.delete(m.id);
    }
  };
  const send = (method, params = {}) =>
    new Promise((resolve) => {
      const i = ++id;
      pending.set(i, resolve);
      ws.send(JSON.stringify({ id: i, method, params }));
    });
  const evaluate = async (expression, timeout = OP_TIMEOUT) => {
    const run = send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
    const timer = new Promise((r) => setTimeout(() => r('timeout'), timeout));
    const r = await Promise.race([run, timer]);
    if (r === 'timeout') return { timeout: true };
    if (r.result.exceptionDetails) return { error: r.result.exceptionDetails.exception?.description || 'error' };
    return { value: r.result.result.value };
  };
  const close = async () => {
    try {
      ws.close();
      await fetch(`http://127.0.0.1:${DEBUG_PORT}/json/close/${tab.id}`);
    } catch {}
  };
  return { send, evaluate, close };
}

// Installed in the page once. m(fn, frames) runs fn (which dispatches the event), waits `frames`
// animation frames and returns the milliseconds, also looking at long tasks for 700 ms after.
const HELPERS = `
(() => {
  if (window.__m) return;
  window.__long = [];
  try { new PerformanceObserver((l) => { for (const e of l.getEntries()) window.__long.push([e.startTime, e.duration]); }).observe({ entryTypes: ['longtask'] }); } catch (e) {}
  const frame = () => new Promise((r) => requestAnimationFrame(() => r()));
  window.__sleep = (ms) => new Promise((r) => setTimeout(r, ms));
  window.__m = async (fn, frames = 2) => {
    window.__long.length = 0;
    const t0 = performance.now();
    fn();
    for (let i = 0; i < frames; i++) await frame();
    const raf = performance.now() - t0;
    await window.__sleep(700);
    let end = t0;
    for (const [s, d] of window.__long) if (s >= t0 - 1) end = Math.max(end, s + d);
    return Math.max(raf, end - t0);
  };
  window.__frameFloor = async () => { const t0 = performance.now(); await frame(); await frame(); return performance.now() - t0; };
  window.__type = (input, text) => {
    const set = Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set;
    set.call(input, text);
    input.dispatchEvent(new Event('input', { bubbles: true }));
  };
  window.__key = (el, key) => el.dispatchEvent(new KeyboardEvent('keydown', { key, bubbles: true, cancelable: true }));
  window.__scroller = () => {
    for (const el of document.querySelectorAll("#host *")) {
      const cs = getComputedStyle(el);
      if ((cs.overflowY === 'auto' || cs.overflowY === 'scroll') && el.scrollHeight > el.clientHeight + 50) return el;
    }
    return null;
  };
  return true;
})()
`;

const rowsOut = [];
const add = (component, operation, samples, target, note = '') => {
  const med = median(samples.filter((x) => Number.isFinite(x)));
  const failed = samples.some((x) => x === 'timeout');
  if (samples.unchanged) note = (note ? note + '; ' : '') + `page unchanged in ${samples.unchanged} of ${samples.length}`;
  rowsOut.push({ component, operation, med: failed ? null : med, samples: [...samples], target, note });
};

// One operation: `setup` (unmeasured, string of JS or ''), `act` (the measured event, JS body of a
// function), `after` (unmeasured cleanup). Runs `count` samples; sample i sees i as `i`.
async function runOp(tab, { setup = '', act, after = '', count = RUNS, frames = 2 }) {
  const out = [];
  let unchanged = 0;
  for (let i = 0; i < count; i++) {
    if (setup) {
      const s = await tab.evaluate(`(async () => { const i = ${i}; ${setup}; await window.__sleep(150); return true; })()`);
      if (s.timeout) return ['timeout'];
      if (s.error) return ['error: ' + s.error.split('\n')[0]];
    }
    const sig = '(() => { const a = document.getElementById("host"); const h = a.innerHTML; let x = 0; for (let k = 0; k < h.length; k++) x = (x * 31 + h.charCodeAt(k)) | 0; return x + ":" + h.length; })()';
    const before = await tab.evaluate(sig);
    const r = await tab.evaluate(`window.__m(() => { const i = ${i}; ${act} }, ${frames})`);
    if (r.timeout) return ['timeout'];
    if (r.error) return ['error: ' + r.error.split('\n')[0]];
    const afterSig = await tab.evaluate(sig);
    if (before.value === afterSig.value) unchanged++;
    out.push(r.value);
    if (after) {
      const a = await tab.evaluate(`(async () => { const i = ${i}; ${after}; await window.__sleep(150); return true; })()`);
      if (a.timeout) return [...out, 'timeout'];
    }
  }
  if (unchanged > 0) out.unchanged = unchanged;
  return out;
}

const SEL = {
  table: 'Klar.Table (100k prepared rows, paged)',
  'table-virtual': 'Klar.Table (100k prepared rows, virtual)',
  'tree-top': 'Klar.Tree (100k nodes, 100 top branches open)',
  'tree-all': 'Klar.Tree (100k nodes, all open)',
  'tree-virtual': 'Klar.Tree (100k nodes, all open, virtual)',
  select: 'Klar.Select (100k options)',
  multiselect: 'Klar.MultiSelect (100k options)',
  treeselect: 'Klar.TreeSelect (100k nodes)',
  'tree-keys': 'Klar.Tree (100k nodes, all open, virtual): keys',
  'matrix-25': 'Klar.PermissionMatrix (500 roles x 25 permissions)',
  'matrix-25-saved': 'Klar.PermissionMatrix (500 x 25, with saved)',
  'matrix-100': 'Klar.PermissionMatrix (500 roles x 100 permissions)',
  'matrix-100-saved': 'Klar.PermissionMatrix (500 x 100, with saved)',
  'matrix-100-virtual': 'Klar.PermissionMatrix (500 x 100, virtual)',
  'matrix-100-saved-virtual': 'Klar.PermissionMatrix (500 x 100, with saved, virtual)',
};

function typingOps(inputExpr, text) {
  // broad: first 5 characters (nearly every row matches); narrow: last 5 characters
  const chars = [...text].map((_, k) => text.slice(0, k + 1));
  const lit = JSON.stringify(chars);
  return {
    broad: { act: `const el = ${inputExpr}; window.__type(el, ${lit}[i]);`, count: 5 },
    narrow: { act: `const el = ${inputExpr}; window.__type(el, ${lit}[${chars.length - 5} + i]);`, count: 5, offset: chars.length - 5 },
    lit,
    len: chars.length,
  };
}

async function runCase(name) {
  const url = `http://127.0.0.1:${PORT}/?case=${name}&n=${N}`;
  const firsts = [];
  const inits = [];
  let tab = null;
  for (let r = 0; r < RUNS; r++) {
    if (tab) await tab.close();
    tab = await openTab(url);
    for (let w = 0; w < 200; w++) {
      const ready = await tab.evaluate('typeof window.__firstRender');
      if (ready.value === 'object') break;
      await sleep(100);
    }
    const f = await tab.evaluate('window.__firstRender', 120000);
    if (f.timeout || f.error) {
      add(SEL[name], 'first render', ['timeout'], 500);
      await tab.close();
      return;
    }
    firsts.push(f.value);
    const i = await tab.evaluate('window.__t1 - window.__t0');
    inits.push(i.value);
    await sleep(500);
  }
  add(SEL[name], 'first render (incl. building and preparing the data)', firsts, 500, `of which Elm init ${median(inits).toFixed(0)} ms`);
  const floor = (await tab.evaluate(HELPERS)) && (await tab.evaluate('window.__frameFloor()'));
  if (floor.value !== undefined) rowsOut.push({ component: 'frame floor', operation: '2 empty animation frames', med: floor.value, samples: [floor.value], target: 0, note: 'part of every number below' });
  const label = SEL[name];
  const T = 100;

  if (name === 'table' || name === 'table-virtual') {
    const sort = 'document.querySelectorAll("button.klar-table__sort")[3]';
    add(label, 'sort click (Items column)', await runOp(tab, { act: `${sort}.click();` }), T);
    add(label, 'sort click (Order text column)', await runOp(tab, { act: `document.querySelectorAll("button.klar-table__sort")[0].click();` }), T);
    const t = typingOps('document.getElementById("t-search")', 'Customer 77777');
    add(label, 'search keystroke, broad (all rows match)', await runOp(tab, t.broad), T);
    add(label, 'search keystroke, narrow (few rows match)', await runOp(tab, t.narrow), T);
    await tab.evaluate('window.__type(document.getElementById("t-search"), "")');
    await sleep(1500);
    if (name === 'table') {
      add(label, 'page change (next page)', await runOp(tab, { act: 'document.querySelector("button[aria-label=\\"Next page\\"]").click();' }), T);
      add(label, 'page change (jump to last page)', await runOp(tab, { act: 'const b = document.querySelector("button[aria-label=\\"Last page\\"]"); b.click();', after: 'document.querySelector("button[aria-label=\\"First page\\"]").click();' }), T);
    } else {
      add(label, 'scroll (2000 px step)', await runOp(tab, { act: 'const s = window.__scroller(); s.scrollTop = s.scrollTop + 2000;', frames: 3 }), T);
      add(label, 'scroll (jump 1 000 000 px)', await runOp(tab, { act: 'const s = window.__scroller(); s.scrollTop = 1000000 + i * 50000;', frames: 3 }), T);
    }
  } else if (name === 'tree-top' || name === 'tree-all' || name === 'tree-virtual') {
    add(label, 'open/close a branch (click toggle)', await runOp(tab, { act: 'document.querySelectorAll(".klar-tree__toggle")[1].click();' }), T);
    const t = typingOps('document.getElementById("tr-filter")', 'Leaf 5.5.15');
    add(label, 'filter keystroke, broad', await runOp(tab, { ...t.broad, count: 3 }), T);
    add(label, 'filter keystroke, narrow', await runOp(tab, { ...t.narrow, count: 3 }), T);
  } else if (name.startsWith('matrix-')) {
    const stop = 'document.querySelector("[role=gridcell][tabindex=\\"0\\"]")';
    // Role columns are windowed past 48 roles: only drawn cells are editable, so pick among those (wrapped)
    // instead of by a fixed index into all cells.
    const cell = (k) => `((l) => l[(${k}) % l.length])(document.querySelectorAll(".klar-permissions__cell--editable"))`;
    add(label, 'key press (ArrowDown on the focused cell)', await runOp(tab, { act: `window.__key(${stop}, "ArrowDown");` }), T);
    add(label, 'key press (ArrowRight on the focused cell)', await runOp(tab, { act: `window.__key(${stop}, "ArrowRight");` }), T);
    add(label, 'toggle one cell (click)', await runOp(tab, { act: `${cell("i * 37 + 5")}.click();` }), T);
    add(label, 'toggle one cell (Space)', await runOp(tab, { act: `window.__key(${cell("i * 41 + 700")}, " ");` }), T);
    if (name.endsWith('-virtual')) {
      // the focus at row 13, near the bottom of the box (600 px, 40 px rows): ArrowDown scrolls
      const deep = 'document.getElementById("pm/p12/r1")';
      add(label, 'ArrowDown past the bottom of the box (scrolls)', await runOp(tab, { setup: `${deep}.focus(); await window.__sleep(300);`, act: `window.__key(document.activeElement, "ArrowDown");`, frames: 3 }), T);
      add(label, 'scroll (one screen down)', await runOp(tab, { act: 'const s = document.querySelector(".klar-permissions__scroll"); s.scrollTop = s.scrollTop + 560;', frames: 3 }), T);
    }
  } else if (name === 'tree-keys') {
    // the tab stop, or any drawn row when the tab stop is scrolled out of the window
    const stop = '(document.querySelector("li[role=treeitem][tabindex=\\"0\\"]") || document.querySelector("li[role=treeitem]"))';
    // row 50 551 = the first group of region 50 (a region is 1 011 rows); rows are 32 px high
    const mid = 'const s = window.__scroller(); s.scrollTop = 50551 * 32; await window.__sleep(300);';
    add(label, 'ArrowDown', await runOp(tab, { act: `window.__key(${stop}, "ArrowDown");` }), T);
    add(label, 'End (last of 101 100 rows), then Home unmeasured', await runOp(tab, { act: `window.__key(${stop}, "End");`, after: `window.__key(${stop}, "Home");`, frames: 3 }), T);
    add(label, 'PageDown', await runOp(tab, { act: `window.__key(${stop}, "PageDown");`, frames: 3 }), T);
    add(
      label,
      'toggle a branch at the middle of the list (click)',
      await runOp(tab, { setup: mid, act: 'document.querySelector("li[role=treeitem][aria-expanded] .klar-tree__toggle").click();', frames: 3 }),
      T,
    );
    add(label, 'type-ahead letter "g"', await runOp(tab, { setup: 'await window.__sleep(1200);', act: `window.__key(${stop}, "g");`, frames: 3 }), T);
  } else {
    const id = name === 'select' ? 's' : name === 'multiselect' ? 'm' : 'ts';
    const closeJs = `const e = document.getElementById("${id}-search"); if (e) window.__key(e, "Escape");`;
    add(label, 'open the list (click)', await runOp(tab, { act: `document.getElementById("${id}").click();`, after: closeJs }), T);
    const text = name === 'treeselect' ? 'Leaf 5.5.15' : 'Option 77777';
    const t = typingOps(`document.getElementById("${id}-search")`, text);
    const open = `document.getElementById("${id}").click(); await window.__sleep(400);`;
    // open once, type the broad characters (each sample one more character), then the narrow ones
    await tab.evaluate(`(async () => { ${open} return true; })()`);
    add(label, 'filter keystroke, broad (all match)', await runOp(tab, t.broad), T);
    add(label, 'filter keystroke, narrow (few match)', await runOp(tab, t.narrow), T);
    await tab.evaluate(`(async () => { ${closeJs} return true; })()`);
  }
  await tab.close();
}

const results = [];
try {
  await waitForChrome();
  for (const c of CASES) {
    console.error('case', c);
    const before = rowsOut.length;
    try {
      await runCase(c);
    } catch (e) {
      add(SEL[c] || c, 'case failed', ['error: ' + e.message], 0);
    }
    results.push(...rowsOut.slice(before));
  }
} finally {
  try {
    ps(`taskkill /PID ${pid} /T /F | Out-Null`);
  } catch {}
  server.close();
  try {
    fs.rmSync(profile, { recursive: true, force: true });
  } catch {}
}

const fmt = (x) => (x === null || x === undefined || Number.isNaN(x) ? 'timeout/err' : x.toFixed(0));
const lines = ['| Component | Operation | Median ms | Target ms | Result | Samples |', '| --- | --- | ---: | ---: | --- | --- |'];
for (const r of rowsOut) {
  const verdict = r.target === 0 ? '-' : r.med !== null && r.med <= r.target ? 'pass' : 'FAIL';
  const samples = r.samples.map((x) => (typeof x === 'number' ? x.toFixed(0) : String(x))).join(', ');
  lines.push(`| ${r.component} | ${r.operation}${r.note ? ` (${r.note})` : ''} | ${fmt(r.med)} | ${r.target || '-'} | ${verdict} | ${samples} |`);
}
console.log(lines.join('\n'));
fs.writeFileSync(path.join(perfDir, 'build', 'results.json'), JSON.stringify(rowsOut, null, 2));
process.exit(0);
