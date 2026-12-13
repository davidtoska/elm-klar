// Builds every application listed in apps/apps.json (scripts/serve-website.mjs calls this).
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const runner = fileURLToPath(new URL('./apps/run.mjs', import.meta.url));
const result = spawnSync(process.execPath, [runner, 'build'], { stdio: 'inherit', windowsHide: true });
process.exitCode = result.status ?? 1;
