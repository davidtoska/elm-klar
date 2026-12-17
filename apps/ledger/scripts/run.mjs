import { runGo } from '../../../scripts/lib/go.mjs';
import { fileURLToPath } from 'node:url';

// `node scripts/run.mjs` serves the demo company on port 8801 (use --port 0 for a free port).
// `node scripts/run.mjs --test` runs the Go tests.
const cwd = fileURLToPath(new URL('..', import.meta.url));
const testing = process.argv.includes('--test');
const result = runGo(testing ? ['test', './server', '-count=1'] : ['run', './server', '--demo', '--simulate', ...process.argv.slice(2)], { cwd, stdio: 'inherit' });
process.exitCode = result.status ?? 1;
