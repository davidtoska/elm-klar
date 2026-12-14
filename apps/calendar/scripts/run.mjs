import { runGo } from '../../../scripts/lib/go.mjs';
import { fileURLToPath } from 'node:url';

// `node scripts/run.mjs [flags]` serves the demo company on port 8080 from the app root
// (index.html and main.js live there; `npm run build` writes main.js). Use --addr
// 127.0.0.1:0 for a free port and a fresh --db with --clock.
// `node scripts/run.mjs --test` runs the Go tests (short mode: no full-seed tests).
const cwd = fileURLToPath(new URL('..', import.meta.url));
const testing = process.argv.includes('--test');
const result = runGo(
  testing ? ['test', './server', '-short', '-count=1'] : ['run', './server', '--demo', '--assets', cwd, ...process.argv.slice(2)],
  { cwd, stdio: 'inherit' },
);
process.exitCode = result.status ?? 1;
