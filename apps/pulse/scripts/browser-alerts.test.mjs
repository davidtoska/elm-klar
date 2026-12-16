// Pulse browser file, slice S13: the alert rules list, one rule, silences and the service's Alerts tab.
// C3 (the three routes), the version conflict of the switch, and J4 (silence payments, run the scenario).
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

const call = (method, path, body) => page.evaluate(`fetch(${JSON.stringify('/api' + path)}, { method: ${JSON.stringify(method)}, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 's13-' + Math.random() }, body: ${body === undefined ? 'undefined' : JSON.stringify(JSON.stringify(body))} }).then(async r => ({ status: r.status, body: await r.json().catch(() => ({})) }))`);

async function signInAs(email, password) {
  await open('/sign-in');
  assert.equal((await call('POST', '/session', { email, password })).status, 200);
}

const engineer = () => signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');

const ruleNamed = async (name) => {
  const list = await page.evaluate('fetch("/api/alert-rules?pageSize=100").then(r => r.json())');
  return list.items.find(r => r.name === name);
};

test('C3 rules: the list says each rule as a sentence with the aggregation, window, for and recovery words', { timeout: 90000 }, async () => {
  await engineer();
  await open('/alert-rules');
  await see('Payments error rate');
  const row = await page.evaluate('Array.from(document.querySelectorAll("tbody tr")).find(r => r.textContent.includes("Payments error rate")).textContent');
  assert.match(row, /Error rate/, row);
  assert.match(row, /average over \d+ min/, row);
  assert.match(row, /recovers after \d+ min/, row);
  await open('/alert-rules');
  assert.equal(page.errors.filter(e => !/favicon|api\/session|alert-rules\/999999|status of 409/.test(JSON.stringify(e))).length, 0);
});

test('C3 rule: the page shows the sentence, states per service, runbook, JSON and history', { timeout: 90000 }, async () => {
  await engineer();
  const rule = await ruleNamed('Payments error rate');
  await open(`/alert-rules/${rule.id}`);
  await see('State per service');
  await see('Recent events');
  await see('Runbook');
  await see('Rule as JSON');
  await see('Change history');
  await page.wait('!!document.querySelector("#rule-metric")', 'the metric chart');
  await open('/alert-rules/999999');
  await see('That record does not exist.');
});

test('C3 service: the Alerts tab lists Payments error rate for payments', { timeout: 90000 }, async () => {
  await engineer();
  await open('/services/payments?tab=alerts');
  await see('Payments error rate');
  assert.ok(!(await page.evaluate('document.body.innerText')).includes('Shipping error rate'), 'only the rules that hold payments');
});

test('S13 switch: toggling a rule another session changed shows the conflict and the fresh row', { timeout: 90000 }, async () => {
  await engineer();
  await open('/alert-rules');
  await see('Payments error rate');
  const rule = await ruleNamed('Payments error rate');
  // another session turns it off first: the version moves on
  const other = await call('PATCH', `/alert-rules/${rule.id}/enabled`, { enabled: !rule.enabled, version: rule.version });
  assert.equal(other.status, 200);
  await page.click(`#rule-switch-${rule.id}`);
  await see('Someone else saved this rule first.');
  await page.wait(`!!document.querySelector("#rule-switch-${rule.id}") && document.querySelector("#rule-switch-${rule.id}").checked === ${!rule.enabled}`, 'the fresh row');
  // now the list holds the new version: the switch saves
  await page.click(`#rule-switch-${rule.id}`);
  await see('Turned');
  assert.equal((await ruleNamed('Payments error rate')).enabled, rule.enabled);
});

test('J4 silence: silence payments for an hour, run the scenario and step: the state is silenced', { timeout: 120000 }, async () => {
  await engineer();
  await open('/services/payments?tab=alerts');
  await see('Payments error rate');
  await page.click('#silence-service');
  await page.wait('location.pathname === "/silences"', 'the silences page');
  await page.wait('!!document.querySelector("#silence-form")', 'the form');
  await page.text('#silence-form input', 'Payments planned work');
  await page.click('#silence-save');
  await see('Silence Payments planned work created.');
  await page.wait('Array.from(document.querySelectorAll("tbody tr")).some(r => r.textContent.includes("Payments planned work") && r.textContent.includes("Active"))', 'the active silence in the table');
  assert.equal((await call('POST', '/simulator/scenarios', { scenario: 'errorBurst', service: 'payments' })).status, 201);
  for (let i = 0; i < 3; i++) assert.equal((await call('POST', '/simulator/step', { steps: 1, seconds: 60 })).status, 200);
  const rule = await ruleNamed('Payments error rate');
  const detail = (await call('GET', `/alert-rules/${rule.id}`)).body;
  const payments = detail.states.find(s => s.serviceKey === 'payments');
  assert.equal(payments?.state, "silenced", JSON.stringify(detail.states));
  const firing = (await call('GET', '/alerts?pageSize=100')).body.items.filter(e => e.serviceKey === 'payments' && e.ruleId === rule.id);
  assert.equal(firing.length, 0, 'no firing alert for the silenced pair');
  // end it from the table: a confirmation, then the row is ended
  const mine = (await call('GET', '/silences?pageSize=50')).body.items.find(x => x.name === 'Payments planned work');
  await page.click('#end-silence-' + mine.id);
  await see('Alerts for these services can page again at once.');
  await page.click('[role=alertdialog] button, dialog button', 'End now');
  await see('ended.');
  const errs = page.errors.filter(e => !/favicon|api\/session|alert-rules\/999999|status of 409/.test(JSON.stringify(e)));
  assert.equal(errs.length, 0, JSON.stringify(errs));
  assert.ok((await where()).startsWith('/silences'));
});
