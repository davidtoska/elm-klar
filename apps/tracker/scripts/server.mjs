// Helpers of COMMON 4.1 for Tracker's browser files. apps/testkit/app.mjs did not exist when
// this was written, so they live here (startApp, api, signIn, see, gone, checkPage, problems);
// the orchestrator moves them to the kit later. Build once per test process, start per file.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';
const goBundled = fileURLToPath(new URL(`../../kitchen-sink/.tools/go/bin/${process.platform === 'win32' ? 'go.exe' : 'go'}`, import.meta.url));

export const appDir = fileURLToPath(new URL('..', import.meta.url));

let built;
let builtDir;
// Compiling modernc.org/sqlite takes minutes on a cold Go cache under load. The build runs
// asynchronously (spawnSync would freeze the event loop and every test timeout with it)
// and fails after 8 minutes instead of hanging the file.
function build() {
  if (built) return built;
  built = (async () => {
    const dir = builtDir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-tracker-'));
    const binary = path.join(dir, process.platform === 'win32' ? 'tracker.exe' : 'tracker');
    const executable = process.env.KLAR_GO || (fs.existsSync(goBundled) ? goBundled : 'go');
    const child = spawn(executable, ['build', '-o', binary, './server'], { cwd: appDir, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
    let output = '';
    child.stdout.on('data', c => { output += c; });
    child.stderr.on('data', c => { output += c; });
    const timer = setTimeout(() => child.kill(), 480000);
    const [code] = await once(child, 'exit');
    clearTimeout(timer);
    if (code !== 0) throw Error(output || 'Tracker build failed or timed out.');
    return { dir, binary };
  })();
  return built;
}

function removeTemporary(dir) {
  const resolved = path.resolve(dir);
  if (path.dirname(resolved) !== path.resolve(os.tmpdir()) || !path.basename(resolved).startsWith('klar-tracker-')) return;
  try { fs.rmSync(resolved, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 }); } catch { /* never fail a test on cleanup */ }
}

// Starts the server on port 0 with the small seed and a database in the temporary directory.
// The clock starts at a fixed Wednesday (COMMON 4.1) unless a case asks for another moment.
export const defaultClock = '2026-12-16T10:00:00+01:00';

export async function startApp({ args = [], clock = defaultClock } = {}) {
  const { binary } = await build();
  const work = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-tracker-'));
  const child = spawn(binary, ['--demo', '--port', '0', '--seed-size', 'small', '--clock', clock, '--db', path.join(work, 'tracker.sqlite'), '--public', path.join(appDir, 'public'), ...args],
    { cwd: appDir, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stderr.on('data', chunk => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`Tracker startup timed out: ${output}`)); }, 90000);
    child.on('error', error => { clearTimeout(deadline); reject(error); });
    child.on('exit', code => { clearTimeout(deadline); reject(Error(`Tracker exited ${code}: ${output}`)); });
    child.stdout.on('data', chunk => {
      output += chunk;
      const match = /Tracker ready at (http:\/\/\S+)/.exec(output);
      if (match) { clearTimeout(deadline); resolve(match[1]); }
    });
  });
  return {
    url,
    async close() {
      if (child.exitCode === null) { const exited = once(child, 'exit'); child.kill(); await exited; }
      removeTemporary(work);
    },
  };
}

// Removes the compiled binary at the end of the process.
process.on('exit', () => { if (builtDir) removeTemporary(builtDir); });

export const people = {
  ada: { email: 'ada@northwind.test', password: 'tracker-admin-1', name: 'Ada Nilsen' },
  ivar: { email: 'ivar@northwind.test', password: 'tracker-lead-1', name: 'Ivar Berg' },
  mia: { email: 'mia@northwind.test', password: 'tracker-member-1', name: 'Mia Dahl' },
  vera: { email: 'vera@northwind.test', password: 'tracker-viewer-1', name: 'Vera Moen' },
  gus: { email: 'gus@fjordbank.test', password: 'tracker-guest-1', name: 'Gus Fjeld' },
};

// fetch from Node: signs in when no cookie is given and returns { status, body, cookie }.
export async function api(url, cookie, method, route, body) {
  const headers = { Origin: url };
  if (cookie) headers.Cookie = cookie;
  if (body !== undefined) headers['Content-Type'] = 'application/json';
  if (method !== 'GET') headers['Idempotency-Key'] = `test-${Date.now()}-${Math.random().toString(36).slice(2)}`;
  const response = await fetch(url + route, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) });
  const text = await response.text();
  let parsed = null;
  try { parsed = text ? JSON.parse(text) : null; } catch { parsed = text; }
  const set = response.headers.get('set-cookie');
  return { status: response.status, body: parsed, cookie: set ? set.split(';')[0] : cookie };
}

export async function apiSignIn(url, person) {
  const reply = await api(url, '', 'POST', '/api/session', { email: person.email, password: person.password });
  if (reply.status !== 200) throw Error(`API sign-in of ${person.email} gave ${reply.status}`);
  return reply.cookie;
}

export const see = (page, text) => page.wait(`document.body.innerText.includes(${JSON.stringify(text)})`, `the text "${text}"`);
export const gone = (page, text) => page.wait(`!document.body.innerText.includes(${JSON.stringify(text)})`, `"${text}" to go`);

// A full page load. page.navigate waits for an exact address, which an app that rewrites
// the address on start would never show.
export async function goto(page, url) {
  // The helper's CDP calls give up after a fixed 15 s; the first load of a busy machine can need
  // more, so a timed-out navigation is tried once more (the page is already loading).
  try { await page.send('Page.navigate', { url }); }
  catch (error) { if (!/Timed out: Page.navigate/.test(String(error))) throw error; await page.send('Page.navigate', { url }); }
  await page.send('Page.bringToFront');
  await page.wait('document.readyState === "complete" && !!document.querySelector("#app, body > *")', 'the page to load');
  await page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
}

export async function signIn(page, url, person) {
  await goto(page, url + '/');
  await page.wait('!!document.querySelector("#login-email, h1")', 'the sign-in form or the app');
  // An earlier case in the same browser may have signed in already (the cookie stays).
  if (!(await page.evaluate('!!document.querySelector("#login-email")'))) return;
  await page.text('#login-email', person.email);
  await page.click('input[type=password]');
  await page.send('Input.insertText', { text: person.password });
  await page.click('#sign-in');
  // The click only starts the POST: a navigation right after it would abort the request, the cookie
  // would never arrive and the next page would show the form again (the J3 timeouts under load).
  await page.wait('!document.querySelector("#login-email") && !!document.querySelector("h1")', 'the app after sign-in');
}

// The checks of COMMON 2.8 that can be made from the page itself; a list of problems, empty when clean.
export async function checkPage(page) {
  return page.evaluate(`(() => {
    const found = [];
    const visible = e => !!(e.offsetWidth || e.offsetHeight || e.getClientRects().length);
    if (!document.documentElement.lang) found.push('html has no lang');
    const h1 = Array.from(document.querySelectorAll('h1')).filter(visible);
    if (h1.length !== 1) found.push('expected one visible h1, found ' + h1.length);
    if (document.documentElement.scrollWidth > window.innerWidth + 1) found.push('sideways scroll: ' + document.documentElement.scrollWidth + ' > ' + window.innerWidth);
    const name = e => (e.getAttribute('aria-label') || e.getAttribute('aria-labelledby') || e.textContent || e.getAttribute('title') || '').trim();
    for (const e of document.querySelectorAll('button, a[href]')) if (visible(e) && !name(e) && !e.querySelector('img[alt], svg[aria-label]')) found.push('no accessible name: ' + e.outerHTML.slice(0, 80));
    for (const e of document.querySelectorAll('img')) if (!e.hasAttribute('alt')) found.push('img without alt');
    const ids = new Map();
    for (const e of document.querySelectorAll('[id]')) ids.set(e.id, (ids.get(e.id) || 0) + 1);
    for (const [id, n] of ids) if (n > 1) found.push('duplicate id ' + id + ' ' + Array.from(document.querySelectorAll('[id]')).filter(e => e.id === id).map(e => e.outerHTML.slice(0, 120)).join(' | '));
    for (const e of document.querySelectorAll('input:not([type=hidden]), select, textarea')) {
      if (!visible(e)) continue;
      const labelled = e.getAttribute('aria-label') || e.getAttribute('aria-labelledby') || (e.id && document.querySelector('label[for="' + CSS.escape(e.id) + '"]')) || e.closest('label');
      if (!labelled) found.push('unlabelled control: ' + e.outerHTML.slice(0, 80));
    }
    return found;
  })()`);
}

// The console errors and exceptions a page collected, without the failed requests a case caused on purpose.
export function problems(page, allow = /^$/) {
  return page.errors.map(entry => {
    if (entry.text) return entry.text;
    if (entry.exception) return entry.exception.description || entry.text || 'exception';
    return JSON.stringify(entry).slice(0, 200);
  }).filter(text => !allow.test(text));
}
