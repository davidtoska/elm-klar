import { runGo } from '../../../scripts/lib/go.mjs';
import { fileURLToPath } from 'node:url';

// Modes: --test (go test, the full seed included), --build (vet and compile the server;
// S1 has no Elm client, so this is the whole build until S2 adds src/Main.elm), or run.
const cwd = fileURLToPath(new URL('..', import.meta.url));
const run = (args) => runGo(args, { cwd, stdio: 'inherit' }).status ?? 1;
let status;
if (process.argv.includes('--test')) {
  status = run(['test', './server', '-count=1', '-timeout', '900s']);
} else if (process.argv.includes('--build')) {
  status = run(['vet', './server']) || run(['build', '-o', process.platform === 'win32' ? 'campus.exe' : 'campus', './server']);
} else {
  status = run(['run', './server', '--demo', ...process.argv.slice(2)]);
}
process.exitCode = status;
