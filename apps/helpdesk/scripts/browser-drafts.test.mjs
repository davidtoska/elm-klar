import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, problems } from './server.mjs';

// What is typed in the reply box is never lost, and never sent from outside the box: another
// ticket opened before the draft was saved, a ticket opened again, a send that was refused,
// and Ctrl+Enter with the focus somewhere else.
let server;
let page;
let cookie;

const ADA = { email: 'agent@helpdesk.test', password: 'helpdesk-agent-1', name: 'Ada Lindqvist' };
const body = 'document.getElementById("reply-body")?.value';

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  cookie = await sessionCookie(server.url, ADA.email, ADA.password);
  await open('/');
  await page.wait('!!document.querySelector("#sign-in-submit")', 'the sign-in page');
  await fill(page, 'Email', ADA.email);
  await fill(page, 'Password', ADA.password);
  await page.click('#sign-in-submit');
  await page.wait(`!document.querySelector("#sign-in-submit") && document.body.innerText.includes(${JSON.stringify(ADA.name)})`, 'Ada signed in');
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

async function open(route) {
  await page.send('Page.navigate', { url: server.url + route });
  await page.wait('location.origin === ' + JSON.stringify(new URL(server.url).origin) + ' && document.readyState === "complete"', 'the page to load');
}

const mine = async () => (await api(server.url, cookie, 'GET', '/api/inbox?view=mine&pageSize=30')).body.items;
const detail = async id => (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body;
const row = id => `#inbox-queue-item-${id}`;

async function choose(id) {
  await page.click(row(id));
  await page.wait(`new URLSearchParams(location.search).get("t") === "${id}" && Array.from(document.querySelectorAll("h2")).some(h => h.textContent.startsWith("#${id} ")) && !!document.getElementById("reply-body")`, `ticket ${id}`);
}

async function until(read, ok, what) {
  let value;
  for (let i = 0; i < 60; i++) {
    value = await read();
    if (ok(value)) return value;
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  assert.fail(`${what}: ${JSON.stringify(value)}`);
}

test('Another ticket is opened right after typing: the text is saved, and is there on the way back', { timeout: 60000 }, async () => {
  page.errors.length = 0;
  const [a, b] = (await mine()).filter(i => !i.hasDraft);
  await open(`/inbox/mine?t=${a.id}`);
  await page.wait(`${body} !== undefined`, 'the reply box');
  const text = `Half an answer ${Date.now()}`;
  await fill(page, 'Message', text);
  await choose(b.id);
  assert.equal(await page.evaluate(body), '', 'the other ticket has a box of its own');
  await until(async () => (await detail(a.id)).draft?.body, v => v === text, 'the draft of the ticket that was left');
  await choose(a.id);
  assert.equal(await page.evaluate(body), text);

  // The ticket is opened for the second time: its next draft is a write of its own.
  await fill(page, 'Message', text + ' and more');
  await page.wait('/Draft saved \\d|could not/.test(document.body.innerText)', 'the draft is saved or refused');
  // The line may still tell of the first draft, so the server is asked until it has the second.
  await until(async () => (await detail(a.id)).draft?.body, v => v === text + ' and more', 'the second draft');
  await page.key('Enter', 2);
  await until(async () => (await detail(a.id)).messages.at(-1).body, v => v === text + ' and more', 'the reply');
  assert.deepEqual(problems(page), []);
});

test('A send that is refused keeps the text on the server too, also when it was typed just before', { timeout: 60000 }, async () => {
  page.errors.length = 0;
  const target = (await mine()).find(i => !i.hasDraft && i.status !== 'solved');
  await open(`/tickets/${target.id}`);
  await page.wait(`${body} !== undefined`, 'the reply box');
  const lead = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const note = await api(server.url, lead, 'POST', `/api/tickets/${target.id}/messages`, { body: 'A colleague was here first.', internal: true });
  assert.equal(note.status, 201, JSON.stringify(note.body));
  const text = `Refused once ${Date.now()}`;
  await fill(page, 'Message', text);
  await page.key('Enter', 2);
  await page.wait('!!document.getElementById("activity-review")', 'the new activity');
  await until(async () => (await detail(target.id)).draft?.body, v => v === text, 'the draft after the refused send');
  await open(`/tickets/${target.id}`);
  await page.wait(`${body} === ${JSON.stringify(text)}`, 'the text after a reload');
  assert.deepEqual(problems(page, /status of 409.*\/messages/), []);
});

test('Ctrl+Enter sends from the reply box only: not from the search of the queue, nor while a narrow page shows the list', { timeout: 60000 }, async () => {
  page.errors.length = 0;
  const target = (await mine())[0];
  const text = `Not finished ${Date.now()}`;
  assert.equal((await api(server.url, cookie, 'PUT', `/api/tickets/${target.id}/draft`, { body: text, internal: false })).status, 200);
  await open(`/inbox/mine?t=${target.id}`);
  await page.wait(`${body} === ${JSON.stringify(text)}`, 'the draft');
  const count = (await detail(target.id)).messages.length;
  await page.evaluate('document.querySelector("#inbox-queue input").focus()');
  await page.key('Enter', 2);
  await page.setViewport(390, 844, { mobile: true });
  try {
    await page.wait('document.getElementById("reply-body").getClientRects().length === 0', 'the list alone');
    await page.key('Enter', 2);
    await new Promise(resolve => setTimeout(resolve, 700));
    const after = await detail(target.id);
    assert.deepEqual([after.messages.length, after.draft?.body], [count, text], 'nothing was sent');
    await page.click(row(target.id));
    await page.wait('document.getElementById("reply-body").getClientRects().length > 0', 'the reply box');
    await page.click('#reply-body');
    await page.key('Enter', 2);
    await until(async () => (await detail(target.id)).messages.at(-1).body, v => v === text, 'the reply sent from its box');
  } finally {
    await page.resetViewport();
  }
  assert.deepEqual(problems(page), []);
});

test('Narrow: r shows the ticket and puts the focus in its reply box, Escape goes back to the row in the list', { timeout: 60000 }, async () => {
  page.errors.length = 0;
  const target = (await mine())[0];
  await page.setViewport(390, 844, { mobile: true });
  try {
    await open(`/inbox/mine?t=${target.id}`);
    await page.wait('document.getElementById("reply-body")?.getClientRects().length === 0', 'the list alone');
    await page.key('r');
    await page.wait('document.activeElement?.id === "reply-body" && document.activeElement.getClientRects().length > 0', 'the focus in the reply box');
    await page.key('Escape');
    await page.wait(`document.activeElement?.id === "inbox-queue-item-${target.id}" && document.activeElement.getClientRects().length > 0`, 'the focus on the row');
  } finally {
    await page.resetViewport();
  }
  assert.deepEqual(problems(page), []);
});
