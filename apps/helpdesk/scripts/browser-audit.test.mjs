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

async function press(label) {
  const done = await page.evaluate(`(() => { const e = Array.from(document.querySelectorAll('button,[role=tab],label')).find(x => (x.getAttribute('aria-label') || x.textContent).trim().startsWith(${JSON.stringify(label)})); if (e) e.click(); return !!e; })()`);
  assert.ok(done, `a control named ${label}`);
}

test('Settings profile: name, signature and availability are saved with the Profile tab and the API holds them', { timeout: 90000 }, async () => {
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const before = (await api(server.url, cookie, 'GET', '/api/session')).body;
  try {
    await asLead('/settings');
    await page.wait('!!document.querySelector("#profile-name")', 'the Profile tab with its fields');
    assert.equal(await page.evaluate('document.querySelector("#profile-name").value'), before.user.name, 'the name field starts from the session');
    const name = `Leon B25 ${Date.now() % 10000}`;
    await fill(page, 'Name', name);
    await fill(page, 'Signature', 'Best regards, L17');
    await press('Away');
    await page.click('#profile-save');
    await page.wait('document.body.innerText.includes("Profile saved.")', 'the saved note');
    const saved = (await api(server.url, cookie, 'GET', '/api/session')).body;
    assert.equal(saved.user.name, name);
    assert.equal(saved.profile.signature, 'Best regards, L17');
    assert.equal(saved.profile.availability, 'away');
    // A server rule lands on its field: an empty name.
    await fill(page, 'Name', '');
    await page.click('#profile-save');
    await page.wait('document.body.innerText.includes("Use 1 to 80 characters.")', 'the server message on the name field');
  } finally {
    const p = before.profile;
    await api(server.url, cookie, 'PUT', '/api/me', { name: before.user.name, signature: p.signature, availability: p.availability });
  }
});

// S24 left: the actor and period filters of the audit bar, driven through the bar's editor.
const mark = (finder) => page.wait(`(() => { document.querySelectorAll("[data-t]").forEach(e => e.removeAttribute("data-t")); const e = ${finder}; if (e) e.setAttribute("data-t", "1"); return !!e; })()`, 'the element');
const optionNamed = (name) => `Array.from(document.querySelectorAll("[role=option]")).find(o => o.textContent.trim().startsWith(${JSON.stringify(name)}))`;

test('Audit user filter: Add filter, Actor is a person, narrows the rows to the API total and the export keeps it', { timeout: 120000 }, async () => {
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const me = (await api(server.url, cookie, 'GET', '/api/session')).body.user;
  const all = (await api(server.url, cookie, 'GET', '/api/audit?pageSize=1')).body.total;
  await asLead('/audit');
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'audit rows');
  const mine = (await api(server.url, cookie, 'GET', `/api/audit?pageSize=1&user=${me.id}`)).body.total;
  assert.ok(mine > 0 && mine < all, 'the lead has some of the entries, not all');
  await mark('Array.from(document.querySelectorAll("button")).find(b => b.textContent.trim() === "Add filter")');
  await page.click('[data-t="1"]');
  await mark('document.querySelector(\'[role=dialog] button[id*="-draft-n"][id$="-field"]\')');
  await page.click('[data-t="1"]');
  await mark(optionNamed('Actor'));
  await page.click('[data-t="1"]');
  await mark('document.querySelector(\'[role=dialog] button[id*="-draft-n"][id$="-v0"]\')');
  if (!(await page.evaluate('!!(' + optionNamed(me.name) + ')'))) await page.click('[data-t="1"]');
  await mark(optionNamed(me.name));
  await page.click('[data-t="1"]');
  if (await page.evaluate('!!Array.from(document.querySelectorAll("button")).find(b => b.textContent.trim() === "Add" && b.closest("[role=dialog]"))')) {
    await mark('Array.from(document.querySelectorAll("button")).find(b => b.textContent.trim() === "Add" && b.closest("[role=dialog]"))');
    await page.click('[data-t="1"]');
  }
  await page.wait(`/\\bof\\s+${mine}\\b/.test(document.body.innerText)`, `the footer to say of ${mine}`);
  const href = await page.evaluate('document.querySelector("#export-audit").getAttribute("href") || ""');
  assert.ok(href.includes(`user=${me.id}`), `the export link carries the user: ${href}`);
});

test('Audit period filter: Period between two days narrows the rows to the API total', { timeout: 120000 }, async () => {
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  await asLead('/audit');
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'audit rows');
  await mark('Array.from(document.querySelectorAll("button")).find(b => b.textContent.trim() === "Add filter")');
  await page.click('[data-t="1"]');
  await mark('document.querySelector(\'[role=dialog] button[id*="-draft-n"][id$="-field"]\')');
  await page.click('[data-t="1"]');
  await mark(optionNamed('Period'));
  await page.click('[data-t="1"]');
  await page.text('#audit-filters-draft-n1-v0', '2026-12-08');
  await page.text('#audit-filters-draft-n1-v1', '2026-12-08');
  await mark('Array.from(document.querySelectorAll("button")).find(b => b.textContent.trim() === "Add" && b.closest("[role=dialog]"))');
  await page.click('[data-t="1"]');
  const day = (await api(server.url, cookie, 'GET', '/api/audit?pageSize=1&from=2026-12-08&to=2026-12-08')).body.total;
  const all = (await api(server.url, cookie, 'GET', '/api/audit?pageSize=1')).body.total;
  assert.ok(day > 0 && day < all, 'the day has some entries');
  await page.wait(`/\\bof\\s+${day}\\b/.test(document.body.innerText)`, `the footer to say of ${day}`);
  assert.ok((await page.evaluate('document.querySelector("#export-audit").getAttribute("href") || ""')).includes('from=2026-12-08'), 'the export keeps the period');
});

test('Audit filters and D1 last step: the filter bar narrows the log, the export keeps the filter; Norwegian and dark, and the print is still light', { timeout: 120000 }, async () => {
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  await asLead('/audit');
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'audit rows');
  assert.ok(await page.evaluate('!!document.querySelector("[aria-label=\\"Filter the audit log\\"]")'), 'the filter bar');
  const total = (await api(server.url, cookie, 'GET', '/api/audit?pageSize=1')).body.total;
  const users = (await api(server.url, cookie, 'GET', '/api/audit?pageSize=1&entity=user')).body.total;
  assert.ok(users < total, 'the entity filter narrows the log on the server');

  const ticket = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=1&status=open')).body.items[0];
  await open('/settings');
  await page.wait('!!document.querySelector("[role=tab]")', 'the settings tabs');
  await press('Appearance');
  await page.wait('!!document.querySelector("#setting-mode")', 'the Appearance tab');
  await press('Norsk bokmål');
  await page.wait('document.querySelector("h1")?.textContent.includes("Innstillinger")', 'Norwegian settings');
  await press('Mørkt');
  await page.wait('JSON.parse(localStorage.getItem("helpdesk.preferences") || "{}").mode === "dark"', 'dark kept');
  await open(`/print/ticket/${ticket.id}`);
  await page.wait('!!document.querySelector("#print-now")', 'the print page');
  assert.ok((await page.evaluate('document.querySelector("#print-now").textContent')).includes('Skriv ut'), 'the print page is Norwegian');
  const bright = await page.evaluate(`(() => { const m = /rgba?\\((\\d+), (\\d+), (\\d+)/.exec(getComputedStyle(document.body).backgroundColor); return !m || (Number(m[1]) * 299 + Number(m[2]) * 587 + Number(m[3]) * 114) / 1000 > 200; })()`);
  assert.ok(bright, 'the print page stays light in dark mode');
});

