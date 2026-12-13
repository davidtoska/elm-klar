// Runs one command over every application listed in apps/apps.json, so a new app
// touches only apps/**.
//
//   node scripts/apps/run.mjs build          elm make --optimize for each app
//   node scripts/apps/run.mjs lint           klar-lint on each app's Elm sources
//   node scripts/apps/run.mjs format         elm-format --yes on each app's Elm directories
//   node scripts/apps/run.mjs check-format   elm-format --validate on the same directories
//   node scripts/apps/run.mjs verify         npm run <verify> in each app that has one
//   node scripts/apps/run.mjs install        npm ci in each app marked npmCi (CI)
//   node scripts/apps/run.mjs test-browser <library test files...>
//                                            node --test over those files and every app's browserTests
import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';
import { spawnSync } from 'node:child_process';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..', '..');
const registry = JSON.parse(fs.readFileSync(path.join(root, 'apps', 'apps.json'), 'utf8'));
const apps = registry.apps;
const [command, ...rest] = process.argv.slice(2);

function run(line, cwd = root) {
  const result = spawnSync(line, { cwd, stdio: 'inherit', shell: true, windowsHide: true });
  if (result.status !== 0) process.exit(result.status ?? 1);
}

function appDir(app) {
  return path.join(root, 'apps', app.name);
}

function appPaths(app, key) {
  return (app[key] ?? []).map((dir) => `apps/${app.name}/${dir}/`);
}

const commands = {
  build() {
    for (const app of apps) {
      run(`elm make ${app.elm.entry} --optimize --output=${app.elm.output}`, appDir(app));
    }
  },
  lint() {
    for (const app of apps) {
      for (const dir of appPaths(app, 'lint')) run(`node scripts/klar-lint.mjs ${dir.replace(/\/$/, '')}`);
    }
  },
  format() {
    run(`elm-format --yes ${apps.flatMap((app) => appPaths(app, 'format')).join(' ')}`);
  },
  'check-format'() {
    run(`elm-format --validate ${apps.flatMap((app) => appPaths(app, 'format')).join(' ')}`);
  },
  verify() {
    for (const app of apps) {
      if (app.verify) run(`npm --prefix apps/${app.name} run ${app.verify}`);
    }
  },
  install() {
    for (const app of apps) {
      if (app.npmCi) run(`npm --prefix apps/${app.name} ci`);
    }
  },
  'test-browser'() {
    const files = [...rest, ...apps.flatMap((app) => app.browserTests ?? [])];
    run(`"${process.execPath}" --test --test-concurrency=2 ${files.join(' ')}`);
  },
};

if (!commands[command]) {
  console.error(`Usage: node scripts/apps/run.mjs <${Object.keys(commands).join('|')}>`);
  process.exit(2);
}
commands[command]();
