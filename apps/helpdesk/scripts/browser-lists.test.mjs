import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, problems, checkPage } from './server.mjs';

// S21: the customer and organisation lists and the customer page.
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

const ruleOf = (field, ...values) => JSON.stringify({ type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field, operator: values.length > 1 ? 'isAnyOf' : 'is', values }] });

const content = '#helpdesk-shell-content';

test('C4b A pasted customer address: the first drawn total is the filtered one; a search with no hits shows the empty state; the export link follows the filter', { timeout: 120000 }, async () => {
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const nb = (await api(server.url, cookie, 'GET', '/api/customers?pageSize=25&language=nb')).body.total;
  const all = (await api(server.url, cookie, 'GET', '/api/customers?pageSize=25')).body.total;
  assert.ok(nb > 0 && nb < all, `nb ${nb} of ${all}`);
  await asLead();
  await open(`/customers?rule=${encodeURIComponent(ruleOf('language', 'nb'))}`);
  await page.wait('document.querySelectorAll("tbody tr").length >= 1', 'customer rows');
  await page.wait(`/\\bof\\s+${nb}\\b/.test(document.body.innerText)`, `the footer to say of ${nb}, the filtered total`);
  assert.ok(!new RegExp(`\\bof\\s+${all}\\b`).test(await page.evaluate('document.body.innerText')), 'the unfiltered total was never drawn');
  await page.wait('!!document.querySelector("#export-customers")', 'the export link');
  const href = await page.evaluate('document.querySelector("#export-customers").getAttribute("href")');
  assert.ok(/\/api\/customers\/export\.csv\?.*language=nb/.test(href) && !/pageSize/.test(href), `the link carries the filter, not the page: ${href}`);
  assert.deepEqual(await checkPage(page), [], 'the customer list passes the page checks');
  // The open-tickets filter as the API counts it.
  const open1 = (await api(server.url, cookie, 'GET', '/api/customers?pageSize=25&hasOpen=true')).body.total;
  await open(`/customers?rule=${encodeURIComponent(ruleOf('hasOpen', 'true'))}`);
  await page.wait(`/\\bof\\s+${open1}\\b/.test(document.body.innerText) || (${open1} <= 25 && document.querySelectorAll("tbody tr").length === ${open1})`, `${open1} customers with open tickets`);
  // A search with no hits: the empty state.
  await open('/customers?search=zzqqxxnothing');
  await page.wait('document.body.innerText.includes("No matches") && document.body.innerText.includes("Clear search and filters")', 'the empty state and its clear action');
  await page.evaluate('Array.from(document.querySelectorAll("button")).find(b => b.textContent.includes("Clear search and filters")).click()');
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'the rows after clearing');
});

test('O1 Organisations: MRR, breached and manager columns are drawn; the breached filter equals the API total', { timeout: 120000 }, async () => {
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const breached = (await api(server.url, cookie, 'GET', '/api/organisations?pageSize=25&breached=true')).body.total;
  const all = (await api(server.url, cookie, 'GET', '/api/organisations?pageSize=25')).body.total;
  assert.ok(breached > 0 && breached < all, `breached ${breached} of ${all}`);
  await asLead('/organisations');
  await page.wait('document.querySelectorAll("tbody tr").length >= 1', 'organisation rows');
  const heads = await page.evaluate('Array.from(document.querySelectorAll("thead th")).map(h => h.textContent.trim()).join("|")');
  for (const name of ['MRR', 'Breached (30 d)', 'CSAT (90 d)', 'Account manager']) assert.ok(heads.includes(name), `${name} in ${heads}`);
  // Any currency, symbol or digit grouping: the MRR cell holds digits (not a dash) once the rows are drawn.
  await page.wait('(() => { const hs = Array.from(document.querySelectorAll("thead th")); const i = hs.findIndex(h => h.textContent.trim().startsWith("MRR")); const r = document.querySelector("tbody tr"); return i >= 0 && r && r.children[i] && /[0-9]/.test(r.children[i].innerText); })()', 'a money amount is drawn');
  assert.deepEqual(await checkPage(page), [], 'the organisation list passes the page checks');
  await open(`/organisations?rule=${encodeURIComponent(ruleOf('breached', 'true'))}`);
  await page.wait(`/\\bof\\s+${breached}\\b/.test(document.body.innerText) || (${breached} <= 25 && document.querySelectorAll("tbody tr").length === ${breached})`, `${breached} organisations with breached tickets`);
});

test('U1 Customer page: tiles, tabs and the notes edit; the 120-character name does not scroll sideways at 390 px', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  let long = null;
  for (let p = 1; !long && p <= 20; p++) {
    const body = (await api(server.url, cookie, 'GET', `/api/customers?pageSize=200&page=${p}`)).body;
    long = body.items.find(c => c.name.length >= 120);
    if (body.items.length < 200) break;
  }
  assert.ok(long, 'the 120-character customer exists');
  const busy = (await api(server.url, cookie, 'GET', '/api/customers?pageSize=1&sort=tickets&dir=desc')).body.items[0];
  await asLead(`/customers/${busy.id}`);
  await page.wait('document.querySelector("#customer-stat-tickets")', 'the tiles');
  await page.wait(`document.querySelector("#customer-stat-tickets").innerText.includes(${JSON.stringify(String(busy.tickets))})`, 'the ticket count tile');
  await page.wait('document.querySelectorAll("tbody tr").length >= 1', 'the customer\'s tickets');
  assert.deepEqual(await checkPage(page), [], 'the customer page passes the page checks');
  await page.evaluate('Array.from(document.querySelectorAll("[role=tab]")).find(t => t.textContent.includes("Activity")).click()');
  await page.wait('document.querySelectorAll("[role=tabpanel] li, [role=tabpanel] [class*=timeline]").length > 0', 'the activity timeline');
  await page.evaluate('Array.from(document.querySelectorAll("[role=tab]")).find(t => t.textContent.includes("Notes")).click()');
  await page.wait('!!document.querySelector("#customer-notes-card")', 'the notes card');
  await page.evaluate('document.querySelector("#customer-notes-card button").click()');
  await page.wait('!!document.querySelector("#customer-notes-card textarea")', 'the notes editor');
  await page.evaluate('document.querySelector("#customer-notes").focus(); document.querySelector("#customer-notes").select()');
  await page.send('Input.insertText', { text: 'Prefers phone calls in the morning.' });
  await page.evaluate('Array.from(document.querySelectorAll("#customer-notes-card button")).find(b => /save|ok|confirm/i.test(b.textContent + b.getAttribute("aria-label"))).click()');
  await page.wait('document.querySelector("#customer-notes-card").innerText.includes("Prefers phone calls")', 'the saved note');
  const saved = (await api(server.url, cookie, 'GET', `/api/customers/${busy.id}`)).body;
  assert.equal(saved.notes, 'Prefers phone calls in the morning.');
  await page.setViewport(390, 844, { mobile: true });
  try {
    await open(`/customers/${long.id}`);
    await page.wait('document.querySelector("#customer-stat-tickets")', 'the long-named customer');
    const wide = await page.evaluate('document.documentElement.scrollWidth - document.documentElement.clientWidth');
    assert.ok(wide <= 1, `the page scrolls sideways by ${wide}px`);
  } finally {
    await page.resetViewport();
  }
  assert.deepEqual(problems(page, /status of (422|401)/), []);
});

test('T2 Tickets: text typed in the search before the filters have loaded is kept and searched for', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  await asLead('/settings');
  // The saved views answer late: the list waits for them before its first request.
  await page.evaluate(`(() => {
    const open = XMLHttpRequest.prototype.open; const send = XMLHttpRequest.prototype.send;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.__url = url; return open.call(this, method, url, ...rest); };
    XMLHttpRequest.prototype.send = function (body) { if (/\\/api\\/views/.test(this.__url)) { window.__held = () => send.call(this, body); } else send.call(this, body); };
  })()`);
  await page.click('a[href="/tickets"]');
  await page.wait('location.pathname === "/tickets" && !!document.querySelector("#tickets-search") && !!window.__held', 'the search field while the views are on their way');
  await page.evaluate('document.querySelector("#tickets-search").focus()');
  await page.send('Input.insertText', { text: 'export' });
  await page.evaluate('window.__held()');
  await page.wait('new URLSearchParams(location.search).get("search") === "export"', 'the search in the address');
  assert.equal(await page.evaluate('document.querySelector("#tickets-search").value'), 'export', 'the text is still in the field');
  assert.equal(await page.evaluate('document.activeElement.id'), 'tickets-search', 'the focus is still in the field');
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const total = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=25&q=export')).body.total;
  await page.wait(`new RegExp("\\\\bof\\\\s+${total}\\\\b").test(document.body.innerText)`, `the footer to say of ${total}`);
  assert.deepEqual(problems(page, /status of 401/), []);
});
