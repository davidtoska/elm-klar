// Speed of Tracker against the budgets of COMMON 2.6 and plan section 6, over HTTP and in the browser, on
// a server started here with a database of its own. Meant for an idle machine at the full seed. Not part of
// any test run.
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
import { api, apiSignIn, appDir, defaultClock, goto, people } from './server.mjs';

const small = process.argv.includes('--small');
const noFail = process.argv.includes('--no-fail');
const REPEATS = 7;
const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-tracker-perf-'));
const binary = path.join(temporary, process.platform === 'win32' ? 'tracker.exe' : 'tracker');
const database = path.join(temporary, 'tracker.sqlite');
const rows = [];
let server;
let page;

// Starts the program from the temporary folder without --public, so the client it serves is the one
// compiled into it. Answers { url, ms (until the ready line), close() }.
async function start() {
  const began = performance.now();
  const child = spawn(binary, ['--demo', '--port', '0', '--seed-size', small ? 'small' : 'full', '--clock', defaultClock, '--db', database],
    { cwd: temporary, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stderr.on('data', chunk => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`startup timed out: ${output}`)); }, 300000);
    child.on('exit', code => { clearTimeout(deadline); reject(Error(`exited ${code}: ${output}`)); });
    child.stdout.on('data', chunk => {
      output += chunk;
      const match = /Tracker ready at (http:\/\/\S+)/.exec(output);
      if (match) { clearTimeout(deadline); resolve(match[1]); }
    });
  });
  return { url, ms: performance.now() - began, async close() { if (child.exitCode === null) { const exited = once(child, 'exit'); child.kill(); await exited; } } };
}

const median = list => [...list].sort((a, b) => a - b)[Math.floor(list.length / 2)];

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

// One write, timed once; a write cannot be repeated seven times with the same work to do.
async function write(label, budget, cookie, method, address, body, status = 200) {
  const began = performance.now();
  const reply = await api(server.url, cookie, method, address, body);
  const ms = performance.now() - began;
  rows.push(reply.status === status ? { label, budget, ms } : { label, budget, ms: NaN, note: `HTTP ${reply.status} ${JSON.stringify(reply.body).slice(0, 160)}` });
  return reply.body;
}

try {
  const build = runGo(['build', '-o', binary, './server'], { cwd: appDir, encoding: 'utf8' });
  if (build.status !== 0) throw Error(build.stderr || build.stdout || 'Tracker build failed.');
  server = await start();
  const seeded = server.ms;
  await server.close();
  const size = fs.statSync(database).size / 1048576;
  rows.push({ label: 'first start with seeding', budget: 15000, ms: seeded });
  rows.push({ label: 'size of the seeded database', budget: 80, ms: size, unit: 'MB' });
  server = await start();
  rows.push({ label: 'server start on an existing database', budget: 2000, ms: server.ms });
  const ada = await apiSignIn(server.url, people.ada);
  const mia = await apiSignIn(server.url, people.mia);
  const gus = await apiSignIn(server.url, people.gus);

  const lists = [['all issues', '/api/issues?', ada], ['all issues (member)', '/api/issues?', mia], ['issues of WEB by priority', '/api/issues?project=WEB&sort=priority&dir=desc&', ada],
    ['activity', '/api/activity?', ada], ['sprints', '/api/sprints?', ada], ['trash', '/api/trash?', ada], ['audit log', '/api/audit?', ada], ['users', '/api/admin/users?', ada]];
  for (const [label, base, who] of lists) {
    const first = await measure(`${label}, page 1`, 100, who, `${base}pageSize=50`);
    const last = Math.ceil((first?.total ?? 0) / 50);
    if (last > 1) await measure(`${label}, last page (${last})`, 250, who, `${base}pageSize=50&page=${last}`);
  }
  for (const [label, address] of [['all issues, q=checkout', '/api/issues?q=checkout'], ['trash, q=checkout', '/api/trash?q=checkout'], ['users, q=dahl', '/api/admin/users?q=dahl']]) await measure(label, 250, ada, address);
  await measure('all issues (customer)', 100, gus, '/api/issues');
  for (const tile of ['mine', 'due', 'blocked', 'untriaged', 'burndown', 'created-closed', 'by-status', 'my-projects']) await measure(`Home, ${tile}`, 300, mia, `/api/dashboard/${tile}`);
  for (const [label, budget, address] of [
    ['issue detail', 60, '/api/issue-keys/WEB-7'], ['board of WEB', 150, '/api/board?project=WEB'], ['board, all work', 150, '/api/board?project=WEB&scope=all'], ['backlog of WEB', 200, '/api/projects/WEB/backlog'],
    ['search, issues', 150, '/api/search?q=checkout'], ['search, comments', 150, '/api/search?kind=comments&q=customer'], ['issue summary', 250, '/api/issues/summary?category=open'],
    ['project overview', 300, '/api/projects/WEB/overview'], ['roadmap', 300, '/api/projects/WEB/roadmap'], ['velocity', 300, '/api/reports/velocity?project=WEB'], ['flow', 300, '/api/reports/flow?project=WEB'],
    ['cycle time', 300, '/api/reports/cycle-time?project=WEB'], ['aging work', 300, '/api/reports/aging?project=WEB'], ['calendar, a month', 300, '/api/calendar?from=2026-12-01&to=2026-12-31'],
    ['triage queue', 300, '/api/triage'], ['changes poll', 100, '/api/changes'], ['notifications', 100, '/api/notifications'],
  ]) await measure(label, budget, ada, address);

  // Heavy writes: a bulk change over 5 000 issues, and a workflow whose removed status holds thousands.
  const ids = [];
  for (let at = 1; ids.length < 5000 && at <= 60; at += 1) {
    const got = (await api(server.url, ada, 'GET', `/api/issues?category=open&sort=key&pageSize=200&page=${at}`)).body.items;
    ids.push(...got.map(i => i.id));
    if (got.length < 200) break;
  }
  const change = { target: { ids: ids.slice(0, 5000) }, set: { priority: 'low' } };
  await write(`bulk, dry run over ${change.target.ids.length} issues`, 1000, ada, 'POST', '/api/issues/bulk/preview', change);
  await write(`bulk, priority of ${change.target.ids.length} issues`, 2000, ada, 'POST', '/api/issues/bulk', change);
  const project = (await api(server.url, ada, 'GET', '/api/projects/WEB')).body;
  const flow = (await api(server.url, ada, 'GET', `/api/projects/${project.id}/workflow`)).body;
  const counts = [];
  for (const s of flow.statuses.filter(x => !x.initial && x.category !== 'done')) counts.push([s.key, (await api(server.url, ada, 'GET', `/api/issues?project=WEB&status=${s.key}&pageSize=1`)).body.total]);
  counts.sort((x, y) => y[1] - x[1]);
  const [gone, held] = counts[0];
  const to = flow.statuses.find(s => s.category !== 'done' && s.key !== gone).key;
  await write(`workflow save, ${held} issues remapped`, 2000, ada, 'PUT', `/api/projects/${project.id}/workflow`, {
    version: project.version, mode: 'free', remap: { [gone]: to },
    statuses: flow.statuses.filter(s => s.key !== gone).map(s => ({ key: s.key, name: s.name, category: s.category, initial: s.initial, wipLimit: null })), transitions: [] });

  if (!process.argv.includes('--server')) {
    page = await browser({ waitMs: 20000 });
    const until = async (expression, label) => { await page.wait(expression, label); return page.evaluate('performance.now()'); };
    await goto(page, server.url + '/');
    await page.wait('!!document.querySelector("#login-email")', 'the sign-in form');
    await page.text('#login-email', people.ada.email);
    await page.click('input[type=password]');
    await page.send('Input.insertText', { text: people.ada.password });
    let began = await page.evaluate('performance.now()');
    await page.key('Enter');
    rows.push({ label: 'browser: Enter in the sign-in form to Home drawn', budget: 1500, ms: await until('!!document.querySelector("nav a[href=\\"/issues\\"]") && !!document.querySelector("main h1")', 'Home') - began });
    for (const address of ['/issues', '/activity', '/projects', '/admin/audit']) {
      await page.wait(`!!document.querySelector('nav a[href="${address}"]')`, address);
      await page.evaluate(`document.querySelector('nav a[href="${address}"]').scrollIntoView({ block: 'center' })`);
      began = await page.evaluate('performance.now()');
      await page.click(`nav a[href="${address}"]`);
      const drawn = address === '/projects' ? 'main a[href="/projects/WEB"]' : address === '/activity' ? 'main a[href^="/issues/"]' : '';
      rows.push({ label: `browser: ${address} from the navigation, rows drawn`, budget: 500, ms: await until(`location.pathname === ${JSON.stringify(address)} && ${drawn ? `!!document.querySelector(${JSON.stringify(drawn)})` : '/1–\\d+ of [\\d,]+/.test(document.querySelector("main").innerText)'}`, address) - began });
    }
  }
} finally {
  await page?.close();
  await server?.close();
  try { fs.rmSync(temporary, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 }); } catch { /* the folder is in the temporary directory */ }
}

let over = 0;
console.log(`Tracker perf, ${small ? 'small' : 'full'} seed, median of ${REPEATS} (max in brackets), ${new Date().toISOString().slice(0, 10)}`);
for (const row of rows) {
  const bad = !(row.ms <= row.budget);
  if (bad) over += 1;
  const max = row.max === undefined ? '' : ` (${row.max.toFixed(0)})`;
  console.log(`${bad ? 'OVER ' : 'ok   '} ${Number.isNaN(row.ms) ? 'n/a'.padStart(6) : row.ms.toFixed(0).padStart(6)} ${row.unit ?? 'ms'}${max.padEnd(8)} budget ${String(row.budget).padStart(5)}  ${row.label}${row.note ? `  [${row.note}]` : ''}`);
}
console.log(over === 0 ? 'All within budget.' : `${over} over budget.`);
process.exitCode = over > 0 && !noFail && !small ? 1 : 0;
