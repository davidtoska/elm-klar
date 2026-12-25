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

// Picks an option of a long Select by its text.
async function pickOption(id, words) {
  await page.click('#' + id);
  const option = `Array.from(document.querySelectorAll('#${id}-listbox [role=option]')).find(o => o.textContent.trim() === ${JSON.stringify(words)})`;
  await page.wait(`!!(${option})`, `the option ${words}`);
  await page.click(`#${id}-listbox [role=option]`, words);
  await page.wait(`document.querySelector('#${id}').textContent.includes(${JSON.stringify(words)})`, `${words} chosen in ${id}`);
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
  await page.wait('Array.from(document.querySelectorAll("table")).some(t => t.querySelectorAll("tbody tr").length >= 168)', 'the hidden data table of 7 days (168 hourly rows)');
  await open('/services/payments?tab=overview&range=7d');
  await page.wait('Array.from(document.querySelectorAll("table")).some(t => t.querySelectorAll("tbody tr").length >= 168)', 'the hidden data table again after reload');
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

const spanOf = async () => page.evaluate('(() => { const q = new URLSearchParams(location.search); return q.has("since") ? { since: Number(q.get("since")), until: Number(q.get("until")) } : null; })()');
const points = () => page.evaluate('document.querySelectorAll("#chart-requests button[data-tip]").length');
const pickPoint = (index) => page.evaluate(`document.querySelectorAll("#chart-requests button[data-tip]")[${index}].click()`);

test('J1 narrow: a click on a chart point narrows the range one step, centred, and the address says so', { timeout: 120000 }, async () => {
  await signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');
  await open('/?range=6h&refresh=off');
  await page.wait('document.querySelectorAll("#chart-requests button[data-tip]").length > 100', 'the 6 h chart (180 points)');
  assert.equal(await points(), 180);
  await pickPoint(90);
  await page.wait('location.search.includes("since=")', 'since= in the address');
  assert.ok(!(await where()).includes('range='), 'a narrowed range has no preset');
  const first = await spanOf();
  assert.equal(first.until - first.since, 3600000, 'one step down from 6 h is 1 h');
  await page.wait('document.querySelectorAll("#chart-requests button[data-tip]").length === 60', 'the 1 h chart (60 points)');
  await see('Showing');
  // the click was in the middle of the 6 h span: the new hour is centred on it
  const now = (await page.evaluate('fetch("/api/simulator").then(r => r.json())')).now;
  const middle = (first.since + first.until) / 2;
  assert.ok(Math.abs(middle - (now - 3 * 3600000)) < 5 * 60000, 'centred on the point that was clicked: ' + JSON.stringify({ middle, now, diff: middle - (now - 3 * 3600000) }));
  // reload keeps it
  await open('/' + (await where()).replace(/^\//, ''));
  await page.wait('document.querySelectorAll("#chart-requests button[data-tip]").length === 60', 'the same hour after reload');
  assert.deepEqual(await spanOf(), first);
  // 1 h -> 15 min -> stays
  await pickPoint(30);
  await page.wait('document.querySelectorAll("#chart-requests button[data-tip]").length === 15', 'the 15 min chart (15 points)');
  const small = await spanOf();
  assert.equal(small.until - small.since, 900000);
  await pickPoint(7);
  await sleep(600);
  assert.deepEqual(await spanOf(), small, '15 minutes is the smallest step');
  // a preset takes the span away again
  await choose('6 h');
  await page.wait('location.search.includes("range=6h") && !location.search.includes("since=")', 'range=6h again');
  assert.equal(page.errors.filter(e => !/favicon|api\/session/.test(JSON.stringify(e))).length, 0);
});

test('J1 custom: two moments make a range in the address, a bad pair is refused with the reason', { timeout: 120000 }, async () => {
  await signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');
  await open('/services/payments?range=24h&refresh=off');
  await page.wait('document.querySelectorAll("#chart-requests button[data-tip]").length === 144', 'the 24 h chart');
  await page.click('#range-custom');
  await page.wait('!!document.querySelector("#range-from-date") && document.querySelector("#range-from-date").value.length === 10', 'the pickers, filled from the range');
  // earlier day for the start: a two day span, 10 minute steps do not apply, hourly buckets do
  const to = await page.evaluate('document.querySelector("#range-to-date").value');
  const day = (n) => { const d = new Date(to + 'T00:00:00Z'); d.setUTCDate(d.getUTCDate() - n); return d.toISOString().slice(0, 10); };
  await page.text('#range-from-date', day(2));
  await page.click('#range-apply');
  await page.wait('location.search.includes("since=")', 'since= in the address');
  const two = await spanOf();
  assert.ok(two.until - two.since > 2 * 86400000 - 120000 && two.until - two.since < 3 * 86400000, 'a span of two to three days');
  await page.wait('document.querySelectorAll("#chart-requests button[data-tip]").length >= 47 && document.querySelectorAll("#chart-requests button[data-tip]").length <= 72', 'hourly points for the span');
  assert.ok((await where()).startsWith('/services/payments?tab=overview&since='), 'the tab stays in the address');
  await see('Showing');
  const server = await page.evaluate(`fetch("/api/metrics/query?metric=requests&services=payments&since=${two.since}&until=${two.until}").then(r => r.json())`);
  assert.equal(await points(), server.times.length, 'the chart draws what the server answered');
  // a bad pair: the end before the start
  await page.click('#range-custom');
  await page.wait('!!document.querySelector("#range-to-date")', 'the pickers again');
  await page.text('#range-to-date', day(5));
  await page.click('#range-apply');
  await page.wait('(document.querySelector("#range-problem")?.innerText ?? "").includes("at least a minute")', 'the reason');
  assert.deepEqual(await spanOf(), two, 'the range did not change');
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

test('J1 stale: a failed refresh keeps the old charts and says so, and Try again brings the notice away', { timeout: 90000 }, async () => {
  await signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');
  await open('/?refresh=10s');
  await page.wait('document.querySelectorAll("#chart-requests button[data-tip]").length === 60', 'the 1 h chart drawn');
  assert.ok(!(await text()).includes('Some data is out of date'), 'no notice while the data is fresh');
  await page.send('Network.enable');
  await page.send('Network.setBlockedURLs', { urls: ['*metrics/query*'] });
  try {
    await see('Some data is out of date');
    assert.ok((await text()).includes('The last refresh failed. Showing the previous data for:'), 'the notice names what is old');
    assert.equal(await points(), 60, 'the old points stay on the chart');
  } finally {
    await page.send('Network.setBlockedURLs', { urls: [] });
  }
  await page.click('button', 'Try again');
  await page.wait('!document.body.innerText.includes("Some data is out of date")', 'the notice gone after a good refresh');
  assert.equal(await points(), 60);
});

test('S8 simulator: a scenario on a service starts a fault, a step moves the clock, End ends it', { timeout: 90000 }, async () => {
  await signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');
  await open('/simulator');
  await see('Run scenario');
  const before = await page.evaluate('fetch("/api/simulator").then(r => r.json())');
  assert.equal(before.mode, 'frozen');
  await pickOption('simulator-scenario', 'Error burst');
  await pickOption('simulator-service', 'Payments');
  await page.click('#run-scenario');
  await page.wait('!!document.querySelector("button[aria-label=\\"End Payments\\"]")', 'the fault in the list');
  const running = await page.evaluate('fetch("/api/simulator").then(r => r.json())');
  assert.equal(running.faults.length, before.faults.length + 1);
  await page.click('#step-clock');
  await page.wait(`fetch('/api/simulator').then(r => r.json()).then(s => s.now === ${before.now + 60000})`, 'the clock a minute on');
  await see('13:01');
  const after = await page.evaluate('fetch("/api/simulator").then(r => r.json())');
  assert.equal(after.now - before.now, 60000);
  // pulse-f2-4: a fault no deploy caused has no step for one, and only what has happened says so
  const steps = await page.evaluate(`Array.from(document.querySelectorAll('main [aria-label="What happens next"] > li')).map(l => l.innerText)`);
  assert.equal(steps.length, 5, JSON.stringify(steps));
  assert.ok(/Fault active/.test(steps[0]) && /Happened/.test(steps[0]) && /Page sent/.test(steps[4]), JSON.stringify(steps));
  assert.ok(steps.every((step) => /Happened/.test(step) === /\d\d:\d\d/.test(step) && /Happened/.test(step) !== /Not yet/.test(step)), JSON.stringify(steps));
  await page.click('button[aria-label="End Payments"]');
  await page.wait('!document.querySelector("button[aria-label=\\"End Payments\\"]")', 'the fault gone from the list');
  await page.wait('document.activeElement?.id.startsWith("end-fault-")', 'the focus on the next fault');
  // pulse-f3-5: a second scenario in the same minute starts its own chain
  await pickOption('simulator-scenario', 'External provider timeout');
  await pickOption('simulator-service', 'Payments');
  await page.click('#run-scenario');
  await page.wait('!!document.querySelector("button[aria-label=\\"End Payments\\"]")', 'the second fault in the list');
  const again = await page.evaluate(`Array.from(document.querySelectorAll('main [aria-label="What happens next"] > li')).map(l => l.innerText)`);
  assert.ok(/Fault active/.test(again[0]) && /Happened/.test(again[0]) && again.slice(1).every((step) => /Not yet/.test(step)), JSON.stringify(again));
  await page.click('button[aria-label="End Payments"]');
  await page.wait('!document.querySelector("button[aria-label=\\"End Payments\\"]")', 'the second fault gone from the list');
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

test('QA 1-12, 2-9: What happens next gets its times and links as they happen', { timeout: 120000 }, async () => {
  await signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');
  await open('/simulator');
  await see('Run scenario');
  await pickOption('simulator-scenario', 'Bad deploy');
  await pickOption('simulator-service', 'Payments');
  await page.click('#run-scenario');
  const line = (words) => `Array.from(document.querySelectorAll('main [aria-label="What happens next"] > li')).find(l => l.innerText.includes(${JSON.stringify(words)}))`;
  await page.wait(`!!${line('Page sent')}`, 'the chain');
  for (let i = 0; i < 12; i++) {
    if (await page.evaluate(`/\\d\\d:\\d\\d/.test(${line('Page sent')}.innerText)`)) break;
    const now = await page.evaluate('fetch("/api/simulator").then(r => r.json()).then(s => s.now)');
    await page.click('#step-clock');
    await page.wait(`fetch('/api/simulator').then(r => r.json()).then(s => s.now > ${now})`, 'the clock to move');
    await new Promise((done) => setTimeout(done, 300));
  }
  for (const words of ['Rule pending', 'Rule firing', 'Incident opened', 'Page sent']) {
    await page.wait(`/\\d\\d:\\d\\d/.test(${line(words)}.innerText)`, `the time of ${words}`);
  }
  // pulse-f2-4: what has happened says so, also with a link
  assert.deepEqual(await page.evaluate(`Array.from(document.querySelectorAll('main [aria-label="What happens next"] > li')).map(l => /Happened/.test(l.innerText))`), [true, true, true, true, true, true]);
  assert.match(await page.evaluate(`${line('Incident opened')}.querySelector('a').getAttribute('href')`), /^\/incidents\/\d+$/);
});
