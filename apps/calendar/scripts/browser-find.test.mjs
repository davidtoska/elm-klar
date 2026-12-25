// Northstar browser cases of N14b, "Find a time": J12 in full (the proposal is red in Maya's column,
// turns green when it is dragged into her day, a suggestion fills the editor and its room, the typed
// title is still there and the leave guard is silent), an event in another zone, a person without a
// calendar, a public holiday with its name, and the page in Norwegian on a phone.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { drag, startApp } from './server.mjs';

let app;
let page;
const maya = 'employee0002@example.test';
const day = '2027-02-03';

before(async () => {
  app = await startApp({ prefix: '/calendar-app' });
  page = await browser({ waitMs: 20000 });
  await page.send('Emulation.setTimezoneOverride', { timezoneId: 'Europe/Oslo' });
  await page.setViewport(1280, 1000);
  await page.send('Page.navigate', { url: `${app.url}/` });
  await page.wait('!!document.querySelector("#auth-email")', 'the sign-in form');
});

after(async () => {
  await page?.close();
  await app?.close();
});

const problems = () => page.errors.filter(e => !/\/auth\/me/.test(e.url || ''));
let writes = 0;
const send = async (method, path, body, status) => {
  const got = await page.evaluate(`fetch(${JSON.stringify(path)}, { method: ${JSON.stringify(method)}, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'find-${++writes}' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
  assert.equal(got.status, status, JSON.stringify(got.body));
  return got.body;
};
const get = path => page.evaluate(`fetch(${JSON.stringify(path)}).then(r => r.json())`);

async function as(email, hash, ready) {
  await send('POST', 'auth/demo', { email }, 200);
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/${hash}` });
  await page.wait(ready, `the page ${hash}`);
}
const editor = '!!document.querySelector("#event-form")';
const fieldOf = label => `document.getElementById([...document.querySelectorAll('#event-form label')].find(l => l.textContent.trim().replace(/\\s*\\*$/, '') === ${JSON.stringify(label)})?.htmlFor || '')`;
const valueOf = label => page.evaluate(`(${fieldOf(label)})?.value`);
async function invite(text, option) {
  await page.click(`[id="${await page.evaluate(`(${fieldOf('Guests')})?.id`)}"]`);
  await page.send('Input.insertText', { text });
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes(${JSON.stringify(option)}))`, `the picker finds ${option}`);
  await page.evaluate(`[...document.querySelectorAll('[role=option]')].find(o => o.textContent.includes(${JSON.stringify(option)})).click()`);
  await page.key('Escape');
}
const standing = words => page.wait(`(document.querySelector('#find-standing')?.innerText || '').includes(${JSON.stringify(words)})`, `the standing says ${words}`);
// The proposals in the grid, by their accessible name.
const drafts = title => page.evaluate(`[...document.querySelectorAll('#find-grid [aria-label], #find-grid button')].map(e => { const r = e.getBoundingClientRect(); return { name: e.getAttribute('aria-label') || e.innerText, x: r.x, y: r.y, width: r.width, height: r.height }; }).filter(e => e.name.includes(${JSON.stringify(title)}) && e.height > 5)`);
const shows = text => page.wait(`document.body.innerText.includes(${JSON.stringify(text)})`, `the page says ${text}`);
const firstPick = `document.querySelector('[id^="find-pick-"]')`;

test('J12: the proposal is red for New York, dragging it turns it green, a suggestion fills the editor', { timeout: 240000 }, async () => {
  await as('ada@example.com', `event/new?title=J12%20planning&start=${day}T10:00&end=${day}T10:45`, editor);
  await invite('Maya', 'Maya Okafor');
  await page.click('#find-time');
  await page.wait('location.hash.includes("/event/new/find")', 'the address of the mode');
  assert.equal(await page.evaluate('!!document.querySelector("[role=alertdialog]")'), false, 'the leave guard is silent');
  await standing('Maya Okafor: Outside working hours');
  await checkPage(page, 'find a time at 1280');
  await page.evaluate(`document.querySelector('#find-grid').scrollIntoView({ block: 'center' })`);
  // The grid scrolls itself to the proposal when the answer comes: measure when it stands still.
  let before = [];
  for (let still = 0, i = 0; still < 4 && i < 60; i++) {
    await new Promise(r => setTimeout(r, 100));
    const now = await drafts('J12 planning');
    const hit = now[1] && await page.evaluate(`(document.elementFromPoint(${now[1].x + now[1].width / 2}, ${now[1].y + 6})?.closest('[aria-label]')?.getAttribute('aria-label') || '').includes('J12 planning')`);
    still = hit && JSON.stringify(now) === JSON.stringify(before) ? still + 1 : 0;
    before = now;
  }
  assert.equal(before.length, 2, `one proposal per person: ${JSON.stringify(before)}`);
  // From 10:00 to 15:00: ten half-hour slots down, in Maya's own column.
  const slot = await page.evaluate(`(() => { const at = t => [...document.querySelectorAll('#find-grid *')].find(e => !e.children.length && e.textContent.trim() === t).getBoundingClientRect().y; return (at('11:00') - at('10:00')) / 2; })()`);
  const from = { x: before[1].x + before[1].width / 2, y: before[1].y + 6 };
  await drag(page, from, { x: from.x, y: from.y + slot * 10 }, 14);
  await page.wait('/15:00 – 15:45/.test(document.querySelector("h2")?.parentElement.innerText || "") || document.body.innerText.includes("15:00 – 15:45")', 'the proposal moved to 15:00');
  await standing('Maya Okafor: Free');
  assert.equal((await drafts('J12 planning')).length, 2, 'every column moved with it');

  // A room too: the suggestions change, and picking one brings its time and room to the editor.
  await page.click('#find-need-room');
  await page.wait(`(${firstPick}?.innerText || '').includes('seats')`, 'suggestions with a room');
  const best = (await get(`api/suggestions?people=ada@example.com,${maya}&minutes=45&from=${day}T00:00&to=2027-02-17T00:00&zone=Europe/Oslo&room=1`)).items[1]; // the first is where the drag went
  await page.click(`#find-pick-${best.startMs}`);
  await page.wait(`document.querySelector('#find-pick-${best.startMs}').closest('li').innerText.includes('Chosen')`, 'the chosen row');
  await standing('Maya Okafor: Free');
  await standing(`${best.rooms[0].name}: Free`);
  await page.click('#find-done');
  await page.wait(editor, 'the editor again');
  assert.equal(await page.evaluate('!!document.querySelector("[role=alertdialog]")'), false, 'no question on the way back either');
  assert.equal(await valueOf('Title'), 'J12 planning', 'the typed title is still there');
  const wall = new Date(best.startMs).toLocaleTimeString('en-GB', { timeZone: 'Europe/Oslo', hour: '2-digit', minute: '2-digit' });
  assert.equal(await valueOf('Start time'), wall, 'the time of the suggestion');
  await shows(best.rooms[0].name);
  await page.click('#event-form button[type=submit]');
  await page.wait('/#\\/event\\/[^/]+\\/[^/]+$/.test(location.hash) && !location.hash.includes("/new")', 'saved');
  const saved = await page.evaluate(`fetch('api/events/' + location.hash.split('/').slice(2).join('/')).then(r => r.json())`);
  assert.equal(saved.occurrence.startMs, best.startMs, 'the server holds the suggested time');
  assert.equal(saved.rooms[0]?.name ?? saved.rooms[0], best.rooms[0].name, 'and the room');
  assert.deepEqual(problems(), []);
});

test('a stored event in another zone, an outside guest, an optional guest and the day buttons', { timeout: 180000 }, async () => {
  const made = await send('POST', 'api/events', { title: 'N14b New York', start: `${day}T10:00`, end: `${day}T11:00`, zone: 'America/New_York', guests: [{ email: maya }, { email: 'dana@partner.example' }] }, 201);
  await as('ada@example.com', `event/${encodeURIComponent('ada@example.com')}/${made.event.id}/edit/find`, '!!document.querySelector("#find-standing")');
  await shows('16:00 – 17:00');
  await standing('dana@partner.example: No calendar');
  assert.equal((await drafts('N14b New York')).length, 2, 'no column for a person without a calendar');
  // The event comes after the page: the grid still opens two hours before the proposal, not at 07:00.
  await page.wait(`(() => { const g = document.querySelector('#find-grid .klar-time-grid__body'); return Math.abs(g.scrollTop / g.querySelector('.klar-time-grid__columns').offsetHeight * 24 - 14) < 0.1; })()`, 'the hours from 14:00');
  // Maya need not be there: her clashes only rank lower.
  await page.evaluate(`[...document.querySelectorAll('input[type=checkbox]')].find(i => [...i.labels].some(l => l.innerText.includes('Maya'))).click()`);
  await page.wait(`[...document.querySelectorAll('[id^="find-pick-"]')].length > 5`, 'suggestions');
  await page.click('#find-next');
  await shows('Thursday 4 February 2027, 16:00 – 17:00');
  await page.click('#find-done');
  await page.wait(editor, 'the editor');
  assert.equal(await valueOf('Start time'), '10:00', 'the event keeps its own zone');
  assert.deepEqual(problems(), []);
});

test('without guests the page says what to do, and a public holiday is named', { timeout: 120000 }, async () => {
  await as('ada@example.com', 'event/new/find', '!!document.querySelector("#find-done")');
  await shows('Add people to compare their time');
  const made = await send('POST', 'api/events', { title: 'N14b May', start: '2027-05-18T10:00', end: '2027-05-18T11:00', zone: 'Europe/Oslo', guests: [{ email: 'bob@example.com' }] }, 201);
  await as('ada@example.com', `event/${encodeURIComponent('ada@example.com')}/${made.event.id}/edit/find`, '!!document.querySelector("#find-standing")');
  await page.click('#find-previous');
  await page.wait('document.body.innerText.includes("Constitution Day (Oslo head office)")', 'the holiday by name');
  await standing('Bob Hansen: Public holiday');
  assert.deepEqual(problems(), []);
});

test('Norwegian on a phone', { timeout: 120000 }, async () => {
  const made = await send('POST', 'api/events', { title: 'N14b telefon', start: `${day}T10:00`, end: `${day}T11:00`, zone: 'Europe/Oslo', guests: [{ email: maya }] }, 201);
  await send('PUT', 'api/preferences', { locale: 'nb' }, 200);
  await page.setViewport(390, 844, { mobile: true });
  await as('ada@example.com', `event/${encodeURIComponent('ada@example.com')}/${made.event.id}/edit/find`, '!!document.querySelector("#find-standing")');
  await standing('Maya Okafor: Utenfor arbeidstid');
  for (const text of ['Finn et tidspunkt', 'Må være med', 'Foreslåtte tider', 'Trenger et rom']) await shows(text);
  await checkPage(page, 'find a time at 390');
  assert.deepEqual(problems(), []);
});
