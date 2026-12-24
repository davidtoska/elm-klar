// Speed of Fleet against the budgets of COMMON 2.6, over HTTP and in the browser, on a server started here with
// a database of its own. Meant for an idle machine at the full seed. Not part of any test run.
//
//   node scripts/perf.mjs            full seed
//   node scripts/perf.mjs --small    small seed (the numbers say nothing about the budgets)
//   node scripts/perf.mjs --no-fail  print the table and exit 0 whatever it says
//   node scripts/perf.mjs --server   leave the browser part out
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { runGo } from '../../../scripts/lib/go.mjs';
import { browser } from '../../../scripts/lib/browser.mjs';
import { apiSignIn, appDir, clock, goto, people } from './server.mjs';

const small = process.argv.includes('--small');
const noFail = process.argv.includes('--no-fail');
const REPEATS = 7;
const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-fleet-perf-'));
const binary = path.join(temporary, process.platform === 'win32' ? 'fleet.exe' : 'fleet');
const database = path.join(temporary, 'fleet.sqlite');
const build = runGo(['build', '-o', binary, './server'], { cwd: appDir, encoding: 'utf8' });
if (build.status !== 0) throw Error(build.stderr || build.stdout || 'Fleet build failed.');

// Starts the server on the database and answers { url, ms (until the ready line), close() }.
async function start() {
  const began = performance.now();
  const child = spawn(binary, ['--demo', '--port', '0', '--seed-size', small ? 'small' : 'full', '--clock', clock, '--db', database],
    { cwd: appDir, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stderr.on('data', (chunk) => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`startup timed out: ${output}`)); }, 300000);
    child.on('exit', (code) => { clearTimeout(deadline); reject(Error(`exited ${code}: ${output}`)); });
    child.stdout.on('data', (chunk) => {
      output += chunk;
      const match = /Fleet ready at (http:\/\/\S+)/.exec(output);
      if (match) { clearTimeout(deadline); resolve(match[1]); }
    });
  });
  return { url, ms: performance.now() - began, async close() { if (child.exitCode === null) { const exited = once(child, 'exit'); child.kill(); await exited; } } };
}

const median = (list) => [...list].sort((a, b) => a - b)[Math.floor(list.length / 2)];
const rows = [];
let server;
let page;

async function measure(label, budget, cookie, address) {
  const times = [];
  let body = '';
  for (let i = 0; i < REPEATS; i += 1) {
    const began = performance.now();
    const response = await fetch(server.url + address, { headers: { Cookie: cookie, Accept: 'application/json' } });
    body = await response.text();
    if (response.status !== 200) { rows.push({ label, budget, ms: NaN, note: `HTTP ${response.status}` }); return null; }
    times.push(performance.now() - began);
  }
  rows.push({ label, budget, ms: median(times), max: Math.max(...times) });
  try { return JSON.parse(body); } catch { return null; }
}

try {
  server = await start();
  const seeded = server.ms;
  await server.close();
  const size = [database, `${database}-wal`].reduce((sum, file) => sum + (fs.existsSync(file) ? fs.statSync(file).size : 0), 0) / 1048576;
  server = await start();
  rows.push({ label: `server start on an existing database (first start with seeding ${(seeded / 1000).toFixed(1)} s, ${size.toFixed(0)} MB)`, budget: 2000, ms: server.ms });
  const admin = await apiSignIn(server.url, people.ada);
  const driver = await apiSignIn(server.url, people.ola);

  const lists = [['orders, 60 days (the default)', '/api/orders?'], ['orders, all', '/api/orders?window=all&'], ['routes, the default', '/api/routes?'], ['routes, all', '/api/routes?window=all&'],
    ['customers', '/api/customers?'], ['drivers', '/api/drivers?'], ['vehicles', '/api/vehicles?'], ['work orders', '/api/work-orders?filter=all&'], ['exceptions', '/api/exceptions?'], ['audit log', '/api/audit?'], ['users', '/api/users?']];
  for (const [label, base] of lists) {
    const first = await measure(`${label}, page 1`, 100, admin, `${base}pageSize=25`);
    if (!first) continue;
    const last = Math.max(1, Math.ceil((first.total ?? 0) / 25));
    if (last > 1) await measure(`${label}, last page (${last})`, 250, admin, `${base}pageSize=25&page=${last}`);
    await measure(`${label}, q=lund`, 250, admin, `${base}pageSize=25&q=lund`);
  }
  const years = 'from=2024-12-14&to=2026-12-13';
  for (const [label, budget, address] of [
    ['dashboard tiles', 300, '/api/dashboard/tiles'], ['dashboard on-time chart', 300, '/api/dashboard/on-time'], ['dashboard status', 300, '/api/dashboard/status'], ['dashboard hours', 300, '/api/dashboard/hourly'],
    ['dashboard at risk', 300, '/api/dashboard/at-risk'], ['dashboard manager', 300, '/api/dashboard/manager'],
    ['on-time report, 24 months', 300, `/api/reports/on-time?${years}`], ['on-time report by customer', 300, `/api/reports/on-time?${years}&group=customer`], ['on-time report by driver', 300, `/api/reports/on-time?${years}&group=driver`],
    ['failures report, 24 months', 300, `/api/reports/failures?${years}`], ['failures report by customer', 300, `/api/reports/failures?${years}&group=customer`], ['utilisation, 24 months', 300, `/api/reports/utilisation?${years}`], ['utilisation by driver', 300, `/api/reports/utilisation?${years}&group=driver`],
    ['plan of a day', 150, '/api/plan/2026-12-14'], ['dispatch board of a day', 150, '/api/board/2026-12-14'], ['plan counts of a month', 150, '/api/plan/counts?from=2026-12-01&to=2026-12-31'],
    ['search a number', 250, '/api/search?q=NF-1000'], ['search a word', 250, '/api/search?q=apotek'], ['shifts of a week', 250, '/api/shifts?from=2026-12-14&to=2026-12-20&depot=1'],
    ['maintenance due', 250, '/api/maintenance/due'], ['maintenance calendar', 250, '/api/maintenance/calendar?from=2026-12-01&to=2027-01-31'], ['a customer', 250, '/api/customers/1'], ['tiles of a customer', 250, '/api/customers/1/stats'], ['changes poll', 100, '/api/changes'],
  ]) await measure(label, budget, admin, address);
  await measure('the run sheet (driver)', 250, driver, '/api/my/route');
  const draft = ((await (await fetch(server.url + '/api/routes?window=all&status=draft&pageSize=100', { headers: { Cookie: admin } })).json()).items ?? []).sort((x, y) => (y.stopsTotal ?? 0) - (x.stopsTotal ?? 0))[0];
  if (draft) await measure(`the proposed sequence of a draft with ${draft.stopsTotal ?? '?'} stops`, 100, admin, `/api/routes/${draft.id}/proposal`);

  if (!process.argv.includes('--server')) {
    page = await browser({ waitMs: 20000 });
    const until = async (expression, label) => { await page.wait(expression, label); return page.evaluate('performance.now()'); };
    await goto(page, server.url + '/');
    await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
    await page.text('#sign-in-email', people.dana.email);
    await page.click('input[type=password]');
    await page.send('Input.insertText', { text: people.dana.password });
    let began = await page.evaluate('performance.now()');
    await page.click('#sign-in');
    rows.push({ label: 'browser: Sign in pressed to the start page drawn', budget: 1500, ms: await until('document.body.innerText.includes("Orders due today")', 'the start page') - began });
    for (const address of ['/orders', '/routes', '/customers']) {
      await page.wait(`!!document.querySelector('nav a[href="${address}"]')`, address);
      began = await page.evaluate('performance.now()');
      await page.click(`nav a[href="${address}"]`);
      rows.push({ label: `browser: ${address} from the navigation, rows drawn`, budget: 500, ms: await until(`location.pathname === ${JSON.stringify(address)} && document.querySelectorAll('tbody tr').length > 5`, address) - began });
    }
    await page.click('nav a[href="/orders"]');
    await page.wait(`location.pathname === '/orders' && !!document.querySelector('#orders-search')`, 'the search box');
    await page.evaluate('performance.clearResourceTimings()');
    await page.click('#orders-search');
    for (const letter of 'lund') await page.send('Input.insertText', { text: letter });
    await page.wait('location.search.includes("lund")', 'the search in the address');
    await new Promise((resolve) => setTimeout(resolve, 800));
    const asked = await page.evaluate(`performance.getEntriesByType('resource').filter((e) => e.name.includes('/api/orders?')).length`);
    rows.push({ label: 'browser: requests for four letters typed in the search', budget: 1, ms: asked, unit: '  ' });
  }
} finally {
  await page?.close();
  await server?.close();
  try { fs.rmSync(temporary, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 }); } catch { /* the folder is in the temporary directory */ }
}

let over = 0;
console.log(`Fleet perf, ${small ? 'small' : 'full'} seed, median of ${REPEATS} (max in brackets), ${new Date().toISOString().slice(0, 10)}`);
for (const row of rows) {
  const bad = !(row.ms <= row.budget);
  if (bad) over += 1;
  const max = row.max === undefined ? '' : ` (${row.max.toFixed(0)})`;
  console.log(`${bad ? 'OVER ' : 'ok   '} ${Number.isNaN(row.ms) ? 'n/a'.padStart(6) : row.ms.toFixed(0).padStart(6)} ${row.unit ?? 'ms'}${max.padEnd(8)} budget ${String(row.budget).padStart(5)}  ${row.label}${row.note ? `  [${row.note}]` : ''}`);
}
console.log(over === 0 ? 'All within budget.' : `${over} over budget.`);
process.exitCode = over > 0 && !noFail && !small ? 1 : 0;
