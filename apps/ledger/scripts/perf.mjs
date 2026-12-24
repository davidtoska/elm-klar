// Speed of Ledger against the budgets of the plan (COMMON 2.6 and section 6), over HTTP on a
// server started here with a database of its own. Run it at the full seed on an idle machine.
//
//   node scripts/perf.mjs            full seed
//   node scripts/perf.mjs --small    small seed (says that the script works, not how fast Ledger is)
//   node scripts/perf.mjs --no-fail  prints the table and ends with 0
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { runGo } from '../../../scripts/lib/go.mjs';
import { api, appDir, sessionCookie } from './server.mjs';

const small = process.argv.includes('--small');
const noFail = process.argv.includes('--no-fail') || small;
const REPEATS = 7;
const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-ledger-perf-'));
const binary = path.join(temporary, process.platform === 'win32' ? 'ledger.exe' : 'ledger');
const build = runGo(['build', '-o', binary, './server'], { cwd: appDir, encoding: 'utf8' });
if (build.status !== 0) throw Error(build.stderr || build.stdout || 'Ledger build failed.');

async function start() {
  const began = performance.now();
  const child = spawn(binary, ['--demo', '--port', '0', '--seed-size', small ? 'small' : 'full', '--clock', '2026-12-13T09:00:00+01:00',
    '--db', path.join(temporary, 'ledger.sqlite')], { cwd: appDir, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stderr.on('data', chunk => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`startup timed out: ${output}`)); }, 300000);
    child.on('exit', code => { clearTimeout(deadline); reject(Error(`exited ${code}: ${output}`)); });
    child.stdout.on('data', chunk => {
      output += chunk;
      const match = /Ledger ready at (http:\/\/\S+)/.exec(output);
      if (match) { clearTimeout(deadline); resolve(match[1]); }
    });
  });
  return { url, ms: performance.now() - began,
    async close() { if (child.exitCode === null) { const exited = once(child, 'exit'); child.kill(); await exited; } } };
}

const rows = [];
let server;
try {
  server = await start();
  const seeded = server.ms;
  await server.close();
  server = await start();
  rows.push({ label: `server start on an existing database (the first start, with the seed: ${(seeded / 1000).toFixed(1)} s)`, budget: 2000, ms: server.ms });
  const { url } = server;
  const accountant = await sessionCookie(url, { email: 'anna.accountant@ledger.example', password: 'ledger-accountant-1' });
  const admin = await sessionCookie(url, { email: 'ingrid.admin@ledger.example', password: 'ledger-admin-1' });
  const get = async (cookie, target) => {
    const answer = await api(url, cookie, 'GET', target);
    if (answer.status !== 200) throw Error(`${target}: ${answer.status} ${answer.text.slice(0, 200)}`);
    return answer.body;
  };
  const measure = async (label, budget, cookie, target) => {
    const times = [];
    for (let i = 0; i < REPEATS; i++) {
      const began = performance.now();
      await get(cookie, target);
      times.push(performance.now() - began);
    }
    times.sort((a, b) => a - b);
    rows.push({ label, budget, ms: times[REPEATS >> 1], max: times[REPEATS - 1] });
  };
  for (const [label, target, q, cookie = accountant] of [
    ['journal', '/api/journal?', 'nord'], ['customers', '/api/customers?', 'nord'], ['invoices', '/api/invoices?', 'nord'],
    ['bank lines', '/api/bank/transactions?', 'nord'], ['open bank lines', '/api/bank/transactions?status=open&', 'nord'],
    ['suppliers', '/api/suppliers?', 'as'], ['bills', '/api/bills?', 'nord'], ['products', '/api/products?', 'rope'],
    ['reminder candidates', '/api/reminders/candidates?', 'nord'], ['audit log', '/api/audit?', 'invoice', admin],
  ]) {
    const { total } = await get(cookie, `${target}pageSize=25`);
    const last = Math.max(1, Math.ceil(total / 25));
    await measure(`${label}, page 1 of ${total} rows`, 100, cookie, `${target}pageSize=25`);
    await measure(`${label}, last page (${last})`, 250, cookie, `${target}pageSize=25&page=${last}`);
    await measure(`${label}, with q=${q}`, 250, cookie, `${target}pageSize=25&q=${q}`);
  }
  const accounts = await get(accountant, '/api/accounts?pageSize=100');
  const bank = accounts.items.find(a => a.code === '1920').id;
  await measure('ledger of the bank account, page 1', 100, accountant, `/api/accounts/${bank}/lines?pageSize=25`);
  const open = (await get(accountant, '/api/bank/transactions?status=open&direction=in&pageSize=25')).items[0].id;
  await measure('suggestions for a bank line', 100, accountant, `/api/bank/transactions/${open}/suggestions`);
  for (const tile of ['cash', 'vat', 'result', 'bank', 'invoiced', 'revenue-costs', 'aged', 'cash-forecast', 'cost-classes', 'receivables', 'close', 'payables', 'for-you'])
    await measure(`dashboard: ${tile}`, 300, accountant, `/api/reports/dashboard/${tile}`);
  for (const report of ['trial-balance', 'profit-loss', 'balance-sheet', 'aged']) await measure(`report: ${report}`, 150, accountant, `/api/reports/${report}`);
  await measure('bills to pay', 150, accountant, '/api/payment-runs/payable');
  await measure('payment runs', 150, accountant, '/api/payment-runs');
  await measure('report: VAT terms', 150, accountant, '/api/vat/terms');
  await measure('report: budget', 150, accountant, '/api/budgets/2026');
  await measure('chart of accounts', 150, accountant, '/api/accounts/tree');
  await measure('search', 300, accountant, '/api/search?q=nord');
} finally {
  await server?.close();
  fs.rmSync(temporary, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 });
}

const over = rows.filter(row => !(row.ms <= row.budget)).length;
console.log(`Ledger, ${small ? 'small' : 'full'} seed, median of ${REPEATS} (slowest in brackets), ${new Date().toISOString().slice(0, 10)}`);
for (const row of rows) console.log(`${row.ms <= row.budget ? 'ok  ' : 'OVER'} ${row.ms.toFixed(0).padStart(5)} ms ${row.max === undefined ? '' : `(${row.max.toFixed(0)})`.padEnd(7)} of ${row.budget}  ${row.label}`);
console.log(over === 0 ? 'All within budget.' : `${over} over budget.`);
process.exitCode = over > 0 && !noFail ? 1 : 0;
