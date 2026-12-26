// Pulse browser file, slice S14: the rule editor (screen 13). J3 (create a rule, the preview is asked
// once after typing stops, save, run Error burst, the rule fires), the operator whitelist of both
// builders, a server refusal shown at the scope builder, the saved numbers read back, Duplicate.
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
const sleep = (ms) => new Promise((r) => setTimeout(r, ms));

// Types into a field with key events, after selecting what it holds (a NumberInput ignores Ctrl+A).
async function typeInto(selector, value) {
  await page.click(selector);
  await page.evaluate(`document.querySelector(${JSON.stringify(selector)}).select()`);
  for (const ch of String(value)) {
    await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: ch, text: ch, unmodifiedText: ch });
    await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: ch });
  }
  await page.wait(`document.querySelector(${JSON.stringify(selector)}).value === ${JSON.stringify(String(value))}`, `${selector} to hold ${value}`);
}

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.send('Page.bringToFront');
  await page.wait('!window.__old && document.readyState === "complete"', `the page at ${path} to load`);
}

const call = (method, path, body) => page.evaluate(`fetch(${JSON.stringify('/api' + path)}, { method: ${JSON.stringify(method)}, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 's14-' + Math.random() }, body: ${body === undefined ? 'undefined' : JSON.stringify(JSON.stringify(body))} }).then(async r => ({ status: r.status, body: await r.json().catch(() => ({})) }))`);

async function engineer() {
  await open('/sign-in');
  assert.equal((await call('POST', '/session', { email: 'aisha.rahman@brygga.example', password: 'pulse-engineer-1' })).status, 200);
}

const ruleNamed = async (name) => (await call('GET', '/alert-rules?pageSize=100')).body.items.find((r) => r.name === name);
const previews = () => page.evaluate('performance.getEntriesByType("resource").filter(e => e.name.includes("/api/alert-rules/preview")).length');
const options = () => page.evaluate('Array.from(document.querySelectorAll("[role=option]")).map(o => o.textContent.trim())');
const noise = () => page.errors.filter((e) => !/favicon|api\/session|status of 422/.test(JSON.stringify(e)));

// Chooses the option with this text in the select whose trigger has this id.
async function choose(id, text) {
  await page.click('#' + id);
  await page.wait('document.querySelectorAll("[role=option]").length > 0', `the options of ${id}`);
  await page.click('[role=option]', text);
  await page.wait(`document.querySelector("#${id}").textContent.trim() === ${JSON.stringify(text)}`, `${id} to say ${text}`);
}

// A new rule: its name, the scope "service is <service>", chosen by its name, and the condition "error rate is above <n>"
// typed last, character by character.
async function fillRule(name, service, value) {
  await open('/alert-rules/new');
  await page.wait('!!document.querySelector("#rule-form")', 'the rule form');
  await page.text('#alert-rule-name', name);
  await page.click('#alert-rule-scope-n0-add-rule');
  await choose('alert-rule-scope-n1-v0', service);
  await choose('alert-rule-window', '1 minute');
  await typeInto('#alert-rule-for', '0');
  await page.click('#alert-rule-condition-n0-add-rule');
  await page.wait('!!document.querySelector("#alert-rule-condition-n1-op")', 'the condition row');
  await page.click('#alert-rule-condition-n1-op');
  await page.wait('document.querySelectorAll("[role=option]").length > 0', 'the operators');
  await page.click('[role=option]', '>');
  await page.click('#alert-rule-condition-n1-v0');
  for (const ch of String(value)) await page.send('Input.insertText', { text: ch });
}

test('J3 rule: create a rule on payments error rate over 2 %, the preview is asked once, it fires after Error burst', { timeout: 150000 }, async () => {
  await engineer();
  await fillRule('J3 payments errors', 'Payments', '2');
  await page.wait('/would (not )?have fired/.test(document.querySelector("#rule-preview").innerText)', 'the preview total');
  await page.wait('document.querySelector("#rule-preview").innerText.includes("In scope: 1 of")', 'one service in scope');
  await sleep(1200);
  assert.equal(await previews(), 1, 'the preview is asked once, after typing stopped');
  await page.click('#rule-save');
  await page.wait('/^\\/alert-rules\\/\\d+$/.test(location.pathname)', 'the rule page');
  await see('J3 payments errors');
  // before the first evaluation the chart is already about the service of the rule
  await page.wait('/Payments: from /.test(document.body.innerText)', 'the chart of Payments');
  assert.ok(!(await page.evaluate('document.body.innerText.includes("All services: from")')));
  const rule = await ruleNamed('J3 payments errors');
  // read back through the API: the numbers the form sent
  assert.deepEqual([rule.agg, rule.windowMinutes, rule.forMinutes, rule.recoverMinutes], ['avg', 1, 0, 5]);
  assert.equal((await call('POST', '/simulator/scenarios', { scenario: 'errorBurst', service: 'payments' })).status, 201);
  for (let i = 0; i < 2; i++) assert.equal((await call('POST', '/simulator/step', { steps: 1, seconds: 60 })).status, 200);
  const detail = (await call('GET', `/alert-rules/${rule.id}`)).body;
  assert.equal(detail.states.find((s) => s.serviceKey === 'payments')?.state, 'firing', JSON.stringify(detail.states));
  const events = (await call('GET', `/alert-rules/${rule.id}/events`)).body;
  assert.equal((events.items || events).length, 1, JSON.stringify(events));
  await open(`/alert-rules/${rule.id}`);
  await see('Firing');
  assert.deepEqual(noise(), []);
});

test('S14 whitelist: neither builder offers an operator the server refuses', { timeout: 90000 }, async () => {
  await engineer();
  await open('/alert-rules/new');
  await page.click('#alert-rule-scope-n0-add-rule');
  await page.click('#alert-rule-scope-n1-op');
  await page.wait('document.querySelectorAll("[role=option]").length > 0', 'the scope operators');
  assert.equal((await options()).length, 2, JSON.stringify(await options()));
  await page.click('[role=option]', 'is');
  await page.click('#alert-rule-condition-n0-add-rule');
  await page.click('#alert-rule-condition-n1-op');
  await page.wait('document.querySelectorAll("[role=option]").length > 0', 'the condition operators');
  const ops = await options();
  assert.equal(ops.length, 5, JSON.stringify(ops));
  assert.deepEqual(ops, ['<', '≤', '>', '≥', 'between']);
  await page.click('[role=option]', '>');
  await page.click('#alert-rule-condition-n1-field');
  await page.wait('document.querySelectorAll("[role=option]").length > 0', 'the metrics');
  assert.equal((await options()).length, 9, JSON.stringify(await options())); // seven metrics and the two SLO burn rates (X12)
  await page.click('[role=option]', 'Error rate (%)');
});

test('S14 refusal: a scope that matches no service is refused by the server and shown at the scope builder', { timeout: 90000 }, async () => {
  await engineer();
  // Payments, and at the same time of tier 3: each exists, together they hold nothing
  await fillRule('S14 nowhere', 'Payments', '5');
  await page.click('#alert-rule-scope-n0-add-rule');
  await choose('alert-rule-scope-n2-field', 'Tier');
  await page.click('#alert-rule-scope-n2-v0');
  await page.wait('document.querySelectorAll("[role=option]").length === 3', 'the tiers');
  await page.click(`#${await page.evaluate('CSS.escape(document.querySelectorAll("[role=option]")[2].id)')}`);
  await page.wait('/would (not )?have fired/.test(document.querySelector("#rule-preview").innerText)', 'the preview');
  await page.click('#rule-save');
  await page.wait('(document.querySelector("#alert-rule-scope")?.closest(".klar-field")?.innerText || "").includes("The scope matches no service.")', 'the refusal at the scope builder');
  assert.equal(await ruleNamed('S14 nowhere'), undefined);
  assert.ok((await where()).startsWith('/alert-rules/new'));
});

test('S14 duplicate and edit: the rule page opens a copy and the editor; an edit saves with the version', { timeout: 90000 }, async () => {
  await engineer();
  const rule = await ruleNamed('Payments error rate');
  await open(`/alert-rules/${rule.id}`);
  await page.click('#duplicate-rule');
  await page.wait(`location.pathname + location.search === "/alert-rules/new?from=${rule.id}"`, 'the duplicate address');
  await page.wait('document.querySelector("#alert-rule-name")?.value === "Copy of Payments error rate"', 'the copied name');
  await page.wait('/would (not )?have fired/.test(document.querySelector("#rule-preview").innerText)', 'the preview of the copy');
  await open(`/alert-rules/${rule.id}/edit`);
  await page.wait('document.querySelector("#alert-rule-name")?.value === "Payments error rate"', 'the loaded rule');
  await typeInto('#alert-rule-recovers-after', '7');
  await page.key('Tab');
  assert.equal(await page.evaluate('document.querySelector("#alert-rule-recovers-after").value'), '7');
  await page.click('#rule-save');
  await page.wait(`location.pathname === "/alert-rules/${rule.id}"`, 'back on the rule page');
  const saved = await ruleNamed('Payments error rate');
  assert.equal(saved.recoverMinutes, 7);
  assert.equal(saved.version, rule.version + 1);
  assert.deepEqual([saved.agg, saved.windowMinutes, saved.forMinutes], [rule.agg, rule.windowMinutes, rule.forMinutes]);
});

test('S14 conflict: a rule changed meanwhile keeps the typed values of both sides', { timeout: 90000 }, async () => {
  await engineer();
  const { id } = await ruleNamed('Payments error rate');
  const before = (await call('GET', `/alert-rules/${id}`)).body;
  await open(`/alert-rules/${id}/edit`);
  await page.wait('document.querySelector("#alert-rule-name")?.value === "Payments error rate"', 'the loaded rule');
  const condition = { type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field: 'error_rate', operator: 'gt', values: ['7'] }] };
  const theirs = await call('PUT', `/alert-rules/${id}`, {
    name: before.name, description: 'Theirs', teamKey: before.team.key, level: before.level, scope: before.scope, condition, agg: before.agg, windowMinutes: before.windowMinutes, forMinutes: 9,
    recoverMinutes: before.recoverMinutes, noData: before.noData, action: before.action, incidentSeverity: before.incidentSeverity, runbookMd: before.runbookMd, version: before.version,
  });
  assert.equal(theirs.status, 200, JSON.stringify(theirs.body));
  await page.text('#alert-rule-name', 'Payments error rate, mine');
  await page.click('#rule-save');
  await see('Someone else saved this rule first.');
  await page.wait('document.activeElement?.id === "rule-conflict" && document.activeElement.getBoundingClientRect().top < innerHeight && document.activeElement.getBoundingClientRect().bottom > 0', 'the focus on the conflict, in view');
  await page.evaluate(`(() => { const b = Array.from(document.querySelectorAll('button')).find(b => /^apply/i.test(b.textContent.trim()) && !b.disabled); b.setAttribute('data-apply', '1'); })()`);
  await page.click('[data-apply]');
  await page.wait(`location.pathname === "/alert-rules/${id}"`, 'back on the rule page');
  const saved = (await call('GET', `/alert-rules/${id}`)).body;
  assert.deepEqual([saved.name, saved.description, saved.forMinutes, saved.condition.children[0].values], ['Payments error rate, mine', 'Theirs', 9, ['7']]);
  assert.deepEqual(saved.scope, before.scope);
});

test('pulse-f2-1: the team of a rule, a copy and a service is one the person may write for', { timeout: 120000 }, async () => {
  const theirs = async (role) => {
    await open('/sign-in');
    const mail = { engineer: 'aisha.rahman', lead: 'marcus.lindqvist', admin: 'ingrid.solberg' }[role];
    assert.equal((await call('POST', '/session', { email: `${mail}@brygga.example`, password: `pulse-${role}-1` })).status, 200);
  };
  const teams = async (id) => {
    await page.click('#' + id);
    await page.wait('document.querySelectorAll("[role=option]").length > 0', `the options of ${id}`);
    const found = await options();
    await page.key('Escape');
    return found;
  };
  page.errors.length = 0; // the refused save of the case above
  await engineer();
  const foreign = await ruleNamed('Tier 1 error rate');
  assert.equal(foreign.team.key, 'platform');
  for (const role of ['engineer', 'lead']) {
    await theirs(role);
    await open('/services/new');
    await page.wait('document.querySelector("#service-team")?.textContent.trim() === "Payments"', 'the own team');
    assert.deepEqual(await teams('service-team'), ['Payments']);
    await open(`/alert-rules/${foreign.id}`);
    await page.click('#duplicate-rule');
    await page.wait('document.querySelector("#alert-rule-name")?.value === "Copy of Tier 1 error rate"', 'the copied name');
    assert.equal(await page.evaluate('document.querySelector("#alert-rule-team").textContent.trim()'), 'Payments');
    assert.deepEqual(await teams('alert-rule-team'), ['Payments']);
    await page.click('#rule-save');
    await page.wait(`/^\\/alert-rules\\/\\d+$/.test(location.pathname)`, 'the copy, saved at once');
    assert.equal((await call('GET', `/alert-rules/${await page.evaluate('location.pathname.split("/").pop()')}`)).body.team.key, 'payments');
  }
  // an admin may write for every team, so a copy keeps the team
  await theirs('admin');
  await open(`/alert-rules/new?from=${foreign.id}`);
  await page.wait('document.querySelector("#alert-rule-team")?.textContent.trim() === "Platform"', 'the team of the original');
  assert.equal((await teams('alert-rule-team')).length, 6);
  assert.deepEqual(noise(), []);
});

test('pulse-f2-5: the owning team deletes a rule after a question; one a silence names is refused in the dialog', { timeout: 90000 }, async () => {
  await engineer();
  const mine = await ruleNamed('Copy of Tier 1 error rate');
  const silence = (await call('POST', '/silences', { name: 'f2-5', scope: mine.scope, startsAt: Date.parse('2026-12-13T12:00:00Z'), endsAt: Date.parse('2026-12-13T14:00:00Z'), reason: '', onStatusPage: false, ruleId: mine.id })).body;
  const confirm = async () => {
    await page.click('#rule-delete-open');
    await see('Delete Copy of Tier 1 error rate?');
    await page.click('[role=alertdialog] button', 'Delete');
  };
  await open(`/alert-rules/${mine.id}`);
  await confirm();
  await see('A silence that has not ended names this rule.');
  assert.equal((await call('GET', `/alert-rules/${mine.id}`)).status, 200);
  assert.ok(silence.id);
  assert.equal((await call('POST', `/silences/${silence.id}/end`, {})).status, 200);
  await open(`/alert-rules/${mine.id}`);
  await confirm();
  await page.wait('location.pathname === "/alert-rules"', 'the list');
  await see('Deleted Copy of Tier 1 error rate.');
  assert.equal((await call('GET', `/alert-rules/${mine.id}`)).status, 404);
  // another team's rule: the button is there, off, beside whose it is
  await open(`/alert-rules/${(await ruleNamed('Tier 1 error rate')).id}`);
  await see('Owned by team Platform');
  assert.equal(await page.evaluate('document.querySelector("#rule-delete-open").disabled'), true);
});

test('pulse-f3-2: while a second condition is empty the preview waits, and asks again when it is filled in', { timeout: 90000 }, async () => {
  await engineer();
  await fillRule('f3-2', 'Payments', '5');
  await page.wait('/would (not )?have fired/.test(document.querySelector("#rule-preview").innerText)', 'the preview');
  const errors = page.errors.length;
  const asked = await previews();
  await page.click('#alert-rule-condition-n0-add-rule');
  await page.wait('document.querySelector("#rule-preview").innerText.includes("Fill in the services and the condition")', 'the preview to wait');
  await sleep(1200);
  assert.equal(await previews(), asked, 'nothing is asked about an unfinished rule');
  assert.equal(page.errors.length, errors, 'and nothing is refused');
  assert.ok(!(await page.evaluate('/old count|Refresh failed|rejected/i.test(document.querySelector("main").innerText)')));
  await typeInto('#alert-rule-condition-n2-v0', '1');
  await page.wait('/would (not )?have fired/.test(document.querySelector("#rule-preview").innerText)', 'the preview of both conditions');
});
