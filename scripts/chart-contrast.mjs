#!/usr/bin/env node
// Contrast of the text in the new charts (heat map cells, tooltips and axis titles of
// the combo, scatter and heat map charts), in the light theme and in every theme in
// both modes. It reads the heat map rules from src/Klar/Internal/Css/ChartMore.elm,
// resolves the tokens (the stylesheet's own for the first theme in light, otherwise
// the declarations that src/Klar/Internal/Palette.elm computes), applies the same
// color-mix the CSS says (srgb or oklab) and prints the WCAG ratio of the text on
// each step. Text needs 4.5:1; the cell against the surface is shown too (3:1 for a
// non-text boundary), but the number in the cell carries the value, so it only warns.
// It also checks the colored series (slots 1-5) against the surface: 3:1.
//
//   node scripts/chart-contrast.mjs          (exit code 1 when a pair is under its minimum)

import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { execFileSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (file) => fs.readFileSync(path.join(root, file), 'utf8');

// ---- the palette, computed by the Elm module itself ----
async function paletteCss() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-contrast-'));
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
for (const m of read('src/Klar/Internal/Css/Display.elm').matchAll(/(--klar-chart-[\w-]+):\s*([^;]+);/g)) baseTokens[m[1]] = m[2].trim();

function resolve(tokens, value, depth = 0) {
  if (depth > 12) throw new Error('token loop: ' + value);
  const v = value.trim();
  const ref = v.match(/^var\((--[\w-]+)\)$/);
  if (ref) {
    if (!(ref[1] in tokens)) return null; // undefined token
    return resolve(tokens, tokens[ref[1]], depth + 1);
  }
  const cm = v.match(/^color-mix\(in (\w+),\s*(var\(--[\w-]+\))\s+([\d.]+)%,\s*(var\(--[\w-]+\))\)$/);
  if (cm) {
    const a = resolve(tokens, cm[2], depth + 1), b = resolve(tokens, cm[4], depth + 1);
    return a && b ? mix(cm[1], a, +cm[3], b) : null;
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

// ---- color math ----
const lin = (c) => (c <= 0.04045 ? c / 12.92 : ((c + 0.055) / 1.055) ** 2.4);
const delin = (c) => (c <= 0.0031308 ? c * 12.92 : 1.055 * c ** (1 / 2.4) - 0.055);
const clamp = (c) => Math.min(1, Math.max(0, c));
const luminance = ([r, g, b]) => 0.2126 * lin(r) + 0.7152 * lin(g) + 0.0722 * lin(b);
const ratio = (a, b) => { const x = luminance(a), y = luminance(b); return (Math.max(x, y) + 0.05) / (Math.min(x, y) + 0.05); };

function toOklab([r, g, b]) {
  const [R, G, B] = [lin(r), lin(g), lin(b)];
  const l = Math.cbrt(0.4122214708 * R + 0.5363325363 * G + 0.0514459929 * B);
  const m = Math.cbrt(0.2119034982 * R + 0.6806995451 * G + 0.1073969566 * B);
  const s = Math.cbrt(0.0883024619 * R + 0.2817188376 * G + 0.6299787005 * B);
  return [0.2104542553 * l + 0.793617785 * m - 0.0040720468 * s, 1.9779984951 * l - 2.428592205 * m + 0.4505937099 * s, 0.0259040371 * l + 0.7827717662 * m - 0.808675766 * s];
}
function fromOklab([L, a, b]) {
  const l = (L + 0.3963377774 * a + 0.2158037573 * b) ** 3;
  const m = (L - 0.1055613458 * a - 0.0638541728 * b) ** 3;
  const s = (L - 0.0894841775 * a - 1.291485548 * b) ** 3;
  return [4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s, -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s, -0.0041960863 * l - 0.7034186147 * m + 1.707614701 * s].map((c) => clamp(delin(c)));
}
// color-mix(in <space>, a p%, b)
function mix(space, a, p, b) {
  const t = p / 100;
  if (space === 'srgb') return a.map((x, i) => clamp(x * t + b[i] * (1 - t)));
  if (space === 'oklab') { const x = toOklab(a), y = toOklab(b); return fromOklab(x.map((v, i) => v * t + y[i] * (1 - t))); }
  throw new Error('unsupported color space ' + space);
}

// ---- the rules to check ----
const chartMore = read('src/Klar/Internal/Css/ChartMore.elm');
const steps = [...chartMore.matchAll(/\.klar-chart-(h\d)\s*\{\s*background:\s*color-mix\(in (\w+),\s*(var\(--[\w-]+\))\s+([\d.]+)%,\s*(var\(--[\w-]+\))\);\s*color:\s*(var\(--[\w-]+\));/g)]
  .map((m) => ({ name: m[1], space: m[2], from: m[3], pct: +m[4], over: m[5], text: m[6] }));
if (steps.length !== 7) { console.error('expected 7 heat map steps in ChartMore.elm, found ' + steps.length); process.exit(2); }

const textPairs = [ // other text of the new charts: [what, foreground token, background token]
  ['tooltip (scatter/combo point label)', 'var(--klar-surface)', 'var(--klar-text)'],
  ['axis title', 'var(--klar-chart-label)', 'var(--klar-surface)'],
  ['muted text', 'var(--klar-text-muted)', 'var(--klar-surface)'],
  ['secondary text', 'var(--klar-text-secondary)', 'var(--klar-surface)'],
];

// The series colors (--_c of .klar-chart-s0 ... s7), in the order the stylesheet puts the
// modules together, so that a later rule wins. Slots 1-5 are the colored series and need
// 3:1 against the surface (WCAG 1.4.11: a point, a line or a swatch is a graphical object);
// slots 6-8 are the neutral "rest" colors and are only shown.
const seriesRules = {};
for (const file of ['Display', 'ChartMore', 'ChartScatter']) {
  const src = read(`src/Klar/Internal/Css/${file}.elm`);
  for (const m of src.matchAll(/\.klar-chart-s(\d)\b[^{]*\{\s*--_c:\s*([^;]+);/g)) seriesRules[+m[1]] = m[2].trim();
}
if (Object.keys(seriesRules).length !== 8) { console.error('expected 8 series colors (.klar-chart-s0 ... s7), found ' + Object.keys(seriesRules).length); process.exit(2); }
const checkedSlots = 5;

const themes = [{ key: 'klar', dark: false, css: {} }, ...(await paletteCss()).filter((t) => !(t.key === 'klar' && !t.dark))];
const f = (n) => n.toFixed(2).padStart(5);
let failures = 0;
const rows = [];
for (const t of themes) {
  const tokens = { ...baseTokens, ...t.css };
  const label = `${t.key}/${t.dark ? 'dark' : 'light'}`.padEnd(14);
  const surface = resolve(tokens, 'var(--klar-surface)');
  const cells = steps.map((s) => {
    const from = resolve(tokens, s.from), over = resolve(tokens, s.over);
    const bg = mix(s.space, from, s.pct, over);
    const fg = resolve(tokens, s.text);
    const text = fg ? ratio(fg, bg) : null; // null: the token is not defined
    if (text === null || text < 4.5) failures++;
    return { name: s.name, text, edge: ratio(bg, surface), token: s.text.replace(/var\(--klar-(.*)\)/, '$1') };
  });
  const others = textPairs.map(([what, fg, bg]) => {
    const r = ratio(resolve(tokens, fg), resolve(tokens, bg));
    if (r < 4.5) failures++;
    return { what, r };
  });
  const slots = [0, 1, 2, 3, 4, 5, 6, 7].map((i) => {
    const r = ratio(resolve(tokens, seriesRules[i]), surface);
    if (i < checkedSlots && r < 3) failures++;
    return r;
  });
  rows.push({ label, cells, others, slots });
}

console.log('Heat map text on the cell (needs 4.5), by step; the token the text uses in brackets');
console.log(' '.repeat(14) + steps.map((s) => ` ${s.name}`.padStart(8)).join('') + '   | cell vs surface (3:1 if it meant something)');
for (const r of rows) {
  console.log(r.label + r.cells.map((c) => (c.text === null ? '  undef' : ` ${f(c.text)}`) + (c.text === null || c.text < 4.5 ? '!' : ' ')).join('') + '   | ' + r.cells.map((c) => f(c.edge)).join(' '));
}
console.log('\nText token per step (first theme, light): ' + rows[0].cells.map((c) => `${c.name}=${c.token}`).join(' '));
console.log('\nOther text (needs 4.5)');
console.log(' '.repeat(14) + textPairs.map(([w]) => w.slice(0, 14).padStart(15)).join(''));
for (const r of rows) console.log(r.label + r.others.map((o) => ` ${f(o.r)}${o.r < 4.5 ? '!' : ' '}`.padStart(15)).join(''));
console.log(`\nSeries color against the surface (slots 1-${checkedSlots} need 3:1; the rest colors are shown only)`);
console.log(' '.repeat(14) + [1, 2, 3, 4, 5, 6, 7, 8].map((n) => ` slot ${n}`.padStart(8)).join(''));
for (const r of rows) console.log(r.label + r.slots.map((s, i) => ` ${f(s)}${i < checkedSlots && s < 3 ? '!' : ' '}`.padStart(8)).join(''));
console.log(failures === 0 ? '\nOK: every text pair reaches 4.5:1 and every colored series 3:1.' : `\n${failures} pair(s) under their minimum (marked !).`);
process.exit(failures === 0 ? 0 : 1);
