// Speed of Northstar against the budgets of the plan's section 6, measured over HTTP on a server
// started here with a database of its own. Not part of any test run; use an idle machine.
//
//   node scripts/perf.mjs            full seed
//   node scripts/perf.mjs --small    small seed (tries the script; the numbers mean nothing)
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

const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-calendar-perf-'));
const binary = path.join(temporary, process.platform === 'win32' ? 'calendar.exe' : 'calendar');
const database = path.join(temporary, 'calendar.sqlite');

const build = runGo(['build', '-o', binary, './server'], { cwd: dir, encoding: 'utf8' });
if (build.status !== 0) throw Error(build.stderr || build.stdout || 'Calendar build failed.');

// Starts the server on the database and answers { url, ms (until the ready line), close() }.
async function start(extra = []) {
  const began = performance.now();
  const child = spawn(binary, ['--demo', '--port', '0', '--seed-size', small ? 'small' : 'full', '--db', database, '--assets', dir, ...extra],
    { cwd: dir, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stderr.on('data', (chunk) => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`startup timed out: ${output}`)); }, 300000);
    child.on('exit', (code) => { clearTimeout(deadline); reject(Error(`exited ${code}: ${output}`)); });
    child.stdout.on('data', (chunk) => {
      output += chunk;
      const match = /Northstar ready at (http:\/\/\S+)/.exec(output);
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
async function request(url, cookie, pathAndQuery, write) {
  const began = performance.now();
  const headers = { Cookie: cookie, Accept: 'application/json' };
  if (write) { headers['Content-Type'] = 'application/json'; headers['Idempotency-Key'] = `perf-${++counter}`; }
  const response = await fetch(url + pathAndQuery, { method: write ? 'POST' : 'GET', headers, body: write ? JSON.stringify(write.body) : undefined });
  const text = await response.text();
  return { ms: performance.now() - began, status: response.status, body: text };
}

async function signIn(url, email) {
  const began = performance.now();
  const response = await fetch(url + '/auth/demo', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email }) });
  await response.text();
  if (response.status !== 200) throw Error(`sign-in of ${email}: ${response.status}`);
  return { cookie: response.headers.getSetCookie().map((c) => c.split(';')[0]).join('; '), ms: performance.now() - began };
}

const median = (list) => [...list].sort((a, b) => a - b)[Math.floor(list.length / 2)];
const rows = [];

async function measure(label, budget, url, cookie, pathAndQuery, write) {
  const expect = write?.status ?? 200;
  const times = [];
  for (let i = 0; i < REPEATS; i += 1) {
    const result = await request(url, cookie, pathAndQuery, write);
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
  const login = await signIn(url, 'ada@example.com');
  const ada = login.cookie;
  rows.push({ label: 'sign-in request', budget: 1000, ms: login.ms });

  // Lists: page 1 in the default sort, the last page, and with q.
  const lists = [
    ['events', '/api/events', 'plan'],
    ['people', '/api/people', 'an'],
    ['rooms', '/api/rooms', 'oslo'],
    ['invitations', '/api/invitations', 'plan'],
    ['room requests', '/api/room-requests', 'plan'],
    ['notifications', '/api/notifications', 'plan'],
    ['audit log', '/api/audit', 'ada'],
  ];
  for (const [label, base, q] of lists) {
    const first = await request(url, ada, base);
    if (first.status !== 200) { rows.push({ label, budget: 100, ms: NaN, note: `HTTP ${first.status}` }); continue; }
    const total = JSON.parse(first.body).total ?? 0;
    const lastPage = Math.max(1, Math.ceil(total / 25));
    await measure(`${label}, page 1 (${total} rows)`, 100, url, ada, base);
    await measure(`${label}, last page`, 250, url, ada, `${base}?page=${lastPage}`);
    await measure(`${label}, with q=${q}`, 250, url, ada, `${base}?q=${q}`);
  }

  // The calendar: a week and a month of 40 calendars that Ada can read.
  const calendars = JSON.parse((await request(url, ada, '/calendar/v3/users/me/calendarList')).body).items.map((c) => c.id);
  const colleagues = Array.from({ length: 40 }, (_, i) => `employee${String(i + 7).padStart(4, '0')}@example.test`);
  const forty = [...new Set([...calendars, ...colleagues])].slice(0, 40);
  const day = (n) => new Date(Date.now() + n * 86400000).toISOString().slice(0, 10);
  const range = (from, to) => `from=${day(from)}&to=${day(to)}&zone=Europe/Oslo&calendars=${encodeURIComponent(forty.join(','))}`;
  await measure(`calendar, a week of ${forty.length} calendars (${calendars.length} of them listed)`, 100, url, ada, `/api/occurrences?${range(0, 6)}`);
  await measure('calendar, a month of them', 200, url, ada, `/api/occurrences?${range(0, 41)}`);
  const eight = ['ada', 'bob', 'cleo', 'dana', 'evan', 'frida'].map((name) => `${name}@example.com`).concat(colleagues.slice(0, 2)).join(',');
  await measure('team day', 150, url, ada, `/api/team-day?zone=Europe/Oslo&date=${day(0)}`);
  await measure('free/busy, 8 people for 14 days', 150, url, ada, `/api/freebusy?zone=Europe/Oslo&from=${day(0)}T00:00&to=${day(14)}T00:00&people=${eight}`);
  await measure('suggested times for 8 people', 300, url, ada, `/api/suggestions?zone=Europe/Oslo&minutes=60&from=${day(0)}T00:00&to=${day(7)}T00:00&people=${eight}`);
  await measure('rooms board, one day', 100, url, ada, `/api/rooms/board?date=${day(1)}&zone=Europe/Oslo`);
  await measure('Google-shaped range, one week', 150, url, ada, `/calendar/v3/calendars/primary/events?singleEvents=true&timeMin=${day(0)}T00:00:00Z&timeMax=${day(7)}T00:00:00Z`);
  await measure('search "plan"', 250, url, ada, '/api/search?q=plan');
  await measure('meeting report, 366 days', 500, url, ada, `/api/reports/meetings?from=${day(-366)}&to=${day(-1)}`);
  await measure('room report, 12 weeks', 300, url, ada, `/api/reports/rooms?from=${day(-84)}&to=${day(-1)}`);
  await measure('workplace', 300, url, ada, '/api/workplace');
  await measure('changes poll', 100, url, ada, '/api/changes?since=0');
  const event = (extra) => ({ status: 200, body: { summary: 'Perf', start: { dateTime: `${day(3)}T09:00:00Z`, timeZone: 'Europe/Oslo' }, end: { dateTime: `${day(3)}T09:15:00Z`, timeZone: 'Europe/Oslo' }, ...extra } });
  await measure('Google-shaped write', 150, url, ada, '/calendar/v3/calendars/primary/events', event({}));
  await measure('write of a weekday series', 150, url, ada, '/calendar/v3/calendars/primary/events', event({ recurrence: ['RRULE:FREQ=WEEKLY;BYDAY=MO,TU,WE,TH,FR'] }));
} finally {
  await server?.close();
  try { fs.rmSync(temporary, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 }); } catch { /* the folder is in the temporary directory */ }
}

let over = 0;
console.log(`Northstar perf, ${small ? 'small' : 'full'} seed, median of ${REPEATS} (max in brackets), ${new Date().toISOString().slice(0, 10)}`);
for (const row of rows) {
  const bad = !(row.ms <= row.budget);
  if (bad) over += 1;
  const max = row.max === undefined ? '' : ` (${row.max.toFixed(0)})`;
  console.log(`${bad ? 'OVER ' : 'ok   '} ${Number.isNaN(row.ms) ? 'n/a'.padStart(6) : row.ms.toFixed(0).padStart(6)} ms${max.padEnd(8)} budget ${String(row.budget).padStart(5)}  ${row.label}${row.note ? `  [${row.note}]` : ''}`);
}
console.log(over === 0 ? 'All within budget.' : `${over} over budget.`);
process.exitCode = over > 0 && !noFail && !small ? 1 : 0;
