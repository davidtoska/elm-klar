// Pulse browser file, slice Z2: every route as every role. A person who holds the route's permission gets the page
// with its data and no failure; one who does not gets "No access" naming the permission. The navigation shows exactly
// the pages the role may open, and every button and link has a name. The administrator's sweep is in
// browser-pass.test.mjs; here are the lead, the engineer, comms and the viewer, and the refusals of each.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';
import { steps } from './steps.mjs';

let app;
let page;
let s;

before(async () => {
  app = await startPulse();
  page = await browser({ waitMs: 20000 });
  s = steps(app, page);
});

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

// [address, the permission it needs, the entry in the navigation]
const routes = [
  ['/', 'service.read', 'Overview'],
  ['/services', 'service.read', 'Services'],
  ['/services/payments', 'service.read'],
  ['/services/payments?tab=alerts', 'service.read'],
  ['/services/payments?tab=slos', 'service.read'],
  ['/services/payments/edit', 'service.edit'],
  ['/dependencies', 'service.read', 'Dependencies'],
  ['/deploys', 'service.read', 'Deploys'],
  ['/dashboards', 'dashboard.read', 'Dashboards'],
  ['/dashboards/1', 'dashboard.read'],
  ['/dashboards/1/edit', 'dashboard.edit'],
  ['/explore', 'metrics.read', 'Metric explorer'],
  ['/slos', 'slo.read', 'SLOs'],
  ['/slos/1', 'slo.read'],
  ['/incidents', 'incident.read', 'Incidents'],
  ['/incidents/1010', 'incident.read'],
  ['/incidents/new', 'incident.declare'],
  ['/postmortems', 'incident.read', 'Postmortems'],
  ['/postmortems/1', 'incident.read'],
  ['/postmortems/2/edit', 'postmortem.edit'],
  ['/action-items', 'incident.read', 'Action items'],
  ['/oncall', 'oncall.read', 'On call'],
  ['/oncall/schedules/1', 'oncall.read'],
  ['/oncall/schedules/new', 'oncall.edit'],
  ['/oncall/policies/new', 'oncall.edit'],
  ['/status-page', 'status.edit', 'Status page'],
  ['/logs', 'logs.read', 'Logs'],
  ['/logs/live', 'logs.read'],
  ['/errors', 'error.read', 'Errors'],
  ['/errors/1', 'error.read'],
  ['/alerts', 'alert.read', 'Alert inbox'],
  ['/alert-rules', 'alert.read', 'Alert rules'],
  ['/alert-rules/1', 'alert.read'],
  ['/alert-rules/new', 'alert.edit'],
  ['/silences', 'alert.read', 'Silences'],
  ['/simulator', 'simulator.inject', 'Simulator'],
  ['/reports/reliability', 'report.read', 'Reliability'],
  ['/reports/alerts', 'alert.read', 'Alert noise'],
  ['/audit', 'audit.read', 'Audit log'],
  ['/admin/users', 'user.admin', 'Users'],
  ['/admin/users/new', 'user.admin'],
  ['/admin/roles', 'user.admin', 'Roles'],
  ['/admin/teams', 'team.admin', 'Teams'],
  ['/settings', null, 'Settings'],
  ['/print/incident/1000', 'incident.read'],
  ['/print/postmortem/1', 'incident.read'],
  ['/status', null],
];

async function arrive(path) {
  await s.open(path);
  await page.wait('(document.querySelector("h1")?.innerText ?? "") !== ""', `a heading on ${path}`);
  await page.wait('document.querySelectorAll("[aria-busy=true]").length === 0 && !/Loading/.test(document.body.innerText)', `${path} not busy`);
  await new Promise((done) => setTimeout(done, 150));
}

const sweep = async (role) => {
  await s.signIn(role);
  const session = (await s.call('GET', '/session')).body;
  assert.equal(session.user.role, role);
  const holds = (permission) => permission === null || session.permissions.includes(permission);
  await arrive('/');
  const entries = await page.evaluate('Array.from(document.querySelectorAll("nav a[href]")).map(a => a.innerText.trim()).filter(Boolean)');
  assert.deepEqual([...new Set(entries)].sort(), routes.filter(([, permission, entry]) => entry && holds(permission)).map(([, , entry]) => entry).sort(), `${role}: the navigation`);
  let refused = 0;
  for (const [path, permission] of routes) {
    page.errors.length = 0;
    await arrive(path);
    const body = await page.evaluate('document.body.innerText');
    if (holds(permission)) {
      assert.ok(!/No access|Not found|went wrong|Try again/.test(body), `${role} on ${path}: ${body.slice(0, 1200)}`);
    } else {
      refused++;
      assert.ok(body.includes('No access') && body.includes(permission), `${role} on ${path} is told that ${permission} is missing: ${body.slice(0, 1200)}`);
    }
    await checkPage(page, `${role} on ${path}`);
    s.clean();
  }
  return refused;
};

test('Z2 the lead: every page of the role opens, the administration is refused by name', { timeout: 200000 }, async () => {
  assert.equal(await sweep('lead'), 5);
});

test('Z2 the engineer: no status page, no rotation editor, no administration', { timeout: 200000 }, async () => {
  assert.equal(await sweep('engineer'), 8);
});

test('Z2 comms: reads the operation and edits the status page, changes nothing else', { timeout: 200000 }, async () => {
  assert.ok(await sweep('comms') > 8);
});

test('Z2 the viewer: no logs, no errors, no alerts and no editor', { timeout: 200000 }, async () => {
  assert.ok(await sweep('viewer') > 15);
});

// QA 1-6, 1-7, 2-11: what another team owns is closed before the work, with the owner's name.
test('QA the engineer meets closed controls on the records of another team, and the reason', { timeout: 200000 }, async () => {
  await s.signIn('engineer');
  const off = (id) => page.wait(`(() => { const b = document.getElementById(${JSON.stringify(id)}); return !!b && (b.disabled || b.getAttribute('aria-disabled') === 'true'); })()`, `${id} closed`);
  const rules = (await s.call('GET', '/alert-rules?pageSize=50')).body.items;
  const others = rules.find((r) => r.team.key === 'fulfilment');
  const own = rules.find((r) => r.team.key === 'payments');
  await arrive(`/alert-rules/${others.id}`);
  await s.see('Owned by team Fulfilment');
  await off('edit-rule');
  await arrive(`/alert-rules/${own.id}`);
  assert.ok(await page.evaluate('!document.getElementById("edit-rule").disabled'), 'the own rule is open');
  await arrive('/alert-rules');
  await page.wait(`!!document.getElementById('rule-switch-${others.id}-why')`, 'the reason of the switch');
  assert.equal(await page.evaluate(`document.getElementById('rule-switch-${others.id}').disabled`), true);
  await arrive('/slos/1');
  await s.see('Owned by team Platform');
  await off('slo-edit');
  await off('slo-delete-open');
  await arrive('/oncall/schedules/3');
  await s.see('Owned by team Fulfilment');
  await off('new-override');
  await arrive('/incidents/1011');
  await s.see('Owned by team Fulfilment');
  await off('rollback-deploy');
  for (const path of [`/alert-rules/${others.id}/edit`, '/services/search/edit', '/dashboards/5/edit']) {
    await arrive(path);
    await s.see('Only the engineers and leads of the team');
  }
  s.clean();
});
