import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';
import { runGo } from '../../../scripts/lib/go.mjs';

export const appDir = fileURLToPath(new URL('..', import.meta.url));

export async function startHarbor({ db, port = 0 } = {}) {
  const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-harbor-'));
  const binary = path.join(temporary, process.platform === 'win32' ? 'harbor.exe' : 'harbor');
  const build = runGo(['build', '-o', binary, './server'], { cwd: appDir, encoding: 'utf8' });
  if (build.status !== 0) throw Error(build.stderr || build.stdout || 'Harbor build failed.');
  const child = spawn(binary, ['--demo', '--addr', `127.0.0.1:${port}`, '--db', db || path.join(temporary, 'harbor.sqlite'), '--public', path.join(appDir, 'public')], { cwd: appDir, stdio: ['ignore', 'pipe', 'pipe'], windowsHide: true });
  let output = '';
  child.stdout.on('data', chunk => { output += chunk; });
  child.stderr.on('data', chunk => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`Harbor startup timed out: ${output}`)); }, 90000);
    child.on('error', error => { clearTimeout(deadline); reject(error); });
    child.on('exit', code => { clearTimeout(deadline); reject(Error(`Harbor exited ${code}: ${output}`)); });
    child.stdout.on('data', () => { const match = /Harbor ready at (http:\/\/[^\s]+)/.exec(output); if (match) { clearTimeout(deadline); resolve(match[1]); } });
  });
  return {
    url,
    async close() {
      if (child.exitCode === null) { const exited = once(child, 'exit'); child.kill(); await exited; }
      const resolved = path.resolve(temporary);
      if (path.dirname(resolved) !== path.resolve(os.tmpdir()) || !path.basename(resolved).startsWith('klar-harbor-')) throw Error('Unexpected temporary directory.');
      fs.rmSync(resolved, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 });
    },
  };
}
