// Starts Pulse for a browser file: the Go server is built once per test process into a temp directory,
// then started on port 0 with the small seed and a fixed clock (COMMON 4.1, until the shared test kit
// exists). Helpers of the kit's interface (byRole, click, fill, see, signIn, api) are at the top of
// browser.test.mjs and move to apps/testkit when the orchestrator writes it.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';
import { runGo } from '../../../scripts/lib/go.mjs';

export const appDir = fileURLToPath(new URL('..', import.meta.url));
// The fixed moment of every Pulse browser file (plan 9): the same as the Go tests' clock.
export const clock = '2026-12-13T12:00:00Z';

let built;
function build() {
  if (built) return built;
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-pulse-bin-'));
  const binary = path.join(dir, process.platform === 'win32' ? 'pulse.exe' : 'pulse');
  const result = runGo(['build', '-o', binary, './server'], { cwd: appDir, encoding: 'utf8' });
  if (result.status !== 0) throw Error(result.stderr || result.stdout || 'Pulse build failed.');
  built = { dir, binary };
  return built;
}

function removeUnderTmp(target) {
  const resolved = path.resolve(target);
  if (path.dirname(resolved) !== path.resolve(os.tmpdir()) || !path.basename(resolved).startsWith('klar-pulse-')) throw Error('Unexpected temporary directory.');
  fs.rmSync(resolved, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 });
}

// args: extra flags; with { clock: null } the server runs on the wall clock (use it with --simulate).
export async function startPulse({ args = [], fixedClock = clock } = {}) {
  const { dir, binary } = build();
  const data = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-pulse-db-'));
  const flags = ['--demo', '--port', '0', '--seed-size', 'small', '--db', path.join(data, 'pulse.sqlite'), '--public', path.join(appDir, 'public')];
  if (fixedClock) flags.push('--clock', fixedClock);
  const child = spawn(binary, [...flags, ...args], { cwd: appDir, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stderr.on('data', chunk => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`Pulse startup timed out: ${output}`)); }, 90000);
    child.on('error', error => { clearTimeout(deadline); reject(error); });
    child.on('exit', code => { clearTimeout(deadline); reject(Error(`Pulse exited ${code}: ${output}`)); });
    child.stdout.on('data', chunk => {
      output += chunk;
      const match = /Pulse ready at (http:\/\/\S+)/.exec(output);
      if (match) { clearTimeout(deadline); resolve(match[1]); }
    });
  });
  return {
    url,
    db: path.join(data, 'pulse.sqlite'),
    async close() {
      if (child.exitCode === null) { const exited = once(child, 'exit'); child.kill(); await exited; }
      try { removeUnderTmp(data); } catch (error) { console.warn(`Could not remove ${data}: ${error.message}`); }
    },
  };
}

export function removeBuild() {
  if (!built) return;
  try { removeUnderTmp(built.dir); } catch (error) { console.warn(`Could not remove ${built.dir}: ${error.message}`); }
  built = undefined;
}
