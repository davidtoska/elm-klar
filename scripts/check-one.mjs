#!/usr/bin/env node
// Fast iteration loop for a single Klar component:
//   npm run check:one -- <Component> [--browser] [--fix]
//
// Example:
//   npm run check:one -- Print --browser
//   npm run check:one -- Form.Dialog

import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { elmFormatBinary } from './lib/elm-format.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const args = process.argv.slice(2);
const flags = new Set(args.filter((a) => a.startsWith('--')));
const target = args.find((a) => !a.startsWith('--'));
if (!target) {
  console.error('Usage: npm run check:one -- <Component> [--browser] [--fix]');
  process.exit(2);
}

const clean = target.replace(/^Klar\./, '').replace(/\.elm$/, '');
const relPath = clean.replace(/\./g, '/');
const flat = clean.replace(/\./g, '');
const slug = clean.replace(/\./g, '-').toLowerCase();
const compact = flat.toLowerCase();

function run(cmd, cmdArgs, label) {
  console.log(`\n==> ${label}`);
  const res = spawnSync(cmd, cmdArgs, { cwd: root, stdio: 'inherit' });
  if (res.status !== 0) process.exit(res.status ?? 1);
}

// 1. Source files
const srcFiles = [];
const directSrc = path.join(root, 'src', 'Klar', `${relPath}.elm`);
if (fs.existsSync(directSrc)) srcFiles.push(path.relative(root, directSrc));
const subDir = path.join(root, 'src', 'Klar', relPath);
if (fs.existsSync(subDir) && fs.statSync(subDir).isDirectory()) {
  const walk = (d) => {
    for (const e of fs.readdirSync(d, { withFileTypes: true })) {
      const p = path.join(d, e.name);
      if (e.isDirectory()) walk(p);
      else if (e.name.endsWith('.elm')) srcFiles.push(path.relative(root, p));
    }
  };
  walk(subDir);
}
if (srcFiles.length === 0) {
  console.error(`No source files found for "${target}" (checked src/Klar/${relPath}.elm and src/Klar/${relPath}/).`);
  process.exit(1);
}

// 2. Test files
const testFiles = fs
  .readdirSync(path.join(root, 'tests'))
  .filter((f) => f.endsWith('.elm') && (f.toLowerCase().startsWith(compact) || f.toLowerCase().startsWith(slug)))
  .map((f) => path.join('tests', f));

// 3. Format check (or fix)
run(elmFormatBinary(), [flags.has('--fix') ? '--yes' : '--validate', ...srcFiles, ...testFiles], flags.has('--fix') ? 'elm-format --yes' : 'elm-format --validate');

// 4. CSS & class checks (fast)
run(process.execPath, ['scripts/gen-css.mjs', '--check'], 'check:css');
run(process.execPath, ['scripts/check-rules.mjs', '--strict'], 'check:rules');

// 5. Unit tests
if (testFiles.length > 0) {
  const elmTest = path.join(root, 'node_modules', '.bin', process.platform === 'win32' ? 'elm-test.cmd' : 'elm-test');
  run(elmTest, ['--workers', '2', ...testFiles], `elm-test (${testFiles.length} file(s))`);
} else {
  console.log(`\n(No matching unit test files found for ${target})`);
}

// 6. Optional browser tests
if (flags.has('--browser')) {
  const browserFiles = fs
    .readdirSync(path.join(root, 'scripts'))
    .filter((f) => f.endsWith('-browser.test.mjs') && (f.toLowerCase().includes(compact) || f.toLowerCase().includes(slug)))
    .map((f) => path.join('scripts', f));
  if (browserFiles.length > 0) {
    run(process.execPath, ['--test', ...browserFiles], `browser tests (${browserFiles.length} file(s))`);
  } else {
    console.log(`\n(No matching browser test files found for ${target})`);
  }
}

console.log(`\ncheck:one ${clean}: ok`);
