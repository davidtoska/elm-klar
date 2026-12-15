// Pulse browser file, slice S6: the services list shows the telemetry (error rate, p95, sparkline)
// and sorts by it. The first file, browser.test.mjs, is at the line limit, so S6's cases live here.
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

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.send('Page.bringToFront');
  await page.wait('!window.__old && document.readyState === "complete"', `the page at ${path} to load`);
}

async function fillLabel(label, value) {
  await page.wait(`(() => { document.querySelectorAll("[data-t]").forEach(e => e.removeAttribute("data-t")); const e = Array.from(document.querySelectorAll('input')).find(e => ((e.labels && e.labels[0] && e.labels[0].textContent) || e.getAttribute('aria-label') || '').trim().startsWith(${JSON.stringify(label)})); if (e) e.setAttribute("data-t", "1"); return !!e; })()`, `the ${label} field`);
  await page.text('[data-t="1"]', value);
}

async function markHeader(name) {
  await page.wait(`(() => { document.querySelectorAll("[data-t]").forEach(e => e.removeAttribute("data-t")); const e = Array.from(document.querySelectorAll('th,[role=columnheader]')).find(e => (e.getAttribute('aria-label') || e.textContent || '').trim() === ${JSON.stringify(name)}); if (e) e.setAttribute("data-t", "1"); return !!e; })()`, `the ${name} column`);
}

test('T1 the services list shows real telemetry and sorts by the error rate', async () => {
  await open('/services');
  await page.wait('(document.body ? document.body.innerText : "").includes("Demo users")');
  await fillLabel('Email', 'thomas.berg@brygga.example');
  await fillLabel('Password', 'pulse-viewer-1');
  await page.click('#sign-in');
  await see('Sign out');
  await page.wait('location.pathname === "/services" && document.querySelectorAll("tbody tr").length > 5', 'the list');
  // every row has a sparkline and a non-zero p95 (the telemetry is real, not a placeholder)
  const rows = await page.evaluate('Array.from(document.querySelectorAll("tbody tr")).map(r => r.innerText)');
  assert.ok(rows.length >= 10, `${rows.length} rows`);
  const api = await page.evaluate('fetch("/api/services?pageSize=50").then(r => r.json())');
  assert.ok(api.items.every(s => s.spark.length === 24 && s.p95 > 0), 'every row carries 24 hourly values and a p95');
  assert.ok(api.items.some(s => new Set(s.spark).size > 5), 'the sparklines move');
  // sort by error rate, highest first: shipping has had a fault for 25 minutes
  await markHeader('Error rate');
  await page.click('[data-t="1"]');
  await page.wait('location.search.includes("errorRate")', 'the sort in the address');
  await see('Sorted by Error rate, ascending');
  await markHeader('Error rate');
  await page.click('[data-t="1"]');
  await see('Sorted by Error rate, descending');
  await page.wait('(document.querySelector("tbody tr")?.innerText ?? "").includes("Shipping")', 'Shipping first by error rate');
  const first = await page.evaluate('document.querySelector("tbody tr").innerText');
  assert.match(first, /\d+[.,]\d\d\s?%/, 'the first row shows its error rate as a percent');
});

const post = (path, body) => page.evaluate(`fetch(${JSON.stringify('/api' + path)}, { method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': ${JSON.stringify('t2-' + path + '-')} + Math.random() }, body: ${JSON.stringify(JSON.stringify(body))} }).then(async r => ({ status: r.status, body: await r.json().catch(() => ({})) }))`);

// The server runs with --clock (startPulse): the clock moves only through the step endpoint.
test('T2 with --clock, an error burst and steps raise the error rate the list shows', async () => {
  const signIn = await post('/session', { email: 'aisha.rahman@brygga.example', password: 'pulse-engineer-1' });
  assert.equal(signIn.status, 200);
  const rateOf = async () => {
    await open('/services');
    await page.wait('document.querySelectorAll("tbody tr").length > 5', 'the list');
    const api = await page.evaluate('fetch("/api/services?pageSize=50").then(r => r.json())');
    const row = api.items.find(s => s.key === 'payments');
    await see(row.name);
    const text = await page.evaluate(`Array.from(document.querySelectorAll("tbody tr")).find(r => r.innerText.trim().startsWith(${JSON.stringify(row.name)})).innerText`);
    const shown = /(\d+(?:[.,]\d+)?)\s?%/.exec(text);
    assert.ok(shown, `the row shows an error rate: ${text}`);
    return { shown: parseFloat(shown[1].replace(',', '.')), api: row.errorRate };
  };
  const before = await rateOf();
  const burst = await post('/simulator/scenarios', { scenario: 'errorBurst', service: 'payments' });
  assert.equal(burst.status, 201);
  const step = await post('/simulator/step', { steps: 10, seconds: 60 });
  assert.equal(step.status, 200);
  const after = await rateOf();
  assert.ok(after.api > before.api, `the stored error rate rose: ${before.api} to ${after.api}`);
  assert.ok(after.shown > before.shown, `the list shows it: ${before.shown} % to ${after.shown} % (api ${before.api} to ${after.api})`);
});
