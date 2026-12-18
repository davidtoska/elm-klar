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
    const dir = builtDir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-saas-'));
    const binary = path.join(dir, process.platform === 'win32' ? 'saas.exe' : 'saas');
    const executable = process.env.KLAR_GO || (fs.existsSync(goBundled) ? goBundled : 'go');
    const child = spawn(executable, ['build', '-o', binary, './server'], { cwd: appDir, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
    let output = '';
    child.stdout.on('data', chunk => { output += chunk; });
    child.stderr.on('data', chunk => { output += chunk; });
    const timer = setTimeout(() => child.kill(), 480000);
    const [code] = await once(child, 'exit');
    clearTimeout(timer);
    if (code !== 0) throw Error(output || 'Klar SaaS build failed or timed out.');
    return { dir, binary };
  })();
  return built;
}

function removeTemporary(dir) {
  const resolved = path.resolve(dir);
  if (path.dirname(resolved) !== path.resolve(os.tmpdir()) || !path.basename(resolved).startsWith('klar-saas-')) return;
  try { fs.rmSync(resolved, { recursive: true, force: true, maxRetries: 10, retryDelay: 100 }); } catch { /* ignore */ }
}

process.on('exit', () => { if (builtDir) removeTemporary(builtDir); });

export async function startSaas({ dataDir, args = [] } = {}) {
  const { binary } = await build();
  const work = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-saas-'));
  const targetData = dataDir || path.join(work, 'data');
  const child = spawn(binary, ['--demo', '--addr', '127.0.0.1:0', '--data', targetData, '--public', path.join(appDir, 'public'), ...args], {
    cwd: appDir,
    stdio: ['ignore', 'pipe', 'pipe'],
    windowsHide: true,
  });
  let output = '';
  child.stderr.on('data', chunk => { output += chunk; });
  const url = await new Promise((resolve, reject) => {
    const deadline = setTimeout(() => { child.kill(); reject(Error(`Klar SaaS startup timed out: ${output}`)); }, 90000);
    child.on('error', error => { clearTimeout(deadline); reject(error); });
    child.on('exit', code => { clearTimeout(deadline); reject(Error(`Klar SaaS exited ${code}: ${output}`)); });
    child.stdout.on('data', chunk => {
      output += chunk;
      const match = /Klar SaaS ready at (http:\/\/\S+)/.exec(output);
      if (match) { clearTimeout(deadline); resolve(match[1]); }
    });
  });
  return {
    url,
    child,
    async close() {
      if (child.exitCode === null) { const exited = once(child, 'exit'); child.kill(); await exited; }
      removeTemporary(work);
    },
  };
}
