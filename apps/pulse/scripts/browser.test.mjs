// Pulse browser file, slice S4: C1 sign in, C2 deep link and sign out, C3 route sweep, C4 list,
// C8 roles, the CSV half of C15, and the palette. One server and one browser for the file
// (COMMON 4.2). The helpers at the top follow the interface of apps/testkit (COMMON 4.1) and move
// there when the orchestrator writes it.
import test, { after, before, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';

const people = {
  aisha: ['aisha.rahman@brygga.example', 'pulse-engineer-1', 'Aisha Rahman'],
  ingrid: ['ingrid.solberg@brygga.example', 'pulse-admin-1', 'Ingrid Solberg'],
  thomas: ['thomas.berg@brygga.example', 'pulse-viewer-1', 'Thomas Berg'],
};

let app;
let page;

before(async () => {
  app = await startPulse();
  page = await browser({ waitMs: 20000 });
});

// each case judges only the errors of its own steps
beforeEach(() => { page.errors.length = 0; });

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

// ---- helpers ----

// page.navigate waits for the exact href, but the app rewrites addresses (/services gets its list
// query, a service its tab, a signed-out address goes to /sign-in), so load the address and wait
// for the new document instead: the old one carries a mark the new one does not (as Console does).
async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.send('Page.bringToFront');
  await page.wait('!window.__old && document.readyState === "complete"', `the page at ${path} to load`);
}

const goToList = async (suffix = '') => { await open('/services' + suffix); await page.wait('location.pathname === "/services"', 'the list'); };

// The page text; empty while a new document has no body yet (after history.back(), say), so a wait polls
// on instead of failing.
const text = () => page.evaluate('(document.body ? document.body.innerText : "")');
const see = (words) => page.wait(`(document.body ? document.body.innerText : "").includes(${JSON.stringify(words)})`, `text "${words}"`);
const gone = (words) => page.wait(`!(document.body ? document.body.innerText : "").includes(${JSON.stringify(words)})`, `no text "${words}"`);
const heading = () => page.evaluate('document.querySelector("h1")?.innerText ?? ""');
const waitHeading = (words) => page.wait(`(document.querySelector("h1")?.innerText ?? "") === ${JSON.stringify(words)}`, `heading "${words}"`);
const where = () => page.evaluate('location.pathname + location.search');
const mark = (finder) => page.wait(`(() => { document.querySelectorAll("[data-t]").forEach(e => e.removeAttribute("data-t")); const e = ${finder}; if (e) e.setAttribute("data-t", "1"); return !!e; })()`, 'the element');

// The element with this ARIA role and accessible name (a name given as a string matches exactly).
function byRole(role, name) {
  const selectors = {
    button: 'button,[role=button]', link: 'a[href]', textbox: 'input:not([type=password]):not([type=checkbox]),textarea',
    heading: 'h1,h2,h3', tab: '[role=tab]', columnheader: 'th,[role=columnheader]', option: '[role=option]',
  };
  return `Array.from(document.querySelectorAll(${JSON.stringify(selectors[role])})).find(e => {
    const labelled = e.getAttribute('aria-label') || (e.labels && e.labels[0] && e.labels[0].textContent) || e.placeholder || e.textContent;
    return (labelled || '').trim() === ${JSON.stringify(name)};
  })`;
}

async function clickRole(role, name) {
  await mark(byRole(role, name));
  await page.click('[data-t="1"]');
}

async function fillLabel(label, value) {
  await mark(`Array.from(document.querySelectorAll('input')).find(e => ((e.labels && e.labels[0] && e.labels[0].textContent) || e.getAttribute('aria-label') || '').trim().startsWith(${JSON.stringify(label)}))`);
  await page.text('[data-t="1"]', value);
}

async function fillIn(who, password = people[who][1]) {
  await fillLabel('Email', people[who][0]);
  await fillLabel('Password', password);
  await page.click('#sign-in');
}

async function signInAs(who, path = '/services') {
  await open(path);
  await page.wait('(document.body ? document.body.innerText : "").includes("Demo users") || (document.body ? document.body.innerText : "").includes("Sign out")');
  if ((await text()).includes('Demo users')) {
    await fillIn(who);
  } else if (!(await text()).includes(people[who][2])) {
    await clickRole('button', 'Sign out');
    await see('Sign in');
    await open(path);
    await fillIn(who);
  }
  await page.wait('(document.body ? document.body.innerText : "").includes("Sign out")', 'the signed-in shell');
  await see(people[who][2]);
}

async function signOut() {
  await page.click('#sign-out');
  await page.wait('(document.body ? document.body.innerText : "").includes("Demo users")', 'the sign-in page');
}

// A form control by the start of its label (an input, a text area, or a select's combobox button).
const control = (label) => `Array.from(document.querySelectorAll('input,textarea,button[role=combobox]')).find(e => ((e.labels && e.labels[0] && e.labels[0].textContent) || e.getAttribute('aria-label') || '').trim().startsWith(${JSON.stringify(label)}))`;

async function fillField(label, value) {
  await mark(control(label));
  await page.text('[data-t="1"]', value);
}

// Opens the select labelled `label` and picks the option whose text is (or starts with) `option`.
async function choose(label, option) {
  await mark(control(label));
  await page.click('[data-t="1"]');
  await mark(`(() => { const all = Array.from(document.querySelectorAll('[role=option]')); return all.find(o => o.textContent.trim() === ${JSON.stringify(option)}) || all.find(o => o.textContent.trim().startsWith(${JSON.stringify(option)})); })()`);
  await page.click('[data-t="1"]');
}

// Another person's session outside the browser, for a change made "behind the back" of the page.
async function apiAs(email, password) {
  const signIn = await fetch(app.url + '/api/session', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': `api-${email}-${Date.now()}` }, body: JSON.stringify({ email, password }) });
  assert.equal(signIn.status, 200, 'the side session signs in');
  const cookie = signIn.headers.getSetCookie().map(c => c.split(';')[0]).join('; ');
  return async (method, path, body) => {
    const r = await fetch(app.url + path, { method, headers: { Cookie: cookie, 'Content-Type': 'application/json', 'Idempotency-Key': `api-${method}-${path}-${Date.now()}` }, body: body && JSON.stringify(body) });
    return { status: r.status, body: await r.json() };
  };
}

// The body of PUT /api/services/:key from a GET of the same service.
const serviceBody = (s) => ({
  key: s.key, name: s.name, kind: s.kind, tier: s.tier, teamKey: s.team.key, description: s.description, runbookUrl: s.runbookUrl,
  repo: s.repo, language: s.language, tags: s.tags, dependsOn: s.dependsOn.map(d => ({ key: d.key, mode: d.mode, critical: d.critical })), version: s.version,
});

const getJson = (path) => page.evaluate(`fetch(${JSON.stringify(path)}).then(async r => ({ status: r.status, body: await r.json() }))`);

// Errors since the case began, without the failed requests the case made on purpose.
function problems(allow = /^$/) {
  // the signed-out session check (401) and the missing favicon are expected on every load
  return page.errors.map(e => JSON.stringify(e)).filter(e => !allow.test(e) && !/favicon|api\/session/.test(e));
}

// ---- cases ----

test('C1 sign in: a wrong password stays on the form, the right one lands on Services', { timeout: 60000 }, async () => {
  await open('/sign-in');
  await see('Demo users');
  await fillIn('aisha', 'not-the-password');
  await see('The email or password is not right.');
  assert.equal(await where(), '/sign-in');
  assert.equal(await page.evaluate('Array.from(document.querySelectorAll("input")).find(e => e.type === "email" || e.id === "sign-in-email").value'), people.aisha[0]);
  await fillLabel('Password', people.aisha[1]);
  await page.click('#sign-in');
  await waitHeading('Services');
  await see('Aisha Rahman');
  assert.equal(await where(), '/services?' + (await where()).split('?')[1]);
  assert.deepEqual(problems(/401/), []);
});

test('C2 deep link and sign out: the address survives sign-in, Back after sign-out shows no data', { timeout: 60000 }, async () => {
  await signOut();
  await open('/services/payments');
  await see('Demo users');
  await fillIn('aisha');
  await waitHeading('Payments');
  assert.ok((await where()).startsWith('/services/payments'));
  await signOut();
  await page.evaluate('history.back()');
  await see('Demo users');
  assert.ok(!(await text()).includes('Dependencies'));
  assert.deepEqual(problems(/401/), []);
});

test('C3 route sweep: every route as the administrator shows its heading and its data', { timeout: 60000 }, async () => {
  await signInAs('ingrid');
  const orders = (await getJson('/api/services/orders-db')).body.name;
  const routes = [
    ['/services', 'Services'],
    ['/services/orders-db', orders],
    ['/services/orders-db?tab=deploys', orders],
    ['/services/orders-db?tab=history', orders],
    ['/settings', 'Settings'],
    ['/audit', 'Not found'],
    ['/no/such/page', 'Not found'],
  ];
  for (const [path, title] of routes) {
    await open(path);
    await waitHeading(title);
    if (path.startsWith('/services')) await page.wait('document.querySelectorAll("tbody tr, dl, [role=tabpanel]").length > 0', `data on ${path}`);
    const body = await text();
    assert.ok(!body.includes('Try again'), `${path} shows a failure`);
    assert.ok(!body.includes('went wrong'), `${path} shows a failure`);
  }
  assert.deepEqual(problems(), []);
});

test('C4 list: search, sort and filter are in the address and the request, reload keeps them', { timeout: 60000 }, async () => {
  await signInAs('ingrid');
  const total = (await getJson('/api/services?pageSize=200')).body.total;
  await goToList();
  await page.wait(`document.querySelectorAll("tbody tr").length === ${Math.min(total, 25)}`, 'the rows');
  // search
  await page.text('input[placeholder="Search name, key or description"]', 'pay');
  await page.wait('location.search.includes("pay")', 'the search in the address');
  const searched = (await getJson('/api/services?q=pay')).body.total;
  await page.wait(`document.querySelectorAll("tbody tr").length === ${searched}`, 'the searched rows');
  // sort by error rate
  await clickRole('columnheader', 'Error rate');
  await page.wait('location.search.includes("errorRate")', 'the sort in the address');
  // the filter "Team is Payments" through the filter bar
  await goToList();
  await clickRole('button', 'Add filter');
  // the editor's controls are <bar>-draft-n<node>-field, -op and -v0 (Klar.RuleBuilder.Editor);
  // the bar focuses the field control when it opens
  await mark('document.querySelector(\'[role=dialog] button[id*="-draft-n"][id$="-field"]\')');
  await page.click('[data-t="1"]');
  await clickRole('option', 'Team');
  await mark('document.querySelector(\'[role=dialog] button[id*="-draft-n"][id$="-v0"]\')');
  if (!(await page.evaluate('Array.from(document.querySelectorAll("[role=option]")).some(o => o.textContent.trim() === "Payments")'))) {
    await page.click('[data-t="1"]');
  }
  await clickRole('option', 'Payments');
  if (await page.evaluate('!!(' + byRole('button', 'Add') + ')')) { await mark(byRole('button', 'Add')); await page.click('[data-t="1"]'); }
  await page.wait('location.search.includes("rule=")', 'the rule in the address');
  const query = await page.evaluate('location.search');
  assert.ok(!/[?&](team|status|tier|kind)=/.test(query), 'no named filter parameter in the address');
  const requests = await page.evaluate('performance.getEntriesByType("resource").map(r => r.name).filter(n => n.includes("/api/services?"))');
  const last = requests[requests.length - 1];
  assert.ok(last.includes('rule='), 'the request carries rule=');
  assert.ok(!/[?&](team|status|tier|kind)=/.test(last), 'the request has no named filter parameter');
  const payments = (await getJson(last.replace(app.url, ''))).body.total;
  await page.wait(`document.querySelectorAll("tbody tr").length === ${payments}`, 'the filtered rows equal the API total');
  assert.ok(payments > 0 && payments < total);
  // reload keeps it
  await goToList(query);
  await page.wait(`document.querySelectorAll("tbody tr").length === ${payments}`, 'the filter after a reload');
  assert.deepEqual(problems(), []);
});

test('C8 roles: the viewer has no New service button and no audit; the API refuses a write', { timeout: 60000 }, async () => {
  await signInAs('ingrid');
  await open('/services');
  await waitHeading('Services');
  assert.ok((await text()).includes('New service'), 'the administrator sees New service');
  await signOut();
  await signInAs('thomas');
  await waitHeading('Services');
  const body = await text();
  assert.ok(!body.includes('New service'), 'the viewer sees no New service');
  assert.ok(!body.includes('Download CSV'), 'the viewer has no CSV export');
  await open('/audit');
  await waitHeading('No access');
  await see('audit.read');
  const write = await page.evaluate(`fetch('/api/services', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'c8-viewer' }, body: '{}' }).then(r => r.status)`);
  assert.equal(write, 403);
  assert.deepEqual(problems(/40[13]/), []);
});

test('C15 export: the CSV link answers text/csv with total + 1 lines', { timeout: 60000 }, async () => {
  await signInAs('ingrid');
  await open('/services');
  await waitHeading('Services');
  await page.wait('document.querySelectorAll("tbody tr").length > 0');
  const href = await page.evaluate('Array.from(document.querySelectorAll("a[download]")).map(a => a.getAttribute("href"))[0]');
  assert.ok(href && href.startsWith('/api/services/export.csv'), href);
  const csv = await page.evaluate(`fetch(${JSON.stringify(href)}).then(async r => ({ type: r.headers.get('content-type'), body: await r.text() }))`);
  assert.ok(csv.type.startsWith('text/csv'), csv.type);
  const total = (await getJson('/api/services?pageSize=200')).body.total;
  assert.equal(csv.body.split('\n').filter(line => line.length > 0).length, total + 1);
  assert.deepEqual(problems(), []);
});

test('Palette: Ctrl+K, a typed name and Enter open the service', { timeout: 60000 }, async () => {
  await signInAs('aisha');
  await open('/services');
  await waitHeading('Services');
  await page.key('k', 2);
  await page.wait('!!document.querySelector("[role=dialog] input, [role=combobox]")', 'the palette');
  await page.send('Input.insertText', { text: 'payments' });
  await page.wait('document.querySelectorAll("[role=option]").length > 0 && Array.from(document.querySelectorAll("[role=option]")).some(o => o.textContent.includes("payments"))', 'the hit');
  await mark('Array.from(document.querySelectorAll("[role=option]")).find(o => /^Payments\\s*payments$/.test(o.textContent.trim()))');
  await page.click('[data-t="1"]');
  await waitHeading('Payments');
  assert.ok((await where()).startsWith('/services/payments'));
  assert.deepEqual(problems(), []);
});

test('C5 create: empty form shows its problems, a taken key lands on its field, success opens the service', { timeout: 60000 }, async () => {
  await signInAs('ingrid');
  await open('/services/new');
  await waitHeading('New service');
  await page.click('#service-save');
  await page.wait('document.querySelectorAll("[aria-invalid=true]").length > 0', 'the field problems');
  assert.equal(await where(), '/services/new');
  await fillField('Key', 'payments');
  await fillField('Name', 'C5 Ledger');
  await choose('Kind', 'Queue');
  await choose('Tier', 'Tier 2');
  await choose('Team', 'Payments');
  await page.click('#service-save');
  await see('That key is already used.');
  assert.equal(await where(), '/services/new');
  await fillField('Key', 'c5-ledger');
  await page.click('#service-save');
  await waitHeading('C5 Ledger');
  assert.ok((await where()).startsWith('/services/c5-ledger'));
  await see('Saved C5 Ledger.');
  const saved = await getJson('/api/services/c5-ledger');
  assert.equal(saved.status, 200);
  assert.equal(saved.body.team.key, 'payments');
  assert.deepEqual(problems(/422/), []);
});

test('C6 conflict: a change made meanwhile by Marcus shows both versions; the merged value is saved', { timeout: 60000 }, async () => {
  const marcus = await apiAs('marcus.lindqvist@brygga.example', 'pulse-lead-1');
  const list = await marcus('GET', '/api/services?pageSize=200');
  const target = list.body.items.find(r => r.team.key === 'payments' && r.key !== 'payments' && r.key !== 'c5-ledger');
  assert.ok(target, 'a Payments service to edit');
  await signInAs('ingrid');
  await open(`/services/${target.key}/edit`);
  await page.wait('!!document.querySelector("#service-save")', 'the edit form');
  await page.wait(`${control('Name')}?.value === ${JSON.stringify(target.name)}`, 'the loaded record');
  const theirs = (await marcus('GET', `/api/services/${target.key}`)).body;
  const changed = await marcus('PUT', `/api/services/${target.key}`, { ...serviceBody(theirs), description: 'Theirs C6' });
  assert.equal(changed.status, 200, JSON.stringify(changed.body));
  await fillField('Description', 'Mine C6');
  await fillField('Language', 'Yours C6');
  await page.click('#service-save');
  await page.wait('!!document.querySelector("#service-conflict")', 'the conflict view');
  await see('Theirs C6');
  await see('Mine C6');
  await mark(`(() => {
    const radios = Array.from(document.querySelectorAll('#service-conflict input[type=radio]'));
    const text = r => (r.labels && r.labels[0] && r.labels[0].textContent) || (r.closest('label') && r.closest('label').textContent) || '';
    const mine = radios.filter(r => (r.name || '').includes('description'));
    const pick = radios.find(r => text(r).includes('Theirs C6')) || mine.find(r => /their/i.test(text(r))) || mine[mine.length - 1];
    // a styled radio hides its input, so click the label that carries it
    return pick && ((pick.labels && pick.labels[0]) || pick.closest('label') || pick);
  })()`);
  await page.click('[data-t="1"]');
  await mark(`Array.from(document.querySelectorAll('#service-conflict button')).filter(b => !b.disabled).find(b => /^apply/i.test(b.textContent.trim()))`);
  await page.click('[data-t="1"]');
  await page.wait(`location.pathname === ${JSON.stringify('/services/' + target.key)}`, 'the saved service');
  const saved = (await getJson(`/api/services/${target.key}`)).body;
  assert.equal(saved.description, 'Theirs C6');
  assert.equal(saved.language, 'Yours C6');
  assert.deepEqual(problems(/409/), []);
});

test('C7 one write: two fast presses on Save create one service', { timeout: 60000 }, async () => {
  await signInAs('ingrid');
  await open('/services/new');
  await waitHeading('New service');
  await fillField('Key', 'c7-once');
  await fillField('Name', 'C7 Once');
  await choose('Kind', 'Service');
  await choose('Tier', 'Tier 3');
  await choose('Team', 'Payments');
  await page.evaluate('(() => { const b = document.querySelector("#service-save"); b.click(); b.click(); })()');
  await waitHeading('C7 Once');
  const found = (await getJson('/api/services?q=c7-once')).body.total;
  assert.equal(found, 1);
  assert.deepEqual(problems(), []);
});

test('C8b ownership: an engineer of another team sees Edit disabled with the owning team; the API answers notYourTeam', { timeout: 60000 }, async () => {
  await signInAs('aisha');
  const mine = (await getJson('/api/session')).body.user.teams.map(t => t.key);
  const other = (await getJson('/api/services?pageSize=200')).body.items.find(r => !mine.includes(r.team.key));
  assert.ok(other, 'a service of another team');
  await open('/services/' + other.key);
  await waitHeading(other.name);
  await see('Owned by team ' + other.team.name);
  assert.ok(await page.evaluate('document.querySelector("#edit-service").disabled || document.querySelector("#edit-service").getAttribute("aria-disabled") === "true"'), 'Edit is disabled');
  const detail = (await getJson('/api/services/' + other.key)).body;
  const answer = await page.evaluate(`fetch('/api/services/${other.key}', { method: 'PUT', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'c8b' }, body: ${JSON.stringify(JSON.stringify(serviceBody(detail)))} }).then(async r => ({ status: r.status, body: await r.json() }))`);
  assert.equal(answer.status, 403);
  assert.equal(answer.body.code, 'notYourTeam');
  assert.deepEqual(problems(/403/), []);
});

test('C5b leave guard: leaving a dirty service form asks; Stay keeps the work, Leave goes', { timeout: 60000 }, async () => {
  await signInAs('ingrid');
  await open('/services/new');
  await waitHeading('New service');
  await fillField('Name', 'Unsaved C5b');
  const servicesLink = `Array.from(document.querySelectorAll('a[href="/services"]')).find(a => a.offsetParent !== null)`;
  await mark(servicesLink);
  await page.click('[data-t="1"]');
  await page.wait('!!document.querySelector("[role=dialog], [role=alertdialog]")', 'the leave question');
  assert.equal(await where(), '/services/new');
  await mark(`Array.from(document.querySelectorAll("[role=dialog] button, [role=alertdialog] button")).find(b => /^stay/i.test(b.textContent.trim()))`);
  await page.click('[data-t="1"]');
  await page.wait('!document.querySelector("[role=dialog], [role=alertdialog]")', 'the question to close');
  assert.equal(await where(), '/services/new');
  assert.equal(await page.evaluate(`${control('Name')}.value`), 'Unsaved C5b');
  await mark(servicesLink);
  await page.click('[data-t="1"]');
  await page.wait('!!document.querySelector("[role=dialog], [role=alertdialog]")', 'the leave question again');
  await mark(`Array.from(document.querySelectorAll("[role=dialog] button, [role=alertdialog] button")).find(b => /^leave/i.test(b.textContent.trim()))`);
  await page.click('[data-t="1"]');
  await waitHeading('Services');
  assert.ok((await where()).startsWith('/services'));
  assert.deepEqual(problems(), []);
});
