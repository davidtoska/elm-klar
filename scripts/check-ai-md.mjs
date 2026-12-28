#!/usr/bin/env node
// Checks the hand-written AI entry points.
//
//   node scripts/check-ai-md.mjs
//
// Keep AI.md short and check local links in the hand-written guides.
// The generated index owns module coverage. Complete consumers live in
// apps/ and are compiled by build-apps.mjs; any complete
// Markdown programs are compiled by check-ai-names.mjs.
//
// It is part of `npm run check:ai-docs`, next to the staleness check of the generated files.

import fs from 'node:fs';
import path from 'node:path';
import { root } from './lib/klar-docs.mjs';

const problems = [];
const aiFile = path.join(root, 'AI.md');
if (!fs.existsSync(aiFile)) {
  console.log('AI.md: missing');
  process.exit(1);
}
const ai = fs.readFileSync(aiFile, 'utf8');
const lineCount = ai.split('\n').length - 1;
if (lineCount > 150) problems.push(`AI.md has ${lineCount} lines; keep the entry point within 150`);

function checkLinks(file) {
  const text = fs.readFileSync(path.join(root, file), 'utf8')
    .replace(/```[\s\S]*?```/g, '')
    .replace(/`[^`\n]+`/g, '');
  const links = [...text.matchAll(/\]\(([^)#\s]+)(?:#[^)]*)?\)/g)].map((m) => m[1]);
  for (const link of links) {
    if (/^https?:/.test(link)) continue;
    if (!fs.existsSync(path.resolve(root, path.dirname(file), link))) problems.push(`${file}: the link ${link} points at nothing`);
  }
}
const guides = ['AI.md', 'README.md', 'AGENTS.md', 'CLAUDE.md', 'ROADMAP.md', 'CHANGELOG.md', 'website/README.md', 'website/HTTP.md', 'apps/README.md', 'apps/calendar/README.md', 'apps/kitchen-sink/README.md', 'apps/realworld/README.md', 'apps/realworld/FINDINGS.md'];
for (const file of guides) checkLinks(file);

// A "Real:" paragraph of the recipes names code in the file it links to: `Name` in
// [file](path), or [file](path) (`Name`, ...). A name that has moved sends the reader to a file
// where it is not, so every word of such a name must occur in that file.
let pointers = 0;
function checkRealPointers(file) {
  const text = fs.readFileSync(path.join(root, file), 'utf8');
  for (const [paragraph] of text.matchAll(/^Real:[\s\S]*?(?=\n\s*\n|$(?![\s\S]))/gm)) {
    const links = [...paragraph.matchAll(/\]\(([^)#\s]+)\)/g)].map((m) => ({ target: m[1], from: paragraph.lastIndexOf('[', m.index), to: m.index + m[0].length }));
    for (const link of links) {
      if (!fs.existsSync(path.resolve(root, path.dirname(file), link.target))) problems.push(`${file}: the link ${link.target} points at nothing`);
    }
    for (const span of paragraph.matchAll(/`([^`]+)`/g)) {
      const name = span[1];
      if (/\/|\.(elm|go|mjs|md)$/.test(name)) continue; // a file, not a name in one
      const before = links.filter((link) => link.to <= span.index).at(-1);
      const inItsParentheses = before && /^\s*\((?:[^()]|\([^()]*\))*$/.test(paragraph.slice(before.to, span.index));
      const link = inItsParentheses ? before : links.find((candidate) => candidate.from > span.index);
      if (!link || !/\.(elm|go|js|mjs)$/.test(link.target)) continue;
      const source = path.resolve(root, path.dirname(file), link.target);
      if (!fs.existsSync(source)) continue;
      const code = fs.readFileSync(source, 'utf8');
      pointers += 1;
      const missing = (name.match(/[A-Za-z](?:[\w-]*\w)?/g) ?? []).filter((word) => word.length > 2 && !new RegExp(`(?<!\\w)${word}(?!\\w)`).test(code));
      if (missing.length > 0) problems.push(`${file}: "Real:" says that \`${name}\` is in ${link.target}, which has no ${missing.join(', ')}`);
    }
  }
}
checkRealPointers('website/RECIPES.md');

if (problems.length > 0) {
  console.log(`AI.md: ${problems.length} problem(s)`);
  for (const p of problems) console.log('  - ' + p.split('\n').join('\n    '));
  process.exit(1);
}
console.log(`Guides: ok (AI.md: ${lineCount} lines; local links resolve in ${guides.length} guides; ${pointers} names of the recipes are where they say)`);
