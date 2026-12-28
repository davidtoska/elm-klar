// Helpers of COMMON 4.1 for Fleet's browser files. apps/testkit/app.mjs did not exist when this
// was written, so they live here (startApp, api, signIn, see, gone, goto, checkPage, problems);
// the orchestrator moves them to the kit later. Build once per test process, start per file.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';
const goBundled = fileURLToPath(new URL(`../../kitchen-sink/.tools/go/bin/${process.platform === 'win32' ? 'go.exe' : 'go'}`, import.meta.url));

export const appDir = fileURLToPath(new URL('..', import.meta.url));

// The app's fixed moment (plan section 9): a Sunday morning in Oslo. FLEET_CLOCK=2026-12-16T10:30:00+01:00 runs
// the same cases on a Wednesday; `dayAt(n)` is the date n days after the clock's.
export const clock = process.env.FLEET_CLOCK ?? '2026-12-13T10:30:00+01:00';
export const dayAt = after => new Date(Date.parse(clock.slice(0, 10)) + after * 86400000).toISOString().slice(0, 10);
export const tagAt = after => dayAt(after).slice(2).replaceAll('-', ''); // the date in a route code

let built;
let builtDir;
// Compiling modernc.org/sqlite takes minutes on a cold Go cache under load. The build runs
// asynchronously (spawnSync would freeze the event loop and every test timeout with it)
// and fails after 8 minutes instead of hanging the file.
function build() {
  if (built) return built;
  built = (async () => {
    const dir = builtDir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-fleet-'));
    const binary = path.join(dir, process.platform === 'win32' ? 'fleet.exe' : 'fleet');
    const executable = process.env.KLAR_GO || (fs.existsSync(goBundled) ? goBundled : 'go');
    const child = spawn(executable, ['build', '-o', binary, './server'], { cwd: appDir, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
    let output = '';
    child.stdout.on('data', c => { output += c; });
    child.stderr.on('data', c => { output += c; });
    const timer = setTimeout(() => child.kill(), 480000);
    const [code] = await once(child, 'exit');
    clearTimeout(timer);
    if (code !== 0) throw Error(output || 'Fleet build failed or timed out.');
    return { dir, binary };
  })();
  return built;
}

function removeTemporary(dir) {
  const resolved = path.resolve(dir);
  if (path.dirname(resolved) !== path.resolve(os.tmpdir()) || !path.basename(resolved).startsWith('klar-fleet-')) return;
  try { fs.rmSync(resolved, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 }); } catch { /* never fail a test on cleanup */ }
}

// Starts the server on port 0 with the small seed, the fixed clock and a database in the temporary directory.
export async function startApp({ args = [] } = {}) {
  const { binary } = await build();
  const work = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-fleet-'));
  const child = spawn(binary, ['--demo', '--port', '0', '--seed-size', 'small', '--clock', clock, '--db', path.join(work, 'fleet.sqlite'), '--public', path.join(appDir, 'public'), ...args],
    { cwd: appDir, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stderr.on('data', chunk => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`Fleet startup timed out: ${output}`)); }, 90000);
    child.on('error', error => { clearTimeout(deadline); reject(error); });
    child.on('exit', code => { clearTimeout(deadline); reject(Error(`Fleet exited ${code}: ${output}`)); });
    child.stdout.on('data', chunk => {
      output += chunk;
      const match = /Fleet ready at (http:\/\/\S+)/.exec(output);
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
  ada: { email: 'admin@fleet.test', password: 'fleet-admin-1', name: 'Ada Admin' },
  mats: { email: 'manager@fleet.test', password: 'fleet-manager-1', name: 'Mats Manager' },
  dana: { email: 'dana@fleet.test', password: 'fleet-dispatcher-1', name: 'Dana Dispatcher' },
  mona: { email: 'mona@fleet.test', password: 'fleet-mechanic-1', name: 'Mona Mechanic' },
  ola: { email: 'ola@fleet.test', password: 'fleet-driver-1', name: 'Ola Hansen' },
  bjorn: { email: 'bjorn@fleet.test', password: 'fleet-dispatcher-2', name: 'Bjørn Berg' },
  vera: { email: 'viewer@fleet.test', password: 'fleet-viewer-1', name: 'Vera Viewer' },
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
  return { status: response.status, body: parsed, cookie: set ? set.split(';')[0] : cookie, headers: response.headers };
}

export async function apiSignIn(url, person) {
  const reply = await api(url, '', 'POST', '/api/session', { email: person.email, password: person.password });
  if (reply.status !== 200) throw Error(`API sign-in of ${person.email} gave ${reply.status}`);
  return reply.cookie;
}

export const see = (page, text) => page.wait(`document.body.innerText.includes(${JSON.stringify(text)})`, `the text "${text}"`);
export const gone = (page, text) => page.wait(`!document.body.innerText.includes(${JSON.stringify(text)})`, `"${text}" to go`);

// A full page load. page.navigate waits for an exact address, which an app that rewrites
// the address on start (the orders list adds its default query) would never show: the caller
// waits for the new document instead, never for an exact href.
export async function goto(page, url) {
  // The helper's CDP calls give up after a fixed 15 s; the first load of a busy machine can need
  // more, so a timed-out navigation is tried once more (the page is already loading).
  try { await page.send('Page.navigate', { url }); }
  catch (error) { if (!/Timed out: Page.navigate/.test(String(error))) throw error; await page.send('Page.navigate', { url }); }
  await page.send('Page.bringToFront');
  await page.wait('document.readyState === "complete" && !!document.querySelector("#sign-in-email, h1")', 'the page to load');
  await page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
}

// Signs in through the form, or does nothing when a session already lives (an earlier case in
// the same browser keeps its cookie). `route` is where to go first.
export async function signIn(page, url, person, route = '/') {
  await goto(page, url + route);
  await page.wait('!!document.querySelector("#sign-in-email, h1")', 'the sign-in form or the app');
  if (!(await page.evaluate('!!document.querySelector("#sign-in-email")'))) return;
  await page.text('#sign-in-email', person.email);
  await page.click('input[type=password]');
  await page.send('Input.insertText', { text: person.password });
  await page.click('#sign-in');
  await page.wait('!document.querySelector("#sign-in-email")', 'the sign-in form to go');
}

// The server gets the next request to an address with this text, and the page never hears the answer: to the
// application that is a network error.
export const loseAnswer = (page, text) => page.evaluate(`(() => {
  const open = XMLHttpRequest.prototype.open, listen = XMLHttpRequest.prototype.addEventListener;
  let lost = null;
  XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.asked = url; return open.call(this, method, url, ...rest); };
  XMLHttpRequest.prototype.addEventListener = function (type, heard, ...rest) {
    return listen.call(this, type, type !== 'load' ? heard : event => {
      if (String(this.asked).includes(${JSON.stringify(text)}) && (lost ??= this) === this) this.dispatchEvent(new ProgressEvent('error'));
      else heard.call(this, event);
    }, ...rest);
  };
})()`);

// The checks of COMMON 2.8 that can be made from the page itself; a list of problems, empty when clean.
// Elements inside an aria-hidden subtree (icons, hidden measuring rows) are skipped.
export async function checkPage(page) {
  return page.evaluate(`(() => {
    const found = [];
    const hidden = e => !!e.closest('[aria-hidden="true"]');
    const visible = e => !!(e.offsetWidth || e.offsetHeight || e.getClientRects().length) && !hidden(e);
    if (!document.documentElement.lang) found.push('html has no lang');
    const h1 = Array.from(document.querySelectorAll('h1')).filter(visible);
    if (h1.length !== 1) found.push('expected one visible h1, found ' + h1.length);
    if (document.documentElement.scrollWidth > window.innerWidth + 1) found.push('sideways scroll: ' + document.documentElement.scrollWidth + ' > ' + window.innerWidth);
    const name = e => (e.getAttribute('aria-label') || e.getAttribute('aria-labelledby') || e.textContent || e.getAttribute('title') || '').trim();
    for (const e of document.querySelectorAll('button, a[href]')) if (visible(e) && !name(e) && !e.querySelector('img[alt], svg[aria-label]')) found.push('no accessible name: ' + e.outerHTML.slice(0, 80));
    for (const e of document.querySelectorAll('img')) if (!hidden(e) && !e.hasAttribute('alt')) found.push('img without alt');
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

// Presses the first visible element of `selector` whose accessible name or text matches the pattern.
export async function press(page, selector, pattern) {
  const find = `Array.from(document.querySelectorAll(${JSON.stringify(selector)})).find(e => e.getClientRects().length && !e.disabled && ${pattern}.test((e.getAttribute('aria-label') || e.textContent).trim()))`;
  await page.wait(`!!(${find})`, `${selector} ${pattern}`);
  await page.evaluate(`(() => { document.querySelectorAll('[data-probe]').forEach(e => e.removeAttribute('data-probe')); (${find}).setAttribute('data-probe', '1'); })()`);
  await page.click('[data-probe="1"]');
}

// Opens the select field with the id and picks the option that matches.
export async function choose(page, id, pattern) {
  await page.click('#' + id);
  await press(page, '[role=option]', pattern);
}

// Opens the action menu of the table row that holds the text and picks an item.
export async function rowMenu(page, text, item) {
  const button = `Array.from(document.querySelectorAll('tr')).find(r => r.textContent.includes(${JSON.stringify(text)}))?.querySelector('button[aria-haspopup=menu]')`;
  await page.wait(`!!(${button})`, `the menu of the row ${text}`);
  await page.evaluate(`(() => { document.querySelectorAll('[data-probe]').forEach(e => e.removeAttribute('data-probe')); (${button}).setAttribute('data-probe', '1'); })()`);
  await page.click('[data-probe="1"]');
  await press(page, '[role=menuitem]', item);
}

export const signOut = async page => {
  await goto(page, new URL(await page.evaluate('location.href')).origin + '/settings');
  await press(page, 'button', /^(Sign out|Logg ut)$/);
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
};

// The columns of the page's first table that cannot be read without scrolling sideways: outside the
// table's visible part, or behind a pinned column. `root` says where to look when the page has several.
export const hiddenColumns = (page, titles, root = 'main') => page.evaluate(`(() => {
  const heads = Array.from(document.querySelector(${JSON.stringify(root)}).querySelectorAll('th, [role=columnheader]')).filter(e => e.getClientRects().length);
  return ${JSON.stringify(titles)}.filter(title => {
    const head = heads.find(e => e.innerText.trim() === title);
    if (!head) return true;
    head.scrollIntoView({ block: 'center', inline: 'nearest' });
    head.closest('table').parentElement.scrollLeft = 0;
    const box = head.getBoundingClientRect();
    return ![box.left + 2, box.right - 3].every(x => head.contains(document.elementFromPoint(x, box.top + box.height / 2)));
  });
})()`);

// The texts of the elements that do not fit in their own box or in the table cell they stand in.
export const cutTexts = (page, selector) => page.evaluate(`Array.from(document.querySelectorAll(${JSON.stringify(selector)})).filter(e => {
  const cell = e.closest('td') ?? e;
  const [box, room] = [e.getBoundingClientRect(), cell.getBoundingClientRect()];
  return box.left < room.left - 1 || box.right > room.right + 1 || [cell, ...cell.querySelectorAll('*')].some(x => x.clientWidth > 1 && x.scrollWidth > x.clientWidth + 1);
}).map(e => e.innerText.trim())`);

// The browser's Back on a page with unsaved changes, answered with Stay: the question comes, and the
// address is the same after it.
export async function backAndStay(page) {
  const address = await page.evaluate('location.pathname');
  await page.evaluate('history.back()');
  await see(page, 'Leave without saving?');
  await press(page, 'button', /^Stay$/);
  await gone(page, 'Leave without saving?');
  await page.wait(`location.pathname === ${JSON.stringify(address)}`, 'the address of the page');
}

// Escape in a drawer or a dialog with something typed: the question comes, "Keep editing" keeps the value
// of the field and gives the focus back to what had it, a second Escape and Discard closes.
export async function escapeAsks(page, field, closed) {
  const value = 'document.querySelector(' + JSON.stringify(field) + ')?.value';
  const typed = await page.evaluate(value);
  const at = await page.evaluate('document.activeElement.id');
  if (!at) throw new Error('nothing with an id has the focus before Escape');
  for (const answer of ['Keep editing', 'Discard']) {
    await page.key('Escape');
    await see(page, 'Discard the changes?');
    if (await page.evaluate(value) !== typed) throw new Error('the typed value is gone behind the question');
    await press(page, 'button', new RegExp('^' + answer + '$'));
    await gone(page, 'Discard the changes?');
    if (answer === 'Keep editing') {
      if (await page.evaluate(value) !== typed) throw new Error('the typed value is gone after Keep editing');
      await page.wait(`document.activeElement.id === ${JSON.stringify(at)}`, 'the focus back on #' + at);
    }
  }
  await page.wait(closed, 'the form to close');
}

// Signs out whoever is there and signs the person in.
export async function switchTo(page, url, person, route) {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, url, person, route);
}
