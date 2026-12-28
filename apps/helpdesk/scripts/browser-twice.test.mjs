import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, loseFirst, problems } from './server.mjs';

// The same action twice without a reload. Every write has an idempotency key of its own: a
// page that counted its writes from zero each time it was opened would send a used key with
// another body, and the server refuses that. And a view that is shared keeps its pin.
let server;
let page;

const ADMIN = { email: 'admin@helpdesk.test', password: 'helpdesk-admin-1' };
const LEAD = { email: 'lead@helpdesk.test', password: 'helpdesk-lead-1' };

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

async function signIn(route, person) {
  await page.send('Page.navigate', { url: server.url + '/' });
  await page.wait('location.origin === ' + JSON.stringify(new URL(server.url).origin) + ' && (document.querySelector("#sign-in-submit") || document.querySelector("h1"))', 'a page');
  await page.evaluate('fetch("/api/session", { method: "DELETE", headers: { "Idempotency-Key": "out-" + Math.random() } }).then(() => null)');
  await page.send('Page.navigate', { url: server.url + route });
  await page.wait('!!document.querySelector("#sign-in-submit")', 'the sign-in page');
  await fill(page, 'Email', person.email);
  await fill(page, 'Password', person.password);
  await page.click('#sign-in-submit');
  await page.wait('!document.querySelector("#sign-in-submit")', 'signed in');
  page.errors.length = 0;
}

// Another address in the same page: the application and its state stay.
async function go(route) {
  await page.evaluate(`(() => { history.pushState(null, '', ${JSON.stringify(route)}); dispatchEvent(new PopStateEvent('popstate')); })()`);
}

const text = words => `document.body.innerText.includes(${JSON.stringify(words)})`;

test('The assistant proposes on one ticket and then on another', { timeout: 60000 }, async () => {
  await signIn('/inbox', LEAD);
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const made = [];
  for (const n of [1, 2]) made.push((await api(server.url, cookie, 'POST', '/api/tickets', { subject: `Charged twice ${n}`, body: 'My card was charged twice for the invoice.', priority: 'normal', channel: 'email', customerId: 5, queueId: 1 })).body.ticket.id);
  for (const id of made) {
    await go(`/tickets/${id}/assist`);
    await page.wait(`document.querySelector("h1")?.textContent.startsWith("#${id} ") && !!document.querySelector("#assist-generate")`, `the assistant of ${id}`);
    await page.click('#assist-generate');
    await page.wait('!!document.querySelector("#assist-approve-all") || !!document.querySelector("#assist-error")', 'an answer');
    assert.equal(await page.evaluate('document.querySelector("#assist-error")?.innerText ?? ""'), '');
  }
  assert.deepEqual(problems(page), []);
});

test('Two new customers from the dialog of the new-ticket form', { timeout: 60000 }, async () => {
  await signIn('/tickets/new', ADMIN);
  const cookie = await sessionCookie(server.url, ADMIN.email, ADMIN.password);
  for (const n of [1, 2]) {
    await page.wait('!!document.querySelector("#new-ticket-customer-add")', 'the form');
    await page.click('#new-ticket-customer-add');
    await page.wait('!!document.querySelector("[role=dialog] #customer-form")', 'the dialog');
    await fill(page, 'Name', `Twice Customer ${n}`);
    await fill(page, 'Email', `twice.${n}@example.test`);
    await page.evaluate(`(() => { const l = Array.from(document.querySelectorAll('[role=dialog] label')).find(x => x.textContent.trim().startsWith('Organisation')); (l.control || document.getElementById(l.htmlFor)).click(); })()`);
    await page.wait('!!document.querySelector("[role=option]")', 'the organisations');
    await page.evaluate('document.querySelector("[role=option]").click()');
    await page.click('#customer-submit');
    await page.wait('!document.querySelector("[role=dialog]")', `customer ${n} saved`);
  }
  assert.equal((await api(server.url, cookie, 'GET', '/api/customers?q=twice.')).body.total, 2);
  assert.deepEqual(problems(page), []);
});

test('A new password for one user and then for another', { timeout: 60000 }, async () => {
  await signIn('/', ADMIN);
  const cookie = await sessionCookie(server.url, ADMIN.email, ADMIN.password);
  const made = [];
  for (const n of [1, 2]) {
    const answer = await api(server.url, cookie, 'POST', '/api/users', { name: `Twice User ${n}`, email: `twice.user${n}@helpdesk.test`, role: 'agent', queues: [1], password: 'first-password-1' });
    assert.ok(answer.status < 300, JSON.stringify(answer.body));
    made.push((answer.body.user ?? answer.body).id);
  }
  for (const id of made) {
    await go(`/admin/users/${id}`);
    await page.wait(`location.pathname.endsWith("/${id}") && !!document.querySelector("#password-save") && document.querySelector("#password-form input").value === ""`, 'the password card');
    await page.evaluate('document.querySelector("#password-form input").focus()');
    await page.send('Input.insertText', { text: `second-password-${id}` });
    await page.click('#password-save');
    await page.wait(text('Password changed.'), `the password of ${id}`);
  }
  assert.deepEqual(problems(page), []);
});

test('Sharing a pinned view from the list of views keeps the pin', { timeout: 60000 }, async () => {
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const made = await api(server.url, cookie, 'POST', '/api/views', { name: 'Pinned one', json: '', params: 'priority=urgent', shared: false, pinned: true, version: 0 });
  assert.ok(made.status < 300, JSON.stringify(made.body));
  await signIn('/tickets', LEAD);
  await page.wait('Array.from(document.querySelectorAll("button")).some(b => b.innerText.trim() === "Saved views")', 'the saved views');
  await page.evaluate('Array.from(document.querySelectorAll("button")).find(b => b.innerText.trim() === "Saved views").click()');
  const toggle = 'document.querySelector(\'button[aria-label="Shared: Pinned one"]\')';
  await page.wait(`!!${toggle}`, 'the Shared toggle');
  await page.evaluate(`${toggle}.click()`);
  await page.wait(`${toggle}.getAttribute("aria-pressed") === "true"`, 'the toggle pressed');
  let row;
  for (let i = 0; i < 40 && !row?.shared; i++) {
    row = (await api(server.url, cookie, 'GET', '/api/views')).body.items.find(v => v.name === 'Pinned one');
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  assert.deepEqual([row.shared, row.pinned], [true, true]);
  assert.deepEqual(problems(page), []);
});

test('A reply whose answer was lost is sent once, also when the ticket was read again before the second press', { timeout: 120000 }, async () => {
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const { id } = (await api(server.url, cookie, 'POST', '/api/tickets', { subject: 'Sent once', body: 'Where is my refund?', priority: 'normal', channel: 'email', customerId: 5, queueId: 1 })).body.ticket;
  await signIn(`/tickets/${id}`, LEAD);
  await page.wait('!!document.getElementById("reply-body")', 'the reply box');
  await loseFirst(page, `/api/tickets/${id}/messages`, id);
  const reply = `We have refunded you. ${Date.now()}`;
  await fill(page, 'Message', reply);
  await page.click('#send-reply-main');
  await page.wait('window.__lost === 1', 'the lost answer');
  const replies = async () => (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.messages.filter(m => m.body === reply).length;
  assert.equal(await replies(), 1, 'the server had stored it');
  await page.wait('window.__read > 0', 'the ticket read again, with the reply in it');
  await page.wait('/Draft saved \\d/.test(document.body.innerText)', 'the text kept as a draft');
  await page.click('#send-reply-main');
  await page.wait('document.getElementById("reply-body").value === ""', 'the box empty: it was sent');
  assert.equal(await replies(), 1, 'and not once more');
  let draft;
  for (let i = 0; i < 40; i++) {
    draft = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.draft;
    if (draft === null) break;
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  assert.equal(draft, null, 'no draft of what was sent waits for the next visit');
  assert.deepEqual(problems(page), []);
});
