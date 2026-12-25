// Northstar browser cases of N11a, rooms in meetings: J13 (a taken room shows the panel with the
// clashing date; Cancel stores nothing) and J13b (a weekly series with one clashing date: "Book the
// room on the free dates"; that date reads "No room on this date"). Own file, own server.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp } from './server.mjs';

let app;
let page;

before(async () => {
  app = await startApp({ prefix: '/calendar-app' });
  page = await browser({ waitMs: 20000 });
  await page.send('Emulation.setTimezoneOverride', { timezoneId: 'Europe/Oslo' });
  await page.send('Page.navigate', { url: `${app.url}/` });
  await page.wait('!!document.querySelector("#auth-email")', 'the sign-in form');
  await page.click('button', 'Ada Lovelace (ada@example.com)');
  await page.wait('!!document.querySelector("#create-event")', 'the calendar of Ada');
});

after(async () => {
  await page?.close();
  await app?.close();
});

// The 409 these cases cause on purpose (a refused room) is not an error of the case.
const problems = () => page.errors.filter(e => !(/api\/events/.test(e.url || '') && /409/.test(e.text || '')) && !/\/auth\/me/.test(e.url || ''));

const fieldOf = label => `document.getElementById([...document.querySelectorAll('#event-form label')].find(l => l.textContent.trim().replace(/\\s*\\*$/, '') === ${JSON.stringify(label)})?.htmlFor || '')`;
const typeInto = async (label, value) => {
  const id = await page.evaluate(`(${fieldOf(label)})?.id`);
  assert.ok(id, `the field ${label}`);
  await page.text(`[id="${id}"]`, value);
  await page.key('Tab');
};
const apiWrite = (method, path, body, key) => page.evaluate(`fetch(${JSON.stringify(path)}, { method: ${JSON.stringify(method)},
  headers: { 'Content-Type': 'application/json', 'Idempotency-Key': ${JSON.stringify(key)} }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
const countTitled = title => page.evaluate(`fetch('api/events?q=' + encodeURIComponent(${JSON.stringify(title)}) + '&period=upcoming&pageSize=50').then(r => r.json()).then(j => j.items.filter(i => i.title === ${JSON.stringify(title)}).length)`);
const saveForm = () => page.evaluate('document.querySelector("#event-form button[type=submit]").click()');

async function chooseWeekly() {
  const kind = await page.evaluate(`(() => { const e = document.getElementById('event-repeat'); return e ? [e.tagName, e.getAttribute('role') || '', e.type || ''].join('|') : 'none'; })()`);
  if (/^SELECT/.test(kind)) {
    await page.evaluate(`(() => { const s = document.getElementById('event-repeat'); const o = [...s.options].find(o => o.textContent.trim() === 'Weekly'); s.value = o.value; s.dispatchEvent(new Event('input', { bubbles: true })); s.dispatchEvent(new Event('change', { bubbles: true })); })()`);
  } else if (/combobox|BUTTON/.test(kind)) {
    await page.click('#event-repeat');
    await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.trim() === 'Weekly')`, 'the frequencies');
    await page.click('[role=option]', 'Weekly');
  } else {
    const done = await page.evaluate(`(() => {
      const radio = [...document.querySelectorAll('input[type=radio],[role=radio]')].find(r => (r.labels?.[0]?.textContent || r.textContent || '').trim() === 'Weekly');
      if (!radio) return false;
      radio.click();
      return true;
    })()`);
    assert.ok(done, `the choice Weekly (the frequency control is ${kind})`);
  }
  await page.wait(`/weekly|every week/i.test(document.querySelector('#event-form')?.closest('main')?.innerText || document.body.innerText)`, 'the rule in words');
}

// A room that is free at the time asked for, by name: the first open room of the tree.
async function aFreeRoom(day) {
  const tree = await page.evaluate(`fetch('api/rooms/tree?from=${day}T21:00&to=${day}T22:00&zone=Europe/Oslo').then(r => r.json())`);
  const rooms = tree.sites.flatMap(s => s.floors.flatMap(f => f.rooms)).filter(r => r.policy === 'open' && r.busyUntilMs === null);
  assert.ok(rooms.length > 0, 'an open room');
  return rooms[0];
}

// The editor on a day, one hour before the evening slot, with the room picked in the tree; then
// the times move into the slot the room is taken in (the room stays chosen).
async function editorWithRoom(title, day, room) {
  // a fresh page: the draft of the case before is not this one
  await page.send('Page.navigate', { url: `${app.url}/` });
  await page.wait('!!document.querySelector("#create-event")', 'the calendar again');
  await page.evaluate(`location.hash = ${JSON.stringify(`#/event/new?title=${encodeURIComponent(title)}&start=${day}T20:00&end=${day}T21:00`)}`);
  await page.wait(`!!document.querySelector('#event-form') && !!(${fieldOf('Title')}) && !!document.getElementById('event-room')`, 'the editor with the room field');
  await page.click('[id="event-room"]');
  await page.wait('!!document.querySelector("[role=tree]")', 'the tree of rooms opens');
  await page.send('Input.insertText', { text: room.name });
  await page.wait(`[...document.querySelectorAll('[role=treeitem]')].some(e => e.textContent.includes(${JSON.stringify(room.name)}))`, 'the room found by its name');
  await page.evaluate(`[...document.querySelectorAll('[role=treeitem]')].find(e => e.textContent.includes(${JSON.stringify(room.name)})).click()`);
  await page.wait(`document.getElementById('event-room')?.textContent.includes(${JSON.stringify(room.name)})`, 'the room is chosen');
  await typeInto('Start time', '21:00');
  await typeInto('End time', '22:00');
}

test('J13 room clash: a taken room shows the panel with the clashing date; Cancel stores nothing', { timeout: 240000 }, async () => {
  const day = '2026-12-21';
  const room = await aFreeRoom(day);
  const made = await apiWrite('POST', 'api/events', { title: 'J13 Taken', start: `${day}T21:00`, end: `${day}T22:00`, zone: 'Europe/Oslo', rooms: [room.id] }, `j13-a-${Date.now()}`);
  assert.equal(made.status, 201, JSON.stringify(made.body));
  await editorWithRoom('J13 Clash', day, room);
  await saveForm();
  await page.wait('!!document.querySelector("#room-book-free")', 'the panel of the clash');
  assert.match(await page.evaluate('document.body.innerText'), new RegExp(day), 'the clashing date is named');
  assert.equal(await countTitled('J13 Clash'), 0, 'a refused booking stores nothing');
  await page.click('#room-clash-cancel');
  await page.wait('!document.querySelector("#room-book-free")', 'the panel closes');
  assert.equal(await countTitled('J13 Clash'), 0, 'Cancel stores nothing');
  assert.deepEqual(problems(), []);
});

test('the dialog of an event has the room apart from the guests, by name, and the quick editor keeps it', { timeout: 180000 }, async () => {
  const room = await aFreeRoom('2026-12-17');
  const made = await apiWrite('POST', 'api/events', { title: 'Room apart', start: '2026-12-17T21:00', end: '2026-12-17T22:00', zone: 'Europe/Oslo', guests: [{ email: 'cleo@example.com' }, { email: 'dana@example.com' }], rooms: [room.id] }, 'room-apart-1');
  assert.equal(made.status, 201, JSON.stringify(made.body));
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/agenda/2026-12-17` });
  const row = "[...document.querySelectorAll('main [id^=\"occurrence-\"]')].find(e => e.textContent.includes('Room apart'))";
  await page.wait(`!!(${row})`, 'its row');
  await page.evaluate(`(${row}).scrollIntoView({ block: 'center' })`);
  await page.evaluate(`(${row}).setAttribute('data-press', '')`);
  await page.click('[data-press]');
  const dialog = 'document.querySelector("[role=dialog]")?.innerText || ""';
  await page.wait(`(${dialog}).includes('Cleo Berg') && (${dialog}).includes('Dana Solberg')`, 'the guests by name');
  const words = await page.evaluate(dialog);
  assert.match(words, /3 guests/, 'the organiser and two guests, as on the event page');
  assert.ok(words.includes(room.name) && !words.includes('rooms.example.test'), `the room by its name: ${words}`);
  await page.click('[role=dialog] button', 'Edit');
  await page.wait('!!document.querySelector("#event-title")', 'the quick editor');
  assert.doesNotMatch(await page.evaluate(dialog), /rooms\.example\.test/, 'the room is not among the guests');
  await page.text('#event-title', 'Room apart again');
  await page.click('[role=dialog] button', 'Save');
  await page.wait("fetch('api/events?q=Room%20apart%20again').then(r => r.json()).then(d => d.total === 1)", 'stored');
  const kept = await page.evaluate(`fetch('api/events/ada@example.com/${made.body.event.id}').then(r => r.json())`);
  assert.deepEqual(kept.rooms.map(r => r.name), [room.name], 'the room is still booked');
  assert.deepEqual(problems(), []);
});

test('J13b recurring room: a weekly series with one clashing date; "Book the room on the free dates"; that date reads "No room on this date"', { timeout: 240000 }, async () => {
  const day = '2026-12-22';
  const clash = '2026-12-29';
  const room = await aFreeRoom(day);
  const made = await apiWrite('POST', 'api/events', { title: 'J13b Taken', start: `${clash}T21:00`, end: `${clash}T22:00`, zone: 'Europe/Oslo', rooms: [room.id] }, `j13b-a-${Date.now()}`);
  assert.equal(made.status, 201, JSON.stringify(made.body));
  await editorWithRoom('J13b Weekly', day, room);
  await chooseWeekly();
  await saveForm();
  await page.wait('!!document.querySelector("#room-book-free")', 'the panel of the clash');
  assert.match(await page.evaluate('document.body.innerText'), new RegExp(clash), 'the clashing date is named');
  await page.click('#room-book-free');
  await page.wait('location.hash.startsWith("#/event/") && !location.hash.includes("/edit") && !location.hash.includes("/new")', 'the event page after the save');
  const [cal, id] = (await page.evaluate('location.hash')).replace(/^#\/event\//, '').split(/[?]/)[0].split('/').map(decodeURIComponent);
  const at = date => Date.parse(`${date}T21:00:00+01:00`);
  const detail = async date => page.evaluate(`fetch('api/events/${encodeURIComponent(cal)}/${encodeURIComponent(id)}?at=${at(date)}').then(r => r.json())`);
  assert.equal((await detail(day)).rooms[0].response, 'accepted', 'the first week has the room');
  assert.equal((await detail(clash)).rooms[0].response, 'declined', 'the clashing week has no room');
  await page.evaluate(`location.hash = '#/event/${encodeURIComponent(cal)}/${encodeURIComponent(id)}?at=${at(clash)}'`);
  await page.wait('document.body.innerText.includes("No room on this date")', 'the page says it');
  assert.deepEqual(problems(), []);
});
