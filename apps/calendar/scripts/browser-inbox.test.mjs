// Northstar browser cases of N15a, replies and the inbox: J9 (Bob invites Cleo at the time of a
// meeting she has; her inbox shows it beside her own day, `m` answers with her note, Bob reads the
// tally and the note), three invitations accepted in one request, a reply to one date of a series
// on the event page, the page in Norwegian on a phone, and an auditor who may only read. Own file,
// own server.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { startApp } from './server.mjs';

let app;
let page;

before(async () => {
  app = await startApp({ prefix: '/calendar-app' });
  page = await browser({ waitMs: 20000 });
  await page.send('Emulation.setTimezoneOverride', { timezoneId: 'Europe/Oslo' });
  await page.setViewport(1280, 900);
  await page.send('Page.navigate', { url: `${app.url}/` });
  await page.wait('!!document.querySelector("#auth-email")', 'the sign-in form');
});

after(async () => {
  await page?.close();
  await app?.close();
});

const problems = () => page.errors.filter(e => !/\/auth\/me/.test(e.url || ''));
const text = 'document.body.innerText';
const get = path => page.evaluate(`fetch(${JSON.stringify(path)}).then(r => r.json())`);
let writes = 0;
const post = async (path, body, status) => {
  const got = await page.evaluate(`fetch(${JSON.stringify(path)}, { method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'inbox-test-${++writes}' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
  assert.equal(got.status, status, JSON.stringify(got.body));
  return got.body;
};

// The demo's own sign-in, then a fresh page: the persona as she would open the app.
async function as(email, hash) {
  await post('auth/demo', { email }, 200);
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/${hash}` });
  await page.wait('!!document.querySelector(\'a[href="#/workplace"]\')', `${email} signed in`);
}

const wall = ms => new Date(ms).toLocaleString('sv-SE', { timeZone: 'Europe/Oslo' }).slice(0, 16).replace(' ', 'T');
const invite = async (title, start, end, extra = {}) => {
  const made = await post('api/events', { title, start, end, zone: 'Europe/Oslo', guests: [{ email: 'cleo@example.com' }], ...extra }, 201);
  return made.event.id;
};
// A real press on the row, so the focus follows it.
const openRow = async title => {
  const row = `[...document.querySelectorAll('[id^="invitation-queue-item-"]')].find(e => e.innerText.split('\\n')[0].trim() === ${JSON.stringify(title)})`;
  await page.wait(`!!(${row})`, `the row ${title}`);
  await page.evaluate(`(${row}).setAttribute('data-press', '')`);
  await page.click('[data-press]');
  await page.evaluate("document.querySelectorAll('[data-press]').forEach(e => e.removeAttribute('data-press'))");
};
const detailShows = title => page.wait(`[...document.querySelectorAll('h2,h3')].some(h => h.textContent.trim() === ${JSON.stringify(title)}) && !!document.querySelector('#invitation-note')`, `${title} open`);

test('J9: the clash is seen beside the invitation, m answers with a note, and the organiser reads it', { timeout: 120000 }, async () => {
  await as('cleo@example.com', 'invitations');
  const mine = (await get('api/occurrences?from=2026-12-14&to=2026-12-19&zone=Europe/Oslo&calendars=primary')).items
    .find(o => !o.allDay && !o.invited && o.startMs > Date.parse('2026-12-14T12:00Z'));
  assert.ok(mine, 'a seeded meeting of Cleo');

  await as('bob@example.com', 'invitations');
  const id = await invite('Budget review J9', wall(mine.startMs), wall(mine.endMs));

  await as('cleo@example.com', 'invitations');
  await page.wait(`${text}.includes('Budget review J9')`, 'the invitation in the queue');
  await openRow('Budget review J9');
  await detailShows('Budget review J9');
  await page.wait(`${text}.includes('at the same time.')`, 'the clash in words');
  await page.wait(`[...document.querySelectorAll('#invitation-day *')].some(e => (e.getAttribute('aria-label') || e.textContent).includes(${JSON.stringify(mine.title)}))`, 'the seeded meeting in the day beside it');
  await page.text('#invitation-note', 'I am in another meeting until noon');
  // leave the field: a letter typed there is text, not an answer
  await openRow('Budget review J9');
  await page.key('m');
  await page.wait(`${text}.includes('You answered maybe to Budget review J9.')`, 'the answer is confirmed');
  await page.wait(`![...document.querySelectorAll('h2,h3')].some(h => h.textContent.trim() === 'Budget review J9')`, 'the next invitation is open');
  await page.wait(`document.activeElement.id.startsWith('invitation-queue-item-') && document.activeElement.getAttribute('aria-current') === 'true'`, 'and the focus is on its row');

  await as('bob@example.com', `event/${encodeURIComponent('bob@example.com')}/${id}`);
  await page.wait(`${text}.includes('I am in another meeting until noon')`, 'Bob reads the note');
  const detail = await get(`api/events/bob@example.com/${id}`);
  assert.equal(detail.tally.tentative, 1);
  await as('bob@example.com', 'invitations');
  await page.wait(`${text}.includes('Cleo Berg replied to Budget review J9')`, 'and has a notification');
  assert.deepEqual(problems(), []);
});

test('with a search, the next invitation is one that the search shows', { timeout: 120000 }, async () => {
  await as('bob@example.com', 'invitations');
  await invite('Findable one', '2027-01-25T10:00', '2027-01-25T10:30');
  await invite('Findable two', '2027-01-26T10:00', '2027-01-26T10:30');
  await as('cleo@example.com', 'invitations');
  await page.wait(`${text}.includes('Findable two')`, 'the invitations');
  await page.text('#invitation-queue input[type=search], #invitation-queue-search', 'findable');
  await page.wait("document.querySelectorAll('[id^=\"invitation-queue-item-\"]').length === 2", 'two of them');
  await openRow('Findable one');
  await detailShows('Findable one');
  await page.click('#invitation-accepted');
  await detailShows('Findable two');
  await page.click('#invitation-accepted');
  await page.wait(`${text}.includes('You answered yes to Findable two.')`, 'the second answer');
  await detailShows('Findable two');
  assert.deepEqual(problems(), []);
});

test('the open invitation follows the search, so an answer never goes to one the list hides', { timeout: 120000 }, async () => {
  await as('bob@example.com', 'invitations');
  const id = await invite('Hidden from view', '2027-01-27T10:00', '2027-01-27T10:30');
  await invite('Sought and found', '2027-01-28T10:00', '2027-01-28T10:30');
  await as('cleo@example.com', 'invitations');
  await openRow('Hidden from view');
  await detailShows('Hidden from view');
  await page.text('#invitation-queue-search', 'sought and');
  await detailShows('Sought and found');
  await page.click('#invitation-accepted');
  await page.wait(`${text}.includes('You answered yes to Sought and found.')`, 'the answer goes to the one in the list');
  await page.text('#invitation-queue-search', 'no such meeting');
  await page.wait("!document.querySelector('[id^=\"invitation-queue-item-\"]') && !document.querySelector('#invitation-accepted')", 'no hits: nothing to answer');
  await page.text('#invitation-queue-search', '');
  await page.wait('!!document.querySelector("#invitation-accepted")', 'one is open again');
  const own = (await get('api/invitations?pageSize=100')).items.find(i => i.eventId === id);
  assert.equal(own.response, 'needsAction', 'the hidden one is not answered');
  assert.deepEqual(problems(), []);
});

test('three invitations are accepted together in one request', { timeout: 120000 }, async () => {
  await as('bob@example.com', 'invitations');
  const ids = [];
  for (const n of [1, 2, 3]) ids.push(await invite(`Bulk plan ${n}`, `2027-01-1${n}T10:00`, `2027-01-1${n}T10:30`));
  await as('cleo@example.com', 'invitations');
  await page.evaluate(`(() => { window.sent = []; const open = XMLHttpRequest.prototype.open; XMLHttpRequest.prototype.open = function (m, u) { if (m === 'POST') window.sent.push(u); return open.apply(this, arguments); }; })()`);
  for (const n of [1, 2, 3]) {
    await page.wait(`${text}.includes('Bulk plan ${n}')`, `Bulk plan ${n}`);
    if (n === 1) {
      // by the keyboard: x on the row that has the focus
      await openRow('Bulk plan 1');
      await detailShows('Bulk plan 1');
      await page.key('x');
    } else await page.click(`input[type=checkbox][aria-label="Bulk plan ${n}"]`);
  }
  await page.wait(`/3 invitations/.test(${text})`, 'three are selected');
  assert.equal(await page.evaluate("[...document.querySelectorAll('h2,h3')].some(h => h.textContent.trim() === 'Bulk plan 1')"), true, 'checking a row does not open it');
  await page.click('#invitations-bulk button', 'Clear selection');
  await page.wait(`!/3 invitations/.test(${text}) && document.activeElement.id === 'invitations-bulk'`, 'nothing is selected, and the focus is kept');
  for (const n of [1, 2, 3]) await page.click(`input[type=checkbox][aria-label="Bulk plan ${n}"]`);
  await page.wait(`/3 invitations/.test(${text})`, 'three are selected again');
  await page.click('#invitations-all-accepted');
  await page.wait(`${text}.includes('You answered yes to 3 invitations.')`, 'the answer is confirmed');
  assert.deepEqual((await page.evaluate('window.sent')).filter(u => /respond/.test(u)), ['api/invitations/respond']);
  const stored = (await get('api/invitations?response=accepted&pageSize=100')).items.map(i => i.eventId);
  assert.ok(ids.every(id => stored.includes(id)), 'three accepted');
  // The open one was among them: the next opens, and its row keeps the focus when the list has been read and sorted again.
  await page.wait('!document.querySelector("#invitation-queue [aria-busy=true]")', 'the list is read');
  await page.evaluate('new Promise(r => setTimeout(r, 700))');
  assert.equal(await page.evaluate("document.activeElement.id.startsWith('invitation-queue-item-') && document.activeElement.getAttribute('aria-current') === 'true'"), true, 'the focus is on the open row');
  assert.deepEqual(problems(), []);
});

test('a common answer to others leaves the open invitation and its note alone', { timeout: 120000 }, async () => {
  await as('bob@example.com', 'invitations');
  const open = await invite('Still being read', '2027-02-01T10:00', '2027-02-01T10:30');
  const others = [];
  for (const n of [1, 2]) others.push(await invite(`Answered beside ${n}`, `2027-02-0${n + 1}T10:00`, `2027-02-0${n + 1}T10:30`));
  await as('cleo@example.com', 'invitations');
  await openRow('Still being read');
  await detailShows('Still being read');
  await page.text('#invitation-note', 'Only for this one');
  for (const n of [1, 2]) await page.click(`input[type=checkbox][aria-label="Answered beside ${n}"]`);
  await page.click('#invitations-all-accepted');
  await page.wait(`${text}.includes('You answered yes to 2 invitations.')`, 'the answer is confirmed');
  await page.evaluate('new Promise(r => setTimeout(r, 700))');
  await detailShows('Still being read');
  assert.equal(await page.evaluate('document.querySelector("#invitation-note").value'), 'Only for this one', 'the note is still there');
  assert.equal(await page.evaluate("document.activeElement.id.startsWith('invitation-queue-item-') && document.activeElement.getAttribute('aria-current') === 'true'"), true, 'the focus is on the open row');
  const items = (await get('api/invitations?pageSize=100')).items;
  assert.equal(items.find(i => i.eventId === open).response, 'needsAction');
  assert.deepEqual(others.map(id => items.find(i => i.eventId === id)).map(i => [i.response, i.comment]), [['accepted', ''], ['accepted', '']], 'the note is not sent to the others');
  assert.deepEqual(problems(), []);
});

test('on the event page one date of a series is answered, then all of it', { timeout: 120000 }, async () => {
  await as('bob@example.com', 'invitations');
  const id = await invite('Weekly sync N15a', '2027-01-20T14:00', '2027-01-20T14:30', { rrule: 'FREQ=WEEKLY;COUNT=3' });
  const at = Date.parse('2027-01-27T13:00Z');
  await as('cleo@example.com', `event/${encodeURIComponent('bob@example.com')}/${id}?at=${at}`);
  await page.wait('!!document.querySelector("#event-reply-note")', 'the reply');
  await page.text('#event-reply-note', 'Away that week');
  await page.click('button[aria-label="Other answers"]');
  await page.click('[role=menuitem]', 'No');
  await page.wait(`${text}.includes('You answered no to Weekly sync N15a.')`, 'confirmed');
  const own = async () => (await get('api/occurrences?from=2027-01-18&to=2027-02-07&zone=Europe/Oslo&calendars=primary')).items.filter(o => o.title === 'Weekly sync N15a').map(o => o.response);
  assert.deepEqual(await own(), ['needsAction', 'declined', 'needsAction']);
  await page.click('label', 'All events');
  await page.wait('!document.querySelector("#event-reply [aria-busy=true]")', 'the page is ready');
  await page.click('button[aria-label="Other answers"]');
  await page.click('[role=menuitem]', 'Yes');
  await page.wait(`${text}.includes('You answered yes to Weekly sync N15a.')`, 'confirmed');
  assert.deepEqual(await own(), ['accepted', 'accepted', 'accepted']);
  assert.deepEqual(problems(), []);
});

test('the inbox in Norwegian on a phone, and an auditor who may only read', { timeout: 120000 }, async () => {
  await as('cleo@example.com', 'invitations');
  await page.wait('!!document.querySelector("#invitation-queue")', 'the queue');
  await checkPage(page, 'invitations at 1280');
  const language = locale => page.evaluate(`fetch('api/preferences', { method: 'PUT', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'inbox-locale-${locale}-' + Math.random() }, body: JSON.stringify({ locale: '${locale}' }) }).then(r => r.status)`);
  assert.equal(await language('nb'), 200);
  await page.setViewport(390, 844, { mobile: true });
  await as('cleo@example.com', 'invitations');
  await page.wait(`${text}.includes('Møteinvitasjoner')`, 'the Norwegian page');
  await checkPage(page, 'invitations at 390');
  // On a phone the queue shows the list or the invitation; after an answer the next one is open.
  await page.click('[id^="invitation-queue-item-"]');
  await page.wait('!!document.querySelector("#invitation-accepted")?.getClientRects().length', 'the invitation');
  await page.wait('document.querySelector("#invitation-day-body")?.scrollTop > 100', 'the day opens at the meeting');
  const first = await page.evaluate('document.querySelector("#invitation-queue-detail h2, #invitation-queue-detail h3").textContent');
  await page.click('#invitation-accepted');
  await page.wait(`${text}.includes(${JSON.stringify('Du svarte ja på ' + first)})`, 'the answer is confirmed');
  await page.wait('document.activeElement.id === "invitation-queue-detail" && !!document.querySelector("#invitation-accepted").getClientRects().length', 'the next invitation has the focus');
  await page.setViewport(1280, 900);
  // the device keeps the language of the last person until this one has chosen
  await as('evan@example.com', 'invitations');
  assert.equal(await language('en'), 200);
  await as('evan@example.com', 'invitations');
  await page.wait(`${text}.includes('Meeting invitations') && ${text}.includes('It needs the permission "Create and answer events".')`, 'the page says why');
  assert.equal(await page.evaluate("!!document.querySelector('#invitation-accepted, #invitations-select, #invitation-queue input[type=checkbox]')"), false, 'no answers to press');
  assert.deepEqual(problems(), []);
});

test('the bell leads to the shared calendar itself, and its answer keeps the focus and stays on the page', { timeout: 120000 }, async () => {
  await as('bob@example.com', 'invitations');
  await post('api/collaboration/share', { calendarId: 'bob@example.com', email: 'frida@example.com', role: 'reader' }, 200);
  await as('frida@example.com', 'dashboard');
  await page.setViewport(1280, 900);
  await page.click('button[aria-label^="Notifications"],button[aria-label^="Varsler"]');
  const notice = `[...document.querySelectorAll('a,button')].find(e => e.getClientRects().length && /^bob@example.com invited you/.test(e.textContent.trim()))`;
  await page.wait(`!!(${notice})`, 'the notification');
  await page.evaluate(`(${notice}).setAttribute('data-press', '')`);
  await page.click('[data-press]');
  await page.wait('location.hash === "#/invitations" && document.activeElement.id.startsWith("share-")', 'the focus on the shared calendar');
  const accept = "[...document.activeElement.querySelectorAll('button')].find(e => e.textContent.trim() === 'Accept calendar')";
  assert.equal(await page.evaluate(`(r => r.top > 0 && r.bottom < innerHeight)((${accept}).getBoundingClientRect())`), true, 'its buttons are in sight');
  await page.evaluate(`(${accept}).focus()`);
  await page.key('Enter');
  await page.wait('document.activeElement.id.startsWith("share-") && document.activeElement.innerText.includes("accepted")', 'accepted, and the focus stays at it');
  await page.wait(`${text}.includes('Saved. Server data refreshed.')`, 'it is told here');
  await page.click('a[href="#/import"]');
  await page.wait('location.hash === "#/import" && document.querySelector("main h1")', 'the connections');
  assert.equal(await page.evaluate(`document.querySelector('main').innerText.includes('Saved. Server data refreshed.')`), false, 'and not there');
  assert.deepEqual(problems(), []);
});

test('a task that is started under "To do" stays open until it is sent for approval', { timeout: 120000 }, async () => {
  await as('cleo@example.com', 'invitations');
  // The case before this one left her in Norwegian.
  assert.equal(await page.evaluate("fetch('api/preferences', { method: 'PUT', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'inbox-test-english' }, body: JSON.stringify({ locale: 'en' }) }).then(r => r.status)"), 200);
  await as('cleo@example.com', 'workplace');
  await page.setViewport(1280, 900);
  await page.click('[role=tab]', 'Tasks');
  await page.wait(`[...document.querySelectorAll('main label')].some(e => e.textContent.trim() === 'To do')`, 'the filters');
  await page.click('main label', 'Assigned to me');
  await page.click('main label', 'To do');
  const open = '[...document.querySelectorAll("main button")].find(e => e.textContent.trim() === "Open task" && !e.closest("[inert]"))';
  await page.wait(`!!(${open}) && [...document.querySelectorAll('main [role=row], main tr')].slice(1).every(r => !/In progress|Done|In review/.test(r.innerText))`, 'only what is to do');
  await page.click('main button', 'Open task');
  await page.wait('!!document.querySelector("[id^=work-task-]")', 'the details');
  await page.click('main button', 'Start work');
  await page.wait('document.querySelector("[id^=work-task-]")?.innerText.includes("This task has left the list above")', 'open, and it is told that it left the list');
  await page.wait('document.activeElement.id.startsWith("work-task-")', 'the button is gone, the focus is on the task');
  assert.equal(await page.evaluate(`[...document.querySelectorAll('main button')].some(e => e.textContent.trim() === 'Start work')`), false, 'work is started once');
  const boxes = await page.evaluate('document.querySelectorAll("[id^=work-check-]").length');
  for (let i = 0; i < boxes; i++) {
    await page.wait(`document.querySelectorAll('[id^=work-check-]').length === ${boxes}`, 'the checklist');
    await page.evaluate(`document.querySelectorAll('[id^=work-check-]')[${i}].focus()`);
    await page.key(' ');
    await page.wait(`document.querySelectorAll('[id^=work-check-]')[${i}]?.checked`, `step ${i + 1}`);
  }
  await page.wait("[...document.querySelectorAll('main button')].some(e => e.textContent.trim() === 'Request approval' && e.getAttribute('aria-disabled') !== 'true' && !e.disabled)", 'ready to be sent');
  await page.click('main button', 'Request approval');
  await page.wait('document.activeElement.id.startsWith("work-task-") && document.activeElement.innerText.includes("In review")', 'sent, still open, with the focus');
  // Another list is the person's own choice, and closes it.
  await page.click('main label', 'Rejected');
  await page.wait('!document.querySelector("[id^=work-task-]")', 'closed by another filter');
  assert.deepEqual(problems(), []);
});

test('a scheduled deadline is told by its calendar and date, and leads to the event', { timeout: 120000 }, async () => {
  await as('bob@example.com', 'workplace');
  await page.click('[role=tab]', 'Tasks');
  await page.wait(`[...document.querySelectorAll('main label')].some(e => e.textContent.trim() === 'To do')`, 'the filters');
  await page.click('main label', 'To do');
  await page.wait("[...document.querySelectorAll('main button')].some(e => e.textContent.trim() === 'Open task')", 'the tasks');
  await page.click('main button', 'Open task');
  await page.click('#work-calendar');
  await page.wait('!!document.querySelector("[role=option]")', 'the calendars');
  await page.key('ArrowDown');
  await page.key('Enter');
  const chosen = await page.evaluate("document.querySelector('#work-calendar').innerText.trim()");
  await page.click('main button', 'Schedule deadline & invite assignee');
  await page.wait(`${text}.includes('Deadline scheduled; assignee invited')`, 'scheduled');
  const link = await page.evaluate(`(a => ({ text: a.textContent.trim(), href: a.getAttribute('href') }))(document.querySelector('[id^=work-task-] a[href^="#/event/"]'))`);
  assert.ok(link.text.startsWith(`${chosen} · `) && /20\d\d/.test(link.text), link.text);
  assert.equal(await page.evaluate(`/@group\.calendar/.test(document.querySelector('[id^=work-task-]').innerText)`), false, 'no identifier');
  const title = await page.evaluate(`document.querySelector('[id^=work-task-]').innerText.split('\\n').map(s => s.trim()).filter(Boolean)[0]`);
  await page.click('[id^=work-task-] a[href^="#/event/"]');
  await page.wait(`location.hash === ${JSON.stringify(link.href)} && document.querySelector('main').innerText.includes(${JSON.stringify(title)})`, 'the page of the event');
  assert.deepEqual(problems(), []);
});

test('the simulated Google account that is disconnected comes back with its calendars by Undo', { timeout: 120000 }, async () => {
  await as('bob@example.com', 'import');
  const press = async name => { await page.wait(`[...document.querySelectorAll('main button')].some(e => e.textContent.trim() === ${JSON.stringify(name)} && e.getAttribute('aria-disabled') !== 'true')`, name); await page.click('main button', name); };
  await press('Connect demo Google account');
  await press('Choose Google calendars');
  await press('Synchronize Demo Google calendar');
  await page.wait(`${text}.includes('Waiting for first sync') || ${text}.includes('Last successful sync')`, 'chosen');
  await press('Disconnect and remove mirrors');
  await page.wait(`${text}.includes('The account is disconnected')`, 'it is told');
  assert.equal((await get('api/connections/google')).streams.length, 0);
  await press('Undo');
  await page.wait(`${text}.includes('Last successful sync')`, 'the calendar is back, and read');
  assert.deepEqual((await get('api/connections/google')).streams.map(s => s.name), ['Demo Google calendar']);
  assert.equal(await page.evaluate(`${text}.includes('The account is disconnected')`), false);
  assert.deepEqual(problems(), []);
});
