#!/usr/bin/env node
// The website and standalone applications use only the public package API.
//
//   node scripts/check-consumer-imports.mjs

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const outline = JSON.parse(fs.readFileSync(path.join(root, 'elm.json'), 'utf8'));
const exposed = new Set(
  Array.isArray(outline['exposed-modules']) ? outline['exposed-modules'] : Object.values(outline['exposed-modules']).flat(),
);

function walk(dir) {
  const out = [];
  if (!fs.existsSync(dir)) return out;
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, entry.name);
    if (entry.isDirectory()) out.push(...walk(p));
    else if (entry.name.endsWith('.elm')) out.push(p);
  }
  return out;
}

// Modules the website shows before they are exposed (a preview of work in progress, see
// .autobuild/DECISIONS.md, run 13). Only the website may import them, never an application.
// Remove a module here when elm.json exposes it.
const preview = new Set([]);
const websiteSrc = path.join(root, 'website', 'src');

const appsManifest = JSON.parse(fs.readFileSync(path.join(root, 'apps', 'apps.json'), 'utf8'));
const appDirs = appsManifest.apps.map(app => `apps/${app.name}/src`);
const problems = [];
for (const file of ['website/src', ...appDirs].flatMap(dir => walk(path.join(root, dir)))) {
  const text = fs.readFileSync(file, 'utf8');
  const lines = text.split('\n');
  lines.forEach((line, index) => {
    const m = /^import\s+(Klar(?:\.[A-Z]\w*)*)\b/.exec(line);
    if (m && !exposed.has(m[1]) && !(preview.has(m[1]) && file.startsWith(websiteSrc))) {
      problems.push(`${path.relative(root, file)}:${index + 1}: imports ${m[1]}, which the package does not expose`);
    }
  });
}

if (problems.length > 0) {
  console.log(problems.join('\n'));
  process.exit(1);
}
console.log('Consumer imports: ok (website and all apps use only exposed modules)');
