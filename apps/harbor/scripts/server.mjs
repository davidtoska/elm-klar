// Test helper: builds the server once per process and starts one per call on port 0.
// The build is asynchronous (a synchronous spawn would freeze the event loop and every test
// timeout with it) and is killed after 8 minutes; a cold Go cache compiles SQLite slowly.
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

function build() {
  if (built) return built;
  built = (async () => {
    const dir = builtDir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-harbor-'));
    const binary = path.join(dir, process.platform === 'win32' ? 'harbor.exe' : 'harbor');
    const executable = process.env.KLAR_GO || (fs.existsSync(goBundled) ? goBundled : 'go');
    const child = spawn(executable, ['build', '-o', binary, './server'], { cwd: appDir, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
    let output = '';
    child.stdout.on('data', chunk => { output += chunk; });
    child.stderr.on('data', chunk => { output += chunk; });
    const timer = setTimeout(() => child.kill(), 480000);
    const [code] = await once(child, 'exit');
    clearTimeout(timer);
    if (code !== 0) throw Error(output || 'Harbor build failed or timed out.');
    return { dir, binary };
  })();
  return built;
}

function removeTemporary(dir) {
  const resolved = path.resolve(dir);
  if (path.dirname(resolved) !== path.resolve(os.tmpdir()) || !path.basename(resolved).startsWith('klar-harbor-')) return;
  try { fs.rmSync(resolved, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 }); } catch { /* never fail a test on cleanup */ }
}

process.on('exit', () => { if (builtDir) removeTemporary(builtDir); });

// Starts the server on port 0 (--addr until H2 adds --port) with a database in a temporary directory.
export async function startHarbor({ db, args = [] } = {}) {
  const { binary } = await build();
  const work = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-harbor-'));
  const child = spawn(binary, ['--demo', '--addr', '127.0.0.1:0', '--db', db || path.join(work, 'harbor.sqlite'), '--public', path.join(appDir, 'public'), ...args], { cwd: appDir, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stderr.on('data', chunk => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`Harbor startup timed out: ${output}`)); }, 90000);
    child.on('error', error => { clearTimeout(deadline); reject(error); });
    child.on('exit', code => { clearTimeout(deadline); reject(Error(`Harbor exited ${code}: ${output}`)); });
    child.stdout.on('data', chunk => {
      output += chunk;
      const match = /Harbor ready at (http:\/\/\S+)/.exec(output);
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
