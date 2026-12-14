import { runGo } from '../../../scripts/lib/go.mjs';
import { fileURLToPath } from 'node:url';

// `node scripts/run.mjs` serves the demo company on port 8808 (use --port 0 for a free port).
// `node scripts/run.mjs --test` runs the Go tests (the short run).
const cwd = fileURLToPath(new URL('..', import.meta.url));
const testing = process.argv.includes('--test');
const args = testing
  ? ['test', './server', '-short', '-count=1', '-timeout', '300s']
  : ['run', './server', '--demo', '--simulate', '--public', 'public', ...process.argv.slice(2)];
const result = runGo(args, { cwd, stdio: 'inherit' });
process.exitCode = result.status ?? 1;
