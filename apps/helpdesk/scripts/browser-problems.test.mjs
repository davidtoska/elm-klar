import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, loseFirst, problems } from './server.mjs';

// S32: J16 Linked incidents and D1 step 6. The fixture problem lists its linked incidents on
// the Related tab; "Solve the N linked incidents" asks with the count, then every incident is
// solved with a public reply that names its own customer. A closed ticket's customer message
// makes a follow-up ticket (server side, checked through the demo route).
let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 30000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const LEAD = { email: 'lead@helpdesk.test', password: 'helpdesk-lead-1' };
const PROBE_401 = /status of 401/;

async function asLead(route) {
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait('location.origin === ' + JSON.stringify(new URL(server.url).origin) + ' && document.readyState === "complete"', 'the page to load');
  await page.wait('document.querySelector("#sign-in-submit") || document.querySelector("h1")', 'the sign-in page or a page');
  if (await page.evaluate('!!document.querySelector("#sign-in-submit")')) {
    await fill(page, 'Email', LEAD.email);
    await fill(page, 'Password', LEAD.password);
    await page.click('#sign-in-submit');
  }
}

test('J16 Linked incidents and D1 step 6: the problem lists its incidents, the dialog names the count, each customer is named in its own reply', { timeout: 180000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const found = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=10&type=problem&q=' + encodeURIComponent('Webhook deliveries delayed'))).body.items;
  const problem = found.find(t => t.subject === 'Webhook deliveries delayed');
  assert.ok(problem, 'the fixture problem exists');
  const before = (await api(server.url, cookie, 'GET', `/api/tickets/${problem.id}`)).body;
  const count = before.incidentCount;
  assert.ok(count >= 3, 'the problem has linked incidents: ' + count);
  await asLead(`/tickets/${problem.id}`);
  await page.wait('!!document.querySelector("[role=tab]")', 'the tabs');
  await page.click('[role=tab]', 'Related');
  await page.wait('!!document.querySelector("#incidents-card")', 'the linked incidents card');
  assert.ok(await page.evaluate(`document.querySelector("#incidents-card").innerText.includes("${count} active")`), 'the card counts the incidents');
  await page.click('#solve-incidents-button');
  await page.wait('!!document.querySelector("[role=alertdialog]")', 'the dialog');
  const dialog = await page.evaluate('document.querySelector("[role=alertdialog]").innerText');
  assert.ok(dialog.includes(`Solve the ${count} linked incidents?`) && dialog.includes(`${count} customers receive a public reply`), dialog);
  await page.click('[role=alertdialog] button', `Solve ${count} incidents`);
  await page.wait(`!document.querySelector("[role=alertdialog]") && document.querySelector("#incidents-card") && document.querySelector("#incidents-card").innerText.includes("0 active")`, 'the incidents solved');
  const after = (await api(server.url, cookie, 'GET', `/api/tickets/${problem.id}`)).body;
  assert.equal(after.incidentCount, 0);
  const solved = (await api(server.url, cookie, 'GET', `/api/tickets?pageSize=100&status=solved&problem=linked`)).body.items;
  assert.ok(solved.length >= count, 'the incidents are solved: ' + solved.length);
  const one = solved[0];
  const detail = (await api(server.url, cookie, 'GET', `/api/tickets/${one.id}`)).body;
  const reply = detail.messages.filter(m => m.authorKind === 'agent' && !m.internal).pop();
  assert.ok(reply && reply.body.includes(detail.ticket.customer.split(' ')[0]), 'the reply names the customer: ' + (reply && reply.body));
  assert.ok(!reply.body.includes('{{'), 'no placeholder is left');
  assert.deepEqual(problems(page, PROBE_401), []);
});

test('A solved incident shows its problem on the Related tab', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const solved = (await api(server.url, cookie, 'GET', `/api/tickets?pageSize=5&status=solved&problem=linked`)).body.items;
  assert.ok(solved.length > 0);
  await asLead(`/tickets/${solved[0].id}`);
  await page.wait('!!document.querySelector("[role=tab]")', 'the tabs');
  await page.click('[role=tab]', 'Related');
  await page.wait('!!document.querySelector("#problem-card")', 'the problem card');
  assert.ok(await page.evaluate('document.querySelector("#problem-card").innerText.includes("Webhook deliveries delayed")'));
  assert.deepEqual(problems(page, PROBE_401), []);
});

test('Solve incidents pressed again after a lost answer says that none were left, and answers nobody twice', { timeout: 120000 }, async () => {
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const list = async query => (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=50&' + query)).body.items;
  const problem = (await list('type=problem&q=' + encodeURIComponent('Webhook deliveries delayed'))).find(t => t.subject === 'Webhook deliveries delayed');
  const incident = (await list('type=incident&status=new,open,pending')).find(t => !t.problemId && !t.mergedIntoId);
  assert.ok(incident, 'an active incident without a problem');
  const linked = await api(server.url, cookie, 'POST', `/api/tickets/${incident.id}/link`, { problemId: problem.id, version: incident.version });
  assert.equal(linked.status, 200, JSON.stringify(linked.body));
  await asLead(`/tickets/${problem.id}`);
  await page.wait('!!document.querySelector("[role=tab]")', 'the tabs');
  await page.click('[role=tab]', 'Related');
  await page.wait('!!document.querySelector("#solve-incidents-button")', 'the button');
  await loseFirst(page, `/api/tickets/${problem.id}/solve-incidents`, problem.id);
  await page.click('#solve-incidents-button');
  await page.click('[role=alertdialog] button', 'Solve 1 incident');
  await page.wait('window.__lost === 1 && document.querySelector("[role=alertdialog]").innerText.includes("could not be reached")', 'the dialog says that the network failed');
  const messages = async () => (await api(server.url, cookie, 'GET', `/api/tickets/${incident.id}`)).body.messages.length;
  const answered = await messages();
  await page.click('[role=alertdialog] button', 'Solve 1 incident');
  await page.wait('!document.querySelector("[role=alertdialog]") && document.querySelector("main").innerText.includes("No open incidents were left.")', 'the notice');
  assert.equal(await messages(), answered);
});
