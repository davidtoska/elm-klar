import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, problems, checkPage } from './server.mjs';

// S22: the automation engine and its run log.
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
  await page.wait(`document.querySelector("h1")?.textContent.includes("Automations")`, 'the heading');
  await page.wait(`document.querySelectorAll("${content} tbody tr").length > 1`, 'run rows');
  await page.wait('!/Loading|Laster|Try again/.test(document.body.innerText)', 'no loading or error text');
  const rowOf = `Array.from(document.querySelectorAll("${content} tbody tr")).find(r => r.innerText.includes("J11 raise priority") && r.innerText.includes("J11 printer on fire"))`;
  await page.wait(`!!(${rowOf})`, "our run in the log");
  assert.deepEqual(await checkPage(page), [], 'the run log passes the page checks');

  await page.evaluate(`(${rowOf}).click()`);
  await page.wait('!!document.querySelector("[role=dialog]") && document.querySelector("[role=dialog]").innerText.includes("urgent")', 'the drawer with the change');
  const drawer = await page.evaluate('document.querySelector("[role=dialog]").innerText');
  for (const word of ['priority', 'low', 'urgent']) assert.ok(drawer.includes(word), `${word} in the drawer: ${drawer}`);
  await page.evaluate('Array.from(document.querySelectorAll("[role=dialog] button")).find(b => b.innerText.trim() === "Close").click()');
  await page.wait('!document.querySelector("[role=dialog]")', 'the drawer closed');

  // The switch writes at once; the server has the rule off.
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
