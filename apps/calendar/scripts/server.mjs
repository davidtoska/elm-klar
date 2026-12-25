// Start helper for the Northstar browser files: build the Go server once per process, start
// it on a free port with a temporary database and a fixed clock, stop it by its PID.
// The shared kit (apps/testkit/app.mjs) will take over startApp; until then it lives here.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';

export const appDir = fileURLToPath(new URL('..', import.meta.url));
// The fixed moment of every Northstar browser file (a Monday; 00:00 Europe/Oslo).
export const clock = '2026-12-14';
const goBundled = fileURLToPath(new URL(`../../kitchen-sink/.tools/go/bin/${process.platform === 'win32' ? 'go.exe' : 'go'}`, import.meta.url));

// Compiling modernc.org/sqlite takes minutes on a cold Go cache under load. The build runs
// asynchronously (spawnSync would freeze the event loop and every test timeout with it)
// and fails after 8 minutes instead of hanging the file.
let built;
function buildOnce() {
  if (built) return built;
  built = (async () => {
    const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-northstar-bin-'));
    process.once('exit', () => { try { fs.rmSync(directory, { recursive: true, force: true }); } catch {} });
    const binary = path.join(directory, process.platform === 'win32' ? 'northstar.exe' : 'northstar');
    const executable = process.env.KLAR_GO || (fs.existsSync(goBundled) ? goBundled : 'go');
    const child = spawn(executable, ['build', '-o', binary, './server'], { cwd: appDir, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
    let output = '';
    child.stdout.on('data', chunk => { output += chunk; });
    child.stderr.on('data', chunk => { output += chunk; });
    const timer = setTimeout(() => child.kill(), 480000);
    const [code] = await once(child, 'exit');
    clearTimeout(timer);
    if (code !== 0) throw Error(output || 'Northstar build failed or timed out.');
    return { binary, directory };
  })();
  return built;
}

function removeUnder(directory, prefix) {
  const resolved = path.resolve(directory);
  if (path.dirname(resolved) !== path.resolve(os.tmpdir()) || !path.basename(resolved).startsWith(prefix)) throw Error('Unexpected temporary directory.');
  fs.rmSync(resolved, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 });
}

// startApp({ prefix, args, demo }) -> { url, close }. `demo: false` is a new installation without data. `url` ends without a slash and includes the
// prefix, so `${url}/` is the page and `${url}/api/health` an endpoint.
export async function startApp({ prefix = '', clockValue = clock, args = [], demo = true } = {}) {
  const { binary } = await buildOnce();
  const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-northstar-'));
  const child = spawn(binary, [...(demo ? ['--demo'] : []), '--addr', '127.0.0.1:0', '--assets', appDir, '--db', path.join(temporary, 'northstar.sqlite'),
    '--import-json', '', '--prefix', prefix, '--clock', clockValue, ...args], { cwd: appDir, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stderr.on('data', chunk => { output += chunk; });
  let closing;
  const close = () => closing ||= (async () => {
    if (child.exitCode === null && child.signalCode === null) { const exited = once(child, 'exit'); child.kill(); await exited; }
    try { removeUnder(temporary, 'klar-northstar-'); } catch (error) { console.warn(`Could not remove ${temporary}: ${error.message}`); }
  })();
  try {
    const url = await new Promise((resolve, reject) => {
      const deadline = setTimeout(() => done(Error(`Northstar startup timed out: ${output}`)), 180000);
      const done = (error, value) => { clearTimeout(deadline); child.off('exit', exited); child.stdout.off('data', received); error ? reject(error) : resolve(value); };
      const exited = code => done(Error(`Northstar exited (${code}): ${output}`));
      const received = chunk => { output += chunk; const match = /Northstar ready at (http:\/\/\S+)/.exec(output); if (match) done(null, match[1] + prefix); };
      child.on('exit', exited); child.stdout.on('data', received);
    });
    return { url, close };
  } catch (error) { await close(); throw error; }
}

// The eras of a zone from the server, as a function: offset in minutes at a UTC millisecond.
export async function zone(url, name) {
  const body = await (await fetch(`${url}/api/zones/${name}`)).json();
  const offsetAt = ms => {
    const minute = Math.floor(ms / 60000);
    const era = body.eras.find(item => item.start <= minute);
    return era ? era.offset : body.default;
  };
  return { ...body, offsetAt };
}

// Press, move in steps and release the left mouse button: a real pointer drag. `from` and
// `to` are { x, y } in viewport pixels (take them from getBoundingClientRect).
// The steps come at a person's pace, two frames apart: the grid follows the pointer through
// Elm subscriptions installed on the render after the press. Sent back to back, the moves and
// the release could reach a slow machine (GitHub's runners) before that render, and the drag
// was read as a click (the details opened) or stopped short.
export async function drag(page, from, to, steps = 8) {
  // Two frames, capped: a headless page may hold requestAnimationFrame back.
  const frames = () => page.evaluate('new Promise(r => { setTimeout(r, 250); requestAnimationFrame(() => requestAnimationFrame(r)); })');
  const at = (type, point, extra = {}) => page.send('Input.dispatchMouseEvent', { type, x: point.x, y: point.y, button: 'left', ...extra });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: from.x, y: from.y });
  await at('mousePressed', from, { clickCount: 1, buttons: 1 });
  await frames();
  for (let i = 1; i <= steps; i++) {
    await page.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: from.x + (to.x - from.x) * i / steps, y: from.y + (to.y - from.y) * i / steps, button: 'left', buttons: 1 });
    await frames();
  }
  await at('mouseReleased', to, { clickCount: 1, buttons: 0 });
  await frames();
}
