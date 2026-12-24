// Speed of Pulse against the budgets of plan 6.7 and COMMON 2.6, over HTTP and in the browser, on a server started
// here with a database of its own. Meant for an idle machine at the full seed. Not part of any test run.
//
//   node scripts/perf.mjs            full seed
//   node scripts/perf.mjs --small    small seed (the numbers say nothing about the budgets)
//   node scripts/perf.mjs --no-fail  print the table and exit 0 whatever it says
//   node scripts/perf.mjs --server   leave the browser part out
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { gzipSync } from 'node:zlib';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { runGo } from '../../../scripts/lib/go.mjs';
import { browser } from '../../../scripts/lib/browser.mjs';
import { appDir, clock } from './server.mjs';

const small = process.argv.includes('--small');
const noFail = process.argv.includes('--no-fail');
const REPEATS = 7;
const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-pulse-perf-'));
const binary = path.join(temporary, process.platform === 'win32' ? 'pulse.exe' : 'pulse');
const database = path.join(temporary, 'pulse.sqlite');
const build = runGo(['build', '-o', binary, './server'], { cwd: appDir, encoding: 'utf8' });
if (build.status !== 0) throw Error(build.stderr || build.stdout || 'Pulse build failed.');

// Starts the server on the database and answers { url, ms (until the ready line), close() }.
async function start() {
  const began = performance.now();
  const child = spawn(binary, ['--demo', '--port', '0', '--seed-size', small ? 'small' : 'full', '--clock', clock, '--db', database, '--public', path.join(appDir, 'public')],
    { cwd: appDir, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stderr.on('data', (chunk) => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`startup timed out: ${output}`)); }, 300000);
    child.on('exit', (code) => { clearTimeout(deadline); reject(Error(`exited ${code}: ${output}`)); });
    child.stdout.on('data', (chunk) => {
      output += chunk;
      const match = /Pulse ready at (http:\/\/\S+)/.exec(output);
      if (match) { clearTimeout(deadline); resolve(match[1]); }
    });
  });
  return { url, ms: performance.now() - began, async close() { if (child.exitCode === null) { const exited = once(child, 'exit'); child.kill(); await exited; } } };
}

const median = (list) => [...list].sort((a, b) => a - b)[Math.floor(list.length / 2)];
const rows = [];
let server;
let page;
let cookie;
let keys = 0;

async function measure(label, budget, address, body) {
  const times = [];
  let text = '';
  for (let i = 0; i < REPEATS; i += 1) {
    const began = performance.now();
    const response = await fetch(server.url + address, body === undefined
      ? { headers: { Cookie: cookie, Accept: 'application/json' } }
      : { method: 'POST', headers: { Cookie: cookie, 'Content-Type': 'application/json', 'Idempotency-Key': `perf-${keys += 1}` }, body: JSON.stringify(body) });
    text = await response.text();
    if (response.status !== 200) { rows.push({ label, budget, ms: NaN, note: `HTTP ${response.status} ${text.slice(0, 120)}` }); return null; }
    times.push(performance.now() - began);
  }
  rows.push({ label, budget, ms: median(times), max: Math.max(...times) });
  try { return JSON.parse(text); } catch { return null; }
}

const until = Date.parse(clock);
const range = (hours) => `since=${until - hours * 3600000}&until=${until}`;
const group = (...children) => ({ type: 'group', combinator: 'all', not: false, children });
const condition = (field, operator, ...values) => ({ type: 'condition', field, operator, values });
const rule = (...conditions) => encodeURIComponent(JSON.stringify(group(...conditions)));

try {
  server = await start();
  const seeded = server.ms;
  await server.close();
  const size = fs.statSync(database).size / 1048576;
  server = await start();
  rows.push({ label: `first start, ${small ? 'small' : 'full'} seed (${size.toFixed(0)} MB)`, budget: 75000, ms: seeded });
  rows.push({ label: 'start on an existing database', budget: 2000, ms: server.ms });
  const signedIn = await fetch(server.url + '/api/session', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email: 'ingrid.solberg@brygga.example', password: 'pulse-admin-1' }) });
  if (signedIn.status !== 200) throw Error(`sign-in: HTTP ${signedIn.status}`);
  cookie = signedIn.headers.getSetCookie().map((c) => c.split(';')[0]).join('; ');

  for (const [label, base] of [['services', '/api/services?'], ['incidents', '/api/incidents?'], ['deploys', '/api/deploys?'], ['alert rules', '/api/alert-rules?'], ['errors', '/api/errors?'],
    ['SLOs', '/api/slos?'], ['postmortems', '/api/postmortems?'], ['action items', '/api/action-items?'], ['audit log', '/api/audit?'], ['users', '/api/users?']]) {
    const first = await measure(`${label}, page 1`, 100, `${base}pageSize=25`);
    if (!first) continue;
    const last = Math.max(1, Math.ceil((first.total ?? 0) / 25));
    if (last > 1) await measure(`${label}, last page (${last})`, 250, `${base}pageSize=25&page=${last}`);
    await measure(`${label}, q=pay`, 250, `${base}pageSize=25&q=pay`);
  }
  await measure('logs, 1 h, level', 60, `/api/logs?${range(1)}&q=${encodeURIComponent('level:error')}`);
  await measure('logs, 7 d, level', 250, `/api/logs?${range(168)}&q=${encodeURIComponent('level:error')}`);
  await measure('logs, 7 d, offset 500 000', 250, `/api/logs?${range(168)}&offset=${small ? 100 : 500000}`);
  await measure('logs, 7 d, service, offset 10 000', 250, `/api/logs?${range(168)}&q=service:payments&offset=${small ? 10 : 10000}`);
  for (const q of ['host:payments-1', 'timeout', '-level:info']) {
    await measure(`logs, 7 d, capped scan: ${q}`, 400, `/api/logs?${range(168)}&q=${encodeURIComponent(q)}`);
    await measure(`histogram, 7 d, capped scan: ${q}`, 400, `/api/logs/histogram?${range(168)}&q=${encodeURIComponent(q)}`);
  }
  await measure('histogram, 7 d, from the rollup', 150, `/api/logs/histogram?${range(168)}`);
  await measure('log values beside the list, 1 h', 400, `/api/logs/facets?${range(1)}`);
  await measure('log patterns, 1 h', 400, `/api/logs/patterns?${range(1)}`);
  await measure('metrics, 6 series, compare', 80, `/api/metrics/query?metric=latency_p95&groupBy=service&compare=day&services=payments,checkout,shipping,search,orders,invoicing&${range(24)}`);
  for (const tile of ['errorRate', 'latency', 'alerts', 'incidents']) await measure(`tile ${tile}`, 80, `/api/overview/tiles/${tile}`);
  await measure('matrix', 300, '/api/metrics/matrix');
  await measure('rule preview, 24 h', 500, '/api/alert-rules/preview', { scope: group(condition('tier', 'anyOf', '1', '2', '3')), condition: group(condition('error_rate', 'gt', '2')), agg: 'avg', windowMinutes: 5, forMinutes: 5, recoverMinutes: 5, noData: 'ok' });
  for (const [label, address] of [['reliability report', '/api/reports/reliability'], ['alert noise report', '/api/reports/alerts'], ['one error', '/api/errors/1'], ['one incident', '/api/incidents/1001'],
    ['alert inbox', '/api/alerts/inbox'], ['search, q=pay', '/api/search?q=pay'], ['changes poll', '/api/changes'], ['status page', '/api/status-page']]) await measure(label, 300, address);

  if (!process.argv.includes('--server')) {
    page = await browser({ waitMs: 20000 });
    const drawn = async (expression, label) => { await page.wait(expression, label); return page.evaluate('performance.now()'); };
    await page.send('Page.navigate', { url: server.url + '/sign-in' });
    await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
    await page.evaluate(`localStorage.setItem('pulse.preferences', '{"locale":"en","mode":"light","density":"compact"}'); window.__old = true`);
    await page.send('Page.navigate', { url: server.url + '/sign-in' });
    await page.wait('!window.__old && !!document.querySelector("#sign-in-email")', 'the sign-in form');
    await page.text('#sign-in-email', 'marcus.lindqvist@brygga.example');
    await page.click('input[type=password]');
    await page.send('Input.insertText', { text: 'pulse-lead-1' });
    let began = await page.evaluate('performance.now()');
    await page.click('#sign-in');
    rows.push({ label: 'browser: Sign in pressed to the start page drawn', budget: 1500, ms: await drawn('location.pathname !== "/sign-in" && !!document.querySelector("main h1") && !document.querySelector("main [aria-busy=true]")', 'the start page') - began });
    for (const address of ['/services', '/incidents', '/deploys', '/errors', '/services', '/errors']) {
      began = await page.evaluate('performance.now()');
      await page.click(`nav a[href="${address}"]`);
      rows.push({ label: `browser: ${address} from the navigation, rows drawn`, budget: 500, ms: await drawn(`location.pathname === ${JSON.stringify(address)} && document.querySelectorAll('tbody tr').length > 5 && !document.querySelector('main [aria-busy=true]')`, address) - began });
    }
    await page.evaluate('performance.clearResourceTimings()');
    await page.click('input[placeholder="Search errors"]');
    for (const letter of 'lock') await page.send('Input.insertText', { text: letter });
    await page.wait('location.search.includes("lock")', 'the search in the address');
    await new Promise((resolve) => setTimeout(resolve, 800));
    const asked = await page.evaluate(`performance.getEntriesByType('resource').filter((e) => e.name.includes('/api/errors?')).length`);
    rows.push({ label: 'browser: requests for four letters typed in the search', budget: 1, ms: asked, unit: '  ' });
  }
  const client = fs.readFileSync(path.join(appDir, 'public', 'main.js'));
  rows.push({ label: `main.js in kB (${(gzipSync(client).length / 1000).toFixed(0)} kB with gzip)`, budget: 3500, ms: client.length / 1000, unit: '  ' });
} finally {
  await page?.close();
  await server?.close();
  try { fs.rmSync(temporary, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 }); } catch { /* the folder is in the temporary directory */ }
}

let over = 0;
console.log(`Pulse perf, ${small ? 'small' : 'full'} seed, median of ${REPEATS} (max in brackets), ${new Date().toISOString().slice(0, 10)}`);
for (const row of rows) {
  const bad = !(row.ms <= row.budget);
  if (bad) over += 1;
  const max = row.max === undefined ? '' : ` (${row.max.toFixed(0)})`;
  console.log(`${bad ? 'OVER ' : 'ok   '} ${Number.isNaN(row.ms) ? 'n/a'.padStart(6) : row.ms.toFixed(0).padStart(6)} ${row.unit ?? 'ms'}${max.padEnd(8)} budget ${String(row.budget).padStart(5)}  ${row.label}${row.note ? `  [${row.note}]` : ''}`);
}
console.log(over === 0 ? 'All within budget.' : `${over} over budget.`);
process.exitCode = over > 0 && !noFail && !small ? 1 : 0;
