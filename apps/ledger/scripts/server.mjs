// Starts the built Ledger server for the browser tests (COMMON 4.1) and holds the helpers of
// COMMON 4.1 until the orchestrator writes apps/testkit/app.mjs. Same names, same meaning.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';
import { runGo } from '../../../scripts/lib/go.mjs';

export const appDir = fileURLToPath(new URL('..', import.meta.url));

// Builds ./server into a temporary directory, starts it on a free port with a temporary
// database and the demo company, and waits for the ready line. It passes --seed-size (default small)
// and a fixed --clock (default 2026-12-13T09:00+01:00) so no case depends on the day it runs.
export async function startApp({ name = 'ledger', dir = appDir, args = [], clock = '2026-12-13T09:00:00+01:00', seedSize = 'small' } = {}) {
  const temporary = fs.mkdtempSync(path.join(os.tmpdir(), `klar-${name}-`));
  const binary = path.join(temporary, process.platform === 'win32' ? `${name}.exe` : name);
  const build = runGo(['build', '-o', binary, './server'], { cwd: dir, encoding: 'utf8' });
  if (build.status !== 0) throw Error(build.stderr || build.stdout || 'Ledger build failed.');
  const child = spawn(binary, ['--demo', '--port', '0', '--db', path.join(temporary, `${name}.sqlite`),
    '--public', path.join(dir, 'public'), '--seed-size', seedSize, '--clock', clock, ...args], { cwd: dir, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stdout.on('data', chunk => { output += chunk; });
  child.stderr.on('data', chunk => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`Ledger startup timed out: ${output}`)); }, 90000);
    child.on('error', error => { clearTimeout(deadline); reject(error); });
    child.on('exit', code => { clearTimeout(deadline); reject(Error(`Ledger exited ${code}: ${output}`)); });
    child.stdout.on('data', () => {
      const match = /Ledger ready at (http:\/\/\S+)/.exec(output);
      if (match) { clearTimeout(deadline); resolve(match[1]); }
    });
  });
  return {
    url,
    async close() {
      if (child.exitCode === null) { const exited = once(child, 'exit'); child.kill(); await exited; }
      const resolved = path.resolve(temporary);
      if (path.dirname(resolved) !== path.resolve(os.tmpdir()) || !path.basename(resolved).startsWith(`klar-${name}-`)) return;
      try { fs.rmSync(resolved, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 }); } catch {}
    },
  };
}

// ---- helpers of COMMON 4.1 (page is the object `browser()` returns) ----

// A JavaScript expression for the element with that ARIA role and accessible name.
export function byRole(role, name) {
  const roles = { button: 'button,[role=button]', link: 'a[href],[role=link]', heading: 'h1,h2,h3,h4,h5,h6,[role=heading]',
    textbox: 'input:not([type=checkbox]):not([type=radio]):not([type=button]):not([type=submit]),textarea,[role=textbox]',
    tab: '[role=tab]', row: 'tr,[role=row]', checkbox: 'input[type=checkbox],[role=checkbox]', menuitem: '[role=menuitem]', navigation: 'nav,[role=navigation]' };
  return `(() => {
    const name = ${JSON.stringify(name)};
    const label = e => {
      const aria = e.getAttribute('aria-label'); if (aria) return aria.trim();
      const by = e.getAttribute('aria-labelledby');
      if (by) { const t = by.split(' ').map(i => document.getElementById(i)?.textContent || '').join(' ').trim(); if (t) return t; }
      if (e.labels && e.labels.length) return Array.from(e.labels).map(l => l.textContent).join(' ').trim();
      return (e.textContent || e.value || '').trim();
    };
    const visible = e => { const r = e.getBoundingClientRect(); return r.width > 0 && r.height > 0; };
    return Array.from(document.querySelectorAll(${JSON.stringify(roles[role] || `[role=${role}]`)}))
      .find(e => visible(e) && (name instanceof RegExp ? name.test(label(e)) : label(e) === name || label(e).startsWith(name)));
  })()`;
}

export async function click(page, role, name) {
  const target = byRole(role, name);
  await page.wait(`!!${target}`, `${role} "${name}"`);
  // A submenu is drawn to the right of its item and moves to the left about 100 ms later when it has no room
  // there: a press in between goes down on the item and up beside it, and nothing is chosen.
  if (role.startsWith('menuitem')) {
    await page.wait(`(() => { const r = ${target}?.getBoundingClientRect(), at = r && r.x + ' ' + r.y;
      if (at !== window.__menuAt) { window.__menuAt = at; window.__menuSince = performance.now(); }
      return !!r && performance.now() - window.__menuSince > 200; })()`, `${role} "${name}" to stand still`);
  }
  const position = await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

export async function frames(page) {
  await Promise.race([page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))').catch(() => {}),
    new Promise(r => setTimeout(r, 250))]);
}

export async function fill(page, label, value) {
  const target = `(() => { const t = ${JSON.stringify(label)};
    return Array.from(document.querySelectorAll('input,textarea,select')).find(e =>
      (e.getAttribute('aria-label') || '') === t || Array.from(e.labels || []).some(l => l.textContent.trim().replace(/\\s*\\*$/, '') === t)); })()`;
  await page.wait(`!!${target}`, `field "${label}"`);
  await page.evaluate(`(() => { const e = ${target}; e.focus(); e.select && e.select(); })()`);
  await page.send('Input.insertText', { text: value });
  await frames(page);
}

export async function see(page, text) {
  await page.wait(`document.body.innerText.includes(${JSON.stringify(text)})`, `text "${text}"`);
}

export async function gone(page, text) {
  await page.wait(`!document.body.innerText.includes(${JSON.stringify(text)})`, `text "${text}" gone`);
}

export async function signIn(page, url, { email, password }, landingHeading) {
  await page.navigate(url + '/');
  await page.wait(`!!document.querySelector('input[type=email],input[autocomplete=username]')`, 'the sign-in form');
  await fill(page, 'Email', email);
  await fill(page, 'Password', password);
  await page.key('Enter');
  if (landingHeading) await page.wait(`document.querySelector('h1')?.textContent.trim() === ${JSON.stringify(landingHeading)}`, `heading ${landingHeading}`);
}

// A second session from Node: signs in and returns the cookie header for api().
export async function sessionCookie(url, { email, password }) {
  const response = await fetch(url + '/api/session', { method: 'POST',
    headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'ledger-test-signin' }, body: JSON.stringify({ email, password }) });
  const cookie = (response.headers.getSetCookie?.() || []).map(c => c.split(';')[0]).join('; ');
  return cookie;
}

let counter = 0;
export async function api(url, cookie, method, path, body) {
  const headers = { Cookie: cookie, Accept: 'application/json' };
  if (method !== 'GET') { headers['Content-Type'] = 'application/json'; headers['Idempotency-Key'] = `ledger-test-${process.pid}-${++counter}`; }
  const response = await fetch(url + path, { method, headers, body: body === undefined ? undefined : JSON.stringify(body) });
  const text = await response.text();
  let json = null;
  try { json = JSON.parse(text); } catch {}
  return { status: response.status, body: json, text };
}

// The accessibility checks of COMMON 2.8 that hold today; returns a list of problems.
export async function checkPage(page) {
  return page.evaluate(`(() => {
    const out = [];
    const h1 = document.querySelectorAll('h1').length;
    if (h1 !== 1) out.push('h1 count ' + h1);
    const named = e => (e.getAttribute('aria-label') || e.getAttribute('aria-labelledby') || (e.textContent || '').trim() || (e.labels && e.labels.length) || e.getAttribute('title') || e.querySelector('svg title,img[alt]'));
    for (const e of document.querySelectorAll('button,a[href],input:not([type=hidden]),select,textarea')) {
      const r = e.getBoundingClientRect();
      if (r.width === 0 || r.height === 0) continue;
      // Out of the accessibility tree: Klar's Form draws a hidden submit button (FINDINGS 13).
      if (e.closest('[aria-hidden="true"]')) continue;
      if (!named(e)) out.push('no name: ' + e.outerHTML.slice(0, 160));
    }
    for (const e of document.querySelectorAll('[aria-labelledby],[aria-describedby]'))
      for (const id of ((e.getAttribute('aria-labelledby') || '') + ' ' + (e.getAttribute('aria-describedby') || '')).split(' ').filter(Boolean))
        if (!document.getElementById(id)) out.push('missing id ' + id);
    const seen = new Set();
    for (const e of document.querySelectorAll('[id]')) { if (e.id === '') continue; if (seen.has(e.id)) out.push('duplicate id ' + e.id); seen.add(e.id); }
    if (!document.title || document.title === 'Ledger') out.push('document title does not name the page: ' + document.title);
    return out;
  })()`);
}

// A picture of the window for a person to look at, only when LEDGER_SHOTS names a folder.
export async function shoot(page, name) {
  if (!process.env.LEDGER_SHOTS) return;
  const picture = await page.send('Page.captureScreenshot', { format: 'png' });
  fs.writeFileSync(path.join(process.env.LEDGER_SHOTS, `${name}.png`), Buffer.from(picture.data, 'base64'));
}

// Console errors and exceptions seen so far, as text, minus those the case caused (allow).
export function problems(page, allow) {
  const text = item => JSON.stringify(item);
  return page.errors.map(text).filter(line => !(allow && allow.test(line)));
}

/** Every [English, Norwegian] pair of fixed texts in src/Copy.elm and src/Copy/. */
export function copyPairs() {
  const src = path.join(appDir, 'src');
  const word = '"((?:[^"\\\\]|\\\\.)*)"';
  const pairs = [];
  for (const file of [...fs.readdirSync(path.join(src, 'Copy')).map(name => path.join(src, 'Copy', name)), path.join(src, 'Copy.elm')]) {
    const text = fs.readFileSync(file, 'utf8');
    for (const m of text.matchAll(new RegExp(`nb = ${word}\\s*,\\s*en =\\s*${word}`, 'g'))) pairs.push([m[2], m[1]]);
    for (const m of text.matchAll(new RegExp(`en = ${word}\\s*,\\s*nb =\\s*${word}`, 'g'))) pairs.push([m[1], m[2]]);
    for (const m of text.matchAll(new RegExp(`\\bt ${word}\\s+${word}`, 'g'))) pairs.push([m[1], m[2]]);
    for (const m of text.matchAll(new RegExp(`\\bpick(?: locale)? ${word}\\s+${word}`, 'g'))) pairs.push([m[2], m[1]]);
  }
  return pairs;
}
