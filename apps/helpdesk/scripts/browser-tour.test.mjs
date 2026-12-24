import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, problems, checkPage } from './server.mjs';

// D1, whole: the eight steps of the guided tour in README.md, in order, in one sitting, through
// the controls a person uses. The other files test the parts one by one; this one proves that
// the steps still work after each other. Each step ends in what the server holds.
let server;
let page;
let ada;
let leon;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 30000 });
  ada = await sessionCookie(server.url, 'agent@helpdesk.test', 'helpdesk-agent-1');
  leon = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const PROBES = /status of (401|409)/;
const bodyHas = text => `document.body.innerText.includes(${JSON.stringify(text)})`;
const get = async (cookie, path) => (await api(server.url, cookie, 'GET', path)).body;
const pause = ms => new Promise(resolve => setTimeout(resolve, ms));

async function fixture(subject) {
  const items = (await get(leon, `/api/tickets?pageSize=50&q=${encodeURIComponent(subject)}`)).items;
  const found = items.filter(t => t.subject === subject).sort((a, b) => a.id - b.id);
  assert.ok(found.length > 0, `the ticket ${subject}`);
  return found;
}

async function until(read, ok, what) {
  let value;
  for (let i = 0; i < 100; i++) {
    value = await read();
    if (ok(value)) return value;
    await pause(100);
  }
  return assert.fail(`${what}: ${JSON.stringify(value)}`);
}

// One key as a person types it, outside every field.
async function key(ch, { modifiers = 0, code = ch.toUpperCase().charCodeAt(0), blur = true } = {}) {
  if (blur) await page.evaluate('document.activeElement && document.activeElement !== document.body && document.activeElement.blur()');
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: ch, text: modifiers || ch.length > 1 ? undefined : ch, windowsVirtualKeyCode: code, modifiers });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: ch, windowsVirtualKeyCode: code, modifiers });
  await pause(80);
}

// Presses the control whose name starts with these words, with the mouse.
async function press(selector, words) {
  const find = `Array.from(document.querySelectorAll(${JSON.stringify(selector)})).find(e => (e.getAttribute('aria-label') || e.textContent).trim().startsWith(${JSON.stringify(words)}))`;
  await page.wait(`!!(${find})`, `the control ${words}`);
  await pause(300);
  await page.evaluate(`(() => { document.querySelectorAll('[data-tour]').forEach(e => e.removeAttribute('data-tour')); (${find}).setAttribute('data-tour', ''); })()`);
  await page.click('[data-tour]');
}

async function menuItem(text) {
  await page.wait(`Array.from(document.querySelectorAll('[role=menuitem]')).some(e => e.textContent.trim() === ${JSON.stringify(text)})`, `the menu item ${text}`);
  await pause(300);
  await page.click('[role=menuitem]', text);
}

// Through the search of the ticket list, as the tour says "open".
async function openTicket(subject) {
  await page.click('nav a[href="/tickets"]');
  await page.wait('!!document.querySelector("#tickets-search")', 'the ticket list');
  await page.text('#tickets-search', subject);
  await page.wait(`document.querySelectorAll("tbody tr").length > 0 && Array.from(document.querySelectorAll("tbody tr")).every(r => r.innerText.includes(${JSON.stringify(subject)}))`, `the rows of ${subject}`);
  await page.click('tbody tr a');
  await page.wait('/^\\/tickets\\/\\d+$/.test(location.pathname) && !!document.querySelector("[role=tab]")', `the ticket ${subject}`);
}

async function switchTo(name, email) {
  await press('button', 'User menu');
  await press('[role=menuitem]', `Switch demo user: ${name}`);
  await until(async () => page.evaluate('fetch("/api/session").then(r => r.json()).then(s => s.user && s.user.email)'), v => v === email, `signed in as ${name}`);
}

test('1. Ada signs in with her button and the dashboard opens on her own tickets', { timeout: 120000 }, async () => {
  await page.send('Page.navigate', { url: server.url });
  await page.wait('!!document.querySelector("#sign-in-submit")', 'the sign-in page');
  await page.click('button', 'Sign in as Ada Lindqvist (agent)');
  await page.wait('document.querySelector("h1")?.textContent.includes("Dashboard") && !document.querySelector("[aria-busy=true]")', 'the dashboard');
  const counts = await get(ada, '/api/dashboard/counts?scope=me');
  for (const title of ['Needs reply', 'at risk', 'Solved today', 'Due next']) assert.ok(await page.evaluate(bodyHas(title)), title);
  assert.ok(await page.evaluate(`document.querySelector("main").innerText.split(/\\s+/).includes("${counts.needsReply.count}")`), 'the number of tickets that need her reply');
  assert.deepEqual(await checkPage(page), []);
});

test('2. The inbox by keys: the urgent ticket first, a macro, send and solve, Undo, take next', { timeout: 150000 }, async () => {
  await key('g');
  await key('i');
  await page.wait('location.pathname.startsWith("/inbox") && !!document.getElementById("inbox-queue")', 'the inbox');
  const list = await get(ada, '/api/inbox?view=needsReply&pageSize=30');
  const top = list.items[0];
  assert.equal(top.subject, 'Charged twice for the November invoice');
  await page.wait(`document.getElementById("inbox-queue").innerText.includes("#${top.id}")`, 'the queue');
  await key('j');
  await page.wait(`location.search.includes("t=${top.id}") && !!document.getElementById("reply-body")`, 'the first ticket beside the queue');
  await key('m');
  await page.wait("Array.from(document.querySelectorAll('[role=menuitem]')).some(e => e.textContent.trim() === 'Refund issued')", 'the macros');
  await menuItem('Refund issued');
  const first = (await get(ada, `/api/tickets/${top.id}`)).ticket.customer.split(' ')[0];
  await page.wait(`document.getElementById("reply-body").value.includes(${JSON.stringify(first)})`, 'the first name in the reply');
  await page.evaluate('document.getElementById("reply-body").focus()');
  await key('Enter', { modifiers: 2, code: 13, blur: false });
  const solved = await until(() => get(ada, `/api/tickets/${top.id}`), d => d.ticket.status === 'solved', 'the reply is sent and the ticket solved');
  assert.ok(solved.messages.some(m => m.authorKind === 'agent' && !m.internal && m.body.includes(first)), 'the customer got the reply');
  await page.wait(`!location.search.includes("t=${top.id}")`, 'the queue moves on');
  await page.wait('Array.from(document.querySelectorAll("button")).some(b => b.textContent.trim() === "Undo")', 'Undo');
  const mine = (await get(ada, '/api/tickets?pageSize=1&assignee=me&status=new,open,pending')).total;
  await page.click('#inbox-take-next');
  await until(() => get(ada, '/api/tickets?pageSize=1&assignee=me&status=new,open,pending'), v => v.total === mine + 1, 'one more ticket is mine');
});

test('3. Two people on one ticket: Jonas replies, the customer writes, the draft survives', { timeout: 150000 }, async () => {
  await openTicket('Webhook signature check fails after key rotation');
  const id = Number(await page.evaluate('location.pathname.split("/").pop()'));
  await page.click('button', 'Demo');
  await menuItem('Simulate Jonas Moen replying here');
  await page.wait('document.getElementById("collision-banner")?.innerText.includes("Jonas Moen is replying")', 'the banner');
  const text = 'We rotated the key again. Please try once more.';
  await fill(page, 'Message', text);
  await page.wait('/Draft saved \\d/.test(document.body.innerText)', 'the draft is saved');
  await page.click('button', 'Demo');
  await menuItem('Simulate customer reply');
  await until(() => get(ada, `/api/tickets/${id}`), d => d.messages.at(-1).authorKind === 'customer' && /same problem/.test(d.messages.at(-1).body), 'the customer wrote');
  await page.evaluate('document.getElementById("reply-body").focus()');
  await key('Enter', { modifiers: 2, code: 13, blur: false });
  await page.wait('!!document.getElementById("activity-review") && !!document.getElementById("send-anyway")', 'the new message above the draft');
  assert.ok(!(await get(ada, `/api/tickets/${id}`)).messages.some(m => m.body === text), 'nothing was sent');
  await page.send('Page.reload');
  await page.wait(`document.getElementById("reply-body")?.value === ${JSON.stringify(text)}`, 'the draft after a reload');
});

test('4. A paused clock: waiting on the customer, then open again with a later due time', { timeout: 120000 }, async () => {
  await openTicket('SSO login loop for new employees');
  const id = Number(await page.evaluate('location.pathname.split("/").pop()'));
  assert.ok(await page.evaluate('/Paused/.test(document.body.innerText)'), 'the chip says Paused');
  await page.click('[role=tab]', 'SLA');
  await page.wait('/Paused/.test(document.querySelector("[role=tabpanel]:not([hidden])").innerText)', 'the SLA tab');
  const held = (await get(ada, `/api/tickets/${id}`)).ticket;
  assert.equal(held.sla.state, 'paused');
  await press('main button', 'Reopen');
  const open = await until(() => get(ada, `/api/tickets/${id}`), d => d.ticket.status === 'open', 'the ticket is open');
  assert.notEqual(open.ticket.sla.state, 'paused');
  assert.ok(open.ticket.resolutionDueAt > held.resolutionDueAt, 'the due time moved by the time it waited');
  await page.wait('!/Paused: /.test(document.querySelector("main").innerText)', 'the clock runs on the page');
});

test('5. The simulated assistant: approve two proposals, reject the reply with a reason', { timeout: 150000 }, async () => {
  await switchTo('Leon Berg', 'lead@helpdesk.test');
  const made = await api(server.url, leon, 'POST', '/api/tickets', { subject: 'Charged twice this month', body: 'My card was charged twice for the invoice.', priority: 'normal', channel: 'email', customerId: 5, queueId: 2 });
  const id = made.body.ticket.id;
  await openTicket('Charged twice this month');
  await press('[role=tab], [role=radio], label, a', 'Assistant');
  await page.wait('!!document.querySelector("#assist-generate")', 'the assistant');
  assert.ok(await page.evaluate(bodyHas('Simulated assistant')), 'it says that it is simulated');
  await page.click('#assist-generate');
  await page.wait('!!document.querySelector("#assist-review article")', 'the proposals');
  const kinds = (await get(leon, `/api/tickets/${id}/suggestions`)).items.map(s => s.kind);
  assert.ok(kinds.length >= 3 && kinds.includes('reply') && kinds.includes('queue'), kinds.join());
  const count = await page.evaluate('document.querySelectorAll("#assist-review article").length');
  await page.click('#assist-review article:nth-of-type(1) label:nth-of-type(1) input');
  await page.click('#assist-review article:nth-of-type(2) label:nth-of-type(1) input');
  for (let i = 3; i <= count; i++) {
    await page.click(`#assist-review article:nth-of-type(${i}) label:nth-of-type(2) input`);
    await page.text(`#assist-review-proposal-${i}-reason`, 'I write this one myself');
  }
  await press('#assist-review button', 'Save review decisions');
  await page.wait('!!document.querySelector("#assist-saved")', 'the decisions are saved');
  const decided = (await get(leon, `/api/tickets/${id}/suggestions`)).items;
  assert.equal(decided.filter(s => s.approved === true).length, 2);
  assert.equal(decided.filter(s => s.approved === false).length, count - 2);
});

test('6. One duplicate is merged, and one problem solves its incidents', { timeout: 180000 }, async () => {
  const pair = await fixture('Cannot download the October export');
  const [older, newer] = pair.sort((a, b) => a.createdAt - b.createdAt);
  await page.click('nav a[href="/tickets"]');
  await page.text('#tickets-search', 'Cannot download the October export');
  await page.wait(`!!document.querySelector('tbody a[href="/tickets/${newer.id}"]') && document.querySelectorAll("tbody tr").length < 10`, 'the pair');
  await page.click(`tbody a[href="/tickets/${newer.id}"]`);
  await page.wait('!!document.querySelector("#duplicate-hint")', 'the duplicate hint');
  assert.ok(await page.evaluate(`document.querySelector("#duplicate-hint").innerText.includes("#${older.id}, 25 min earlier")`));
  await page.click('#duplicate-merge-link');
  await page.wait('!!document.querySelector("#merge-compare-table")', 'the two side by side');
  await page.click('#merge-button');
  await page.wait('!!document.querySelector("[role=alertdialog] input, [role=dialog] input")', 'the confirmation');
  await page.text('[role=alertdialog] input, [role=dialog] input', String(older.id));
  await page.click('[role=alertdialog] button, [role=dialog] button', 'Merge');
  await page.wait(`location.pathname === "/tickets/${older.id}"`, 'the ticket that is left');
  assert.equal((await get(leon, `/api/tickets/${newer.id}`)).ticket.mergedIntoId, older.id);

  await openTicket('Webhook deliveries delayed');
  const id = Number(await page.evaluate('location.pathname.split("/").pop()'));
  const count = (await get(leon, `/api/tickets/${id}`)).incidentCount;
  assert.ok(count >= 3, `incidents: ${count}`);
  await page.click('[role=tab]', 'Related');
  await page.wait('!!document.querySelector("#solve-incidents-button")', 'the incidents');
  await page.click('#solve-incidents-button');
  await page.wait('!!document.querySelector("[role=alertdialog]")', 'the question');
  await page.click('[role=alertdialog] button', `Solve ${count} incidents`);
  await until(() => get(leon, `/api/tickets/${id}`), d => d.incidentCount === 0, 'the incidents are solved');
});

test('7. Leon: the breached tickets assigned round robin, the run log, and a rule that counts its matches', { timeout: 180000 }, async () => {
  await page.click('nav a[href="/tickets"]');
  await page.wait('document.querySelectorAll("tbody tr").length > 0', 'the list');
  await press('button', 'Saved views');
  await press('[id^=tickets-views-item]', 'Breached SLA');
  const breached = (await get(leon, '/api/tickets?pageSize=1&sla=breached')).total;
  await page.wait(`location.search.includes("view=") && new RegExp("\\\\bof\\\\s+${breached}\\\\b").test(document.querySelector("main").innerText)`, 'the view and its number');
  await page.click('thead input[type=checkbox]');
  await page.wait('!!document.querySelector("#bulk-menu-trigger")', 'rows selected');
  await page.click('#bulk-menu-trigger');
  await menuItem('Assign round robin');
  await page.wait('!!document.querySelector("#bulk-result-summary") || !!document.querySelector("[role=alertdialog]")', 'the preview or the result');
  await page.click('#bulk-result-close');
  const page1 = (await get(leon, '/api/tickets?pageSize=25&sla=breached&sort=due&dir=asc')).items;
  assert.ok(page1.every(t => t.assigneeId), 'every ticket of the page has a person');

  await page.click('nav a[href="/automations"]');
  await page.wait('!!document.querySelector(\'a[href="/automations/runs"]\')', 'the automations');
  await page.click('a[href="/automations/runs"]');
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'the run log');
  await page.click('nav a[href="/automations"]');
  await press('[role=tab], [role=radio], label', 'Time-based');
  await page.wait(bodyHas('Pending 72 hours: remind'), 'the rules by time');
  await page.evaluate(`Array.from(document.querySelectorAll('main li')).find(e => e.innerText.includes('Pending 72 hours: remind')).querySelector('a').setAttribute('data-rule', '')`);
  await page.click('a[data-rule]');
  await page.wait('!!document.querySelector("#automation-next")', 'the rule');
  await page.click('#automation-next');
  await page.wait('/\\d+\\s+match/.test(document.querySelector("#automation-form-body").innerText)', 'how many tickets it matches now');
});

test('8. A bar of the report opens its tickets; then Norwegian, dark, and a ticket on paper', { timeout: 180000 }, async () => {
  await page.click('nav a[href="/reports/sla"]');
  await page.wait('!!document.querySelector("#chart-sla-report button") && !!document.querySelector("#sla-table")', 'the report');
  await page.evaluate(`Array.from(document.querySelectorAll('#chart-sla-report button')).find(x => /Technical/.test((x.getAttribute('aria-label') || '') + x.textContent)).click()`);
  await page.wait('location.pathname === "/tickets"', 'the tickets behind the bar');
  await press('button', 'User menu');
  await press('[role=menuitem]', 'Settings');
  await page.wait('!!document.querySelector("[role=tab]")', 'the settings');
  await page.click('[role=tab]', 'Appearance');
  await page.click('label', 'Norsk bokmål');
  await page.wait('document.querySelector("h1")?.textContent.includes("Innstillinger")', 'Norwegian');
  await page.click('label', 'Mørkt');
  await until(() => get(leon, '/api/session'), s => s.preferences.mode === 'dark' && s.preferences.locale === 'nb', 'kept on the server');
  await page.click('nav a[href="/tickets"]');
  await page.wait('document.querySelectorAll("tbody tr a").length > 0', 'the list');
  await page.click('tbody tr a');
  await page.wait('!!document.querySelector("a[href^=\'/print/ticket/\']")', 'the print link');
  await page.send('Page.navigate', { url: server.url + await page.evaluate('document.querySelector("a[href^=\'/print/ticket/\']").getAttribute("href")') });
  await page.wait('document.querySelector("#print-now")?.textContent.includes("Skriv ut")', 'the page to print');
  assert.deepEqual(problems(page, PROBES), []);
});
