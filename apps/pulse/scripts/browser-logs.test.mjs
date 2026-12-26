// Pulse browser file, slice S10: the log explorer. J2 on the fixed --clock server of startPulse:
// blocks, the typed query, the chips in the address, the event and its context, and the 422 text.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';

let app;
let page;

before(async () => {
  app = await startPulse();
  page = await browser({ waitMs: 20000 });
});

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

const see = (words) => page.wait(`(document.body ? document.body.innerText : "").includes(${JSON.stringify(words)})`, `text "${words}"`);
const where = () => page.evaluate('location.pathname + location.search');

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.send('Page.bringToFront');
  await page.wait('!window.__old && document.readyState === "complete"', `the page at ${path} to load`);
}

const post = (path, body) => page.evaluate(`fetch(${JSON.stringify('/api' + path)}, { method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': ${JSON.stringify('s10-' + path + '-')} + Math.random() }, body: ${JSON.stringify(JSON.stringify(body))} }).then(async r => ({ status: r.status, body: await r.json().catch(() => ({})) }))`);

async function signInAs(email, password) {
  await open('/sign-in');
  assert.equal((await post('/session', { email, password })).status, 200);
}

const searchBox = 'Array.from(document.querySelectorAll("input")).find(e => (e.getAttribute("placeholder") || "").startsWith("Search, for example"))';

async function typeQuery(value) {
  await page.wait(`(() => { document.querySelectorAll("[data-t]").forEach(e => e.removeAttribute("data-t")); const e = ${searchBox}; if (e) e.setAttribute("data-t", "1"); return !!e; })()`, 'the search field');
  await page.text('[data-t="1"]', value);
}

const mark = (finder) => page.wait(`(() => { document.querySelectorAll("[data-t]").forEach(e => e.removeAttribute("data-t")); const e = ${finder}; if (e) e.setAttribute("data-t", "1"); return !!e; })()`, 'the element');
const byRole = (role, name) => `Array.from(document.querySelectorAll(${JSON.stringify(role === 'option' ? '[role=option]' : 'button,[role=button]')})).find(e => (e.getAttribute('aria-label') || e.textContent || '').trim() === ${JSON.stringify(name)})`;
async function clickOption(name) {
  await mark(byRole('option', name));
  await page.click('[data-t="1"]');
}

// The page check of COMMON 2.8 as far as the page can tell: one h1 and one main, no failure text, every control and
// image named, no id used twice, no sideways scroll.
async function checkPage(path) {
  const found = await page.evaluate(`(() => {
    const out = [];
    const body = document.body.innerText;
    if (document.querySelectorAll('h1').length !== 1) out.push('not exactly one h1');
    if (document.querySelectorAll('main').length !== 1) out.push('not exactly one main');
    if (body.includes('went wrong') || body.includes('could not be loaded')) out.push('a failure is shown');
    const named = (e) => (e.getAttribute('aria-label') || e.getAttribute('aria-labelledby') || e.getAttribute('title') || (e.labels && e.labels.length) || e.textContent || '').toString().trim() !== '';
    document.querySelectorAll('button, a[href], input:not([type=hidden]), select, textarea').forEach((e) => { if (e.offsetParent !== null && !named(e)) out.push('unnamed ' + e.tagName + ' ' + e.id); });
    document.querySelectorAll('img').forEach((e) => { if (!e.hasAttribute('alt')) out.push('img without alt'); });
    const ids = {};
    document.querySelectorAll('[id]').forEach((e) => { ids[e.id] = (ids[e.id] || 0) + 1; });
    Object.keys(ids).forEach((k) => { if (ids[k] > 1) out.push('id used twice: ' + k); });
    if (document.documentElement.scrollWidth - document.documentElement.clientWidth > 1) out.push('scrolls sideways');
    return out;
  })()`);
  assert.deepEqual(found, [], `page check of ${path}`);
}

const requests = (needle) => page.evaluate(`performance.getEntriesByType("resource").filter(e => e.name.includes(${JSON.stringify(needle)})).map(e => e.name)`);

test('J2 logs: blocks, query, address, event, context and the 422', { timeout: 180000 }, async () => {
  await signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');
  await open('/logs?range=24h');
  await page.wait('document.querySelectorAll("tbody tr").length > 5', 'the first lines');
  await see('Log explorer');
  await checkPage('/logs');
  // the histogram is asked with the range on five-minute marks, the same as the list
  const asked = await requests('/api/logs');
  assert.ok(asked.some((u) => u.includes('/logs/histogram')), 'the histogram was asked');
  for (const u of asked) {
    const q = new URL(u, 'http://x').searchParams;
    assert.equal(Number(q.get('since')) % 300000, 0, `since on a five-minute mark in ${u}`);
    assert.equal(Number(q.get('until')) % 300000, 0, `until on a five-minute mark in ${u}`);
  }
  // scrolling to the third block asks for offset 200
  // (the list asks for the blocks under the viewport once the scroll settles, so the test scrolls to row 250 of 600)
  const asks = (n) => `performance.getEntriesByType("resource").some(e => e.name.includes("/api/logs?") && e.name.includes("offset=${n}&"))`;
  await page.evaluate('document.querySelectorAll(".klar-table__scroll").forEach(e => { e.scrollTop = e.scrollHeight * 0.42; })');
  await page.wait(asks(200), 'the third block (offset=200)');
  // the typed query is the table's search and is in the address
  await typeQuery('payments timeout level:error');
  await page.wait('location.search.includes("search=")', 'search= in the address');
  const q = 'payments timeout level:error';
  const url = (await where());
  const since = new URLSearchParams(url.split('?')[1]).get('since');
  assert.ok(url.includes('search='), 'the query is in the address');
  const api = await page.evaluate(`fetch("/api/logs?q=${encodeURIComponent(q)}&limit=1&since=${Date.parse('2026-12-12T12:00:00Z')}&until=${Date.parse('2026-12-13T12:05:00Z')}").then(r => r.json())`);
  assert.ok(api.total === null || api.total >= 0, 'the API answers a total or says it is capped');
  assert.equal(since, null, 'a preset range keeps no since in the address');
  // a line opens: the event shows service.key and Context has 41 lines
  await typeQuery('level:error');
  await page.wait('!document.getElementById("log-query-problem") && document.querySelectorAll("tbody tr").length > 0 && !document.body.innerText.includes("could not be loaded")', 'error lines');
  // the chip "Service is Payments", chosen by the name, through the filter bar goes into the address as the rule
  await mark(byRole('button', 'Add filter'));
  await page.click('[data-t="1"]');
  await mark('document.querySelector(\'[role=dialog] button[id*="-draft-n"][id$="-field"]\')');
  await page.click('[data-t="1"]');
  await clickOption('Service');
  await mark('document.querySelector(\'[role=dialog] button[id*="-draft-n"][id$="-v0"]\')');
  await page.click('[data-t="1"]');
  await clickOption('Payments');
  await mark(byRole('button', 'Add'));
  await page.click('[data-t="1"]');
  await page.wait('location.search.includes("rule=")', 'the rule in the address');
  assert.ok(decodeURIComponent(await where()).includes('payments'), 'the chip is in the address');
  await page.wait('!document.getElementById("log-query-problem") && document.querySelectorAll("tbody tr").length > 0 && !document.body.innerText.includes("could not be loaded")', 'error lines of payments');
  // the old rows stay until the filtered ones arrive: click when the matches are the 12 of payments
  await page.wait('/\\b\\d+\\s+matches/.test(document.body.innerText) && !document.body.innerText.includes("600\\nmatches") && Array.from(document.querySelectorAll("tbody tr")).some(r => r.innerText.includes("payments"))', 'the payments lines');
  await page.click('tbody tr td:nth-child(5)');
  await see('Event');
  await page.wait('(document.body ? document.body.innerText : "").includes("service")', 'the JSON of the line');
  // the JSON shows service.key: the key "key" under "service", with the chip's value
  await page.wait('/"service": \\{2 keys\\s*"key": "payments"/.test((document.getElementById("log-json") || { innerText: "" }).innerText)', 'service.key in the JSON');
  await page.evaluate('Array.from(document.querySelectorAll("[role=tab]")).find(t => t.textContent.trim().startsWith("Context")).click()');
  await page.wait('document.querySelector("[data-count]") && document.querySelector("[data-count]").getAttribute("data-count") === "41"', 'the 41 lines of the context');
  // an unknown key is a 422 with its text, and nothing under it speaks of a failed load
  await typeQuery('colour:red');
  await page.wait('document.getElementById("log-query-problem")', 'the 422 text');
  // it names the key and the ones there are (QA 1-9, 2-15)
  assert.match(await page.evaluate('document.getElementById("log-query-problem").innerText'), /Unknown key: colour \(use service, level, host, status, trace\)/);
  await see('Nothing was searched');
  assert.doesNotMatch(await page.evaluate('document.body.innerText'), /could not be loaded|failed|Retry|Try again|Showing \d/);
});

test('pulse-g1-3: Only on the Fields tab turns itself off and keeps the focus', { timeout: 90000 }, async () => {
  await signInAs('marcus.lindqvist@brygga.example', 'pulse-lead-1');
  await open('/logs');
  await page.wait('document.querySelectorAll("tbody tr").length > 5', 'the first lines');
  // the chart above the lines takes its height when it has its numbers
  await page.wait('(() => { const y = document.querySelector("tbody tr:nth-child(3)")?.getBoundingClientRect().y; window.__still = window.__y === y ? (window.__still || 0) + 1 : 0; window.__y = y; return window.__still >= 10; })()', 'the lines to stand still');
  await page.click('tbody tr:nth-child(3) td:nth-child(5)');
  await mark('Array.from(document.querySelectorAll("[role=tab]")).find(e => e.textContent.trim() === "Fields")');
  await page.click('[data-t="1"]');
  for (const field of ['service', 'level', 'host']) {
    await page.click(`#only-${field}`);
    await page.wait(`decodeURIComponent(location.search).includes('"field":"${field}"') || location.search.includes(${JSON.stringify(field)})`, `the filter on ${field}`);
    await page.wait(`document.getElementById("only-${field}")?.getAttribute("aria-disabled") === "true" && document.activeElement?.id === "only-${field}"`, `the focus on Only this ${field}`);
  }
  // Leave out on the Values tab takes the value, and its button, off the list
  await mark('Array.from(document.querySelectorAll("[role=tab]")).find(e => e.textContent.trim() === "Values")');
  await page.click('[data-t="1"]');
  // the list from before the filter stands until the new one is read: only the chosen level is left in that
  await page.wait('document.querySelectorAll("#facet-level button[aria-label]").length === 1', 'the values of the lines that are left');
  const leaveOut = 'Array.from(document.querySelectorAll("#facet-level button[aria-label]"))[0]';
  await mark(leaveOut);
  const label = JSON.stringify(await page.evaluate(`${leaveOut}.getAttribute("aria-label")`));
  await page.click('[data-t="1"]');
  await page.wait(`!Array.from(document.querySelectorAll("#facet-level button")).some(e => e.getAttribute("aria-label") === ${label}) && document.activeElement?.id === "log-facets"`, 'the focus on the values');
});

test('J2 narrow: at 390 px the pane stacks, the table shows three columns and nothing scrolls sideways', { timeout: 90000 }, async () => {
  await signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
  try {
    await open('/logs?range=24h');
    await see('Log explorer');
    await page.wait('document.querySelectorAll("tbody tr").length > 5', 'the first lines');
    const columns = await page.evaluate('Array.from(document.querySelectorAll(".klar-table__scroll thead th")).filter(e => e.offsetParent !== null && e.textContent.trim() !== "" && e.textContent.trim() !== "Actions").length');
    assert.equal(columns, 3, 'three data columns (the row-actions column is not counted)');
    const wide = await page.evaluate('document.documentElement.scrollWidth - document.documentElement.clientWidth');
    assert.ok(wide <= 1, `the page scrolls sideways by ${wide}px`);
  } finally {
    await page.send('Emulation.clearDeviceMetricsOverride');
  }
});

test('pulse-g2-2: Only on a line of an archived service shows its lines', { timeout: 90000 }, async () => {
  await signInAs('ingrid.solberg@brygga.example', 'pulse-admin-1');
  assert.equal(await page.evaluate("fetch('/api/services/event-bus', { method: 'DELETE', headers: { 'Idempotency-Key': 'g2-2' } }).then(r => r.status)"), 204);
  await signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');
  page.errors.length = 0;
  await open('/logs');
  await mark('Array.from(document.querySelectorAll("main tbody tr")).find(r => r.getClientRects().length && /(^|\\s)event-bus(\\s|$)/.test(r.innerText))');
  await page.click('[data-t="1"]');
  await mark('Array.from(document.querySelectorAll("[role=tab]")).find(e => e.textContent.trim() === "Fields")');
  await page.click('[data-t="1"]');
  await page.click('#only-service');
  await page.wait('location.search.includes("event-bus")', 'the filter in the address');
  await page.wait('(rows => rows.length > 0 && rows.every(r => /(^|\\s)event-bus(\\s|$)/.test(r.innerText)))(Array.from(document.querySelectorAll("main .klar-table__scroll tbody tr")).filter(r => r.getClientRects().length && r.innerText.trim() !== ""))', 'only lines of the archived service');
  assert.ok(!(await page.evaluate('document.body.innerText')).includes('was not understood'));
  assert.deepEqual(page.errors.filter((e) => /422/.test(JSON.stringify(e))), []);
});
