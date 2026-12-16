#!/usr/bin/env node
// Checks that every CSS class the Elm code uses has a rule in the stylesheet, so
// a renamed or misspelled class cannot silently lose its style.
//
//   node scripts/check-classes.mjs             check
//   node scripts/check-classes.mjs --update    rewrite scripts/class-hooks.txt
//
// Elm: string literals that start with "klar-" (a literal that ends in "-" or "_" is
// a prefix completed at run time, e.g. "klar-button--" ++ look). A prefix completed by
// Internal.sizeSuffix, toneSuffix or densitySuffix stands for every member of the set
// but its default (md, neutral, normal), and each of them needs a rule.
// CSS: class selectors in the stylesheet modules, src/Klar/Internal/Css/*.elm.
//
// Some classes are only hooks: the markup has them but nothing is styled with them.
// They are listed in scripts/class-hooks.txt and are not reported; so are the known
// gaps of the sets, in a section of their own.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

function walk(dir, ext) {
  const out = [];
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, entry.name);
    if (entry.isDirectory()) out.push(...walk(p, ext));
    else if (entry.name.endsWith(ext)) out.push(p);
  }
  return out;
}

const cssClasses = new Set();
// A class that is the whole selector of a top-level rule belongs to one group: two groups
// that both style `.klar-x` on its own are two components that picked the same name, and
// the later group silently restyles the earlier one (as `.klar-mark` once turned every
// search highlight into a colour dot).
const bareRules = new Map(); // class -> set of stylesheet files
for (const file of walk(path.join(root, 'src', 'Klar', 'Internal', 'Css'), '.elm')) {
  // The CSS is the text of the string literals; the Elm comments and code between them are not.
  const text = fs.readFileSync(file, 'utf8').split('"""').filter((_, i) => i % 2 === 1).join('\n').replace(/\/\*[\s\S]*?\*\//g, '');
  for (const m of text.matchAll(/\.(klar-[a-zA-Z0-9_-]+)/g)) cssClasses.add(m[1]);
  let depth = 0;
  let selector = '';
  for (const char of text) {
    if (char === '{') {
      if (depth === 0 && !selector.trim().startsWith('@')) {
        for (const part of selector.split(',').map((s) => s.trim())) {
          if (!/^\.klar-[a-zA-Z0-9_-]+$/.test(part)) continue;
          if (!bareRules.has(part)) bareRules.set(part, new Set());
          bareRules.get(part).add(path.basename(file));
        }
      }
      depth += 1;
      selector = '';
    } else if (char === '}') {
      depth = Math.max(0, depth - 1);
      selector = '';
    } else if (char === ';' && depth === 0) {
      selector = '';
    } else {
      selector += char;
    }
  }
}
const sharedNames = [...bareRules].filter(([, files]) => files.size > 1);
if (sharedNames.length > 0) {
  console.log(`${sharedNames.length} class(es) styled on their own in two stylesheet groups:`);
  for (const [name, files] of sharedNames) console.log(`  - ${name}: ${[...files].join(', ')}`);
  console.log('Give one of the two components another class name.');
  process.exit(1);
}

// A prefix completed by one of the suffix functions of Klar.Internal stands for every
// class of the set, so each of them needs a rule: "klar-check--" ++ Internal.sizeSuffix size
// is klar-check--sm and klar-check--lg. The default of a set (md, neutral, normal) is the
// look of the base class and needs no rule of its own.
const suffixSets = {
  sizeSuffix: ['sm', 'lg'],
  toneSuffix: ['primary', 'info', 'success', 'warning', 'danger'],
  densitySuffix: ['compact', 'comfortable'],
};

const used = new Map(); // class or prefix -> first location
const prefixes = new Map();
const expanded = new Map(); // class -> { where, prefix, set }
for (const file of walk(path.join(root, 'src'), '.elm')) {
  if (file.endsWith(path.join('Internal', 'Css.elm')) || file.includes(path.join('Internal', 'Css') + path.sep)) continue;
  const source = fs.readFileSync(file, 'utf8');
  for (const m of source.matchAll(/"(klar-[a-zA-Z0-9_-]*[-_])"\s*\+\+\s*\(?\s*(?:Internal\.)?(sizeSuffix|toneSuffix|densitySuffix)\b/g)) {
    const where = `${path.relative(root, file)}:${source.slice(0, m.index).split('\n').length}`;
    for (const suffix of suffixSets[m[2]]) {
      const name = m[1] + suffix;
      if (!expanded.has(name)) expanded.set(name, { where, prefix: m[1], set: m[2] });
    }
  }
  const lines = source.split('\n');
  lines.forEach((line, index) => {
    if (/^\s*--/.test(line)) return;
    for (const literal of line.matchAll(/"([^"\\]*klar-[^"\\]*)"/g)) {
      for (const word of literal[1].split(/\s+/)) {
        if (!word.startsWith('klar-')) continue;
        const where = `${path.relative(root, file)}:${index + 1}`;
        if (word.endsWith('-') || word.endsWith('_')) {
          if (!prefixes.has(word)) prefixes.set(word, where);
        } else if (/^klar-[a-zA-Z0-9_-]+$/.test(word) && !used.has(word)) used.set(word, where);
      }
    }
  });
}

const hooksFile = path.join(root, 'scripts', 'class-hooks.txt');
const hooks = new Set(
  fs.existsSync(hooksFile)
    ? fs.readFileSync(hooksFile, 'utf8').split('\n').map((l) => l.trim()).filter((l) => l && !l.startsWith('#'))
    : [],
);

const missing = [];
for (const [name, where] of used) if (!cssClasses.has(name)) missing.push({ name, where });
for (const [prefix, where] of prefixes) {
  if (![...cssClasses].some((c) => c.startsWith(prefix))) missing.push({ name: prefix, where });
}
for (const [name, { where, set }] of expanded) {
  if (!cssClasses.has(name) && !missing.some((m) => m.name === name)) missing.push({ name, where: `${where} (${set})`, fromSet: true });
}

if (process.argv.includes('--update')) {
  const names = missing.filter((m) => !m.fromSet).map((m) => m.name).sort();
  const gaps = missing.filter((m) => m.fromSet).map((m) => m.name).sort();
  fs.writeFileSync(
    hooksFile,
    '# CSS classes that the Elm code puts on elements but that have no rule of their own.\n' +
      '# They are hooks (structure, tests, future styling). Generated by: node scripts/check-classes.mjs --update\n' +
      names.join('\n') +
      '\n' +
      (gaps.length > 0
        ? '# Known gaps: a size, tone or density that the Elm code can emit (Internal.sizeSuffix,\n' +
          '# toneSuffix, densitySuffix) and that has no rule, so it looks like the default.\n' +
          '# Write the rule, then delete the line.\n' +
          gaps.join('\n') +
          '\n'
        : ''),
  );
  console.log(`wrote ${names.length} hooks and ${gaps.length} known gaps to scripts/class-hooks.txt`);
  process.exit(0);
}

const problems = missing.filter((m) => !hooks.has(m.name));
const stale = [...hooks].filter(
  (h) => cssClasses.has(h) || (!used.has(h) && !prefixes.has(h) && !expanded.has(h)),
);

if (problems.length > 0) {
  console.log(`${problems.length} class(es) without a CSS rule:`);
  for (const p of problems) console.log(`  - ${p.where}: ${p.name}`);
  console.log('Add the rule, or (if it is only a hook) run: node scripts/check-classes.mjs --update');
  process.exit(1);
}
if (stale.length > 0) console.log(`note: ${stale.length} entr${stale.length === 1 ? 'y' : 'ies'} in class-hooks.txt no longer needed: ${stale.join(', ')}`);
console.log(`classes: ok (${used.size} classes and ${prefixes.size} prefixes used, ${cssClasses.size} in the stylesheet, ${hooks.size} hooks)`);
