// Accessibility sweep in a real browser: every component page of the website is opened and
// checked for duplicate ids, dangling ARIA id references, unnamed interactive elements
// (Chromium's accessibility tree) and invalid role values. Any finding fails the test unless
// it is listed in `known` below (page + selector + reason); stale entries fail too.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from './lib/browser.mjs';

const site = fileURLToPath(new URL('../website/', import.meta.url));
const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json', '.svg': 'image/svg+xml' };

// Known findings: { page, kind, key, source: 'library' | 'website' | 'false-positive', reason }.
// `key` is matched as a substring of the finding's description (id, selector or tag).
// Overlay.host renders its page wrapper with the fixed id from Klar.Internal (pageId, src/Klar/Internal.elm:744).
// The website shell has one host and each of these demo pages adds a second one, so the id exists twice.
// Library bug if nested hosts are supported (the id should be per host); otherwise website demo nesting.
const PAGE_START = "two nested Overlay.host both render id klar-page-start (fixed id in Klar.Internal)";
const known = [
  { page: 'overlay', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'modal', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'confirm-dialog', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'drawer', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'toast', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'popover', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'tooltip', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'context-menu', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'command-palette', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'shortcut-help', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'rule', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'rule-builder', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'filter-bar', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'saved-views', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'status-page', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'bulk-bar', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'leave-guard', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'history', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'remote', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'remote-view', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
  { page: 'server-list', kind: 'duplicate-id', key: '#klar-page-start', source: 'library', reason: PAGE_START },
];

function serve() {
  const server = http.createServer((request, response) => {
    const name = decodeURIComponent(new URL(request.url, 'http://localhost').pathname);
    const file = path.join(site, name === '/' ? 'index.html' : name);
    if (!file.startsWith(site) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) { response.writeHead(404); response.end(); return; }
    response.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'application/octet-stream', 'Cache-Control': 'no-store' });
    response.end(fs.readFileSync(file));
  });
  return new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(server)));
}

const frames = b => b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 150))))');

const validRoles = ['alert', 'alertdialog', 'application', 'article', 'banner', 'blockquote', 'button', 'caption', 'cell', 'checkbox', 'code', 'columnheader', 'combobox', 'complementary', 'contentinfo', 'definition', 'deletion', 'dialog', 'directory', 'document', 'emphasis', 'feed', 'figure', 'form', 'generic', 'grid', 'gridcell', 'group', 'heading', 'img', 'insertion', 'link', 'list', 'listbox', 'listitem', 'log', 'main', 'mark', 'marquee', 'math', 'menu', 'menubar', 'menuitem', 'menuitemcheckbox', 'menuitemradio', 'meter', 'navigation', 'none', 'note', 'option', 'paragraph', 'presentation', 'progressbar', 'radio', 'radiogroup', 'region', 'row', 'rowgroup', 'rowheader', 'scrollbar', 'search', 'searchbox', 'separator', 'slider', 'spinbutton', 'status', 'strong', 'subscript', 'superscript', 'switch', 'tab', 'table', 'tablist', 'tabpanel', 'term', 'textbox', 'time', 'timer', 'toolbar', 'tooltip', 'tree', 'treegrid', 'treeitem'];
const namedRoles = new Set(['button', 'link', 'textbox', 'combobox', 'checkbox', 'radio', 'switch', 'slider', 'spinbutton', 'menuitem', 'tab', 'searchbox', 'listbox']);

const domChecks = `(() => {
  const describe = e => { const o = e.outerHTML; return o.slice(0, 150); };
  const out = [];
  const byId = new Map();
  for (const e of document.querySelectorAll('[id]')) { if (!byId.has(e.id)) byId.set(e.id, []); byId.get(e.id).push(e); }
  for (const [id, list] of byId) if (list.length > 1) out.push({ kind: 'duplicate-id', key: '#' + id, html: describe(list[1]) });
  const refs = ['aria-labelledby', 'aria-describedby', 'aria-controls', 'aria-activedescendant', 'aria-owns', 'aria-errormessage'];
  for (const e of document.querySelectorAll(refs.map(a => '[' + a + ']').join(',') + ',label[for]')) {
    const attrs = e.localName === 'label' && e.hasAttribute('for') ? [['for', e.getAttribute('for')]] : [];
    for (const a of refs) if (e.hasAttribute(a)) attrs.push([a, e.getAttribute(a)]);
    for (const [a, v] of attrs)
      for (const id of v.split(/\\s+/).filter(Boolean))
        if (!document.getElementById(id)) out.push({ kind: 'dangling-ref', key: e.localName + '[' + a + '=' + id + ']', html: describe(e) });
  }
  const valid = new Set(${JSON.stringify(validRoles)});
  for (const e of document.querySelectorAll('[role]'))
    for (const r of e.getAttribute('role').trim().split(/\\s+/))
      if (!valid.has(r)) out.push({ kind: 'invalid-role', key: e.localName + '[role=' + r + ']', html: describe(e) });
  return out;
})()`;

async function unnamed(b) {
  const { nodes } = await b.send('Accessibility.getFullAXTree');
  const found = [];
  for (const n of nodes) {
    if (n.ignored || !namedRoles.has(n.role?.value)) continue;
    if ((n.name?.value || '').trim() !== '') continue;
    if (n.backendDOMNodeId === undefined) continue;
    const { object } = await b.send('DOM.resolveNode', { backendNodeId: n.backendDOMNodeId });
    const r = await b.send('Runtime.callFunctionOn', { objectId: object.objectId, returnByValue: true,
      functionDeclaration: `function () { return { key: this.localName + (this.id ? '#' + this.id : '') + '[role=' + ${JSON.stringify(n.role.value)} + ']' + (this.className && typeof this.className === 'string' ? '.' + this.className.split(' ')[0] : ''), html: this.outerHTML.slice(0, 150) }; }` });
    found.push({ kind: 'unnamed', ...r.result.value });
  }
  return found;
}

test('component pages: ids, ARIA references, accessible names and roles', { timeout: 180000 }, async t => {
  const started = Date.now();
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser();
  t.after(() => b.close());
  await b.send('DOM.enable');
  await b.send('Accessibility.enable');

  await b.navigate(`${base}/#/components`);
  await b.wait('document.querySelectorAll("a[href^=\\"#/components/\\"]").length > 5', 'the component links');
  const pages = await b.evaluate('[...new Set([...document.querySelectorAll("a[href^=\\"#/components/\\"]")].map(a => a.getAttribute("href").slice("#/components/".length)))]');
  assert.ok(pages.length > 20, `component pages found: ${pages.length}`);

  const findings = [];
  for (const page of pages) {
    // A hash change is much cheaper than a full navigation; Elm re-renders the page.
    await b.evaluate(`location.hash = "#/components/${page}"`);
    await b.wait(`location.hash === "#/components/${page}" && document.body.innerText.length > 50`, page);
    await frames(b);
    for (const f of [...await b.evaluate(domChecks), ...await unnamed(b)]) findings.push({ page, ...f });
  }

  const used = new Set();
  const fresh = findings.filter(f => {
    const i = known.findIndex(k => k.page === f.page && k.kind === f.kind && f.key.includes(k.key));
    if (i < 0) return true;
    used.add(i);
    return false;
  });
  const stale = known.filter((k, i) => !used.has(i));
  const seconds = ((Date.now() - started) / 1000).toFixed(1);
  console.log(`a11y sweep: ${pages.length} pages in ${seconds}s, ${findings.length} findings, ${fresh.length} new`);
  assert.deepEqual(fresh, [], 'new accessibility findings:\n' + JSON.stringify(fresh, null, 1));
  assert.deepEqual(stale, [], 'known entries that no longer occur - remove them');
  // b.errors is not asserted: the static server has no /__playground endpoint (404s are expected).
});
