import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie } from './server.mjs';

// S24: the print page. J7 print half: an internal note is on the ticket page and not in the
// print. C15 print half: the print route draws the document alone, in light mode.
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

async function open(route) {
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait('location.origin === ' + JSON.stringify(new URL(server.url).origin) + ' && document.readyState === "complete"', 'the page to load');
}

async function asLead(route) {
  await open(route);
  await page.wait('document.querySelector("#sign-in-submit") || document.querySelector("h1")', 'the sign-in page or a page');
  if (await page.evaluate('!!document.querySelector("#sign-in-submit")')) {
    await fill(page, 'Email', LEAD.email);
    await fill(page, 'Password', LEAD.password);
    await page.click('#sign-in-submit');
  }
}

test('J7 and C15 print: the print route has the public messages and no internal note, no shell, and the Print button calls the port', { timeout: 90000 }, async () => {
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const ticket = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=1&status=open')).body.items[0];
  const note = `Internal only ${Date.now()}`;
  const publicText = `Public reply ${Date.now()}`;
  assert.equal((await api(server.url, cookie, 'POST', `/api/tickets/${ticket.id}/messages`, { body: note, internal: true })).status, 201);
  assert.equal((await api(server.url, cookie, 'POST', `/api/tickets/${ticket.id}/messages`, { body: publicText, internal: false })).status, 201);

  await asLead(`/tickets/${ticket.id}`);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(note)})`, 'the note on the ticket page');
  const link = await page.evaluate('(() => { const a = document.querySelector("#print-link"); return a ? { href: a.getAttribute("href"), target: a.getAttribute("target") } : null; })()');
  assert.deepEqual(link, { href: `/print/ticket/${ticket.id}`, target: '_blank' }, 'the ticket page has a Print link that opens a new tab');

  await open(`/print/ticket/${ticket.id}`);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(publicText)})`, 'the public message in the print');
  assert.ok(!(await page.evaluate('document.body.innerText')).includes(note), 'the internal note is not in the print');
  assert.equal(await page.evaluate('!!document.querySelector("nav")'), false, 'no navigation in the print document');
  assert.ok(await page.evaluate('document.querySelector("h1")?.textContent.includes("#' + ticket.id + '")'), 'the document names the ticket');
  await page.evaluate('window.__printed = 0; window.print = () => { window.__printed += 1; };');
  await page.click('#print-now');
  await page.wait('window.__printed === 1', 'the printPage port to call window.print');
});

test('C15 Audit export: the lead has an Export button on the audit log, and the CSV answers text/csv', { timeout: 60000 }, async () => {
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  await asLead('/audit');
  await page.wait('document.querySelector("#export-audit")', 'the export button');
  const response = await fetch(server.url + '/api/audit/export.csv', { headers: { Cookie: cookie } });
  assert.ok((response.headers.get('content-type') || '').startsWith('text/csv'), 'the export is CSV');
  assert.ok((await response.text()).startsWith('id,at,user,action'), 'the header row');
});

test('Audit drawer: a row of a ticket edit opens a drawer with the fields it changed', { timeout: 60000 }, async () => {
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const ticket = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=1&status=open')).body.items[0];
  const detail = (await api(server.url, cookie, 'GET', `/api/tickets/${ticket.id}`)).body.ticket;
  const priority = detail.priority === 'urgent' ? 'low' : 'urgent';
  const saved = await api(server.url, cookie, 'PUT', `/api/tickets/${ticket.id}`, { subject: detail.subject, status: detail.status, priority, queueId: detail.queueId, assigneeId: detail.assigneeId, tags: detail.tags.map(t => t.id), version: detail.version, topicId: detail.topicId });
  assert.equal(saved.status, 200, JSON.stringify(saved.body));
  await asLead('/audit');
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'audit rows');
  await page.click('tbody tr');
  await page.wait('document.querySelector("[role=dialog]")', 'the drawer');
  await page.wait('/priority/i.test(document.querySelector("[role=dialog]").innerText) && /urgent|low/.test(document.querySelector("[role=dialog]").innerText)', 'the changed field in the drawer');
});
