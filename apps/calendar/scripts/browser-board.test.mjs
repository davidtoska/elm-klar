// Northstar browser cases of N12, the rooms board and the room requests: J14 (a drag on a room
// column books it; a second person's drag onto it springs back; an own booking is dragged to
// another room), J15 (an employee asks for a room that needs approval; Gro of facilities approves
// with `a`; the overlapping request is declined with the reason; one is declined with `x`, one is
// approved in another room with `m`), and C8 for facilities (an employee sees no entry for the
// requests and gets No access; an auditor sees the board read-only). Own file, own server.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { drag, startApp } from './server.mjs';

let app;
let page;
const gro = 'employee5000@example.test';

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
  const got = await page.evaluate(`fetch(${JSON.stringify(path)}, { method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'board-test-${++writes}' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
  assert.equal(got.status, status, JSON.stringify(got.body));
  return got.body;
};

async function as(email, hash) {
  await post('auth/demo', { email }, 200);
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/${hash}` });
  await page.wait('!!document.querySelector(\'a[href="#/workplace"]\')', `${email} signed in`);
}

// A Monday far from the seeded meetings, and the rooms of Oslo that anyone may book.
const day = '2027-05-10';
const boardOf = date => get(`api/rooms/board?site=oslo&date=${date}&zone=Europe/Oslo`);
const event = title => `[...document.querySelectorAll('#rooms-grid *')].find(e => (e.getAttribute('aria-label') || '').includes(${JSON.stringify(title)}))`;
const boxOf = expression => page.evaluate(`(() => { const e = ${expression}; if (!e) return null; e.scrollIntoView({ block: 'nearest' }); const r = e.getBoundingClientRect(); return { x: r.x, y: r.y, width: r.width, height: r.height }; })()`);

test('J14: a drag on a room column books it, and a second person\'s drag onto it springs back', { timeout: 120000 }, async () => {
  await as('bob@example.com', `rooms/board/oslo/${day}`);
  await page.wait('!!document.querySelector("#rooms-grid")', 'the board');
  const board = await boardOf(day);
  assert.ok(board.rooms.length <= 12, 'at most twelve rooms');
  const open = board.rooms.map((r, i) => ({ ...r, i })).filter(r => r.policy === 'open' && !board.items.some(o => o.roomId === r.id));
  assert.ok(open.length >= 2, 'two open rooms with nothing that day');
  await page.wait(`${text}.includes(${JSON.stringify(open[0].name)})`, 'the room columns');
  await page.wait(`${text}.includes("Drag in a room's column to book it.")`, 'Bob may book');
  await checkPage(page, 'rooms board at 1280');

  // The board opens at midnight and scrolls to the working day: measure when it stands still there.
  const ready = () => page.wait(`(() => {
    const e = [...document.querySelectorAll('#rooms-grid *')].find(e => e.children.length === 0 && e.textContent.trim() === '09:00');
    const y = e ? e.getBoundingClientRect().y : 0;
    const still = y > 200 && y < 600 && window.lastY === y;
    window.lastY = y;
    return still;
  })()`, 'the board at the working day');
  const at = async (room, time) => {
    await ready();
    const heads = await page.evaluate(`[...document.querySelectorAll('#rooms-grid [role=columnheader]')].map(e => { const r = e.getBoundingClientRect(); return { text: e.textContent, x: r.x + r.width / 2 }; })`);
    const head = heads.find(h => h.text.includes(room.name));
    const hours = await page.evaluate(`[...document.querySelectorAll('#rooms-grid *')].filter(e => e.children.length === 0 && /^\\d\\d:00$/.test(e.textContent.trim())).map(e => { const r = e.getBoundingClientRect(); return { text: e.textContent.trim(), y: r.y + r.height / 2 }; })`);
    const one = hours.find(h => h.text === '10:00');
    const two = hours.find(h => h.text === '11:00');
    assert.ok(head && one && two, `the column of ${room.name} and the hours`);
    return { x: head.x, y: one.y + (two.y - one.y) * (time - 10) };
  };
  const pull = async (from, to) => drag(page, from, to);

  await pull(await at(open[0], 10.1), await at(open[0], 11.4));
  await page.wait('!!document.querySelector("#rooms-title")', 'the dialog for the title');
  await page.click('#rooms-book-save');
  await page.wait(`${text}.includes('Give the meeting a title.')`, 'a title is needed');
  await page.text('#rooms-title', 'Board drag J14');
  await page.click('#rooms-book-save');
  await page.wait(`${text}.includes('Board drag J14 is booked in')`, 'booked');
  const mine = (await boardOf(day)).items.find(o => o.title === 'Board drag J14');
  assert.equal(mine.roomId, open[0].id);

  // the own booking goes to another room
  await page.wait(`!!(${event('Board drag J14')})`, 'the booking on the board');
  const box = await boxOf(event('Board drag J14'));
  await pull({ x: box.x + box.width / 2, y: box.y + box.height / 2 }, { x: (await at(open[1], 10)).x, y: box.y + box.height / 2 });
  await page.wait(`fetch('api/rooms/board?site=oslo&date=${day}&zone=Europe/Oslo').then(r => r.json()).then(b => b.items.some(o => o.title === 'Board drag J14' && o.roomId === ${JSON.stringify(open[1].id)}))`, 'moved to the other room');

  // Cleo drags onto it: refused with the reason, and nothing is stored
  await as('cleo@example.com', `rooms/board/oslo/${day}`);
  await page.wait('!!document.querySelector("#rooms-grid")', 'the board of Cleo');
  await page.wait(`(${JSON.stringify(open[1].name)}, ${text}.includes(${JSON.stringify(open[1].name)}))`, 'the columns');
  await page.wait(`${text}.includes("Drag in a room's column to book it.")`, 'Cleo may book');
  await page.wait(`!!(${event('Busy')})`, 'the booking of Bob, without its title');
  await pull(await at(open[1], 9.1), await at(open[1], 10.9));
  await page.wait(`${text}.includes(${JSON.stringify(`${open[1].name} is already booked`)})`, 'the reason');
  assert.equal((await boardOf(day)).items.filter(o => o.roomId === open[1].id).length, 1, 'still one booking');
  assert.deepEqual(problems(), []);
});

const openRow = async title => {
  const row = `[...document.querySelectorAll('[id^="room-queue-item-"]')].find(e => e.innerText.split('\\n')[0].trim() === ${JSON.stringify(title)})`;
  await page.wait(`!!(${row})`, `the row ${title}`);
  await page.evaluate(`(${row}).setAttribute('data-press', '')`);
  await page.click('[data-press]');
  await page.evaluate("document.querySelectorAll('[data-press]').forEach(e => e.removeAttribute('data-press'))");
  await page.wait(`[...document.querySelectorAll('h2,h3')].some(h => h.textContent.trim() === ${JSON.stringify(title)})`, `${title} open`);
};

test('J15: facilities approve with a, decline with x and approve in another room with m', { timeout: 150000 }, async () => {
  await as('cleo@example.com', 'rooms');
  const site = await get('api/rooms/board?zone=Europe/Oslo&date=2027-05-11&site=oslo');
  const room = site.rooms.find(r => r.policy === 'approval');
  assert.ok(room, 'a room that needs approval');
  const ask = async (title, start, end) => (await post('api/events', { calendarId: 'cleo@example.com', title, start, end, zone: 'Europe/Oslo', guests: [], rooms: [room.id] }, 201)).event.id;
  const reply = async id => (await get(`api/events/cleo@example.com/${id}`)).rooms.map(r => `${r.name} ${r.response}`);
  const first = await ask('Strategy day', '2027-05-11T10:00', '2027-05-11T11:00');
  const overlap = await ask('Overlapping ask', '2027-05-11T10:30', '2027-05-11T11:30');
  const refused = await ask('Painted room', '2027-05-11T13:00', '2027-05-11T14:00');
  const moved = await ask('Goes elsewhere', '2027-05-11T15:00', '2027-05-11T16:00');

  await as(gro, 'room-requests');
  await openRow('Strategy day');
  await page.wait(`[...document.querySelectorAll('#request-day *')].some(e => (e.getAttribute('aria-label') || '').includes('Overlapping ask'))`, 'the room\'s day beside it');
  await checkPage(page, 'room requests at 1280');
  await page.key('a');
  await page.wait(`${text}.includes('Strategy day has ${room.name}. 1 overlapping request was declined.')`, 'approved');
  await page.wait(`!${text}.includes('Overlapping ask')`, 'the declined request has left the queue');
  await page.wait(`[...document.querySelectorAll('h2,h3')].some(h => h.textContent.trim() === 'Painted room')`, 'the next request opens');
  await page.wait('document.activeElement?.id.startsWith("room-queue-item-") && document.activeElement.innerText.includes("Painted room")', 'and its row has the focus');
  await openRow('Painted room');
  await page.key('x');
  await page.wait('document.activeElement?.id === "request-reason"', 'the reason has the focus');
  await page.click('#request-decline-send');
  await page.wait(`${text}.includes('Say why, so the organiser knows what to do.')`, 'a reason is needed');
  await page.text('#request-reason', 'The room is being painted');
  await page.click('#request-decline-send');
  await page.wait(`${text}.includes('The request for Painted room was declined.')`, 'declined');
  await page.wait('document.activeElement?.id.startsWith("room-queue-item-")', 'the focus is on the next request');
  await openRow('Goes elsewhere');
  await page.key('m');
  await page.wait('!!document.querySelector("#request-other-room")', 'the other rooms');
  await page.wait(`!document.querySelector('#request-other-room').disabled`, 'the rooms are here');
  await page.click('#request-other-room');
  await page.wait('document.querySelectorAll("[role=option]").length > 0', 'free rooms');
  const other = await page.evaluate(`document.querySelector('[role=option]').innerText.split('\\n')[0].trim()`);
  await page.click('[role=option]');
  await page.click('#request-move-send');
  await page.wait(`${text}.includes(${JSON.stringify(`Goes elsewhere has ${other}.`)})`, 'approved in the other room');

  await as('cleo@example.com', 'invitations');
  assert.deepEqual(await reply(first), [`${room.name} accepted`]);
  assert.deepEqual(await reply(overlap), [`${room.name} declined`]);
  assert.deepEqual(await reply(refused), [`${room.name} declined`]);
  assert.deepEqual(await reply(moved), [`${other} accepted`]);
  await page.wait(`${text}.includes('approved the room for Strategy day')`, 'Cleo is told');

  // The page of the event says how it stands with the room, and why.
  const pending = await ask('Waits for a room', '2027-05-11T17:00', '2027-05-11T18:00');
  const main = 'document.querySelector("main").innerText';
  await as('cleo@example.com', `event/cleo@example.com/${pending}`);
  await page.wait(`${main}.includes('${room.name}') && /waiting for approval/i.test(${main})`, 'the room waits');
  await as('cleo@example.com', `event/cleo@example.com/${refused}`);
  await page.wait(`/declined/i.test(${main}) && ${main}.includes('The room is being painted') && !/No room on this date/.test(${main})`, 'the refusal with its reason');
  await page.click('[role=tab]', 'History');
  await page.wait(`${main}.includes('Declined ${room.name}: The room is being painted')`, 'and in the history');
  assert.deepEqual(problems(), []);
});

test('the open request follows the search, so a decision never goes to one the list hides', { timeout: 120000 }, async () => {
  await as('cleo@example.com', 'rooms');
  const room = (await get('api/rooms/board?zone=Europe/Oslo&date=2027-06-08&site=oslo')).rooms.find(r => r.policy === 'approval');
  const ask = async (title, date) => (await post('api/events', { calendarId: 'cleo@example.com', title, start: `${date}T10:00`, end: `${date}T11:00`, zone: 'Europe/Oslo', guests: [], rooms: [room.id] }, 201)).event.id;
  const hidden = await ask('Hidden request', '2027-06-08');
  const sought = await ask('Sought request', '2027-06-09');
  const reply = async id => (await get(`api/events/cleo@example.com/${id}`)).rooms.map(r => r.response);
  const heading = title => `[...document.querySelectorAll('#room-queue-detail h2, #room-queue-detail h3')].some(h => h.textContent.trim() === '${title}')`;
  await as(gro, 'room-requests');
  await openRow('Hidden request');
  await page.wait(heading('Hidden request'), 'it is open');
  await page.text('#room-queue-search', 'sought req');
  await page.wait(heading('Sought request'), 'the hit is open');
  await page.click('#request-approve');
  await page.wait(`${text}.includes('Sought request has ${room.name}.')`, 'the hit is approved');
  await page.wait('!document.querySelector("#request-approve") && !document.querySelector(\'[id^="room-queue-item-"]\')', 'no hits: nothing to decide');
  await as('cleo@example.com', 'rooms');
  assert.deepEqual(await reply(sought), ['accepted']);
  assert.deepEqual(await reply(hidden), ['needsAction'], 'the hidden one still waits');
  assert.deepEqual(problems(), []);
});

test('the board opens at the working hours each time', { timeout: 90000 }, async () => {
  await as('ada@example.com', 'rooms');
  const top = `(() => { const e = [...document.querySelectorAll('#rooms-grid, #rooms-grid *')].find(e => e.scrollHeight > e.clientHeight + 50 && /auto|scroll/.test(getComputedStyle(e).overflowY)); return e ? e.scrollTop : -1; })()`;
  await page.wait(`${top} > 100`, 'the first time');
  await page.click('a[href="#/people"]');
  await page.wait('location.hash.startsWith("#/people") && !document.querySelector("#rooms-grid")', 'another page');
  await page.click('a[href="#/rooms"]');
  await page.wait('!!document.querySelector("#rooms-grid")', 'the rooms again');
  await page.wait(`${top} > 100`, 'the second time');
  assert.deepEqual(problems(), []);
});

test('C8 facilities: an employee sees no requests entry and gets No access, an auditor a read-only board', { timeout: 120000 }, async () => {
  await as('cleo@example.com', 'room-requests');
  await page.wait(`${text}.includes('It needs the permission "Decide room requests".')`, 'No access names the permission');
  assert.equal(await page.evaluate(`!!document.querySelector('a[href="#/room-requests"]')`), false, 'no entry');
  assert.equal(await page.evaluate(`!!document.querySelector('a[href="#/rooms"]')`), true, 'the board has one');
  await as('evan@example.com', `rooms/board/oslo/${day}`);
  await page.wait(`${text}.includes('How the rooms are booked on one day.')`, 'the board, read-only');
  await as(gro, 'rooms');
  await page.wait(`!!document.querySelector('a[href="#/room-requests"]')`, 'Gro has the entry');
  assert.deepEqual(problems(), []);
});

test('both pages in Norwegian and on a phone', { timeout: 120000 }, async () => {
  await as(gro, 'rooms');
  assert.equal(await page.evaluate(`fetch('api/preferences', { method: 'PUT', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'board-nb' }, body: JSON.stringify({ locale: 'nb' }) }).then(r => r.status)`), 200);
  await page.setViewport(390, 844, { mobile: true });
  await as(gro, `rooms/board/oslo/${day}`);
  await page.wait(`${text}.includes('Plasser, minst')`, 'the board in Norwegian');
  await checkPage(page, 'rooms board at 390');
  await as(gro, 'room-requests');
  // On a phone the queue is the list first; the request opens over it when it is chosen.
  await page.wait(`${text}.includes('Romforespørsler') && !!document.querySelector('[id^="room-queue-item-"]')`, 'the requests in Norwegian');
  await checkPage(page, 'the list of room requests at 390');
  await page.click('[id^="room-queue-item-"]');
  await page.wait(`${text}.includes('Godkjenn i et annet rom')`, 'the request in Norwegian');
  await page.wait('document.querySelector("#request-day-body")?.scrollTop > 100', 'the day opens at the meeting');
  await checkPage(page, 'room requests at 390');
  await page.setViewport(1280, 900);
  assert.deepEqual(problems(), []);
});
