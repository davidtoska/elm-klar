// Speed of Helpdesk against the budgets of COMMON 2.6, measured over HTTP on a server started here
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
import { gzipSync } from 'node:zlib';
import { fileURLToPath } from 'node:url';
import { runGo } from '../../../scripts/lib/go.mjs';
import { browser } from '../../../scripts/lib/browser.mjs';

const dir = fileURLToPath(new URL('..', import.meta.url));
const small = process.argv.includes('--small');
const noFail = process.argv.includes('--no-fail');
const REPEATS = 7;

const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-helpdesk-perf-'));
const binary = path.join(temporary, process.platform === 'win32' ? 'helpdesk.exe' : 'helpdesk');
const database = path.join(temporary, 'helpdesk.sqlite');

const build = runGo(['build', '-o', binary, './server'], { cwd: dir, encoding: 'utf8' });
if (build.status !== 0) throw Error(build.stderr || build.stdout || 'Helpdesk build failed.');

// Starts the server on the database and answers { url, ms (until the ready line), close() }.
async function start(extra = []) {
  const began = performance.now();
  const child = spawn(binary, ['--demo', '--port', '0', '--seed-size', small ? 'small' : 'full', '--clock', '2026-12-09T10:30:00+01:00', '--db', database, ...extra],
    { cwd: dir, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stderr.on('data', (chunk) => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`startup timed out: ${output}`)); }, 300000);
    child.on('exit', (code) => { clearTimeout(deadline); reject(Error(`exited ${code}: ${output}`)); });
    child.stdout.on('data', (chunk) => {
      output += chunk;
      const match = /Helpdesk ready at (http:\/\/\S+)/.exec(output);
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
async function request(url, cookie, pathAndQuery, method = 'GET', body = {}) {
  const began = performance.now();
  const headers = { Cookie: cookie, Accept: 'application/json' };
  if (method !== 'GET') { headers['Content-Type'] = 'application/json'; headers['Idempotency-Key'] = `perf-${++counter}`; }
  const response = await fetch(url + pathAndQuery, { method, headers, body: method === 'GET' ? undefined : JSON.stringify(body) });
  const text = await response.text();
  return { ms: performance.now() - began, status: response.status, body: text };
}

async function signIn(url, key) {
  const began = performance.now();
  const response = await fetch(url + '/api/session', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': `perf-${++counter}` }, body: JSON.stringify({ email: `${key}@helpdesk.test`, password: `helpdesk-${key}-1` }) });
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
let page;
try {
  server = await start();
  const seeded = server.ms;
  await server.close();
  server = await start();
  const size = ['', '-wal'].reduce((sum, end) => sum + (fs.existsSync(database + end) ? fs.statSync(database + end).size : 0), 0) / 1e6;
  rows.push({ label: `server start on an existing database (first start with seeding: ${(seeded / 1000).toFixed(1)} s, ${size.toFixed(1)} MB)`, budget: 2000, ms: server.ms });
  const { url } = server;
  const lead = (await signIn(url, 'lead')).cookie;
  const admin = (await signIn(url, 'admin')).cookie;

  // Lists: page 1 in the default order, the last page, and with q.
  for (const [label, cookie, base, q] of [
    ['tickets', lead, '/api/tickets?', 'invoice'],
    ['inbox, unassigned', lead, '/api/inbox?view=unassigned&', ''],
    ['customers', lead, '/api/customers?', 'berg'],
    ['organisations', lead, '/api/organisations?', 'nordic'],
    ['audit log', lead, '/api/audit?', 'ticket'],
    ['automation runs', lead, '/api/automation-runs?', 'refund'],
    ['articles', lead, '/api/kb/articles?', 'invoice'],
    ['users', admin, '/api/users?page=1&', 'a'],
  ]) {
    const first = JSON.parse((await request(url, cookie, base)).body);
    const last = Math.max(1, Math.ceil(first.total / first.pageSize));
    await measure(`${label}, page 1 (${first.total} rows)`, 100, url, cookie, base);
    if (!base.includes('page=')) await measure(`${label}, last page (${last})`, 250, url, cookie, `${base}page=${last}`);
    if (q) await measure(`${label}, with q=${q}`, 250, url, cookie, `${base}q=${q}`);
  }
  for (const tile of ['counts', 'compliance', 'csat', 'flow', 'byQueue', 'slaStates', 'backlogAge', 'dueNext', 'badRatings', 'agentLoad', 'mrrAtRisk']) {
    await measure(`dashboard ${tile}, all tickets`, 200, url, lead, `/api/dashboard/${tile}?scope=all`);
    await measure(`dashboard ${tile}, my queues`, 200, url, lead, `/api/dashboard/${tile}?scope=queues`);
  }
  for (const report of ['sla', 'volume', 'csat', 'agents']) {
    await measure(`report ${report}, 731 days`, 300, url, lead, `/api/reports/${report}?from=2024-12-09&to=2026-12-09`);
  }
  await measure('search "refund"', 250, url, lead, '/api/search?q=refund');
  await measure('changes poll', 100, url, lead, '/api/changes?since=0');
  const long = JSON.parse((await request(url, lead, '/api/tickets?q=recurring+sync+failure')).body).items[0];
  await measure('the ticket with 210 messages', 80, url, lead, `/api/tickets/${long.id}`);

  // A public reply runs the rules of the event message.agent: three of them here.
  const target = JSON.parse((await request(url, lead, '/api/tickets?status=open&queue=1')).body).items;
  for (let i = 0; i < 3; i += 1) {
    const made = await request(url, lead, '/api/automations', 'POST', { name: `Perf ${i}`, kind: 'trigger', event: 'message.agent', combinator: 'all', active: true, conditions: [{ field: 'priority', op: 'isNot', values: [i ? 'low' : 'urgent'] }], actions: [{ kind: 'addTag', value: String(i + 1) }] });
    if (made.status !== 201 && made.status !== 200) throw Error(`rule ${i}: ${made.status} ${made.body}`);
  }
  const replies = [];
  for (const ticket of target.slice(0, REPEATS)) {
    const sent = await request(url, lead, `/api/tickets/${ticket.id}/messages`, 'POST', { body: 'Thanks, we are on it.', internal: false, force: true });
    if (sent.status !== 201 && sent.status !== 200) throw Error(`reply: ${sent.status} ${sent.body}`);
    replies.push(sent.ms);
  }
  rows.push({ label: 'a reply with three automations', budget: 150, ms: median(replies), max: Math.max(...replies) });

  // In the browser: sign-in to a drawn dashboard, a route change, one request per typed word.
  page = await browser({ waitMs: 30000 });
  const inPage = expression => page.evaluate(expression);
  await page.send('Page.navigate', { url });
  await page.wait('!!document.querySelector("#sign-in-submit")', 'the sign-in page');
  await page.text('#sign-in-email', 'lead@helpdesk.test');
  await page.text('#sign-in-password', 'helpdesk-lead-1');
  // `--requests` prints what the page asked for: start, duration and address.
  const requests = async () => { if (process.argv.includes('--requests')) console.log((await inPage('performance.getEntriesByType("resource").map(r => [Math.round(r.startTime), Math.round(r.duration), r.name.replace(location.origin, "")].join(" "))')).join('\n')); };
  // The page's own clock: a frame after the last change, not the round trips of this script.
  const until = (action, done) => inPage(`new Promise(resolve => { const began = performance.now(); (${action}); const look = () => (${done}) ? requestAnimationFrame(() => resolve(performance.now() - began)) : requestAnimationFrame(look); look(); })`);
  rows.push({ label: 'Sign in to the dashboard drawn', budget: 1500, ms: await until('document.querySelector("#sign-in-submit").click()', 'document.querySelector("h1")?.textContent.includes("Dashboard") && !document.querySelector("[aria-busy=true]")') });
  await requests();
  for (const [path, title] of [['/tickets', 'Tickets'], ['/customers', 'Customers'], ['/organisations', 'Organisations']]) {
    rows.push({ label: `route change to ${path} with its rows`, budget: 500, ms: await until(`document.querySelector('nav a[href="${path}"]').click()`, `document.querySelector("h1")?.textContent.includes("${title}") && document.querySelectorAll("tbody tr td a").length > 1`) });
  }
  await inPage('performance.clearResourceTimings()');
  for (const key of 'nordic') {
    await inPage(`(() => { const field = document.querySelector('#organisations-search'); field.focus(); Object.getOwnPropertyDescriptor(HTMLInputElement.prototype, 'value').set.call(field, field.value + '${key}'); field.dispatchEvent(new Event('input', { bubbles: true })); })()`);
    await new Promise(resolve => setTimeout(resolve, 60));
  }
  await new Promise(resolve => setTimeout(resolve, 1500));
  const asked = await inPage('performance.getEntriesByType("resource").filter(r => /api\\/organisations\\?/.test(r.name)).length');
  await requests();
  if (asked !== 1) rows.push({ label: 'typing six letters in a list search', budget: 1, ms: NaN, note: `${asked} requests, want 1` });
  else console.log('typing six letters in a list search: 1 request');
} finally {
  await page?.close();
  await server?.close();
  try { fs.rmSync(temporary, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 }); } catch { /* the folder is in the temporary directory */ }
}

const script = fs.statSync(path.join(dir, 'public', 'main.js')).size;
console.log(`main.js (--optimize, not minified): ${(script / 1e6).toFixed(2)} MB, gzip ${(gzipSync(fs.readFileSync(path.join(dir, 'public', 'main.js'))).length / 1e6).toFixed(2)} MB (budget of COMMON section 2: 3.5 MB)`);
let over = 0;
console.log(`Helpdesk perf, ${small ? 'small' : 'full'} seed, median of ${REPEATS} (max in brackets), ${new Date().toISOString().slice(0, 10)}`);
for (const row of rows) {
  const bad = !(row.ms <= row.budget);
  if (bad) over += 1;
  const max = row.max === undefined ? '' : ` (${row.max.toFixed(0)})`;
  console.log(`${bad ? 'OVER ' : 'ok   '} ${Number.isNaN(row.ms) ? 'n/a'.padStart(6) : row.ms.toFixed(0).padStart(6)} ms${max.padEnd(8)} budget ${String(row.budget).padStart(5)}  ${row.label}${row.note ? `  [${row.note}]` : ''}`);
}
console.log(over === 0 ? 'All within budget.' : `${over} over budget.`);
process.exitCode = over > 0 && !noFail && !small ? 1 : 0;
