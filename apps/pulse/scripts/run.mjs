import { runGo } from '../../../scripts/lib/go.mjs';
import { fileURLToPath } from 'node:url';

const cwd = fileURLToPath(new URL('..', import.meta.url));
const testing = process.argv.includes('--test');
const args = testing ? ['test', './server', '-short', '-count=1'] : ['run', './server', '--demo', '--simulate', '--public', 'public', ...process.argv.slice(2)];
const result = runGo(args, { cwd, stdio: 'inherit' });
process.exitCode = result.status ?? 1;
