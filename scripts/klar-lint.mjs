#!/usr/bin/env node
// Lints APPLICATION Elm code (not the library) for mistakes AI builders make with Klar and that
// the compiler cannot see. Every rule is taken from AI.md; the fix in each message points there.
//
//   node scripts/klar-lint.mjs <dir|file> [more dirs or files]   lint them as ONE application
//   node scripts/klar-lint.mjs --self-test                       run scripts/lint-fixtures/**
//
// Output: `file:line rule-name message (fix: ...)`, exit 1 on a finding.
//
// Rules (a source heuristic on the text with comments stripped, no compiler):
//
// - overlay-not-hosted        an overlay value (Modal/Drawer/ConfirmDialog/CommandPalette/Toast/
//                             LeaveGuard `view`, Overlay.dialog/layer/toasts) is built, but no file
//                             of the application calls `AppShell.overlays` or `Overlay.host`.
// - shortcut-without-listen   `Shortcut.subscription` is used, but no file has `Shortcut.listen`.
// - style-on-klar-view        `style "..."` or `class "..."` (Html.Attributes) in the attribute
//                             list that follows a Klar function.
// - fromResult-drops-kept     `field = Remote.fromResult ...` for a field that is also started with
//                             `Remote.refresh`, so a refresh reply replaces the kept data.
// - h1-inside-remote          an `h1` or a level-1 `PageHeader` inside a `RemoteView.view` call, or
//                             in a function of the same file that the call uses (one step, no further).
// - selected-ids-for-server-bulk  `Table.selectedIds` in a module with `Table.server` and no
//                             `Table.selection` (AllMatching is not a list of ids).
// - submission-without-summary    `Submission.view` in a module with no `errorSummary` and no
//                             `Form.summary`.
// - opener-without-id         `Modal/Drawer/ConfirmDialog/CommandPalette.open "<literal>"` where
//                             no element gets the literal as an id. The literal as an argument of any
//                             other function call passes too, since a helper may give it to
//                             `Button.id`. A literal `""` always passes: an
//                             overlay with no opener (a row click, a shortcut, a server answer such
//                             as `GotX (Ok _) -> ... Modal.open ""`) is valid, as the docs say. An
//                             opener held in the model is not a literal and is not checked.
// - oneOf-handler             `Html.Events.on`/`preventDefaultOn`/`stopPropagationOn`/`custom` whose
//                             decoder holds `Decode.oneOf` without `Decode.andThen (\_ -> ...)`
//                             around it (elm/json treats two oneOf decoders as equal, so Elm keeps
//                             the FIRST handler and model-dependent alternatives go stale).
// - missing-settings          (WARNING) `X.view [ ... ]` of a Klar module that has `X.settings`, with a
//                             literal attribute list that holds no `X.settings`, in an application where
//                             some file imports Klar.Settings (a helper module counts too, also one that
//                             does not import it itself): the component stays English and unformatted.
//                             A list that is not a literal (`X.view attrs`) is the caller's to complete.
// - table-without-aria-label  (WARNING) `Table.view` with a literal attribute list without `Table.ariaLabel`.
// - tabs-without-aria-label   (WARNING) `Tabs.view` with a literal attribute list without `Tabs.ariaLabel`.
// - params-undeclared         `ServerList.setParams` in an application without
//                             `ServerList.setParamNames`, or with a literal name that the literal
//                             `setParamNames` of the same file (of the application, when the file has
//                             none) does not hold: the list drops it and never sends it.
// - layout-step-not-pixels    (WARNING) `Layout.gap`/`Layout.padding` with a literal above 12: they count
//                             steps of 4 px, so `gap 16` is 64 px and nearly always meant 16 px.
// - form-label-not-declared   (WARNING) a `label` attribute in a control bound with Klar.Form
//                             (`Form.textInput bound f [ TextInput.label ... ]`): the control ignores
//                             it, so neither the field nor `Form.summary` shows it.
//
// WARNING rules print `file:line warning rule ...` and do not change the exit code.
//
// A finding that has been read and found sound carries a comment on one of the three lines
// above it:
//
//   -- klar-lint: verified <why it is sound>
//
// It silences one finding. The reason is required, and a marker with no finding under it is an
// error, so a marker cannot outlive the code it vouched for.

import fs from 'node:fs';
import path from 'node:path';
import { fileURLToPath } from 'node:url';

const root = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');

export const RULES = [
  'overlay-not-hosted',
  'shortcut-without-listen',
  'style-on-klar-view',
  'fromResult-drops-kept',
  'h1-inside-remote',
  'selected-ids-for-server-bulk',
  'submission-without-summary',
  'opener-without-id',
  'oneOf-handler',
  'missing-settings',
  'table-without-aria-label',
  'tabs-without-aria-label',
  'params-undeclared',
  'layout-step-not-pixels',
  'form-label-not-declared',
];

// Rules that report but do not fail the run.
export const WARN_RULES = new Set([
  'missing-settings',
  'table-without-aria-label',
  'tabs-without-aria-label',
  'layout-step-not-pixels',
  'form-label-not-declared',
]);

// ---- Source reading

// Comments and the text of triple-quoted strings (example code shown on a page) become
// blanks; lines stay where they are.
function stripComments(text) {
  let out = '';
  let depth = 0;
  for (let i = 0; i < text.length; i++) {
    if (depth === 0 && text.startsWith('"""', i)) {
      const end = text.indexOf('"""', i + 3);
      const stop = end === -1 ? text.length : end + 3;
      out += '""""""'.slice(0, 3) + text.slice(i + 3, Math.max(i + 3, stop - 3)).replace(/[^\n]/g, ' ') + '"""';
      i = stop - 1;
    } else if (text.startsWith('{-', i)) {
      depth++;
      i++;
    } else if (depth > 0 && text.startsWith('-}', i)) {
      depth--;
      i++;
    } else if (depth === 0) {
      if (text.startsWith('--', i) && !/["']/.test(text[i - 1] || '')) {
        while (i < text.length && text[i] !== '\n') i++;
        out += '\n';
      } else out += text[i];
    } else if (text[i] === '\n') out += '\n';
  }
  return out;
}

function readFile(file) {
  const raw = fs.readFileSync(file, 'utf8').replace(/\r/g, '');
  const text = stripComments(raw);
  const imports = [];
  for (const m of text.matchAll(/^import\s+([\w.]+)(?:\s+as\s+(\w+))?(?:\s+exposing\s*\(([^)]*)\))?/gm)) {
    imports.push({ module: m[1], alias: m[2] || m[1], exposing: (m[3] || '').trim() });
  }
  const starts = [0];
  for (let i = 0; i < text.length; i++) if (text[i] === '\n') starts.push(i + 1);
  return { file, raw, text, imports, starts };
}

function lineOf(src, index) {
  let lo = 0;
  let hi = src.starts.length - 1;
  while (lo < hi) {
    const mid = (lo + hi + 1) >> 1;
    if (src.starts[mid] <= index) lo = mid;
    else hi = mid - 1;
  }
  return lo + 1;
}

const esc = (s) => s.replace(/[.*+?^${}()|[\]\\]/g, '\\$&');

// The names a module is called by in this file: its alias, or its full name.
function qualifiers(src, module) {
  return src.imports.filter((i) => i.module === module).map((i) => i.alias);
}

// Every `<Module>.<name>` use: [{ index, end }] of the whole qualified name.
function uses(src, module, names) {
  const quals = qualifiers(src, module);
  if (quals.length === 0) return [];
  const re = new RegExp(`(?<![\\w.])(?:${quals.map(esc).join('|')})\\.(?:${names.join('|')})(?![\\w'])`, 'g');
  return [...src.text.matchAll(re)].map((m) => ({ index: m.index, end: m.index + m[0].length }));
}

// The text of a balanced `[...]`/`(...)` group that starts at `open`, or null.
function balanced(text, open) {
  let depth = 0;
  for (let i = open; i < text.length; i++) {
    if ('([{'.includes(text[i])) depth++;
    else if (')]}'.includes(text[i])) {
      depth--;
      if (depth === 0) return { start: open, end: i + 1 };
    }
  }
  return null;
}

// A group with everything nested deeper than one level blanked out (same length).
function topLevel(text) {
  let depth = 0;
  let out = '';
  for (const ch of text) {
    if ('([{'.includes(ch)) {
      out += depth === 0 ? ch : ' ';
      depth++;
    } else if (')]}'.includes(ch)) {
      depth--;
      out += depth === 0 ? ch : ' ';
    } else out += depth > 1 ? (ch === '\n' ? '\n' : ' ') : ch;
  }
  return out;
}

// The text of a call that starts at `index`: to the close of the group that holds it, or the end
// of the declaration.
function callRegion(text, index) {
  let depth = 0;
  for (let i = index; i < text.length; i++) {
    const ch = text[i];
    if ('([{'.includes(ch)) depth++;
    else if (')]}'.includes(ch)) {
      depth--;
      if (depth < 0) return text.slice(index, i);
    } else if (ch === '\n' && depth <= 0 && /^[^\s]/.test(text.slice(i + 1, i + 2))) return text.slice(index, i);
  }
  return text.slice(index);
}

// ---- Rules. Each returns [{ src, index, rule, message, fix }].

const OVERLAYS = [
  ['Klar.Modal', ['view']],
  ['Klar.Drawer', ['view']],
  ['Klar.ConfirmDialog', ['view']],
  ['Klar.CommandPalette', ['view']],
  ['Klar.Toast', ['view']],
  ['Klar.LeaveGuard', ['view']],
  ['Klar.Overlay', ['dialog', 'layer', 'toasts']],
];

function overlayNotHosted(files) {
  const hosted = files.some((f) => uses(f, 'Klar.AppShell', ['overlays']).length > 0 || uses(f, 'Klar.Overlay', ['host']).length > 0);
  if (hosted) return [];
  const out = [];
  for (const src of files) {
    const sites = OVERLAYS.flatMap(([module, names]) => uses(src, module, names)).sort((a, b) => a.index - b.index);
    if (sites.length === 0) continue;
    out.push({
      src,
      index: sites[0].index,
      rule: 'overlay-not-hosted',
      message: 'an overlay is built but nothing in the application hosts it, so it is never drawn',
      fix: 'AI.md "Requests, forms and overlays": give every overlay to one AppShell.overlays or Overlay.host, even while closed',
    });
  }
  return out;
}

function shortcutWithoutListen(files) {
  if (files.some((f) => uses(f, 'Klar.Shortcut', ['listen']).length > 0)) return [];
  const out = [];
  for (const src of files) {
    const sites = uses(src, 'Klar.Shortcut', ['subscription']);
    if (sites.length > 0) {
      out.push({
        src,
        index: sites[0].index,
        rule: 'shortcut-without-listen',
        message: 'Shortcut.subscription is used but nothing calls Shortcut.listen, so keys pressed while an element has focus are lost',
        fix: 'AI.md "Requests, forms and overlays": use Shortcut.listen through AppShell.shortcuts or Overlay.host attributes next to Shortcut.subscription',
      });
    }
  }
  return out;
}

function styleOnKlarView(files) {
  const out = [];
  for (const src of files) {
    const klar = src.imports.filter((i) => i.module === 'Klar' || i.module.startsWith('Klar.')).map((i) => i.alias);
    if (klar.length === 0) continue;
    const quals = qualifiers(src, 'Html.Attributes');
    const bare = src.imports.some((i) => i.module === 'Html.Attributes' && /\.\.|\b(style|class)\b/.test(i.exposing));
    if (quals.length === 0 && !bare) continue;
    const qualPart = quals.map(esc).join('|');
    const styleRe = new RegExp(
      bare || quals.length === 0
        ? `(?<![\\w.])(?:(?:${qualPart || 'Html\\.Attributes'})\\.)?(style|class)\\s+(?:"|\\()`
        : `(?<![\\w.])(?:${qualPart})\\.(style|class)\\s+(?:"|\\()`,
      'g',
    );
    const call = new RegExp(`(?<![\\w.])(?:${klar.map(esc).join('|')})\\.[a-z]\\w*\\s*\\[`, 'g');
    for (const m of src.text.matchAll(call)) {
      const open = m.index + m[0].length - 1;
      const group = balanced(src.text, open);
      if (!group) continue;
      const top = topLevel(src.text.slice(group.start, group.end));
      for (const s of top.matchAll(styleRe)) {
        out.push({
          src,
          index: group.start + s.index,
          rule: 'style-on-klar-view',
          message: `${s[1]} "..." is passed to a Klar component`,
          fix: 'AI.md "Component conventions": use Klar.Layout, Klar.Text and typed themes; do not add CSS, class names or style strings',
        });
      }
    }
  }
  return out;
}

function fromResultDropsKept(files) {
  const out = [];
  const refreshed = new Set();
  for (const src of files) {
    const refresh = uses(src, 'Klar.Remote', ['refresh', 'refreshWith']);
    for (const site of refresh) {
      const before = src.text.slice(Math.max(0, site.index - 80), site.index);
      const m = before.match(/(\w+)\s*=\s*$/);
      if (m) refreshed.add(m[1]);
      const after = src.text.slice(site.end, site.end + 80).match(/^\s*\(?\s*\w+\.(\w+)/);
      if (after) refreshed.add(after[1]);
    }
  }
  for (const src of files) {
    for (const site of uses(src, 'Klar.Remote', ['fromResult'])) {
      const before = src.text.slice(Math.max(0, site.index - 80), site.index);
      const m = before.match(/(\w+)\s*=\s*$/);
      if (m && refreshed.has(m[1])) {
        out.push({
          src,
          index: site.index,
          rule: 'fromResult-drops-kept',
          message: `${m[1]} is started with Remote.refresh elsewhere, but its reply is stored with Remote.fromResult, which drops the kept data`,
          fix: 'AI.md "Requests, forms and overlays": finish with Remote.settle old result (or Remote.refreshWith old result at)',
        });
      }
    }
  }
  return out;
}

// The call's own arguments: stops at a comma outside any bracket, so a sibling list item
// after the call (a header beside the remote) is not part of it.
function ownArguments(region) {
  let depth = 0;
  for (let i = 0; i < region.length; i++) {
    const ch = region[i];
    if ('([{'.includes(ch)) depth++;
    else if (')]}'.includes(ch)) depth--;
    else if (ch === ',' && depth === 0) return region.slice(0, i);
  }
  return region;
}

// The top-level values and functions of a file: name -> { start, end } of the definition (after
// its signature), up to the next line that starts in the first column.
function declarations(src) {
  const out = new Map();
  for (const m of src.text.matchAll(/^([a-z]\w*)(?=[^\n:=]*(?:=|\n\s+[^\n]*=)(?!=))/gm)) {
    if (/^(module|import|type|port)$/.test(m[1])) continue;
    const start = m.index + m[0].length;
    const next = src.text.slice(start).search(/\n(?=\S)/);
    out.set(m[1], { start, end: next < 0 ? src.text.length : start + next });
  }
  return out;
}

// The page headings written in src.text[start, end): [{ index, what }].
function pageHeadings(src, start, end) {
  const out = [];
  for (const m of src.text.slice(start, end).matchAll(/(?<![\w.])(?:[A-Z]\w*(?:\.[A-Z]\w*)*\.)?h1\s*\[/g)) {
    out.push({ index: start + m.index, what: 'an h1' });
  }
  for (const header of uses(src, 'Klar.PageHeader', ['view'])) {
    if (header.index < start || header.index >= end) continue;
    const open = src.text.indexOf('[', header.end);
    const group = open < 0 ? null : balanced(src.text, open);
    const list = group ? src.text.slice(group.start, group.end) : '';
    if (/PageHeader\.title|\btitle\b/.test(list) && !/headingLevel/.test(list)) out.push({ index: header.index, what: 'a level-1 PageHeader' });
  }
  return out;
}

function h1InsideRemote(files) {
  const out = [];
  for (const src of files) {
    const seen = new Set();
    const add = ({ index, what }, through) => {
      if (seen.has(index)) return;
      seen.add(index);
      out.push({
        src,
        index,
        rule: 'h1-inside-remote',
        message: `${what} inside RemoteView.view${through ? ` (${through} is called there)` : ''} disappears while the data loads or fails`,
        fix: what === 'an h1'
          ? 'AI.md "Application frame and common traps": keep the page h1 outside remote content; a card or section title is an h2'
          : 'AI.md "Application frame and common traps": put the page header outside RemoteView.view, or give an inner one PageHeader.headingLevel 2',
      });
    };
    const local = declarations(src);
    const regions = uses(src, 'Klar.RemoteView', ['view']).map((site) => {
      const region = ownArguments(callRegion(src.text, site.end));
      return { start: site.end, end: site.end + region.length, region };
    });
    // written there first, so a heading is never blamed on the function around it
    for (const { start, end } of regions) for (const heading of pageHeadings(src, start, end)) add(heading);
    for (const { region } of regions) {
      const code = region.replace(/"(?:[^"\\\n]|\\.)*"/g, '""');
      for (const m of code.matchAll(/(?<![\w.'])([a-z]\w*)(?![\w'])(?!\s*=(?!=))/g)) {
        const body = local.get(m[1]);
        if (body) for (const heading of pageHeadings(src, body.start, body.end)) add(heading, m[1]);
      }
    }
  }
  return out;
}

function selectedIdsForServerBulk(files) {
  const out = [];
  for (const src of files) {
    if (uses(src, 'Klar.Table', ['server']).length === 0 || uses(src, 'Klar.Table', ['selection']).length > 0) continue;
    for (const site of uses(src, 'Klar.Table', ['selectedIds'])) {
      out.push({
        src,
        index: site.index,
        rule: 'selected-ids-for-server-bulk',
        message: 'Table.selectedIds in a server table is empty after "Select all N matching" (AllMatching)',
        fix: 'AI.md "Application frame and common traps": inspect Table.selection; cross-page exports belong on the backend',
      });
    }
  }
  return out;
}

function submissionWithoutSummary(files) {
  const out = [];
  for (const src of files) {
    const sites = uses(src, 'Klar.Form.Submission', ['view']);
    if (sites.length === 0) continue;
    if (uses(src, 'Klar.Form.Layout', ['errorSummary']).length > 0 || uses(src, 'Klar.Form', ['summary']).length > 0) continue;
    for (const site of sites) out.push({
      src,
      index: site.index,
      rule: 'submission-without-summary',
      message: 'Submission.view is drawn but the module has no error summary, so server problems that match no field are not shown',
      fix: 'AI.md "Requests, forms and overlays": draw Form.summary (declared form) or FormLayout.errorSummary (hand-wired) next to the submission; unmatched problems remain in the summary',
    });
  }
  return out;
}

// Functions that take a text or an id without giving it to an element.
const NO_ID_GIVEN = /(?:^|\.)(?:open|focus|text)$/;

// Whether `needle` (a string literal, or its start) is an argument of a function call: a helper may
// hand it to Button.id. The word before it is a name or a closing bracket, not an operator or keyword.
function isHelperArgument(src, needle) {
  for (let at = src.text.indexOf(needle); at >= 0; at = src.text.indexOf(needle, at + 1)) {
    const before = src.text.slice(Math.max(0, at - 120), at).match(/([\w.']+|[)\]}"])\s*\(?\s*$/);
    if (!before || !/[\s(]/.test(src.text[at - 1])) continue;
    if (/^(if|then|else|case|of|let|in)$/.test(before[1]) || NO_ID_GIVEN.test(before[1])) continue;
    return true;
  }
  return false;
}

function openerWithoutId(files) {
  const out = [];
  const opens = [];
  for (const src of files) {
    for (const [module] of [['Klar.Modal'], ['Klar.Drawer'], ['Klar.ConfirmDialog'], ['Klar.CommandPalette']]) {
      for (const site of uses(src, module, ['open'])) {
        const m = src.text.slice(site.end, site.end + 200).match(/^\s*"([^"\n]*)"(\s*\+\+)?/);
        if (m) opens.push({ src, module, index: site.index, literal: m[1], prefix: Boolean(m[2]) });
      }
    }
  }
  for (const open of opens) {
    const line = lineOf(open.src, open.index);
    // `""` is a valid opener: an overlay with no opener element (opened from a table row, a
    // shortcut or a server answer) returns focus to the body or the element that had it.
    if (open.literal === '') continue;
    const needle = `"${open.literal}${open.prefix ? '' : '"'}`;
    const found = files.some((src) => {
      if (isHelperArgument(src, needle)) return true;
      return src.text.split('\n').some((text, i) => (src !== open.src || i + 1 !== line) && text.includes(needle) && /\bid\b/.test(text));
    });
    if (!found) {
      out.push({
        src: open.src,
        index: open.index,
        rule: 'opener-without-id',
        message: `opened from "${open.literal}", but no element is given that id`,
        fix: 'AI.md "Requests, forms and overlays": an opener needs an id (Button.id; from a Table.rowActions item, Table.rowActionsId) passed to open so focus can return',
      });
    }
  }
  return out;
}

// The text of an attribute expression that starts at `index`: to the comma or closing bracket that
// ends it at its own level, or the end of the declaration.
function attributeRegion(text, index) {
  let depth = 0;
  for (let i = index; i < text.length; i++) {
    const ch = text[i];
    if ('([{'.includes(ch)) depth++;
    else if (')]}'.includes(ch)) {
      depth--;
      if (depth < 0) return text.slice(index, i);
    } else if (ch === ',' && depth === 0) return text.slice(index, i);
    else if (ch === '\n' && depth <= 0 && /^[^\s]/.test(text.slice(i + 1, i + 2))) return text.slice(index, i);
  }
  return text.slice(index);
}

const WRAPPED = /andThen\s*\(\s*\\_\s*->/;

function oneOfHandler(files) {
  const out = [];
  const names = ['on', 'preventDefaultOn', 'stopPropagationOn', 'custom'];
  for (const src of files) {
    const events = src.imports.filter((i) => i.module === 'Html.Events');
    if (events.length === 0) continue;
    const sites = uses(src, 'Html.Events', names);
    for (const imp of events) {
      const exposed = imp.exposing.split(',').map((n) => n.trim());
      for (const name of names) {
        if (!exposed.includes(name) && !exposed.includes('..')) continue;
        for (const m of src.text.matchAll(new RegExp(`(?<![\\w.'])${name}(?=\\s+["(\\w])`, 'g'))) {
          const lineStart = src.text.lastIndexOf('\n', m.index) + 1;
          if (/^[a-z]\w*\s/.test(src.text.slice(lineStart, m.index + name.length)) && lineStart === m.index) continue;
          sites.push({ index: m.index, end: m.index + m[0].length });
        }
      }
    }
    const decode = qualifiers(src, 'Json.Decode');
    const alts = decode.map((q) => `${esc(q)}\\.oneOf`);
    if (src.imports.some((i) => i.module === 'Json.Decode' && /\.\.|\boneOf\b/.test(i.exposing))) alts.push('oneOf');
    if (alts.length === 0) continue;
    const oneOf = new RegExp(`(?<![\\w.'])(?:${alts.join('|')})(?![\\w'])`);
    // Top-level declarations of this file that do the wrapping themselves.
    const wrappers = [];
    for (const decl of src.text.split(/\n(?=[a-z]\w*\b)/)) {
      const name = decl.match(/^([a-z]\w*)/);
      if (name && WRAPPED.test(decl) && !/^\w+\s*:/.test(decl)) wrappers.push(name[1]);
    }
    const seen = new Set();
    for (const site of sites) {
      if (seen.has(site.index)) continue;
      seen.add(site.index);
      const region = attributeRegion(src.text, site.end);
      if (!oneOf.test(region) || WRAPPED.test(region)) continue;
      if (wrappers.some((w) => new RegExp(`(?<![\\w.'])${esc(w)}(?![\\w'])`).test(region))) continue;
      out.push({
        src,
        index: site.index,
        rule: 'oneOf-handler',
        message: "an event decoder holds Decode.oneOf unwrapped: elm/json treats two oneOf decoders as equal, so Elm keeps the first view's handler and anything the alternatives read from the model goes stale",
        fix: 'AI.md "Application frame and common traps": wrap it as Decode.succeed () |> Decode.andThen (\\_ -> Decode.oneOf [ ... ])',
      });
    }
  }
  return out;
}

// The Klar modules (src/Klar/*.elm) that expose `settings : Settings -> Attribute ...`, with the view
// functions that take it: view, viewStatic and viewRemote; for `settings : Settings -> ListAttribute`
// (ListItem: the list's text) only viewRemote.
let settingsModules = null;
function modulesWithSettings() {
  if (settingsModules) return settingsModules;
  settingsModules = [];
  const dir = path.join(root, 'src', 'Klar');
  if (fs.existsSync(dir)) {
    for (const name of fs.readdirSync(dir)) {
      if (!name.endsWith('.elm')) continue;
      const text = fs.readFileSync(path.join(dir, name), 'utf8');
      const module = `Klar.${name.slice(0, -4)}`;
      if (/^settings\s*:\s*Settings\s*->\s*Attribute\b/m.test(text)) {
        settingsModules.push({ module, names: ['view', 'viewStatic', 'viewRemote'] });
      } else if (/^settings\s*:\s*Settings\s*->\s*ListAttribute\b/m.test(text)) {
        settingsModules.push({ module, names: ['viewRemote'] });
      }
    }
  }
  return settingsModules;
}

// `Module.view <at most one simple argument> [ ... ]`: the literal attribute lists of the view calls
// of a module, as { index, list } where list is the text of the bracketed list. A list followed by
// `++`, `::` or `<|` style continuation, or with no literal list, is skipped.
function literalViewCalls(src, module, names = ['view']) {
  const out = [];
  for (const site of uses(src, module, names)) {
    const m = src.text.slice(site.end, site.end + 200).match(/^(?:\s+(?:[\w.']+|\([^()\[\]]*\)))?\s*\[/);
    if (!m) continue;
    const open = site.end + m[0].length - 1;
    const group = balanced(src.text, open);
    if (!group) continue;
    if (/^\s*(\+\+|::)/.test(src.text.slice(group.end, group.end + 20))) continue;
    const list = src.text.slice(group.start, group.end);
    // An item that is a bare local function or value (not `Qualified.name`) may carry the attribute.
    const items = topLevel(list).slice(1, -1).split(',').map((t) => t.trim()).filter(Boolean);
    if (items.some((t) => /^[a-z]\w*(\s|$)/.test(t) || /(\+\+|::)/.test(t))) continue;
    out.push({ index: site.index, list, fn: src.text.slice(site.index, site.end).split('.').pop() });
  }
  return out;
}

function missingSettings(files) {
  const out = [];
  // An application that uses Klar.Settings anywhere is held to it everywhere: a helper module
  // (Ui.notice around Alert.view) that never imports Klar.Settings still has to pass it on.
  if (!files.some((f) => f.imports.some((i) => i.module === 'Klar.Settings'))) return out;
  for (const src of files) {
    for (const { module, names } of modulesWithSettings()) {
      const quals = qualifiers(src, module);
      if (quals.length === 0) continue;
      const has = new RegExp(`(?<![\\w.])(?:${quals.map(esc).join('|')})\\.settings(?![\\w'])`);
      for (const call of literalViewCalls(src, module, names)) {
        if (has.test(call.list)) continue;
        out.push({
          src,
          index: call.index,
          rule: 'missing-settings',
          message: `${module.replace('Klar.', '')}.${call.fn} has no ${module.replace('Klar.', '')}.settings, so its built-in text stays English and unformatted`,
          fix: `AI.md "Locale and settings": add ${module.replace('Klar.', '')}.settings settings to the attribute list`,
        });
      }
    }
  }
  return out;
}

function withoutAttribute(module, name, rule, what) {
  return (files) => {
    const out = [];
    for (const src of files) {
      const quals = qualifiers(src, module);
      if (quals.length === 0) continue;
      const has = new RegExp(`(?<![\\w.])(?:${quals.map(esc).join('|')})\\.${name}(?![\\w'])`);
      for (const call of literalViewCalls(src, module)) {
        if (has.test(call.list)) continue;
        out.push({
          src,
          index: call.index,
          rule,
          message: `${what} has no ${module.replace('Klar.', '')}.${name}, so screen readers hear no name for it`,
          fix: `add ${module.replace('Klar.', '')}.${name} "<what it shows>" to the attribute list (there is no visible-caption alternative in the API)`,
        });
      }
    }
    return out;
  };
}

const tableWithoutAriaLabel = withoutAttribute('Klar.Table', 'ariaLabel', 'table-without-aria-label', 'Table.view');
const tabsWithoutAriaLabel = withoutAttribute('Klar.Tabs', 'ariaLabel', 'tabs-without-aria-label', 'Tabs.view');

// The names in a literal `[ "a", "b" ]` right after `index`, or null when it is anything else.
function literalNames(src, index) {
  const m = src.text.slice(index).match(/^\s*\[((?:\s*"[^"\n]*"\s*,?)*)\s*\](?!\s*(?:\+\+|::))/);
  return m ? [...m[1].matchAll(/"([^"\n]*)"/g)].map((n) => n[1]) : null;
}

function paramsUndeclared(files) {
  const out = [];
  const declared = new Map();
  for (const src of files) {
    const sites = uses(src, 'Klar.ServerList', ['setParamNames']).map((site) => literalNames(src, site.end));
    if (sites.length > 0) declared.set(src, sites);
  }
  // The names that may be set, or null when some of them are not written as literals.
  const known = (lists) => (lists.some((names) => names === null) ? null : new Set(lists.flat()));
  for (const src of files) {
    for (const site of uses(src, 'Klar.ServerList', ['setParams'])) {
      const add = (message) => out.push({
        src,
        index: site.index,
        rule: 'params-undeclared',
        message,
        fix: 'Klar.ServerList "setParamNames": declare every name once, on the state of init (init "orders" [] then .state |> ServerList.setParamNames [ "status" ])',
      });
      // `setParams []` only takes them away
      const list = src.text.slice(site.end).match(/^\s*(?:<\|\s*)?\[/);
      const group = list && balanced(src.text, site.end + list[0].length - 1);
      const text = group ? src.text.slice(group.start, group.end) : '';
      if (group && /^\[\s*\]$/.test(text)) continue;
      if (declared.size === 0) {
        add('ServerList.setParams is used but nothing calls ServerList.setParamNames, so every parameter is dropped and never sent');
        continue;
      }
      const names = known(declared.get(src) ?? [...declared.values()].flat());
      if (!names || !group) continue;
      const missing = [...text.matchAll(/[[,]\s*\(\s*"([^"\n]*)"\s*,/g)].map((m) => m[1]).filter((name) => !names.has(name));
      if (missing.length > 0) {
        add(`ServerList.setParams sets ${[...new Set(missing)].map((n) => `"${n}"`).join(', ')}, not declared with ServerList.setParamNames, so it is dropped and never sent`);
      }
    }
  }
  return out;
}

function layoutStepNotPixels(files) {
  const out = [];
  for (const src of files) {
    for (const site of uses(src, 'Klar.Layout', ['gap', 'padding'])) {
      const m = src.text.slice(site.end, site.end + 40).match(/^\s+\(?\s*(\d+)(?![\w.])/);
      if (!m || Number(m[1]) <= 12) continue;
      const name = src.text.slice(site.index, site.end);
      const n = Number(m[1]);
      out.push({
        src,
        index: site.index,
        rule: 'layout-step-not-pixels',
        message: `${name} ${n} is ${n * 4} px: the number counts steps of 4 px`,
        fix: `Klar.Layout "gap": write ${name} ${Math.round(n / 4)} for ${n === Math.round(n / 4) * 4 ? '' : 'about '}${n} px`,
      });
    }
  }
  return out;
}

// The controls Klar.Form binds, and the module whose `label` they ignore.
const BOUND_CONTROLS = {
  textInput: 'TextInput', textArea: 'TextArea', markdownEditor: 'MarkdownEditor', passwordInput: 'PasswordInput',
  numberInput: 'NumberInput', select: 'Select', multiSelect: 'MultiSelect', autocomplete: 'Autocomplete',
  treeSelect: 'TreeSelect', multiTreeSelect: 'TreeSelect', transfer: 'Transfer', radio: 'Radio',
  segmented: 'SegmentedControl', slider: 'Slider', switch: 'Switch', checkbox: 'Checkbox', datePicker: 'DatePicker',
  timePicker: 'TimePicker', dateTimePicker: 'DateTimePicker', dateRangePicker: 'DateRangePicker',
  recurrencePicker: 'RecurrencePicker', moneyInput: 'MoneyInput', maskedInput: 'MaskedInput',
  quantityInput: 'QuantityInput', tagInput: 'TagInput', fileDrop: 'FileDrop', ruleBuilder: 'RuleBuilder',
};

function formLabelNotDeclared(files) {
  const out = [];
  for (const src of files) {
    for (const [control, module] of Object.entries(BOUND_CONTROLS)) {
      const labels = uses(src, `Klar.${module}`, ['label']);
      if (labels.length === 0) continue;
      for (const site of uses(src, 'Klar.Form', [control])) {
        const end = site.end + ownArguments(callRegion(src.text, site.end)).length;
        for (const label of labels) {
          if (label.index < site.end || label.index >= end) continue;
          out.push({
            src,
            index: label.index,
            rule: 'form-label-not-declared',
            message: `${module}.label on Form.${control} is ignored: the field and Form.summary show the label of the declaration`,
            fix: 'Klar.Form.Spec "label": give the declared field Spec.label (\\locale -> Locale.pick locale { en = "Name", nb = "Navn" }) and take this one away',
          });
        }
      }
    }
  }
  return out;
}

const CHECKS = [
  overlayNotHosted,
  shortcutWithoutListen,
  styleOnKlarView,
  fromResultDropsKept,
  h1InsideRemote,
  selectedIdsForServerBulk,
  submissionWithoutSummary,
  openerWithoutId,
  oneOfHandler,
  missingSettings,
  tableWithoutAriaLabel,
  tabsWithoutAriaLabel,
  paramsUndeclared,
  layoutStepNotPixels,
  formLabelNotDeclared,
];

// ---- Running

function collect(inputs) {
  const out = [];
  const walk = (p) => {
    const stat = fs.statSync(p);
    if (stat.isFile()) {
      if (p.endsWith('.elm')) out.push(p);
      return;
    }
    for (const entry of fs.readdirSync(p, { withFileTypes: true })) {
      if (entry.name === 'elm-stuff' || entry.name === 'node_modules') continue;
      walk(path.join(p, entry.name));
    }
  };
  for (const input of inputs) walk(input);
  return out.sort();
}

const markerPattern = /--\s*klar-lint:\s*verified\b(.*)$/;

// Lints one application (a list of files and directories); returns the findings left after the
// markers, as { file, line, rule, message, fix }, and how many were silenced.
export function lint(inputs) {
  const files = collect(inputs).map(readFile);
  const found = CHECKS.flatMap((check) => check(files)).map((f) => ({
    file: f.src.file,
    line: lineOf(f.src, f.index),
    rule: f.rule,
    message: f.message,
    fix: f.fix,
    warning: WARN_RULES.has(f.rule),
  }));
  const result = [];
  let verified = 0;
  const bySource = new Map(files.map((f) => [f.file, f]));
  const remaining = new Set(found);
  for (const src of bySource.values()) {
    src.raw.split('\n').forEach((text, i) => {
      const m = text.match(markerPattern);
      if (!m) return;
      const line = i + 1;
      if (m[1].trim() === '') {
        result.push({ file: src.file, line, rule: 'marker', message: 'klar-lint marker without a reason', fix: 'write -- klar-lint: verified <why it is sound>' });
        return;
      }
      const hit = found.find((f) => remaining.has(f) && f.file === src.file && f.line > line && f.line <= line + 3);
      if (hit) {
        remaining.delete(hit);
        verified++;
      } else {
        result.push({ file: src.file, line, rule: 'marker', message: 'klar-lint marker with no finding on the three lines below it', fix: 'remove the marker' });
      }
    });
  }
  result.push(...remaining);
  result.sort((a, b) => a.file.localeCompare(b.file) || a.line - b.line);
  return { findings: result, verified };
}

function report(findings) {
  for (const f of findings) {
    console.log(`${path.relative(process.cwd(), f.file).replace(/\\/g, '/')}:${f.line} ${f.warning ? 'warning ' : ''}${f.rule} ${f.message} (fix: ${f.fix})`);
  }
}

function selfTest() {
  const dir = path.join(root, 'scripts', 'lint-fixtures');
  const problems = [];
  let count = 0;
  for (const rule of [...RULES, 'marker']) {
    for (const kind of ['fail', 'pass']) {
      const where = path.join(dir, rule, kind);
      const entries = fs.existsSync(where) ? fs.readdirSync(where).filter((n) => n.endsWith('.elm') || fs.statSync(path.join(where, n)).isDirectory()) : [];
      if (entries.length === 0) problems.push(`${rule}/${kind}: no fixture`);
      for (const entry of entries) {
        count++;
        const { findings } = lint([path.join(where, entry)]);
        const names = [...new Set(findings.map((f) => f.rule))];
        if (kind === 'fail' && !(names.length === 1 && names[0] === rule)) {
          problems.push(`${rule}/fail/${entry}: expected only ${rule}, got ${names.length ? names.join(', ') : 'nothing'}`);
        }
        if (kind === 'pass' && findings.length > 0) problems.push(`${rule}/pass/${entry}: expected nothing, got ${names.join(', ')}`);
      }
    }
  }
  for (const p of problems) console.log(`self-test: ${p}`);
  if (problems.length > 0) process.exit(1);
  console.log(`klar-lint self-test: ${count} fixtures ok`);
}

const args = process.argv.slice(2);
{
  if (args.includes('--self-test')) selfTest();
  else if (args.length === 0) {
    console.error('usage: node scripts/klar-lint.mjs <app src dir> [more dirs] | --self-test');
    process.exit(2);
  } else {
    const { findings, verified } = lint(args);
    report(findings);
    if (verified > 0) console.log(`klar-lint: ${verified} finding(s) verified by hand (klar-lint: verified)`);
    const warnings = findings.filter((f) => f.warning).length;
    const errors = findings.length - warnings;
    if (warnings > 0) console.log(`${warnings} klar-lint warning(s) (do not fail the run)`);
    if (errors > 0) {
      console.log(`${errors} klar-lint finding(s)`);
      process.exit(1);
    }
    console.log('klar-lint: ok');
  }
}
