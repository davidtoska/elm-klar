// Fragments of the documentation examples, made compilable.
//
// An example in a doc comment is mostly not a whole program: it is one expression
// (`MultiSelect.view CategoriesMsg [ ... ] model.categories`), a branch of `update`
// (`CategoriesMsg inner -> ...`), or a few declarations that use the application's own names.
// This module cuts a block into chunks (separated by blank lines at column 0), wraps each chunk
// in a scratch module, and lets `check-doc-examples.mjs` compile all of them in one `elm make`.
//
// The names of the application that the chunk does not define are given stand-ins, so the
// compiler still checks every call of the library (arity, order, types of what is known):
//
//   model, fetchCities ...   `name : a` with the body `Debug.todo`: it fits wherever it is used
//   CategoriesMsg, OrderId   an unknown constructor in an expression becomes the same kind of
//                            value (`stub_CategoriesMsg : a`)
//   CustomerId.toString      a qualified name of a module that is not part of Klar, likewise
//   CategoryId (a type)      `type CategoryId = CategoryId_`
//   `CategoriesMsg inner ->` a branch head gets `type Scrut_N p0 = CategoriesMsg p0`, and the
//                            branch is wrapped in `case stub of`
//
// `Debug.todo` is fine here: the scratch modules are never run, and nothing of it reaches `src/`.

import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import { createRequire } from 'node:module';
import path from 'node:path';

const BUILTIN_CTORS = new Set(['Just', 'Nothing', 'Ok', 'Err', 'True', 'False', 'LT', 'EQ', 'GT', 'NotAsked', 'Loading', 'Loaded', 'Failed']);

// ---------------------------------------------------------------------- chunks

function isCommentOnly(lines) {
  return lines.every((l) => l.trim() === '' || /^\s*--/.test(l));
}

// Cuts a block at every blank line that is followed by a line in column 0 (other than the
// continuation of an expression, `else`, `in`, a closing bracket ...).
export function splitChunks(code) {
  const chunks = [];
  let cur = [];
  let prevBlank = false;
  const cont = /^(else|then|in|of|[)\]}|,])/;
  const flush = () => {
    while (cur.length > 0 && cur[cur.length - 1].trim() === '') cur.pop();
    if (cur.length > 0) chunks.push(cur);
    cur = [];
  };
  for (const l of code.split('\n')) {
    const blank = l.trim() === '';
    if (!blank && !/^\s/.test(l) && prevBlank && !cont.test(l) && !isCommentOnly(cur) && cur.length > 0) flush();
    cur.push(l);
    prevBlank = blank;
  }
  flush();
  return chunks;
}

const DECL = /^(type\s|port\s|[a-z_][\w']*\s*:|[a-z_][\w']*(\s+[^=]*)?=(\s|$))/;
const BRANCH = /^([A-Z][\w']*)((?:\s+.*?)?)\s*->\s*$/;

// 'comment' | 'decl' | 'branch' | 'expr'
export function chunkKind(lines) {
  const first = lines.find((l) => l.trim() !== '' && !/^\s/.test(l) && !/^--/.test(l) && !/^\{-/.test(l));
  if (!first) return 'comment';
  if (DECL.test(first)) return 'decl';
  if (BRANCH.test(first)) return 'branch';
  return 'expr';
}

// The arguments of a branch head, as patterns: `Foo (Just x) { a } _` -> 3 atoms.
function patternArity(args) {
  let depth = 0;
  let atoms = 0;
  let inAtom = false;
  for (const ch of args) {
    if ('([{'.includes(ch)) {
      if (depth === 0) atoms++;
      depth++;
      inAtom = true;
    } else if (')]}'.includes(ch)) depth--;
    else if (/\s/.test(ch) && depth === 0) inAtom = false;
    else if (depth === 0 && !inAtom) {
      atoms++;
      inAtom = true;
    }
  }
  return atoms;
}

function branchHeads(lines) {
  const heads = [];
  for (const l of lines) {
    const m = BRANCH.exec(l);
    if (m) heads.push({ name: m[1], arity: patternArity(m[2]) });
  }
  return heads;
}

// An expression chunk that lists several expressions one under the other (each starting in column 0)
// is several examples.
export function splitExpressions(lines) {
  const parts = [];
  let cur = [];
  let seenCode = false;
  for (const l of lines) {
    const starts = /^[A-Za-z_(\["{]/.test(l) && !/^(else|then|in|of)\b/.test(l);
    if (starts && seenCode) {
      parts.push(cur);
      cur = [];
      seenCode = false;
    }
    cur.push(l);
    if (starts) seenCode = true;
  }
  if (cur.length > 0) parts.push(cur);
  const qualified = (part) => part.find((l) => !/^\s*--/.test(l) && l.trim() !== '');
  return parts.every((p) => /^[A-Z]\w*\.[a-z]/.test(qualified(p) || '')) ? parts : [lines];
}

// `PeriodMsg DateRangePicker.Msg` on a line of its own lists a constructor of the application's Msg.
export function asConstructorDeclaration(lines, serial) {
  const code = lines.filter((l) => l.trim() !== '' && !/^\s*--/.test(l));
  if (code.length === 1 && /^[A-Z]\w*(\s+(\(.*\)|[A-Z][\w.]*|[a-z]\w*))+\s*$/.test(code[0]) && /\s[A-Z][\w.]*(\s|$)/.test(code[0])) {
    return [`type Listed_${serial} = ${code[0]}`];
  }
  return null;
}

const indent = (lines, n) => lines.map((l) => (l.trim() === '' ? '' : ' '.repeat(n) + l)).join('\n');

// ---------------------------------------------------------------------- source

// One scratch module: imports, stand-ins, the chunks. `render` fills `chunk.from` / `chunk.to`
// (1-based lines) so that an error can be given back to its chunk.
export function renderModule(mod) {
  const hasPort = mod.chunks.some((c) => !c.status && c.kind === 'decl' && c.lines.some((l) => /^port\s/.test(l)));
  const out = [`${hasPort ? 'port ' : ''}module ${mod.name} exposing (..)`, ''];
  out.push(...mod.imports, '');
  for (const [t, n] of mod.types) {
    const ps = Array.from({ length: n }, (_, k) => ' v' + k).join('');
    out.push(`type ${t}${ps} = ${t}_`, '');
  }
  for (const [name, text] of mod.stubs) {
    if (name.startsWith('Scrut_')) continue;
    out.push(`${name} : a`, `${name} =`, `    Debug.todo "${name}"`, '');
  }
  const live = mod.chunks.filter((c) => !c.status);
  live.forEach((c, i) => {
    c.from = out.length + 1;
    const id = `${mod.name}_${i}`;
    let text;
    if (c.kind === 'decl') text = c.lines.join('\n');
    else if (c.kind === 'expr') text = `example_${i} =\n${indent(c.lines, 4)}`;
    else {
      const heads = branchHeads(c.lines).filter((h) => !BUILTIN_CTORS.has(h.name));
      const prefix = [];
      let scrutType = 'a';
      const all = branchHeads(c.lines);
      if (heads.length > 0 && heads.length === all.length) {
        let n = 0;
        const ctors = [];
        for (const h of heads) {
          const ps = Array.from({ length: h.arity }, () => `p${n++}`);
          ctors.push(`${h.name}${ps.map((p) => ' ' + p).join('')}`);
        }
        ctors.push(`Other_${i}`);
        const params = Array.from({ length: n }, (_, k) => `p${k}`);
        prefix.push(`type Scrut_${i}${params.map((p) => ' ' + p).join('')}`, `    = ${ctors.join('\n    | ')}`, '');
        scrutType = `Scrut_${i}${params.map((p) => ' ' + p).join('')}`;
      }
      prefix.push(`stubScrut_${i} : ${scrutType}`, `stubScrut_${i} =`, `    Debug.todo "scrutinee"`, '');
      out.push(...prefix);
      c.from = out.length + 1;
      text = `example_${i} =\n    case stubScrut_${i} of\n${indent(c.lines, 8)}\n\n        _ ->\n            Debug.todo "the other branches"`;
    }
    void id;
    out.push(text);
    c.to = out.length;
    out.push('');
  });
  mod.source = out.join('\n') + '\n';
  return mod.source;
}

// Applies the replacements of this module (unknown constructors and qualified names) to a chunk.
function applyReplacements(mod, lines) {
  if (mod.replace.length === 0) return lines;
  return lines.map((l) => {
    if (BRANCH.test(l) || /^type\s/.test(l) || /->\s*$/.test(l)) return l;
    const parts = l.split(/("(?:[^"\\]|\\.)*")/);
    return parts
      .map((p, i) => {
        if (i % 2 === 1) return p;
        let q = p.replace(/--.*$/, (m) => '\u0000' + m);
        for (const [re, to] of mod.replace) q = q.replace(re, to);
        return q.replace('\u0000', '');
      })
      .join('');
  });
}

// ------------------------------------------------------------------- the check

export function syntaxFilter(items, workspace) {
  // items: [{ key, source }] -> Set of the keys that elm-format cannot parse
  const dir = path.join(workspace, 'syntax');
  fs.rmSync(dir, { recursive: true, force: true });
  fs.mkdirSync(dir, { recursive: true });
  for (const it of items) fs.writeFileSync(path.join(dir, `${it.key}.elm`), it.source);
  const require = createRequire(import.meta.url);
  let binary;
  try {
    binary = require('../../node_modules/elm-format/binary.js')();
  } catch {
    return null; // elm-format is not installed: the caller leaves the fragments alone
  }
  const run = spawnSync(binary, ['--validate', dir], { encoding: 'utf8', maxBuffer: 256 * 1024 * 1024 });
  const bad = new Set();
  const text = (run.stdout || '').trim();
  if (text.startsWith('[')) {
    for (const e of JSON.parse(text)) if (/Error parsing/.test(e.message)) bad.add(path.basename(e.path, '.elm'));
  }
  return bad;
}

export function wrapForSyntax(kind, lines) {
  const body = kind === 'decl' ? lines.join('\n') : kind === 'expr' ? `example_ =\n${indent(lines, 4)}` : `example_ =\n    case x of\n${indent(lines, 8)}`;
  return `module S exposing (..)\n\n${body}\n`;
}

const NAMING = /I cannot find a `([\w.']+)` (variable|type|constructor|pattern|variant)|Cannot find (?:variable|type|constructor|pattern|variant) `([\w.']+)`/;

// What to do about a problem: { fix } when a stand-in solves it, { context: true } when it
// needs something no stand-in can be, null when the doc is wrong.
const SEMANTIC = /TYPE MISMATCH|NAMING ERROR|AMBIGUOUS|MISSING (IMPORT|FIELD|ARG)|TOO (MANY|FEW)|BAD (RECURSION|IMPORT|TYPE)|INCOMPLETE|DUPLICATE|SHADOW|CYCLIC|INFINITE|UNKNOWN|MODULE NOT|ALIAS|BAD PORT|TYPE VARIABLE|NO MAIN|EXPOSING|MISSING PATTERN|REDUNDANT|ANNOTATION|DECLARATION OF|BAD (FLOAT|INT)|INFINITE|TYPE PROBLEM|PORT/;

export function isSyntaxProblem(p) {
  return !SEMANTIC.test(p.title);
}

// The text of a problem without the source lines it quotes and their `^^^` marks.
export function proseOf(text) {
  return text
    .split('\n')
    .filter((line) => !/^\s*\d+\|/.test(line) && !/^\s*\^+\s*$/.test(line))
    .join('\n');
}

export function resolveProblem(mod, p, knownAliases) {
  if (p.title === 'UNKNOWN IMPORT' || p.title === 'MODULE NOT FOUND') return { context: true };
  const arity = /The `([\w']+)` type needs (\d+) arguments?, but I see (\d+) instead/.exec(p.text);
  if (arity && mod.types.has(arity[1])) return { type: arity[1], arity: Number(arity[3]), grow: true };
  // Judge by the compiler's words, not by the code it quotes (`12| Table.text ... "Order"`
  // and the `^^^` under it): an example about orders would otherwise hide any mistake.
  const prose = proseOf(p.text);
  // A stand-in for one chunk's free name (`model`) is shadowed by another chunk's argument.
  const shadowed = /The name `([\w']+)` is first defined here/.exec(prose);
  if (p.title === 'SHADOWING' && shadowed && mod.stubs.has(shadowed[1])) return { context: true };
  // The application's `Order` is the type of Basics.Order to the compiler: not a stand-in it can replace.
  if (p.title === 'TYPE MISMATCH' && /\bOrder\b/.test(prose) && !/\b(LT|EQ|GT|compare)\b/.test(prose)) return { context: true };
  const standIns = ['stub_', ...mod.types.keys()].map((n) => (n === 'stub_' ? 'stub_' : '\\b' + n + '\\b'));
  if (mod.types.size + mod.stubs.size > 0 && new RegExp(standIns.join('|')).test(prose) && p.title !== 'NAMING ERROR' && p.title !== 'MISSING IMPORT') return { context: true };
  if (p.title !== 'NAMING ERROR' && p.title !== 'MISSING IMPORT') return null;
  const m = NAMING.exec(p.text);
  if (!m) return null;
  const name = m[1] || m[3];
  const kind = m[2] || (/Cannot find type/.test(p.text) ? 'type' : 'variable');
  if (kind === 'type') {
    if (name.includes('.')) return knownAliases.has(name.split('.')[0]) ? null : { context: true };
    return { type: name };
  }
  if (kind === 'pattern') return { context: true };
  if (name.includes('.')) {
    const alias = name.split('.')[0];
    if (knownAliases.has(alias)) return null;
    const stub = `stub_${name.replace(/\./g, '_')}`;
    return { stub, replace: [new RegExp('(?<![\\w.\'])' + name.replace(/\./g, '\\.') + "(?![\\w'])", 'g'), stub] };
  }
  if (/^[A-Z]/.test(name)) {
    const stub = `stub_${name}`;
    return { stub, replace: [new RegExp("(?<![\\w.'])" + name + "(?![\\w'.])", 'g'), stub] };
  }
  return { stub: name };
}

export function applyFix(mod, fix) {
  if (fix.type) mod.types.set(fix.type, fix.arity || 0);
  if (fix.stub) mod.stubs.set(fix.stub, true);
  if (fix.replace) {
    mod.replace.push(fix.replace);
    for (const c of mod.chunks) if (!c.status) c.lines = applyReplacements(mod, c.lines);
  }
}
