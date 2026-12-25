// Northstar browser cases of N21: every page fits a phone, 200 % zoom and a dark, compact page
// (C3, C10, C14), the calendar shows as many days as there is room for, and three journeys are made
// in Norwegian on a dark page (K2). Own file, own server.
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
});

after(async () => {
  await page?.close();
  await app?.close();
});

const problems = () => page.errors.splice(0).filter(e => !/\/auth\/me/.test(e.url || ''));
const text = 'document.body.innerText';
const heading = 'document.querySelector("main h1")?.textContent';
let writes = 0;
const send = (method, path, body) => page.evaluate(`fetch(${JSON.stringify(path)}, { method: '${method}', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'fit-test-${++writes}' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
const get = path => page.evaluate(`fetch(${JSON.stringify(path)}).then(r => r.json())`);
async function load(hash) {
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/${hash}` });
  await page.wait('!!document.querySelector(\'a[href="#/workplace"]\')', `${hash} loaded`);
}
async function open(email, hash, preferences) {
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/` });
  await page.wait('document.readyState === "complete" && location.pathname === "/calendar-app/"', 'the app');
  assert.equal((await send('POST', 'auth/demo', { email })).status, 200);
  if (preferences) assert.equal((await send('PUT', 'api/preferences', preferences)).status, 200);
  await load(hash);
}
const drawn = '!!document.querySelector("main h1")?.textContent && !document.querySelector("main [aria-busy=true]")';

// Texts of the page whose contrast with what is behind them is under WCAG AA. Where the background
// is a picture or partly transparent the pixels decide, so those are left out.
const paleTexts = () => page.evaluate(`(() => {
  const parse = c => { const m = c.match(/[\\d.]+/g); return m ? m.map(Number) : [0, 0, 0, 0]; };
  const lum = ([r, g, b]) => { const f = v => { v /= 255; return v <= 0.03928 ? v / 12.92 : ((v + 0.055) / 1.055) ** 2.4; }; return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b); };
  const found = new Set();
  const walk = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
  while (walk.nextNode()) {
    const e = walk.currentNode.parentElement;
    if (!walk.currentNode.textContent.trim() || !e.getClientRects().length || e.closest('[disabled],[aria-disabled=true],svg,script,style,noscript,[inert]')) continue;
    const box = e.getBoundingClientRect();
    if (box.width < 2 || box.height < 2) continue;
    let back = null, sure = true;
    for (let p = e; p; p = p.parentElement) {
      const s = getComputedStyle(p);
      if (s.backgroundImage !== 'none' || Number(s.opacity) < 1) { sure = false; break; }
      const c = parse(s.backgroundColor);
      if (c.length < 4 || c[3] === 1) { back = c; break; }
      if (c[3] > 0) { sure = false; break; }
    }
    if (!sure || !back) continue;
    const style = getComputedStyle(e), front = parse(style.color);
    if (front.length > 3 && front[3] < 1) continue;
    const [a, b] = [lum(front), lum(back)].sort((x, y) => y - x);
    const ratio = (a + 0.05) / (b + 0.05), size = parseFloat(style.fontSize), large = size >= 24 || (size >= 18.6 && Number(style.fontWeight) >= 700);
    if (ratio < (large ? 3 : 4.5)) found.add(ratio.toFixed(2) + ' ' + walk.currentNode.textContent.trim().slice(0, 40));
  }
  return [...found].slice(0, 8);
})()`);

test('C3, C10 and C14 every page: dark and compact, at 200 % zoom and on a phone', { timeout: 400000 }, async () => {
  await open('ada@example.com', 'rooms/list', { mode: 'dark', density: 'compact' });
  const room = (await get('api/rooms?pageSize=1')).items[0].id;
  const meeting = (await get('api/events?period=upcoming&pageSize=1')).items[0];
  const at = `${encodeURIComponent(meeting.calendarId)}/${encodeURIComponent(meeting.id ?? meeting.eventId)}`;
  const routes = ['day/2026-12-14', 'workweek/2026-12-14', 'week/2026-12-14', 'month/2026-12-14', 'agenda/2026-12-14', 'dashboard', 'events', `event/${at}`, `event/${at}/edit`, 'event/new', 'event/new/find',
    'search?q=oslo', 'people', 'people/bob%40example.com', 'rooms', 'rooms/list', 'rooms/new', `rooms/${encodeURIComponent(room)}`, `rooms/${encodeURIComponent(room)}/edit`, 'team', 'room-requests', 'invitations', 'calendars', 'calendars/ada%40example.com',
    'settings', 'admin/organization', 'admin/users', 'audit', 'reports/meetings', 'reports/rooms', 'workplace', 'import', 'no-such-page'];
  const wrong = [];
  for (const route of routes) {
    await page.setViewport(1280, 900);
    await load(route);
    await page.wait(drawn, `${route} is drawn`);
    if (await page.evaluate('getComputedStyle(document.querySelector("main h1")).color.match(/\\d+/g).slice(0, 3).some(v => v < 150)')) wrong.push(`${route}: not dark`);
    const pale = await paleTexts();
    if (pale.length) wrong.push(`${route} dark: ${pale.join(' | ')}`);
    for (const [width, height] of [[1280, 900], [640, 450], [390, 844]]) {
      await page.setViewport(width, height);
      await page.wait(drawn, `${route} at ${width}`);
      await checkPage(page, `${route} at ${width}`).catch(e => wrong.push(e.message));
    }
  }
  assert.deepEqual(wrong, []);
  assert.deepEqual(problems().filter(e => !/404/.test(e.text || '')), []);
});

test('C14 the calendar on a phone: one day, three days on a small tablet, the lists in a drawer, and the navigation behind its button', { timeout: 180000 }, async () => {
  await page.setViewport(390, 844);
  await open('bob@example.com', 'week/2026-12-14', { mode: 'light', density: 'normal' });
  await page.wait(`${heading} === '14 December 2026 · Week 51'`, 'one day in the heading');
  const choices = `[...document.querySelectorAll('main [role=radiogroup] label, main [role=radio]')].map(e => e.innerText.trim()).filter(Boolean)`;
  assert.deepEqual([...new Set(await page.evaluate(choices))], ['Day', 'Month', 'Agenda'], 'no choice that this window has no room for');
  await page.click('button[aria-label="Next day"]');
  await page.wait(`${heading}?.startsWith('15 December')`, 'one day on');

  await page.click('#open-calendars');
  await page.wait('!!document.querySelector("[role=dialog]") && document.querySelector("[role=dialog]").textContent.includes("My calendars")', 'the drawer');
  await checkPage(page, 'the drawer');
  await page.click('[role=dialog] input[type=checkbox]');
  await page.wait(`fetch('calendar/v3/users/me/calendarList').then(r => r.json()).then(l => l.items.some(c => c.selected === false))`, 'a calendar switched off');
  await page.click('[role=dialog] input[type=checkbox]');
  await page.wait(`fetch('calendar/v3/users/me/calendarList').then(r => r.json()).then(l => l.items.every(c => c.selected !== false))`, 'and on');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]") && document.activeElement.id === "open-calendars"', 'closed, the focus on its button');
  await page.click('#open-calendars');
  await page.wait('!!document.querySelector("[role=dialog] #mini-calendar, [role=dialog] [id^=mini-calendar]")', 'the mini month');
  await page.click('[role=dialog] button', '17');
  await page.wait(`!document.querySelector("[role=dialog]") && ${heading}?.startsWith('17 December')`, 'the day chosen, the drawer gone');

  await page.click('#create-event');
  await page.wait('document.activeElement.id === "event-title"', 'the editor');
  await page.text('#event-title', 'C14 on the phone');
  await page.click('[role=dialog] button', 'Save');
  await page.wait('!document.querySelector("#event-title")', 'saved');
  assert.equal((await get('api/events?q=C14%20on%20the%20phone&period=upcoming')).items.length, 1);

  await page.click('#app-shell-menu');
  await page.wait('[...document.querySelectorAll(\'a[href="#/events"]\')].some(a => a.getClientRects().length && a.getBoundingClientRect().left >= 0)', 'the navigation');
  await page.click('a[href="#/events"]');
  await page.wait(`${heading} === 'Events'`, 'another page');

  await load('week/2026-12-14');
  await page.setViewport(600, 844);
  await page.wait(`${heading} === '14 – 16 December 2026 · Week 51'`, 'three days');
  await page.click('button[aria-label="Next 3 days"]');
  await page.wait(`${heading} === '17 – 19 December 2026 · Week 51'`, 'three days on');
  await page.click('#open-calendars');
  await page.wait('!!document.querySelector("[role=dialog]")', 'the drawer again');
  await page.setViewport(1280, 900);
  await page.wait(`${heading} === '14 – 20 December 2026 · Week 51' && !document.querySelector('[role=dialog]') && !document.querySelector('#open-calendars')`, 'the whole week, the lists beside it');
  assert.equal(await page.evaluate('document.querySelectorAll("#new-calendar").length'), 1);
  assert.deepEqual(problems(), []);
});

const wall = ms => new Date(ms).toLocaleString('sv-SE', { timeZone: 'Europe/Oslo' }).slice(0, 16).replace(' ', 'T');
const press = async (expression, what) => {
  await page.wait(`!!(${expression})`, what);
  await page.evaluate(`document.querySelectorAll('[data-press]').forEach(e => e.removeAttribute('data-press')), (${expression}).setAttribute('data-press', '')`);
  await page.click('[data-press]');
};
const dark = { locale: 'nb', mode: 'dark', density: 'normal' };
const sound = async label => {
  await checkPage(page, label);
  assert.deepEqual(await paleTexts(), [], `${label}: contrast`);
};

test('the new event dialog on a phone shows its dates, and what is typed is not lost with Escape', { timeout: 180000 }, async () => {
  await page.setViewport(390, 844, { mobile: true });
  await open('ada@example.com', '', { locale: 'en', mode: 'light', density: 'normal' });
  await page.wait('!!document.querySelector("#create-event")', 'the calendar');
  await page.click('#create-event');
  await page.wait('!!document.querySelector("#event-start-date")', 'the dialog');
  for (const id of ['event-start-date', 'event-end-date']) {
    const width = await page.evaluate(`document.querySelector('#${id}').clientWidth`);
    assert.ok(width >= 90, `${id} is ${width} px wide`);
  }
  await page.setViewport(1280, 900);
  await page.text('#event-title', 'Half written');
  await page.key('Escape');
  await page.wait('/Discard what you have written/.test(document.querySelector("[role=alertdialog]")?.innerText || "")', 'the question');
  await page.click('[role=alertdialog] button', 'Keep editing');
  await page.wait('!document.querySelector("[role=alertdialog]") && document.querySelector("#event-title")?.value === "Half written"', 'the text is there');
  // The focus comes back a moment after the question is gone; a key in between goes to the page.
  await page.wait('!!document.activeElement.closest("[role=dialog]")', 'the dialog has the focus again');
  await page.key('Escape');
  await page.click('[role=alertdialog] button', 'Discard');
  await page.wait('!document.querySelector("#event-title")', 'closed');
  await page.click('#create-event');
  await page.wait('document.querySelector("#event-title")?.value === ""', 'an empty one');
  await page.key('Escape');
  await page.wait('!document.querySelector("#event-title")', 'which closes at once');

  await load('admin/users');
  await page.wait('!!document.querySelector("#person-new, #users-new, #new-person")', 'users and roles');
  await page.click('#person-new, #users-new, #new-person');
  await page.wait('!!document.querySelector("[role=dialog] input")', 'the new person');
  await page.click('[role=dialog] input');
  await page.send('Input.insertText', { text: 'Nina Berg' });
  await page.key('Escape');
  await page.wait('/Discard what you have written/.test(document.querySelector("[role=alertdialog]")?.innerText || "")', 'the question again');
  await page.click('[role=alertdialog] button', 'Discard');
  await page.wait('!document.querySelector("[role=dialog]")', 'closed');
  assert.deepEqual(problems(), []);
});

test('K2 Norwegian on a dark page: an event with keys (J1), an invitation answered with a note (J9)', { timeout: 180000 }, async () => {
  await page.setViewport(1280, 900);
  await open('cleo@example.com', 'week/2026-12-14', dark);
  const mine = (await get('api/occurrences?from=2026-12-14&to=2026-12-19&zone=Europe/Oslo&calendars=primary')).items
    .find(o => !o.allDay && !o.invited && o.startMs > Date.parse('2026-12-14T12:00Z'));
  await open('bob@example.com', 'week/2026-12-14', dark);
  await page.wait(`${heading} === '14. – 20. desember 2026 · Uke 51'`, 'the Norwegian week');
  await page.wait('!!document.querySelector("#create-event")', 'what Bob may do is known');
  await page.key('c');
  await page.wait('document.activeElement.id === "event-title"', 'the editor');
  await page.text('#event-title', 'K2 leverandørmøte');
  await sound('the editor');
  await page.click('[role=dialog] button', 'Lagre');
  await page.wait(`!document.querySelector('#event-title') && ${text}.includes('“K2 leverandørmøte” ble lagret.')`, 'saved');
  assert.equal((await get('api/events?q=K2%20leverand%C3%B8r&period=upcoming')).items.length, 1);

  const made = await send('POST', 'api/events', { title: 'K2 budsjett', start: wall(mine.startMs), end: wall(mine.endMs), zone: 'Europe/Oslo', guests: [{ email: 'cleo@example.com' }] });
  assert.equal(made.status, 201);
  await open('cleo@example.com', 'invitations', dark);
  const row = `[...document.querySelectorAll('[id^="invitation-queue-item-"]')].find(e => e.innerText.split('\\n')[0].trim() === 'K2 budsjett')`;
  await press(row, 'the invitation');
  await page.wait('!!document.querySelector("#invitation-note")', 'it is open');
  await page.wait(`/samtidig\\./.test(${text})`, 'the clash in words');
  await sound('the invitation');
  await page.text('#invitation-note', 'Jeg er i et annet møte til tolv');
  await press(row, 'out of the field');
  await page.key('m');
  await page.wait(`${text}.includes('på K2 budsjett.')`, 'the answer is confirmed');
  await open('bob@example.com', `event/${encodeURIComponent('bob@example.com')}/${made.body.event.id}`, dark);
  await page.wait(`${text}.includes('Jeg er i et annet møte til tolv') && ${text}.includes('Kanskje')`, 'Bob reads the answer');
  await sound('the page of the event');
  assert.deepEqual(problems(), []);
});

test('K2 Norwegian on a dark page: a room that is taken (J13)', { timeout: 180000 }, async () => {
  await open('ada@example.com', 'week/2026-12-14', dark);
  const tree = await get('api/rooms/tree?from=2026-12-21T21:00&to=2026-12-21T22:00&zone=Europe/Oslo');
  const room = tree.sites.flatMap(s => s.floors.flatMap(f => f.rooms)).find(r => r.policy === 'open' && r.busyUntilMs === null);
  const taken = await send('POST', 'api/events', { title: 'K2 opptatt', start: '2026-12-21T21:00', end: '2026-12-21T22:00', zone: 'Europe/Oslo', rooms: [room.id] });
  assert.equal(taken.status, 201);
  await load('event/new?title=K2%20krasj&start=2026-12-21T20:00&end=2026-12-21T21:00');
  const field = async (label, value) => {
    const id = await page.evaluate(`[...document.querySelectorAll('#event-form label')].find(l => l.textContent.trim().replace(/\\s*\\*$/, '') === ${JSON.stringify(label)})?.htmlFor`);
    assert.ok(id, `the field ${label}`);
    await page.text(`[id="${id}"]`, value);
    await page.key('Tab');
  };
  await page.click('#event-room');
  await page.wait('!!document.querySelector("[role=tree]")', 'the rooms');
  await page.send('Input.insertText', { text: room.name });
  await press(`[...document.querySelectorAll('[role=treeitem]')].find(e => e.getAttribute('aria-expanded') === null && e.textContent.includes(${JSON.stringify(room.name)}))`, room.name);
  await page.wait(`document.getElementById('event-room')?.textContent.includes(${JSON.stringify(room.name)})`, 'the room is chosen');
  await field('Starttid', '21:00');
  await field('Sluttid', '22:00');
  await page.click('#event-form button[type=submit]');
  await page.wait(`${text}.includes('Rommet er opptatt 1 dag: 21.12.2026.')`, 'the clash with its date');
  await sound('the clash');
  await page.click('#room-clash-cancel');
  await page.wait('!document.querySelector("#room-clash-cancel")', 'the panel closes');
  assert.equal((await get('api/events?q=K2%20krasj&period=upcoming')).items.length, 0, 'nothing is stored');
  assert.deepEqual(problems().filter(e => !/409/.test(e.text || '')), []);
});
