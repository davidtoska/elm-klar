import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
for (const [app, output] of [['calendar', 'main.js'], ['kitchen-sink', 'public/main.js'], ['realworld', 'public/main.js'], ['harbor', 'public/main.js']]) {
  const result = spawnSync(`elm make src/Main.elm --optimize --output=${output}`, { cwd: path.join(root, 'apps', app), stdio: 'inherit', shell: true, windowsHide: true });
  if (result.status !== 0) process.exit(result.status ?? 1);
}
