// Speed of Harbor against the budgets of COMMON 2.6 and of plans/apps/harbor.md section 6, over HTTP
// and in a headless browser, on a server started here with a database of its own. Run it at the full
// seed on an idle machine; it is not part of any test run.
//
//   node scripts/perf.mjs            full seed
//   node scripts/perf.mjs --small    small seed (says that the script works, not that Harbor is fast)
//   node scripts/perf.mjs --no-fail  print the table and exit 0 whatever it says
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, apiLogin, command, fillSignIn } from './lib-harbor.mjs';

const small = process.argv.includes('--small');
const noFail = process.argv.includes('--no-fail');
const REPEATS = 7;
const person = (id, role, site = 'harborsupply') => ({ email: `${id}@${site}.example`, password: `harbor-${role}-1` });
const people = {
  ...users,
  lin: person('lin', 'procurement'), sam: person('sam', 'warehouse'), jamie: person('jamie', 'quality'),
  priya: person('priya', 'finance'), taylor: person('taylor', 'manager'),
};

const rows = [];
const add = (label, budget, ms, more = {}) => rows.push({ label, budget, ms, ...more });
const median = list => [...list].sort((a, b) => a - b)[Math.floor(list.length / 2)];

let url;
const sessions = {};
async function as(id) { return sessions[id] ??= await apiLogin(url, people[id]); }

async function get(id, address) {
  const session = await as(id);
  const began = performance.now();
  const response = await fetch(`${url}/api/v1/scope/${session.org}/${session.actor}/${address}`, { headers: { cookie: session.cookie } });
  const text = await response.text();
  return { ms: performance.now() - began, status: response.status, text };
}

async function measure(label, budget, id, address) {
  const times = [];
  for (let i = 0; i < REPEATS; i += 1) {
    const answer = await get(id, address);
    if (answer.status !== 200) { add(label, budget, NaN, { note: `HTTP ${answer.status} ${answer.text.slice(0, 120)}` }); return null; }
    times.push(answer.ms);
    if (i === REPEATS - 1) { add(label, budget, median(times), { max: Math.max(...times) }); return JSON.parse(answer.text); }
  }
  return null;
}

// The lists: who asks, and a text to search for.
const lists = [
  ['requests', 'morgan', 'beacon'], ['quotations', 'noor', 'beacon'], ['orders', 'morgan', 'beacon'], ['customers', 'morgan', 'beacon'],
  ['products', 'morgan', 'dock'], ['suppliers', 'lin', 'nord'], ['purchases', 'lin', 'dock'], ['rfqs', 'lin', 'dock'], ['receipts', 'taylor', 'dock'],
  ['stock-levels', 'taylor', 'dock'], ['batches', 'taylor', 'dock'], ['transfers', 'taylor', 'dock'], ['counts', 'taylor', 'bergen'],
  ['work-items', 'alex', 'beacon'], ['shipments', 'taylor', 'beacon'], ['returns', 'jamie', 'beacon'], ['incidents', 'jamie', 'beacon'],
  ['invoices', 'priya', 'beacon'], ['payments', 'priya', 'beacon'], ['memberships', 'drew', 'a'], ['audit', 'ellis', 'beacon'],
];

// The tiles, charts and reports each role's page asks for, as src/Page/Home.elm and Reports.elm do.
const day = days => new Date(Date.now() + days * 86400000).toISOString().slice(0, 10);

async function measureHttp() {
  for (const [name, id, q] of lists) {
    const first = await measure(`${name}, page 1`, 100, id, name);
    if (!first) continue;
    const last = Math.max(1, Math.ceil(first.total / 50));
    rows.at(-1).label += ` (${first.total} rows)`;
    await measure(`${name}, last page (${last})`, 250, id, `${name}?page=${last}`);
    await measure(`${name}, q=${q}`, 250, id, `${name}?q=${q}`);
  }
  await measure('ledger, a block of 200 rows', 100, 'taylor', 'movements?offset=0&limit=200');
  await measure('ledger, q=dock', 250, 'taylor', 'movements?q=dock');
  await measure('replenishment', 300, 'lin', 'replenishment');
  await measure('receiving', 300, 'taylor', 'receiving');
  await measure('delivery board', 300, 'taylor', 'shipments/board');
  await measure('schedule, two weeks', 300, 'alex', `schedule?from=${day(0)}&to=${day(13)}`);
  await measure('my work', 300, 'alex', 'work');
  await measure('search "beacon"', 300, 'morgan', 'search?q=beacon');
  await measure('changes since now', 10, 'morgan', 'changes?since=999999999');
  for (const id of ['morgan', 'noor', 'lin', 'taylor', 'priya', 'jamie', 'alex']) {
    const home = JSON.parse((await get(id, 'dashboard')).text);
    await measure(`dashboard of ${id}`, 300, id, 'dashboard');
    for (const tile of home.tiles ?? []) await measure(`dashboard of ${id}, tile ${tile.id ?? tile}`, 300, id, `dashboard/${tile.id ?? tile}`);
    for (const chart of home.charts ?? []) await measure(`dashboard of ${id}, chart ${chart.id ?? chart}`, 300, id, `dashboard-charts/${chart.id ?? chart}`);
  }
  for (const report of ['sales', 'delivery', 'receivables']) {
    await measure(`report ${report}, one year`, 300, 'taylor', `reports/${report}?from=${day(-365)}&to=${day(0)}`);
  }
}

// A quotation of 250 lines made through the API, for the workspace with many lines.
async function bigQuotation() {
  const morgan = await as('morgan');
  const made = await command(url, morgan, 'quotations', '', 'create', { customer: 'harbor-customer-beacon', title: 'Two hundred and fifty lines' });
  if (made.status >= 300) throw Error(`the quotation: ${made.status} ${JSON.stringify(made.body)}`);
  const products = [];
  for (let page = 1; products.length < 250; page += 1) {
    const answer = JSON.parse((await get('morgan', `products?status=active&page=${page}`)).text);
    if (!answer.items.length) break;
    products.push(...answer.items.map(p => p.id));
  }
  const lines = products.slice(0, 250).map((product, i) => ({ product, site: `site-${String(i % 12 + 1).padStart(2, '0')}`, quantity: 1 }));
  const began = performance.now();
  const set = await command(url, morgan, 'quotations', made.body.record, 'set-lines', { lines: JSON.stringify(lines) });
  if (set.status >= 300) throw Error(`the lines: ${set.status} ${JSON.stringify(set.body)}`);
  add(`set-lines with ${lines.length} lines (with the read of the record)`, 400, performance.now() - began);
  return { id: made.body.record, count: lines.length };
}

// The browser: from pressing the control to the rows on the screen, measured in the page.
async function measureBrowser() {
  const big = await bigQuotation();
  const page = await browser({ waitMs: 30000 });
  try {
    const timed = async (label, budget, act, done) => {
      const began = performance.now();
      await act();
      await page.wait(done, label);
      add(label, budget, performance.now() - began);
    };
    const loaded = `!document.querySelector('main [aria-busy="true"]')`;
    await page.navigate(url);
    await page.wait('document.querySelector("#sign-in")?.getAttribute("aria-busy") === null');
    await timed('Sign in pressed to dashboard drawn', 1500, () => fillSignIn(page, people.morgan.email, people.morgan.password),
      `!document.querySelector('#sign-in') && document.querySelector('main h1') && ${loaded}`);
    const rowsDrawn = `document.querySelectorAll('main tbody tr').length > 5 && ${loaded}`;
    for (const [name, address] of [['orders', '/orders'], ['customers', '/customers'], ['products', '/products'], ['quotations', '/quotations']]) {
      await timed(`route change to ${name} with rows drawn`, 500, () => page.click(`nav a[href$="${address}"]`), `location.hash.split('?')[0].endsWith('${address}') && ${rowsDrawn}`);
    }
    await page.evaluate(`location.hash = '#/harbor/quotations/${big.id}'`);
    await page.wait(`document.querySelector('main').innerText.includes('Location 05') && ${loaded}`);
    await page.click('nav a[href$="/orders"]');
    await page.wait(`location.hash.split('?')[0].endsWith('/orders') && ${rowsDrawn}`);
    await timed(`quotation workspace with ${big.count} lines drawn`, 800, () => page.evaluate('history.back()'),
      `location.hash.includes('/quotations/') && document.querySelector('main').innerText.includes('Location 05') && ${loaded}`);
  } finally { await page.close(); }
}

const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-harbor-perf-'));
let server;
try {
  const options = { db: path.join(temporary, 'harbor.sqlite'), args: ['--seed-size', small ? 'small' : 'full'] };
  let began = performance.now();
  await (await startHarbor(options)).close();
  const seeded = performance.now() - began;
  began = performance.now();
  server = await startHarbor(options);
  add(`server start on an existing database (the first start with build and seed: ${(seeded / 1000).toFixed(1)} s)`, 2000, performance.now() - began);
  url = server.url;
  await measureHttp();
  await measureBrowser();
} finally {
  await server?.close();
  try { fs.rmSync(temporary, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 }); } catch { /* the folder is temporary */ }
}

let over = 0;
console.log(`Harbor, ${small ? 'small' : 'full'} seed, median of ${REPEATS} (longest in brackets), browser cases once, ${new Date().toISOString().slice(0, 10)}`);
for (const row of rows) {
  const bad = !(row.ms <= row.budget);
  if (bad) over += 1;
  const max = row.max === undefined ? '' : ` (${row.max.toFixed(0)})`;
  console.log(`${bad ? 'OVER ' : 'ok   '} ${Number.isNaN(row.ms) ? 'n/a'.padStart(6) : row.ms.toFixed(0).padStart(6)} ms${max.padEnd(8)} budget ${String(row.budget).padStart(5)}  ${row.label}${row.note ? `  [${row.note}]` : ''}`);
}
console.log(over === 0 ? 'All within budget.' : `${over} over budget.`);
process.exitCode = over > 0 && !noFail && !small ? 1 : 0;
