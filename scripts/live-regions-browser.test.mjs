// Counts live-region announcements per user event on the website (T201c).
// A MutationObserver records which live regions ([role=status], [role=alert],
// [aria-live]) get new non-empty text, or are inserted with text, during one action.
// One action must speak once; a regression that speaks twice, or an inserted region that
// speaks nothing, fails here. The static check is scripts/check-live-regions.mjs.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from './lib/browser.mjs';

const site = fileURLToPath(new URL('../website/', import.meta.url));
const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json', '.svg': 'image/svg+xml' };

function serve() {
  const server = http.createServer((request, response) => {
    const name = new URL(request.url, 'http://localhost').pathname;
    const file = path.join(site, name === '/' ? 'index.html' : name);
    if (!file.startsWith(site) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) { response.writeHead(404); response.end(); return; }
    response.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'application/octet-stream', 'Cache-Control': 'no-store' });
    response.end(fs.readFileSync(file));
  });
  return new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(server)));
}

const live = '[role=status],[role=alert],[aria-live]:not([aria-live=off])';

// Installed once per page: window.__live.reset() starts an action, .take() ends it.
const install = `(() => {
  if (window.__live) { window.__live.reset(); return true; }
  const selector = ${JSON.stringify(live)};
  const describe = element => (element.getAttribute('role') ? '[role=' + element.getAttribute('role') + ']' : '[aria-live=' + element.getAttribute('aria-live') + ']')
    + (element.id ? '#' + element.id : '') + (element.className && typeof element.className === 'string' ? '.' + element.className.trim().split(/\\s+/)[0] : '');
  const region = node => node.nodeType === 1 ? node.closest(selector) : node.parentElement && node.parentElement.closest(selector);
  let spoken = [], inserted = [], last = new WeakMap();
  const text = element => element.textContent.replace(/\\s+/g, ' ').trim();
  const speak = element => {
    const now = text(element);
    if (now && now !== last.get(element)) spoken.push({ element, text: now });
    last.set(element, now);
  };
  const seed = () => document.querySelectorAll(selector).forEach(e => last.set(e, text(e)));
  const observer = new MutationObserver(records => {
    for (const record of records) {
      if (record.type === 'childList') {
        for (const node of record.addedNodes) {
          if (node.nodeType === 1 && node.matches(selector)) { inserted.push(describe(node)); if (text(node)) spoken.push({ element: node, text: text(node) }); last.set(node, text(node)); }
          else if (node.nodeType === 1) node.querySelectorAll(selector).forEach(e => { inserted.push(describe(e)); if (text(e)) spoken.push({ element: e, text: text(e) }); last.set(e, text(e)); });
        }
      }
      const target = record.type === 'characterData' ? region(record.target) : region(record.target);
      if (target && !(record.type === 'childList' && record.addedNodes.length === 1 && record.addedNodes[0] === target)) speak(target);
    }
  });
  observer.observe(document.body, { subtree: true, childList: true, characterData: true });
  seed();
  window.__live = {
    reset() { observer.takeRecords(); spoken = []; inserted = []; seed(); },
    take() {
      const regions = spoken.map(({ element, text }) => ({ selector: describe(element), role: element.getAttribute('role'), text }));
      return { regions, inserted: inserted.slice() };
    },
  };
  return true;
})()`;

async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 150))))'); }
async function begin(b) { await frames(b); await b.evaluate(install); }
async function end(b) { await frames(b); return b.evaluate('window.__live.take()'); }

test('one user action speaks through exactly one live region', { timeout: 120000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser();
  t.after(() => b.close());

  await t.test('rejected save: only the error summary speaks, no field error is an alert', async () => {
    await b.navigate(base + '/#/components/form-model');
    await b.wait('!!document.querySelector("form#account, #account")');
    await b.click('button', 'Load saved account');
    await b.wait('Array.from(document.querySelectorAll("input")).some(i => i.value !== "")');
    const nameInput = '#account input[type=text]';
    await b.text(nameInput, 'Acme Trading');
    await begin(b);
    await b.click('#account button[type=submit]');
    await b.wait('!!document.querySelector("#account [role=alert]")');
    const result = await end(b);
    assert.equal(result.regions.length, 1, JSON.stringify(result));
    assert.equal(result.regions[0].role, 'alert', JSON.stringify(result));
    assert.match(result.regions[0].text, /already exists/);
    assert.equal(await b.evaluate('document.querySelectorAll("#account [role=alert]").length'), 1);
    assert.equal(await b.evaluate('document.querySelectorAll("#account .klar-field-error[role=alert], #account [id$=-error][role=alert]").length'), 0);
  });

  await t.test('remote failure and Try again', async () => {
    await b.navigate(base + '/#/components/basics');
    const stage = '[data-live-stage]';
    await b.wait('Array.from(document.querySelectorAll("button")).some(e => e.textContent.trim() === "Network error once")');
    await b.evaluate('Array.from(document.querySelectorAll("button")).find(e => e.textContent.trim() === "Network error once").closest(".showcase-doc__stage").setAttribute("data-live-stage", "")');
    // The demo loads its orders when the page opens (900 ms). Start from the loaded orders:
    // a click while that first load is still on its way hears no "Loading" (the status
    // already says it), one after it does, so the outcome would depend on the machine's speed.
    await b.wait('!document.querySelector("[data-live-stage] [aria-busy=true]") && !![...document.querySelectorAll("[data-live-stage] [role=status]")].length');
    await begin(b);
    await b.click(stage + ' button', 'Network error once');
    await b.wait('[...document.querySelectorAll("[data-live-stage] button")].some(e => e.textContent.trim() === "Try again")');
    const failed = await end(b);
    // one region says where the request stands, in order: loading, then the failure
    assert.deepEqual(failed.regions.map(r => [r.role, r.text]), [['status', 'Loading orders'], ['status', "Can't reach the service"]], JSON.stringify(failed));
    assert.equal(new Set(failed.regions.map(r => r.selector)).size, 1, JSON.stringify(failed));
    assert.deepEqual(failed.inserted, [], 'the status slot of RemoteView stays in place from loaded to loading to failed');
    assert.equal(await b.evaluate('document.querySelectorAll("[data-live-stage] [role=alert]").length'), 0, 'the inner error state of RemoteView is silent');
    await begin(b);
    await b.click(stage + ' button', 'Try again');
    await b.wait('document.querySelector("[data-live-stage]").innerText.includes("Showing") || ![...document.querySelectorAll("[data-live-stage] button")].some(e => e.textContent.trim() === "Try again") && !document.querySelector("[data-live-stage] [aria-busy=true]")');
    await new Promise(r => setTimeout(r, 600));
    const retried = await end(b);
    assert.deepEqual(retried.regions.map(r => [r.role, r.text]), [['status', 'Loading orders']], JSON.stringify(retried));
    assert.deepEqual(retried.inserted, [], 'the status slot is drawn from the first view');
  });
});
