import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie } from './server.mjs';

// S30: queues and tags. Ada is taken out of Billing in the drawer and her controls on a Billing
// ticket go (and the API says 403); a tag is made and archived and the new-ticket form no
// longer offers it.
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

const ADMIN = { email: 'admin@helpdesk.test', password: 'helpdesk-admin-1' };
const ADA = { email: 'agent@helpdesk.test', password: 'helpdesk-agent-1' };

// Opens the route signed in as that person: the session is ended first so the page asks.
async function signInAt(route, who) {
  await page.send('Page.navigate', { url: server.url + '/' });
  await page.wait('location.origin === ' + JSON.stringify(new URL(server.url).origin) + ' && document.readyState === "complete"', 'the page to load');
  await page.wait('document.querySelector("h1") || document.querySelector("#sign-in-submit")', 'the app to boot');
  await page.evaluate(`fetch('/api/session', { method: 'DELETE', headers: { 'Idempotency-Key': 'end-' + Math.random() } }).then(r => r.status)`);
  await page.send('Page.navigate', { url: server.url + route });
  await page.wait('document.querySelector("#sign-in-submit")', 'the sign-in page');
  await fill(page, 'Email', who.email);
  await fill(page, 'Password', who.password);
  await page.click('#sign-in-submit');
}

test('Queues: removing Ada from Billing in the drawer disables her controls on a Billing ticket, and her write gets 403', { timeout: 150000 }, async () => {
  const lead = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const ticket = (await api(server.url, lead, 'GET', '/api/tickets?pageSize=1&queue=1&status=open')).body.items[0];
  assert.ok(ticket, 'a Billing ticket exists');
  const ada = await sessionCookie(server.url, ADA.email, ADA.password);
  const body = { subject: ticket.subject, status: ticket.status, priority: 'low', queueId: ticket.queueId, assigneeId: null, tags: [], version: ticket.version };
  assert.equal((await api(server.url, ada, 'PUT', `/api/tickets/${ticket.id}`, body)).status, 200, 'Ada may change a Billing ticket while she is a member');

  await signInAt('/admin/queues', ADMIN);
  await page.wait('!!document.querySelector("#queue-edit-1")', 'the queue rows');
  await page.click('#queue-edit-1');
  await page.wait('!!document.querySelector("#queue-form") && !!document.querySelector("#queue-members-c-0")', 'the drawer with the members');
  await page.wait('document.querySelector("#queue-members-c-0")?.textContent.includes("Ada Lindqvist")', 'Ada in the chosen list');
  await page.evaluate('document.querySelector("#queue-members-c-0").click()');
  await page.wait('document.querySelector("#queue-members-c-0").getAttribute("aria-selected") === "true"', 'Ada marked');
  await page.wait('(() => { const b = document.querySelector("button[aria-label^=\\"Move selected to “All staff”\\"]"); return b && !b.disabled && b.getAttribute("aria-disabled") !== "true"; })()', 'the move button ready');
  await page.evaluate('document.querySelector("button[aria-label^=\\"Move selected to “All staff”\\"]").click()');
  await page.wait('!Array.from(document.querySelectorAll("#queue-members-chosen [role=option]")).some(e => e.textContent.includes("Ada Lindqvist"))', 'Ada out of the chosen list');
  await page.click('#queue-save');
  await page.wait('!document.querySelector("#queue-form") && !!document.querySelector("#queue-notice")', 'the saved notice');

  const queues = (await api(server.url, await sessionCookie(server.url, ADMIN.email, ADMIN.password), 'GET', '/api/queues')).body.items;
  const adaId = (await api(server.url, ada, 'GET', '/api/session')).body.user.id;
  assert.ok(!queues.find(q => q.id === 1).members.includes(adaId), 'Ada is no longer a member');
  const fresh = (await api(server.url, lead, 'GET', `/api/tickets/${ticket.id}`)).body.ticket;
  const refused = await api(server.url, ada, 'PUT', `/api/tickets/${ticket.id}`, { ...body, priority: 'high', version: fresh.version });
  assert.equal(refused.status, 403, 'the write is refused after the removal');

  await signInAt(`/tickets/${ticket.id}`, ADA);
  await page.wait('!!document.querySelector("#ticket-blocked")', 'the reason on the properties');
  assert.ok(await page.evaluate('document.querySelector("#ticket-blocked").innerText.includes("not a member of Billing")'), 'the reason names the queue');
  assert.ok(await page.evaluate('(() => { const b = document.querySelector("#composer button[id^=send-reply]"); return !b || b.disabled || b.getAttribute("aria-disabled") === "true"; })()'), 'Reply is disabled');
});

test('Tags: a tag made in the dialog and archived is no longer offered on the new-ticket form', { timeout: 150000 }, async () => {
  await signInAt('/admin/tags', ADMIN);
  await page.wait('!!document.querySelector("#tag-new")', 'the tags page');
  await page.click('#tag-new');
  await page.wait('!!document.querySelector("#tag-form")', 'the dialog');
  await fill(page, 'Name', 'zz-archive-me');
  await page.click('#tag-save');
  await page.wait('!document.querySelector("#tag-form") && document.body.innerText.includes("zz-archive-me")', 'the new row');
  const cookie = await sessionCookie(server.url, ADMIN.email, ADMIN.password);
  const made = (await api(server.url, cookie, 'GET', '/api/tags?all=1')).body.items.find(t => t.name === 'zz-archive-me');
  assert.ok(made && !made.archived && made.uses === 0, 'the tag exists and is unused');
  assert.ok((await api(server.url, cookie, 'GET', '/api/tags')).body.items.some(t => t.id === made.id), 'it is offered');

  await page.click(`#tag-archive-${made.id}`);
  await page.wait(`!!document.querySelector("#tag-restore-${made.id}")`, 'the row now offers Restore');
  assert.ok(await page.evaluate('document.body.innerText.includes("was archived")'), 'the notice says so');
  assert.ok(!(await api(server.url, cookie, 'GET', '/api/tags')).body.items.some(t => t.id === made.id), 'it is no longer offered');

  await page.send('Page.navigate', { url: server.url + '/tickets/new' });
  await page.wait('!!document.querySelector("#sign-in-submit") === false && document.body.innerText.includes("Tags")', 'the new-ticket page');
  await page.wait('Array.from(document.querySelectorAll("label")).some(l => l.textContent.trim().startsWith("Tags"))', 'the tags field');
  await page.evaluate('(() => { const l = Array.from(document.querySelectorAll("label")).find(x => x.textContent.trim().startsWith("Tags")); (l.control || document.getElementById(l.htmlFor)).click(); })()');
  await page.wait('document.querySelectorAll("[role=option]").length > 0', 'the tag options');
  const offered = await page.evaluate('Array.from(document.querySelectorAll("[role=option]")).map(e => e.textContent.trim())');
  assert.ok(offered.length > 0 && !offered.some(t => t.includes('zz-archive-me')), 'the archived tag is not among ' + offered.join(', '));
});
