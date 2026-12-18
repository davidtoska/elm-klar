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
// - h1-inside-remote          an `h1` or a level-1 `PageHeader` inside a `RemoteView.view` call.
// - selected-ids-for-server-bulk  `Table.selectedIds` in a module with `Table.server` and no
//                             `Table.selection` (AllMatching is not a list of ids).
// - submission-without-summary    `Submission.view` in a module with no `errorSummary` and no
//                             `Form.summary`.
// - opener-without-id         `Modal/Drawer/ConfirmDialog/CommandPalette.open "<literal>"` where
//                             no element gets the literal as an id. A literal `""` always passes: an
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
// - table-without-aria-label      (WARNING) `Table.view` with a literal attribute list without `Table.ariaLabel`.
// - tabs-without-aria-label       (WARNING) `Tabs.view` with a literal attribute list without `Tabs.ariaLabel`.
// - hardcoded-idempotency-key     `Api.keyFromString "<literal>"` — hardcoded idempotency keys
//                                 cause `klar-go` to replay or reject distinct writes; use `Api.nextKey`.
// - form-spec-takes-locale        A `Form.Form` type signature taking `Locale` forces `Form` specs to rebuild
//                                 per render; declare forms at module level and translate via `Spec.label`.
// - appshell-without-page-key     (WARNING) `AppShell.view` without `AppShell.pageKey` (focused inputs can crash route changes).
// - init-idempotency-literal      (WARNING) `Api.initIdempotency "<literal>"` — pass a per-session random seed via flags.
// - error-summary-on-declared-form (WARNING) `FormLayout.errorSummary` used alongside `Form.problems`; prefer `Form.summary`.
// - stylesheet-ignores-settings   (WARNING) `Klar.stylesheet` instead of `Klar.stylesheetFor` when `Settings` is used.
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
  'hardcoded-idempotency-key',
  'form-spec-takes-locale',
  'appshell-without-page-key',
  'init-idempotency-literal',
  'error-summary-on-declared-form',
  'stylesheet-ignores-settings',
];

// Rules that report but do not fail the run.
export const WARN_RULES = new Set([
  'missing-settings',
  'table-without-aria-label',
  'tabs-without-aria-label',
  'appshell-without-page-key',
  'init-idempotency-literal',
  'error-summary-on-declared-form',
  'stylesheet-ignores-settings',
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

function h1InsideRemote(files) {
  const out = [];
  for (const src of files) {
    for (const site of uses(src, 'Klar.RemoteView', ['view'])) {
      const region = ownArguments(callRegion(src.text, site.end));
      const base = site.end;
      for (const m of region.matchAll(/(?<![\w.])(?:[A-Z]\w*(?:\.[A-Z]\w*)*\.)?h1\s*\[/g)) {
        out.push({
          src,
          index: base + m.index,
          rule: 'h1-inside-remote',
          message: 'an h1 inside RemoteView.view disappears while the data loads or fails',
          fix: 'AI.md "Application frame and common traps": keep the page h1 outside remote content; a card or section title is an h2',
        });
      }
      for (const header of uses(src, 'Klar.PageHeader', ['view'])) {
        if (header.index < base || header.index >= base + region.length) continue;
        const open = src.text.indexOf('[', header.end);
        const group = open < 0 ? null : balanced(src.text, open);
        const list = group ? src.text.slice(group.start, group.end) : '';
        if (/PageHeader\.title|\btitle\b/.test(list) && !/headingLevel/.test(list)) {
          out.push({
            src,
            index: header.index,
            rule: 'h1-inside-remote',
            message: 'a level-1 PageHeader inside RemoteView.view disappears while the data loads or fails',
            fix: 'AI.md "Application frame and common traps": put the page header outside RemoteView.view, or give an inner one PageHeader.headingLevel 2',
          });
        }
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
    const found = files.some((src) => {
      const needle = `"${open.literal}${open.prefix ? '' : '"'}`;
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
          fix: `AI.md "Component conventions": add ${module.replace('Klar.', '')}.settings settings to the attribute list`,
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

function hardcodedIdempotencyKey(files) {
  const out = [];
  for (const src of files) {
    for (const site of uses(src, 'Klar.Api', ['keyFromString'])) {
      const after = src.text.slice(site.end, site.end + 120);
      if (/^\s*"[^"]*"/.test(after)) {
        out.push({
          src,
          index: site.index,
          rule: 'hardcoded-idempotency-key',
          message: 'Api.keyFromString is called with a string literal; reusing a fixed idempotency key across writes replays or rejects later requests',
          fix: 'FULLSTACK.md "Non-negotiable SaaS invariants": generate keys with Api.nextKey from an Api.Idempotency counter in your model, and reuse the same Key only when retrying that exact write',
        });
      }
    }
  }
  return out;
}

function formSpecTakesLocale(files) {
  const out = [];
  for (const src of files) {
    const formQuals = qualifiers(src, 'Klar.Form');
    const localeQuals = qualifiers(src, 'Klar.Locale');
    if (formQuals.length === 0 || localeQuals.length === 0) continue;
    const formTypes = formQuals.map((q) => `${esc(q)}\\.Form`);
    if (src.imports.some((i) => i.module === 'Klar.Form' && /\.\.|\bForm\b/.test(i.exposing))) formTypes.push('Form');
    const localeTypes = localeQuals.map((q) => `${esc(q)}\\.Locale`);
    if (src.imports.some((i) => i.module === 'Klar.Locale' && /\.\.|\bLocale\b/.test(i.exposing))) localeTypes.push('Locale');
    const sigRe = /(?:^|\n)([a-z]\w*\s*:(?:[^\n]|\n[ \t]+)+)/g;
    const localeRe = new RegExp(`(?<![\\w.])(?:${localeTypes.join('|')})(?![\\w'])`);
    const formRe = new RegExp(`->\\s*(?:${formTypes.join('|')})(?![\\w'])`);
    for (const m of src.text.matchAll(sigRe)) {
      const sig = m[1];
      const ret = sig.match(formRe);
      if (!ret) continue;
      if (!localeRe.test(sig.slice(0, ret.index))) continue;
      const offset = m.index + (m[0].startsWith('\n') ? 1 : 0);
      out.push({
        src,
        index: offset,
        rule: 'form-spec-takes-locale',
        message: 'form specification takes a Locale parameter and rebuilds Spec definitions on every call',
        fix: 'AI.md "Requests, forms and overlays": define the Form as a module-level constant and translate labels with Spec.label',
      });
    }
  }
  return out;
}

function appshellWithoutPageKey(files) {
  const out = [];
  for (const src of files) {
    const quals = qualifiers(src, 'Klar.AppShell');
    if (quals.length === 0) continue;
    const has = new RegExp(`(?<![\\w.])(?:${quals.map(esc).join('|')})\\.pageKey(?![\\w'])`);
    for (const call of literalViewCalls(src, 'Klar.AppShell')) {
      if (has.test(call.list)) continue;
      out.push({
        src,
        index: call.index,
        rule: 'appshell-without-page-key',
        message: 'AppShell.view has no AppShell.pageKey, so switching routes while an input holds focus may reuse or crash DOM state',
        fix: 'AI.md "Application frame and common traps": add AppShell.pageKey with the current route key',
      });
    }
  }
  return out;
}

function initIdempotencyLiteral(files) {
  const out = [];
  for (const src of files) {
    for (const site of uses(src, 'Klar.Api', ['initIdempotency'])) {
      const after = src.text.slice(site.end, site.end + 120);
      if (/^\s*"[^"]*"/.test(after)) {
        out.push({
          src,
          index: site.index,
          rule: 'init-idempotency-literal',
          message: 'Api.initIdempotency is initialized with a constant string literal; reloads replay identical idempotency keys',
          fix: 'FULLSTACK.md: pass a per-session random seed from JS flags (crypto.randomUUID()) to Api.initIdempotency',
        });
      }
    }
  }
  return out;
}

function errorSummaryOnDeclaredForm(files) {
  const out = [];
  for (const src of files) {
    if (uses(src, 'Klar.Form', ['problems']).length === 0) continue;
    for (const site of uses(src, 'Klar.Form.Layout', ['errorSummary'])) {
      out.push({
        src,
        index: site.index,
        rule: 'error-summary-on-declared-form',
        message: 'FormLayout.errorSummary is used next to Form.problems; declared Klar.Form forms provide Form.summary bound',
        fix: 'AI.md "Requests, forms and overlays": render Form.summary bound instead of manual FormLayout.errorSummary',
      });
    }
  }
  return out;
}

function stylesheetIgnoresSettings(files) {
  const out = [];
  if (!files.some((f) => f.imports.some((i) => i.module === 'Klar.Settings'))) return out;
  for (const src of files) {
    if (!src.imports.some((i) => i.module === 'Klar.Settings') && !/\bsettings\b/.test(src.text)) continue;
    for (const site of uses(src, 'Klar', ['stylesheet'])) {
      out.push({
        src,
        index: site.index,
        rule: 'stylesheet-ignores-settings',
        message: 'Klar.stylesheet ignores user theme, dark mode and density in Settings',
        fix: 'AI.md "Component conventions": use Klar.stylesheetFor model.settings',
      });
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
  hardcodedIdempotencyKey,
  formSpecTakesLocale,
  appshellWithoutPageKey,
  initIdempotencyLiteral,
  errorSummaryOnDeclaredForm,
  stylesheetIgnoresSettings,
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
