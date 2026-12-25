import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie } from './server.mjs';

// S26: users and roles administration. A person made in the dialog, given two tickets, and
// deactivated with the consequence the server counts; the roles matrix with its 35 rows.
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

async function asAdmin(route) {
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait('location.origin === ' + JSON.stringify(new URL(server.url).origin) + ' && document.readyState === "complete"', 'the page to load');
  await page.wait('document.querySelector("#sign-in-submit") || document.querySelector("h1")', 'the sign-in page or a page');
  if (await page.evaluate('!!document.querySelector("#sign-in-submit")')) {
    await fill(page, 'Email', ADMIN.email);
    await fill(page, 'Password', ADMIN.password);
    await page.click('#sign-in-submit');
  }
}

test('Users: a person made in the dialog with two tickets is deactivated, the page names the consequence and the API shows them unassigned', { timeout: 150000 }, async () => {
  const cookie = await sessionCookie(server.url, ADMIN.email, ADMIN.password);
  await asAdmin('/admin/users');
  await page.wait('document.querySelectorAll("tbody tr").length > 3', 'the user rows');
  await page.click('#user-new');
  await page.wait('!!document.querySelector("#new-user-form")', 'the dialog');
  await fill(page, 'Name', 'Case Person');
  await fill(page, 'Email', 'case.person@helpdesk.test');
  await fill(page, 'Password', 'a-long-password-1');
  await page.click('#user-submit');
  await page.wait('!document.querySelector("#new-user-form") && document.body.innerText.includes("Case Person")', 'the new row');

  const made = (await api(server.url, cookie, 'GET', '/api/users?page=1&pageSize=5&q=case.person')).body.items[0];
  assert.ok(made && made.activeTickets === 0, 'the person exists with no tickets');
  const open = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=2&status=open')).body.items;
  // Only someone who works in the queue of a ticket can have it.
  const joined = await api(server.url, cookie, 'PUT', `/api/users/${made.id}`, { name: made.name, role: made.role, active: true, queues: [...new Set(open.map(t => t.queueId))], version: made.version });
  assert.equal(joined.status, 200, JSON.stringify(joined.body));
  for (const t of open) {
    const detail = (await api(server.url, cookie, 'GET', `/api/tickets/${t.id}`)).body.ticket;
    const saved = await api(server.url, cookie, 'PUT', `/api/tickets/${t.id}`, { subject: detail.subject, status: detail.status, priority: detail.priority, queueId: detail.queueId, assigneeId: made.id, tags: detail.tags.map(x => x.id), version: detail.version, topicId: detail.topicId });
    assert.equal(saved.status, 200, JSON.stringify(saved.body));
  }

  await asAdmin(`/admin/users/${made.id}`);
  await page.wait('document.body.innerText.includes("2 active tickets return to their queues unassigned")', 'the consequence on the page');
  await page.click('#user-deactivate');
  await page.wait('!!document.querySelector("[role=alertdialog],[role=dialog]") && document.querySelector("[role=alertdialog],[role=dialog]").innerText.includes("2 active tickets return")', 'the dialog names the consequence');
  await page.evaluate('Array.from(document.querySelectorAll("[role=alertdialog] button,[role=dialog] button")).find(b => b.textContent.trim() === "Deactivate").click()');
  await page.wait('document.body.innerText.includes("2 active tickets returned to their queues unassigned")', 'the result');
  const after = (await api(server.url, cookie, 'GET', `/api/users/${made.id}`)).body;
  assert.equal(after.active, false);
  assert.equal(after.activeTickets, 0);
  for (const t of open) assert.equal((await api(server.url, cookie, 'GET', `/api/tickets/${t.id}`)).body.ticket.assigneeId, null, 'the ticket is unassigned');
});

test('Roles: the matrix shows the 35 permissions of the five roles and cannot be changed', { timeout: 90000 }, async () => {
  const cookie = await sessionCookie(server.url, ADMIN.email, ADMIN.password);
  const roles = (await api(server.url, cookie, 'GET', '/api/roles')).body;
  assert.equal(roles.permissions.length, 35);
  await asAdmin('/admin/roles');
  await page.wait('document.body.innerText.includes("Roles are fixed in this version")', 'the roles page');
  // The permissions are shown in words (src/Copy/Names.elm); every code of the server has one.
  const source = readFileSync(new URL('../src/Copy/Names.elm', import.meta.url), 'utf8').split('permissionNames =')[1];
  const words = roles.permissions.map(p => new RegExp('\\( "' + p.name.replace('.', '\\.') + '", \\{ nb = "[^"]+", en = "([^"]+)"').exec(source)?.[1] || p.name);
  await page.wait(`${JSON.stringify(words)}.every(n => document.body.innerText.includes(n))`, 'all 35 permission rows');
  assert.equal(await page.evaluate('document.querySelectorAll("input[type=checkbox]:not([disabled])").length'), 0, 'every cell is read-only');
});
