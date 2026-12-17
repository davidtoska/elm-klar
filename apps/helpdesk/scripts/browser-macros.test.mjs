import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, problems } from './server.mjs';

// S28: macros in the customer's language. The list grouped by queue, the editor with its
// unknown-placeholder problem on the body field, a macro with three actions applied from the
// ticket page, and the Norwegian text for a Norwegian customer.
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
const SEND = '#composer button[id^="send-reply"]';
const PROBE_401 = /status of 401/;

async function asLead(route) {
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait('location.origin === ' + JSON.stringify(new URL(server.url).origin) + ' && document.readyState === "complete"', 'the page to load');
  await page.wait('document.querySelector("#sign-in-submit") || document.querySelector("h1")', 'the sign-in page or a page');
  if (await page.evaluate('!!document.querySelector("#sign-in-submit")')) {
    await fill(page, 'Email', LEAD.email);
    await fill(page, 'Password', LEAD.password);
    await page.click('#sign-in-submit');
  }
}

async function pickMacro(name) {
  await page.evaluate('document.activeElement && document.activeElement.blur()');
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'm', text: 'm', windowsVirtualKeyCode: 77 });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'm', windowsVirtualKeyCode: 77 });
  await page.wait(`Array.from(document.querySelectorAll('[role=menuitem]')).some(e => e.textContent.trim() === ${JSON.stringify(name)})`, 'the macro picker');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=menuitem]')).find(e => e.textContent.trim() === ${JSON.stringify(name)}).click()`);
}

test('List: the macros are grouped by queue with languages, actions and use; the active switch saves', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const macros = (await api(server.url, cookie, 'GET', '/api/macros')).body.items;
  assert.ok(macros.length >= 12, 'twelve macros and more');
  assert.ok(macros.filter(m => m.bodies.nb).length >= 12, 'twelve have a Norwegian body');
  await asLead('/macros');
  await page.wait('document.querySelectorAll("tbody tr").length >= 6 && document.body.innerText.includes("Refund issued")', 'the macro rows');
  assert.ok(await page.evaluate('document.body.innerText.includes("EN, NB")'), 'the languages column');
  assert.ok(await page.evaluate('document.body.innerText.includes("Status Solved")'), 'the actions summary');
  const target = macros.find(m => m.name === 'Duplicate');
  await page.click(`#macro-active-${target.id}`);
  for (let i = 0; i < 50; i++) {
    const now = (await api(server.url, cookie, 'GET', '/api/macros')).body.items.find(m => m.id === target.id);
    if (!now.active) break;
    await new Promise(r => setTimeout(r, 200));
  }
  const after = (await api(server.url, cookie, 'GET', '/api/macros')).body.items.find(m => m.id === target.id);
  assert.equal(after.active, false, 'the switch saved');
  assert.deepEqual(problems(page, PROBE_401), []);
});

test('Editor: an unknown placeholder shows on the body field and blocks the save; a good text previews and saves', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  await asLead('/macros/new');
  await page.wait('!!document.querySelector("#macro-form")', 'the editor');
  await fill(page, 'Name', 'Browser case macro');
  await fill(page, 'Reply text (English)', 'Hi {{customer.nickname}}, thanks.');
  await page.wait('document.querySelector("#macro-form").innerText.includes("Unknown placeholder {{customer.nickname}}")', 'the problem on the body field');
  await fill(page, 'Reply text (English)', 'Hi {{customer.firstName}}, about {{ticket.subject}}.');
  await page.wait('!!document.querySelector("#macro-preview") && document.querySelector("#macro-preview").innerText.includes("Hi Kari, about Charged twice")', 'the preview');
  assert.ok(!(await page.evaluate('document.querySelector("#macro-form").innerText.includes("Unknown placeholder")')), 'the problem is gone');
  await page.click('#macro-submit');
  await page.wait('location.pathname === "/macros" && document.body.innerText.includes("Browser case macro")', 'back on the list with the new macro');
  const saved = (await api(server.url, cookie, 'GET', '/api/macros')).body.items.find(m => m.name === 'Browser case macro');
  assert.ok(saved, 'the macro exists');
  assert.equal(saved.bodies.en, 'Hi {{customer.firstName}}, about {{ticket.subject}}.');
  assert.deepEqual(problems(page, PROBE_401), []);
});

test('Three actions: a macro with three actions applied from the ticket page changes all three', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const made = await api(server.url, cookie, 'POST', '/api/macros', {
    name: 'Three actions', bodies: { en: 'Done, {{customer.firstName}}.' },
    actions: [{ kind: 'addTag', value: '2' }, { kind: 'setPriority', value: 'urgent' }, { kind: 'setStatus', value: 'pending' }],
  });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const created = await api(server.url, cookie, 'POST', '/api/tickets', { subject: `Three ${Date.now()}`, body: 'Please help.', priority: 'normal', channel: 'email', customerId: 5, queueId: 1 });
  const id = created.body.ticket.id;
  await asLead(`/tickets/${id}`);
  await page.wait(`!!document.querySelector(${JSON.stringify(SEND)})`, 'the reply box');
  await pickMacro('Three actions');
  await page.wait('document.getElementById("reply-body").value.startsWith("Done, ")', 'the macro text');
  await page.click(SEND);
  await page.wait('document.getElementById("reply-body").value === ""', 'the reply to be sent');
  const after = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.ticket;
  assert.equal(after.priority, 'urgent');
  assert.equal(after.status, 'pending');
  assert.ok(after.tags.some(t => t.id === 2), 'the tag');
  assert.deepEqual(problems(page, PROBE_401), []);
});

test('Norwegian: on a Norwegian customer ticket the macro inserts Norwegian text, an English-only macro says it fell back', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const customer = (await api(server.url, cookie, 'GET', '/api/customers?pageSize=1&language=nb')).body.items[0];
  assert.ok(customer && customer.language === 'nb', 'a Norwegian customer');
  assert.equal((await api(server.url, cookie, 'POST', '/api/macros', { name: 'English only', bodies: { en: 'Hello {{customer.firstName}}.' } })).status, 201);
  const created = await api(server.url, cookie, 'POST', '/api/tickets', { subject: `Norsk ${Date.now()}`, body: 'Hei, eksporten er tom.', priority: 'normal', channel: 'email', customerId: customer.id, queueId: 1 });
  assert.equal(created.status, 201, JSON.stringify(created.body));
  const id = created.body.ticket.id;
  await asLead(`/tickets/${id}`);
  await page.wait(`!!document.querySelector(${JSON.stringify(SEND)})`, 'the reply box');
  assert.ok(await page.evaluate('document.body.innerText.includes("Customer writes Norwegian")'), 'the composer says so');
  await pickMacro('Acknowledge');
  await page.wait('document.getElementById("reply-body").value.startsWith("Hei ")', 'the Norwegian text');
  assert.ok(!(await page.evaluate('document.body.innerText.includes("No Norwegian version")')), 'no fallback note');
  await pickMacro('English only');
  await page.wait('document.getElementById("reply-body").value.includes("Hello ")', 'the English text');
  await page.wait('document.body.innerText.includes("No Norwegian version: English inserted.")', 'the fallback note');
  assert.deepEqual(problems(page, PROBE_401), []);
});
