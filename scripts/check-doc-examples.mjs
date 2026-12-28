#!/usr/bin/env node
// Compiles the code examples of the documentation.
//
//   node scripts/check-doc-examples.mjs            compile and print the summary
//   node scripts/check-doc-examples.mjs --strict   also exit with 1 when a complete example does not compile
//   node scripts/check-doc-examples.mjs --list     also name the examples that were compiled or need context
//   node scripts/check-doc-examples.mjs --list --detail   also print the code and the first problem of those that need context
//
// The fenced elm blocks of website/RECIPES.md are always cut into chunks (a recipe shows only what matters).
// Every indented code block in the documentation of an exposed module (the module comment and the
// comment of each name) is either complete (below) or is cut into chunks at blank lines; a chunk is
// compiled as an expression, a case branch or a declaration, with stand-ins for the names of the
// application (see lib/doc-fragments.mjs, "fragments" in this file). Complete blocks are sorted into:
//
//   compiled   a complete set of top-level declarations (a type annotation followed by its
//              definition, or a type declaration, optionally after `module` / `import` lines),
//              compiled in a scratch project with the imports it needs added from the names it
//              uses (`Table.` -> `import Klar.Table as Table`); a block that starts with
//              `module` is a whole program and gets no imports: one it forgets fails.
//   failed     complete, and the compiler rejects it for a reason that is not a missing name of
//              the application. These are mistakes in the documentation.
//   context    complete, but it uses names of the application (`Model`, `Msg`, `Order` ...) that
//              the example does not define, or a package the scratch project does not have.
//   (skipped)  chunks that are prose, pseudo-code, elided with `...`, or that the compiler cannot parse
//              are counted by reason in the summary; nothing is skipped without a count.
//
// The scratch project lives in the OS temp directory; nothing in the repository changes except
// the report. Run `npm run gen:ai-docs` is unrelated; this script reads `elm make --docs` itself.

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { codeBlocks, loadDocs, moduleGroups, root } from './lib/klar-docs.mjs';
import { applyFix, asConstructorDeclaration, isSyntaxProblem, splitExpressions, chunkKind, renderModule, resolveProblem, splitChunks, syntaxFilter, wrapForSyntax } from './lib/doc-fragments.mjs';

const strict = process.argv.includes('--strict');

// ------------------------------------------------------------------ the blocks

function collectBlocks(docs) {
  const blocks = [];
  for (const m of docs) {
    if (/^Klar\.Icon\./.test(m.name) && m.name !== 'Klar.Icon.Library') continue;
    const sources = [{ owner: `${m.name}`, comment: m.comment }];
    for (const v of m.values) sources.push({ owner: `${m.name}.${v.name}`, comment: v.comment });
    for (const u of m.unions) sources.push({ owner: `${m.name}.${u.name}`, comment: u.comment });
    for (const a of m.aliases) sources.push({ owner: `${m.name}.${a.name}`, comment: a.comment });
    for (const s of sources) {
      for (const b of codeBlocks(s.comment)) blocks.push({ owner: s.owner, module: m.name, code: b.code.replace(/\s+$/, ''), line: b.line });
    }
  }
  // The fenced elm blocks of the recipes for AI builders are checked like the module documentation.
  const recipes = fs.readFileSync(path.join(root, 'website', 'RECIPES.md'), 'utf8').replace(/\r\n/g, '\n');
  let recipe = '';
  let n = 0;
  for (const m of recipes.matchAll(/^## (\d+)\. ([^\n]*)\n|^```elm\n([\s\S]*?)^```/gm)) {
    if (m[1]) recipe = m[1];
    else blocks.push({ owner: `RECIPES.md recipe ${recipe} block ${++n}`, module: 'RECIPES.md', code: m[3].replace(/\s+$/, ''), line: 0 });
  }
  return blocks;
}

// A block is complete when every line that starts in column 0 starts a declaration, and at
// least one annotation is followed by its definition (or a type is declared).
function classify(code) {
  if (/^\s*\.\.\.\s*$/m.test(code)) return 'fragment'; // an elision on purpose
  const lines = code.split('\n');
  const top = lines.filter((l) => l.trim() !== '' && !/^\s/.test(l));
  if (top.length === 0) return 'fragment';
  let annotated = false;
  let sawType = false;
  for (const l of top) {
    if (/^(module|import|port)\s/.test(l) || /^--/.test(l) || /^\{-/.test(l) || /^-\}/.test(l)) continue;
    if (/^type(\s+alias)?\s+[A-Z]/.test(l)) {
      sawType = true;
      continue;
    }
    if (/^[a-z_][\w']*\s*:/.test(l)) {
      annotated = true;
      continue;
    }
    if (/^[a-z_][\w']*(\s+[^=]*)?=(\s|$)/.test(l) || /^\(.*\)\s*=/.test(l)) continue;
    return 'fragment';
  }
  const names = [...code.matchAll(/^([a-z_][\w']*)\s*:/gm)].map((m) => m[1]);
  const defined = names.some((n) => new RegExp('^' + n + "(\\s[^:]*)?=", 'm').test(code));
  return (annotated && defined) || sawType || /^module\s/m.test(code) ? 'complete' : 'fragment';
}

// ----------------------------------------------------------------- the imports

const CORE_ALIASES = {
  Html: 'import Html',
  Attr: 'import Html.Attributes as Attr',
  Attributes: 'import Html.Attributes as Attributes',
  Events: 'import Html.Events as Events',
  Decode: 'import Json.Decode as Decode',
  D: 'import Json.Decode as D',
  Encode: 'import Json.Encode as Encode',
  E: 'import Json.Encode as E',
  Time: 'import Time',
  Task: 'import Task',
  Process: 'import Process',
  Browser: 'import Browser',
  Nav: 'import Browser.Navigation as Nav',
  Dom: 'import Browser.Dom as Dom',
  Events_: 'import Browser.Events',
  Url: 'import Url',
  Dict: 'import Dict exposing (Dict)',
  Set: 'import Set exposing (Set)',
  Array: 'import Array exposing (Array)',
  Http: 'import Http',
  Parser: 'import Parser',
  Bitwise: 'import Bitwise',
};
const CORE_MODULES = new Set(['List', 'Maybe', 'Result', 'String', 'Char', 'Tuple', 'Basics', 'Platform', 'Cmd', 'Sub', 'Debug']);

function aliasTable(exposedNames) {
  const table = new Map();
  for (const name of exposedNames) {
    if (name === 'Klar') continue;
    const last = name.split('.').pop();
    const better = !table.has(last) || (table.get(last).startsWith('Klar.Icon.') && !name.startsWith('Klar.Icon.'));
    if (better) table.set(last, name);
  }
  table.set('Fm', 'Klar.Form.Model');
  return table;
}

// A block that starts with `module` is a whole program that a reader copies as it is: it gets
// no imports, so one that it forgets is a failure. Any other block gets the imports of the
// names it uses.
function withImports(code, table, moduleName) {
  const lines = code.split('\n');
  const imports = lines.filter((l) => /^import\s/.test(l));
  const body = lines.filter((l) => !/^import\s/.test(l) && !/^module\s/.test(l));
  if (lines.some((l) => /^module\s/.test(l))) {
    return [`module ${moduleName} exposing (..)`, '', ...imports, '', ...body].join('\n') + '\n';
  }
  const already = new Set();
  for (const l of imports) {
    const m = /^import\s+([\w.]+)(?:\s+as\s+(\w+))?/.exec(l);
    if (m) already.add(m[2] || m[1]);
  }
  const text = body.join('\n').replace(/"(?:[^"\\]|\\.)*"/g, '""').replace(/--[^\n]*/g, '');
  const added = [];
  const used = new Set([...text.matchAll(/(?<![\w.])([A-Z]\w*)\.[a-zA-Z]/g)].map((m) => m[1]));
  for (const alias of used) {
    if (already.has(alias) || CORE_MODULES.has(alias)) continue;
    if (table.has(alias)) {
      const full = table.get(alias);
      added.push(alias === 'Fm' ? `import ${full} as Fm` : `import ${full} as ${alias}`);
    } else if (CORE_ALIASES[alias]) added.push(CORE_ALIASES[alias]);
    already.add(alias);
  }
  for (const m of text.matchAll(/(?<![\w.])((?:Html\.Attributes|Html\.Events|Html\.Keyed|Html\.Lazy|Browser\.Dom|Browser\.Events|Browser\.Navigation|Json\.Decode|Json\.Encode))\.[a-z]/g)) {
    if (!imports.some((l) => l.startsWith(`import ${m[1]}`)) && !added.includes(`import ${m[1]}`)) added.push(`import ${m[1]}`);
  }
  if (/(?<![\w.])Html\b(?!\.)/.test(text) && !imports.some((l) => /Html\s+exposing/.test(l))) added.push('import Html exposing (Html)');
  if (/\b(NotAsked|Loading|Loaded|Failed)\b/.test(text) && !imports.some((l) => /Remote/.test(l) && /exposing/.test(l))) {
    added.push('import Klar.Remote exposing (Remote(..))');
  }
  const header = `module ${moduleName} exposing (..)`;
  return [header, '', ...imports, ...added, '', ...body].join('\n') + '\n';
}

// ------------------------------------------------------------------- compiling

function messageText(problem) {
  return problem.message.map((part) => (typeof part === 'string' ? part : part.string)).join('');
}

// The adapter that the documentation of Klar.Api tells the reader to write. The real one needs
// elm/http, which the scratch project does not have; this one has the same `send`, so the
// examples that use it are compiled and not only counted as "needs context".
const TRANSPORT = `module Transport exposing (send)

import Klar.Api as Api
import Klar.Locale exposing (Locale)


send : Locale -> Api.Request answer -> (answer -> msg) -> Cmd msg
send _ _ _ =
    Cmd.none
`;

function compileAll(entries, workspace) {
  const result = new Map(); // module -> [{title, text}]
  const src = path.join(workspace, 'src');
  fs.rmSync(src, { recursive: true, force: true });
  fs.mkdirSync(src, { recursive: true });
  for (const e of entries) fs.writeFileSync(path.join(src, `${e.module}.elm`), e.source);
  fs.writeFileSync(path.join(src, 'Transport.elm'), TRANSPORT);
  // One entry module that imports them all keeps the command line short.
  fs.writeFileSync(path.join(src, 'ZAll.elm'), ['module ZAll exposing (..)', '', ...entries.map((e) => `import ${e.module}`), '', 'zall_ : Int', 'zall_ =', '    0', ''].join('\n'));
  const out = path.join(workspace, 'out.js');
  const run = spawnSync(`elm make src/ZAll.elm --report=json --output=/dev/null`, { cwd: workspace, encoding: 'utf8', shell: true, maxBuffer: 256 * 1024 * 1024 });
  const text = (run.stderr || '') + (run.stdout || '');
  if (run.status === 0) return result;
  const jsonStart = text.indexOf('{"type"');
  let report;
  try {
    report = JSON.parse(text.slice(jsonStart));
  } catch {
    console.error('elm make gave no report:\n' + text.slice(0, 3000));
    process.exit(1);
  }
  if (report.type !== 'compile-errors') {
    console.error(`elm make: ${report.title}\n${messageText(report)}`);
    process.exit(1);
  }
  for (const err of report.errors) {
    const name = path.basename(err.path, '.elm');
    if (!entries.some((e) => e.module === name)) {
      console.error(`elm make rejected the scratch project itself (${name}):\n` + err.problems.map(messageText).join('\n').slice(0, 3000));
      process.exit(1);
    }
    result.set(name, err.problems.map((p) => ({ title: p.title, text: messageText(p), line: p.region ? p.region.start.line : 0 })));
  }
  return result;
}

// Errors that only say "the application has not defined this" (an unqualified name, a package that
// is not in the scratch project): the example needs its context and is not compiled.
function isContextProblem(p, aliases) {
  if (p.title === 'UNKNOWN IMPORT' || p.title === 'MODULE NOT FOUND') return true;
  if (p.title === 'NAMING ERROR' || p.title === 'MISSING IMPORT') {
    const m = /I cannot find a `([\w.']+)` (variable|type|constructor|pattern)/.exec(p.text) || /Cannot find (?:variable|type|constructor|pattern) `([\w.']+)`/.exec(p.text);
    if (!m) return false;
    const name = m[1];
    if (name.includes('.')) return !aliases.has(name.split('.')[0]);
    return true;
  }
  if (p.title === 'AMBIGUOUS NAME' || p.title === 'UNKNOWN EXPOSING') return false;
  return false;
}

// ------------------------------------------------------------------------ main

const docs = loadDocs();
const groups = moduleGroups();
const exposed = docs.map((m) => m.name);
const table = aliasTable(exposed);
const blocks = collectBlocks(docs);

const kinds = { compiled: [], failed: [], context: [], fragment: [] };
const complete = [];
blocks.forEach((b, i) => {
  if (b.module !== 'RECIPES.md' && classify(b.code) === 'complete') {
    b.module_ = `B${String(i).padStart(4, '0')}`;
    complete.push(b);
  } else kinds.fragment.push(b);
});

const workspace = path.join(os.tmpdir(), 'klar-doc-examples-ws-' + Buffer.from(root).toString('hex').slice(-8));
fs.mkdirSync(workspace, { recursive: true });
const dir = path.join(workspace);
const elmJson = JSON.parse(fs.readFileSync(path.join(root, 'website', 'elm.json'), 'utf8'));
elmJson['source-directories'] = ['src', path.relative(workspace, path.join(root, 'src')).split(path.sep).join('/')];
fs.writeFileSync(path.join(dir, 'elm.json'), JSON.stringify(elmJson, null, 4));

const entries = complete.map((b) => ({ module: b.module_, source: withImports(b.code, table, b.module_) }));
let errors = new Map();
// Elm stops at the first module with a syntax error in a batch, so repeat without the modules that failed.
let remaining = entries;
for (let round = 0; round < 6 && remaining.length > 0; round++) {
  const found = compileAll(remaining, workspace);
  if (found.size === 0) break;
  for (const [k, v] of found) errors.set(k, v);
  const next = remaining.filter((e) => !found.has(e.module));
  if (next.length === remaining.length) break;
  remaining = next;
  if (round === 5) break;
}
// A last pass over the survivors, to be sure they compile together.
if (remaining.length > 0) {
  const finalErrors = compileAll(remaining, workspace);
  for (const [k, v] of finalErrors) errors.set(k, v);
}

const aliasNames = new Set([...table.keys(), ...Object.keys(CORE_ALIASES)]);
for (const b of complete) {
  const problems = errors.get(b.module_);
  if (!problems) kinds.compiled.push(b);
  else if (problems.every((p) => isContextProblem(p, aliasNames))) {
    b.problems = problems;
    kinds.context.push(b);
  } else {
    b.problems = problems;
    kinds.failed.push(b);
  }
}

// ------------------------------------------------------------------- fragments
//
// A block that is not a complete set of declarations is cut into chunks (see lib/doc-fragments.mjs);
// each chunk is wrapped in a module with the imports of its doc and stand-ins for the names of
// the application, and all modules are compiled in one `elm make` per round.

const ALLOWED_IMPORTS = /^(Klar(\.|$)|Array|Basics|Bitwise|Browser|Char|Dict|File|Html|Json|List|Maybe|Platform|Process|Result|Set|String|Task|Time|Tuple|Url)/;
const skipped = new Map(); // reason -> count of chunks
const skip = (reason, n = 1) => skipped.set(reason, (skipped.get(reason) || 0) + n);
const fragChunks = { compiled: [], failed: [], context: [] };

function runFragments(fragmentBlocks) {
  const importsOfDoc = new Map(); // doc module -> import lines of all its blocks
  for (const b of blocks) {
    const set = importsOfDoc.get(b.module) || new Set();
    for (const l of b.code.split('\n')) if (/^import\s/.test(l) && ALLOWED_IMPORTS.test(l.replace(/^import\s+/, ''))) set.add(l.trim());
    importsOfDoc.set(b.module, set);
  }
  const blockMods = [];
  let serialCtor = 0;
  const pending = []; // chunks that still need the syntax check
  fragmentBlocks.forEach((b, bi) => {
    const mod = { name: `F${String(bi).padStart(4, '0')}`, block: b, imports: [], types: new Map(), stubs: new Map(), replace: [], chunks: [] };
    for (const lines0 of splitChunks(b.code)) {
      const lines1 = lines0.filter((l) => !/^import\s/.test(l));
      if (chunkKind(lines1) === 'expr' && splitExpressions(lines1).length > 1) {
        for (const part of splitExpressions(lines1)) addChunk(part);
      } else addChunk(lines1);
    }
    function addChunk(lines) {
      const listed = asConstructorDeclaration(lines, serialCtor++);
      const kind = listed ? 'decl' : chunkKind(lines);
      if (listed) lines = listed;
      if (lines.every((l) => l.trim() === '')) return;
      if (kind === 'comment') {
        skip('comment only');
        return;
      }
      if (lines.some((l) => /^\s*\.\.\.\s*$/.test(l) || /(^|[\s,>=])\.\.\.\s*(\}|\]|\)|$)/.test(l.replace(/--.*$/, '')) || /\{\s*\.\.\s*\}/.test(l) || /\[\s*\.\.\.\s*\]/.test(l))) {
        skip('elided on purpose (...)');
        return;
      }
      const chunk = { kind, lines, owner: b.owner, original: lines.join('\n') };
      mod.chunks.push(chunk);
      pending.push({ key: `c${pending.length}`, chunk, mod });
    }
    if (mod.chunks.length > 0) {
      mod.blockIndex = bi;
      blockMods.push(mod);
    }
  });
  // The syntax check, all chunks at once.
  const bad = syntaxFilter(pending.map((p) => ({ key: p.key, source: wrapForSyntax(p.chunk.kind, p.chunk.lines) })), workspace);
  for (const p of pending) {
    if (bad === null) break;
    if (bad.has(p.key)) {
      p.chunk.status = 'skipped';
      skip(p.chunk.kind === 'decl' ? 'not valid Elm (partial declaration, prose or pseudo-code)' : 'not valid Elm (prose, pseudo-code or a partial expression)');
    }
  }
  // One module per example; the declarations of its block (types, helpers) go into each.
  const mods = [];
  let serial = 0;
  for (const bm of blockMods) {
    const live = bm.chunks.filter((c) => !c.status);
    const decls = live.filter((c) => c.kind === 'decl');
    const make = (chunks) => ({ name: `F${String(serial++).padStart(5, '0')}`, block: bm.block, imports: [], types: new Map(), stubs: new Map(), replace: [], chunks });
    if (decls.length > 0) mods.push(make(decls));
    for (const c of live.filter((x) => x.kind !== 'decl')) {
      mods.push(make([...decls.map((d) => ({ ...d, lines: [...d.lines], copy: true })), c]));
    }
  }
  // The imports of a module: those of its doc, plus those the names it uses need.
  for (const mod of mods) {
    const doc = [...(importsOfDoc.get(mod.block.module) || [])];
    const body = mod.chunks.filter((c) => !c.status).map((c) => c.lines.join('\n')).join('\n\n');
    const text = withImports(doc.join('\n') + '\n\n' + body, table, mod.name);
    mod.imports = text.split('\n').filter((l) => /^import\s/.test(l));
    mod.imports = [...new Set(mod.imports)];
  }
  const aliasSet = new Set([...table.keys(), ...Object.keys(CORE_ALIASES), ...CORE_MODULES]);
  let active = mods.filter((m) => m.chunks.some((c) => !c.status));
  for (let round = 0; round < 60 && active.length > 0; round++) {
    for (const m of active) renderModule(m);
    const found = compileAll(active.map((m) => ({ module: m.name, source: m.source })), workspace);
    const next = [];
    for (const m of active) {
      const problems = found.get(m.name);
      const live = m.chunks.filter((c) => !c.status);
      if (!problems) {
        for (const c of live) c.status = 'compiled';
        continue;
      }
      let changed = false;
      const hadStubs = new Set(m.stubs.keys());
      const hadTypes = new Map(m.types);
      for (const p of problems) {
        const chunk = live.find((c) => c.from <= p.line && p.line <= c.to);
        const targets = chunk ? [chunk] : live;
        if (isSyntaxProblem(p)) {
          for (const c of targets) if (!c.status) Object.assign(c, { status: 'skipped' });
          skip(p.title === 'NAME CLASH' ? 'defines a name that another example of the same block defines' : 'not valid Elm (the compiler cannot parse it)', targets.filter((c) => c.status === 'skipped' && !c.counted && (c.counted = true)).length);
          continue;
        }
        const fix = resolveProblem(m, p, aliasSet);
        const fresh = fix && ((fix.stub && !hadStubs.has(fix.stub)) || (fix.type && (!hadTypes.has(fix.type) || fix.grow && hadTypes.get(fix.type) !== (fix.arity || 0))));
        if (fresh) {
          if (fix.type ? !m.types.has(fix.type) || m.types.get(fix.type) !== (fix.arity || 0) : !m.stubs.has(fix.stub)) applyFix(m, fix);
          changed = true;
        } else if (fix) {
          for (const c of targets) if (!c.status) Object.assign(c, { status: 'context', problems: [p] });
        } else {
          for (const c of targets) if (!c.status) Object.assign(c, { status: 'failed', problems: [p] });
        }
      }
      if (m.chunks.some((c) => !c.status)) next.push(m);
      void changed;
    }
    active = next;
  }
  for (const m of active) for (const c of m.chunks) if (!c.status) Object.assign(c, { status: 'context', problems: [{ title: 'UNRESOLVED', text: 'Stand-ins did not settle in 60 rounds.' }] });
  for (const m of mods) {
    for (const c of m.chunks) {
      if (c.copy) continue;
      const entry = { owner: c.owner, code: c.original, problems: c.problems };
      if (c.status === 'compiled') fragChunks.compiled.push(entry);
      else if (c.status === 'failed') fragChunks.failed.push(entry);
      else if (c.status === 'context') fragChunks.context.push(entry);
    }
  }
}

runFragments(kinds.fragment);

// ----------------------------------------------------------------------- report

function tidy(text) {
  return text
    .replace(/[A-Z]:\\[^\s]*?(B\d{4}\.elm)/g, '$1')
    .replace(/\u001b\[[0-9;]*m/g, '')
    .replace(/\n{3,}/g, '\n\n')
    .trim();
}

const total = blocks.length;
const skippedTotal = [...skipped.values()].reduce((a, b) => a + b, 0);
const compiledAll = kinds.compiled.length + fragChunks.compiled.length;
const failedAll = [...kinds.failed, ...fragChunks.failed];
const contextAll = kinds.context.length + fragChunks.context.length;
const summary = [
  `${total} code blocks in the documentation of ${exposed.length} modules: ${complete.length} complete, ${kinds.fragment.length} cut into chunks.`,
  `- compiled: ${compiledAll} (${kinds.compiled.length} complete blocks, ${fragChunks.compiled.length} fragment chunks with stand-ins for the application's names)`,
  `- failed: ${failedAll.length} (the compiler rejects them: mistakes in the documentation)`,
  `- needs context: ${contextAll} (${kinds.context.length} complete blocks, ${fragChunks.context.length} chunks: a type or pattern of the application, a package that is not here)`,
  `- skipped: ${skippedTotal}${[...skipped].map(([r, n]) => `\n    ${n} ${r}`).join('')}`,
];

console.log('Doc examples:\n' + summary.map((l) => '  ' + l).join('\n'));
if (process.argv.includes('--list')) {
  for (const [kind, extra] of [['compiled', fragChunks.compiled], ['context', fragChunks.context]]) {
    console.log(`\n${kind}:`);
    for (const b of [...kinds[kind], ...extra]) {
      console.log(`  - ${b.owner}${b.problems ? ': ' + b.problems[0].title : ''}`);
      if (b.problems && process.argv.includes('--detail')) console.log(`${b.code}\n${tidy(b.problems[0].text).split('\n').slice(0, 14).join('\n')}\n`);
    }
  }
}
if (failedAll.length > 0) {
  console.log('\nFailed examples:');
  for (const b of failedAll) {
    console.log(`\n  - ${b.owner}: ${b.problems[0].title}\n${b.code}\n${tidy(b.problems[0].text).split('\n').slice(0, 14).join('\n')}`);
  }
}
void groups;
// Examples the check cannot judge must not grow unnoticed: a mistake classified as
// "needs context" passes. Lower this when the count falls; raise it only after reading
// the new ones (`--list`).
const CONTEXT_CEILING = 76; // run 42: +1 (Tree.fromFlat parent-totals recipe; lower again) run 38: -9 (Table Ids import, serverScroll init, HomeTable type, ListItem Ticket type made self-contained; new Kanban/RuleBuilder/ConflictResolver examples) run 37: -5 (DataGrid gridAttributes without the shadowing model, StateMachine confirm Event type, ConflictResolver imports; Form.chosenOption examples added self-contained) run 36: -11 (FilterBar conditionsOn, CommentThread entry kinds, Tag.nextFocus, VirtualList.viewGrouped, Form.currentStep, Form.problem, Form.problemInRow, Spec.masked, Table prepareRows x2 examples made self-contained) run 35: -7 (ListItem viewTicket, AppShell and LeaveGuard followLink, Rule.conditionsOn examples made self-contained) run 34: -6 (ConfirmDialog closeDialog helper without the shadowing parameter name) run 33: -10 (Ids.map, Tree/SideNav Ids, Shortcut, Field x2, Color, Klar start-here and stylesheet, Form.Spec x2 examples made self-contained) run 32: +6 (ConflictResolver fieldWith/resolvedValue module example x4, Rule.conditionsOn, Spec two-languages: app wiring, compiled in scratch apps by the lanes; lower again) run 31: +6 (Spec.masked loaded-record example, recipe 11 fake server, recipe 16 page effects: app wiring, compiled in a scratch app; lower again) run 29: -25 (Ids, Icon.fromSvg, Tag.nextFocus, VirtualList, Calendar, TreeSelect, Table.groupOrder examples made self-contained) run 28: +5 (recipe 22 pageKey blocks, AppShell pageKey example, DataGrid query examples; lower again) run 24: +3 (CommentThread menu/editing, ServerList live tail examples; lower again) run 23: +4 (new Tree.fromFlat, ServerList.params, DataGrid/Chart examples; lower again) run 22: -4 (Settings.today, Settings.preferencesDecoder x2 and ServerList.valuesOf examples made self-contained)
const tooMuchContext = contextAll > CONTEXT_CEILING;
if (tooMuchContext) {
  console.log(`\n${contextAll} examples need context, more than the ${CONTEXT_CEILING} accepted: read them with --list and fix them, or raise CONTEXT_CEILING in scripts/check-doc-examples.mjs.`);
}
process.exit(strict && (failedAll.length > 0 || tooMuchContext) ? 1 : 0);
