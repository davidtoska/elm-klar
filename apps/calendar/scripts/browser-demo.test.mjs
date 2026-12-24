// Northstar browser case DEMO of N23: the eight steps of the demo script in the README, at the full
// seed with the simulated colleagues running. Every step presses what a presenter presses; the
// server's answers are read only to know what to look for and what was stored. Own file, own server.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { drag, startApp } from './server.mjs';

// Monday morning in the demo week. The server and the browser both start there.
const morning = '2026-12-14T08:00:00+01:00';
let app;
let page;

before(async () => {
  app = await startApp({ prefix: '/calendar-app', clockValue: morning, args: ['--seed-size', 'full', '--simulate', '--simulate-interval', '5s'] });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setTimezoneOverride', { timezoneId: 'Europe/Oslo' });
  await page.send('Page.addScriptToEvaluateOnNewDocument', { source: `(() => {
    const Real = Date, ahead = ${Date.parse(morning) - Date.now()};
    window.Date = class extends Real { constructor(...given) { given.length ? super(...given) : super(Real.now() + ahead); } static now() { return Real.now() + ahead; } };
  })()` });
  await page.setViewport(1280, 1200);
});

after(async () => {
  await page?.close();
  await app?.close();
});

const CTRL = 2;
const text = 'document.body.innerText';
const says = words => page.wait(`${text}.includes(${JSON.stringify(words)})`, `the page says ${words}`);
const get = path => page.evaluate(`fetch(${JSON.stringify(path)}).then(r => r.json())`);
const problems = () => page.errors.splice(0).filter(e => !/\/auth\/me/.test(e.url || ''));
const hash = value => page.evaluate(`location.hash = ${JSON.stringify('#/' + value)}`);
const boxOf = expression => page.evaluate(`(() => { const e = ${expression}; if (!e) return null; const r = e.getBoundingClientRect(); return { x: r.x, y: r.y, width: r.width, height: r.height }; })()`);
// A grid scrolls itself when its answer comes: measure an element when it has stood still.
async function still(expression, description) {
  let last = '';
  for (let same = 0, i = 0; i < 200; i++) {
    const now = JSON.stringify(await boxOf(expression));
    same = now !== 'null' && now === last ? same + 1 : 0;
    if (same === 4) return JSON.parse(now);
    last = now;
    await new Promise(r => setTimeout(r, 100));
  }
  throw Error(`Never stood still: ${description}`);
}
async function press(expression, description) {
  await page.wait(`!!(${expression})`, description);
  await page.evaluate(`(${expression}).setAttribute('data-press', '')`);
  await page.click('[data-press]');
  await page.evaluate("document.querySelectorAll('[data-press]').forEach(e => e.removeAttribute('data-press'))");
}
// Closes the messages in the corner: one with an action stays for 8 seconds.
async function noToasts() {
  const close = `document.querySelector('[id^="toasts-"][id$="-close"]')`;
  while (await page.evaluate(`!!${close}`)) await page.evaluate(`${close}?.click(); new Promise(r => setTimeout(r, 400))`);
}
async function palette(words, option) {
  await page.key('k', CTRL);
  await page.wait(`document.activeElement.getAttribute('role') === 'combobox' && !!document.activeElement.closest('[role="dialog"]')`, 'the palette');
  await page.send('Input.insertText', { text: words });
  await page.wait(`(document.querySelector('[role="option"][aria-selected="true"]')?.textContent || '').includes(${JSON.stringify(option)})`, `${option} first for "${words}"`);
  await page.key('Enter');
  await page.wait('!document.querySelector("[role=dialog]")', 'the palette closes');
}
// The user menu, "Switch demo user", the name.
async function switchTo(name) {
  await page.click('#user-menu-trigger');
  await press(`[...document.querySelectorAll('[role=menu] [role=menuitem]')].find(e => e.textContent.includes('Switch demo user'))`, 'Switch demo user');
  await press(`[...document.querySelectorAll('[role=menu] [role^=menuitem]')].find(e => e.textContent.includes(${JSON.stringify(name)}))`, `${name} in the menu`);
  await page.wait(`document.querySelector('#user-menu-trigger')?.parentElement && fetch('api/session').then(r => r.json()).then(s => JSON.stringify(s).includes(${JSON.stringify(name)}))`, `${name} is signed in`);
  await page.wait('document.readyState === "complete" && !!document.querySelector(\'a[href="#/workplace"]\') && !document.querySelector("[role=menu]")', 'the page of the new user');
}
const gridEvent = (title, more = '') => `[...document.querySelectorAll('#calendar-grid .klar-time-grid__event')].find(e => (e.getAttribute('aria-label') || '').startsWith(${JSON.stringify(title + ',')}) && e.getAttribute('aria-label').includes(${JSON.stringify(more)}))`;
// Drags an event of the week to a day (0 is Monday) and an hour. The seven day columns are read
// from the grid, so the target is where a person would let go.
async function dragInWeek(event, day, hour) {
  await page.wait(`!!(${event})`, 'the event in the week');
  await page.evaluate(`(${event}).scrollIntoView({ block: 'center' })`);
  const box = await still(event, 'the event');
  const column = await boxOf(`document.querySelectorAll('#calendar-grid .klar-time-grid__column')[${day}]`);
  const top = await boxOf(event);
  await drag(page, { x: box.x + Math.min(12, box.width / 2), y: box.y + 6 }, { x: column.x + column.width / 2, y: column.y + column.height * hour / 24 + 6 + (top.y - box.y) }, 14);
}
const bobs = async (title, from = '2026-12-14', to = '2026-12-20') => (await get(`api/occurrences?from=${from}&to=${to}&zone=Europe/Oslo&calendars=primary`)).items.filter(o => o.title === title);

test('DEMO: the eight steps of the demo script at the full seed', { timeout: 230000 }, async () => {
  // 1. Bob's week, live.
  await page.send('Page.navigate', { url: `${app.url}/` });
  await press(`[...document.querySelectorAll('button')].find(b => b.textContent.includes('Bob Hansen'))`, "Bob's button");
  await page.wait(`!!(${gridEvent('Operations stand-up')})`, 'the stand-up in the week');
  assert.ok(await page.evaluate(`document.querySelectorAll('#calendar-grid .klar-time-grid__event').length >= 18`), 'a full week');
  await page.wait(`[...document.querySelectorAll('button')].some(b => b.textContent.trim() === 'Live')`, 'Live in the header');
  const count = 'Number((document.getElementById("bell-unread")?.textContent || "0").replace(/\\D/g, "") || 0)';
  const first = await page.evaluate(count);
  await page.wait(`${count} > ${first}`, 'the bell counts up by itself');
  await checkPage(page, 'the week at the full seed');

  // Two teams' calendars go out of the way: where five events overlap, the grid puts the shortest behind "+2".
  for (const name of ['Compliance planning', 'Engineering planning']) {
    const box = `[...document.querySelectorAll('input[type=checkbox]')].find(i => (i.getAttribute('aria-label') || i.labels?.[0]?.textContent || '').trim() === ${JSON.stringify(name)})`;
    await press(box, name);
    await page.wait(`!(${box}).checked`, `${name} is off`);
  }
  await page.wait(`![...document.querySelectorAll('#calendar-grid .klar-time-grid__event')].some(e => /^(Engineering|Compliance) ·/.test(e.getAttribute('aria-label') || ''))`, 'their events are gone');

  // 2. Create with the keyboard, drag, Undo, drag again.
  await page.click('main h1'); // a key is not a shortcut while a checkbox has the focus
  await page.key('c');
  await page.wait('document.activeElement.id === "event-title"', 'focus in the title');
  await page.send('Input.insertText', { text: 'Supplier review' });
  await page.key('Enter');
  await page.wait(`!document.querySelector('[role=dialog]') && !!(${gridEvent('Supplier review')})`, 'the event in the week');
  const [made] = await bobs('Supplier review');
  const thursday = Date.parse('2026-12-17T13:00+01:00');
  const starts = ms => page.wait(`fetch('api/occurrences?from=2026-12-14&to=2026-12-21&zone=Europe/Oslo&calendars=primary').then(r => r.json()).then(b => b.items.some(o => o.title === 'Supplier review' && o.startMs === ${ms}))`, `Supplier review starts at ${new Date(ms).toISOString()}`);
  await dragInWeek(gridEvent('Supplier review'), 3, 13);
  await starts(thursday);
  await press(`[...document.querySelectorAll('button')].filter(b => b.textContent.trim() === 'Undo').find(b => { let e = b; while (e && !/was (changed|moved)/.test(e.innerText)) e = e.parentElement; return e && [...e.querySelectorAll('button')].filter(x => x.textContent.trim() === 'Undo').length === 1; })`, 'Undo in the message about the move');
  await starts(made.startMs);
  await page.wait(`!(${gridEvent('Supplier review', '13:00 to')})`, 'drawn where it was');
  await dragInWeek(gridEvent('Supplier review'), 3, 13);
  await starts(thursday);

  assert.ok(await page.evaluate(`!!document.querySelector('#calendar-grid .klar-time-grid__now')`), 'the now line');

  // 3. One stand-up moves; the guests are asked again; next week stays.
  const standUp = `[...document.querySelectorAll('#calendar-grid .klar-time-grid__column')][1].querySelector('.klar-time-grid__event[aria-label^="Operations stand-up,"]')`;
  await dragInWeek(standUp, 1, 9.5);
  await page.wait('!!document.querySelector("#move-scope")', 'the question');
  await says('9 guests will be asked to reply again');
  assert.equal(await page.evaluate(`[...document.querySelectorAll('input[name=move-scope]')].find(i => i.checked).closest('label').textContent.trim()`), 'This event');
  await page.click('button', 'Move');
  await page.wait('!document.querySelector("#move-scope")', 'the question closes');
  await page.wait(`(${standUp})?.getAttribute('aria-label').includes('09:30')`, 'Tuesday at 09:30');
  const clockOf = o => new Date(o.startMs).toLocaleTimeString('en-GB', { timeZone: 'Europe/Oslo', hour: '2-digit', minute: '2-digit' });
  assert.deepEqual((await bobs('Operations stand-up')).map(clockOf).sort(), ['09:00', '09:00', '09:00', '09:00', '09:30']);
  assert.ok((await bobs('Operations stand-up', '2026-12-21', '2026-12-27')).every(o => clockOf(o) === '09:00'), 'next week is unmoved');

  // 4. Guests, their time, a free time and a room.
  const [review] = await bobs('Supplier review');
  await page.click(`#calendar-grid .klar-time-grid__event[aria-label^="Supplier review,"]`);
  await press(`[...document.querySelectorAll('[role=dialog] button, [role=dialog] a')].find(b => b.textContent.trim() === 'Open the event page')`, 'Open the event page in the details');
  await press(`[...document.querySelectorAll('main button, main a')].find(b => b.textContent.trim() === 'Edit')`, 'Edit on the page of the event');
  await page.wait('!!document.querySelector("#event-form")', 'the full editor');
  const guests = `document.getElementById([...document.querySelectorAll('#event-form label')].find(l => l.textContent.trim() === 'Guests').htmlFor)`;
  for (const [typed, name] of [['Cleo', 'Cleo Berg'], ['Frida', 'frida@example.com'], ['Maya', 'Maya Okafor']]) {
    await page.click(`[id="${await page.evaluate(`${guests}.id`)}"]`);
    await page.send('Input.insertText', { text: typed });
    await press(`[...document.querySelectorAll('[role=option]')].find(o => o.textContent.includes(${JSON.stringify(name)}))`, `${name} in the picker`);
    await page.key('Escape');
  }
  await says('Outside working hours');
  await says('07:00 – 07:30 in New York');
  await page.click('#find-time');
  const standing = words => page.wait(`(document.querySelector('#find-standing')?.innerText || '').includes(${JSON.stringify(words)})`, `the standing says ${words}`);
  await standing('Maya Okafor: Outside working hours');
  await page.click('#find-need-room');
  const pick = `document.querySelector('[id^="find-pick-"]')`;
  await page.wait(`(${pick}?.innerText || '').includes('seats') || (${pick}?.closest('li')?.innerText || '').includes('seats')`, 'a suggestion with a room');
  const chosen = Number((await page.evaluate(`${pick}.id`)).replace('find-pick-', ''));
  await page.click(`#find-pick-${chosen}`);
  for (const name of ['Cleo Berg', 'Frida', 'Maya Okafor']) await page.wait(`(document.querySelector('#find-standing')?.innerText || '').split('\\n').some(l => l.includes(${JSON.stringify(name)}) && l.includes(': Free'))`, `${name} is free`);
  await page.click('#find-done');
  await page.wait('!!document.querySelector("#event-form")', 'the editor again');
  await noToasts(); // one lies on the Save button
  await page.click('#event-form button[type=submit]');
  await page.wait('/#\\/event\\/[^/]+\\/[^/]+$/.test(location.hash) && !location.hash.includes("/edit")', 'saved');
  const saved = await get(`api/events/bob@example.com/${review.eventId || review.id}`);
  assert.equal(saved.occurrence.startMs, chosen, 'stored at the suggested time');
  const room = saved.rooms[0].name;
  const day = new Date(chosen).toLocaleDateString('sv-SE', { timeZone: 'Europe/Oslo' });

  // 5. A booked slot does not take the meeting.
  await hash(`rooms/board/oslo/${day}`);
  const mine = `[...document.querySelectorAll('#rooms-grid .klar-time-grid__event')].find(e => (e.getAttribute('aria-label') || '').startsWith('Supplier review,'))`;
  await page.wait(`!!(${mine})`, 'the meeting on the board');
  const board = await get(`api/rooms/board?site=oslo&date=${day}&zone=Europe/Oslo`);
  assert.equal(board.rooms.length, 12, 'twelve rooms of Oslo as columns');
  const taken = board.items.find(o => o.title !== 'Supplier review' && !o.allDay && board.rooms.some(r => r.id === o.roomId && r.policy === 'open')
    && Math.abs(o.startMs - chosen) < 7 * 3600000 && !board.items.some(x => x !== o && x.roomId === o.roomId && x.startMs < o.endMs && o.startMs < x.endMs));
  assert.ok(taken, 'another booking that day');
  const target = board.rooms.findIndex(r => r.id === taken.roomId);
  await page.evaluate(`(${mine}).scrollIntoView({ block: 'center' })`);
  const from = await still(mine, 'the meeting on the board');
  const column = await boxOf(`document.querySelectorAll('#rooms-grid .klar-time-grid__column')[${target}]`);
  await drag(page, { x: from.x + from.width / 2, y: from.y + 6 }, { x: column.x + column.width / 2, y: from.y + 6 + column.height * (taken.startMs - chosen) / 86400000 }, 14);
  await says(`${board.rooms[target].name} is already booked`);
  assert.deepEqual((await get(`api/rooms/board?site=oslo&date=${day}&zone=Europe/Oslo`)).items.filter(o => o.title === 'Supplier review').map(o => [o.startMs, o.roomId]), [[chosen, board.rooms.find(r => r.name === room).id]], 'it stands where it stood');
  problems(); // the refused move itself

  // 6. Cleo answers with a note; Bob reads the tally.
  await switchTo('Cleo Berg');
  await hash('invitations');
  await press(`[...document.querySelectorAll('[id^="invitation-queue-item-"]')].find(e => e.innerText.split('\\n')[0].trim() === 'Supplier review')`, 'the invitation');
  await page.wait(`[...document.querySelectorAll('h2,h3')].some(h => h.textContent.trim() === 'Supplier review') && !!document.querySelector('#invitation-day')`, 'the invitation with her day');
  await page.text('#invitation-note', 'I may be ten minutes late');
  await press(`[...document.querySelectorAll('[id^="invitation-queue-item-"]')].find(e => e.innerText.split('\\n')[0].trim() === 'Supplier review')`, 'the invitation again');
  await page.key('m');
  await says('You answered maybe to Supplier review.');
  await switchTo('Bob Hansen');
  await hash(`event/${encodeURIComponent('bob@example.com')}/${review.eventId || review.id}`);
  await says('I may be ten minutes late');
  const tally = (await get(`api/events/bob@example.com/${review.eventId || review.id}`)).tally;
  assert.equal(tally.tentative, 1, JSON.stringify(tally));

  // 7. Gro approves; what overlaps is declined.
  assert.deepEqual(problems(), []);
  await switchTo('Gro Aasen');
  // The page of Bob's meeting is still open, and it is not hers to read.
  assert.ok(problems().every(e => /\/api\/events\/bob@example\.com\//.test(e.url || '')), 'only the meeting is refused');
  await hash('room-requests');
  const waiting = (await get('api/room-requests')).items;
  assert.ok(waiting.length >= 12, `${waiting.length} requests wait`);
  const span = r => ({ room: r.roomId || r.room?.id, from: r.startMs, to: r.endMs });
  const board7 = waiting.find(r => waiting.some(x => x !== r && span(x).room === span(r).room && span(x).from < span(r).to && span(r).from < span(x).to));
  assert.ok(board7, `two requests overlap: ${JSON.stringify(waiting[0])}`);
  const row = [board7.title, board7.room, new Date(board7.startMs).toLocaleTimeString('en-GB', { timeZone: 'Europe/Oslo', hour: '2-digit', minute: '2-digit' })];
  await press(`[...document.querySelectorAll('[id^="room-queue-item-"]')].find(e => ${JSON.stringify(row)}.every(w => e.innerText.includes(w)))`, 'the board-room request');
  await page.wait(`[...document.querySelectorAll('h2,h3')].some(h => h.textContent.trim() === ${JSON.stringify(board7.title)})`, 'the request open');
  await page.key('a');
  await says('1 overlapping request was declined.');
  assert.equal((await get('api/room-requests')).items.length, waiting.length - 2, 'both have left the queue');

  // 8. The report, the language and the dark page from the keyboard. Bob is a manager.
  await switchTo('Bob Hansen');
  await palette('room utilisation', 'Room utilisation');
  await page.wait(`document.querySelector('main h1')?.textContent === 'Room utilisation' && !!document.querySelector('#rooms-report-heat')`, 'the report');
  await palette('norsk', 'Norsk bokmål');
  await page.wait(`document.querySelector('main h1')?.textContent === 'Rombruk'`, 'the report in Norwegian');
  await palette('mørk', 'Mørkt');
  await page.wait(`fetch('api/session').then(r => r.json()).then(s => s.preferences.locale === 'nb' && s.preferences.mode === 'dark')`, 'both are kept');
  await checkPage(page, 'the report in Norwegian, dark');
  assert.deepEqual(problems(), []);
});
