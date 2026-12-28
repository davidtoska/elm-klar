// Starts the People server for browser tests, with the helper functions of COMMON 4.1.
// They live here until apps/testkit/app.mjs exists; the orchestrator then moves them.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';
import { runGo } from '../../../scripts/lib/go.mjs';

export const appDir = fileURLToPath(new URL('..', import.meta.url));

// The fixed moment of every browser server (the plan's section 9), so no case depends on
// the day or the hour it runs.
export const clock = '2026-06-10T09:00:00+02:00';

let built;

// Builds the server once per test process into a temporary directory.
function build() {
  if (built) return built;
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-people-bin-'));
  const binary = path.join(directory, process.platform === 'win32' ? 'people.exe' : 'people');
  const result = runGo(['build', '-o', binary, './server'], { cwd: appDir, encoding: 'utf8' });
  if (result.status !== 0) throw Error(result.stderr || result.stdout || 'People build failed.');
  built = { directory, binary };
  return built;
}

function removeTemporary(directory, prefix) {
  const resolved = path.resolve(directory);
  if (path.dirname(resolved) !== path.resolve(os.tmpdir()) || !path.basename(resolved).startsWith(prefix)) throw Error('Unexpected temporary directory.');
  try { fs.rmSync(resolved, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 }); } catch {}
}

// startApp({ seedSize, args }) -> { url, close }: demo mode, port 0, its own database in a
// temp directory, the fixed clock (`args` may end with another --clock).
export async function startApp({ seedSize = 'small', args = [] } = {}) {
  const { binary } = build();
  const data = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-people-data-'));
  const child = spawn(binary, ['--demo', '--port', '0', '--seed-size', seedSize, '--clock', clock,
    '--db', path.join(data, 'people.sqlite'), '--public', path.join(appDir, 'public'), ...args],
  { cwd: appDir, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stdout.on('data', chunk => { output += chunk; });
  child.stderr.on('data', chunk => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`People startup timed out: ${output}`)); }, 90000);
    child.on('error', error => { clearTimeout(deadline); reject(error); });
    child.on('exit', code => { clearTimeout(deadline); reject(Error(`People exited ${code}: ${output}`)); });
    child.stdout.on('data', () => { const match = /People ready at (http:\/\/\S+)/.exec(output); if (match) { clearTimeout(deadline); resolve(match[1]); } });
  });
  return {
    url,
    async close() {
      if (child.exitCode === null) { const exited = once(child, 'exit'); child.kill(); await exited.catch(() => {}); }
      removeTemporary(data, 'klar-people-data-');
    },
  };
}

// Removes the binary directory at the end of the process.
export function cleanBuild() {
  if (built) { removeTemporary(built.directory, 'klar-people-bin-'); built = undefined; }
}

// ---- helpers (COMMON 4.1) ----

const roleTags = `({ button: 'button,[role=button]', link: 'a[href],[role=link]', heading: 'h1,h2,h3,h4,h5,h6,[role=heading]', textbox: 'input:not([type]),input[type=text],input[type=email],input[type=password],textarea,[role=textbox]', navigation: 'nav,[role=navigation]' })`;

// A JavaScript expression (string) for the first element with that role and accessible name.
export function byRole(role, name) {
  return `(() => {
    const tags = ${roleTags};
    const label = e => (e.getAttribute('aria-label') || (e.getAttribute('aria-labelledby') ? e.getAttribute('aria-labelledby').split(' ').map(i => document.getElementById(i)?.textContent || '').join(' ') : '') || (e.labels && e.labels[0] ? e.labels[0].textContent : '') || e.textContent || '').trim();
    return Array.from(document.querySelectorAll(tags[${JSON.stringify(role)}] || ${JSON.stringify(role)})).find(e => label(e) === ${JSON.stringify(name)} || label(e).startsWith(${JSON.stringify(name)}));
  })()`;
}

async function pressAt(page, expression) {
  await page.wait(`!!${expression}`, expression.slice(0, 80));
  const position = await page.evaluate(`(() => { const e = ${expression}; e.scrollIntoView({ block: 'center' }); const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

// Waits for the element, scrolls to it, real mouse press and release, two frames.
export async function click(page, role, name) { await pressAt(page, byRole(role, name)); }

// Two animation frames, capped at 250 ms.
export async function frames(page) {
  await Promise.race([page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))').catch(() => {}), new Promise(r => setTimeout(r, 250))]);
}

function labelled(label) {
  return `(() => {
    const l = Array.from(document.querySelectorAll('label')).find(x => x.textContent.trim().startsWith(${JSON.stringify(label)}));
    return l ? (l.control || document.getElementById(l.htmlFor)) : null;
  })()`;
}

// Focuses the control with that label, selects all, inserts the text.
export async function fill(page, label, value) {
  await page.wait(`!!${labelled(label)}`, `a control labelled ${label}`);
  await page.evaluate(`(() => { const c = ${labelled(label)}; c.focus(); c.select && c.select(); })()`);
  await page.send('Input.insertText', { text: value });
  await frames(page);
}

// Types into the focused element with keys only.
export async function type(page, text) {
  for (const ch of text) {
    await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: ch, text: ch });
    await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: ch });
  }
  await frames(page);
}

export async function see(page, text) { await page.wait(`document.body.innerText.includes(${JSON.stringify(text)})`, `the text ${text}`); }
export async function gone(page, text) { await page.wait(`!document.body.innerText.includes(${JSON.stringify(text)})`, `the text ${text} to go`); }

// Signs in with the form and waits for the heading of the landing page.
export async function signIn(page, url, { email, password }, landingHeading) {
  await page.navigate(url + '/');
  // The session cookie lives on between cases: a page that opens signed in is as good as the form.
  await page.wait('document.querySelector("#sign-in") || document.querySelector("h1")', 'the sign-in page or the signed-in page');
  if (await page.evaluate('!!document.querySelector("#sign-in")')) {
    // by id: the form is in the language that was used last at this browser
    await page.text('#sign-in-email', email);
    await page.text('#sign-in-password', password);
    await page.click('#sign-in');
  }
  await page.wait(`document.querySelector("h1")?.textContent.includes(${JSON.stringify(landingHeading)})`, `the heading ${landingHeading}`);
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
  if (response.status >= 300) throw Error(`sign-in ${email}: ${response.status}`);
  return response.headers.getSetCookie().map(c => c.split(';')[0]).join('; ');
}

// The checks of COMMON 2.8 on the open page; returns a list of problems (empty when clean).
export async function checkPage(page) {
  return page.evaluate(`(() => {
    const found = [];
    const visible = e => !!(e.offsetWidth || e.offsetHeight || e.getClientRects().length);
    const h1 = Array.from(document.querySelectorAll('h1')).filter(visible);
    if (h1.length !== 1) found.push('expected one h1, found ' + h1.length);
    if (!/ - People$/.test(document.title)) found.push('document title: ' + document.title);
    const named = e => (e.getAttribute('aria-label') || e.getAttribute('aria-labelledby') || (e.labels && e.labels.length) || e.textContent.trim() || e.getAttribute('title') || (e.querySelector && e.querySelector('[aria-label],svg title,img[alt]')));
    for (const e of document.querySelectorAll('button, a[href], input:not([type=hidden]), select, textarea')) if (visible(e) && !e.closest('[aria-hidden=true]') && !named(e)) found.push('no accessible name: ' + e.outerHTML.slice(0, 100));
    for (const e of document.querySelectorAll('[aria-labelledby],[aria-describedby]')) for (const id of ((e.getAttribute('aria-labelledby') || '') + ' ' + (e.getAttribute('aria-describedby') || '')).split(' ').filter(Boolean)) if (!document.getElementById(id)) found.push('missing id ' + id);
    const seen = new Set();
    for (const e of document.querySelectorAll('[id]')) { if (seen.has(e.id)) found.push('duplicate id ' + e.id); seen.add(e.id); }
    return found;
  })()`);
}

// Console errors and exceptions the page logged, without the ones a case caused on purpose.
export function problems(page, allow) {
  return page.errors.map(e => JSON.stringify(e)).filter(text => !(allow && allow.test(text)));
}
