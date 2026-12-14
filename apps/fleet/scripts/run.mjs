import { runGo } from '../../../scripts/lib/go.mjs';
import { fileURLToPath } from 'node:url';

const cwd = fileURLToPath(new URL('..', import.meta.url));
const testing = process.argv.includes('--test');
const result = runGo(
  testing ? ['test', './server', '-count=1'] : ['run', './server', '--demo', '--public', 'public', '--simulate', ...process.argv.slice(2)],
  { cwd, stdio: 'inherit' },
);
process.exitCode = result.status ?? 1;
