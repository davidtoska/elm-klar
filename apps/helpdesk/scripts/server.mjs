// Starts the Helpdesk server for browser tests. The helper functions of COMMON 4.1 live
// here until apps/testkit exists; the orchestrator then moves them there.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';
import { runGo } from '../../../scripts/lib/go.mjs';

export const appDir = fileURLToPath(new URL('..', import.meta.url));

// The fixed moment of every browser server (a Wednesday inside business hours), so no
// case depends on the day or the hour it runs.
export const clock = '2026-12-09T10:30:00+01:00';

let built;

// Builds the server once per test process into a temporary directory.
function build() {
  if (built) return built;
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-helpdesk-bin-'));
  const binary = path.join(directory, process.platform === 'win32' ? 'helpdesk.exe' : 'helpdesk');
  const result = runGo(['build', '-o', binary, './server'], { cwd: appDir, encoding: 'utf8' });
  if (result.status !== 0) throw Error(result.stderr || result.stdout || 'Helpdesk build failed.');
  built = { directory, binary };
  return built;
}

function removeTemporary(directory, prefix) {
  const resolved = path.resolve(directory);
  if (path.dirname(resolved) !== path.resolve(os.tmpdir()) || !path.basename(resolved).startsWith(prefix)) throw Error('Unexpected temporary directory.');
  try { fs.rmSync(resolved, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 }); } catch {}
}

// startApp({ args }) -> { url, close }: demo mode, port 0, the small seed, its own
// database in a temp directory, the fixed clock.
export async function startApp({ seedSize = 'small', args = [] } = {}) {
  const { binary } = build();
  const data = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-helpdesk-data-'));
  const child = spawn(binary, ['--demo', '--port', '0', '--seed-size', seedSize, '--clock', clock,
    '--db', path.join(data, 'helpdesk.sqlite'), '--public', path.join(appDir, 'public'), ...args],
  { cwd: appDir, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stdout.on('data', chunk => { output += chunk; });
  child.stderr.on('data', chunk => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`Helpdesk startup timed out: ${output}`)); }, 90000);
    child.on('error', error => { clearTimeout(deadline); reject(error); });
    child.on('exit', code => { clearTimeout(deadline); reject(Error(`Helpdesk exited ${code}: ${output}`)); });
    child.stdout.on('data', () => { const match = /Helpdesk ready at (http:\/\/\S+)/.exec(output); if (match) { clearTimeout(deadline); resolve(match[1]); } });
  });
  return {
    url,
    async close() {
      if (child.exitCode === null) { const exited = once(child, 'exit'); child.kill(); await exited.catch(() => {}); }
      removeTemporary(data, 'klar-helpdesk-data-');
    },
  };
}

// Removes the binary directory at the end of the process.
export function cleanBuild() {
  if (built) { removeTemporary(built.directory, 'klar-helpdesk-bin-'); built = undefined; }
}

// ---- helpers (COMMON 4.1) ----

// Types into the control with that label: focus, select all, insert the text.
export async function fill(page, label, value) {
  await page.wait(`!!${labelled(label)}`, `a control labelled ${label}`);
  await page.evaluate(`(() => { const c = ${labelled(label)}; c.focus(); c.select && c.select(); })()`);
  await page.send('Input.insertText', { text: value });
}

function labelled(label) {
  return `(() => {
    const l = Array.from(document.querySelectorAll('label')).find(x => x.textContent.trim().startsWith(${JSON.stringify(label)}));
    return l ? (l.control || document.getElementById(l.htmlFor)) : null;
  })()`;
}

// Fetch from Node with a cookie, for totals and for preparing records.
export async function api(url, cookie, method, route, body) {
  const response = await fetch(url + route, {
    method,
    headers: { ...(cookie ? { Cookie: cookie } : {}), ...(body ? { 'Content-Type': 'application/json', 'Idempotency-Key': `test-${Math.random().toString(36).slice(2)}` } : {}) },
    body: body ? JSON.stringify(body) : undefined,
  });
  const text = await response.text();
  return { status: response.status, headers: response.headers, body: text ? JSON.parse(text) : null };
}

// The session cookie of a sign-in made from Node.
export async function sessionCookie(url, email, password) {
  const response = await fetch(url + '/api/session', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email, password }) });
  if (response.status !== 200) throw Error(`sign-in ${email}: ${response.status}`);
  return response.headers.getSetCookie().map(c => c.split(';')[0]).join('; ');
}

// Console errors and exceptions the page logged, without the ones a case caused on purpose.
export function problems(page, allow) {
  return page.errors.map(e => JSON.stringify(e)).filter(text => !(allow && allow.test(text)));
}
