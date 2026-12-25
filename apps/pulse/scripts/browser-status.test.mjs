// Pulse browser file, slice S21: the public status page and the public update composer.
// J9 (a public update from the template "Identified" shows the component degraded on /status with no session,
// the resolved post is operational again), the silence that becomes planned maintenance, the EN / NB switch.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';
import { steps } from './steps.mjs';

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

const call = (method, path, body) => page.evaluate(`fetch(${JSON.stringify('/api' + path)}, { method: ${JSON.stringify(method)}, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 's21-' + Math.random() }, body: ${body === undefined ? 'undefined' : JSON.stringify(JSON.stringify(body))} }).then(async r => ({ status: r.status, body: await r.json().catch(() => ({})) }))`);

async function signInAs(email, password) {
  await open('/sign-in');
  assert.equal((await call('POST', '/session', { email, password })).status, 200);
}

const emma = () => signInAs('emma.nygard@brygga.example', 'pulse-comms-1');
const base = Date.parse('2026-12-13T12:00:00Z');
const HOUR = 3600000;
const scopeOn = (key) => ({ type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field: 'service', operator: 'is', values: [key] }] });

// A control by its visible text: the segment of a SegmentedControl, a menu item, a button.
const pressText = (selector, text) => page.evaluate(`(() => { const el = Array.from(document.querySelectorAll(${JSON.stringify(selector)})).find(e => e.innerText.trim() === ${JSON.stringify(text)}); if (!el) throw Error('no ' + ${JSON.stringify(text)}); el.click(); return true; })()`);

// The row of a component on the public page: its card line with the status badge.
const componentLine = (name) => page.evaluate(`(() => { const s = Array.from(document.querySelectorAll('strong')).find(e => e.innerText.trim() === ${JSON.stringify(name)}); return s ? s.closest('div').parentElement.innerText : ''; })()`);

async function publicUpdate(number, template, expectWords, impact) {
  await open(`/incidents/${number}`);
  await see('Internal note');
  await pressText('label', 'Public update');
  await see('Status page: ');
  await page.evaluate('Array.from(document.querySelectorAll("button")).find(b => b.innerText.trim() === "Templates").click()');
  await page.wait('Array.from(document.querySelectorAll("[role=menuitem]")).some(e => e.innerText.trim() === ' + JSON.stringify(template) + ')', 'the template menu');
  await pressText('[role=menuitem]', template);
  await see('Preview: what the public sees');
  await page.wait(`document.getElementById("public-preview").innerText.includes(${JSON.stringify(expectWords)})`, "the preview shows the text");
  if (impact) await steps(app, page).choose('Impact on customers', impact); // the first update must say it (QA 1-4)
  await page.click('#public-post');
  await see('The update is on the status page.');
}

test('J9 public update: Identified from the template shows the component degraded on /status; resolved is operational', { timeout: 180000 }, async () => {
  await emma();
  const made = await call('POST', '/incidents', { title: 'J9 card payments slow', severity: 'sev3', serviceKey: 'payments' });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const number = made.body.number;
  await publicUpdate(number, 'Identified', 'We have found the cause', 'Degraded performance');

  const posts = (await call('GET', `/status-posts?incident=${number}`)).body.items;
  assert.equal(posts.length, 1);
  assert.equal(posts[0].state, 'identified');
  assert.equal(posts[0].impact, 'degraded');
  // The incident timeline has the public event, marked as such by the server.
  const events = (await call('GET', `/incidents/${number}/events`)).body.items;
  assert.ok(events.some(e => e.kind === 'update' && e.isPublic), 'a public update event');

  // /status with no session at all: no request answers 401.
  await call('DELETE', '/session');
  await open('/status');
  await see('Card payments');
  await see('% uptime over 90 days');
  await page.wait('document.body.innerText.includes("Card payments")', 'the component');
  assert.match(await componentLine('Card payments'), /Degraded/);
  await see('J9 card payments slow');
  await see('We have found the cause');
  const statuses = await page.evaluate('performance.getEntriesByType("resource").filter(e => e.name.includes("/api/")).map(e => e.name.split("/api")[1] + " " + e.responseStatus)');
  assert.ok(statuses.length >= 1 && statuses.every(s => s.endsWith(' 200')), `only 200s: ${statuses}`);
  assert.ok(!statuses.some(s => s.startsWith('/session')), 'no session request');
  assert.equal(await where(), '/status');
  assert.ok(await page.evaluate('!!document.getElementById("status-days")'), 'the 90 day heat map');

  // The switch to Norwegian.
  await pressText('label', 'NB');
  await see('Noen systemer er svekket');
  await pressText('label', 'EN');

  // Resolve the post from the incident page: operational again.
  await emma();
  await publicUpdate(number, 'Resolved', 'This is resolved');
  assert.equal((await call('GET', `/status-posts?incident=${number}`)).body.items[0].state, 'resolved');
  await call('DELETE', '/session');
  await open('/status');
  await see('Card payments');
  assert.match(await componentLine('Card payments'), /Operational/);
  // the seed has a maintenance under way (2-19), and nothing is out
  await see('Planned maintenance is under way');
  await see('Legacy batch window');
  assert.ok(!(await page.evaluate('/outage|degraded/i.test(document.getElementById("status-overall").innerText)')), 'nothing is out');
});

test('S21 maintenance: a silence saved with "show on the status page" is planned maintenance on /status', { timeout: 90000 }, async () => {
  await signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');
  const made = await call('POST', '/silences', { name: 'S21 search upgrade', scope: scopeOn('search'), reason: 'We upgrade the search index.', startsAt: base + 40 * HOUR, endsAt: base + 42 * HOUR, onStatusPage: true });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  await call('DELETE', '/session');
  await open('/status');
  await see('Planned maintenance');
  await see('S21 search upgrade');
  await see('We upgrade the search index.');
  const pub = await page.evaluate('fetch("/api/public/status").then(r => r.text())');
  assert.ok(!/@brygga|"email"|authorId/.test(pub), 'nothing personal in the public JSON');
});
