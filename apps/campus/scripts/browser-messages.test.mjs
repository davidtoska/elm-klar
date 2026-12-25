// Campus browser case J15 (S25, messages to guardians): the registrar writes to group 10A, the live
// count equals the API's, the message is sent, the guardian finds it unread in the portal inbox,
// opening it marks it read, the office detail shows 1 read. One server and one browser for the file.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, signIn, toast, checkPage, problems, englishBrowser } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  await englishBrowser(page);
});

after(async () => {
  await page?.close();
  await server?.close();
});

const expected = /status of 40[149]|status of 422|Failed to load resource/;

test('J15 messages: compose to a group, count, send, the guardian reads it, the office sees 1 read', { timeout: 120000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const kari = await apiSignIn(server.url, people.kari);
  const groups = (await api(server.url, marte, 'GET', '/api/groups')).body;
  const group = (groups.items ?? groups).find((g) => g.name === '10A');
  assert.ok(group, 'group 10A exists in the seed');
  const asked = (await api(server.url, marte, 'POST', '/api/messages/audience-count', { audience: [{ kind: 'group', id: group.id }] })).body;
  assert.ok(asked.guardians > 0);
  const unreadBefore = (await api(server.url, kari, 'GET', '/api/portal/messages')).body.unread;

  await signIn(page, server.url, people.marte, '/messages/new');
  await see(page, 'New message');
  await page.wait('!!document.querySelector("#message-subject")', 'the compose form');
  assert.deepEqual(await checkPage(page), []);
  await page.text('#message-subject', 'J15 Swimming day');
  await page.click('#message-body textarea, textarea#message-body');
  await page.send('Input.insertText', { text: 'Bring a **towel**.' });

  // the audience: search the tree for the group, tick it
  await page.click('#message-audience');
  await page.text('#message-audience-search', '10A');
  await page.wait('Array.from(document.querySelectorAll("[role=treeitem]")).some(e => e.textContent.includes("Group 10A"))', 'the group in the tree');
  await page.click('[role=treeitem] input[type=checkbox], [role=treeitem] [role=checkbox]', 'Group 10A').catch(async () => {
    await page.click('[role=treeitem]', 'Group 10A');
  });
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'Escape', code: 'Escape' });
  await see(page, `Recipients: ${asked.guardians} ${asked.guardians === 1 ? 'guardian' : 'guardians'}; ${asked.norwegian} Norwegian, ${asked.english} English`);

  await page.click('#message-send');
  await see(page, 'Send the message?');
  await page.click('button', 'Send the message');
  await page.wait('/^\\/messages\\/\\d+$/.test(location.pathname)', 'the sent message');
  await toast(page, 'Message sent');
  assert.equal(await page.evaluate('document.body.innerText.includes("Student saved")'), false, 'the title is about the message (campus-1-10, 2-9)');
  await see(page, 'Read by recipients');
  await see(page, `0 / ${asked.guardians}`);
  const id = Number(await page.evaluate('location.pathname.split("/").pop()'));

  // a sent message cannot be edited
  const edit = await api(server.url, marte, 'PUT', `/api/messages/${id}`, { version: 2, subject: 'x', body: 'y', audience: [] });
  assert.equal(edit.status, 409);
  assert.equal(edit.body.code, 'alreadySent');

  // the guardian: one more unread, opening it marks it read
  await signIn(page, server.url, people.kari, '/portal/messages');
  await see(page, 'J15 Swimming day');
  assert.equal((await api(server.url, kari, 'GET', '/api/portal/messages')).body.unread, unreadBefore + 1);
  await page.click('#message-' + id);
  await see(page, 'Bring a');
  await page.wait(`(async () => (await (await fetch('/api/portal/messages')).json()).unread === ${unreadBefore})()`, 'the message to be read').catch(() => {});
  assert.equal((await api(server.url, kari, 'GET', '/api/portal/messages')).body.unread, unreadBefore);

  // the office detail: one read
  await signIn(page, server.url, people.marte, `/messages/${id}`);
  await see(page, `1 / ${asked.guardians}`);
  const recipients = (await api(server.url, marte, 'GET', `/api/messages/${id}/recipients`)).body.items;
  assert.equal(recipients.filter((r) => r.readAt).length, 1);
  assert.deepEqual(problems(page, expected), []);
});

test('campus-1-2 a saved draft is sent: the question closes, the sent message shows, with the school\'s time (campus-1-13) and no Sent date before that (campus-1-19)', { timeout: 120000 }, async () => {
  const ingrid = await apiSignIn(server.url, people.ingrid);
  const draft = (await api(server.url, ingrid, 'GET', '/api/messages')).body.items.find((m) => m.subject === 'Homework club moves to room B205');
  assert.equal(draft.status, 'draft', 'the seeded draft');
  await signIn(page, server.url, people.ingrid, '/messages');
  await see(page, draft.subject);
  const row = await page.evaluate(`[...document.querySelectorAll('tbody tr')].find((r) => r.innerText.includes(${JSON.stringify(draft.subject)})).innerText`);
  assert.doesNotMatch(row, /2026/, 'a draft has no Sent date: ' + row);
  await page.click('tbody a', draft.subject);
  await page.wait(`location.pathname === "/messages/${draft.id}" && !!document.querySelector("#message-send")`, 'the draft in the form');
  await page.click('#message-send');
  await see(page, 'Send the message?');
  await page.click('button', 'Send the message');
  await toast(page, 'Message sent');
  await page.wait('!document.querySelector("[role=alertdialog]")', 'the question to close');
  await page.wait('!document.querySelector("#message-send") && document.body.innerText.includes("Read by recipients")', 'the sent message in place of the form');
  assert.equal(await page.evaluate('location.pathname'), `/messages/${draft.id}`);
  const text = await page.evaluate('document.querySelector("main").innerText');
  assert.match(text, /10:20/, 'the time of the school\'s clock');
  assert.doesNotMatch(text, /UTC/);
  assert.equal((await api(server.url, ingrid, 'GET', `/api/messages/${draft.id}`)).body.status, 'sent');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, expected), []);
});

test('J15b messages: a guardian reads the Norwegian version, a student list selection starts a message, the tab lists it', { timeout: 120000 }, async () => {
  // the students list: select a row, "Message guardians" opens the composer with the selection
  await signIn(page, server.url, people.marte, '/students');
  await page.wait('!!document.querySelector("tbody input[type=checkbox]")', 'the student rows');
  await page.evaluate('document.querySelector("tbody input[type=checkbox]").click()');
  await page.click('#bulk-message');
  await page.wait('location.pathname === "/messages/new" && location.search.startsWith("?students=")', 'the composer');
  await see(page, 'Also to the guardians of 1 selected student.');
  await see(page, 'Recipients: ');

  // the Messages tab of a student in 10A lists the message the guardian was sent
  const marte = await apiSignIn(server.url, people.marte);
  const emma = (await api(server.url, marte, 'GET', '/api/students?q=Emma%20Haugen')).body.items[0];
  const tab = (await api(server.url, marte, 'GET', `/api/students/${emma.id}/messages`)).body;
  assert.ok(tab.items.length >= 1);
  await signIn(page, server.url, people.marte, `/students/${emma.id}?tab=messages`);
  await page.click('[role=tab]', 'Messages');
  await see(page, tab.items[0].subject);
  assert.deepEqual(problems(page, expected), []);

  // (last, because the language is kept) Omar's language is Norwegian: the seeded winter concert message has a Norwegian version
  await signIn(page, server.url, people.omar, '/portal/messages');
  await see(page, 'Vinterkonsert og siste skoledag før ferien');
});
