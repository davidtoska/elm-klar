// Helpers of COMMON 4.1 for Campus's browser files. apps/testkit/app.mjs does not exist yet, so
// they live here (startApp, api, signIn, see, gone, goto, checkPage, problems); the orchestrator
// moves them to the kit later. The binary is built once per test process, started per file.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';
import { runGo } from '../../../scripts/lib/go.mjs';

export const appDir = fileURLToPath(new URL('..', import.meta.url));

// The fixed moment of every Campus browser server: Monday 14 December 2026, period 3 (plan 1).
export const clock = '2026-12-14T10:20:00+01:00';

let built;
function build() {
  if (built) return built;
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-campus-'));
  const binary = path.join(dir, process.platform === 'win32' ? 'campus.exe' : 'campus');
  const result = runGo(['build', '-o', binary, './server'], { cwd: appDir, encoding: 'utf8' });
  if (result.status !== 0) throw Error(result.stderr || result.stdout || 'Campus build failed.');
  built = { dir, binary };
  return built;
}

function removeTemporary(dir) {
  const resolved = path.resolve(dir);
  if (path.dirname(resolved) !== path.resolve(os.tmpdir()) || !path.basename(resolved).startsWith('klar-campus-')) return;
  try { fs.rmSync(resolved, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 }); } catch { /* never fail a test on cleanup */ }
}

// Starts the server on port 0 with the small seed, the fixed clock and a database in a temp directory.
export async function startApp({ args = [] } = {}) {
  const { binary } = build();
  const work = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-campus-'));
  const child = spawn(binary, ['--demo', '--port', '0', '--seed-size', 'small', '--clock', clock, '--clock-stopped',
    '--db', path.join(work, 'campus.sqlite'), '--public', path.join(appDir, 'public'), ...args],
  { cwd: appDir, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stderr.on('data', chunk => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`Campus startup timed out: ${output}`)); }, 90000);
    child.on('error', error => { clearTimeout(deadline); reject(error); });
    child.on('exit', code => { clearTimeout(deadline); reject(Error(`Campus exited ${code}: ${output}`)); });
    child.stdout.on('data', chunk => {
      output += chunk;
      const match = /Campus ready at (http:\/\/\S+)/.exec(output);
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
process.on('exit', () => { if (built) removeTemporary(built.dir); });

export const people = {
  astrid: { email: 'astrid.lund@solbakken.example', password: 'campus-administrator-1', name: 'Astrid Lund' },
  marte: { email: 'marte.nygard@solbakken.example', password: 'campus-registrar-1', name: 'Marte Nygård' },
  ingrid: { email: 'ingrid.solberg@solbakken.example', password: 'campus-teacher-1', name: 'Ingrid Solberg' },
  jonas: { email: 'jonas.berg@solbakken.example', password: 'campus-teacher-2', name: 'Jonas Berg' },
  henrik: { email: 'henrik.dahl@solbakken.example', password: 'campus-bursar-1', name: 'Henrik Dahl' },
  kari: { email: 'kari.haugen@solbakken.example', password: 'campus-guardian-1', name: 'Kari Haugen' },
  omar: { email: 'omar.farah@solbakken.example', password: 'campus-guardian-2', name: 'Omar Farah' },
};

// fetch from Node: { status, body, cookie }. Without a cookie it sends none.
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
  await page.send('Page.navigate', { url });
  await page.send('Page.bringToFront');
  await page.wait('document.readyState === "complete"', 'the page to load');
  await page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
}

// The toast or alert region says this, title and text: `see` would also find the words elsewhere on the page.
export const toast = (page, title) => page.wait(`[...document.querySelectorAll('[role=status], [role=alert], [aria-live]')].some((e) => e.innerText.includes(${JSON.stringify(title)}))`, `the notice "${title}"`);

// Opens an address and signs in as `person`: a session an earlier case left in the same browser is
// ended first, so every case knows who it is.
export async function signIn(page, url, person, path = '/') {
  await goto(page, url + '/');
  await signOut(page);
  await goto(page, url + path);
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
  await page.text('#sign-in-email', person.email);
  await page.click('input[type=password]');
  await page.send('Input.insertText', { text: person.password });
  // the typed text must have landed in the form before it is sent: on a loaded machine a late
  // autofocus or render could take it away, and the form would wait 20 s for a sign-in that never ran
  await page.wait(`document.querySelector("input[type=password]").value.length === ${person.password.length} && document.querySelector("#sign-in-email").value === ${JSON.stringify(person.email)}`, 'the typed email and password to be in the form');
  await page.click('#sign-in-submit');
  await page.wait('!document.querySelector("#sign-in-email")', 'the sign-in form to go');
}

// Pins the browser's language to en-GB for the whole file. A person with no stored preferences
// takes navigator.language, and Edge in a fresh profile rewrites its own language list a few
// seconds after start on a machine whose region is Norway (seen: "en-GB" turns into
// "nb,en-GB,en,en-US,no" after about 7 s), so without this the cases after that moment read Norwegian.
export async function englishBrowser(page) {
  const { userAgent } = await page.send('Browser.getVersion');
  await page.send('Network.setUserAgentOverride', { userAgent, acceptLanguage: 'en-GB' });
}

// Ends the session from the page itself: the cookie is gone, the next load shows sign-in.
export async function signOut(page) {
  await page.evaluate('fetch("/api/session", { method: "DELETE", body: "{}", headers: { "Content-Type": "application/json", "Idempotency-Key": "out-" + Date.now() } }).then(r => r.status)');
}

// The server hears the first request to this and does it, and the page hears that the line was cut.
export const loseAnswer = (page, verb, path) => page.evaluate(`(() => {
  const open = XMLHttpRequest.prototype.open, listen = XMLHttpRequest.prototype.addEventListener;
  let first = null;
  window.__lost = 0;
  XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.asked = method + ' ' + url; return open.call(this, method, url, ...rest); };
  XMLHttpRequest.prototype.addEventListener = function (type, heard, ...rest) {
    return listen.call(this, type, type !== 'load' ? heard : event => {
      if (this.asked === '${verb} ${path}' && (first ??= this) === this) { window.__lost = this.status; this.dispatchEvent(new Event('error')); }
      else heard.call(this, event);
    }, ...rest);
  };
})()`);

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
    for (const e of document.querySelectorAll('button, a[href]')) if (visible(e) && !e.closest('[aria-hidden=true]') && !name(e) && !e.querySelector('img[alt], svg[aria-label]')) found.push('no accessible name: ' + e.outerHTML.slice(0, 80));
    for (const e of document.querySelectorAll('img')) if (!e.hasAttribute('alt')) found.push('img without alt');
    const ids = new Map();
    for (const e of document.querySelectorAll('[id]')) ids.set(e.id, (ids.get(e.id) || 0) + 1);
    for (const [id, n] of ids) if (n > 1) found.push('duplicate id ' + id);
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
