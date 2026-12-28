#!/usr/bin/env node
// Reports live regions that are not drawn from the first view (AGENTS.md rule 4).
//
// A screen reader announces a change of text inside a live region that is already in the
// page; a region that is inserted together with its text is announced unreliably (some
// screen readers miss it). So every `role="status"`, `role="alert"`, `role="log"` and
// `aria-live` element of src/ must be drawn in every state of its component, and only its
// text may come and go. This reports a region whose element sits in a branch: under an `if`
// or `else`, a case arm, `Maybe.map`/`List.filterMap`/`viewIf`, so that it exists only in
// some states. It also reports a call of a helper that draws a region (`Alert.view`,
// `ErrorState.view`, `Spinner.view`) in such a branch, and a call of a private function
// whose body is a region.
//
// An intentional inserted region (for example the error summary of a form, which is inserted
// and then given the focus) or one that has been read and found sound carries a comment on one
// of the three lines above it (the region, its element or the branch it sits in), or on the
// first lines of the branch:
//
//   -- klar-live: one-shot <why it is meant to be inserted>
//   -- klar-live: verified <why it is sound>
//
// The reason is required, and a marker with no finding under it is reported, so a marker
// cannot outlive the code it vouched for.
//
//   node scripts/check-live-regions.mjs                 report them (exit 0)
//   node scripts/check-live-regions.mjs --strict        fail when there is one
//   node scripts/check-live-regions.mjs --baseline F    ignore the findings listed in F
//                                                       (one `file | region line` per line)
//   node scripts/check-live-regions.mjs --self-test     check the heuristic on the fixtures
//
// A source heuristic, no compiler: it reads the indentation of elm-format output.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const args = process.argv.slice(2);
const strict = args.includes('--strict');
const selfTest = args.includes('--self-test');
const baselineAt = args.indexOf('--baseline');
const baselineFile = baselineAt >= 0 ? args[baselineAt + 1] : null;

// Modules that draw a region themselves; a call of their view in a branch is an insertion.
const helpers = {
  Alert: ['view', 'viewWith', 'stale'],
  ErrorState: ['view'],
  Spinner: ['view', 'panel'],
};
// The files that define the helpers: their own role is chosen there, not drawn twice.
const helperFiles = ['Alert.elm', 'ErrorState.elm'];

const markerPattern = /--\s*klar-live:\s*(one-shot|verified)\b(.*)$/;
const regionPatterns = [
  /Attr\.attribute\s+"role"\s+"(?:status|alert|log)"/,
  /Attr\.attribute\s+"aria-live"/,
];
const branchFunctions = /\b(?:Maybe\.(?:map|map2|andThen)|List\.filterMap|Internal\.viewIf|viewIf|viewWhen|whenJust)\b/;

// Takes the comments away and blanks the text of strings (but keeps the words that matter
// here), so that neither looks like code. The line structure stays.
function stripComments(text) {
  const keep = /^(?:status|alert|log|role|aria-live|polite|assertive)$/;
  let out = '';
  let depth = 0;
  for (let i = 0; i < text.length; i++) {
    if (depth === 0 && text.startsWith('"""', i)) {
      const end = text.indexOf('"""', i + 3);
      const stop = end < 0 ? text.length : end + 3;
      out += '"' + text.slice(i + 3, stop - 3).replace(/[^\n]/g, 'x') + '"';
      i = stop - 1;
    } else if (depth === 0 && text[i] === '"') {
      let j = i + 1;
      while (j < text.length && text[j] !== '"' && text[j] !== '\n') j += text[j] === '\\' ? 2 : 1;
      const body = text.slice(i + 1, j);
      out += '"' + (keep.test(body) ? body : 'x'.repeat(body.length)) + '"';
      i = j;
    } else if (depth === 0 && text[i] === "'" && /^'(?:\\.[^']*|[^'\\])'/.test(text.slice(i, i + 12))) {
      out += "'x'";
      i += text.slice(i).match(/^'(?:\\.[^']*|[^'\\])'/)[0].length - 1;
    } else if (text.startsWith('{-', i)) {
      depth++;
      i++;
    } else if (depth > 0 && text.startsWith('-}', i)) {
      depth--;
      i++;
    } else if (depth === 0) {
      if (text.startsWith('--', i)) {
        while (i < text.length && text[i] !== '\n') i++;
        out += '\n';
      } else out += text[i];
    } else if (text[i] === '\n') out += '\n';
  }
  return out;
}

const indentOf = (line) => line.length - line.trimStart().length;

// Does the text say that what follows it exists only in some states?
function branchBefore(text) {
  if (/(^|[\s(\[,])if\b/.test(text) || /\bthen\b/.test(text) || /(^|\s)else\b/.test(text)) return 'if';
  if (branchFunctions.test(text)) return 'Maybe.map';
  const arrow = text.lastIndexOf('->');
  if (arrow >= 0 && !text.slice(0, arrow).includes('\\')) return 'case arm';
  return null;
}

// The branch an ancestor line opens, or null. `->` at the end is a case arm; a lambda is
// not (unless it is the lambda of Maybe.map and the like, found by the function name).
function branchOfAncestor(line) {
  const t = line.trim();
  if (/^(if|else)\b/.test(t) || /\bthen$/.test(t)) return 'if';
  if (/(^|\s)else\b/.test(t) && !/^\{/.test(t)) return 'if';
  if (branchFunctions.test(t)) return 'Maybe.map';
  if (/->$/.test(t) && !t.includes('\\')) return 'case arm';
  return null;
}

// The lines that contain `then`/`else`/`if` of an `if` whose condition spans lines are
// covered by the indentation walk: `if` and `then` are on the header line or lines above.

function analyze(source) {
  const raw = source.replace(/\r/g, '').split('\n');
  const lines = stripComments(raw.join('\n')).split('\n');
  const isCode = (i) => lines[i].trim() !== '';

  // top-level declarations: the line of `name =` / `name args =` at indent 0
  const declOf = new Array(lines.length).fill(-1);
  let decl = -1;
  for (let i = 0; i < lines.length; i++) {
    if (/^[a-z]\w*(\s|$)/.test(lines[i]) && !/^[a-z]\w*\s*:/.test(lines[i])) decl = i;
    declOf[i] = decl;
  }

  // the chain of ancestor lines (indices) of a line, innermost first, up to the declaration
  const ancestors = (i) => {
    const out = [];
    let cur = indentOf(lines[i]);
    for (let j = i - 1; j >= 0 && cur > 0; j--) {
      if (!isCode(j)) continue;
      const n = indentOf(lines[j]);
      if (n < cur) {
        out.push(j);
        cur = n;
      }
    }
    return out;
  };

  // the text of the first [ ... ] after a position: the attributes of a call
  const firstList = (i, col) => {
    let depth = 0;
    let out = '';
    for (let k = i; k < Math.min(lines.length, i + 40); k++) {
      for (const ch of k === i ? lines[k].slice(col) : lines[k]) {
        if (ch === '[') depth++;
        if (depth > 0) out += ch;
        if (ch === ']' && --depth === 0) return out;
      }
      out += ' ';
    }
    return out;
  };

  const regions = [];
  lines.forEach((line, i) => {
    const hit = regionPatterns.map((p) => line.search(p)).filter((n) => n >= 0);
    if (hit.length > 0) regions.push({ line: i, col: Math.min(...hit), kind: 'region' });
    for (const [mod, fns] of Object.entries(helpers)) {
      const m = line.match(new RegExp(`(?<![\\w.])${mod}\\.(${fns.join('|')})\\b`));
      if (!m) continue;
      const call = firstList(i, m.index + m[0].length);
      // a Spinner with no label is decoration, and an ErrorState set to silent is no region
      if (mod === 'Spinner' && m[1] === 'view' && !/Spinner\.label\s+(?!"")/.test(call)) continue;
      if (mod === 'ErrorState' && /\.silent\b/.test(call)) continue;
      regions.push({ line: i, col: m.index, kind: `${mod}.${m[1]}` });
    }
  });

  const findings = [];
  const usedMarkers = new Set();
  let verified = 0;
  const seen = new Set();

  // the marker on one of the three lines above any of the given lines
  const markerAbove = (candidates) => {
    for (const c of candidates) {
      for (let k = c - 1; k >= Math.max(0, c - 3); k--) if (markerPattern.test(raw[k])) return k;
    }
    return -1;
  };

  const consider = (region, branchLines, branch, via) => {
    const key = `${branchLines[0]}`;
    if (seen.has(key + ':' + region.kind)) return;
    seen.add(key + ':' + region.kind);
    let k = markerAbove([region.line, ...branchLines.slice(0, 2), ...(via ? [via.line] : [])]);
    // or the first lines of the branch (under its `else`, `then` or `->`)
    if (k < 0) for (let m = branchLines[0] + 1; m <= branchLines[0] + 3 && m < raw.length; m++) if (markerPattern.test(raw[m])) k = m;
    if (k >= 0) {
      usedMarkers.add(k);
      verified++;
    } else findings.push({ line: region.line, branch, kind: region.kind, via: via ? via.line : null, at: branchLines[0] });
  };

  const regionLines = regions.map((r) => r.line);
  // the column of the code of a line, after a list bracket or comma
  const codeCol = (line) => line.length - line.replace(/^\s*(?:[,[(]\s*)*/, '').length;
  const keywordOf = (line) => {
    const t = line.slice(codeCol(line));
    if (/^if\b/.test(t)) return 'if';
    if (/^else\s+if\b/.test(t)) return 'else if';
    if (/^else\b/.test(t)) return 'else';
    return null;
  };
  const isCaseArm = (line) => {
    const t = line.trim();
    return /->(\s|$)/.test(t) && !keywordOf(line) && !t.includes('\\') && !/^[a-z]\w*\s*[:=]/.test(t);
  };
  // Does every arm of the case or if that has the arm at line j draw a region? Then the region
  // is switched in place (same element, text changes), not inserted.
  const everyArmDraws = (j, kind) => {
    const n = codeCol(lines[j]);
    const isIf = kind === 'if';
    const header = (line) => codeCol(line) === n && (isIf ? keywordOf(line) !== null : isCaseArm(line));
    let lo = j;
    for (let k = j - 1; k >= 0; k--) {
      if (!isCode(k)) continue;
      if (codeCol(lines[k]) < n) break;
      if (header(lines[k])) lo = k;
    }
    let hi = lines.length;
    for (let k = j + 1; k < lines.length; k++) {
      if (!isCode(k)) continue;
      if (codeCol(lines[k]) < n) {
        hi = k;
        break;
      }
    }
    let heads = [];
    for (let k = lo; k < hi; k++) if (isCode(k) && header(lines[k])) heads.push(k);
    if (isIf) {
      // one if: from its `if` through the `else if` and `else` that follow
      const groups = [];
      for (const h of heads) {
        if (keywordOf(lines[h]) === 'if') groups.push([h]);
        else if (groups.length > 0) groups[groups.length - 1].push(h);
      }
      heads = groups.find((g) => g[0] <= j && j < (groups[groups.indexOf(g) + 1] || [hi])[0]) || [];
    }
    if (heads.length < 2) return false;
    return heads.every((h) => {
      let end = h + 1;
      while (end < lines.length && (!isCode(end) || codeCol(lines[end]) > n)) end++;
      return regionLines.some((r) => r >= h && r < end);
    });
  };

  // The branch a line sits in: its own text before `col`, then its ancestors.
  const branchOf = (i, col) => {
    const own = branchBefore(lines[i].slice(0, col));
    if (own && !(own !== 'Maybe.map' && everyArmDraws(i, own))) return { branch: own, at: [i] };
    const chain = ancestors(i);
    for (const j of chain) {
      if (declOf[j] === j) break;
      const b = branchOfAncestor(lines[j]);
      if (b && b !== 'Maybe.map' && everyArmDraws(j, b)) continue;
      if (b) return { branch: b, at: [j, ...chain.filter((x) => x !== j)] };
    }
    return null;
  };

  const calledFrom = new Map(); // function name -> region it is the root of
  for (const r of regions) {
    const found = branchOf(r.line, r.col);
    if (found) {
      consider(r, found.at, found.branch, null);
      continue;
    }
    // a private function whose body is the region: its calls are checked below
    const d = declOf[r.line];
    const chain = ancestors(r.line).filter((j) => j !== d);
    if (d >= 0 && chain.length <= 1) {
      const name = lines[d].match(/^([a-z]\w*)/)[1];
      calledFrom.set(name, r);
    }
  }
  for (const [name, r] of calledFrom) {
    const call = new RegExp(`(?<![\\w.])${name}\\b`);
    lines.forEach((line, i) => {
      if (i === declOf[r.line] || !call.test(line) || /^[a-z]\w*\s*:/.test(line) || /^[a-z]\w*(\s|$)/.test(line) && declOf[i] === i && lines[i].startsWith(name)) return;
      if (/^(module|import)\b/.test(line)) return;
      const col = line.search(call);
      const found = branchOf(i, col);
      if (found) consider({ line: r.line, col: r.col, kind: `call of ${name}` }, [i, ...found.at.slice(1)], found.branch, { line: i });
    });
  }

  const badMarkers = [];
  raw.forEach((line, i) => {
    const m = line.match(markerPattern);
    if (!m) return;
    if (m[2].trim() === '') badMarkers.push({ line: i, why: 'no reason given' });
    else if (!usedMarkers.has(i)) badMarkers.push({ line: i, why: 'no live region in a branch under it' });
  });
  findings.sort((a, b) => a.line - b.line);
  return { findings, badMarkers, verified, raw };
}

function walk(dir) {
  const out = [];
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const p = path.join(dir, entry.name);
    if (entry.isDirectory()) out.push(...walk(p));
    else if (entry.name.endsWith('.elm')) out.push(p);
  }
  return out;
}

// ---- Self test: scripts/live-regions-fixtures/*.fixture, `-- EXPECT finding` on the line of
// a region that must be reported (a call of a helper: the region of the helper), `-- EXPECT
// badmarker` on the line below a marker that must be reported.

if (selfTest) {
  const dir = path.join(root, 'scripts', 'live-regions-fixtures');
  let failed = 0;
  let count = 0;
  for (const name of fs.readdirSync(dir).filter((n) => n.endsWith('.fixture')).sort()) {
    const source = fs.readFileSync(path.join(dir, name), 'utf8');
    const result = analyze(source);
    const expectFinding = [];
    const expectBad = [];
    result.raw.forEach((line, i) => {
      if (/--\s*EXPECT finding\b/.test(line)) expectFinding.push(i);
      if (/--\s*EXPECT badmarker\b/.test(line)) expectBad.push(i - 1);
    });
    const got = result.findings.map((f) => f.line);
    const gotBad = result.badMarkers.map((f) => f.line);
    const same = (a, b) => a.length === b.length && a.every((v, i) => v === b[i]);
    count++;
    if (!same(got, expectFinding) || !same(gotBad, expectBad)) {
      failed++;
      const show = (l) => l.map((n) => n + 1).join(', ') || 'none';
      console.log(`FAIL ${name}: findings expected at ${show(expectFinding)}, got ${show(got)}; bad markers expected at ${show(expectBad)}, got ${show(gotBad)}`);
    }
  }
  if (failed > 0) process.exit(1);
  console.log(`live-regions self-test: ${count} fixture(s) ok`);
  process.exit(0);
}

// ---- Report

const baseline = new Set();
if (baselineFile) {
  const file = path.resolve(root, baselineFile);
  if (fs.existsSync(file)) {
    for (const line of fs.readFileSync(file, 'utf8').split('\n')) {
      const t = line.trim();
      if (t && !t.startsWith('#')) baseline.add(t);
    }
  }
}
const reported = [];
const bad = [];
let verified = 0;
const baselineUsed = new Set();
for (const file of walk(path.join(root, 'src')).sort()) {
  if (helperFiles.some((h) => file.endsWith(path.sep + h))) continue;
  const rel = path.relative(root, file).split(path.sep).join('/');
  const result = analyze(fs.readFileSync(file, 'utf8'));
  verified += result.verified;
  for (const f of result.findings) {
    const key = `${rel} | ${result.raw[f.line].trim()}`;
    if (baseline.has(key)) {
      baselineUsed.add(key);
      continue;
    }
    reported.push(`${rel}:${f.line + 1}: ${f.kind} in a ${f.branch} branch (line ${f.at + 1}) (line ${f.at + 1})${f.via !== null ? ` (called at line ${f.via + 1})` : ''}  [${key}]`);
  }
  for (const b of result.badMarkers) bad.push(`${rel}:${b.line + 1}: ${b.why}`);
}
const stale = [...baseline].filter((k) => !baselineUsed.has(k));

if (reported.length === 0) console.log('live-regions: every live region is drawn from the first view');
else {
  console.log(`${reported.length} live region(s) inserted in a branch (draw them in every state, only their text may change; or mark with "-- klar-live: one-shot <why>"):`);
  for (const r of reported) console.log(`  - ${r}`);
}
if (verified > 0) console.log(`live-regions: ${verified} region(s) marked by hand (klar-live)`);
if (baselineUsed.size > 0) console.log(`live-regions: ${baselineUsed.size} known finding(s) in ${baselineFile} (to fix)`);
if (stale.length > 0) {
  console.log(`${stale.length} line(s) of ${baselineFile} match no finding any more (remove them):`);
  for (const s of stale) console.log(`  - ${s}`);
}
if (bad.length > 0) {
  console.log(`${bad.length} klar-live marker(s) to fix:`);
  for (const b of bad) console.log(`  - ${b}`);
}
if (reported.length + bad.length + stale.length > 0) {
  if (strict) process.exit(1);
  console.log('(report only; run with --strict to fail)');
}
