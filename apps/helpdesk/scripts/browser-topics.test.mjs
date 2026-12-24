import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, checkPage, problems } from './server.mjs';

// X6: contact reasons in the app. An editor makes a product area and a reason with a queue and
// words; the assistant proposes it, a ticket can be given it, and when it is archived it is no
// longer offered while the ticket keeps it. An agent gets neither the page nor the writes.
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

const EDITOR = { email: 'editor@helpdesk.test', password: 'helpdesk-editor-1' };
const LEAD = { email: 'lead@helpdesk.test', password: 'helpdesk-lead-1' };
const AGENT = { email: 'agent@helpdesk.test', password: 'helpdesk-agent-1' };
const see = text => page.wait(`document.body.innerText.includes(${JSON.stringify(text)})`, text);
const has = selector => page.evaluate(`!!document.querySelector(${JSON.stringify(selector)})`);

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
  await page.wait('!document.querySelector("#sign-in-submit") && !!document.querySelector("h1")', 'signed in');
}

// Images for the person who builds the screen: SHOTS=<folder>.
async function shot(name) {
  if (!process.env.SHOTS) return;
  const fs = await import('node:fs');
  for (const [width, height, mobile] of [[1280, 900, false], [390, 844, true]]) {
    await page.setViewport(width, height, { mobile });
    await new Promise(r => setTimeout(r, 400));
    const { data } = await page.send('Page.captureScreenshot', { format: 'png' });
    fs.writeFileSync(`${process.env.SHOTS}/${name}-${width}.png`, Buffer.from(data, 'base64'));
  }
  await page.setViewport(1280, 900, { mobile: false });
}

async function choose(label, option) {
  const field = '#' + await page.evaluate(`(() => { const l = Array.from(document.querySelectorAll('#topic-form label')).find(x => x.textContent.trim().startsWith(${JSON.stringify(label)})); return (l.control || document.getElementById(l.htmlFor)).id; })()`);
  await page.click(field);
  await page.wait(`Array.from(document.querySelectorAll("[role=option]")).some(o => o.innerText.trim().startsWith(${JSON.stringify(option)}))`, `the option ${option}`);
  await page.evaluate(`Array.from(document.querySelectorAll("[role=option]")).find(o => o.innerText.trim().startsWith(${JSON.stringify(option)})).click()`);
}

const topicNamed = async (cookie, name) => (await api(server.url, cookie, 'GET', '/api/topics?all=1')).body.items.find(t => t.name === name);

test('X6 An editor makes an area and a reason, the assistant proposes it, and an archived reason is no longer offered', { timeout: 240000 }, async () => {
  await page.setViewport(1280, 900, { mobile: false });
  page.errors.length = 0;
  await signInAt('/admin/reasons', EDITOR);
  await page.wait('!!document.querySelector("#topic-edit-7")', 'the reasons');
  assert.deepEqual(await checkPage(page), []);
  // Both buttons of a row are inside the table at 1280 px.
  assert.ok(await page.evaluate('(() => { const b = document.querySelector("#topic-archive-7").getBoundingClientRect(); const t = document.querySelector("#topic-archive-7").closest("td").getBoundingClientRect(); return b.right <= t.right && b.right <= innerWidth; })()'), 'Archive is not cut off');
  await shot('reasons');

  // An area, then a reason in it. The server's message lands on its field.
  await page.click('#area-new');
  await page.wait('!!document.querySelector("#topic-form")', 'the dialog');
  await fill(page, 'Name in English', 'Mobile app');
  await fill(page, 'Name in Norwegian', 'Maskinvare');
  await page.click('#topic-save');
  await see('This name is already in use here.');
  await fill(page, 'Name in English', 'Hardware');
  await page.click('#topic-save');
  await page.wait('!document.querySelector("#topic-form")', 'the dialog to close');
  await see('Hardware was saved.');

  await page.click('#reason-new');
  await page.wait('!!document.querySelector("#topic-form")', 'the dialog');
  await fill(page, 'Name in English', 'Card reader is dead');
  await fill(page, 'Name in Norwegian', 'Kortleseren er død');
  await page.click('#topic-save');
  await page.wait('document.querySelectorAll("#topic-form [aria-invalid=true]").length === 1', 'the area is missing');
  await choose('Product area', 'Hardware');
  await choose('Usual queue', 'Technical');
  await fill(page, 'Words the assistant looks for', 'card reader');
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13, text: '\r' });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13 });
  await shot('reason-form');
  await page.click('#topic-save');
  await page.wait('!document.querySelector("#topic-form")', 'the dialog to close');
  await see('Card reader is dead was saved.');
  const editor = await sessionCookie(server.url, EDITOR.email, EDITOR.password);
  const made = await topicNamed(editor, 'Card reader is dead');
  assert.deepEqual([made.nameNb, made.queueId, made.words, made.offered], ['Kortleseren er død', 2, ['card reader'], true]);

  // The assistant finds it by its word, and the ticket gets it.
  const lead = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const ticket = (await api(server.url, lead, 'POST', '/api/tickets', { subject: 'Broken card reader in the shop', body: 'It shows nothing.', priority: 'normal', channel: 'email', customerId: 5, queueId: 1 })).body.ticket;
  const proposals = (await api(server.url, lead, 'POST', `/api/tickets/${ticket.id}/suggestions`, {})).body.items;
  assert.deepEqual(proposals.filter(p => p.kind === 'topic' || p.kind === 'queue').map(p => p.after).sort(), ['Card reader is dead', 'Technical']);
  const put = await api(server.url, lead, 'PUT', `/api/tickets/${ticket.id}`, { subject: ticket.subject, status: ticket.status, priority: ticket.priority, queueId: 1, assigneeId: ticket.assigneeId, tags: [], version: ticket.version, topicId: made.id });
  assert.equal(put.status, 200, JSON.stringify(put.body));

  await page.send('Runtime.evaluate', { expression: 'document.querySelector("#areas")?.scrollIntoView() ?? scrollTo(0, 99999)' });
  await shot('areas');
  // Archived: the page says so and the ticket still names it; on another ticket the area is gone.
  await page.click(`#topic-archive-${made.id}`);
  await page.wait(`!!document.querySelector("#topic-restore-${made.id}")`, 'Restore on the row');
  await see('Card reader is dead was archived. Its tickets keep it.');
  assert.equal((await topicNamed(editor, 'Card reader is dead')).uses, 1);
  await signInAt(`/tickets/${ticket.id}`, LEAD);
  await see('Card reader is dead');
  assert.deepEqual(await offeredAreas(), ['Accounts and access', 'API and webhooks', 'Exports and reports', 'Hardware', 'Invoices and payments', 'Mobile app', 'Subscriptions'], 'the ticket that has it can keep it');
  const other = (await api(server.url, lead, 'GET', '/api/tickets?pageSize=25&status=open')).body.items.find(t => t.topicId !== made.id);
  await page.send('Page.navigate', { url: `${server.url}/tickets/${other.id}` });
  assert.ok(!(await offeredAreas()).includes('Hardware'), 'the area with no reason on offer is not offered');
  assert.deepEqual(problems(page, /status of 4(01|22)/), []);
});

// The first column of the contact reason's picker on the ticket page.
async function offeredAreas() {
  const find = `Array.from(document.querySelectorAll('label')).find(l => l.textContent.trim().startsWith('Contact reason'))`;
  await page.wait(`(() => { const l = ${find}; const c = l && (l.control || document.getElementById(l.htmlFor)); return !!c && !c.disabled && c.getAttribute('aria-disabled') !== 'true'; })()`, 'the contact reason field');
  await page.evaluate(`(() => { const l = ${find}; const c = l.control || document.getElementById(l.htmlFor); c.scrollIntoView({ block: 'center' }); c.focus(); c.click(); })()`);
  await page.wait('Array.from(document.querySelectorAll("[role=treeitem],[role=option],[role=menuitem]")).some(e => e.innerText.includes("Subscriptions"))', 'the areas');
  return page.evaluate(`Array.from(document.querySelectorAll('[role=treeitem],[role=option],[role=menuitem]')).map(e => e.innerText.trim().split('\\n')[0]).filter(t => ['Accounts and access', 'API and webhooks', 'Exports and reports', 'Hardware', 'Invoices and payments', 'Mobile app', 'Subscriptions'].includes(t)).sort((a, b) => a.localeCompare(b))`);
}

test('X6 An agent has no Contact reasons page, and the server refuses the writes', { timeout: 90000 }, async () => {
  page.errors.length = 0;
  await signInAt('/admin/reasons', AGENT);
  await page.wait('document.querySelector("h1")?.textContent.includes("No access")', 'No access');
  assert.ok(!await has('a[href="/admin/reasons"]'), 'no entry in the menu');
  const agent = await sessionCookie(server.url, AGENT.email, AGENT.password);
  assert.equal((await api(server.url, agent, 'POST', '/api/topics', { name: 'Mine', nameNb: 'Min' })).status, 403);
  assert.equal((await api(server.url, agent, 'PUT', '/api/topics/7', { name: 'Mine', nameNb: 'Min', version: 1 })).status, 403);
  assert.deepEqual(problems(page, /status of 4(01|03)/), []);
});
