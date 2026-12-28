// Pulse browser file, slice X5: the alert inbox. J12 (acknowledge with `e`, the next is chosen, Undo, Enter opens an
// incident), all alerts of a service at once, silence and declare from a row, Merge into, the empty state and roles.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';
import { steps } from './steps.mjs';

let app;
let page;
let s;

before(async () => {
  app = await startPulse({ clock: 'frozen' });
  page = await browser({ waitMs: 20000 });
  s = steps(app, page);
});

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

const condition = (field, operator, ...values) => ({ type: 'condition', field, operator, values });
const all = (...children) => ({ type: 'group', combinator: 'all', not: false, children });
const inbox = async () => (await s.call('GET', '/alerts/inbox')).body;
const step = async (n) => { for (let i = 0; i < n; i++) assert.equal((await s.call('POST', '/simulator/step', { steps: 1, seconds: 60 })).status, 200); };
const rule = async (name, service, more = {}) => {
  const made = await s.call('POST', '/alert-rules', {
    name, description: '', teamKey: 'payments', level: 'critical', scope: all(condition('service', 'is', service)), condition: all(condition('requests', 'gt', '0')),
    agg: 'avg', windowMinutes: 1, forMinutes: 0, recoverMinutes: 5, noData: 'ok', action: 'notify', runbookMd: '', version: 1, ...more,
  });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  return made.body.id;
};
// The row that is chosen, by its title.
const selected = () => page.evaluate(`document.querySelector('#alert-inbox [aria-selected=true], #alert-inbox [aria-current=true]')?.innerText ?? ''`);
const chosenIs = (words) => page.wait(`(document.querySelector('#alert-inbox [aria-selected=true], #alert-inbox [aria-current=true]')?.innerText ?? '').includes(${JSON.stringify(words)})`, `the chosen row "${words}"`);
const pick = async (words) => { await page.click(await s.mark(`Array.from(document.querySelectorAll('#alert-inbox [role=option], #alert-inbox button')).find(e => e.innerText.includes(${JSON.stringify(words)}))`, `the row "${words}"`)); await chosenIs(words); };

test('J12 `e` acknowledges two alerts and the next is chosen each time; Undo brings one back; Enter opens an incident', { timeout: 180000 }, async () => {
  await s.signIn('lead');
  for (const name of ['J12 first', 'J12 second', 'J12 third']) await rule(name, 'payments');
  await step(2);
  await s.open('/');
  await s.see('Recent changes'); // the overview is drawn, so the shell listens to keys
  await page.key('g');
  await page.key('a');
  await page.wait('location.pathname === "/alerts"', 'g a opens the inbox');
  await s.see('J12 first');
  const order = (await inbox()).filter((r) => /^J12/.test(r.title)).map((r) => r.title);
  assert.equal(order.length, 3);
  await pick(order[0]);
  await page.key('e');
  await chosenIs(order[1]);
  await page.wait(`(document.activeElement?.closest('[role=option]') ?? document.activeElement)?.innerText.includes(${JSON.stringify(order[1])})`, 'the focus on the next row');
  await page.wait(`!Array.from(document.querySelectorAll('#alert-inbox [role=option], #alert-inbox li')).some(e => e.innerText.includes(${JSON.stringify(order[0])}))`, 'the first row is gone');
  await page.key('e');
  await chosenIs(order[2]);
  assert.deepEqual((await inbox()).filter((r) => /^J12/.test(r.title)).map((r) => r.title), [order[2]]);
  // Undo of the last acknowledge
  await s.press('button', 'Undo');
  await s.see(order[1]);
  await page.wait(`fetch('/api/alerts/inbox').then(r => r.json()).then(l => l.filter(r => /^J12/.test(r.title)).length === 2)`, 'one is back on the server');
  // the pane: value, sentence and chart of the chosen alert
  await page.wait('!!document.querySelector("#inbox-metric-trend") && document.body.innerText.includes("Threshold")', 'the 30-minute chart');
  // an incident row: Enter opens it
  const incident = (await inbox()).find((r) => r.kind === 'incident');
  await pick(incident.title);
  await page.key('Enter');
  await page.wait(`location.pathname === "/incidents/${incident.incident.number}"`, 'Enter opens the incident');
  await s.see(incident.title);
  s.clean();
});

test('J12b all alerts of a service in one press, and Undo takes all back; silence for an hour takes the row away', { timeout: 120000 }, async () => {
  await s.signIn('lead');
  await rule('J12b fourth', 'payments');
  await step(1);
  await s.open('/alerts');
  await pick('J12b fourth');
  const mine = async () => (await inbox()).filter((r) => r.serviceKey === 'payments' && r.action === 'notify').length;
  const before = await mine();
  assert.ok(before >= 3);
  await page.click('#inbox-ack-trigger');
  await s.press('menuitem', (await page.evaluate(`Array.from(document.querySelectorAll('[role=menuitem]')).find(e => e.innerText.includes('Acknowledge all ${before} for Payments')).innerText.trim()`)));
  await s.see(`Acknowledged ${before} alerts.`);
  assert.equal(await mine(), 0);
  await s.press('button', 'Undo');
  await s.see('J12b fourth');
  assert.equal(await mine(), before);
  await pick('J12b fourth');
  await page.key('s');
  await s.see('Silenced for 1 hour on Payments');
  assert.equal(await mine(), before - 1);
  const silences = (await s.call('GET', '/silences?state=active')).body.items;
  assert.ok(silences.some((x) => x.name.includes('J12b fourth')), 'a silence with the name of the rule');
  s.clean();
});

test('J12b Undo after a lost answer: the same alert acknowledged and taken back once more is carried out', { timeout: 150000 }, async () => {
  await s.signIn('lead');
  await rule('J12b undone', 'checkout');
  await step(1);
  await s.open('/alerts');
  const waiting = async () => (await inbox()).some((r) => r.title === 'J12b undone');
  // the server takes the first Undo back, and the page never hears it
  await page.evaluate(`(() => {
    const open = XMLHttpRequest.prototype.open, listen = XMLHttpRequest.prototype.addEventListener;
    let first;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { if (url.endsWith('/api/alerts/unack')) first ??= this; return open.call(this, method, url, ...rest); };
    XMLHttpRequest.prototype.addEventListener = function (type, heard, ...rest) {
      if (type === 'error') this.lost = heard;
      return listen.call(this, type, event => (this === first && type === 'load' ? this.lost : heard).call(this, event), ...rest);
    };
  })()`);
  for (const heard of [false, true]) {
    await pick('J12b undone');
    await page.key('e');
    await s.see('Acknowledged: J12b undone');
    assert.equal(await waiting(), false);
    await s.press('button', 'Undo');
    await page.wait(`fetch('/api/alerts/inbox').then(r => r.json()).then(l => l.some(r => r.title === 'J12b undone'))`, heard ? 'the second Undo reached the server' : 'the first Undo reached the server');
    if (!heard) {
      await page.click(await s.mark(`document.querySelector('a[href="/services"]')`, 'the services'));
      await page.wait(`location.pathname === '/services'`, 'another page');
      await page.click(await s.mark(`document.querySelector('a[href="/alerts"]')`, 'the alert inbox'));
      await s.see('J12b undone');
    }
  }
  s.clean();
});

test('J12c declare from a row fills the first step; Merge into folds the incident into another', { timeout: 150000 }, async () => {
  await s.signIn('lead');
  await s.open('/alerts');
  await pick('J12 third');
  await page.key('d');
  await page.wait('location.pathname === "/incidents/new"', 'the declare form');
  await page.wait(`Array.from(document.querySelectorAll('input')).some(i => i.value === 'Payments: J12 third')`, 'the title is filled');
  await s.see('Payments (payments)');
  const numbers = [];
  for (const title of ['J12c one', 'J12c two']) {
    const made = await s.call('POST', '/incidents', { title, severity: 'sev4', serviceKey: 'search', summary: '', customerImpact: false });
    assert.equal(made.status, 201, JSON.stringify(made.body));
    numbers.push(made.body.number);
  }
  await s.open(`/incidents/${numbers[1]}`);
  await s.see('J12c two');
  await page.click('#incident-menu-trigger, #incident-menu button');
  await s.press('menuitem', 'Merge into ...');
  // without a choice the field is marked and says what is missing
  assert.equal(await page.evaluate('document.getElementById("action-apply").innerText.trim()'), 'Merge');
  await page.click('#action-apply');
  await s.see('Choose an incident.');
  assert.equal(await page.evaluate('document.getElementById("action-person").getAttribute("aria-invalid")'), 'true');
  await s.choose('Open incident', 'J12c one');
  await page.click('#action-apply');
  await page.wait(`location.pathname === "/incidents/${numbers[0]}"`, 'the other incident opens');
  await s.see(`INC-${numbers[1]} was merged into INC-${numbers[0]}.`);
  const old = (await s.call('GET', `/incidents/${numbers[1]}`)).body;
  assert.deepEqual([old.status, old.mergedInto], ['resolved', numbers[0]]);
  s.clean();
});

test('J12d roles and the empty state: comms reads without buttons that act, viewer is refused, nothing firing says so', { timeout: 150000 }, async () => {
  await s.signIn('comms');
  await s.open('/alerts');
  await pick('J12 third');
  assert.equal(await s.has('button', 'Silence for 1 h'), false);
  assert.equal(await s.has('button', 'Acknowledge'), false);
  assert.equal(await s.has('button', 'Open rule'), true);
  const before = (await inbox()).length;
  await page.key('e');
  await page.key('s');
  assert.equal((await inbox()).length, before, 'the keys do nothing either');
  for (const [path, body] of [['/alerts/ack', { serviceKey: 'payments' }], ['/silences', {}]]) assert.equal((await s.call('POST', path, body)).status, 403);
  s.clean(/403/);
  await s.signIn('viewer');
  await s.open('/alerts');
  await s.see('alert.read');
  assert.equal((await s.call('GET', '/alerts/inbox')).status, 403);
  s.clean(/403/);
  // The admin clears the board: every incident resolved, every alert acknowledged.
  await s.signIn('admin');
  for (const row of (await inbox())) if (row.kind === 'incident') assert.equal((await s.call('POST', `/incidents/${row.incident.number}/resolve`, { force: true })).status, 200);
  for (const row of (await inbox())) assert.equal((await s.call('POST', `/alerts/${row.eventId}/ack`, {})).status, 200);
  await s.open('/alerts');
  await s.see('Nothing is firing.');
  await checkPage(page, { label: 'inbox empty' });
  await page.key('?');
  await s.see('Acknowledge all for the service');
  s.clean();
});
