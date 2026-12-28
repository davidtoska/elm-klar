import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, problems, checkPage } from './server.mjs';

// S22: the automation engine and its run log. S29: the list of rules and the wizard.
let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const LEAD = { email: 'lead@helpdesk.test', password: 'helpdesk-lead-1' };
const content = '#helpdesk-shell-content';

async function open(route) {
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait('location.origin === ' + JSON.stringify(new URL(server.url).origin) + ' && document.readyState === "complete"', 'the page to load');
}

async function asLead(route = '/') {
  await open(route);
  await page.wait('document.querySelector("#sign-in-submit") || document.querySelector("h1")', 'the sign-in page or a page');
  if (await page.evaluate('!!document.querySelector("#sign-in-submit")')) {
    await fill(page, 'Email', LEAD.email);
    await fill(page, 'Password', LEAD.password);
    await page.click('#sign-in-submit');
  }
  await page.wait('!document.querySelector("#sign-in-submit") && document.querySelector("h1") && document.body.innerText.includes("Leon Berg")', 'the lead signed in');
}

test('J11 Automation: a rule made through the API raises a new ticket; the run log has the row and the drawer shows field, from and to; the switch turns the rule off', { timeout: 150000 }, async () => {
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const made = await api(server.url, cookie, 'POST', '/api/automations', {
    name: 'J11 raise priority', kind: 'trigger', event: 'ticket.created', combinator: 'all', active: true,
    conditions: [{ field: 'subject', op: 'contains', values: ['J11'] }],
    actions: [{ kind: 'setPriority', value: 'urgent' }],
  });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const customer = (await api(server.url, cookie, 'GET', '/api/customers?pageSize=1')).body.items[0];
  const ticket = await api(server.url, cookie, 'POST', '/api/tickets', {
    subject: 'J11 printer on fire', body: 'Please look at this as soon as you can.', customerId: customer.id, queueId: 2,
    priority: 'low', channel: 'email', tags: [],
  });
  assert.equal(ticket.status, 201, JSON.stringify(ticket.body));
  const id = ticket.body.ticket?.id ?? ticket.body.id;
  const read = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body;
  assert.equal((read.ticket ?? read).priority, 'urgent', 'the rule raised the priority');
  const runs = (await api(server.url, cookie, 'GET', `/api/automation-runs?ticket=${id}`)).body;
  const mine = runs.items.filter(r => r.automation === "J11 raise priority");
  assert.equal(mine.length, 1, "one run of our rule");
  assert.deepEqual(mine[0].changes, [{ field: 'priority', from: 'low', to: 'urgent' }]);

  await asLead('/automations/runs');
  await page.wait(`document.querySelector("h1")?.textContent.includes("Automation run log")`, 'the heading');
  await page.wait(`document.querySelectorAll("${content} tbody tr").length > 1`, 'run rows');
  await page.wait('!/Loading|Laster|Try again/.test(document.body.innerText)', 'no loading or error text');
  const rowOf = `Array.from(document.querySelectorAll("${content} tbody tr")).find(r => r.innerText.includes("J11 raise priority") && r.innerText.includes("J11 printer on fire"))`;
  await page.wait(`!!(${rowOf})`, "our run in the log");
  assert.deepEqual(await checkPage(page), [], 'the run log passes the page checks');

  await page.evaluate(`(${rowOf}).click()`);
  await page.wait('!!document.querySelector("[role=dialog]") && document.querySelector("[role=dialog]").innerText.includes("Urgent")', 'the drawer with the change');
  const drawer = await page.evaluate('document.querySelector("[role=dialog]").innerText');
  for (const word of ['Priority', 'Low', 'Urgent']) assert.ok(drawer.includes(word), `${word} in the drawer: ${drawer}`);
  await page.evaluate('Array.from(document.querySelectorAll("[role=dialog] button")).find(b => b.innerText.trim() === "Close").click()');
  await page.wait('!document.querySelector("[role=dialog]")', 'the drawer closed');

  // The list of rules (screen 19) has the switch; it writes at once and the server has the rule off.
  await page.evaluate('location.hash = ""');
  await open('/automations');
  await page.wait('!!document.querySelector("#automation-rules") && document.querySelector("h1")?.textContent.includes("Automations")', 'the rule list');
  const switchId = `#rule-active-${made.body.id}`;
  await page.wait(`!!document.querySelector(${JSON.stringify(switchId)})`, 'the rule switch');
  await page.evaluate(`document.querySelector(${JSON.stringify(switchId)}).click()`);
  let active = true;
  for (let i = 0; i < 50 && active; i++) {
    active = (await api(server.url, cookie, 'GET', `/api/automations/${made.body.id}`)).body.active;
    if (active) await new Promise(r => setTimeout(r, 200));
  }
  assert.equal(active, false, 'the rule is switched off on the server');
  assert.deepEqual(problems(page, /status of 401/), []);
});

// ---- S29: the wizard (J12), the order of the rules ----

async function pickOption(selector, text) {
  await page.evaluate(`document.querySelector(${JSON.stringify(selector)}).click()`);
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(e => e.textContent.trim().startsWith(${JSON.stringify(text)}))`, `the option ${text}`);
  await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).find(e => e.textContent.trim().startsWith(${JSON.stringify(text)})).click()`);
}

const byLabel = (label) => `(() => { const l = Array.from(document.querySelectorAll('label')).find(x => x.textContent.trim().startsWith(${JSON.stringify(label)})); return l ? (l.control || document.getElementById(l.htmlFor)) : null; })()`;

async function pickLabelled(label, text) {
  await page.wait(`!!${byLabel(label)}`, `the field ${label}`);
  await page.evaluate(`${byLabel(label)}.click()`);
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(e => e.textContent.trim().startsWith(${JSON.stringify(text)}))`, `the option ${text} of ${label}`);
  await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).find(e => e.textContent.trim().startsWith(${JSON.stringify(text)})).click()`);
}

const clickButton = (text) => page.evaluate(`Array.from(document.querySelectorAll('button')).find(b => b.innerText.trim() === ${JSON.stringify(text)}).click()`);

async function stepTo(name) {
  await page.wait(`Array.from(document.querySelectorAll('#automation-form-body [aria-current=step], #automation-form-body li')).some(e => e.innerText.includes(${JSON.stringify(name)}))`, `the step ${name}`);
}

test('J12 Wizard: the rule built in four steps shows the count the API gives, the review runs it dry, a server 422 on an action lands on step 3, and the order persists', { timeout: 240000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const macro = await api(server.url, cookie, 'POST', '/api/macros', { name: 'J12 temp macro', bodies: { en: 'Hello {{customer.name}}' }, actions: [], active: true, internal: false });
  assert.equal(macro.status, 201, JSON.stringify(macro.body));
  await asLead('/automations/new');
  await page.wait('!!document.querySelector("#automation-form")', 'the wizard');
  assert.deepEqual(await checkPage(page), [], 'step 1 passes the page checks');
  // Step 1: When.
  await fill(page, 'Name', 'J12 wizard rule');
  await pickLabelled('Kind of rule', 'Trigger');
  await pickLabelled('Event', 'Ticket created');
  await page.click('#automation-next');
  // Step 2: Conditions: subject contains "the".
  await page.wait('!!document.querySelector("#automation-conditions-n0-add-rule")', 'the rule builder');
  await page.click('#automation-conditions-n0-add-rule');
  await page.wait('!!document.querySelector("#automation-conditions-n1-field")', 'the field picker');
  await page.evaluate('document.querySelector("#automation-conditions-n1-field").click()');
  await page.wait('Array.from(document.querySelectorAll("[role=option]")).some(o => o.textContent.trim().startsWith("Subject"))', 'the Subject field');
  await page.evaluate('Array.from(document.querySelectorAll("[role=option]")).find(o => o.textContent.trim().startsWith("Subject")).click()');
  await page.evaluate('document.querySelector("#automation-conditions-n1-op").click()');
  await page.wait('Array.from(document.querySelectorAll("[role=option]")).some(o => o.textContent.trim() === "contains")', 'the contains operator');
  await page.evaluate('Array.from(document.querySelectorAll("[role=option]")).find(o => o.textContent.trim() === "contains").click()');
  await page.wait('!!document.querySelector("#automation-conditions-n1-v0")', 'the value input');
  await page.evaluate('document.querySelector("#automation-conditions-n1-v0").focus()');
  await page.send('Input.insertText', { text: 'the' });
  const counted = (await api(server.url, cookie, 'POST', '/api/automations/match-count', { kind: 'trigger', event: 'ticket.created', combinator: 'all', conditions: [{ field: 'subject', op: 'contains', values: ['the'] }] })).body.count;
  assert.ok(counted > 0, 'the seed has subjects with "the"');
  await page.wait(`new RegExp("(^|\\\\s)" + ${counted} + "\\\\s+match").test(document.querySelector("#automation-form-body").innerText)`, `the wizard count ${counted}, the one match-count gives`);
  await page.click('#automation-next');
  // Step 3: Actions: send the temporary macro, which is deleted before saving.
  await page.wait('!!document.querySelector("#automation-actions-1-action")', 'the actions step');
  await pickLabelled('Action 1, Action', 'Send reply');
  await pickLabelled('Action 1, Value', 'J12 temp macro');
  await page.click('#automation-next');
  // Step 4: Review: the dry run says how many match and writes nothing.
  await page.wait('!!document.querySelector("#automation-review") && document.querySelector("#automation-dry-run").innerText.includes("Nothing has been changed")', 'the dry run');
  const review = await page.evaluate('document.querySelector("#automation-review").innerText');
  assert.ok(review.includes('J12 wizard rule'), 'the name in the review: ' + review);
  const dry = (await api(server.url, cookie, 'POST', '/api/automations/dry-run', { name: 'x', kind: 'trigger', event: 'ticket.created', combinator: 'all', conditions: [{ field: 'subject', op: 'contains', values: ['the'] }], actions: [{ kind: 'setPriority', value: 'high' }] })).body;
  assert.equal(dry.total, counted, 'dry-run total equals match-count');
  // The macro goes away; Save is refused with a 422 on the action and the wizard goes back to step 3.
  const del = await api(server.url, cookie, 'DELETE', '/api/macros/' + macro.body.id, {});
  assert.ok([200, 204].includes(del.status), 'macro deleted: ' + del.status);
  await page.click('#automation-save');
  await page.wait('!!document.querySelector("#automation-actions-1-action")', 'back on the actions step after the 422');
  assert.equal((await api(server.url, cookie, 'GET', '/api/automations')).body.items.filter(a => a.name === 'J12 wizard rule').length, 0, 'nothing was saved');
  // Fix the row (a note), review again and save.
  await pickLabelled('Action 1, Action', 'Add internal note');
  await fill(page, 'Action 1, Note', 'J12 note');
  await page.click('#automation-next');
  await page.wait('!!document.querySelector("#automation-review")', 'the review again');
  await page.click('#automation-save');
  await page.wait('location.pathname === "/automations" && !!document.querySelector("#automation-rules")', 'back on the list');
  const saved = (await api(server.url, cookie, 'GET', '/api/automations')).body.items.find(a => a.name === 'J12 wizard rule');
  assert.ok(saved, 'the rule is saved');
  assert.deepEqual(saved.conditions, [{ field: 'subject', op: 'contains', values: ['the'] }]);
  assert.deepEqual(saved.actions, [{ kind: 'addNote', value: 'J12 note' }]);
  assert.ok(saved.ruleJson.length > 2, 'the builder JSON is kept');
});

test('Order: moving a rule down saves at once and survives a reload', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const before = (await api(server.url, cookie, 'GET', '/api/automations')).body.items.filter(a => a.kind === 'trigger').map(a => a.id);
  await asLead('/automations');
  await page.wait('document.querySelectorAll("#automation-rules li").length > 2', 'the rule list');
  await page.evaluate('Array.from(document.querySelectorAll("#automation-rules button")).find(b => /Move .* down/.test(b.getAttribute("aria-label") || b.innerText)).click()');
  await page.wait('!!document.querySelector("#automation-order-undo")', 'the order saved line with Undo');
  const after = (await api(server.url, cookie, 'GET', '/api/automations')).body.items.filter(a => a.kind === 'trigger').map(a => a.id);
  assert.deepEqual(after.slice(0, 2), [before[1], before[0]], 'the first two swapped on the server');
  await open('/automations');
  await page.wait('document.querySelectorAll("#automation-rules li").length > 2', 'the list after reload');
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('a switch that fails says why, and names another person only for a conflict', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  await asLead('/automations');
  await page.wait('document.querySelectorAll("#automation-rules li [role=switch], #automation-rules li input[type=checkbox]").length > 1', 'the rule list');
  const press = () => page.evaluate('document.querySelector("#automation-rules li [role=switch], #automation-rules li input[type=checkbox]").click()');
  await page.send('Network.enable');
  await page.send('Network.setBlockedURLs', { urls: ['*/api/automations/*'] });
  await press();
  await page.wait('/could not be reached|Could not reach|connection/i.test(document.querySelector("main").innerText)', 'the reason');
  assert.ok(!(await page.evaluate('document.body.innerText')).includes('Someone else changed the rule'), 'nobody is blamed');
  await page.send('Network.setBlockedURLs', { urls: [] });
  const rule = (await api(server.url, cookie, 'GET', '/api/automations')).body.items.filter(a => a.kind === 'trigger')[0];
  assert.equal((await api(server.url, cookie, 'PUT', '/api/automations/' + rule.id, { active: rule.active, version: rule.version })).status, 200);
  await press();
  await page.wait('document.body.innerText.includes("Someone else changed the rule")', 'the conflict');
  assert.deepEqual(problems(page, /status of (401|409)|ERR_BLOCKED_BY_CLIENT/), []);
});
