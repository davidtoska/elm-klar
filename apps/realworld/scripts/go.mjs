import { fileURLToPath } from 'node:url';
import { runGo } from '../../../scripts/lib/go.mjs';
const result = runGo(process.argv.slice(2), { cwd: fileURLToPath(new URL('../', import.meta.url)), stdio: 'inherit' });
process.exitCode = result.status ?? 1;
