import { runGo } from '../../../scripts/lib/go.mjs';
import { fileURLToPath } from 'node:url';
import { rmSync } from 'node:fs';

const cwd = fileURLToPath(new URL('..', import.meta.url));
const testing = process.argv.includes('--test');
const reset = process.argv.includes('--reset-demo');
const rest = process.argv.slice(2).filter((a) => a !== '--reset-demo');

// --reset-demo deletes the demo database (data/tracker.sqlite and its -wal and -shm files) so that
// the next start seeds it again; the server asks for it when the seed version of the code changed.
if (reset) {
  for (const suffix of ['', '-wal', '-shm']) {
    rmSync(`${cwd}data/tracker.sqlite${suffix}`, { force: true });
  }
  console.log('Deleted data/tracker.sqlite; the demo company is seeded again on start.');
}
const result = runGo(testing ? ['test', './server', '-count=1'] : ['run', './server', '--public', 'public', '--demo', '--simulate', ...rest], { cwd, stdio: 'inherit' });
process.exitCode = result.status ?? 1;
