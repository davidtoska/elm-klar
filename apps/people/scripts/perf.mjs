// Speed of People against the budgets of COMMON 2.6, measured over HTTP on a server started here
// with a database of its own. The orchestrator runs it at the full seed on an idle machine; a lane
// runs it at most once at the small seed (`--small`). Not part of any test run.
//
//   node scripts/perf.mjs            full seed
//   node scripts/perf.mjs --small    small seed (the numbers do not mean anything for the budgets)
//   node scripts/perf.mjs --no-fail  print the table and exit 0 whatever it says
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';
import { runGo } from '../../../scripts/lib/go.mjs';

const dir = fileURLToPath(new URL('..', import.meta.url));
const small = process.argv.includes('--small');
const noFail = process.argv.includes('--no-fail');
const REPEATS = 7;

const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-people-perf-'));
const binary = path.join(temporary, process.platform === 'win32' ? 'people.exe' : 'people');
const database = path.join(temporary, 'people.sqlite');

const build = runGo(['build', '-o', binary, './server'], { cwd: dir, encoding: 'utf8' });
if (build.status !== 0) throw Error(build.stderr || build.stdout || 'People build failed.');

// Starts the server on the database and answers { url, ms (until the ready line), close() }.
async function start(extra = []) {
  const began = performance.now();
  const child = spawn(binary, ['--demo', '--port', '0', '--seed-size', small ? 'small' : 'full', '--db', database, '--public', path.join(dir, 'public'), ...extra],
    { cwd: dir, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stderr.on('data', (chunk) => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`startup timed out: ${output}`)); }, 300000);
    child.on('exit', (code) => { clearTimeout(deadline); reject(Error(`exited ${code}: ${output}`)); });
    child.stdout.on('data', (chunk) => {
      output += chunk;
      const match = /People ready at (http:\/\/\S+)/.exec(output);
      if (match) { clearTimeout(deadline); resolve(match[1]); }
    });
  });
  return {
    url,
    ms: performance.now() - began,
    async close() {
      if (child.exitCode === null) { const exited = once(child, 'exit'); child.kill(); await exited; }
    },
  };
}

let counter = 0;
async function request(url, cookie, pathAndQuery, method = 'GET') {
  const began = performance.now();
  const headers = { Cookie: cookie, Accept: 'application/json' };
  if (method !== 'GET') { headers['Content-Type'] = 'application/json'; headers['Idempotency-Key'] = `perf-${++counter}`; }
  const response = await fetch(url + pathAndQuery, { method, headers, body: method === 'GET' ? undefined : '{}' });
  const text = await response.text();
  return { ms: performance.now() - began, status: response.status, body: text };
}

async function signIn(url, key) {
  const began = performance.now();
  const response = await fetch(url + '/api/session', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': `perf-${++counter}` }, body: JSON.stringify({ email: `${key}@people.example`, password: `people-${key}-1` }) });
  await response.text();
  const cookie = (response.headers.getSetCookie?.() || []).map((c) => c.split(';')[0]).join('; ');
  return { cookie, ms: performance.now() - began, status: response.status };
}

const median = (list) => [...list].sort((a, b) => a - b)[Math.floor(list.length / 2)];
const rows = [];

async function measure(label, budget, url, cookie, pathAndQuery, expect = 200) {
  const times = [];
  for (let i = 0; i < REPEATS; i += 1) {
    const result = await request(url, cookie, pathAndQuery);
    if (result.status !== expect) { rows.push({ label, budget, ms: NaN, note: `HTTP ${result.status}` }); return; }
    times.push(result.ms);
  }
  rows.push({ label, budget, ms: median(times), max: Math.max(...times) });
}

let server;
try {
  server = await start();
  const seeded = server.ms;
  await server.close();
  server = await start();
  rows.push({ label: `server start on an existing database (first start with seeding: ${(seeded / 1000).toFixed(1)} s)`, budget: 2000, ms: server.ms });
  const { url } = server;
  const login = await signIn(url, 'hr');
  if (login.status !== 200) throw Error(`hr sign-in failed: ${login.status}`);
  rows.push({ label: 'sign-in request (the page then draws; the browser files hold the 1.5 s case)', budget: 1500, ms: login.ms });
  const hr = login.cookie;
  const admin = (await signIn(url, 'admin')).cookie;
  const manager = (await signIn(url, 'manager')).cookie;

  // Lists: page 1 in the default sort, the last page, and with q.
  const lists = [
    ['employees', hr, '/api/employees', 'lund'],
    ['leave requests', hr, '/api/leave/requests', 'lund'],
    ['leave balances (people first)', hr, '/api/leave/balances', 'lund'],
    ['audit log', hr, '/api/audit', 'hire'],
    ['checklists', hr, '/api/checklists', 'lund'],
    ['departments', hr, '/api/departments', 'eng'],
    ['users', admin, '/api/users', 'hr'],
  ];
  for (const [label, cookie, base, q] of lists) {
    const first = await request(url, cookie, `${base}?pageSize=25`);
    if (first.status !== 200) { rows.push({ label: `${label}, page 1`, budget: 100, ms: NaN, note: `HTTP ${first.status}` }); continue; }
    const total = JSON.parse(first.body).total ?? 0;
    const lastPage = Math.max(1, Math.ceil(total / 25));
    await measure(`${label}, page 1 (${total} rows)`, 100, url, cookie, `${base}?pageSize=25`);
    await measure(`${label}, last page (${lastPage})`, 250, url, cookie, `${base}?pageSize=25&page=${lastPage}`);
    await measure(`${label}, with q=${q}`, 250, url, cookie, `${base}?pageSize=25&q=${encodeURIComponent(q)}`);
  }
  // Reports, the calendar, the tree and the Home blocks.
  await measure('leave balances for 2025', 300, url, hr, '/api/leave/balances?pageSize=25&year=2025');
  await measure('leave calendar, one month', 300, url, hr, '/api/leave/calendar?from=2026-06-01&to=2026-06-30');
  await measure('absence report, 24 months', 300, url, hr, '/api/reports/absence?from=2024-06-01&to=2026-06-01');
  await measure('workforce report, 24 months', 300, url, hr, '/api/reports/workforce?from=2024-06-01&to=2026-06-01');
  await measure('department tree', 300, url, hr, '/api/departments/tree');
  await measure('department tree as of 2026-01-01', 300, url, hr, '/api/departments/tree?asOf=2026-01-01');
  for (const part of ['me', 'company', 'headcountByMonth', 'hiresAndLeavers', 'byDepartment', 'activity']) {
    await measure(`home block ${part}`, 300, url, hr, `/api/me/home/${part}`);
  }
  await measure('home block team (manager)', 300, url, manager, '/api/me/home/team');
  await measure('inbox', 300, url, hr, '/api/inbox');
  await measure('search "lund"', 300, url, hr, '/api/search?q=lund');
  await measure('changes poll', 100, url, hr, '/api/changes?since=0');
} finally {
  await server?.close();
  try { fs.rmSync(temporary, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 }); } catch { /* the folder is in the temporary directory */ }
}

// The roll-forward of one ordinary day (budget 200 ms) and of 1 January (3 s) is timed by
// the Go tests of rollforward_test.go on the full seed, not here.
let over = 0;
console.log(`People perf, ${small ? 'small' : 'full'} seed, median of ${REPEATS} (max in brackets), ${new Date().toISOString().slice(0, 10)}`);
for (const row of rows) {
  const bad = !(row.ms <= row.budget);
  if (bad) over += 1;
  const max = row.max === undefined ? '' : ` (${row.max.toFixed(0)})`;
  console.log(`${bad ? 'OVER ' : 'ok   '} ${Number.isNaN(row.ms) ? 'n/a'.padStart(6) : row.ms.toFixed(0).padStart(6)} ms${max.padEnd(8)} budget ${String(row.budget).padStart(5)}  ${row.label}${row.note ? `  [${row.note}]` : ''}`);
}
console.log(over === 0 ? 'All within budget.' : `${over} over budget.`);
process.exitCode = over > 0 && !noFail && !small ? 1 : 0;
