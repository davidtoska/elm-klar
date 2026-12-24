// Speed of Campus against the budgets of COMMON 2.6, over HTTP and in the browser, on a server started here with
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
import { apiSignIn, appDir, clock, englishBrowser, goto, people } from './server.mjs';

const small = process.argv.includes('--small');
const noFail = process.argv.includes('--no-fail');
const REPEATS = 7;
const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-campus-perf-'));
const binary = path.join(temporary, process.platform === 'win32' ? 'campus.exe' : 'campus');
const database = path.join(temporary, 'campus.sqlite');
const build = runGo(['build', '-o', binary, './server'], { cwd: appDir, encoding: 'utf8' });
if (build.status !== 0) throw Error(build.stderr || build.stdout || 'Campus build failed.');

// Starts the server on the database and answers { url, ms (until the ready line), close() }.
async function start() {
  const began = performance.now();
  const child = spawn(binary, ['--demo', '--port', '0', '--seed-size', small ? 'small' : 'full', '--clock', clock, '--clock-stopped', '--db', database, '--public', path.join(appDir, 'public')],
    { cwd: appDir, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stderr.on('data', (chunk) => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`startup timed out: ${output}`)); }, 300000);
    child.on('exit', (code) => { clearTimeout(deadline); reject(Error(`exited ${code}: ${output}`)); });
    child.stdout.on('data', (chunk) => {
      output += chunk;
      const match = /Campus ready at (http:\/\/\S+)/.exec(output);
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
  const size = fs.statSync(database).size / 1048576;
  server = await start();
  rows.push({ label: `server start on an existing database (first start with seeding ${(seeded / 1000).toFixed(1)} s, ${size.toFixed(0)} MB)`, budget: 2000, ms: server.ms });
  const admin = await apiSignIn(server.url, people.astrid);
  const teacher = await apiSignIn(server.url, people.ingrid);
  const guardian = await apiSignIn(server.url, people.kari);

  const lists = [['students', '/api/students?'], ['guardians', '/api/guardians?'], ['staff', '/api/staff?'], ['courses', '/api/courses?'], ['sections', '/api/sections?'],
    ['absence notices', '/api/absence-notices?'], ['absence log, two weeks (the default)', '/api/attendance/log?from=2026-12-01&to=2026-12-14&'], ['gradebooks', '/api/gradebooks?'],
    ['messages', '/api/messages?'], ['follow-ups', '/api/followups?'], ['invoices', '/api/invoices?'], ['payments', '/api/payments?'], ['audit log', '/api/audit?'], ['users', '/api/users?']];
  for (const [label, base] of lists) {
    const first = await measure(`${label}, page 1`, 100, admin, `${base}pageSize=25`);
    if (!first) continue;
    const last = Math.max(1, Math.ceil((first.total ?? 0) / 25));
    if (last > 1) await measure(`${label}, last page (${last})`, 250, admin, `${base}pageSize=25&page=${last}`);
    await measure(`${label}, q=lund`, 250, admin, `${base}pageSize=25&q=lund`);
  }
  for (const [label, address] of [
    ['attendance report, eight weeks (the default)', '/api/reports/attendance?from=2026-10-20&to=2026-12-14'], ['absence log, three months, page 1', '/api/attendance/log?pageSize=25&from=2026-09-15&to=2026-12-14'], ['grades report', '/api/reports/grades'], ['fee report', '/api/reports/fees'],
    ['tile students', '/api/dashboard/students'], ['tile attendance rate', '/api/dashboard/attendanceRate'], ['tile unexplained today', '/api/dashboard/unexplainedToday'],
    ['chart attendance', '/api/dashboard/charts/attendance'], ['chart absences', '/api/dashboard/charts/absences'], ['chart grades', '/api/dashboard/charts/grades'],
    ['registers of a day', '/api/attendance/day?date=2026-12-14'], ['timetable, one day', '/api/timetable?from=2026-12-14&to=2026-12-14'], ['timetable, one week', '/api/timetable?from=2026-12-14&to=2026-12-20'],
    ['clash report', '/api/timetable/clashes'], ['grade approvals', '/api/grades/approvals'], ['admissions board', '/api/applications'], ['search', '/api/search?q=lund'], ['changes poll', '/api/changes'],
  ]) await measure(label, 300, admin, address);
  await measure('my day (teacher)', 300, teacher, '/api/my-day');
  await measure('portal home (guardian)', 300, guardian, '/api/portal/children');

  if (!process.argv.includes('--server')) {
    page = await browser({ waitMs: 20000 });
    await englishBrowser(page);
    const until = async (expression, label) => { await page.wait(expression, label); return page.evaluate('performance.now()'); };
    await goto(page, server.url + '/');
    await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
    await page.text('#sign-in-email', people.marte.email);
    await page.click('input[type=password]');
    await page.send('Input.insertText', { text: people.marte.password });
    let began = await page.evaluate('performance.now()');
    await page.click('#sign-in-submit');
    rows.push({ label: 'browser: Sign in pressed to the start page drawn', budget: 1500, ms: await until('document.body.innerText.includes("Students enrolled")', 'the start page') - began });
    for (const address of ['/students', '/sections', '/invoices'].map((a) => (a === '/invoices' ? '/fees/invoices' : a))) {
      await page.wait(`!!document.querySelector('nav a[href="${address}"]')`, address);
      began = await page.evaluate('performance.now()');
      await page.click(`nav a[href="${address}"]`);
      rows.push({ label: `browser: ${address} from the navigation, rows drawn`, budget: 500, ms: await until(`location.pathname === ${JSON.stringify(address)} && document.querySelectorAll('tbody tr').length > 5`, address) - began });
    }
    await page.click('nav a[href="/students"]');
    await page.wait(`location.pathname === '/students' && !!document.querySelector('#students-search')`, 'the search box');
    await page.evaluate('performance.clearResourceTimings()');
    await page.click('#students-search');
    for (const letter of 'lund') await page.send('Input.insertText', { text: letter });
    await page.wait('location.search.includes("lund")', 'the search in the address');
    await new Promise((resolve) => setTimeout(resolve, 800));
    const asked = await page.evaluate(`performance.getEntriesByType('resource').filter((e) => e.name.includes('/api/students?')).length`);
    rows.push({ label: 'browser: requests for four letters typed in the search', budget: 1, ms: asked, unit: '  ' });
  }
} finally {
  await page?.close();
  await server?.close();
  try { fs.rmSync(temporary, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 }); } catch { /* the folder is in the temporary directory */ }
}

let over = 0;
console.log(`Campus perf, ${small ? 'small' : 'full'} seed, median of ${REPEATS} (max in brackets), ${new Date().toISOString().slice(0, 10)}`);
for (const row of rows) {
  const bad = !(row.ms <= row.budget);
  if (bad) over += 1;
  const max = row.max === undefined ? '' : ` (${row.max.toFixed(0)})`;
  console.log(`${bad ? 'OVER ' : 'ok   '} ${Number.isNaN(row.ms) ? 'n/a'.padStart(6) : row.ms.toFixed(0).padStart(6)} ${row.unit ?? 'ms'}${max.padEnd(8)} budget ${String(row.budget).padStart(5)}  ${row.label}${row.note ? `  [${row.note}]` : ''}`);
}
console.log(over === 0 ? 'All within budget.' : `${over} over budget.`);
process.exitCode = over > 0 && !noFail && !small ? 1 : 0;
