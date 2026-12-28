#!/usr/bin/env node
// Builds the static Klar website and its generated human/machine documentation.
// Application builds are separate; publishing the website needs no Go toolchain.
//
//   node scripts/build-website.mjs              development build
//   node scripts/build-website.mjs --optimize   optimized build (for publishing the demo)

import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';
import { elmBinary } from './lib/elm-compiler.mjs';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const dir = path.join(root, 'website');
const optimize = process.argv.includes('--optimize');

for (const gen of ['generate-gallery-options.mjs', 'generate-blocks-source.mjs']) {
  const g = spawnSync(process.execPath, [path.join(root, 'scripts', gen)], { cwd: root, stdio: 'inherit' });
  if (g.status !== 0) process.exit(g.status ?? 1);
}

// Runtime copies of the generated reference, not another hand-written catalog.
// A plain HTML wrapper keeps the Markdown readable offline without a parser or CDN.
const referenceDir = path.join(dir, 'reference');
fs.mkdirSync(referenceDir, { recursive: true });
const referenceFiles = fs.readdirSync(path.join(root, 'ai/modules')).filter(file => /^Klar(?:\.[\w]+)*\.md$/.test(file));
const expectedReferences = new Set(referenceFiles.map(file => file.replace(/\.md$/, '.html')));
for (const file of fs.readdirSync(referenceDir)) {
  if (/^Klar(?:\.[\w]+)*\.html$/.test(file) && !expectedReferences.has(file)) fs.unlinkSync(path.join(referenceDir, file));
}
const escape = text => text.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');
for (const file of referenceFiles) {
  const title = file.slice(0, -3);
  const markdown = fs.readFileSync(path.join(root, 'ai/modules', file), 'utf8');
  fs.writeFileSync(path.join(referenceDir, file.replace(/\.md$/, '.html')), `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>${escape(title)} reference</title><style>:root{color-scheme:light dark}body{max-width:1000px;margin:24px auto;padding:0 16px}pre{white-space:pre-wrap;overflow-wrap:anywhere;font:14px/1.6 ui-monospace,monospace}</style><p>Generated from the public Elm documentation. Search this page with Ctrl+F.</p><pre>${escape(markdown)}</pre></html>\n`);
}

fs.writeFileSync(path.join(referenceDir, 'index.html'), `<!doctype html><html lang="en"><meta charset="utf-8"><title>Klar API reference</title><h1>Klar API reference</h1><ul>${referenceFiles.map(file => `<li><a href="${file.replace(/\.md$/, '.html')}">${escape(file.slice(0, -3))}</a></li>`).join('')}</ul></html>\n`);
// Keep application/source links usable when only the website is published.
const guide = fs.readFileSync(path.join(root, 'AI.md'), 'utf8')
  .replaceAll('](AGENTS.md)', '](https://github.com/davidtoska/elm-klar/blob/slim-v1/AGENTS.md)')
  .replace(/\]\((apps\/[^)]+)\)/g, '](https://github.com/davidtoska/elm-klar-apps/blob/main/$1)');
fs.writeFileSync(path.join(dir, 'AI.md'), guide);
fs.copyFileSync(path.join(root, 'ai/klar-index.json'), path.join(dir, 'klar-index.json'));
fs.cpSync(path.join(root, 'ai'), path.join(dir, 'ai'), { recursive: true });
const args = ['make', 'src/Main.elm', '--output=main.js', ...(optimize ? ['--optimize'] : [])];
const run = spawnSync(elmBinary(), args, { cwd: dir, stdio: 'inherit' });
if (run.status !== 0) process.exit(run.status ?? 1);
console.log('Built the Klar website.');
