// Northstar browser case X4 (E3): the display at the door of a room. Free until the next booking, the check-in
// of a meeting that begins soon, half an hour taken at the door, who sees no buttons, a private title, and
// the display in Norwegian on a small screen. The clock is a Saturday, when rooms are free.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { startApp, zone } from './server.mjs';

let app;
let page;
let room;
let clock;

before(async () => {
  app = await startApp({ prefix: '/calendar-app', clockValue: '2026-12-12T09:00:00+01:00' });
  page = await browser({ waitMs: 20000 });
  await page.send('Emulation.setTimezoneOverride', { timezoneId: 'Europe/Oslo' });
  await page.setViewport(1280, 1000);
  await page.send('Page.navigate', { url: `${app.url}/` });
  await page.wait('!!document.querySelector("#auth-email")', 'the sign-in form');
  await as('ada@example.com');
  const { offsetAt } = await zone(app.url, 'Europe/Oslo');
  clock = ms => new Date(ms + offsetAt(ms) * 60000).toISOString().slice(0, 16);
  // A room in Oslo with nothing left today.
  for (const one of (await get('api/rooms?site=oslo&policy=open')).items) {
    const display = await get(`api/rooms/${encodeURIComponent(one.id)}/display`);
    if (display.zone === 'Europe/Oslo' && display.bookings.length === 0) { room = one; break; }
  }
  assert.ok(room, 'a room that is free today');
});

after(async () => {
  await page?.close();
  await app?.close();
});

let writes = 0;
const problems = () => page.errors.filter(e => !/\/auth\/me|book-now/.test(e.url || ''));
const send = async (method, path, body, status) => {
  const got = await page.evaluate(`fetch(${JSON.stringify(path)}, { method: ${JSON.stringify(method)}, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'door-test-${++writes}' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: r.status === 204 ? null : await r.json() }))`);
  assert.equal(got.status, status, JSON.stringify(got.body));
  return got.body;
};
const get = path => page.evaluate(`fetch(${JSON.stringify(path)}).then(r => r.json())`);
const as = email => send('POST', 'auth/demo', { email }, 200);
async function open(hash, ready) {
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/${hash}` });
  await page.wait(ready, `the page ${hash}`);
}
const there = selector => `!!document.querySelector(${JSON.stringify(selector)})`;
const says = text => page.wait(`document.querySelector('#door-state')?.innerText.includes(${JSON.stringify(text)})`, `the door says ${text}`);
const shows = text => page.wait(`document.body.innerText.includes(${JSON.stringify(text)})`, `the page says ${text}`);
const disabled = id => page.evaluate(`(b => b.disabled || b.getAttribute('aria-disabled') === 'true')(document.querySelector('#${id}'))`);
const display = () => get(`api/rooms/${encodeURIComponent(room.id)}/display`);
const address = () => `display/${encodeURIComponent(room.id)}`;
const minute = 60000;

test('X4: a meeting that begins soon is checked in to at the door', { timeout: 180000 }, async () => {
  await open(`rooms/${encodeURIComponent(room.id)}`, there('#room-display'));
  assert.match(await page.evaluate(`document.querySelector('#room-display').href`), /#\/display\//);
  await open(address(), there('#door-book'));
  await says('Free for the rest of the day');
  await shows('No more bookings today');
  assert.equal(await page.evaluate(there('nav')), false, 'no shell');
  assert.equal(await disabled('door-check-in'), true, 'nobody to check in');
  assert.equal(await disabled('door-book'), false);
  await checkPage(page, 'the display at 1280');

  const now = (await display()).nowMs;
  const start = Math.ceil(now / minute) * minute + 3 * minute;
  await send('POST', 'api/events', { title: 'Stand-up at the door', start: clock(start), end: clock(start + 30 * minute), zone: 'Europe/Oslo', rooms: [room.id] }, 201);
  await send('POST', 'api/events', { title: 'Salary talk', visibility: 'private', start: clock(start + 60 * minute), end: clock(start + 90 * minute), zone: 'Europe/Oslo', rooms: [room.id] }, 201);
  // The display hears of it by itself.
  await says(`Free until ${clock(start).slice(11)}`);
  await shows('Stand-up at the door');
  assert.equal(await page.evaluate(`document.body.innerText.includes('Salary talk')`), false, 'a private title is not on a door');
  assert.equal(await disabled('door-book'), true, 'less than half an hour is left');
  await shows('or the room is given back');
  await page.click('#door-check-in');
  await shows('You are checked in.');
  await page.wait(`(b => b.disabled || b.getAttribute('aria-disabled') === 'true')(document.querySelector('#door-check-in'))`, 'once is enough');
  assert.equal((await display()).bookings[0].checkedIn, true);
  assert.deepEqual(problems(), []);
});

test('X4: a free room is taken for half an hour at the door', { timeout: 180000 }, async () => {
  for (const one of (await get('api/rooms?site=oslo&policy=open')).items) {
    const seen = await get(`api/rooms/${encodeURIComponent(one.id)}/display`);
    if (one.id !== room.id && seen.bookings.every(b => b.startMs > seen.nowMs + 45 * minute)) { room = one; break; }
  }
  await open(address(), there('#door-book'));
  await page.click('#door-book');
  await shows('The room is yours for 30 minutes.');
  await says('Busy until');
  await shows('Checked in');
  const [taken] = (await display()).bookings;
  assert.equal(taken.endMs - taken.startMs, 30 * minute);
  assert.equal(await disabled('door-book'), true);
  await checkPage(page, 'the busy display');
});

test('without the right to decide there are no buttons, and a room nobody has is said', { timeout: 120000 }, async () => {
  await as('cleo@example.com');
  await open(address(), there('#door-state'));
  await says('Busy until');
  assert.equal(await page.evaluate(`${there('#door-book')} || ${there('#door-check-in')}`), false);
  await send('POST', `api/rooms/${encodeURIComponent(room.id)}/book-now`, {}, 403);
  await open('display/nowhere', `document.body.innerText.includes('Unknown room')`);
  await as('ada@example.com');
});

test('the display in Norwegian on a small screen', { timeout: 120000 }, async () => {
  const before = (await get('api/session')).preferences;
  await send('PUT', 'api/preferences', { ...before, locale: 'nb' }, 200);
  await page.setViewport(390, 844);
  try {
    await open(address(), there('#door-book'));
    await says('Opptatt til');
    await shows('Sjekk inn');
    await shows('Neste');
    await checkPage(page, 'the display at 390');
  } finally {
    await send('PUT', 'api/preferences', before, 200);
    await page.setViewport(1280, 1000);
  }
});
