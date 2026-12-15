// Pulse browser file, slice S8: the overview, the time range bar, the service signals and the simulator.
// J1 (range, compare, pause, one failed tile) and the simulator run on the fixed --clock server of
// startPulse; C16 (live) starts a server of its own on the virtual clock.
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

const text = () => page.evaluate('(document.body ? document.body.innerText : "")');
const see = (words) => page.wait(`(document.body ? document.body.innerText : "").includes(${JSON.stringify(words)})`, `text "${words}"`);
const where = () => page.evaluate('location.pathname + location.search');
const sleep = (ms) => new Promise(resolve => setTimeout(resolve, ms));

// The app rewrites addresses, so load the address and wait for the new document (as browser.test.mjs does).
async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.send('Page.bringToFront');
  await page.wait('!window.__old && document.readyState === "complete"', `the page at ${path} to load`);
}

const post = (path, body) => page.evaluate(`fetch(${JSON.stringify('/api' + path)}, { method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': ${JSON.stringify('s8-' + path + '-')} + Math.random() }, body: ${JSON.stringify(JSON.stringify(body))} }).then(async r => ({ status: r.status, body: await r.json().catch(() => ({})) }))`);

async function signInAs(email, password) {
  await open('/sign-in');
  const result = await post('/session', { email, password });
  assert.equal(result.status, 200);
}

// A control of the range bar by its text: the segment is a button or a radio with a label.
const choose = (words) => page.click(words === 'Pause' ? 'button' : 'label', words);
const apiRequests = () => page.evaluate('performance.getEntriesByType("resource").filter(e => e.name.includes("/api/metrics/query")).length');

test('J1 range: 7 d is in the address and survives reload, compare adds a series, pause stops the requests', { timeout: 120000 }, async () => {
  await signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');
  await open('/services/payments');
  await see('Requests per minute');
  await choose('7 d');
  await page.wait('location.search.includes("range=7d")', 'range=7d in the address');
  await page.wait('Array.from(document.querySelectorAll("table")).some(t => t.querySelectorAll("tbody tr").length >= 120)', 'the hidden data table of 7 days (the library lists 120 rows at most)');
  await open('/services/payments?tab=overview&range=7d');
  await page.wait('Array.from(document.querySelectorAll("table")).some(t => t.querySelectorAll("tbody tr").length >= 120)', 'the hidden data table again after reload');
  assert.ok((await where()).includes('range=7d'));
  const now = (await page.evaluate('fetch("/api/simulator").then(r => r.json())')).now;
  const week = await page.evaluate(`fetch("/api/metrics/query?metric=requests&services=payments&since=${now - 7 * 86400000}&until=${now}").then(r => r.json())`);
  assert.equal(week.times.length, 168, 'the server answers 168 hourly points for 7 days');
  await choose('Previous week');
  await page.wait('location.search.includes("compare=week")', 'compare=week in the address');
  await page.wait('Array.from(document.querySelectorAll("table th")).some(th => th.textContent.includes("previous"))', 'the second series');
  // refresh every 10 s, then pause: the request count stops growing
  await choose('10 s');
  await page.wait('location.search.includes("refresh=10s")', 'refresh=10s in the address');
  const first = await apiRequests();
  await page.wait(`performance.getEntriesByType("resource").filter(e => e.name.includes("/api/metrics/query")).length > ${first}`, 'a refresh');
  await choose('Pause');
  await see('Resume');
  const paused = await apiRequests();
  await sleep(21000);
  assert.equal(await apiRequests(), paused, 'no chart request while paused');
  assert.equal(page.errors.filter(e => !/favicon|api\/session/.test(JSON.stringify(e))).length, 0);
});

test('J1 tile: one blocked tile request shows one failed tile with retry and three drawn', { timeout: 60000 }, async () => {
  await page.send('Network.enable');
  await page.send('Network.setBlockedURLs', { urls: ['*overview/tiles/alerts*'] });
  try {
    await open('/');
    await page.wait('(document.querySelector("#tile-alerts")?.innerText ?? "").includes("Try again")', 'the failed tile');
    for (const name of ['incidents', 'errorRate', 'latency']) {
      await page.wait(`document.querySelector("#tile-${name}") && !document.querySelector("#tile-${name}").innerText.includes("Try again") && /\\d/.test(document.querySelector("#tile-${name}").innerText)`, `tile ${name} drawn`);
    }
    await see('Recent changes');
  } finally {
    await page.send('Network.setBlockedURLs', { urls: [] });
  }
  await page.click('#tile-alerts button, #tile-alerts a', 'Try again');
  await page.wait('!document.querySelector("#tile-alerts").innerText.includes("Try again")', 'the retry');
});

test('S8 simulator: a scenario on a service starts a fault, a step moves the clock, End ends it', { timeout: 90000 }, async () => {
  await signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');
  await open('/simulator');
  await see('Run scenario');
  const before = await page.evaluate('fetch("/api/simulator").then(r => r.json())');
  assert.equal(before.mode, 'frozen');
  await page.click('#simulator-scenario');
  await page.click('[role=option]', 'Error burst');
  await page.click('#simulator-service');
  await page.click('[role=option]', 'Payments');
  await page.click('#run-scenario');
  await page.wait('document.body.innerText.includes("Error burst") && document.body.innerText.includes("Payments")', 'the fault in the list');
  const running = await page.evaluate('fetch("/api/simulator").then(r => r.json())');
  assert.equal(running.faults.length, before.faults.length + 1);
  await page.click('#step-clock');
  await see('The clock moved one minute.');
  const after = await page.evaluate('fetch("/api/simulator").then(r => r.json())');
  assert.equal(after.now - before.now, 60000);
  await page.click('button[aria-label="End Payments"]');
  await page.wait('!document.querySelector("button[aria-label=\\"End Payments\\"]")', 'the fault gone from the list');
  assert.equal((await page.evaluate('fetch("/api/simulator").then(r => r.json())')).faults.length, before.faults.length);
});

test('C16 live: on the virtual clock the error-rate tile changes without a reload while the palette keeps focus', { timeout: 120000 }, async () => {
  const live = await startPulse({ args: ['--simulate', '--simulate-interval', '300ms'], fixedClock: null });
  try {
    await page.send('Page.navigate', { url: live.url + '/sign-in' });
    await page.wait('document.readyState === "complete" && document.body.innerText.length > 20', 'the sign-in page');
    const result = await page.evaluate(`fetch('/api/session', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email: 'aisha.rahman@brygga.example', password: 'pulse-engineer-1' }) }).then(r => r.status)`);
    assert.equal(result, 200);
    await page.evaluate('window.__old = true');
    await page.send('Page.navigate', { url: live.url + '/?refresh=10s' });
    await page.wait('!window.__old && document.readyState === "complete"', 'the overview');
    await page.wait('/\\d/.test(document.querySelector("#tile-errorRate")?.innerText ?? "")', 'the error-rate tile');
    const read = () => page.evaluate('document.querySelector("#tile-errorRate").innerText');
    const startText = await read();
    await page.evaluate('window.__live = true');
    await page.key('k', 2);
    await page.wait('!!document.querySelector("[role=dialog] input, [role=combobox]")', 'the palette');
    await page.send('Input.insertText', { text: 'pay' });
    await page.wait(`document.querySelector("#tile-errorRate").innerText !== ${JSON.stringify(startText)}`, 'the tile to change');
    assert.ok(await page.evaluate('document.activeElement && document.activeElement.tagName === "INPUT" && document.activeElement.value === "pay"'), 'focus and text stay in the palette');
    assert.ok(await page.evaluate('window.__live === true'), 'no reload happened');
  } finally {
    await live.close();
  }
});
