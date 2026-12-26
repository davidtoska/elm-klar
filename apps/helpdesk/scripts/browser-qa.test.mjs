import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, api, sessionCookie, checkPage, fill } from './server.mjs';

// What two testers found when they used the app in every role (helpdesk-1-* and helpdesk-2-*).
// The rules of the server have their cases in Go; here is what a person sees and where the
// focus goes.
let server;
let page;
let dir;
const file = {};

before(async () => {
  dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-helpdesk-qa-'));
  for (const name of ['good.csv', 'bad.exe']) { file[name] = path.join(dir, name); fs.writeFileSync(file[name], 'a,b\n1,2\n'); }
  server = await startApp();
  page = await browser({ waitMs: 30000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
  fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
});

const CLOSED = JSON.stringify({ type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field: 'status', operator: 'is', values: ['closed'] }] });

const PEOPLE = {
  jonas: ['agent2@helpdesk.test', 'helpdesk-agent-2'],
};

async function openAs(who, route, locale = 'en') {
  const [email, password] = PEOPLE[who] ?? [`${who}@helpdesk.test`, `helpdesk-${who}-1`];
  const cookie = await sessionCookie(server.url, email, password);
  assert.ok((await api(server.url, cookie, 'PUT', '/api/preferences', { locale, mode: 'light', density: 'normal' })).status < 300);
  const [name, value] = cookie.split('=');
  await page.send('Network.clearBrowserCookies');
  await page.send('Network.setCookie', { name, value, url: server.url });
  await open(route);
  return cookie;
}

async function open(route) {
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait(`location.origin === ${JSON.stringify(new URL(server.url).origin)} && document.readyState === "complete" && !!document.querySelector("h1")`, 'the page');
}

const text = selector => page.evaluate(`document.querySelector(${JSON.stringify(selector)})?.innerText || ''`);
const has = (words, selector = 'body') => page.wait(`(document.querySelector(${JSON.stringify(selector)})?.innerText || '').includes(${JSON.stringify(words)})`, `${words} in ${selector}`);
const focused = (id, what) => page.wait(`document.activeElement?.id === ${JSON.stringify(id)}`, what);
const option = words => `Array.from(document.querySelectorAll('[role=option]')).find(o => o.innerText.trim().startsWith(${JSON.stringify(words)}))`;
const control = label => `(() => { const l = Array.from(document.querySelectorAll('label')).find(x => x.textContent.trim().startsWith(${JSON.stringify(label)})); return l && (l.control || document.getElementById(l.htmlFor)); })()`;
const options = () => page.evaluate('Array.from(document.querySelectorAll("[role=option]")).map(o => o.innerText.trim().split("\\n")[0])');

async function choose(label, words) {
  await page.wait(`!!${control(label)}`, label);
  await page.evaluate(`(() => { const c = ${control(label)}; c.focus(); c.click(); })()`);
  // Found and pressed in one step: the list is drawn again when its answer comes.
  await page.wait(`(o => !!o && (o.click(), true))(${words ? option(words) : 'document.querySelector("[role=option]")'})`, words ?? 'the choices');
  // The list closes and gives the focus back to its field a frame later. A click on the next field before
  // that, which no hand is fast enough for, would have its list closed by that focus.
  await page.wait('!document.querySelector("[role=option]")', 'the list is closed');
  await page.evaluate('new Promise(done => requestAnimationFrame(() => requestAnimationFrame(() => done(true))))');
}

async function makeTicket(cookie, subject, more = {}) {
  const made = await api(server.url, cookie, 'POST', '/api/tickets', { subject, body: 'Something is wrong.', priority: 'normal', channel: 'email', customerId: 2, queueId: 1, tags: [], ...more });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  return made.body.ticket.id;
}

test('helpdesk-1-1: a good file chosen with a refused one goes with the reply and the new ticket', { timeout: 120000 }, async () => {
  const cookie = await openAs('agent', '/');
  const id = await makeTicket(cookie, 'Mixed files');
  await open(`/tickets/${id}`);
  await page.click('#reply-body');
  await page.send('Input.insertText', { text: 'Here is the export.' });
  await page.click('#attach-files');
  await page.setFileInputFiles('#composer input[type=file]', [file['good.csv'], file['bad.exe']]);
  // The library adds the good file by itself and leaves the refused one with its reason.
  await has('File type not allowed', '#composer');
  await page.wait('!!document.querySelector("#composer button[id$=-remove]") && /completed|uploaded|complete/i.test(document.querySelector("#reply-files").innerText)', 'the upload of the good file');
  await page.evaluate('document.querySelector("#reply-body").focus()');
  await page.key('Enter', 2);
  await page.wait('document.querySelector("#reply-body").value === ""', 'the reply is sent');
  assert.deepEqual((await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.messages.at(-1).attachments.map(f => f.name), ['good.csv']);

  await open('/tickets/new');
  await choose('Customer');
  await fill(page, 'Subject', 'Mixed files again');
  await choose('Channel', 'Email');
  await choose('Priority', 'Normal');
  await choose('Queue', 'Billing');
  await fill(page, 'Description', 'See the file.');
  await page.setFileInputFiles('#new-ticket-form input[type=file]', [file['good.csv'], file['bad.exe']]);
  await has('good.csv', '#new-ticket-form');
  await page.wait('/completed|uploaded|complete/i.test(document.querySelector("#new-ticket-form").innerText)', 'the upload of the good file');
  await page.click('#new-ticket-submit');
  await page.wait('/^\\/tickets\\/\\d+$/.test(location.pathname)', 'the new ticket');
  const created = await page.evaluate('location.pathname.split("/").pop()');
  assert.deepEqual((await api(server.url, cookie, 'GET', `/api/tickets/${created}`)).body.messages[0].attachments.map(f => f.name), ['good.csv']);
});

test('helpdesk-1-2: the article in a reply has an address the customer can open, in the language of the article', { timeout: 120000 }, async () => {
  const cookie = await openAs('agent', '/tickets/1');
  await page.wait('!!document.querySelector("#article-picker-trigger")', 'the article button');
  await page.click('#article-picker-trigger');
  await page.wait('!!document.querySelector("#article-choice")', 'the picker');
  await page.evaluate('document.querySelector("#article-choice").click()');
  await page.wait('!!document.querySelector("[role=option]")', 'the articles');
  await page.evaluate('document.querySelector("[role=option]").click()');
  await page.wait('/\\]\\(http[^)]*\\/help\\/[^)]+\\)/.test(document.querySelector("#reply-body").value)', 'the public address in the reply');
  const [, title, address] = /\[([^\]]+)\]\(([^)]+)\)/.exec(await page.evaluate('document.querySelector("#reply-body").value'));
  // What an assistant's proposal says is all in the customer's language (Sigrid writes Norwegian).
  const proposed = (await api(server.url, cookie, 'POST', '/api/tickets/1/assist', {})).body;
  const reply = JSON.stringify(proposed);
  assert.ok(!reply.includes('This article may help'), reply.slice(0, 2000));
  assert.ok(!/\(\/kb\/\d+\)/.test(reply), 'no address inside the helpdesk');
  // The customer has no session.
  await page.send('Network.clearBrowserCookies');
  await page.send('Page.navigate', { url: server.url + new URL(address).pathname });
  await has(title, '#help-article h1');
  assert.equal(await page.evaluate('document.querySelectorAll("#sign-in-submit, nav").length'), 0, 'no sign-in and no menu');
  assert.deepEqual(await checkPage(page), []);
  await page.send('Page.navigate', { url: server.url + '/help/no-such-article' });
  await page.wait('!document.querySelector("#help-article [aria-busy=true]") && document.querySelectorAll("h1").length === 1 && location.pathname === "/help/no-such-article" && document.body.innerText.length > 40', 'the page that says it is not there');
  assert.ok(!(await text('body')).includes('notFound'), 'no code');
});

test('helpdesk-1-3 and 2-15: the focus stays where the person works, and r and n reach the reply box', { timeout: 150000 }, async () => {
  const cookie = await openAs('lead', '/');
  const id = await makeTicket(cookie, 'Focus stays');
  await open(`/tickets/${id}`);
  await page.wait(`${control('Priority')}?.innerText.includes('Normal')`, 'the priority');
  const priority = await page.evaluate(`${control('Priority')}.id`);
  await page.evaluate(`${control('Priority')}.focus()`);
  await page.key('ArrowDown');
  await page.wait(`!!${option('High')}`, 'the priorities');
  await page.evaluate(`${option('High')}.click()`);
  await has('Change saved');
  await page.wait(`${control('Priority')}.innerText.includes('High')`, 'the new priority');
  await focused(priority, 'the focus on Priority');

  // Tags: several in one go, with the list open all the time.
  await page.evaluate(`(() => { const c = ${control('Tags')}; c.focus(); c.click(); })()`);
  for (const tag of ['bug', 'outage', 'vip']) {
    await page.wait(`!!${option(tag)}`, `${tag} in the open list`);
    await page.evaluate(`${option(tag)}.click()`);
    await page.wait(`${option(tag)}?.getAttribute('aria-selected') === 'true'`, `${tag} chosen`);
  }
  for (let i = 0; ; i++) {
    const tags = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.ticket.tags.map(t => t.name);
    if (['bug', 'outage', 'vip'].every(t => tags.includes(t))) break;
    assert.ok(i < 50, `all three are saved: ${tags}`);
    await new Promise(done => setTimeout(done, 100));
  }
  await page.wait(`!!${option('refund')}`, 'the list is still open');
  assert.notEqual(await page.evaluate('document.activeElement.tagName'), 'BODY');
  await page.key('Escape');

  // r and n go to the reply box, as in the inbox.
  await page.evaluate('document.activeElement.blur()');
  await page.key('r');
  await focused('reply-body', 'r: the focus in the reply');
  await page.evaluate('document.activeElement.blur()');
  await page.key('n');
  await focused('reply-body', 'n: the focus in the note');
  assert.equal(await page.evaluate('Array.from(document.querySelectorAll("#composer [aria-checked=true], #composer [aria-pressed=true], #composer input:checked")).length > 0'), true);

  await open('/tickets/new');
  await choose('Customer');
  await fill(page, 'Subject', 'First of two');
  await choose('Channel', 'Email');
  await choose('Priority', 'Normal');
  await choose('Queue', 'Billing');
  await fill(page, 'Description', 'One.');
  await page.click('#new-ticket-another');
  await page.wait(`${control('Subject')}.value === '' && document.activeElement === ${control('Subject')}`, 'the empty form with the focus in Subject');
});

test('helpdesk-1-3: after the last reply of the inbox the focus is on Take next', { timeout: 90000 }, async () => {
  const cookie = await openAs('agent', '/inbox');
  const { total } = (await api(server.url, cookie, 'GET', '/api/inbox?view=needsReply')).body;
  assert.ok(total >= 1);
  for (let left = total; left > 0; left--) {
    await page.wait('!!document.querySelector("[id^=inbox-queue-item-]")', 'a ticket in the queue');
    await page.click('[id^=inbox-queue-item-]');
    await page.wait('!!document.querySelector("#reply-body")', 'its reply box');
    await page.click('#reply-body');
    await page.send('Input.insertText', { text: 'Answered.' });
    await page.key('Enter', 2);
    await page.wait(`document.querySelectorAll('[id^=inbox-queue-item-]').length === ${left - 1}`, 'the ticket is gone');
  }
  await focused('inbox-take-next-empty', 'the focus on Take next');
});

test('helpdesk-1-4, 1-5: a finished ticket has no due time, and the SLA column says that it counts working time', { timeout: 90000 }, async () => {
  await openAs('agent', `/tickets?rule=${encodeURIComponent(CLOSED)}`);
  const header = () => page.evaluate('Array.from(document.querySelectorAll("th")).map(h => h.innerText.trim())');
  let rows = await page.rows('table');
  const names = await header();
  const due = names.findIndex(n => n.startsWith('Due'));
  const cells = await page.evaluate(`Array.from(document.querySelectorAll('tbody tr')).map(r => r.cells[${due}]?.innerText.trim()).filter(t => t !== undefined)`);
  assert.ok(cells.length > 3 && cells.every(c => c === '–'), JSON.stringify(cells));
  assert.ok(!/\d late\b/.test(rows.join()));
  assert.ok(names.some(n => n.startsWith('SLA (working time)')), names.join());
  await open('/tickets?view=Breached');
  rows = await page.rows('table');
  assert.match(rows[0], /Breached by .*(h|min)/);
  assert.match(rows[0], /2026-12-\d\d \d\d:\d\d/, 'the due time is a date');
  await open('/tickets/1');
  await has('working time');
});

test('helpdesk-1-6: the observer is not offered what the role may not do', { timeout: 90000 }, async () => {
  await openAs('observer', '/inbox');
  await has('Inbox zero');
  assert.equal(await page.evaluate('document.querySelectorAll("[id^=inbox-take-next]").length'), 0);
  await open('/views');
  await has('Your role can open saved views, but not make them. Needs the permission "Save views".');
  assert.equal(await page.evaluate('document.querySelectorAll("#view-new, form, [id^=view-pin-]").length'), 0);
  await open('/tickets/1');
  await has('Needs the permission "Reply to customers".', '#composer');
  assert.ok(!/ticket\.[a-z]/.test(await text('main')), 'no permission codes');
});

test('helpdesk-1-7, 1-8, 2-3, 2-9: a closed ticket is read-only, and only those who can have a ticket are offered', { timeout: 120000 }, async () => {
  const cookie = await openAs('agent', '/tickets/31');
  await has('The ticket is closed. A team lead can reopen it.', '#ticket-properties');
  assert.equal(await page.evaluate('(b => b.disabled || b.getAttribute("aria-disabled") === "true")(document.querySelector("#reopen"))'), true);
  assert.equal(await page.evaluate(`(c => c.disabled || c.getAttribute('aria-disabled') === 'true')(${control('Priority')})`), true);
  const ticket = (await api(server.url, cookie, 'GET', '/api/tickets/31')).body.ticket;
  const refused = await api(server.url, cookie, 'PUT', '/api/tickets/31', { subject: ticket.subject, status: 'closed', priority: 'high', queueId: ticket.queueId, assigneeId: ticket.assigneeId, tags: ticket.tags.map(t => t.id), version: ticket.version });
  assert.equal(refused.status, 409);

  await open('/tickets/137');
  await page.wait('!!document.querySelector("#assign-me")', 'Assign to me');
  assert.deepEqual(await page.evaluate('(b => [b.disabled || b.getAttribute("aria-disabled") === "true", b.title])(document.querySelector("#assign-me"))'), [true, "Only a team lead can reassign another agent's ticket."]);

  await openAs('lead', '/tickets/137');
  for (const route of ['/tickets/137', '/tickets/new']) {
    await open(route);
    await page.wait(`!!${control('Assignee')}`, 'Assignee');
    await page.wait(`!${control('Assignee')}.disabled`, 'the people');
    await page.evaluate(`${control('Assignee')}.click()`);
    await page.wait(`!!${option('Jonas Moen')}`, 'the people who can');
    const names = await options();
    assert.ok(!names.includes('Oda Viken') && !names.includes('Vidar Wold'), `${route}: ${names}`);
  }
});

test('helpdesk-2-4, 2-5: the tags are found by name, and both buttons of a row are whole', { timeout: 90000 }, async () => {
  for (const [width, locale, archive] of [[1280, 'en', 'Archive'], [1280, 'nb', 'Arkiver'], [390, 'nb', 'Arkiver']]) {
    await page.setViewport(width, 900, { mobile: width < 500 });
    await openAs('lead', '/admin/tags', locale);
    await page.rows('table', { atLeast: 5 });
    const cut = await page.evaluate(`Array.from(document.querySelectorAll('tbody button')).filter(b => b.innerText.trim() === ${JSON.stringify(archive)}).map(b => { const c = b.closest('td').getBoundingClientRect(), r = b.getBoundingClientRect(); return r.right <= c.right + 1 && r.left >= c.left - 1 && r.width > 40; })`);
    assert.ok(cut.length > 5 && cut.every(Boolean), `${width} ${locale}: ${cut}`);
  }
  await page.setViewport(1280, 900, { mobile: false });
  await open('/admin/tags');
  await page.rows('table', { atLeast: 5 });
  await page.text('input[type=search], input[placeholder="Søk i merker"]', 'vip');
  await page.wait('Array.from(document.querySelectorAll("tbody tr")).filter(r => r.innerText.includes("vip")).length === 1 && !document.querySelector("tbody").innerText.includes("outage")', 'only the tag of that name');
});

test('helpdesk-2-7, 2-12, 1-10: the history says what changed, and no code is shown in Norwegian', { timeout: 120000 }, async () => {
  const cookie = await openAs('lead', '/', 'nb');
  const id = await makeTicket(cookie, 'Hva ble endret');
  const t = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.ticket;
  assert.equal((await api(server.url, cookie, 'PUT', `/api/tickets/${id}`, { subject: t.subject, status: 'open', priority: 'urgent', queueId: t.queueId, assigneeId: 1, tags: t.tags.map(g => g.id), version: t.version })).status, 200);
  await open(`/tickets/${id}`);
  const tab = words => page.evaluate(`Array.from(document.querySelectorAll('[role=tab]')).find(t => t.textContent.trim().startsWith(${JSON.stringify(words)})).click()`);
  await has('E-post');
  await page.wait('!!document.querySelector("#ticket-properties")', 'the ticket');
  await tab('Historikk');
  await has('Prioritet: Normal → Haster');
  await has('Ada Lindqvist');
  assert.ok(!(await text('main')).includes('Ticket updated'));
  await open('/tickets/144');
  await page.wait('!!document.querySelector("#ticket-properties")', 'the problem');
  await tab('Relatert');
  await has('#1', '#incidents-card');
  assert.ok(!/\b(new|open|pending)\b/.test(await text('#incidents-card')), await text('#incidents-card'));
  await open('/tickets/144/merge?target=136');
  await has('Brutt');
  assert.ok(!(await text('main')).includes('breached'));
});

test('helpdesk-2-8: a view with a filter that does not exist is refused on the filter field', { timeout: 60000 }, async () => {
  await openAs('lead', '/views');
  await fill(page, 'Name', 'Bad again');
  await fill(page, 'Filter', 'priority=banana');
  await page.evaluate('Array.from(document.querySelectorAll("#view-new button")).find(b => b.innerText.trim() === "Save view").click()');
  await has('priority: Unknown value banana.', '#view-new');
  assert.ok(!(await text('main')).includes('Bad again\n'));
});

test('helpdesk-2-14: the shift plan and the reports open on the day of the server', { timeout: 60000 }, async () => {
  // The server's clock is 9 December 2026; the machine's is another day.
  await openAs('lead', '/shifts');
  await page.wait('!!document.querySelector("main")', 'the plan');
  await has('2026');
  assert.match(await page.evaluate('location.search + document.querySelector("main").innerText'), /2026-12-(07|09)|7\D{1,3}13|Dec(ember)? 7|7 Dec/);
  await open('/reports/volume');
  await page.wait('Array.from(document.querySelectorAll("input")).some(i => i.value === "2026-12-09")', 'the period ends on the day of the server');
});

test('helpdesk-2-16, 2-18, 1-11: whole names on a phone, one sentence for what is not there, and rules to read', { timeout: 90000 }, async () => {
  await page.setViewport(390, 844, { mobile: true });
  await openAs('lead', '/reports/sla');
  await has('First response on time');
  for (const route of ['/reports/sla', '/reports/volume']) {
    await open(route);
    await page.wait('document.querySelectorAll("[id^=stat-]").length >= 3', 'the numbers');
    assert.deepEqual(await page.evaluate('Array.from(document.querySelectorAll("[id^=stat-], [id^=stat-] *")).filter(e => e.scrollWidth > e.clientWidth + 1 && getComputedStyle(e).textOverflow === "ellipsis").map(e => e.innerText)'), [], route);
  }
  await page.setViewport(1280, 900, { mobile: false });
  for (const [route, sentence] of [['/tickets/9999', 'Saken finnes ikke.'], ['/customers/99999', 'Kunden finnes ikke.'], ['/kb/9999', 'Artikkelen finnes ikke.']]) {
    await openAs('lead', route, 'nb');
    await has(sentence, 'main');
    const main = await text('main');
    assert.ok(!main.includes('notFound') && !main.includes('Rediger'), main);
    // Once for the eyes; the live region that reads it out is one pixel wide.
    assert.equal(await page.evaluate('Array.from(document.querySelectorAll("main *")).filter(e => e.children.length === 0 && e.textContent.trim() === "Fant ikke det du lette etter" && e.getBoundingClientRect().width > 2).length'), 1, main);
  }
  await openAs('agent', '/automations');
  await has('Your role can read them, not change them.');
  const rules = await text('main');
  assert.ok(!rules.includes('Drag the handle') && !rules.includes('||') && !rules.includes('{{'), rules);
  assert.equal(await page.evaluate('document.querySelectorAll("main [role=switch], main [aria-roledescription]").length'), 0);
});

// ---- the recheck (helpdesk-r-*, 1-9) ----

const showTab = async words => {
  const tab = `Array.from(document.querySelectorAll('[role=tab]')).find(t => t.textContent.trim().startsWith(${JSON.stringify(words)}))`;
  await page.wait(`!!${tab}`, `the tab ${words}`);
  await page.evaluate(`${tab}.click()`);
};
const inWindow = selector => page.evaluate(`(r => r.top >= 0 && r.bottom <= innerHeight && r.height > 0)(document.querySelector(${JSON.stringify(selector)}).getBoundingClientRect())`);

async function changeTicket(cookie, id, more) {
  const t = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.ticket;
  const put = await api(server.url, cookie, 'PUT', `/api/tickets/${id}`, { subject: t.subject, status: t.status, priority: t.priority, queueId: t.queueId, assigneeId: t.assigneeId, topicId: t.topicId, tags: t.tags.map(g => g.id), version: t.version, ...more });
  assert.equal(put.status, 200, JSON.stringify(put.body));
}

async function signInAgain(who) {
  const [email, password] = PEOPLE[who] ?? [`${who}@helpdesk.test`, `helpdesk-${who}-1`];
  await page.wait('!!document.querySelector("#sign-in-submit")', 'the sign-in page');
  await fill(page, 'Email', email);
  await fill(page, 'Password', password);
  await page.click('#sign-in-submit');
}

test('helpdesk-1-9: the Details card of a paused ticket names no due time', { timeout: 90000 }, async () => {
  const cookie = await openAs('agent', '/');
  const list = (await api(server.url, cookie, 'GET', '/api/tickets?status=pending&pageSize=50')).body.items;
  const paused = list.find(t => t.sla.state === 'paused');
  assert.ok(paused, 'a ticket that waits for the customer');
  await open(`/tickets/${paused.id}`);
  await page.wait('!!document.querySelector("#ticket-properties")', 'the ticket');
  const resolution = await page.evaluate('Array.from(document.querySelectorAll("dt")).find(d => d.innerText.trim() === "Resolution").nextElementSibling.innerText');
  assert.match(resolution, /^Paused\./);
  assert.ok(!/\d{4}-\d\d-\d\d/.test(resolution), resolution);
});

test('helpdesk-r-1: what was typed when the session ended is in the box after signing in again, and only for the same person', { timeout: 150000 }, async () => {
  const cookie = await openAs('agent', '/');
  const id = await makeTicket(cookie, 'The session ends');
  const box = 'document.querySelector("#reply-body")?.value';
  const typed = 'A long reply that nobody has saved';
  const typeUntilSignedOut = async () => {
    await page.wait('!!document.querySelector("#reply-body")', 'the reply box');
    await page.click('#reply-body');
    await page.send('Network.clearBrowserCookies');
    await page.send('Input.insertText', { text: typed });
    // No pause of 2 s: the draft never reaches the server. The poll of who is here gets the 401.
    for (let i = 0; i < 40 && await page.evaluate('!!document.querySelector("#reply-body")'); i++) {
      await page.send('Input.insertText', { text: ' x' });
      await new Promise(done => setTimeout(done, 500));
    }
    await page.wait('!!document.querySelector("#sign-in-submit")', 'the sign-in page');
  };
  await open(`/tickets/${id}`);
  await typeUntilSignedOut();
  await signInAgain('agent');
  await page.wait(`(${box} ?? '').startsWith(${JSON.stringify(typed)})`, 'the text is back');
  for (let i = 0; ; i++) {
    const draft = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body?.draft ?? (await api(server.url, await sessionCookie(server.url, 'agent@helpdesk.test', 'helpdesk-agent-1'), 'GET', `/api/tickets/${id}`)).body.draft;
    if (draft?.body.startsWith(typed)) break;
    assert.ok(i < 60, `the draft reaches the server: ${JSON.stringify(draft)}`);
    await new Promise(done => setTimeout(done, 200));
  }

  // A text that was typed just before Ctrl+Enter.
  await page.click('#reply-body');
  await page.key('End', 2);
  await page.send('Network.clearBrowserCookies');
  await page.send('Input.insertText', { text: ' and the last words' });
  await page.key('Enter', 2);
  await signInAgain('agent');
  await page.wait(`(${box} ?? '').endsWith('and the last words')`, 'the last words are back');
  await page.click('#reply-body');
  await page.key('Enter', 2);
  await page.wait(`${box} === ''`, 'the reply is sent');

  // Somebody else signs in at this machine: the text is not theirs.
  await typeUntilSignedOut();
  await signInAgain('jonas');
  await has('The session ends', 'h1');
  await page.wait('!!document.querySelector("#reply-body")', 'the reply box of Jonas');
  assert.equal(await page.evaluate(box), '');
});

test('helpdesk-r-2: a conflict is shown where the person is, with the focus on its first answer', { timeout: 90000 }, async () => {
  const cookie = await openAs('lead', '/');
  const id = await makeTicket(cookie, 'Two change the priority');
  await page.setViewport(1280, 800, { mobile: false });
  await open(`/tickets/${id}`);
  await page.wait(`${control('Priority')}?.innerText.includes('Normal')`, 'the priority');
  await page.evaluate(`${control('Tags')}.scrollIntoView({ block: 'start' })`);
  const priority = await page.evaluate(`${control('Priority')}.id`);
  await page.evaluate(`document.getElementById(${JSON.stringify(priority)}).focus({ preventScroll: true })`);
  await page.key('ArrowDown');
  await page.wait(`!!${option('Urgent')}`, 'the priorities');
  await changeTicket(cookie, id, { priority: 'low' });
  await page.evaluate(`${option('Urgent')}.click()`);
  await focused('conflict-keep', 'the focus on Keep my change');
  assert.ok(await inWindow('#conflict-keep') && await inWindow('#conflict-theirs'), 'both answers are in the window');
  await page.key('Enter');
  await page.wait('!document.querySelector("#ticket-conflict")', 'the message is gone');
  await page.wait(`${control('Priority')}.innerText.includes('Urgent')`, 'my priority');
  assert.notEqual(await page.evaluate('document.activeElement.tagName'), 'BODY');
  for (let i = 0; ; i++) {
    const now = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.ticket.priority;
    if (now === 'urgent') break;
    assert.ok(i < 50, now);
    await new Promise(done => setTimeout(done, 100));
  }
  await page.setViewport(1280, 900, { mobile: false });
});

test('helpdesk-r-3, r-4: a ticket taken from somebody says so in the history, and the notice says nothing untrue', { timeout: 120000 }, async () => {
  const admin = await sessionCookie(server.url, 'admin@helpdesk.test', 'helpdesk-admin-1');
  const lead = await openAs('lead', '/');
  const id = await makeTicket(lead, 'Goes back to the queue');
  const people = (await api(server.url, lead, 'GET', '/api/users')).body.items;
  const birger = people.find(p => p.role === 'agent' && p.active && p.workQueues?.includes(1) && !/Ada|Jonas/.test(p.name)) ?? people.find(p => p.role === 'agent' && p.active && !/Ada|Jonas/.test(p.name));
  await changeTicket(admin, id, { assigneeId: birger.id });
  const user = (await api(server.url, admin, 'GET', `/api/users/${birger.id}`)).body;
  const put = await api(server.url, admin, 'PUT', `/api/users/${birger.id}`, { name: user.name, role: 'observer', version: user.version });
  assert.equal(put.status, 200, JSON.stringify(put.body));
  await open(`/tickets/${id}`);
  await showTab('History');
  await has(`Assignee: ${birger.name} → none`, '#ticket-history');
  await has('Alma Strand', '#ticket-history');
  assert.match((await text('#ticket-history')).trim(), /Ticket created[^→]*$/, 'the creation is the oldest line');
  await open('/notifications');
  await has(`${birger.name} can no longer work on the ticket`, 'main');
  assert.ok(!(await text('main')).includes('deactivated'));
});

test('helpdesk-r-5: approving one proposal leaves the others open', { timeout: 120000 }, async () => {
  const cookie = await openAs('lead', '/');
  const id = await makeTicket(cookie, 'Charged twice', { body: 'My card was charged twice for the invoice.' });
  await open(`/tickets/${id}/assist`);
  await page.wait('!!document.querySelector("#assist-generate")', 'the Propose button');
  await page.click('#assist-generate');
  await page.wait('document.querySelectorAll("#assist-review article").length >= 3', 'the proposals');
  let left = await page.evaluate('document.querySelectorAll("#assist-review article").length');
  while (left > 0) {
    await page.click('#assist-review article:nth-of-type(1) label:nth-of-type(1) input');
    const save = 'Array.from(document.querySelectorAll("#assist-review button")).find(b => b.textContent.includes("Save review decisions"))';
    await page.wait(`!!${save} && !${save}.disabled`, 'Save');
    await page.evaluate(`${save}.click()`);
    left--;
    await page.wait(`!!document.querySelector("#assist-saved") && document.querySelectorAll("#assist-review article").length === ${left}`, `${left} proposals left`);
    assert.equal(await page.evaluate('!!document.querySelector("#assist-stale")'), false);
  }
  const all = (await api(server.url, cookie, 'GET', `/api/tickets/${id}/suggestions`)).body.items;
  assert.ok(all.length >= 3 && all.every(s => s.approved === true), JSON.stringify(all));
});

test('helpdesk-r-6: the article form is one column on a phone', { timeout: 90000 }, async () => {
  await page.setViewport(390, 844, { mobile: true });
  for (const route of ['/kb/new', '/kb/8/edit']) {
    await openAs('editor', route);
    await page.wait(`!!${control('Text')}`, 'the text');
    assert.ok(await page.evaluate(`${control('Text')}.getBoundingClientRect().width`) > 280, `${route}: the text has the width of the phone`);
    const left = await page.evaluate(`['Category', 'Contact reason', 'Content language'].map(l => { const c = Array.from(document.querySelectorAll('label')).find(x => x.textContent.trim().startsWith(l)); const r = (c.control || document.getElementById(c.htmlFor)).getBoundingClientRect(); return [Math.round(r.left), Math.round(r.width)]; })`);
    assert.ok(new Set(left.map(l => l[0])).size === 1 && left.every(l => l[1] > 240), `${route}: ${JSON.stringify(left)}`);
    assert.ok(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'));
  }
  await page.setViewport(1280, 900, { mobile: false });
  await open('/kb/new');
  await page.wait(`!!${control('Text')}`, 'the text');
  assert.equal(await page.evaluate(`Array.from(document.querySelectorAll('#article-form [role=tab]')).filter(t => t.getClientRects().length).length`), 0, 'text and preview side by side on a wide screen');
});

test('helpdesk-r-7, r-9: the queues fit the page, and the assignee has one name in Norwegian', { timeout: 90000 }, async () => {
  await page.setViewport(1280, 800, { mobile: false });
  for (const locale of ['en', 'nb']) {
    await openAs('admin', '/admin/queues', locale);
    await page.rows('table', { atLeast: 5 });
    const fits = await page.evaluate(`(() => { let e = document.querySelector('table'); while (e && !/auto|scroll/.test(getComputedStyle(e).overflowX)) e = e.parentElement; const cut = Array.from(document.querySelectorAll('th')).filter(h => Array.from(h.querySelectorAll('*')).some(x => x.scrollWidth > x.clientWidth + 1 && x.clientWidth > 1 && getComputedStyle(x).textOverflow === 'ellipsis')).map(h => h.innerText); return [e ? e.scrollWidth - e.clientWidth : 0, cut]; })()`);
    assert.deepEqual(fits, [0, []], locale);
  }
  await openAs('lead', '/tickets/1', 'nb');
  await page.wait(`!!${control('Ansvarlig')}`, 'the field Ansvarlig');
  assert.equal(await page.evaluate(`!!${control('Tildelt')}`), false);
});

// ---- the fresh tester's round (helpdesk-f1-*) ----

const until = async (check, what) => {
  for (let i = 0; i < 80; i++) {
    if (await check()) return;
    await new Promise(done => setTimeout(done, 100));
  }
  assert.fail('timed out: ' + what);
};
const viaKeys = async selector => {
  await page.wait(`!!document.querySelector(${JSON.stringify(selector)})`, selector);
  await page.evaluate(`document.querySelector(${JSON.stringify(selector)}).focus()`);
  await page.key('Enter');
};

test('helpdesk-f1-1: Keep my change writes only the field I changed, and the question names theirs', { timeout: 120000 }, async () => {
  const cookie = await openAs('lead', '/');
  const admin = await sessionCookie(server.url, 'admin@helpdesk.test', 'helpdesk-admin-1');
  const ticket = async id => (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.ticket;
  const leon = (await api(server.url, admin, 'GET', '/api/users')).body.items.find(u => u.name === 'Leon Berg').id;
  const id = await makeTicket(cookie, 'Two change different fields', { tags: [2] });
  await open(`/tickets/${id}`);
  await page.wait(`${control('Priority')}?.innerText.includes('Normal')`, 'the priority');
  await page.evaluate(`(() => { const c = ${control('Priority')}; c.focus(); c.click(); })()`);
  await page.wait(`!!${option('Urgent')}`, 'the priorities');
  await changeTicket(admin, id, { assigneeId: leon, tags: [1, 2] });
  await page.evaluate(`${option('Urgent')}.click()`);
  await focused('conflict-keep', 'the question');
  const question = await text('#ticket-conflict');
  assert.ok(question.includes('Leon Berg') && question.includes('Assignee') && question.includes('Tags'), question);
  await page.key('Enter');
  await until(async () => (await ticket(id)).priority === 'urgent', 'my priority');
  let now = await ticket(id);
  assert.equal(now.assigneeId, leon, 'their assignee stays');
  assert.deepEqual(now.tags.map(t => t.id).sort(), [1, 2], 'their tag stays');
  await open(`/tickets/${id}`);
  await showTab('History');
  await has('Priority: Normal → Urgent', '#ticket-history');
  assert.ok(!(await text('#ticket-history')).includes('Leon Berg → none'));

  // Undo takes back my change only, also when somebody has saved since.
  await choose('Priority', 'Low');
  await until(async () => (await ticket(id)).priority === 'low', 'low');
  await changeTicket(admin, id, { tags: [1] });
  const undo = "Array.from(document.querySelectorAll('button')).find(b => b.innerText.trim() === 'Undo')";
  await page.wait(`!!${undo}`, 'Undo');
  await page.evaluate(`${undo}.click()`);
  await until(async () => {
    if (await page.evaluate("!!document.querySelector('#conflict-keep')")) await page.click('#conflict-keep');
    return (await ticket(id)).priority === 'urgent';
  }, 'the priority is back');
  now = await ticket(id);
  assert.deepEqual([now.assigneeId, now.tags.map(t => t.id)], [leon, [1]], 'the rest is as they left it');
});

test('helpdesk-f1-2: the history says what a reply did to the status', { timeout: 120000 }, async () => {
  for (const [who, choice, line] of [['agent', 'Send and solve', 'Status: New → Solved'], ['jonas', 'Send and set pending', 'Status: New → Pending']]) {
    const cookie = await openAs(who, '/');
    const id = await makeTicket(cookie, 'Answered and moved');
    if (choice === 'Send and solve') {
      const topicId = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=100')).body.items.find(t => t.topicId)?.topicId;
      assert.ok(topicId, 'a contact reason');
      await changeTicket(cookie, id, { topicId });
    }
    await open(`/tickets/${id}`);
    await page.wait('!!document.querySelector("#reply-body")', 'the reply box');
    await page.click('#reply-body');
    await page.send('Input.insertText', { text: 'Here is the answer.' });
    await page.evaluate("Array.from(document.querySelectorAll('#composer [aria-haspopup=menu]')).at(-1).click()");
    const item = `Array.from(document.querySelectorAll('[role=menuitem], [role=menuitemradio]')).find(m => m.innerText.trim().startsWith(${JSON.stringify(choice)}))`;
    await page.wait(`!!${item}`, choice);
    await page.evaluate(`${item}.click()`);
    await until(async () => (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.ticket.status !== 'new', 'the reply is sent');
    await open(`/tickets/${id}`);
    await showTab('History');
    await has(line, '#ticket-history');
  }
});

test('helpdesk-f1-3: on a phone the articles come first and the categories are folded', { timeout: 90000 }, async () => {
  await page.setViewport(390, 844, { mobile: true });
  await openAs('editor', '/kb');
  await page.wait('!!document.querySelector("#kb-articles a") && !!document.querySelector("#kb-categories-header-tree")', 'the articles');
  assert.ok(await inWindow('#kb-search') && await inWindow('#kb-articles a'), 'search and the first article are on the first screen');
  assert.deepEqual(await checkPage(page), []);
  await page.click('#kb-categories-header-tree');
  await page.wait('Array.from(document.querySelectorAll("[role=treeitem]")).some(t => t.getClientRects().length)', 'the tree');
  await page.click('[role=treeitem] [role=treeitem]');
  await focused('kb-articles', 'the focus on the articles');
  assert.equal(await page.evaluate('document.querySelector("#kb-categories-header-tree").getAttribute("aria-expanded")'), 'false');
  await page.setViewport(1280, 900, { mobile: false });
  await page.wait('!document.querySelector("#kb-categories-header-tree")', 'the wide page');
});

test('helpdesk-f1-4: the days of the charts are in the language of the page', { timeout: 90000 }, async () => {
  for (const [route, chart] of [['/', '#chart-flow'], ['/reports/volume', '#chart-volume'], ['/reports/csat', '#chart-csat']]) {
    await openAs('admin', route, 'nb');
    await page.wait(`/\\d\\. (nov|des)|\\d\\d-\\d\\d/.test(document.querySelector('${chart}')?.textContent)`, chart);
    const words = await page.evaluate(`document.querySelector('${chart}').textContent`);
    assert.match(words, /\d\. (nov|des)\./, route);
    assert.doesNotMatch(words, /\b1[12]-\d\d\b/, route);
  }
});

test('helpdesk-f1-5: a condition without a value does not change the count', { timeout: 90000 }, async () => {
  await openAs('lead', '/automations/new');
  await page.wait('!!document.querySelector("#automation-form")', 'the wizard');
  await fill(page, 'Name', 'Not finished');
  await choose('Kind of rule', 'Trigger');
  // The closed list gives the focus back, which would close the next one if it opened before.
  await page.wait(`!document.querySelector('[role=option]') && document.activeElement === ${control('Kind of rule')}`, 'the focus back on Kind of rule');
  await choose('Event', 'Ticket created');
  await page.click('#automation-next');
  const count = async () => /\d+ match(es)?/.exec(await text('main'))?.[0];
  await until(count, 'the count');
  const first = await count();
  assert.notEqual(first, '0 matches');
  await page.click('#automation-conditions-n0-add-rule');
  await page.wait('!!document.querySelector("#automation-conditions-n1-field")', 'the condition');
  await new Promise(done => setTimeout(done, 1200));
  assert.equal(await count(), first);
});

test('helpdesk-f1-7: the focus stays on the page when the pressed button goes away', { timeout: 150000 }, async () => {
  await openAs('editor', '/kb/2');
  await viaKeys('#article-archive');
  await focused('article-reopen', 'Reopen as a draft');
  await page.key('Enter');
  await focused('article-edit', 'Edit');
  const lead = await openAs('lead', '/macros');
  await page.wait('!!document.querySelector("[id^=macro-delete-]")', 'the macros');
  const macro = await page.evaluate('document.querySelector("[id^=macro-delete-]").id.split("-").pop()');
  await viaKeys('#macro-delete-' + macro);
  await focused('macro-confirm-' + macro, 'Confirm delete');
  await viaKeys('#macro-keep-' + macro);
  await focused('macro-delete-' + macro, 'Delete again');
  const found = (await api(server.url, lead, 'GET', '/api/tickets?pageSize=100&problem=linked')).body.items;
  const incident = found.find(t => !['closed', 'merged'].includes(t.status));
  assert.ok(incident, 'a linked incident');
  await open(`/tickets/${incident.id}`);
  await showTab('Related');
  await viaKeys('#unlink-problem');
  await focused('link-problem', 'Link to problem');
  await openAs('admin', '/sla/calendar/3');
  await viaKeys('[id^=sla-period-remove-]');
  await focused('sla-period-add-1', 'Add a period');
  await viaKeys('[id^=sla-holiday-remove-]');
  await page.wait('/^sla-(holiday-remove-|calendar-save)/.test(document.activeElement.id)', 'the next holiday');
});

test('helpdesk-f1-2: a reply that cannot solve the ticket says what is missing', { timeout: 60000 }, async () => {
  const cookie = await openAs('agent', '/');
  const id = await makeTicket(cookie, 'No contact reason');
  await open(`/tickets/${id}`);
  await page.wait('!!document.querySelector("#reply-body")', 'the reply box');
  await page.click('#reply-body');
  await page.send('Input.insertText', { text: 'Here is the answer.' });
  await page.click('#send-reply-trigger');
  await page.click('[role=menuitem]', 'Send and solve');
  await has('Choose a contact reason before solving.', '#composer');
  assert.equal(await page.evaluate('document.querySelector("#reply-body").value'), 'Here is the answer.');
});

const key = async letter => {
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: letter, text: letter, unmodifiedText: letter });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: letter });
};
const LINE = 'we looked at the export, sent it to the team and asked them to solve it soon. ';
const reply = () => page.evaluate('document.querySelector("#reply-body")?.value');
const toasts = () => page.evaluate('Array.from(document.querySelectorAll(".klar-toast__message")).map(t => t.innerText).join("|")');
const queueRow = id => `!!document.querySelector("#inbox-queue-item-${id}")`;

// Types until the page has seen the change of somebody else, and one sentence more: every
// letter must land in the same box.
async function typeUntil(seen, what) {
  let typed = '';
  let after = 0;
  const end = Date.now() + 40000;
  while (after < LINE.length) {
    assert.ok(Date.now() < end, `${what} did not reach the page`);
    const letter = LINE[typed.length % LINE.length];
    await key(letter);
    typed += letter;
    assert.equal(await page.evaluate('document.activeElement?.id'), 'reply-body', `the focus after ${JSON.stringify(typed)} (${what})`);
    if (after || await page.evaluate(seen)) after += 1;
    await new Promise(done => setTimeout(done, 25));
  }
  assert.equal(await reply(), typed);
  return typed;
}

const heldNotice = '!!document.querySelector("#inbox-held")';

test('helpdesk-f2-1: a colleague who takes the ticket does not take it from somebody who is answering it', { timeout: 240000 }, async () => {
  const admin = await openAs('admin', '/');
  const users = (await api(server.url, admin, 'GET', '/api/users')).body.items;
  const ada = users.find(u => u.name.startsWith('Ada')).id;
  const jonas = users.find(u => u.name.startsWith('Jonas')).id;
  for (const [view, assigneeId] of [['unassigned', null], ['mine', jonas]]) {
    const id = await makeTicket(admin, `Answered in ${view}`);
    const other = await makeTicket(admin, `The next in ${view}`);
    for (const each of [id, other]) await changeTicket(admin, each, { assigneeId, status: 'open' });
    await openAs('jonas', `/inbox/${view}?t=${id}`);
    await page.wait(`${queueRow(id)} && !!document.querySelector("#reply-body")`, 'the ticket');
    await page.click('#reply-body');
    await changeTicket(admin, id, { assigneeId: ada });
    const typed = await typeUntil(heldNotice, 'the new assignee');
    assert.match(await text('#inbox-held'), /Ada Lindqvist has this ticket now/);
    assert.equal(await page.evaluate('location.search'), `?t=${id}`);
    assert.equal(await toasts(), '', 'no toast for the change of somebody else');
    assert.deepEqual(await checkPage(page), []);
    // The reply goes to its own customer, and then the queue moves on.
    await page.key('Enter', 2);
    await page.wait(`location.search !== "?t=${id}" && !(${queueRow(id)})`, 'the next ticket');
    const last = (await api(server.url, admin, 'GET', `/api/tickets/${id}`)).body.messages.at(-1);
    assert.deepEqual([last.authorName, last.body], ['Jonas Moen', typed.trim()]);
    assert.equal(await page.evaluate('document.activeElement?.closest("#inbox-queue") !== null'), true, 'the focus is in the queue');
  }
});

test('helpdesk-f2-1: nobody writes, and the ticket a colleague took stays until another one is chosen', { timeout: 120000 }, async () => {
  const admin = await openAs('admin', '/');
  const users = (await api(server.url, admin, 'GET', '/api/users')).body.items;
  const id = await makeTicket(admin, 'Only read');
  await openAs('jonas', `/inbox/unassigned?t=${id}`, 'nb');
  await page.wait(queueRow(id), 'the ticket');
  await changeTicket(admin, id, { assigneeId: users.find(u => u.name.startsWith('Ada')).id });
  await has('Ada Lindqvist har saken nå', '#inbox-held');
  assert.equal(await toasts(), '');
  assert.equal(await page.evaluate('location.search'), `?t=${id}`);
  await page.evaluate('document.activeElement?.blur()');
  await key(await page.evaluate(`document.querySelector('[id^=inbox-queue-item-]').id === "inbox-queue-item-${id}" ? 'j' : 'k'`));
  await page.wait(`location.search !== "?t=${id}" && !(${queueRow(id)}) && !(${heldNotice})`, 'the row goes with the selection');
});

test('helpdesk-f2-1: the reply box stays while somebody writes, when the ticket is closed or merged', { timeout: 240000 }, async () => {
  const admin = await openAs('admin', '/');
  const into = await makeTicket(admin, 'The one that is kept');
  for (const [route, end, seen] of [
    ['/tickets/', id => changeTicket(admin, id, { status: 'closed' }), 'document.querySelector("#send-reply-main")?.disabled || document.querySelector("#send-reply-main")?.getAttribute("aria-disabled") === "true"'],
    ['/inbox/unassigned?t=', async id => assert.equal((await api(server.url, admin, 'POST', `/api/tickets/${id}/merge`, { targetId: into })).status, 200), `document.querySelector("main").innerText.includes("This ticket was merged into #${into}")`],
  ]) {
    const id = await makeTicket(admin, 'Written on');
    await openAs('jonas', route + id);
    await page.wait('!!document.querySelector("#reply-body")', 'the reply box');
    await page.click('#reply-body');
    await key('W');
    await key('e');
    await page.key('Backspace');
    await page.key('Backspace');
    await end(id);
    await typeUntil(seen, route);
    // The text cannot be sent: Ctrl+Enter changes nothing and says why.
    const sent = (await api(server.url, admin, 'GET', `/api/tickets/${id}`)).body.messages.length;
    await page.key('Enter', 2);
    await new Promise(done => setTimeout(done, 800));
    assert.equal((await api(server.url, admin, 'GET', `/api/tickets/${id}`)).body.messages.length, sent);
    assert.ok((await reply()).length > LINE.length, 'the text is still there');
  }
});

test('helpdesk-f2-2: a snoozed ticket leaves Mine at once and the next one has the focus', { timeout: 120000 }, async () => {
  const admin = await openAs('admin', '/');
  const jonas = (await api(server.url, admin, 'GET', '/api/users')).body.items.find(u => u.name.startsWith('Jonas')).id;
  for (const locale of ['en', 'nb']) {
    const id = await makeTicket(admin, 'Later');
    await changeTicket(admin, id, { assigneeId: jonas, status: 'open' });
    await changeTicket(admin, await makeTicket(admin, 'Now'), { assigneeId: jonas, status: 'open' });
    await openAs('jonas', `/inbox/mine?t=${id}`, locale);
    await page.wait(`${queueRow(id)} && document.querySelector("main h2")?.innerText.includes("Later")`, 'the ticket');
    await page.evaluate('document.activeElement?.blur()');
    await key('z');
    await page.wait(`!(${queueRow(id)}) && location.search !== "?t=${id}" && /^inbox-queue-item-/.test(document.activeElement?.id)`, 'the next ticket');
    assert.match(await toasts(), locale === 'en' ? /is snoozed for a day/ : /er utsatt i ett døgn/);
    // Undo brings it back and opens it.
    await page.evaluate('Array.from(document.querySelectorAll("button")).find(b => /^(Undo|Angre)$/.test(b.innerText.trim())).click()');
    await page.wait(`${queueRow(id)} && location.search === "?t=${id}"`, 'the ticket again');
  }
});

test('helpdesk-f2-4: the question about a conflict names its object and has the focus', { timeout: 150000 }, async () => {
  const admin = await openAs('admin', '/');
  const org = (await api(server.url, admin, 'GET', '/api/organisations/3')).body;
  await openAs('lead', '/organisations/3/edit');
  await fill(page, 'Notes', 'Mine');
  const o = org.organisation ?? org;
  assert.equal((await api(server.url, admin, 'PUT', '/api/organisations/3', { name: o.name, domain: o.domain, plan: o.plan, mrrMinor: o.mrrMinor, accountManagerId: o.accountManagerId, notes: 'Theirs', version: o.version })).status, 200);
  await page.evaluate('Array.from(document.querySelectorAll("main button")).find(b => b.innerText.trim() === "Save changes").setAttribute("data-test", "save")');
  await page.click('[data-test=save]');
  await focused('organisation-conflict', 'the question');
  await has('Someone else changed this organisation');

  const c = (await api(server.url, admin, 'GET', '/api/customers/2')).body;
  await open('/customers/2/edit');
  await fill(page, 'Name', 'My Name');
  assert.equal((await api(server.url, admin, 'PUT', '/api/customers/2', { name: 'Their Name', email: c.email, phone: c.phone, orgId: c.orgId, language: c.language, notes: c.notes, blocked: c.blocked, version: c.version })).status, 200);
  await page.key('Enter');
  await focused('customer-conflict', 'the question of the customer');
  await has('Someone else changed this customer');

  await openAs('editor', '/kb/2/edit');
  await page.wait('!!document.querySelector("#article-title")', 'the article');
  const a = (await api(server.url, admin, 'GET', '/api/kb/articles/2')).body;
  await fill(page, 'Title', 'My title');
  const put = await api(server.url, admin, 'PUT', '/api/kb/articles/2', { title: 'Their title', body: a.body, categoryId: a.categoryId, topicId: a.topicId, locale: a.locale, keywords: ['theirs'], note: '', version: a.version });
  assert.equal(put.status, 200, JSON.stringify(put.body));
  await page.key('Enter');
  await focused('article-conflict', 'the question of the article');
});

test('helpdesk-f2-5: the first drawer that closes gives the focus back to its row', { timeout: 90000 }, async () => {
  for (const [route, row, drawer] of [['/audit', 'audit-row-2', 'audit-drawer'], ['/automations/runs', 'automation-runs-row-2', 'run-drawer']]) {
    await openAs('lead', route);
    await page.wait(`!!document.getElementById("${row}")`, 'the rows');
    await viaKeys('#' + row);
    await page.wait(`document.getElementById("${drawer}")?.contains(document.activeElement)`, 'the drawer');
    await page.key('Escape');
    await focused(row, 'the row');
  }
});

test('helpdesk-f2-6: the line a merge writes is in the language of the reader', { timeout: 90000 }, async () => {
  const lead = await openAs('lead', '/');
  const from = await makeTicket(lead, 'Twice');
  const into = await makeTicket(lead, 'Once');
  assert.equal((await api(server.url, lead, 'POST', `/api/tickets/${from}/merge`, { targetId: into })).status, 200);
  for (const [locale, source, target] of [['nb', `Denne saken ble slått sammen med #${into} av Leon Berg.`, `Sak #${from} ble slått sammen med denne saken av Leon Berg.`], ['en', `This ticket was merged into #${into} by Leon Berg.`, `Ticket #${from} was merged into this ticket by Leon Berg.`]]) {
    await openAs('lead', `/tickets/${from}`, locale);
    await has(source, 'main');
    await open(`/tickets/${into}`);
    await has(target, 'main');
  }
});

test('helpdesk-f3-1: a rule without conditions says every ticket, and what the count leaves out, in every place', { timeout: 150000 }, async () => {
  for (const [locale, w] of [
    ['en', { name: 'Name', kind: ['Kind of rule', 'Trigger'], event: ['Event', 'Ticket created'], all: 'Every ticket', closed: 'leaves out closed tickets', never: /open ticket|All rows/i }],
    ['nb', { name: 'Navn', kind: ['Type regel', 'Utløser'], event: ['Hendelse', 'Ny sak'], all: 'Alle saker', closed: 'tar ikke med lukkede saker', never: /åpne saker|Alle rader/i }],
  ]) {
    const cookie = await openAs('lead', '/automations/new', locale);
    await fill(page, w.name, 'Without conditions ' + locale);
    await choose(...w.kind);
    await choose(...w.event);
    await page.click('#automation-next');
    const { count } = (await api(server.url, cookie, 'POST', '/api/automations/match-count', { kind: 'trigger', event: 'ticket.created', combinator: 'all', conditions: [] })).body;
    await has(w.all, '#automation-form-body');
    await has(String(count), '#automation-form-body');
    await has(w.closed, '#automation-form-body');
    assert.doesNotMatch(await text('#automation-form-body'), w.never);
    await page.click('#automation-next');
    const [action, value] = locale === 'en' ? ['Action 1, Action', 'Action 1, Value'] : ['Handling 1, Handling', 'Handling 1, Verdi'];
    await choose(action, locale === 'en' ? 'Set priority' : 'Sett prioritet');
    await choose(value, locale === 'en' ? 'Normal' : 'Normal');
    await page.click('#automation-next');
    await has(String(count), '#automation-dry-run');
    await has(w.all, '#automation-review');
    await has(w.closed, '#automation-dry-run');
    assert.doesNotMatch(await text('#automation-review'), w.never);
    await page.click('#automation-save');
    await page.wait('location.pathname === "/automations"', 'the list');
    await has('Without conditions ' + locale, 'main');
    await has(w.all, 'main');
    assert.doesNotMatch(await text('main'), w.never);
  }
});

test('helpdesk-f3-2: a tag has the colour that the list of colours shows and names', { timeout: 120000 }, async () => {
  const dot = where => page.evaluate(`getComputedStyle(${where}.querySelector(".klar-dot")).backgroundColor`);
  for (const mode of ['light', 'dark']) {
    const cookie = await openAs('lead', '/', 'en');
    assert.ok((await api(server.url, cookie, 'PUT', '/api/preferences', { locale: 'en', mode, density: 'normal' })).status < 300);
    await open('/admin/tags');
    await page.rows('table', { atLeast: 5 });
    const shown = await page.evaluate(`Object.fromEntries(Array.from(document.querySelectorAll('tbody tr')).map(r => [r.cells[1].innerText.trim(), getComputedStyle(r.cells[0].querySelector('.klar-tag .klar-dot')).backgroundColor]))`);
    assert.deepEqual(Object.keys(shown).sort(), ['Amber', 'Blue', 'Green', 'Grey', 'Red']);
    assert.equal(shown.Blue, 'rgb(37, 99, 235)');
    await page.evaluate('Array.from(document.querySelectorAll("main button")).find(b => b.innerText.trim() === "New tag").click()');
    await page.wait(`!!${control('Colour')}`, 'the dialog');
    await page.evaluate(`(() => { const c = ${control('Colour')}; c.focus(); c.click(); })()`);
    await page.wait(`!!${option('Blue')}`, 'the colours');
    for (const name of Object.keys(shown)) assert.equal(await dot(option(name)), shown[name], `${mode}: ${name}`);
  }
});

// The first two steps of the wizard, up to an empty list of conditions.
async function ruleConditions(locale, name) {
  const w = locale === 'en' ? { name: 'Name', kind: ['Kind of rule', 'Trigger'], event: ['Event', 'Ticket created'] } : { name: 'Navn', kind: ['Type regel', 'Utløser'], event: ['Hendelse', 'Ny sak'] };
  await fill(page, w.name, name);
  await choose(...w.kind);
  await choose(...w.event);
  await page.click('#automation-next');
  await page.wait('!!document.querySelector("#automation-form-body [role=radio], #automation-form-body [role=radiogroup] *")', 'the conditions');
}

const pressIn = (scope, words) => page.wait(`(b => !!b && (b.click(), true))(Array.from(document.querySelectorAll(${JSON.stringify(scope + ' button, ' + scope + ' [role=radio], ' + scope + ' label')})).find(b => b.textContent.trim() === ${JSON.stringify(words)}))`, words);
const labelled = words => `document.querySelector('[aria-label=' + CSS.escape(${JSON.stringify(words)}) + ']')`;

async function chooseLabelled(label, words) {
  await page.wait(`(c => !!c && (c.focus(), c.click(), true))(${control(label)} || ${labelled(label)})`, label);
  await page.wait(`(o => !!o && (o.click(), true))(${option(words)})`, words);
  await page.evaluate('new Promise(done => requestAnimationFrame(() => requestAnimationFrame(() => done(true))))');
}

test('helpdesk-g1-1: the wizard tells a team lead nothing of a ticket in a queue he is not in', { timeout: 150000 }, async () => {
  const admin = await openAs('admin', '/');
  const id = await makeTicket(admin, 'SECRET breach at a named customer', { queueId: 6, priority: 'high' });
  for (const [locale, w] of [
    ['en', { gone: 'does not exist', condition: 'Condition', field: ['Field, condition 1', 'Subject'], op: ['Operator, condition 1', 'contains'], value: 'Value, condition 1', none: /\b0 match/, action: ['Action 1, Action', 'Set priority'], to: ['Action 1, Value', 'Normal'] }],
    ['nb', { gone: 'finnes ikke', condition: 'Betingelse', field: ['Felt, betingelse 1', 'Emne'], op: ['Operator, betingelse 1', 'inneholder'], value: 'Verdi, betingelse 1', none: /\b0 treff/, action: ['Handling 1, Handling', 'Sett prioritet'], to: ['Handling 1, Verdi', 'Normal'] }],
  ]) {
    await openAs('lead', `/tickets/${id}`, locale);
    await has(w.gone);
    for (const who of ['lead', 'admin']) {
      await openAs(who, '/automations/new', locale);
      await ruleConditions(locale, `Fishing ${who} ${locale}`);
      await pressIn('#automation-form-body', w.condition);
      await chooseLabelled(...w.field);
      await chooseLabelled(...w.op);
      await page.wait(`(c => !!c && (c.focus(), true))(${control(w.value)} || ${labelled(w.value)})`, 'the value');
      await page.send('Input.insertText', { text: 'breach' });
      if (who === 'lead') await page.wait(`${w.none}.test(document.querySelector("#automation-form-body").innerText)`, 'no match');
      else await page.wait('/\\b1 (match|treff)/.test(document.querySelector("#automation-form-body").innerText)', 'one match for the administrator');
      await page.click('#automation-next');
      await choose(...w.action);
      await choose(...w.to);
      await page.click('#automation-next');
      await page.wait(`/\\b${who === 'lead' ? 0 : 1} (ticket|sak)/.test(document.querySelector("#automation-dry-run")?.innerText || "")`, 'the dry run');
      assert.equal((await text('body')).includes('SECRET'), who === 'admin', `${who} ${locale}`);
    }
  }
});

test('helpdesk-g1-2 and g1-3: the audit log says what happened to a person, and that nobody was signed in', { timeout: 150000 }, async () => {
  const rows = () => page.evaluate('Array.from(document.querySelectorAll("tbody tr")).slice(0, 4).map(r => Array.from(r.cells).slice(1).map(c => c.innerText.trim()))');
  for (const [locale, person, w] of [
    ['en', 'Ada Lindqvist', { off: 'Deactivate', role: ['Role', 'Editor'], rows: [['User changed', 'Role: agent → editor'], ['User reactivated', 'Active: no → yes'], ['User deactivated', 'Active: yes → no']], nobody: ['Not signed in', 'Failed sign-in', 'User', 'Failed sign-in for agent@helpdesk.test'], drawer: ['Role', 'agent', 'editor'] }],
    ['nb', 'Jonas', { off: 'Deaktiver', role: ['Rolle', 'Redaktør'], rows: [['Bruker endret', 'Rolle: agent → redaktør'], ['Bruker aktivert igjen', 'Aktiv: nei → ja'], ['Bruker deaktivert', 'Aktiv: ja → nei']], nobody: ['Ikke innlogget', 'Mislykket innlogging', 'Bruker', 'Mislykket innlogging for agent@helpdesk.test'], drawer: ['Rolle', 'agent', 'redaktør'] }],
  ]) {
    const refused = await fetch(server.url + '/api/session', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email: 'agent@helpdesk.test', password: 'not-the-password' }) });
    assert.equal(refused.status, 401);
    const cookie = await openAs('admin', '/audit', locale);
    await page.rows('table', { atLeast: 4 });
    const failed = (await rows()).find(r => r[1] === w.nobody[1]);
    assert.deepEqual(failed, w.nobody);
    const { id, name } = (await api(server.url, cookie, 'GET', '/api/users')).body.items.find(u => u.name.startsWith(person));
    await open(`/admin/users/${id}`);
    await page.click('#user-deactivate');
    await pressIn('[aria-modal=true]', w.off);
    await page.wait('!!document.querySelector("#user-reactivate")', 'deactivated');
    await page.click('#user-reactivate');
    await page.wait('!!document.querySelector("#user-deactivate")', 'reactivated');
    await choose(...w.role);
    await page.click('#user-save');
    await page.wait(`fetch("/api/users").then(r => r.json()).then(b => b.items.find(u => u.id === ${id}).role === "editor")`, 'the role is saved');
    await open('/audit');
    await page.rows('table', { atLeast: 4 });
    const newest = await rows();
    w.rows.forEach(([action, change], i) => {
      assert.equal(newest[i][1], action);
      assert.equal(newest[i][3], `${name} · ${change}`);
    });
    await page.click('tbody tr');
    await page.wait('!!document.querySelector("[role=dialog]")', 'the drawer');
    for (const words of w.drawer) await has(words, '[role=dialog]');
  }
});

test('helpdesk-g1-4: Status is Closed counts the same tickets with Any as with All', { timeout: 120000 }, async () => {
  for (const [locale, w] of [
    ['en', { all: 'All', any: 'Any', condition: 'Condition', value: ['Value, condition 1', 'Closed'], note: 'unless a condition asks for the status Closed' }],
    ['nb', { all: 'Alle', any: 'Minst én', condition: 'Betingelse', value: ['Verdi, betingelse 1', 'Lukket'], note: 'med mindre en betingelse ber om statusen Lukket' }],
  ]) {
    const cookie = await openAs('lead', '/automations/new', locale);
    const closed = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=1&status=closed')).body.total;
    assert.ok(closed > 0);
    await ruleConditions(locale, 'Closed ' + locale);
    await pressIn('#automation-form-body', w.condition);
    await chooseLabelled(...w.value);
    await page.key('Escape');
    const counted = `new RegExp("(^|\\\\s)${closed}\\\\s+(match|treff)").test(document.querySelector("#automation-form-body").innerText)`;
    await page.wait(counted, 'the count with All');
    await pressIn('#automation-form-body', w.any);
    await page.evaluate('new Promise(done => setTimeout(() => done(true), 900))');
    await page.wait(counted, 'the count with Any');
    await has(w.note, '#automation-form-body');
  }
});

// The fields a write takes, of what a read answers.
const only = (from, ...names) => Object.fromEntries(names.map(name => [name, from[name]]));
const planInput = plan => only(plan, 'name', 'calendarId', 'matchPlan', 'matchQueueId', 'active', 'version', 'targets');

test('helpdesk-g2-1 and g2-2: a queue somebody may not know of has no name, no number and no macro', { timeout: 240000 }, async () => {
  const admin = await openAs('admin', '/macros/new');
  await fill(page, 'Name', 'Breach notice');
  await choose('Visible to', 'Security and privacy');
  await page.click('#macro-form-body textarea');
  await page.send('Input.insertText', { text: 'We have locked your account.' });
  await page.click('#macro-submit');
  await page.wait('location.pathname === "/macros"', 'the macro is saved');
  await has('Breach notice');
  const macro = (await api(server.url, admin, 'GET', '/api/macros')).body.items.find(m => m.name === 'Breach notice').id;
  const rule = await api(server.url, admin, 'POST', '/api/automations', { name: 'Restricted urgent', kind: 'trigger', event: 'ticket.created', combinator: 'all', conditions: [{ field: 'queue', op: 'is', values: ['6'] }], actions: [{ kind: 'setQueue', value: '6' }, { kind: 'sendReply', value: String(macro) }], active: true });
  assert.equal(rule.status, 201, JSON.stringify(rule.body));
  const plan = (await api(server.url, admin, 'GET', '/api/sla/plans')).body.items[0];
  assert.equal((await api(server.url, admin, 'PUT', `/api/sla/plans/${plan.id}`, { ...planInput(plan), matchPlan: 'enterprise', matchQueueId: 6 })).status, 200);
  assert.equal((await api(server.url, admin, 'POST', '/api/views', { name: 'Theirs', params: 'queue=6', json: '', shared: true })).status, 201);

  for (const [locale, w] of [
    ['en', { visible: 'Visible to', when: 'Queue is a restricted queue', does: 'Does: Move to a restricted queue, Send a macro that is not in your list', sla: 'Applies to organisations on Enterprise and a restricted queue', queue: 'Restricted queue', chosen: 'Macro that is not in your list', match: /match/, view: 'Queue is Restricted queue' }],
    ['nb', { visible: 'Synlig for', when: 'Kø er en begrenset kø', does: 'Gjør: Flytt til en begrenset kø, Send en makro som ikke er i listen din', sla: 'Gjelder organisasjoner på Storbedrift og en begrenset kø', queue: 'Begrenset kø', chosen: 'Makro som ikke er i listen din', match: /treff/, view: 'Kø er Begrenset kø' }],
  ]) {
    await openAs('lead', '/macros', locale);
    await page.rows('table', { atLeast: 4 });
    const list = await text('body');
    assert.ok(!list.includes('Security and privacy') && !list.includes('Breach notice'), list.slice(0, 1500));
    await open(`/macros/${macro}`);
    await page.wait('!document.querySelector("[aria-busy=true]")', 'the answer');
    assert.ok(!/Breach notice|locked your account|Security and privacy/.test(await text('body')), await text('main'));

    await open('/automations');
    await has(w.when, '#automation-rules');
    await has(w.does, '#automation-rules');
    // In the editor the queue and the macro of the rule are chosen, and stay so.
    await open(`/automations/${rule.body.id}`);
    await page.wait('!!document.querySelector("#automation-next")', 'the wizard');
    await page.click('#automation-next');
    await has(w.queue, '#automation-form-body');
    await page.wait(`${w.match}.test(document.querySelector("#automation-form-body").innerText)`, 'the count');
    await page.click('#automation-next');
    await has(w.chosen, '#automation-actions');
    await has(w.queue, '#automation-actions');
    await page.click('#automation-next');
    await page.wait('!!document.querySelector("#automation-dry-run")', 'the review');
    await has(w.when, '#automation-form-body');
    assert.ok(!/Security and privacy|Breach notice|locked your account/.test(await text('body')));

    await open('/sla');
    await has(w.sla, '#sla-plans');
    await open(`/sla/plan/${plan.id}`);
    await has(w.queue, '#sla-plan-form');
    await open('/views');
    await has(w.view, '#views-body');
    await open('/tickets?view=Theirs');
    await page.wait(`document.body.innerText.includes(${JSON.stringify(w.queue)})`, 'the filter says it');
    assert.deepEqual(await checkPage(page), []);
  }
});

test('helpdesk-g2-3 and g2-4: the audit log says queues, weekdays and one ticket as the pages do', { timeout: 240000 }, async () => {
  const newest = () => page.evaluate('Array.from(document.querySelectorAll("tbody tr")).slice(0, 4).map(r => Array.from(r.cells).slice(1).map(c => c.innerText.trim())).map(c => [c[1], c[3]])');
  for (const [locale, w] of [
    ['nb', { queue: ['Køen', 'Billing'], closes: ['Mandag stenger', '15:30'], restricted: 'Begrenset kø', edit: 'Rediger', set: 'Sett prioritet: Haster',
      rows: [['Kø endret', 'Billing · Begrenset: nei → ja'], ['Åpningstider endret', 'Mandag 08:00–15:30'], ['SLA-avtale endret', 'Gjelder kø: Alle køer → Billing'], ['Masseendring', 'Prioritet satt: 1 sak']] }],
    ['en', { queue: ['The queue', 'Billing'], closes: ['Monday closes', '15:30'], restricted: 'Restricted queue', edit: 'Edit', set: 'Set priority: High',
      rows: [['Queue changed', 'Billing · Restricted: no → yes'], ['Business hours changed', 'Monday 08:00–15:30'], ['SLA plan changed', 'Applies to queue: Any queue → Billing'], ['Bulk change', 'Priority set: 1 ticket']] }],
  ]) {
    const cookie = await openAs('admin', '/tickets', locale);
    // What the case before, or the other language, left behind.
    const [plan] = (await api(server.url, cookie, 'GET', '/api/sla/plans')).body.items;
    assert.equal((await api(server.url, cookie, 'PUT', `/api/sla/plans/${plan.id}`, { ...planInput(plan), matchQueueId: null })).status, 200);
    const calendar = (await api(server.url, cookie, 'GET', '/api/calendars')).body.items.find(c => c.id === 3);
    assert.equal((await api(server.url, cookie, 'PUT', '/api/calendars/3', { ...only(calendar, 'holidays', 'version'), hours: calendar.hours.map(h => h.weekday === 1 ? { ...h, closeMinute: 17 * 60 } : h) })).status, 200);
    const billing = (await api(server.url, cookie, 'GET', '/api/queues')).body.items.find(q => q.name === 'Billing');
    assert.equal((await api(server.url, cookie, 'PUT', `/api/queues/${billing.id}`, { ...only(billing, 'name', 'description', 'version'), restricted: false })).status, 200);

    await page.rows('table', { atLeast: 1 });
    await page.click('tbody input[type=checkbox]');
    await page.click('#bulk-menu-trigger');
    await page.wait(`(i => !!i && (i.click(), true))(Array.from(document.querySelectorAll('[role=menuitem]')).find(i => i.innerText.trim() === ${JSON.stringify(w.set)}))`, w.set);
    await page.wait('!!document.querySelector("#bulk-result-summary")', 'the result');

    await open(`/sla/plan/${plan.id}`);
    await choose(...w.queue);
    await page.click('#sla-plan-save');
    await page.wait('fetch("/api/sla/plans").then(r => r.json()).then(b => b.items[0].matchQueueId === 1)', 'the plan is saved');
    await open('/sla/calendar/3');
    await fill(page, ...w.closes);
    await page.click('#sla-calendar-save');
    await page.wait('fetch("/api/calendars").then(r => r.json()).then(b => b.items.find(c => c.id === 3).hours[0].closeMinute === 930)', 'the hours are saved');
    await open('/admin/queues');
    await page.rows('table', { atLeast: 4 });
    await pressIn('tbody', w.edit);
    await page.wait(`!!${control(w.restricted)}`, 'the form');
    await page.evaluate(`${control(w.restricted)}.click()`);
    await page.click('#queue-save');
    await page.wait('fetch("/api/queues").then(r => r.json()).then(b => b.items.find(q => q.name === "Billing").restricted)', 'the queue is saved');

    await open('/audit');
    await page.rows('table', { atLeast: 4 });
    const rows = await newest();
    w.rows.forEach(([action, words], i) => {
      assert.equal(rows[i][0], action);
      assert.ok(rows[i][1].includes(words), rows[i][1]);
      assert.ok(!/(^|, |: )\d \d\d:\d\d-|\bany\b|Skjermet|1 (tickets|saker)/.test(rows[i][1]), rows[i][1]);
    });
  }
});
