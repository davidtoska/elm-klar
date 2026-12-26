import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, problems, checkPage } from './server.mjs';

// S18: the inbox (screen 3, F2). Triage by keys (J1), Take next (J2), the inbox half of
// the draft (J20), narrow (C14), Norwegian and dark (N1) and the demo walk, steps 2-4 (D1).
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

const ADA = { email: 'agent@helpdesk.test', password: 'helpdesk-agent-1', name: 'Ada Lindqvist' };
const PROBE_401 = /status of 401/;

async function open(route) {
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait('location.origin === ' + JSON.stringify(new URL(server.url).origin) + ' && document.readyState === "complete"', 'the page to load');
}

// Ada, signed in at `route` (an earlier case's session is kept).
async function asAda(route) {
  await open(route);
  await page.wait('document.querySelector("#sign-in-submit") || document.querySelector("h1")', 'the sign-in page or a page');
  if (await page.evaluate('!!document.querySelector("#sign-in-submit")')) {
    await fill(page, 'Email', ADA.email);
    await fill(page, 'Password', ADA.password);
    await page.click('#sign-in-submit');
  }
  await page.wait(`!document.querySelector("#sign-in-submit") && document.body.innerText.includes(${JSON.stringify(ADA.name)})`, 'Ada signed in');
}

// One key as a person types it: keyDown with its text, then keyUp.
async function type(ch, modifiers = 0) {
  const code = ch.length === 1 ? ch.toUpperCase().charCodeAt(0) : 0;
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: ch, text: modifiers || ch.length !== 1 ? undefined : ch, windowsVirtualKeyCode: code, modifiers });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: ch, windowsVirtualKeyCode: code, modifiers });
  await new Promise(resolve => setTimeout(resolve, 60));
}

const selected = () => page.evaluate('Number(new URLSearchParams(location.search).get("t")) || null');
const rows = 'document.querySelectorAll("#inbox-queue [aria-keyshortcuts], #inbox-queue li button, #inbox-queue [role=option]").length';

async function inbox(cookie, view = 'needsReply') {
  return (await api(server.url, cookie, 'GET', `/api/inbox?view=${view}&pageSize=30`)).body;
}

async function ticket(cookie, id) {
  return (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body;
}

async function until(read, ok, what) {
  let value;
  for (let i = 0; i < 100; i++) {
    value = await read();
    if (ok(value)) return value;
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  assert.fail(`${what}: ${JSON.stringify(value)}`);
}

// Customers write on some of Ada's tickets (the demo route), so Needs reply has rows to work.
async function customersWrite(cookie, count) {
  const lead = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const waiting = (await inbox(cookie, 'mine')).items.filter(i => i.awaiting !== 'agent' && i.status !== 'new' && !/SSO login loop|Webhook signature/.test(i.subject)).slice(0, count);
  // Take next hands Ada unanswered tickets too: a ticket with only the customer's message waits for her.
  for (let i = 0; i < count; i++) assert.equal((await api(server.url, cookie, 'POST', '/api/inbox/next', {})).status, 200);
  for (const t of waiting) {
    const answer = await api(server.url, lead, 'POST', '/api/demo/customer-reply', { ticketId: t.id });
    assert.equal(answer.status, 200, JSON.stringify(answer.body));
  }
}

async function blur() {
  await page.evaluate('document.activeElement && document.activeElement.blur()');
}

test('J1b A key pressed while the ticket is on its way: n opens the note box of the ticket that arrives', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, ADA.email, ADA.password);
  const rows = (await inbox(cookie, 'unassigned')).items;
  assert.ok(rows.length >= 2, 'two tickets to move between');
  await asAda('/inbox/unassigned');
  await page.wait(`document.getElementById("inbox-queue")?.innerText.includes(${JSON.stringify('#' + rows[0].id)})`, 'the first row');
  // Hold every ticket answer back for a second, so the key is pressed before the ticket is here.
  await page.evaluate(`(() => { const send = XMLHttpRequest.prototype.send, open = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function (m, u) { this.slow = m === 'GET' && /\\/api\\/tickets\\/\\d+$/.test(u); return open.apply(this, arguments); };
    XMLHttpRequest.prototype.send = function (b) { if (this.slow) setTimeout(() => send.call(this, b), 1000); else send.call(this, b); }; })()`);
  await blur();
  await type('j');
  await until(selected, v => v === rows[0].id, 'j selects the first row');
  assert.ok(!(await page.evaluate('!!document.getElementById("reply-body")')), 'the ticket is not here yet');
  await type('n');
  await page.wait('document.activeElement?.id === "reply-body"', 'the focus in the box when the ticket is here');
  const mode = await page.evaluate('(() => { const on = Array.from(document.querySelectorAll("input[type=radio]:checked, [role=radio][aria-checked=true], button[aria-pressed=true]")).map(e => (e.closest("label") || e.labels?.[0] || e).innerText.trim()); return on.find(t => ["Public reply", "Internal note"].includes(t)) || on.join("|"); })()');
  assert.equal(mode, 'Internal note', 'a note, not a public reply');
  await blur();
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('J1 Triage by keys: j moves one row, r and typing fire no single key, Ctrl+Enter sends and the next ticket is selected; s solves with Undo', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, ADA.email, ADA.password);
  await customersWrite(cookie, 4);
  const list = await inbox(cookie);
  assert.ok(list.items.length >= 2, `Ada has tickets that need a reply (${list.items.length})`);
  await asAda('/inbox');
  await page.wait('document.querySelector("h1")?.textContent.includes("Inbox")', 'the Inbox heading');
  await page.wait(`document.getElementById("inbox-queue")?.innerText.includes(${JSON.stringify('#' + list.items[0].id)})`, 'the first row');
  await blur();
  await type('j');
  await until(selected, v => v === list.items[0].id, 'j selects the first row');
  await page.wait('!!document.getElementById("reply-body")', 'the reply box in the detail pane');
  await blur();
  await type('j');
  await until(selected, v => v === list.items[1].id, 'one j moves one row');
  await type('k');
  await until(selected, v => v === list.items[0].id, 'k moves back one row');
  const first = list.items[0];

  // r puts the focus in the reply box; single keys typed there are text, not shortcuts.
  await page.wait(`document.querySelector("#inbox-ticket-region, #composer") && document.body.innerText.includes(${JSON.stringify(first.subject)})`, 'the selected ticket in the pane');
  await blur();
  await type('r');
  await page.wait('document.activeElement?.id === "reply-body"', 'the focus in the reply box');
  for (const ch of 'sjxa') await type(ch);
  assert.equal(await selected(), first.id, 'no single key moved the selection while typing');
  assert.equal(await page.evaluate('document.getElementById("reply-body").value'), 'sjxa', 'the keys went into the reply');
  const untouched = (await ticket(cookie, first.id)).ticket;
  assert.equal(untouched.status, first.status, 'no single key changed the ticket while typing');
  assert.equal(untouched.assigneeId, first.assigneeId);
  await page.evaluate('(() => { const r = document.getElementById("reply-body"); r.focus(); r.select(); })()');
  const text = `J1 reply ${Date.now()}`;
  await page.send('Input.insertText', { text });
  await type('Enter', 2);
  await until(async () => (await ticket(cookie, first.id)).messages.some(m => m.body === text), v => v, 'the reply stored');
  await until(selected, v => v !== null && v !== first.id, 'the next ticket selected after sending');
  await page.wait('document.body.innerText.includes("reply sent")', 'the toast names the reply');

  // s solves the selected ticket (one with a contact reason); the toast's Undo puts it back.
  const fresh = await inbox(cookie, "mine");
  const solvable = fresh.items.find(i => i.topicId !== null && i.status !== "new");
  assert.ok(solvable, 'a ticket with a contact reason');
  await open(`/inbox/mine?t=${solvable.id}`);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(solvable.subject)}) && !!document.getElementById("reply-body")`, 'the ticket in the pane');
  await blur();
  await type('s');
  await until(async () => (await ticket(cookie, solvable.id)).ticket.status, v => v === 'solved', 's solves in the API');
  await until(selected, v => v !== solvable.id, 'the next ticket selected after solving');
  await page.wait('Array.from(document.querySelectorAll("button")).some(b => b.textContent.trim() === "Undo")', 'the Undo toast');
  await page.evaluate('Array.from(document.querySelectorAll("button")).find(b => b.textContent.trim() === "Undo").click()');
  await until(async () => (await ticket(cookie, solvable.id)).ticket.status, v => v === solvable.status, 'Undo restores the status');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, PROBE_401), []);
});

test('J3 Keys l and u: l in the inbox puts the focus in the tags field; u on the ticket page unassigns', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, ADA.email, ADA.password);
  const list = await inbox(cookie, 'mine');
  assert.ok(list.items.length >= 1, 'Ada has a ticket');
  const mine = list.items[0];
  await asAda('/inbox/mine?t=' + mine.id);
  await page.wait('!!document.getElementById("reply-body")', 'the pane');
  await blur();
  await type('l');
  await page.wait('/tags/i.test(document.activeElement?.id || "") || /tags/i.test(document.activeElement?.closest("[id]")?.id || "")', 'the focus in the tags field');
  await blur();
  await open('/tickets/' + mine.id);
  await page.wait('!!document.getElementById("reply-body")', 'the ticket page');
  await blur();
  await type('u');
  await until(async () => (await ticket(cookie, mine.id)).ticket.assigneeId, v => v === null, 'u unassigns on the ticket page');
  await blur();
  await type('a');
  await until(async () => (await ticket(cookie, mine.id)).ticket.assigneeId, v => v !== null, 'a assigns on the ticket page');
  assert.deepEqual(await checkPage(page), []);
});

test('J2 Take next: the page and another session press Take next at once; they get different tickets', { timeout: 90000 }, async () => {
  page.errors.length = 0;
  const other = await sessionCookie(server.url, ADA.email, ADA.password);
  await asAda('/inbox/unassigned');
  await page.wait('document.querySelector("h1")?.textContent.includes("Inbox")', 'the inbox');
  await blur();
  const [, answer] = await Promise.all([type('x'), api(server.url, other, 'POST', '/api/inbox/next', {})]);
  assert.equal(answer.status, 200);
  await page.wait('location.pathname === "/inbox/mine" && new URLSearchParams(location.search).has("t")', 'the taken ticket in Mine');
  const mine = await selected();
  const theirs = answer.body.ticket?.id;
  assert.ok(mine && theirs, `both got a ticket (${mine}, ${theirs})`);
  assert.notEqual(mine, theirs, 'two presses never get the same ticket');
  const me = (await api(server.url, other, 'GET', '/api/session')).body.user.id;
  for (const id of [mine, theirs]) assert.equal((await ticket(other, id)).ticket.assigneeId, me);
  await page.wait('document.body.innerText.includes("is yours now")', 'the toast');
});

test('J20 Draft, inbox half: a reply typed in the inbox is kept as a draft and the row says Draft', { timeout: 90000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, ADA.email, ADA.password);
  const target = (await inbox(cookie, 'mine')).items.find(i => !i.hasDraft);
  await asAda(`/inbox/mine?t=${target.id}`);
  await page.wait('!!document.getElementById("reply-body")', 'the reply box');
  const text = `J20 inbox ${Date.now()}`;
  await fill(page, 'Message', text);
  await page.wait('/Draft saved \\d/.test(document.body.innerText)', 'Draft saved');
  await open(`/inbox/mine?t=${target.id}`);
  await page.wait(`document.getElementById("reply-body")?.value === ${JSON.stringify(text)}`, 'the draft after the reload');
  await page.wait(`Array.from(document.querySelectorAll("#inbox-queue *")).some(e => e.children.length === 0 && e.textContent.includes("Draft") && e.closest("#inbox-queue"))`, 'the row says Draft');
  assert.ok((await inbox(cookie, 'mine')).items.find(i => i.id === target.id).hasDraft, 'the API says the row has a draft');
});

test('C14 Narrow: 390 x 844, no sideways scroll on five routes, the navigation opens, a reply is sent from the inbox', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, ADA.email, ADA.password);
  await asAda('/');
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
  try {
    const bad = [];
    for (const [path, heading] of [['/', 'Dashboard'], ['/inbox', 'Inbox'], ['/tickets', 'Tickets'], ['/customers', 'Customers'], ['/settings', 'Settings']]) {
      await open(path);
      await page.wait(`document.querySelector("h1")?.textContent.includes(${JSON.stringify(heading)})`, heading);
      await page.wait('!/Loading|Laster/.test(document.body.innerText)', `${path} loaded`);
      const wide = await page.evaluate('document.documentElement.scrollWidth - document.documentElement.clientWidth');
      if (wide > 1) bad.push(`${path}: ${wide}px too wide`);
    }
    assert.deepEqual(bad, []);
    const menu = `Array.from(document.querySelectorAll('button')).find(e => e.getBoundingClientRect().width > 0 && /menu|navigation|meny|navigasjon/i.test(e.getAttribute('aria-label') || ''))`;
    await page.wait(`!!${menu}`, 'the navigation button');
    await page.evaluate(`(${menu}).click()`);
    await page.wait(`Array.from(document.querySelectorAll('a[href="/customers"]')).some(a => a.getBoundingClientRect().width > 0)`, 'the navigation open');
    const target = (await inbox(cookie, 'mine')).items[0];
    await open(`/inbox/mine?t=${target.id}`);
    // At this width the queue shows the list or the ticket: the row opens the ticket.
    await page.wait(`!!document.getElementById('inbox-queue-item-${target.id}')`, 'the row of the ticket');
    await page.click(`#inbox-queue-item-${target.id}`);
    await page.wait('document.getElementById("reply-body")?.getClientRects().length > 0', 'the reply box at 390 px');
    // The ticket that opens takes the focus; typing starts after that, as it does for a person.
    await page.wait('document.activeElement?.id === "inbox-queue-detail"', 'the focus on the ticket');
    const text = `C14 narrow ${Date.now()}`;
    await fill(page, 'Message', text);
    await type('Enter', 2);
    await until(async () => (await ticket(cookie, target.id)).messages.some(m => m.body === text), v => v, 'the narrow reply stored');
  } finally {
    await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
  }
});

test('N1 Norwegian and dark: the inbox by its Norwegian names; j and p set pending, with Angre', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, ADA.email, ADA.password);
  await api(server.url, cookie, 'PUT', '/api/preferences', { locale: 'nb', mode: 'dark', density: 'normal' });
  try {
    await asAda('/');
    await page.evaluate('localStorage.clear()');
    await open('/inbox/mine');
    await page.wait('document.querySelector("h1")?.textContent.includes("Innboks")', 'the Norwegian heading');
    await page.wait('document.body.innerText.includes("Trenger svar") && document.body.innerText.includes("Utsatt")', 'the tabs in Norwegian');
    const list = await inbox(cookie, 'mine');
    const open1 = list.items.find(i => i.status === 'open');
    assert.ok(open1, 'an open ticket of Ada');
    await open(`/inbox/mine?t=${open1.id}`);
    await page.wait('!!document.getElementById("reply-body")', 'the pane');
    await blur();
    await type('p');
    await until(async () => (await ticket(cookie, open1.id)).ticket.status, v => v === 'pending', 'p sets pending');
    await page.wait('Array.from(document.querySelectorAll("button")).some(b => b.textContent.trim() === "Angre")', 'the toast with Angre');
    const dark = `(() => { let e = document.querySelector("main") || document.body; while (e) { const c = getComputedStyle(e).backgroundColor.match(/[\\d.]+/g)?.map(Number) || [255,255,255,0];
      if ((c[3] ?? 1) > 0) return (c[0] + c[1] + c[2]) / 3 < 100; e = e.parentElement; } return false; })()`;
    await page.wait(dark, 'a dark page');
    assert.deepEqual(await checkPage(page), []);
  } finally {
    await api(server.url, cookie, 'PUT', '/api/preferences', { locale: 'en', mode: 'light', density: 'normal' });
    await page.evaluate('localStorage.clear()');
  }
});

test('D1 Demo walk, steps 2-4: g i opens Needs reply, j and k move, m opens the macros; the webhook fixture names Jonas; the SSO fixture is paused', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, ADA.email, ADA.password);
  await asAda('/');
  await page.wait('document.querySelector("h1")?.textContent.includes("Dashboard")', 'the dashboard');
  await blur();
  await type('g');
  await type('i');
  await page.wait('location.pathname === "/inbox" && document.querySelector("h1")?.textContent.includes("Inbox")', 'g i opens the inbox');
  const list = await inbox(cookie);
  await page.wait(`document.getElementById("inbox-queue")?.innerText.includes(${JSON.stringify('#' + list.items[0].id)})`, 'the most urgent ticket first');
  await blur();
  await type('j');
  await until(selected, v => v === list.items[0].id, 'j selects the top ticket');
  await page.wait('!!document.getElementById("reply-body")', 'the pane');
  await blur();
  await type('m');
  await page.wait("Array.from(document.querySelectorAll('[role=menuitem]')).some(e => e.textContent.trim() === 'Refund issued')", 'm opens the macro picker');
  await type('Escape');

  // Step 3: the webhook fixture, with Jonas replying (the demo route the menu entry calls).
  const lead = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const webhook = (await api(server.url, lead, 'GET', `/api/tickets?pageSize=5&q=${encodeURIComponent('Webhook signature check fails')}`)).body.items[0];
  assert.ok(webhook, 'the webhook fixture');
  await open(`/tickets/${webhook.id}`);
  await page.wait('!!document.getElementById("reply-body")', 'the webhook ticket');
  const jonas = (await api(server.url, lead, 'GET', '/api/users?pageSize=100')).body.items.find(u => u.name === 'Jonas Moen');
  assert.ok(jonas, 'Jonas Moen');
  const demo = await api(server.url, cookie, 'POST', '/api/demo/presence', { ticketId: webhook.id, userId: jonas.id, mode: 'replying' });
  assert.equal(demo.status, 200, JSON.stringify(demo.body));
  await page.wait('document.getElementById("collision-banner")?.innerText.includes("Jonas Moen is replying")', 'the banner naming Jonas');

  // Step 4: the SSO fixture is pending on the customer: the chip says the clock is paused.
  const sso = (await api(server.url, lead, 'GET', `/api/tickets?pageSize=5&q=${encodeURIComponent('SSO login loop')}`)).body.items[0];
  assert.ok(sso, 'the SSO fixture');
  await open(`/tickets/${sso.id}`);
  await page.wait('/Paused/.test(document.body.innerText)', 'the SLA chip says Paused');
  assert.deepEqual(problems(page, PROBE_401), []);
});
