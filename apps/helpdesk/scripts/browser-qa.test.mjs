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
  await page.wait(words ? `!!${option(words)}` : '!!document.querySelector("[role=option]")', words ?? 'the choices');
  await page.evaluate(`${words ? option(words) : 'document.querySelector("[role=option]")'}.click()`);
}

async function makeTicket(cookie, subject, more = {}) {
  const made = await api(server.url, cookie, 'POST', '/api/tickets', { subject, body: 'Something is wrong.', priority: 'normal', channel: 'email', customerId: 2, queueId: 1, tags: [], ...more });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  return made.body.ticket.id;
}

test('helpdesk-1-1: a good file that waits beside a refused one stops the reply and the new ticket', { timeout: 120000 }, async () => {
  const cookie = await openAs('agent', '/');
  const id = await makeTicket(cookie, 'Mixed files');
  await open(`/tickets/${id}`);
  await page.click('#reply-body');
  await page.send('Input.insertText', { text: 'Here is the export.' });
  await page.click('#attach-files');
  await page.setFileInputFiles('#composer input[type=file]', [file['good.csv'], file['bad.exe']]);
  await has('good.csv', '#composer');
  await page.evaluate('document.querySelector("#reply-body").focus()');
  await page.key('Enter', 2);
  await has('Not added yet: good.csv. Remove bad.exe and press "Add file to queue"', '#composer');
  assert.equal(await page.evaluate('document.querySelector("#reply-body").value'), 'Here is the export.', 'the text is still there');
  assert.equal((await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.messages.length, 1, 'nothing was sent');
  const add = `Array.from(document.querySelectorAll('#composer button')).find(b => b.innerText.trim() === 'Add file to queue')`;
  await page.click('#reply-files-choose-remove-1');
  await page.wait(`!!${add} && !${add}.disabled && ${add}.getAttribute('aria-disabled') !== 'true'`, 'the button the message names');
  await page.evaluate(`${add}.click()`);
  await page.wait('!!document.querySelector("#composer button[id$=-remove]") && !document.querySelector("#composer").innerText.includes("Not added yet")', 'the file in the list and the message gone');
  await page.evaluate('document.querySelector("#reply-body").focus()');
  await page.wait('/completed|uploaded|complete/i.test(document.querySelector("#reply-files").innerText)', 'the upload');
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
  await page.click('#new-ticket-submit');
  await has('Not added yet: good.csv', '#new-ticket-form');
  assert.equal(await page.evaluate('location.pathname'), '/tickets/new');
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
