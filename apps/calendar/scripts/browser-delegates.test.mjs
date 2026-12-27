// Northstar browser cases of E5, delegates: Bob names Cleo in his settings, she plans in his calendar
// and answers his invitations, everybody reads "Cleo Berg for Bob Hansen", and Bob ends it. Then who
// may not, the seeded pair (Frida for Dana), Norwegian and a phone. Own file, own server.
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

const problems = allow => page.errors.splice(0).filter(e => !/\/auth\/me/.test(e.url || '') && !(allow && allow.test(e.url || '')));
let writes = 0;
const send = async (method, path, body, status) => {
  const got = await page.evaluate(`fetch(${JSON.stringify(path)}, { method: ${JSON.stringify(method)}, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'delegates-${++writes}' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
  assert.equal(got.status, status, JSON.stringify(got.body));
  return got.body;
};
const get = path => page.evaluate(`fetch(${JSON.stringify(path)}).then(r => r.json())`);
const shows = text => page.wait(`document.body.innerText.includes(${JSON.stringify(text)})`, `the page says ${text}`);
const gone = text => page.wait(`!document.body.innerText.includes(${JSON.stringify(text)})`, `${text} is gone`);
async function as(email, hash) {
  await send('POST', 'auth/demo', { email }, 200);
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/${hash}` });
  await page.wait('!!document.querySelector(\'a[href="#/workplace"]\')', `${email} signed in`);
}
// Klar's select with the server's search: open it, type, press the person.
async function find(name) {
  await page.wait('!!document.querySelector("#delegate")', 'the field');
  await page.click('#delegate');
  await page.send('Input.insertText', { text: name });
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes(${JSON.stringify(name)}))`, `the field finds ${name}`);
  await page.click('[role=option]', undefined);
  await page.wait('!document.querySelector("[role=listbox]")', 'chosen');
}
async function choose(id, text) {
  await page.wait(`!!document.querySelector(${JSON.stringify(id)})`, `the field ${id}`);
  await page.click(id);
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(e => e.textContent.trim() === ${JSON.stringify(text)})`, `the choice ${text}`);
  await page.click('[role=option]', text);
}
const day = '2026-12-16';
const forBob = 'Cleo Berg for Bob Hansen';

test('Bob names Cleo; she plans and answers for him under both names; he ends it', { timeout: 240000 }, async () => {
  await as('ada@example.com', 'settings');
  const invited = (await send('POST', 'api/events', { title: 'Port strike E5', start: `${day}T07:00`, end: `${day}T07:30`, zone: 'Europe/Oslo', guests: [{ email: 'bob@example.com' }] }, 201)).event.id;

  await as('bob@example.com', 'settings');
  await shows('Nobody keeps your calendar for you.');
  await find('Evan Lund');
  await page.click('#delegate-add');
  await shows("This person's role may not change calendars.");
  problems(/api\/delegates/);
  await find('Cleo Berg');
  await gone("This person's role may not change calendars.");
  await page.click('#delegate-add');
  await shows('Cleo Berg is your delegate now.');
  await page.wait('document.querySelector("#delegate-row-cleo-example-com")?.innerText.includes("Cleo Berg")', 'the row');
  assert.deepEqual((await get('api/delegates')).items.map(d => d.email), ['cleo@example.com']);
  await checkPage(page, 'settings with a delegate');

  await as('cleo@example.com', 'settings');
  await shows('You act for');
  await page.click('button[aria-label^="Notifications"]');
  await shows('Bob Hansen made you their delegate');
  await page.key('Escape');

  // The editor's calendar field offers Bob's calendar; what she plans there is his meeting.
  const made = (await send('POST', 'api/events', { title: 'Supplier lunch E5', calendarId: 'bob@example.com', start: `${day}T06:00`, end: `${day}T06:30`, zone: 'Europe/Oslo', guests: [{ email: 'ada@example.com' }] }, 201)).event.id;
  await as('cleo@example.com', `event/bob@example.com/${made}`);
  await shows('Supplier lunch E5');
  await page.click('[role=tab]', 'History');
  await shows(forBob);

  await as('cleo@example.com', 'invitations');
  await choose('#invitations-whose', 'Bob Hansen');
  await shows('You answer for Bob Hansen');
  const row = `[...document.querySelectorAll('[id^="invitation-queue-item-"]')].find(e => e.innerText.includes('Port strike E5'))`;
  await page.wait(`!!(${row})`, "Bob's invitation");
  await page.evaluate(`(${row}).setAttribute('data-press', '')`);
  await page.click('[data-press]');
  await page.wait(`!!document.querySelector('#invitation-note') && document.body.innerText.includes('Reply of Bob Hansen')`, 'the invitation is open');
  await page.wait(`!!document.querySelector('[aria-label^="The day of Bob Hansen"]')`, 'beside his day');
  await checkPage(page, 'the invitations of another');
  await page.text('#invitation-note', 'He lands at eight');
  await page.evaluate('document.activeElement.blur()');
  // The list is read again after the answer. It comes while Cleo is choosing already, and leaves her there.
  await page.evaluate(`(() => {
    const send = XMLHttpRequest.prototype.send, open = XMLHttpRequest.prototype.open;
    window.heldBack = [];
    XMLHttpRequest.prototype.open = function (method, url) { this.isList = method === 'GET' && /api\\/invitations/.test(url); return open.apply(this, arguments); };
    XMLHttpRequest.prototype.send = function () { if (this.isList && window.heldBack) window.heldBack.push(() => send.apply(this, arguments)); else send.apply(this, arguments); };
    window.letGo = () => { const held = window.heldBack; window.heldBack = null; held.forEach(go => go()); };
  })()`);
  await page.key('m');
  await shows('You answered for Bob Hansen: maybe to Port strike E5.');
  await page.wait('window.heldBack.length > 0', 'the list is asked for');
  await page.click('#invitations-whose');
  await page.wait('!!document.querySelector("[role=option]")', 'the choices');
  await page.evaluate('performance.clearResourceTimings(); window.letGo()');
  await page.wait('performance.getEntriesByType("resource").some(e => /api\\/invitations/.test(e.name))', 'the list has come');
  await new Promise(done => setTimeout(done, 300));
  assert.ok(await page.evaluate('!!document.querySelector("[role=option]")'), 'the choices stay open');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=option]")', 'closed');
  await choose('#invitations-whose', 'My own');
  await gone('Port strike E5.');

  await as('ada@example.com', `event/ada@example.com/${invited}`);
  await shows('He lands at eight');
  const detail = await get(`api/events/ada@example.com/${invited}`);
  assert.equal(detail.tally.tentative, 1, "it is Bob's reply");
  assert.equal(detail.trail[0].actor, forBob);
  await page.click('button[aria-label^="Notifications"]');
  await shows(`${forBob} answers maybe`);
  await page.key('Escape');

  await as('bob@example.com', 'settings');
  await page.wait('!!document.querySelector("#delegate-remove-cleo-example-com")', 'the button');
  await page.click('#delegate-remove-cleo-example-com');
  await shows('Remove Cleo Berg as your delegate?');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=alertdialog]") && document.activeElement?.id === "delegate-remove-cleo-example-com"', 'nothing has ended, and the focus is back');
  await page.click('#delegate-remove-cleo-example-com');
  await page.click('[role=alertdialog] button', 'Remove');
  await shows('Nobody keeps your calendar for you.');
  await page.wait('document.activeElement?.id === "delegate"', 'the focus goes to the field for another');
  assert.deepEqual(problems(), []);
  await as('cleo@example.com', 'invitations');
  assert.equal(await page.evaluate("fetch('api/invitations?for=bob@example.com').then(r => r.status)"), 403, 'no longer');
  problems(/api\/invitations/);
});

test('an event of the quick dialog says who made it, for whom', { timeout: 120000 }, async () => {
  await as('frida@example.com', '');
  await page.wait('!!document.querySelector("#create-event")', 'the calendar');
  await page.click('#create-event');
  await page.wait('document.activeElement?.id === "event-title"', 'the dialog');
  await page.text('#event-title', 'Dana plan E5');
  await choose('#event-calendar', 'Dana Solberg');
  await page.click('[role=dialog] button', 'Save');
  await page.wait("fetch('api/events?q=Dana%20plan%20E5').then(r => r.json()).then(d => d.total === 1)", 'stored');
  const made = (await get('api/events?q=Dana%20plan%20E5')).items[0];
  assert.equal(made.calendarId, 'dana@example.com');
  await as('dana@example.com', `event/dana@example.com/${made.eventId}`);
  await page.click('[role=tab]', 'History');
  await shows('Frida Nilsen for Dana Solberg');
  await shows('Created the event');
  // The log is searched by the event's id: a title is not searched, since the event may be private.
  await as('ada@example.com', `audit?search=${made.eventId}`);
  await page.wait('/Frida Nilsen[^]*Created/.test(document.querySelector("main table")?.innerText || "")', 'the log has the event');
  assert.doesNotMatch(await page.evaluate('document.querySelector("main table").innerText'), /POST \//, 'in words, not as a request');
  assert.deepEqual(problems(), []);
});

test('Frida keeps the calendar of Dana; an auditor names nobody; Norwegian on a phone', { timeout: 180000 }, async () => {
  await as('evan@example.com', 'settings');
  await shows('Nobody keeps your calendar for you.');
  assert.equal(await page.evaluate('!!document.querySelector("#delegate-add")'), false, 'nothing to press without calendar.write');

  await as('frida@example.com', 'settings');
  await page.click('label', 'Norsk bokmål');
  await shows('Du er stedfortreder for');
  await page.setViewport(390, 844);
  await page.evaluate('document.querySelector("#delegate-add").scrollIntoView({ block: "center" })');
  assert.equal(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), true, 'fits a phone');
  await checkPage(page, 'innstillinger');
  await page.send('Page.navigate', { url: `${app.url}/#/invitations` });
  await choose('#invitations-whose', 'Dana Solberg');
  await shows('Du svarer for Dana Solberg');
  assert.equal(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), true, 'the invitations fit a phone');
  await checkPage(page, 'invitasjoner');
  await page.setViewport(1280, 900);
  await send('PUT', 'api/preferences', { locale: 'en', mode: 'light', density: 'normal' }, 200);
  assert.deepEqual(problems(), []);
});
