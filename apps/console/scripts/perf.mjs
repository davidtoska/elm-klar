// Speed of Console against the budgets of COMMON 2.6, measured over HTTP on a server started here
// with a database of its own. The orchestrator runs it at the full seed on an idle machine; a lane
// runs it once at the small seed (`--small`). Not part of any test run.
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

const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-console-perf-'));
const binary = path.join(temporary, process.platform === 'win32' ? 'console.exe' : 'console');
const database = path.join(temporary, 'console.sqlite');

const build = runGo(['build', '-o', binary, './server'], { cwd: dir, encoding: 'utf8' });
if (build.status !== 0) throw Error(build.stderr || build.stdout || 'Console build failed.');

// Starts the server on the database and answers { url, ms (until the ready line), close() }.
async function start() {
  const began = performance.now();
  const child = spawn(binary, ['--demo', '--port', '0', '--seed-size', small ? 'small' : 'full', '--db', database, '--public', path.join(dir, 'public')],
    { cwd: dir, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stderr.on('data', (chunk) => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`startup timed out: ${output}`)); }, 300000);
    child.on('exit', (code) => { clearTimeout(deadline); reject(Error(`exited ${code}: ${output}`)); });
    child.stdout.on('data', (chunk) => {
      output += chunk;
      const match = /Console ready at (http:\/\/\S+)/.exec(output);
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
async function request(url, cookie, pathAndQuery) {
  const began = performance.now();
  const response = await fetch(url + pathAndQuery, { headers: { Cookie: cookie, Accept: 'application/json' } });
  const text = await response.text();
  return { ms: performance.now() - began, status: response.status, body: text };
}

async function signIn(url, email, password) {
  const began = performance.now();
  const response = await fetch(url + '/api/session', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': `perf-${++counter}` }, body: JSON.stringify({ email, password }) });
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
    if (result.status !== expect) { rows.push({ label, budget, ms: NaN, note: `HTTP ${result.status}` }); return null; }
    times.push(result.ms);
  }
  rows.push({ label, budget, ms: median(times), max: Math.max(...times) });
  return null;
}

const INGRID = ['astrid@fjordbase.example', 'console-admin-1'];
const KARI = ['kari@nordlys.example', 'console-owner-1'];
let server;
try {
  server = await start();
  const seeded = server.ms;
  await server.close();
  server = await start();
  rows.push({ label: `server start on an existing database (first start with seeding: ${(seeded / 1000).toFixed(1)} s)`, budget: 2000, ms: server.ms });
  const { url } = server;
  const login = await signIn(url, ...INGRID);
  if (login.status !== 200) throw Error(`staff sign-in failed: ${login.status}`);
  rows.push({ label: 'sign-in request (the page then draws; the browser files hold the 1.5 s case)', budget: 1500, ms: login.ms });
  const staff = login.cookie;
  const kari = (await signIn(url, ...KARI)).cookie;

  const tenants = JSON.parse((await request(url, staff, '/api/tenants?pageSize=100')).body);
  const bySlug = (slug) => tenants.items.find((t) => t.slug === slug)?.id;
  let nordlys = bySlug('nordlys');
  let bigOrg = bySlug('big-org');
  if (!nordlys || !bigOrg) {
    const found = JSON.parse((await request(url, staff, '/api/tenants?q=nordlys&pageSize=100')).body).items.find((t) => t.slug === 'nordlys');
    nordlys = found?.id;
    bigOrg = JSON.parse((await request(url, staff, '/api/tenants?q=big-org&pageSize=100')).body).items.find((t) => t.slug === 'big-org')?.id;
  }

  // Lists: page 1 in the default sort, the last page, and with q.
  const lists = [
    ['tenants', staff, '/api/tenants', 'nordlys'],
    ['members (Hafslund Kraftnett)', staff, `/api/tenants/${bigOrg}/members`, 'ola'],
    ['members (Nordlys)', kari, `/api/tenants/${nordlys}/members`, 'ola'],
    ['invitations (Nordlys)', kari, `/api/tenants/${nordlys}/invitations`, 'a'],
    ['audit log', staff, '/api/audit', 'tenant'],
    ['audit log (Nordlys)', kari, `/api/tenants/${nordlys}/audit`, 'key'],
    ['support sessions', staff, '/api/impersonations', 'ticket'],
    ['usage report tenants', staff, '/api/reports/usage/tenants', 'a'],
    ['API requests (Nordlys)', kari, `/api/tenants/${nordlys}/api-requests`, 'whoami'],
    ['flags', staff, '/api/flags', 'export'],
    ['delivery log', staff, '/api/deliveries', 'document'],
    ['delivery log (Nordlys, tenant filter)', staff, `/api/deliveries?tenant=${nordlys}`, 'document'],
    ['event log', staff, '/api/events', 'document'],
    ['invoices', staff, '/api/invoices', 'INV-2026'],
    ['invoices (Nordlys)', kari, `/api/tenants/${nordlys}/invoices`, 'INV'],
    ['outbox', staff, '/api/outbox', 'invoice'],
  ];
  for (const [label, cookie, address, q] of lists) {
    const base = address.includes('?') ? `${address}&` : `${address}?`;
    const first = await request(url, cookie, `${base}pageSize=25`);
    if (first.status !== 200) { rows.push({ label: `${label}, page 1`, budget: 100, ms: NaN, note: `HTTP ${first.status}` }); continue; }
    const total = JSON.parse(first.body).total ?? 0;
    const lastPage = Math.max(1, Math.ceil(total / 25));
    await measure(`${label}, page 1 (${total} rows)`, 100, url, cookie, `${base}pageSize=25`);
    await measure(`${label}, last page (${lastPage})`, 250, url, cookie, `${base}pageSize=25&page=${lastPage}`);
    await measure(`${label}, with q=${q}`, 250, url, cookie, `${base}pageSize=25&q=${encodeURIComponent(q)}`);
  }
  // Dashboard tiles and the rest of the endpoints that are not lists.
  for (const tile of ['tenants', 'trials', 'members', 'invitations', 'requests', 'mrr', 'overdue', 'webhooks', 'mrrByPlan', 'signups', 'deliveries14']) {
    await measure(`dashboard tile ${tile}`, 300, url, staff, `/api/dashboard/${tile}`);
  }
  await measure('tenant overview (Nordlys)', 300, url, kari, `/api/tenants/${nordlys}`);
  await measure('API keys (Nordlys)', 300, url, kari, `/api/tenants/${nordlys}/api-keys`);
  await measure('API keys (Hafslund Kraftnett)', 300, url, staff, `/api/tenants/${bigOrg}/api-keys`);
  await measure('search "nord"', 300, url, staff, '/api/search?q=nord');
  await measure('attention list', 300, url, staff, '/api/attention');
  await measure('organisation home (Nordlys)', 300, url, kari, `/api/tenants/${nordlys}/home`);
  await measure('usage (Nordlys)', 300, url, kari, `/api/tenants/${nordlys}/usage/summary`);
  await measure('revenue report, 24 months', 300, url, staff, '/api/reports/revenue?from=2025-01&to=2026-12&currency=nok');
  await measure('usage report, 24 months', 300, url, staff, '/api/reports/usage?from=2025-01&to=2026-12');
  await measure('all flags evaluated for Nordlys', 100, url, staff, `/api/flags/evaluate-all?tenant=${nordlys}&env=production`);
  await measure('changes poll', 100, url, staff, '/api/changes?since=1');
} finally {
  await server?.close();
  try { fs.rmSync(temporary, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 }); } catch {}
}

let over = 0;
console.log(`Console perf, ${small ? 'small' : 'full'} seed, median of ${REPEATS} (max in brackets), ${new Date().toISOString().slice(0, 10)}`);
for (const row of rows) {
  const bad = !(row.ms <= row.budget);
  if (bad) over += 1;
  const max = row.max === undefined ? '' : ` (${row.max.toFixed(0)})`;
  console.log(`${bad ? 'OVER ' : 'ok   '} ${Number.isNaN(row.ms) ? 'n/a'.padStart(6) : row.ms.toFixed(0).padStart(6)} ms${max.padEnd(8)} budget ${String(row.budget).padStart(5)}  ${row.label}${row.note ? `  [${row.note}]` : ''}`);
}
console.log(over === 0 ? 'All within budget.' : `${over} over budget.`);
process.exitCode = over > 0 && !noFail && !small ? 1 : 0;
