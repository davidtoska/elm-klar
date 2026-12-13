// Build tooling only; all application HTTP and SQLite logic runs in Go.
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { fileURLToPath } from 'node:url';
import { runGo } from './go.mjs';

const directory = fileURLToPath(new URL('../../apps/realworld/', import.meta.url));
export async function startRealWorld({ db = process.env.KLAR_REALWORLD_DB || path.join(directory, 'data/realworld.sqlite') } = {}) {
  const temporary = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-realworld-build-'));
  const binary = path.join(temporary, process.platform === 'win32' ? 'app.exe' : 'app');
  let child;
  let closing;
  const close = () => closing ||= (async () => {
    if (child?.pid && child.exitCode === null && child.signalCode === null) {
      const exited = once(child, 'exit'); child.kill(); await exited;
    }
    fs.rmSync(binary, { force: true }); fs.rmdirSync(temporary);
  })();
  try {
    const result = runGo(['build', '-o', binary, './server'], { cwd: directory, encoding: 'utf8' });
    if (result.status !== 0) throw Error((result.stdout || '') + (result.stderr || 'RealWorld build failed.'));
    child = spawn(binary, ['--addr', '127.0.0.1:0', '--db', db, '--public', path.join(directory, 'public')], { cwd: directory, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe'] });
    const url = await new Promise((resolve, reject) => {
      let output = '';
      const timer = setTimeout(() => reject(Error('RealWorld startup timed out: ' + output)), 90000);
      const receive = chunk => {
        output += chunk;
        const match = /Klar RealWorld: (http:\/\/\S+)/.exec(output);
        if (match) { clearTimeout(timer); resolve(match[1]); }
      };
      child.stdout.on('data', receive); child.stderr.on('data', receive);
      child.once('error', error => { clearTimeout(timer); reject(error); });
      child.once('exit', code => { clearTimeout(timer); reject(Error(`RealWorld exited (${code}): ${output}`)); });
    });
    return { url, child, close };
  } catch (error) { await close(); throw error; }
}
