#!/usr/bin/env node
// Attributes the bytes of an `elm make --optimize` main.js to Elm modules, so a size
// regression can be traced to the module that grew.
//
//   node scripts/measure-bundle.mjs <main.js>                 top 20 modules and the groups
//   node scripts/measure-bundle.mjs <main.js> --top 40        top 40 modules
//   node scripts/measure-bundle.mjs <main.js> --json          everything, as JSON
//   node scripts/measure-bundle.mjs <main.js> --strings       also the bytes in string literals
//   node scripts/measure-bundle.mjs <main.js> --css           the stylesheet text: comments,
//                                                             line breaks, indentation
//
// Elm names every top-level value `$author$package$Module$Path$name` (an application's own
// modules and source-directory packages are `$author$project$...`, an installed package
// is e.g. `$davidtoska$elm_klar$...` or `$elm$core$...`). Each top-level `var` runs to the
// next declaration; its bytes go to the module of its name. Kernel code (`_List_Nil`, `F2`, ...)
// and the wrapper go to "(kernel)". Groups: Klar.Internal.Css.*, Klar.Internal.*, Klar.*
// (each Klar.X with its submodules), elm/*, and the application.
//
// No dependencies; reads the file once.

import fs from 'node:fs';

const args = process.argv.slice(2);
const file = args.find((a) => !a.startsWith('--') && !/^\d+$/.test(a));
if (!file) {
  console.error('usage: node scripts/measure-bundle.mjs <main.js> [--top N] [--json] [--strings] [--css]');
  process.exit(2);
}
const topIndex = args.indexOf('--top');
const top = topIndex >= 0 ? Number(args[topIndex + 1]) || 20 : 20;
const asJson = args.includes('--json');
const withStrings = args.includes('--strings');
const withCss = args.includes('--css');
const css = { literal: 0, comments: 0, newlines: 0, indent: 0 };

const src = fs.readFileSync(file, 'utf8');
const total = Buffer.byteLength(src, 'utf8');

// Top-level declarations: `var NAME =` or a kernel `function NAME(` at the start of a
// line (Elm emits one per line, kernel code interleaved with the compiled modules).
const decl = /^(?:var (\$[A-Za-z0-9_$]+|_[A-Za-z0-9_]+|[A-Z][A-Za-z0-9]*) =|function ([A-Za-z0-9_$]+)\()/gm;
const starts = [];
for (const m of src.matchAll(decl)) starts.push({ index: m.index, name: m[1] || m[2] });

function moduleOf(name) {
  if (!name.startsWith('$')) return '(kernel)';
  const parts = name.slice(1).split('$');
  // author, package, Module..., value
  if (parts.length < 4) return '(kernel)';
  const pkg = parts[0] + '/' + parts[1];
  const mod = parts.slice(2, -1).join('.');
  if (pkg === 'author/project' || pkg === 'davidtoska/elm_klar') return mod;
  return pkg + ':' + mod;
}

const bytes = new Map();
const strBytes = new Map();
const add = (map, key, n) => map.set(key, (map.get(key) || 0) + n);
const stringLiteral = /'(?:[^'\\\n]|\\.)*'|"(?:[^"\\\n]|\\.)*"/g;

add(bytes, '(kernel)', Buffer.byteLength(src.slice(0, starts.length ? starts[0].index : src.length)));
for (let i = 0; i < starts.length; i += 1) {
  const end = i + 1 < starts.length ? starts[i + 1].index : src.length;
  const chunk = src.slice(starts[i].index, end);
  const mod = moduleOf(starts[i].name);
  add(bytes, mod, Buffer.byteLength(chunk, 'utf8'));
  if (withStrings) {
    let s = 0;
    for (const m of chunk.matchAll(stringLiteral)) s += m[0].length;
    add(strBytes, mod, s);
  }
  if (withCss && mod.startsWith('Klar.Internal.Css')) {
    for (const m of chunk.matchAll(stringLiteral)) {
      const raw = m[0];
      css.literal += raw.length;
      for (const c of raw.matchAll(/\/\*[\s\S]*?\*\//g)) css.comments += c[0].length;
      const noComments = raw.replace(/\/\*[\s\S]*?\*\//g, '');
      for (const c of noComments.matchAll(/(?:\\n|\\u000A)( *)/g)) {
        css.newlines += c[0].length - c[1].length;
        css.indent += c[1].length;
      }
    }
  }
}

function groupOf(mod) {
  if (mod === '(kernel)') return '(kernel)';
  if (mod.includes(':')) return mod.split(':')[0];
  if (mod.startsWith('Klar.Internal.Css')) return 'Klar.Internal.Css.*';
  if (mod.startsWith('Klar.Internal.')) return 'Klar.Internal.* (not Css)';
  if (mod === 'Klar' || mod.startsWith('Klar.')) return 'Klar.' + (mod.split('.')[1] || '') + (mod === 'Klar' ? '(root)' : '*');
  return '(application)';
}

const groups = new Map();
for (const [mod, n] of bytes) add(groups, groupOf(mod), n);
let klar = 0;
for (const [mod, n] of bytes) if (mod === 'Klar' || mod.startsWith('Klar.')) klar += n;

const sorted = (map) => [...map].sort((a, b) => b[1] - a[1]);
const kb = (n) => (n / 1024).toFixed(1).padStart(8) + ' KB';
const pct = (n) => ((100 * n) / total).toFixed(1).padStart(5) + ' %';

if (asJson) {
  console.log(
    JSON.stringify(
      {
        file,
        total,
        klar,
        modules: Object.fromEntries(sorted(bytes)),
        groups: Object.fromEntries(sorted(groups)),
        strings: withStrings ? Object.fromEntries(sorted(strBytes)) : undefined,
      },
      null,
      2
    )
  );
} else {
  console.log(`${file}: ${kb(total)} total, Klar ${kb(klar)} (${pct(klar).trim()})`);
  console.log(`\nTop ${top} modules${withStrings ? ' (bytes, of which in string literals)' : ''}:`);
  for (const [mod, n] of sorted(bytes).slice(0, top)) {
    const s = withStrings ? '  strings ' + kb(strBytes.get(mod) || 0) : '';
    console.log(`${kb(n)} ${pct(n)}  ${mod}${s}`);
  }
  console.log('\nGroups:');
  for (const [g, n] of sorted(groups)) console.log(`${kb(n)} ${pct(n)}  ${g}`);
}
if (withCss && !asJson) {
  console.log('\nString literals of Klar.Internal.Css.* (as escaped in the JS):');
  console.log(`${kb(css.literal)}  all`);
  console.log(`${kb(css.comments)}  /* comments */`);
  console.log(`${kb(css.newlines)}  line breaks outside comments (Elm writes \\u000A, 6 bytes each)`);
  console.log(`${kb(css.indent)}  indentation after those line breaks`);
}
