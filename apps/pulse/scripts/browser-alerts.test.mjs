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
  await page.wait('document.activeElement?.id === "new-silence"', 'the focus on New silence: End now went away with the row');
  const errs = page.errors.filter(e => !/favicon|api\/session|alert-rules\/999999|status of 409/.test(JSON.stringify(e)));
  assert.equal(errs.length, 0, JSON.stringify(errs));
  assert.ok((await where()).startsWith('/silences'));
});

// ---- silences: state filter and the edit form (PUT from the client) ----

const base = Date.parse('2026-12-13T12:00:00Z');
const HOUR = 3600000;
const scopeOn = (key) => ({ type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field: 'service', operator: 'is', values: [key] }] });
const silenceNamed = async (name) => (await call('GET', '/silences?pageSize=100')).body.items.find(x => x.name === name);
const rows = () => page.evaluate('Array.from(document.querySelectorAll("tbody tr")).map(r => r.textContent)');
const noise = () => page.errors.filter(e => !/favicon|api\/session|alert-rules\/999999|status of 409/.test(JSON.stringify(e)));

test('S13 silences: the state filter shows only active, scheduled or ended, and the address keeps it', { timeout: 90000 }, async () => {
  await engineer();
  assert.equal((await call('POST', '/silences', { name: 'S13 filter active', scope: scopeOn('search'), reason: '', startsAt: base - HOUR, endsAt: base + 10 * HOUR, onStatusPage: false })).status, 201);
  assert.equal((await call('POST', '/silences', { name: 'S13 filter planned', scope: scopeOn('search'), reason: '', startsAt: base + 48 * HOUR, endsAt: base + 49 * HOUR, onStatusPage: false })).status, 201);
  await open('/silences');
  await see('S13 filter active');
  await page.click('label, button, [role=radio]', 'Scheduled');
  await page.wait('location.search.includes("state=scheduled")', 'state in the address');
  await page.wait('Array.from(document.querySelectorAll("tbody tr")).length > 0 && !document.body.innerText.includes("S13 filter active")', 'only scheduled rows');
  assert.ok((await rows()).every(r => r.includes('Scheduled')), JSON.stringify(await rows()));
  assert.ok((await rows()).some(r => r.includes('S13 filter planned')));
  await open('/silences?state=ended');
  await page.wait('Array.from(document.querySelectorAll("tbody tr")).length > 0', 'ended rows');
  assert.ok((await rows()).every(r => r.includes('Ended')), JSON.stringify(await rows()));
  await open('/silences?state=active');
  await see('S13 filter active');
  assert.ok((await rows()).every(r => r.includes('Active')), JSON.stringify(await rows()));
  assert.equal(noise().length, 0, JSON.stringify(noise()));
});

test('S13 silences: the edit form loads the silence, saves with PUT and keeps scope and rule', { timeout: 90000 }, async () => {
  await engineer();
  const rule = await ruleNamed('Payments error rate');
  const made = await call('POST', '/silences', { name: 'S13 edit me', scope: scopeOn('payments'), ruleId: rule.id, reason: 'first', startsAt: base - HOUR, endsAt: base + 10 * HOUR, onStatusPage: false });
  assert.equal(made.status, 201);
  const before = made.body;
  await open('/silences');
  await see('S13 edit me');
  await page.click(`#edit-silence-${before.id}`);
  await page.wait('!!document.querySelector("#silence-form")', 'the form');
  await see('Edit silence');
  assert.equal(await page.evaluate('document.querySelector("#silence-form input").value'), 'S13 edit me');
  await page.text('#silence-form input', 'S13 edited');
  await page.click('#silence-save');
  await see('Silence S13 edited saved.');
  const after = await silenceNamed('S13 edited');
  assert.equal(after.id, before.id);
  assert.equal(after.version, before.version + 1);
  assert.equal(after.ruleId, rule.id, 'the rule of the silence is kept');
  assert.deepEqual(after.scope, before.scope);
  assert.equal(after.reason, 'first');
  assert.equal(after.endsAt, before.endsAt);
  assert.equal(noise().length, 0, JSON.stringify(noise()));
});

test('S13 silences: saving a silence another session changed shows the conflict and the fresh row', { timeout: 90000 }, async () => {
  await engineer();
  const made = (await call('POST', '/silences', { name: 'S13 conflict', scope: scopeOn('payments'), reason: '', startsAt: base - HOUR, endsAt: base + 10 * HOUR, onStatusPage: false })).body;
  await open('/silences');
  await see('S13 conflict');
  await page.click(`#edit-silence-${made.id}`);
  await page.wait('!!document.querySelector("#silence-form")', 'the form');
  const other = await call('PUT', `/silences/${made.id}`, { name: 'S13 conflict by other', scope: made.scope, reason: '', startsAt: made.startsAt, endsAt: made.endsAt, onStatusPage: false, version: made.version });
  assert.equal(other.status, 200);
  await page.click('#silence-save');
  await see('Someone else saved this silence first.');
  await page.wait('document.body.innerText.includes("S13 conflict by other")', 'the fresh row behind the dialog');
  assert.equal((await silenceNamed('S13 conflict by other')).version, made.version + 1, 'the stale save wrote nothing');
});

// Chooses the option with this whole text in the select whose trigger has this id.
async function choose(id, text) {
  await page.click('#' + id);
  await page.wait('document.querySelectorAll("[role=option]").length > 0', `the options of ${id}`);
  await page.click('[role=option]', text);
  await page.wait(`document.querySelector("#${id}").textContent.trim() === ${JSON.stringify(text)}`, `${id} to say ${text}`);
}

test('pulse-g1-1: the service of a silence is chosen by its name, and "the team but not Payments" leaves Payments its alerts', { timeout: 150000 }, async () => {
  await engineer();
  await open('/silences');
  await page.click('#new-silence');
  await page.text('#silence-name', 'g1-1 all but Payments');
  await page.click('#silence-scope-n0-add-rule');
  await choose('silence-scope-n1-field', 'Team');
  await choose('silence-scope-n1-v0', 'Payments');
  await page.click('#silence-scope-n0-add-rule');
  await choose('silence-scope-n2-op', 'is not');
  await choose('silence-scope-n2-v0', 'Payments');
  await page.click('#silence-save');
  await see('Silence g1-1 all but Payments created.');
  const made = await silenceNamed('g1-1 all but Payments');
  assert.deepEqual(made.scope.children.map((c) => [c.field, c.operator, c.values]), [['team', 'is', ['payments']], ['service', 'isNot', ['payments']]]);
  await see('Service is not Payments');
  // the name in place of the key is refused, with a sentence that says what is wrong
  const byName = { ...made, name: 'g1-1 by name', scope: { ...made.scope, children: [made.scope.children[0], { ...made.scope.children[1], values: ['Payments'] }] } };
  const refused = await call('POST', '/silences', { name: byName.name, scope: byName.scope, reason: '', startsAt: made.startsAt, endsAt: made.endsAt, onStatusPage: false });
  assert.deepEqual([refused.status, refused.body.fields?.scope], [422, 'There is no service with the key "Payments".']);
  page.errors.length = 0; // that refusal
  // and Payments still fires, once the silences of the cases above are over
  for (const x of (await call('GET', '/silences?state=active&pageSize=100')).body.items.filter((x) => /payments/.test(JSON.stringify(x.scope)) && x.id !== made.id)) assert.equal((await call('POST', `/silences/${x.id}/end`, {})).status, 200);
  const run = await call('POST', '/simulator/scenarios', { scenario: 'errorBurst', service: 'payments' });
  assert.equal(run.status, 201, JSON.stringify(run.body));
  for (let i = 0; i < 6; i++) assert.equal((await call('POST', '/simulator/step', { steps: 1, seconds: 60 })).status, 200);
  const incidents = (await call('GET', '/incidents?pageSize=100')).body.items.filter((i) => i.service.key === 'payments' && i.status !== 'resolved');
  assert.ok(incidents.length > 0, 'an incident is open on Payments');
  assert.equal((await call('GET', '/services/payments')).body.status, 'outage');
});

test('pulse-f3-1: a silence without a service, or with an empty one, is marked, stays open for editing and is then created', { timeout: 90000 }, async () => {
  await engineer();
  await open('/silences');
  await page.click('#new-silence');
  await page.text('#silence-name', 'f3-1 forgotten service');
  await page.click('#silence-save');
  await page.wait('(document.querySelector("#silence-scope")?.closest(".klar-field")?.innerText || "").includes("Choose which services to silence.")', 'the problem at the services');
  const free = '(b => !b.disabled && b.getAttribute("aria-busy") !== "true" && b.getAttribute("aria-disabled") !== "true")(document.querySelector("#silence-save"))';
  assert.ok(await page.evaluate(`${free} && !document.querySelector("#silence-name").disabled && !document.querySelector("#silence-form").innerText.includes("Saving")`), 'nothing is being saved');
  await page.click('#silence-scope-n0-add-rule');
  await page.click('#silence-save');
  await page.wait('document.querySelector("#silence-form").innerText.includes("Choose a value")', 'the problem at the empty condition');
  assert.ok(await page.evaluate(free), 'and still nothing is being saved');
  assert.equal(await silenceNamed('f3-1 forgotten service'), undefined);
  await choose('silence-scope-n1-v0', 'Search');
  await page.click('#silence-save');
  await see('Silence f3-1 forgotten service created.');
  await page.wait('document.activeElement?.id === "new-silence"', 'the focus on New silence');
  assert.deepEqual((await silenceNamed('f3-1 forgotten service')).scope.children.map((c) => [c.field, c.values]), [['service', ['search']]]);
  assert.equal(noise().length, 0, JSON.stringify(noise()));
});
