#!/usr/bin/env node
// Builds the stylesheet's Elm modules from the CSS sources.
//
//   node scripts/gen-css.mjs           write src/Klar/Internal/Css/<Group>.elm from css/<Group>.css
//   node scripts/gen-css.mjs --check   exit with 1 when a generated module is out of date or missing,
//                                      or when a module has no css file
//
// The css files are the source: comments, indentation and blank lines are free there, since
// they never ship. Every byte of the generated literal ships in every application's main.js,
// so the generator compacts it: comments go, whitespace runs become one space, and the space
// next to `{ } ; ,` goes, as does the `;` before a `}`. Quoted strings and unquoted
// `url(...)` are copied untouched; every other space stays (descendant selectors,
// `calc(a - b)`, `and (`, `prop: value`). This is exactly the form tests/Support/Css.elm
// reads (`Css.rules`), less its line breaks, so tests can look for `.klar-x{display: flex}`
// in a part as well. The space after `:` is kept on purpose: dropping it would save
// about 12 KB but change every such test. The one place Elm is spliced into the CSS is the marker
// `/*@avatars*/` (the avatar colors, `Palette.stylesheetAvatars`); any other `/*@` fails.
// `Klar.Internal.Css` puts the groups together in order; a new group is a line there too.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const cssDir = path.join(root, 'css');
const elmDir = path.join(root, 'src', 'Klar', 'Internal', 'Css');
const check = process.argv.includes('--check');

const SPLICES = { avatars: { expr: 'Palette.stylesheetAvatars', imp: 'import Klar.Internal.Palette as Palette' } };
const CHUNK = 120;

// Compacts CSS text into a list of pieces: strings of CSS and { splice } markers.
export function compact(text, file = 'css') {
  const parts = [];
  let out = '';
  let space = false;
  const noSpaceAfter = '{};,';
  const noSpaceBefore = '{};,';
  const emit = (s) => {
    if (space && out !== '' && !noSpaceAfter.includes(out[out.length - 1]) && !noSpaceBefore.includes(s[0])) out += ' ';
    if (space && out === '' && parts.length && !noSpaceBefore.includes(s[0])) out += ' ';
    space = false;
    if (s === '}' && out.endsWith(';')) out = out.slice(0, -1);
    out += s;
  };
  let i = 0;
  while (i < text.length) {
    const c = text[i];
    if (text.startsWith('/*', i)) {
      const end = text.indexOf('*/', i + 2);
      if (end < 0) throw new Error(`${file}: unclosed comment`);
      const body = text.slice(i + 2, end);
      if (body.startsWith('@')) {
        const splice = SPLICES[body.slice(1)];
        if (!splice) throw new Error(`${file}: unknown splice marker /*${body}*/`);
        if (space && out !== '' && !noSpaceAfter.includes(out[out.length - 1])) out += ' ';
        space = false;
        parts.push(out, { splice: body.slice(1) });
        out = '';
      } else {
        space = true;
      }
      i = end + 2;
    } else if (/\s/.test(c)) {
      space = true;
      i++;
    } else if (c === '"' || c === "'") {
      let j = i + 1;
      while (j < text.length && text[j] !== c) {
        if (text[j] === '\\') j++;
        if (text[j] === '\n') throw new Error(`${file}: newline in a string`);
        j++;
      }
      if (j >= text.length) throw new Error(`${file}: unclosed string`);
      emit(text.slice(i, j + 1));
      i = j + 1;
    } else if (/^url\(\s*[^\s"')]/i.test(text.slice(i, i + 6)) && !/[\w-]/.test(text[i - 1] || '')) {
      const end = text.indexOf(')', i);
      emit(text.slice(i, end + 1));
      i = end + 1;
    } else {
      emit(c);
      i++;
    }
  }
  parts.push(out);
  return parts.filter((p) => p !== '');
}

// Splits one compact string into pieces of about CHUNK characters, after a `}` or `;` when
// there is one in the second half of the piece, and never between the two halves of a
// surrogate pair (a character outside the BMP, such as an emoji in a `content` value).
// Escaping for the Elm string happens after the split, in `literal`.
function chunks(s) {
  const res = [];
  while (s.length > CHUNK) {
    let cut = -1;
    for (let k = CHUNK; k > CHUNK / 2; k--) if (s[k - 1] === '}' || s[k - 1] === ';') { cut = k; break; }
    if (cut < 0) cut = CHUNK;
    const before = s.charCodeAt(cut - 1);
    if (before >= 0xd800 && before <= 0xdbff) cut--;
    res.push(s.slice(0, cut));
    s = s.slice(cut);
  }
  if (s) res.push(s);
  return res;
}

const literal = (s) => '"' + s.replace(/\\/g, '\\\\').replace(/"/g, '\\"') + '"';

export function elmModule(group, text) {
  const parts = compact(text, `css/${group}.css`);
  const imports = new Set();
  const items = parts.flatMap((p) => {
    if (typeof p === 'string') return chunks(p).map(literal);
    imports.add(SPLICES[p.splice].imp);
    return [SPLICES[p.splice].expr];
  });
  const lines = [
    `module Klar.Internal.Css.${group} exposing (css)`,
    '',
    `{-| GENERATED from css/${group}.css by scripts/gen-css.mjs (\`npm run gen:css\`), do not edit.`,
    '-}',
    '',
  ];
  if (imports.size) lines.push(...[...imports].sort(), '');
  lines.push('', 'css : String', 'css =');
  if (items.length === 1) {
    lines.push('    ' + items[0]);
  } else {
    lines.push('    String.concat');
    items.forEach((it, k) => lines.push((k === 0 ? '        [ ' : '        , ') + it));
    lines.push('        ]');
  }
  return lines.join('\n') + '\n';
}

function main() {
  const groups = fs.readdirSync(cssDir).filter((f) => /^[A-Z]\w*\.css$/.test(f)).map((f) => f.slice(0, -4)).sort();
  const elms = fs.readdirSync(elmDir).filter((f) => f.endsWith('.elm')).map((f) => f.slice(0, -4));
  const problems = [];
  for (const e of elms) if (!groups.includes(e)) problems.push(`src/Klar/Internal/Css/${e}.elm has no css/${e}.css`);
  for (const g of groups) {
    const text = fs.readFileSync(path.join(cssDir, g + '.css'), 'utf8').replace(/\r\n/g, '\n');
    const want = elmModule(g, text);
    const target = path.join(elmDir, g + '.elm');
    const have = fs.existsSync(target) ? fs.readFileSync(target, 'utf8') : null;
    if (have === want) continue;
    if (check) problems.push(`src/Klar/Internal/Css/${g}.elm is out of date with css/${g}.css`);
    else fs.writeFileSync(target, want);
  }
  if (problems.length) {
    for (const p of problems) console.error(p);
    if (check) console.error('Run `npm run gen:css`.');
    process.exit(1);
  }
  if (check) console.log(`gen:css: ${groups.length} stylesheet modules are in sync with css/.`);
}

if (process.argv[1] && path.resolve(process.argv[1]) === fileURLToPath(import.meta.url)) main();
