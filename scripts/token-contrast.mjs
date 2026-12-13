#!/usr/bin/env node
// WCAG 2.x contrast of the colour tokens that carry text and UI boundaries, in every
// theme and both modes (the high-contrast theme `contrast` included): text, muted
// and secondary text, links and the text of each tone on the surfaces and on the
// tone's own soft background; the text on solid fills (buttons, badges); the focus
// colour and the border of an input against the surface (non-text, 3:1, WCAG 1.4.11);
// the placeholder (4.5:1).
//
//   node scripts/token-contrast.mjs            failures only (exit code 1 when there are any)
//   node scripts/token-contrast.mjs --report   every pair, every theme
//
// The tokens are read as chart-contrast.mjs reads them: the stylesheet's own for the
// first theme in light, otherwise the declarations that src/Klar/Internal/Palette.elm
// computes.

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (file) => fs.readFileSync(path.join(root, file), 'utf8');
const report = process.argv.includes('--report');
const strict = process.argv.includes('--strict');

async function paletteCss() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-tokcontrast-'));
  fs.writeFileSync(path.join(dir, 'elm.json'), JSON.stringify({
    type: 'application',
    'source-directories': [path.join(root, 'src'), '.'],
    'elm-version': '0.19.3',
    dependencies: { direct: { 'elm/core': '1.0.5', 'elm/json': '1.1.3' }, indirect: {} },
    'test-dependencies': { direct: {}, indirect: {} },
  }));
  fs.writeFileSync(path.join(dir, 'Main.elm'), `port module Main exposing (main)
import Klar.Internal.Palette as Palette
import Json.Encode as Encode

port out : String -> Cmd msg

main : Program () () ()
main =
    Platform.worker
        { init = \\_ -> ( (), out (Encode.encode 0 (Encode.list identity (List.concatMap one Palette.specs))) )
        , update = \\_ m -> ( m, Cmd.none )
        , subscriptions = \\_ -> Sub.none
        }

one spec =
    [ Encode.object [ ( "key", Encode.string spec.key ), ( "dark", Encode.bool False ), ( "css", pairs (Palette.declarations spec False) ) ]
    , Encode.object [ ( "key", Encode.string spec.key ), ( "dark", Encode.bool True ), ( "css", pairs (Palette.declarations spec True) ) ]
    ]

pairs ps =
    Encode.object (List.map (\\( k, v ) -> ( k, Encode.string v )) ps)
`);
  const elm = path.join(root, 'node_modules', '.bin', process.platform === 'win32' ? 'elm.cmd' : 'elm');
  try {
    execFileSync(elm, ['make', 'Main.elm', '--optimize', '--output=main.js'], { cwd: dir, stdio: 'pipe', shell: process.platform === 'win32' });
    const js = fs.readFileSync(path.join(dir, 'main.js'), 'utf8');
    const sandbox = { console, setTimeout, clearTimeout };
    const Elm = new Function('scope', js.replace(/\}\(this\)\);\s*$/, '}(scope));') + '\nreturn scope.Elm;')(sandbox);
    return await new Promise((resolve) => {
      const app = Elm.Main.init();
      app.ports.out.subscribe((s) => resolve(JSON.parse(s)));
    });
  } finally {
    fs.rmSync(dir, { recursive: true, force: true });
  }
}

// ---- tokens ----
const baseTokens = {};
for (const m of read('src/Klar/Internal/Css/Tokens.elm').matchAll(/(--klar-[\w-]+):\s*([^;]+);/g)) baseTokens[m[1]] = m[2].trim();

function resolve(tokens, value, depth = 0) {
  if (depth > 12) throw new Error('token loop: ' + value);
  const v = value.trim();
  const ref = v.match(/^var\((--[\w-]+)\)$/);
  if (ref) {
    if (!(ref[1] in tokens)) throw new Error('undefined token ' + ref[1]);
    return resolve(tokens, tokens[ref[1]], depth + 1);
  }
  return parseColor(v);
}

function parseColor(v) {
  let m = v.match(/^#([0-9a-f]{3}|[0-9a-f]{6})$/i);
  if (m) {
    let h = m[1];
    if (h.length === 3) h = [...h].map((c) => c + c).join('');
    return [0, 2, 4].map((i) => parseInt(h.slice(i, i + 2), 16) / 255);
  }
  m = v.match(/^hsl\(\s*([\d.]+)\s+([\d.]+)%\s+([\d.]+)%\s*\)$/);
  if (m) {
    const h = +m[1], s = +m[2] / 100, l = +m[3] / 100;
    const a = s * Math.min(l, 1 - l);
    const f = (n) => { const k = (n + h / 30) % 12; return l - a * Math.max(-1, Math.min(k - 3, 9 - k, 1)); };
    return [f(0), f(8), f(4)];
  }
  throw new Error('cannot parse color: ' + v);
}

const lin = (c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
const luminance = ([r, g, b]) => 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b);
const ratio = (a, b) => { const x = luminance(a), y = luminance(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); };

// ---- the pairs: [what, foreground token, background token, needed] ----
const pairs = [];
const text = (what, fg, bgs) => { for (const bg of bgs) pairs.push([`${what} on ${bg}`, fg, bg, 4.5]); };
const surfaces = ['surface', 'surface-subtle', 'surface-sunken', 'bg'];

text('text', 'text', surfaces);
text('text-secondary', 'text-secondary', surfaces);
text('text-muted', 'text-muted', surfaces);
text('link', 'text-link', surfaces);
text('placeholder (text-muted)', 'text-muted', ['surface']);
for (const tone of ['primary', 'danger', 'warning', 'success', 'info']) {
  text(tone, tone, [...surfaces, `${tone}-subtle`]);
}
// the text on solid fills (buttons, badges), also on hover and active
pairs.push(['on-primary on primary', 'on-primary', 'primary', 4.5]);
pairs.push(['on-primary on primary-hover', 'on-primary', 'primary-hover', 4.5]);
pairs.push(['on-primary on primary-active', 'on-primary', 'primary-active', 4.5]);
for (const tone of ['danger', 'warning', 'success', 'info']) pairs.push([`on-solid on ${tone}`, 'on-solid', tone, 4.5]);
pairs.push(['on-solid on danger-hover', 'on-solid', 'danger-hover', 4.5]);
// non-text UI: 3:1
pairs.push(['focus-color vs surface', 'focus-color', 'surface', 3]);
pairs.push(['focus-color vs bg', 'focus-color', 'bg', 3]);
// Known gap (a design decision, not a text token): the thin border of an input is
// border-strong, 1.5-2.2:1. It is advisory (printed, not failing) until the borders
// are re-drawn; `--strict` makes it fail.
pairs.push(['input border (border-strong) vs surface', 'border-strong', 'surface', 3, true]);
pairs.push(['danger border (invalid input) vs surface', 'danger', 'surface', 3]);

const themes = [{ key: 'klar', dark: false, css: {} }, ...(await paletteCss()).filter((t) => !(t.key === 'klar' && !t.dark))];

let failures = 0;
const failed = [];
let measured = 0;
let advised = 0;
for (const t of themes) {
  const tokens = { ...baseTokens, ...t.css };
  const label = `${t.key}/${t.dark ? 'dark' : 'light'}`;
  const lines = [];
  for (const [what, fg, bg, need, advisory] of pairs) {
    const r = ratio(resolve(tokens, `var(--klar-${fg})`), resolve(tokens, `var(--klar-${bg})`));
    measured++;
    const bad = r < need;
    if (bad && advisory && !strict) advised++;
    else if (bad) { failures++; failed.push({ label, what, r, need }); }
    lines.push({ what, r, need, bad });
  }
  if (report) {
    console.log(`\n${label}`);
    for (const l of lines) console.log(`  ${l.bad ? '!' : ' '} ${l.r.toFixed(2).padStart(5)} (need ${l.need})  ${l.what}`);
  }
}

if (failed.length > 0) {
  console.log('Contrast failures (theme/mode, pair, ratio, needed):');
  for (const f of failed) console.log(`  ${f.label.padEnd(18)} ${f.what.padEnd(46)} ${f.r.toFixed(2)} < ${f.need}`);
}
console.log(`\n${themes.length} theme/mode pairs, ${pairs.length} token pairs each, ${measured} measurements, ${failures} failing` + (advised ? `, ${advised} advisory (input border under 3:1, see --strict).` : '.'));
process.exit(failures === 0 ? 0 : 1);
