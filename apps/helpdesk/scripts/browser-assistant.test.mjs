import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, checkPage, problems } from './server.mjs';

// S35: the simulated assistant. J13 (generate, approve one proposal, reject one with a reason,
// apply: the ticket has the approved change only), D1 step 5 (the pane with reasons and
// sources), the stale proposal after another user's change, and the keys.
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

// A ticket in Billing at high priority with its contact reason set: only the tags and the
// reply are left for the assistant to propose.
async function makeTicket(cookie, subject) {
  const made = await api(server.url, cookie, 'POST', '/api/tickets', { subject, body: 'My card was charged twice for the invoice.', priority: 'high', channel: 'email', customerId: 5, queueId: 1 });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const t = made.body.ticket;
  const put = await api(server.url, cookie, 'PUT', `/api/tickets/${t.id}`, { subject, status: t.status, priority: 'high', queueId: 1, assigneeId: t.assigneeId, tags: [], version: t.version, topicId: 7 });
  assert.equal(put.status, 200, JSON.stringify(put.body));
  return t.id;
}

async function key(k, text, code, modifiers = 0, place = undefined) {
  await page.evaluate('document.activeElement && document.activeElement.blur()');
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: k, code: place, text, windowsVirtualKeyCode: code, modifiers });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: k, windowsVirtualKeyCode: code, modifiers });
}

async function propose(id) {
  await asLead(`/tickets/${id}/assist`);
  await page.wait('!!document.querySelector("#assist-generate")', 'the Propose button');
  await page.click('#assist-generate');
  await page.wait('!!document.querySelector("#assist-review")', 'the proposals');
}

test('J13: generate, approve one proposal, reject one with a reason, apply; the ticket has the approved change only', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const id = await makeTicket(cookie, `Charged twice J13 ${Date.now()}`);
  await propose(id);
  // D1 step 5: the banner, a reason and its sources on each proposal.
  // The review panel is drawn while the proposals are still on their way.
  await page.wait(`document.querySelector("#assist-region").innerText.includes("Matched 'charged twice'")`, 'the rationale');
  const text = await page.evaluate('document.querySelector("#assist-region").innerText');
  assert.ok(await page.evaluate('document.body.innerText.includes("Simulated assistant: rule-based, runs on this server, calls no outside service.")'), 'the banner');
  assert.ok(text.includes("Matched 'charged twice'"), 'the rationale names the matched words');
  assert.ok(text.includes('Macro: Refund issued'), 'the macro source');
  const links = await page.evaluate('Array.from(document.querySelectorAll("#assist-review a[href*=tickets]")).map(a => a.getAttribute("href"))');
  assert.ok(links.length >= 3, 'the similar tickets are links: ' + links);
  for (const href of new Set(links)) {
    const n = href.split('/').pop();
    assert.equal((await api(server.url, cookie, 'GET', '/api/tickets/' + n)).status, 200, 'a source opens a ticket the person may read');
  }
  // Approve the tags, reject the reply: saving waits for the reason.
  await page.click('#assist-review article:nth-of-type(1) label:nth-of-type(1) input');
  await page.click('#assist-review article:nth-of-type(2) label:nth-of-type(2) input');
  assert.ok(await page.evaluate('Array.from(document.querySelectorAll("#assist-review button")).find(b => b.textContent.includes("Save review decisions")).disabled'), 'a rejection without a reason cannot be saved');
  await page.evaluate('(() => { const t = document.querySelector("#assist-review-proposal-2-reason"); t.value = "The customer wrote in Norwegian"; t.dispatchEvent(new Event("input", { bubbles: true })); })()');
  await page.wait('!Array.from(document.querySelectorAll("#assist-review button")).find(b => b.textContent.includes("Save review decisions")).disabled', 'Save to be enabled');
  await page.evaluate('Array.from(document.querySelectorAll("#assist-review button")).find(b => b.textContent.includes("Save review decisions")).click()');
  await page.wait('!!document.querySelector("#assist-saved")', 'the decisions to be saved');
  const detail = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body;
  assert.deepEqual(detail.ticket.tags.map(t => t.id).sort((a, b) => a - b), [5, 9], 'the approved tags');
  assert.ok(!detail.messages.some(m => m.via === 'assistant'), 'the rejected reply was not sent');
  const all = (await api(server.url, cookie, 'GET', `/api/tickets/${id}/suggestions`)).body.items;
  assert.deepEqual(all.map(s => [s.kind, s.approved]).sort(), [['reply', false], ['tags', true]]);
  assert.equal(all.find(s => s.kind === 'reply').reason, 'The customer wrote in Norwegian');
  assert.ok(await page.evaluate('document.querySelector("#assist-region").innerText.includes("rejected: Reply to the customer")'), 'the decision is listed');
  assert.deepEqual(problems(page, PROBE_401), []);
});

test('Stale: after another person changes the ticket the proposals are stale and Propose again makes new ones', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const id = await makeTicket(cookie, `Charged twice stale ${Date.now()}`);
  await propose(id);
  const t = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.ticket;
  const put = await api(server.url, cookie, 'PUT', `/api/tickets/${id}`, { subject: t.subject + ' (urgent call)', status: t.status, priority: 'high', queueId: 1, assigneeId: t.assigneeId, tags: [], version: t.version });
  assert.equal(put.status, 200, JSON.stringify(put.body));
  await asLead(`/tickets/${id}/assist`);
  await page.wait('!!document.querySelector("#assist-stale")', 'the stale notice');
  assert.ok(!(await page.evaluate('!!document.querySelector("#assist-review")')), 'a stale proposal cannot be reviewed');
  await page.click('#assist-generate');
  await page.wait('!!document.querySelector("#assist-review") && !document.querySelector("#assist-stale")', 'fresh proposals');
  assert.deepEqual(problems(page, PROBE_401), []);
});

test('Keys: . opens the assistant on the ticket page, Shift+. approves every proposal at once', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const id = await makeTicket(cookie, `Charged twice keys ${Date.now()}`);
  await asLead(`/tickets/${id}`);
  await page.wait('!!document.querySelector("#solve")', 'the ticket page');
  await key('.', '.', 190);
  await page.wait(`location.pathname === "/tickets/${id}/assist" && !!document.querySelector("#assist-generate")`, 'the assistant');
  await page.click('#assist-generate');
  await page.wait('!!document.querySelector("#assist-approve-all")', 'proposals');
  // Shift and the key with the full stop: ">" on a US keyboard, ":" on a Norwegian one.
  await key(':', ':', 190, 8, 'Period');
  await page.wait('!!document.querySelector("#assist-saved")', 'everything approved');
  const detail = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body;
  assert.equal(detail.ticket.tags.length, 2, 'the tags');
  assert.equal(detail.messages.filter(m => m.via === 'assistant').length, 1, 'the reply');
  assert.deepEqual(problems(page, PROBE_401), []);
});

test('J22 Chat: an answer grows in pieces, Stop keeps what was read, similar tickets are links, and "Use as reply" fills the reply box', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const id = await makeTicket(cookie, `Charged twice J22 ${Date.now()}`);
  await asLead(`/tickets/${id}/assist`);
  await page.wait('!!document.querySelector("#assist-chat")', 'the chat');
  const chat = () => page.evaluate('document.querySelector("#assist-chat").innerText');
  const box = '#assist-chat textarea';
  const press = async word => {
    const button = `Array.from(document.querySelectorAll('#assist-chat button')).find(b => b.innerText.trim().startsWith(${JSON.stringify(word)}) && !b.disabled && b.getAttribute('aria-disabled') !== 'true')`;
    await page.wait(`!!(${button})`, `the button ${word}`);
    await page.evaluate(`(${button}).click()`);
  };
  const ask = async question => {
    await page.wait(`!!document.querySelector('${box}') && !document.querySelector('${box}').disabled`, 'the question box');
    await page.evaluate(`document.querySelector('${box}').focus()`);
    await page.send('Input.insertText', { text: question });
    await press('Send');
  };
  const messages = async () => (await api(server.url, cookie, 'GET', `/api/tickets/${id}/assist`)).body.items;

  // Watch the answer grow: two unfinished texts at least are drawn before it is whole (it has three pieces or more).
  await page.evaluate('(() => { window.texts = new Set(); new MutationObserver(() => window.texts.add(document.querySelector("#assist-chat")?.innerText ?? "")).observe(document.body, { subtree: true, childList: true, characterData: true }); })()');
  await ask('Summarise this ticket');
  await page.wait('document.querySelector("#assist-chat").innerText.includes("The customer waits for us.")', 'the end of the summary');
  const unfinished = (await page.evaluate('[...window.texts]')).filter(drawn => drawn.includes('Charged twice J22') && !drawn.includes('The customer waits for us.'));
  assert.ok(new Set(unfinished.map(drawn => drawn.length)).size >= 2, `it came in pieces: ${JSON.stringify(unfinished)}`);
  assert.match(await chat(), /My card was charged twice for the invoice\./);
  assert.equal(await page.evaluate(`document.querySelector('${box}').value`), '', 'the box is empty again');

  await ask('Find similar tickets');
  await page.wait('document.querySelectorAll("#assist-chat a[id^=chat-ticket-]").length > 0', 'the similar tickets');
  assert.match(await page.evaluate('document.querySelector("#assist-chat a[id^=chat-ticket-]").getAttribute("href")'), /^\/tickets\/\d+$/);

  // Stop: the rest of the answer never comes, here or on the server.
  await ask('hello');
  await page.wait('document.querySelector("#assist-chat").innerText.includes("I can only")', 'the first piece');
  await press('Stop');
  await page.wait('document.querySelector("#assist-chat").innerText.includes("You stopped the answer here.")', 'the stopped answer');
  const stopped = (await messages()).at(-1);
  assert.ok(stopped.stopped && stopped.body.startsWith('I can only') && !stopped.body.includes('other questions'), JSON.stringify(stopped));

  await ask('Draft a reply');
  await page.wait('!!document.querySelector("#assist-chat button[id^=chat-use-]")', 'Use as reply');
  const drafted = (await messages()).at(-1);
  await page.click('#assist-chat button[id^=chat-use-]');
  await page.wait(`Array.from(document.querySelectorAll('textarea')).some(t => !t.closest('#assist-chat') && t.value === ${JSON.stringify(drafted.body)})`, 'the draft in the reply box');
  assert.equal((await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.messages.length, 1, 'nothing was sent');

  // The conversation is there after a reload, in Norwegian too, and fits a phone.
  await asLead(`/tickets/${id}/assist`);
  await page.wait('document.querySelector("#assist-chat")?.innerText.includes("Summarise this ticket")', 'the conversation after a reload');
  await page.setViewport(390, 844, { mobile: true });
  assert.ok(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), 'no sideways scroll at 390 px');
  await page.setViewport(1280, 900, { mobile: false });
  const preferences = locale => api(server.url, cookie, 'PUT', '/api/preferences', { locale, mode: 'light', density: 'normal' });
  await preferences('nb');
  try {
    await asLead(`/tickets/${id}/assist`);
    await page.wait('document.body.innerText.includes("Bare du ser samtalen.")', 'Norwegian');
    await page.wait(`!!document.querySelector('${box}') && !document.querySelector('${box}').disabled`, 'the question box');
    await page.evaluate(`document.querySelector('${box}').focus()`);
    await page.send('Input.insertText', { text: 'Hva er fristen?' });
    await press('Send');
    await page.wait('document.querySelector("#assist-chat").innerText.includes("Klokken som går")', 'the answer in Norwegian');
    assert.deepEqual(await checkPage(page), []);
  } finally {
    await preferences('en');
  }
  assert.deepEqual(problems(page, PROBE_401), []);
});
