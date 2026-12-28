// Northstar browser cases. N0 holds C1 (sign in), the sweep of the four existing pages
// (the shape of C3) and J1 in its current form (create an event). The server is built once,
// started on a free port with a temporary database and a fixed clock, and mounted under
// /calendar-app so that a request URL with a leading slash would fail here.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { clock, drag, startApp } from './server.mjs';

let app;
let page;

before(async () => {
  app = await startApp({ prefix: '/calendar-app' });
  page = await browser({ waitMs: 20000 });
  // The seed and the cases read times in Oslo; the page takes its zone from the browser.
  await page.send('Emulation.setTimezoneOverride', { timezoneId: 'Europe/Oslo' });
  // A DevTools command sent while the page is being replaced (a reload, a sign-out that
  // navigates) can go unanswered until the command timeout: the case then failed on a race
  // between the poll and the navigation, not on the app. A poll that lost its answer is
  // asked again; only a condition that stays false for the whole wait fails.
  const pollOnce = page.wait;
  page.wait = async (expression, description = expression) => {
    for (let attempt = 0; ; attempt++) {
      try { return await pollOnce(expression, description); } catch (error) {
        if (attempt >= 3 || !/^Timed out: |Execution context|Cannot find context|navigated|Target closed/.test(error.message || '')) throw error;
      }
    }
  };
});

after(async () => {
  await page?.close();
  await app?.close();
});

// The failed requests a case caused on purpose (a 401 from the session check or a wrong
// password), then everything else that reached the console.
const problems = (allow = /\/auth\/(me|login)\b/) => page.errors.filter(error => !(allow.test(error.url || '') && /401/.test(error.text || '')));

// The checks of COMMON 2.8 that the existing pages can pass: ARIA references resolve, ids are
// unique, every button, link and field has an accessible name.
async function checkPage() {
  return page.evaluate(`(() => {
    const found = [];
    // An element that had an id on the page before and is used again keeps id="": Elm empties a property, it does not remove it.
    const ids = [...document.querySelectorAll('[id]')].map(e => e.id).filter(id => id !== '');
    for (const id of new Set(ids.filter((id, i) => ids.indexOf(id) !== i))) found.push('duplicate id ' + id);
    for (const e of document.querySelectorAll('[aria-labelledby],[aria-describedby],[aria-controls]')) {
      for (const attribute of ['aria-labelledby', 'aria-describedby', 'aria-controls']) {
        for (const id of (e.getAttribute(attribute) || '').split(/\\s+/).filter(Boolean)) {
          if (!document.getElementById(id)) found.push(attribute + ' points at missing id ' + id);
        }
      }
    }
    for (const e of document.querySelectorAll('button,a[href],input,select,textarea')) {
      if (e.type === 'hidden' || e.closest('[hidden],[aria-hidden="true"]') || e.getClientRects().length === 0) continue;
      const name = e.getAttribute('aria-label') || e.labels?.[0]?.textContent || e.textContent || e.getAttribute('title') ||
        (e.getAttribute('aria-labelledby') || '').split(/\\s+/).map(id => document.getElementById(id)?.textContent || '').join('') || e.getAttribute('placeholder');
      if (!(name || '').trim()) found.push('no accessible name: ' + e.outerHTML.slice(0, 120));
    }
    return found;
  })()`);
}

const signedInSelector = '!!document.querySelector("#create-event")';

// page.navigate waits for an exact address, which the app may rewrite (a fragment added on
// start): load the page and wait for the new document instead.
async function open(url) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url });
  await page.wait('!window.__old && document.readyState === "complete"', `the page at ${url} to load`);
}

test('C1 sign in: a wrong password keeps the email and shows a message; a demo button signs in', { timeout: 300000 }, async () => {
  await open(`${app.url}/`);
  await page.wait('!!document.querySelector("#auth-email")', 'the sign-in form');
  await page.text('#auth-email', 'ada@example.com');
  await page.click('input[type="password"]');
  await page.send('Input.insertText', { text: 'not the password' });
  await page.click('button[type="submit"]');
  await page.wait('document.body.innerText.includes("The email address or the password is wrong.")', 'the wrong-password message');
  assert.equal(await page.evaluate('document.querySelector("#auth-email").value'), 'ada@example.com', 'the email stays');
  assert.equal(await page.evaluate('!!document.querySelector("#create-event")'), false, 'still signed out');
  assert.deepEqual(await checkPage(), []);

  await page.click('button', 'Ada Lovelace (ada@example.com)');
  await page.wait(signedInSelector, 'the calendar after demo sign-in');
  const me = await page.evaluate(`fetch('auth/me').then(r => r.json())`);
  assert.equal(me.email, 'ada@example.com');
  assert.deepEqual(problems(), []);
});

test('C3 sweep of the four existing pages and the dated calendar routes: each draws its content and passes the checks', { timeout: 180000 }, async () => {
  const pages = [
    ['#/', signedInSelector],
    // N8a: the dated routes of the calendar.
    ['#/day/2026-12-14', signedInSelector + ' && document.querySelector("h1")?.textContent.includes("14 December 2026")'],
    ['#/workweek/2026-12-14', signedInSelector + ' && document.querySelector("h1")?.textContent.startsWith("14 – 18 December 2026")'],
    ['#/week/2026-12-14', signedInSelector + ' && document.querySelector("h1")?.textContent.startsWith("14 – 20 December 2026")'],
    ['#/month/2026-12-14', signedInSelector + ' && document.querySelector("h1")?.textContent.startsWith("December 2026")'],
    ['#/agenda/2026-12-14', signedInSelector + ' && document.querySelector("h1")?.textContent.startsWith("14 December")'],
    // The workplace opens on its Overview tab; the task table is drawn on the Tasks tab.
    ['#/workplace', 'document.querySelectorAll("#work-data [role=tab]").length > 0 && document.body.innerText.includes("Work items")'],
    ['#/invitations', 'document.body.innerText.includes("Invitations")'],
    ['#/import', 'document.body.innerText.includes("Connections and import")'],
  ];
  for (const [hash, ready] of pages) {
    await page.evaluate(`location.hash = ${JSON.stringify(hash)}`);
    await page.wait(`location.hash === ${JSON.stringify(hash)} && (${ready})`, `the page ${hash}`);
    assert.equal(await page.evaluate('!!document.querySelector(\'a[href="#/workplace"]\')'), true, `${hash}: the link to the workplace`);
    assert.deepEqual(await checkPage(), [], `${hash}: page checks`);
    assert.equal(await page.evaluate('/could not be loaded|Something went wrong/i.test(document.body.innerText)'), false, `${hash}: no error state`);
  }
  assert.deepEqual(problems(), []);
});

test('J1 create an event: the editor opens with focus in the title and Save stores it', { timeout: 120000 }, async () => {
  await page.evaluate('location.hash = "#/"');
  await page.wait(signedInSelector, 'the calendar');
  // N8a: the key `c` creates (the calendar-route shortcuts of plan section 7).
  await page.key('c');
  await page.wait('document.activeElement.id === "event-title"', 'focus in the title');
  await page.text('#event-title', 'J1 Supplier review');
  await page.click('[role="dialog"] button', 'Save');
  await page.wait('!document.querySelector("#event-title")', 'the editor closes');
  const found = await page.evaluate(`fetch('calendar/v3/calendars/primary/events?q=J1%20Supplier').then(r => r.json())`);
  assert.equal(found.items.length, 1, 'the server holds the event');
  assert.equal(found.items[0].summary, 'J1 Supplier review');
  await page.click('#create-event');
  await page.wait('document.activeElement.id === "event-title"');
  await page.key('Escape');
  await page.wait('!document.querySelector("#event-title")');
  // The dialog looks where the focus is before it gives it back: that is two frames after it closed.
  await page.wait('document.activeElement.id === "create-event"', 'focus returns to the opener');
  assert.deepEqual(problems(), []);
});

// The grid (N1): Klar.TimeGrid draws the week. Its events are buttons whose label starts with
// the title and says the day and the times ("J2 Move me, Friday 18 December, 13:00 to 14:00").
const gridEvent = title => `[...document.querySelectorAll('#calendar-grid .klar-time-grid__event')].find(e => (e.getAttribute('aria-label') || '').startsWith(${JSON.stringify(title + ',')}))`;

// A day of the week on screen (Monday + offset) as YYYY-MM-DD. The calendar opens on the
// server's fixed clock (the Monday `clock`), never on the machine's date: the browser's own
// Date is the real one, so a run in another week (or on a UTC machine near midnight) would
// put the event outside the week drawn.
const dayOfShownWeek = async offset => {
  const d = new Date(`${clock}T12:00:00Z`);
  d.setUTCDate(d.getUTCDate() - ((d.getUTCDay() + 6) % 7) + offset);
  return d.toISOString().slice(0, 10);
};

async function eventByTitle(title) {
  const found = await page.evaluate(`fetch('calendar/v3/calendars/primary/events?q=${encodeURIComponent(title)}').then(r => r.json())`);
  assert.equal(found.items.length, 1, `one event ${title}`);
  return found.items[0];
}

async function showGridWith(title) {
  await open(`${app.url}/`);
  await page.wait(signedInSelector, 'the calendar');
  await page.wait(`!!(${gridEvent(title)})`, `the event ${title} on the grid`);
  // The grid scrolls itself to the morning when the answer comes, and later answers may still move the
  // events: a drag that is measured before that starts beside the event or ends at another time.
  let last = '';
  for (let same = 0, i = 0; same < 6; i++) {
    assert.ok(i < 200, `${title} never stood still`);
    await new Promise(resolve => setTimeout(resolve, 100));
    const now = await page.evaluate(`(e => { if (!e) return ''; e.scrollIntoView({ block: 'center' }); const r = e.getBoundingClientRect(); return [r.x, r.y, r.width].join(); })(${gridEvent(title)})`);
    same = now && now === last ? same + 1 : 0;
    last = now;
  }
}

test('J2 drag an event an hour later: it is saved through PATCH and drawn there', { timeout: 180000 }, async () => {
  const day = await dayOfShownWeek(4);
  await page.evaluate(`fetch('calendar/v3/calendars/primary/events', { method: 'POST', headers: { 'Content-Type': 'application/json' },
    body: JSON.stringify({ summary: 'J2 Move me', start: { dateTime: '${day}T13:00:00', timeZone: 'Europe/Oslo' }, end: { dateTime: '${day}T14:00:00', timeZone: 'Europe/Oslo' } }) }).then(r => r.status)`);
  await showGridWith('J2 Move me');
  const { from, to } = await page.evaluate(`(() => {
    const e = ${gridEvent('J2 Move me')};
    e.scrollIntoView({ block: 'center' });
    const r = e.getBoundingClientRect();
    const column = e.closest('.klar-time-grid__column').getBoundingClientRect();
    const slot = column.height / 48;
    return { from: { x: r.x + r.width / 2, y: r.y + 6 }, to: { x: r.x + r.width / 2, y: r.y + 6 + 2 * slot } };
  })()`);
  await drag(page, from, to);
  await page.wait(`(${gridEvent('J2 Move me')})?.getAttribute('aria-label').includes('14:00 to 15:00')`, 'the event drawn an hour later');
  let saved;
  for (let attempt = 0; attempt < 20; attempt++) {
    saved = await eventByTitle('J2 Move me');
    if (saved.start.dateTime.includes('T14:00')) break;
    await new Promise(resolve => setTimeout(resolve, 250));
  }
  assert.match(saved.start.dateTime, new RegExp(`^${day}T14:00`), 'the server has the new start');
  assert.match(saved.end.dateTime, new RegExp(`^${day}T15:00`), 'and the new end');
  assert.deepEqual(problems(), []);
});

test('J3 keyboard resize: Space picks the event up, Shift+Down makes it a slot longer, Enter saves', { timeout: 120000 }, async () => {
  const day = await dayOfShownWeek(4);
  await showGridWith('J2 Move me');
  await page.evaluate(`(${gridEvent('J2 Move me')}).focus()`);
  await page.wait(`document.activeElement === (${gridEvent('J2 Move me')})`, 'the event focused');
  await page.key(' ');
  await page.key('ArrowDown', 8);
  await page.key('Enter');
  let saved;
  for (let attempt = 0; attempt < 40; attempt++) {
    saved = await eventByTitle('J2 Move me');
    if (saved.end.dateTime.includes('T15:30')) break;
    await new Promise(resolve => setTimeout(resolve, 250));
  }
  assert.match(saved.start.dateTime, new RegExp(`^${day}T14:00`), 'the start stays');
  assert.match(saved.end.dateTime, new RegExp(`^${day}T15:30`), 'the end is a slot later');
  await page.wait(`(${gridEvent('J2 Move me')})?.getAttribute('aria-label').includes('14:00 to 15:30')`, 'the grid draws the new end');
  assert.deepEqual(problems(), []);
});

test('J8 the stand-up stays at 09:00 across the spring change of the clock (week of 29 March 2027)', { timeout: 240000 }, async () => {
  // The address names the week (N2): no pressing Next eighty times. The query makes it a new document.
  await open(`${app.url}/?j8#/week/2027-03-22`);
  await page.wait(signedInSelector, 'the calendar');
  const title = () => page.evaluate('document.querySelector("h1")?.textContent || ""');
  await page.wait('/^22 – 28 March 2027/.test(document.querySelector("h1")?.textContent || "")', 'the week of 22 March 2027');
  assert.match(await title(), /^22 – 28 March 2027/);
  await page.wait(`!!(${gridEvent('Stand-up')})`, 'the stand-up in the week before the change');
  const before = await page.evaluate(`[...document.querySelectorAll('#calendar-grid .klar-time-grid__event')].map(e => e.getAttribute('aria-label')).filter(l => l.startsWith('Stand-up,'))`);
  assert.equal(before.length, 5, 'five stand-ups before the change');
  for (const label of before) assert.match(label, /09:00 to 09:15/);
  await page.click('button[aria-label="Next week"]');
  await page.wait(`document.querySelector("h1")?.textContent.startsWith("29 March")`, 'the week of 29 March');
  await page.wait(`(${gridEvent('Stand-up')})?.getAttribute('aria-label').includes('29 March')`, 'the stand-up after the change');
  const after = await page.evaluate(`[...document.querySelectorAll('#calendar-grid .klar-time-grid__event')].map(e => e.getAttribute('aria-label')).filter(l => l.startsWith('Stand-up,'))`);
  assert.equal(after.length, 5, 'five stand-ups after the change');
  for (const label of after) assert.match(label, /09:00 to 09:15/);
  assert.deepEqual(problems(), []);
});

test('the new endpoints answer under the mount prefix', { timeout: 60000 }, async () => {
  const health = await (await fetch(`${app.url}/api/health`)).json();
  assert.equal(health.status, 'ok');
  assert.equal(health.app, 'northstar');
  const oslo = await (await fetch(`${app.url}/api/zones/Europe/Oslo`)).json();
  assert.ok(oslo.eras.length > 40);
});

// N8a: the calendar reads api/occurrences.
const signInAs = async (name, email) => {
  await page.click('button', 'Sign out');
  await page.wait('!!document.querySelector("#auth-email")', 'the sign-in form');
  await page.click('button', `${name} (${email})`);
  await page.wait(signedInSelector, `the calendar of ${name}`);
};
const post = (path, body) => page.evaluate(`fetch(${JSON.stringify(path)}, { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(r => r.status)`);
const gridLabels = () => page.evaluate(`[...document.querySelectorAll('#calendar-grid .klar-time-grid__event')].map(e => e.getAttribute('aria-label') || '')`);

test('J4 month and day chooser: choosing 17 December lists its events and offers a new one on that date', { timeout: 180000 }, async () => {
  await post('calendar/v3/calendars/primary/events', { summary: 'J4 Day event', start: { dateTime: '2026-12-17T10:00:00', timeZone: 'Europe/Oslo' }, end: { dateTime: '2026-12-17T11:00:00', timeZone: 'Europe/Oslo' } });
  await open(`${app.url}/?j4#/month/2026-12-02`);
  await page.wait(signedInSelector, 'the calendar');
  await page.wait('/^December 2026/.test(document.querySelector("h1")?.textContent || "")', 'the month of December 2026');
  const day = `[...document.querySelectorAll('button')].find(b => /(^|\\D)17 December 2026/.test(b.getAttribute('aria-label') || '') && !b.closest('#calendar-grid'))`;
  await page.wait(`!!(${day})`, 'the 17th in the mini month');
  await page.evaluate(`(${day}).click()`);
  await page.wait('!!document.querySelector("#day-events") && document.querySelector("#day-events").textContent.includes("J4 Day event")', "the day's list shows its event");
  assert.deepEqual(await checkPage(), []);
  await page.click('#create-on-day');
  await page.wait('document.activeElement.id === "event-title"', 'the editor opens');
  await page.text('#event-title', 'J4 New on the 17th');
  await page.click('[role="dialog"] button', 'Save');
  await page.wait('!document.querySelector("#event-title")', 'the editor closes');
  const found = await page.evaluate(`fetch('calendar/v3/calendars/primary/events?q=J4%20New').then(r => r.json())`);
  assert.equal(found.items.length, 1);
  assert.match(found.items[0].start.dateTime || found.items[0].start.date, /^2026-12-17/, 'the new event is on the 17th');
  assert.deepEqual(problems(), []);
});

test('the holiday bar of 1 January 2027 and the text "Week 53"', { timeout: 120000 }, async () => {
  await open(`${app.url}/?h#/week/2026-12-28`);
  await page.wait(signedInSelector, 'the calendar');
  await page.wait('/Week 53/.test(document.body.innerText)', 'the text Week 53');
  await page.wait(`!!([...document.querySelectorAll('#calendar-grid .klar-time-grid__event')].find(e => /^New Year/.test(e.getAttribute('aria-label') || '')))`, 'the holiday bar');
  const label = (await gridLabels()).find(l => /^New Year/.test(l));
  assert.match(label, /1 January/, 'on 1 January');
  const api = await page.evaluate(`fetch('api/occurrences?from=2027-01-01&to=2027-01-01&zone=Europe/Oslo&holidays=1').then(r => r.json())`);
  assert.ok(api.items.some(i => i.calendarId.startsWith('holidays-')), 'the API holds the holiday');
  assert.deepEqual(problems(), []);
});

test('J16 a private event of Ada in a shared calendar reads "Private" for Cleo, in the grid and through the API', { timeout: 240000 }, async () => {
  const day = await dayOfShownWeek(1);
  const calendars = await page.evaluate(`fetch('calendar/v3/users/me/calendarList').then(r => r.json())`);
  const team = calendars.items.find(c => c.summary === 'Warehouse team');
  assert.ok(team, 'the shared calendar');
  const status = await post(`calendar/v3/calendars/${encodeURIComponent(team.id)}/events`, { summary: 'J16 Secret plan', visibility: 'private',
    start: { dateTime: `${day}T06:30:00`, timeZone: 'Europe/Oslo' }, end: { dateTime: `${day}T07:00:00`, timeZone: 'Europe/Oslo' } });
  assert.equal(status, 200);
  await open(`${app.url}/?j16#/`);
  await page.wait(signedInSelector, 'the calendar');
  await page.wait(`!!(${gridEvent('J16 Secret plan')})`, 'Ada reads the title');
  await signInAs('Cleo Berg', 'cleo@example.com');
  await page.wait("[...document.querySelectorAll('#calendar-grid .klar-time-grid__event')].some(e => (e.getAttribute('aria-label') || '').startsWith('Private,'))", 'Cleo sees a Private block');
  assert.equal((await gridLabels()).some(l => l.includes('J16 Secret')), false, 'the title is not in the grid');
  const text = await page.evaluate(`fetch('api/occurrences?from=${day}&to=${day}&zone=Europe/Oslo').then(r => r.text())`);
  assert.ok(text.includes('"Private"'), 'the API says Private');
  assert.equal(text.includes('J16 Secret'), false, 'the API does not leak the title');
  assert.deepEqual(problems(/./), []);
});

test('J17 a free/busy share: Ada sees the week of Bob as "Busy" blocks without titles', { timeout: 240000 }, async () => {
  const day = await dayOfShownWeek(2);
  await signInAs('Bob Hansen', 'bob@example.com');
  assert.equal(await post('calendar/v3/calendars/primary/events', { summary: 'J17 Bob only', start: { dateTime: `${day}T06:00:00`, timeZone: 'Europe/Oslo' }, end: { dateTime: `${day}T06:30:00`, timeZone: 'Europe/Oslo' } }), 200);
  await signInAs('Ada Lovelace', 'ada@example.com');
  await page.wait("[...document.querySelectorAll('#calendar-grid .klar-time-grid__event')].some(e => (e.getAttribute('aria-label') || '').startsWith('Busy,'))", 'Busy blocks for Bob');
  assert.equal((await gridLabels()).some(l => l.includes('J17 Bob only')), false, 'no title in the grid');
  const text = await page.evaluate(`fetch('api/occurrences?from=${day}&to=${day}&zone=Europe/Oslo').then(r => r.text())`);
  assert.ok(text.includes('"masked":"busy"'), 'the API masks it as busy');
  assert.equal(text.includes('J17 Bob only'), false, 'the API does not leak the title');
  assert.deepEqual(problems(/./), []);
});

test('J19 a failing Google mirror: the Alert names the calendar, the other events stay, Sync now clears it', { timeout: 240000 }, async () => {
  assert.equal(await post('api/connections/google/dummy', {}), 200);
  const list = await page.evaluate(`fetch('api/connections/google/calendars').then(r => r.json())`);
  assert.equal(await post('api/connections/google/select', { id: list.items[0].id }), 200);
  assert.equal(await post('api/connections/google/sync', {}), 200);
  await page.wait("fetch('api/connections/google').then(r => r.json()).then(d => d.streams[0]?.lastSync > 0)", 'the first synchronisation');
  assert.equal(await post('api/connections/google/simulate', { change: 'rate' }), 200);
  assert.equal(await post('api/connections/google/sync', {}), 200);
  await page.wait("fetch('api/connections/google').then(r => r.json()).then(d => d.streams[0]?.failures === 1)", 'the failure counted');
  await open(`${app.url}/?j19#/`);
  await page.wait(signedInSelector, 'the calendar');
  await page.wait('!!document.querySelector("[id^=sync-now-]")', 'the Alert with Sync now');
  assert.equal(await page.evaluate('document.body.innerText.includes("Demo Google calendar: last synchronised")'), true, 'the Alert names the calendar');
  assert.equal(await page.evaluate('!!document.querySelector("#calendar-grid .klar-time-grid__event")'), true, 'other events stay drawn');
  assert.equal(await post('api/connections/google/simulate', { change: '' }), 200);
  await page.click('button', 'Sync now');
  await page.wait('!document.querySelector("[id^=sync-now-]")', 'the Alert goes after Sync now');
  // The 401 of a request that was in flight when J16 and J17 signed out is not an error of this case.
  assert.deepEqual(problems(/./), []);
});

// N8a rest: a day header opens the day, the agenda has a context menu and loads 30 more days,
// and a move on the grid can be undone.
const postEvent = (summary, day, from, to, calendar = 'primary') => post(`calendar/v3/calendars/${calendar}/events`,
  { summary, start: { dateTime: `${day}T${from}:00`, timeZone: 'Europe/Oslo' }, end: { dateTime: `${day}T${to}:00`, timeZone: 'Europe/Oslo' } });

test('a day header of the week opens that day', { timeout: 120000 }, async () => {
  await open(`${app.url}/?day#/week/2026-12-14`);
  await page.wait(signedInSelector + ' && document.querySelector("h1")?.textContent.startsWith("14 – 20 December 2026")', 'the week');
  await page.wait('!!document.querySelector(\'#calendar-grid [role="columnheader"][aria-label="Wednesday 16 December"] button\')', 'the header of Wednesday as a button');
  await page.click('#calendar-grid [role="columnheader"][aria-label="Wednesday 16 December"] button');
  await page.wait('document.querySelector("h1")?.textContent.startsWith("16 December 2026")', 'the day of Wednesday 16 December');
  assert.equal(await page.evaluate('document.querySelector("#calendar-grid [role=columnheader]:not(#calendar-grid-corner)")?.getAttribute("aria-label")'), 'Wednesday 16 December', 'the grid shows the one day');
  assert.deepEqual(await checkPage(), []);
  assert.deepEqual(problems(/./), []);
});

const agendaRow = title => `[...document.querySelectorAll('main [id^="occurrence-"]')].find(e => e.textContent.includes(${JSON.stringify(title)}))`;
// Right-clicks the element and waits for the context menu. Under load the row can be redrawn (a poll
// answer, the end of a scroll) between measuring it and the press, so the press lands beside it and
// no menu opens: look again at where the row is now and press again, until the menu is there.
async function rightClick(elementExpression) {
  const menuOpen = '!!document.querySelector("[role=menu] [role=menuitem]")';
  for (let attempt = 0; attempt < 5; attempt++) {
    await page.wait(`!!(${elementExpression})`, 'the element to right-click');
    const at = await page.evaluate(`(async () => {
      const frame = () => new Promise(r => requestAnimationFrame(() => r()));
      const e = ${elementExpression}; e.scrollIntoView({ block: 'center' });
      await frame(); await frame();
      const r = (${elementExpression}).getBoundingClientRect();
      return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
    })()`);
    await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...at, button: 'right', buttons: 2, clickCount: 1 });
    await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...at, button: 'right', buttons: 0, clickCount: 1 });
    for (let i = 0; i < 10; i++) {
      if (await page.evaluate(menuOpen)) return;
      await page.evaluate('new Promise(r => setTimeout(r, 100))');
    }
  }
  await page.wait(menuOpen, 'the context menu');
}

test('agenda: a right-click on a row opens Open and Delete; Delete asks and removes the event; Load 30 more days adds the next month', { timeout: 240000 }, async () => {
  assert.equal(await postEvent('N8 Agenda row', '2026-12-15', '15:00', '15:30'), 200);
  assert.equal(await postEvent('N8 Far away', '2027-01-20', '10:00', '10:30'), 200);
  await open(`${app.url}/?agenda#/agenda/2026-12-14`);
  await page.wait(signedInSelector + ' && !!(' + agendaRow('N8 Agenda row') + ')', 'the row in the agenda');
  assert.equal(await page.evaluate('document.body.innerText.includes("N8 Far away")'), false, 'the event after 30 days is not listed yet');
  assert.deepEqual(await checkPage(), [], 'agenda page checks');

  await rightClick(agendaRow('N8 Agenda row'));
  await page.wait('!!document.querySelector("[role=menu]")', 'the context menu');
  const labels = await page.evaluate('[...document.querySelectorAll("[role=menu] [role=menuitem]")].map(e => e.textContent.trim())');
  assert.deepEqual(labels, ['Open', 'Open event page', 'Delete']);
  // N8c: the menu leads to the page of the event, and Back returns to the same agenda.
  await page.click('[role=menu] [role=menuitem]', 'Open event page');
  await page.wait('location.hash.startsWith("#/event/") && document.querySelector("h1")?.textContent === "Event" && document.body.innerText.includes("N8 Agenda row")', 'the event page from the agenda');
  await page.evaluate('history.back()');
  await page.wait(`location.hash === "#/agenda/2026-12-14" && !!(${agendaRow('N8 Agenda row')})`, 'the agenda again after Back');
  await rightClick(agendaRow('N8 Agenda row'));
  await page.click('[role=menu] [role=menuitem]', 'Open');
  await page.wait('!!document.querySelector("[role=dialog]") && document.querySelector("[role=dialog]").textContent.includes("N8 Agenda row")', 'the details');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]")', 'the details close');

  await rightClick(agendaRow('N8 Agenda row'));
  await page.wait('!!document.querySelector("[role=menu]")', 'the context menu again');
  await page.click('[role=menu] [role=menuitem]', 'Delete');
  await page.wait('!!document.querySelector("[role=alertdialog]")', 'the confirmation');
  await page.click('[role=alertdialog] button', 'Delete');
  await page.wait('!' + agendaRow('N8 Agenda row'), 'the row is gone');
  const found = await page.evaluate(`fetch('calendar/v3/calendars/primary/events?q=N8%20Agenda').then(r => r.json())`);
  assert.equal(found.items.filter(e => e.status !== 'cancelled').length, 0, 'the server no longer holds it');

  await page.click('#agenda-more');
  await page.wait(`!!(${agendaRow('N8 Far away')})`, 'the event of 20 January after Load 30 more days');
  assert.deepEqual(await checkPage(), [], 'agenda page checks after loading more');
  assert.deepEqual(problems(/./), []);
});

test('Undo after a move: the toast offers it and the server has the old time again', { timeout: 240000 }, async () => {
  const day = await dayOfShownWeek(2);
  assert.equal(await postEvent('N8 Undo me', day, '13:00', '14:00'), 200);
  await showGridWith('N8 Undo me');
  const { from, to } = await page.evaluate(`(() => {
    const e = ${gridEvent('N8 Undo me')};
    e.scrollIntoView({ block: 'center' });
    const r = e.getBoundingClientRect();
    const column = e.closest('.klar-time-grid__column').getBoundingClientRect();
    const slot = column.height / 48;
    return { from: { x: r.x + r.width / 2, y: r.y + 6 }, to: { x: r.x + r.width / 2, y: r.y + 6 + 2 * slot } };
  })()`);
  await drag(page, from, to);
  await page.wait(`(${gridEvent('N8 Undo me')})?.getAttribute('aria-label').includes('14:00 to 15:00')`, 'the event drawn an hour later');
  await page.wait('[...document.querySelectorAll("button")].some(b => b.textContent.trim() === "Undo")', 'the Undo toast');
  await page.click('button', 'Undo');
  await page.wait(`(${gridEvent('N8 Undo me')})?.getAttribute('aria-label').includes('13:00 to 14:00')`, 'the event back at 13:00');
  const saved = await eventByTitle('N8 Undo me');
  assert.match(saved.start.dateTime, new RegExp(`^${day}T13:00`), 'the server has the old start');
  assert.match(saved.end.dateTime, new RegExp(`^${day}T14:00`), 'and the old end');
  assert.deepEqual(problems(/./), []);
});

// N10: a drag of a series or of a meeting with guests asks first, through the event API.
const newApiWrite = (method, path, body, key) => page.evaluate(`fetch(${JSON.stringify(path)}, { method: ${JSON.stringify(method)},
  headers: { 'Content-Type': 'application/json', 'Idempotency-Key': ${JSON.stringify(key)} }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
const editShape = (calendarId, id) => page.evaluate(`fetch('api/events/${encodeURIComponent(calendarId)}/${id}/edit').then(r => r.json())`);
const dragTwoSlotsDown = async title => {
  const { from, to } = await page.evaluate(`(() => {
    const e = ${gridEvent(title)};
    e.scrollIntoView({ block: 'center' });
    const r = e.getBoundingClientRect();
    const column = e.closest('.klar-time-grid__column').getBoundingClientRect();
    const slot = column.height / 48;
    return { from: { x: r.x + r.width / 2, y: r.y + 6 }, to: { x: r.x + r.width / 2, y: r.y + 6 + 2 * slot } };
  })()`);
  await drag(page, from, to);
};
const dialogText = () => page.evaluate('document.querySelector("[role=dialog],[role=alertdialog]")?.innerText || ""');

test('J5 series, this event: a drag asks the scope; one stand-up moves, next week is unmoved, the master has an EXDATE', { timeout: 240000 }, async () => {
  const day = await dayOfShownWeek(1);
  const next = await dayOfShownWeek(8);
  const made = await newApiWrite('POST', 'api/events', { title: 'J5 Weekly', start: `${day}T06:00`, end: `${day}T06:30`, zone: 'Europe/Oslo', rrule: 'FREQ=WEEKLY;COUNT=4' }, `j5-${Date.now()}`);
  assert.equal(made.status, 201);
  const { calendarId, id } = made.body.event;
  await showGridWith('J5 Weekly');
  await dragTwoSlotsDown('J5 Weekly');
  await page.wait('!!document.querySelector("#move-scope")', 'the scope question');
  assert.match(await dialogText(), /This event/);
  await page.click('button', 'Move');
  await page.wait(`(${gridEvent('J5 Weekly')})?.getAttribute('aria-label').includes('07:00 to 07:30')`, 'the occurrence drawn an hour later');
  const master = await page.evaluate(`fetch('calendar/v3/calendars/${encodeURIComponent(calendarId)}/events/${id}').then(r => r.json())`);
  assert.ok((master.recurrence || []).some(line => line.startsWith('EXDATE')), 'the master has an EXDATE');
  const later = await page.evaluate(`fetch('api/occurrences?from=${next}&to=${next}&zone=Europe/Oslo').then(r => r.json())`);
  const nextOne = later.items.find(i => i.title === 'J5 Weekly');
  assert.ok(nextOne, 'next week has the stand-up');
  assert.equal(nextOne.startMs, Date.parse(`${next}T06:00:00+01:00`), 'next week is unmoved');
  assert.deepEqual(problems(/./), []);
});

test('a move of a series leaves the hours where they were, and the focus on the event that moved', { timeout: 240000 }, async () => {
  const day = await dayOfShownWeek(3);
  const made = await newApiWrite('POST', 'api/events', { title: 'Stays in sight', start: `${day}T18:00`, end: `${day}T18:30`, zone: 'Europe/Oslo', rrule: 'FREQ=WEEKLY;COUNT=4' }, `sight-${Date.now()}`);
  assert.equal(made.status, 201);
  await showGridWith('Stays in sight');
  const top = () => page.evaluate('document.querySelector("#calendar-grid-body").scrollTop');
  // One date taken out of the series gets a new id, all of it keeps the old one.
  for (const scope of ['This event', 'All events']) {
    if (scope === 'All events') { await page.click('button[aria-label="Next week"]'); await page.wait(`(${gridEvent('Stays in sight')})?.getAttribute('aria-label').includes('18:00 to 18:30')`, 'the next week'); }
    await dragTwoSlotsDown('Stays in sight');
    await page.wait('!!document.querySelector("#move-scope")', 'the scope question');
    const before = await top();
    assert.ok(before > 100, `the grid stands at the evening (${before})`);
    await page.click('[role=alertdialog] label', scope);
    await page.click('[role=alertdialog] button', 'Move');
    await page.wait(`(document.activeElement.getAttribute('aria-label') || '').includes('Stays in sight') && document.activeElement.getAttribute('aria-label').includes('19:00 to 19:30')`, `${scope}: the moved event has the focus`);
    await page.wait('!document.querySelector("#move-scope")', 'the question is closed');
    // The list is read again after the move, and the focus must survive that.
    await new Promise(resolve => setTimeout(resolve, 700));
    assert.match(await page.evaluate('document.activeElement.getAttribute("aria-label") || ""'), /Stays in sight/, scope);
    assert.equal(await top(), before, `${scope}: the hours stay`);
  }
  assert.deepEqual(problems(/./), []);
});

test('the hours open at the morning from every view, and when the calendar is not the first page', { timeout: 240000 }, async () => {
  const seen = async why => { await page.wait('document.querySelector("#calendar-grid-body")?.scrollTop > 200', why); await new Promise(resolve => setTimeout(resolve, 700)); assert.ok(await page.evaluate('document.querySelector("#calendar-grid-body").scrollTop') > 200, `${why}: it stays there`); };
  await page.setViewport(1280, 900);
  await open(`${app.url}/`);
  await newApiWrite('POST', 'auth/demo', { email: 'ada@example.com' }, 'hours-ada');
  await open('about:blank');
  await open(`${app.url}/`);
  await page.wait(signedInSelector, 'the calendar');
  await seen('opened directly');
  // More than once: whether two waiting commands met was a matter of milliseconds (calendar-f3-2).
  for (const [from, to] of [['Month', 'Day'], ['Agenda', 'Day'], ['Month', 'Week'], ['Agenda', 'Work week'], ['Month', 'Day']]) {
    await page.click('main label', from);
    await page.wait(`[...document.querySelectorAll('main input:checked')].some(i => i.closest('label')?.textContent.trim() === ${JSON.stringify(from)})`, from);
    await new Promise(resolve => setTimeout(resolve, 500));
    await page.click('main label', to);
    await seen(`${from} to ${to}`);
  }
  await page.click('main label', 'Week');
  for (const other of ['people', 'workplace']) {
    await page.click('button', 'Sign out');
    await page.wait('!!document.querySelector("#auth-email")', 'signed out');
    await open('about:blank');
    await open(`${app.url}/#/${other}`);
    await page.wait('!!document.querySelector("#auth-email")', 'the sign-in form');
    await page.click('button', 'Bob Hansen (bob@example.com)');
    await page.wait('!!document.querySelector("#app-shell-nav-link-calendar") && !!document.querySelector("main h1")', other);
    await page.click('#app-shell-nav-link-calendar');
    await seen(`from ${other}`);
  }
  await page.click('button', 'Sign out');
  await page.wait('!!document.querySelector("#auth-email")', 'signed out');
  await open(`${app.url}/`);
  await page.click('button', 'Ada Lovelace (ada@example.com)');
  await page.wait(signedInSelector, 'Ada again');
  await seen('the first page');
  assert.deepEqual(problems(/./), []);
});

test('J6 series, following: a drag with "This and following events" splits the series in two', { timeout: 240000 }, async () => {
  const first = await dayOfShownWeek(-5);
  const next = await dayOfShownWeek(9);
  const made = await newApiWrite('POST', 'api/events', { title: 'J6 Weekly', start: `${first}T06:00`, end: `${first}T06:30`, zone: 'Europe/Oslo', rrule: 'FREQ=WEEKLY;COUNT=4' }, `j6-${Date.now()}`);
  assert.equal(made.status, 201);
  const { calendarId, id } = made.body.event;
  await showGridWith('J6 Weekly');
  await dragTwoSlotsDown('J6 Weekly');
  await page.wait('!![...document.querySelectorAll(\"input[type=radio][name=move-scope]\")].find(i => ((i.labels && i.labels[0]?.textContent) || i.closest(\"label\")?.textContent || \"\").includes(\"following\"))', 'the scope question');
  await page.evaluate('[...document.querySelectorAll(\"input[type=radio][name=move-scope]\")].find(i => ((i.labels && i.labels[0]?.textContent) || i.closest(\"label\")?.textContent || \"\").includes(\"following\")).click()');
  await page.wait('[...document.querySelectorAll(\"input[type=radio][name=move-scope]\")].find(i => ((i.labels && i.labels[0]?.textContent) || i.closest(\"label\")?.textContent || \"\").includes(\"following\")).checked', 'following chosen');
  await page.click('button', 'Move');
  await page.wait(`(${gridEvent('J6 Weekly')})?.getAttribute('aria-label').includes('07:00 to 07:30')`, 'the series drawn an hour later');
  // The draft is drawn at the new time while the save is still on its way: wait for the server.
  const seriesCount = () => page.evaluate(`fetch('calendar/v3/calendars/${encodeURIComponent(calendarId)}/events?q=J6').then(r => r.json()).then(j => j.items.filter(e => (e.recurrence || []).length > 0 && e.status !== 'cancelled').length)`);
  await until(seriesCount, 2, 'two series exist');
  const later = await page.evaluate(`fetch('api/occurrences?from=${next}&to=${next}&zone=Europe/Oslo').then(r => r.json())`);
  const nextOne = later.items.find(i => i.title === 'J6 Weekly');
  assert.ok(nextOne && nextOne.eventId !== id, 'next week belongs to the new series');
  assert.equal(nextOne.startMs, Date.parse(`${next}T07:00:00+01:00`), 'and is at the new time');
  assert.deepEqual(problems(/./), []);
});

test('J7 series, delete one: "Only" that date goes, the other occurrences stay', { timeout: 240000 }, async () => {
  const made = await newApiWrite('POST', 'api/events', { title: 'J7 Weekly', start: '2026-12-15T17:00', end: '2026-12-15T17:30', zone: 'Europe/Oslo', rrule: 'FREQ=WEEKLY;COUNT=3' }, `j7-${Date.now()}`);
  assert.equal(made.status, 201);
  await open(`${app.url}/?j7#/agenda/2026-12-14`);
  await page.wait(signedInSelector + ' && !!(' + agendaRow('J7 Weekly') + ')', 'the series in the agenda');
  const rows = () => page.evaluate(`[...document.querySelectorAll('main [id^="occurrence-"]')].filter(e => e.textContent.includes('J7 Weekly')).length`);
  assert.equal(await rows(), 3, 'three occurrences listed');
  await rightClick(agendaRow('J7 Weekly'));
  await page.click('[role=menu] [role=menuitem]', 'Delete');
  await page.wait('!!document.querySelector("[role=alertdialog]") && document.querySelector("[role=alertdialog]").textContent.includes("Only")', 'the question which events');
  await page.click('[role=alertdialog] button', 'Delete');
  await page.wait(`[...document.querySelectorAll('main [id^="occurrence-"]')].filter(e => e.textContent.includes('J7 Weekly')).length === 2`, 'one occurrence gone');
  const left = await page.evaluate(`fetch('api/occurrences?from=2026-12-14&to=2027-01-03&zone=Europe/Oslo').then(r => r.json()).then(j => j.items.filter(i => i.title === 'J7 Weekly').map(i => i.startMs))`);
  assert.deepEqual(left, [Date.parse('2026-12-22T17:00:00+01:00'), Date.parse('2026-12-29T17:00:00+01:00')], 'the others stay');
  assert.deepEqual(problems(/./), []);
});

test('J10 a time change asks again: the drag says "1 guest will be asked", the reply is waiting, Undo restores it', { timeout: 240000 }, async () => {
  const day = await dayOfShownWeek(3);
  const made = await newApiWrite('POST', 'api/events', { title: 'J10 Sync', start: `${day}T06:00`, end: `${day}T07:00`, zone: 'Europe/Oslo', guests: [{ email: 'cleo@example.com' }] }, `j10-${Date.now()}`);
  assert.equal(made.status, 201);
  const { calendarId, id } = made.body.event;
  await showGridWith('J10 Sync');
  await dragTwoSlotsDown('J10 Sync');
  await page.wait('document.body.innerText.includes("1 guest will be asked to reply again.")', 'the guest count');
  await page.click('button', 'Move');
  await page.wait(`(${gridEvent('J10 Sync')})?.getAttribute('aria-label').includes('07:00 to 08:00')`, 'the meeting drawn an hour later');
  const moved = await editShape(calendarId, id);
  assert.equal(moved.start, `${day}T07:00`);
  assert.equal(moved.guests[0].response, 'needsAction', 'the guest is asked again');
  await page.wait('[...document.querySelectorAll("button")].some(b => b.textContent.trim() === "Undo")', 'the Undo toast');
  await page.click('button', 'Undo');
  await page.wait(`(${gridEvent('J10 Sync')})?.getAttribute('aria-label').includes('06:00 to 07:00')`, 'the meeting back at 06:00');
  const back = await editShape(calendarId, id);
  assert.equal(back.start, `${day}T06:00`, 'the server has the old time');
  assert.deepEqual(problems(/./), []);
});

// N10: Undo after a quick create and after a delete, and a drag the server refuses.
const live = async query => page.evaluate(`fetch('calendar/v3/calendars/primary/events?q=${encodeURIComponent(query)}').then(r => r.json()).then(j => j.items.filter(e => e.status !== 'cancelled').length)`);
async function until(read, want, what) {
  let seen;
  for (let attempt = 0; attempt < 40; attempt++) {
    seen = await read();
    if (seen === want) return;
    await new Promise(resolve => setTimeout(resolve, 250));
  }
  assert.equal(seen, want, what);
}
const undoToast = '[...document.querySelectorAll("button")].some(b => b.textContent.trim() === "Undo")';

test('N10 Undo after a quick create: the toast offers it and the new event is gone again', { timeout: 180000 }, async () => {
  await open(`${app.url}/?n10q#/`);
  await page.wait(signedInSelector, 'the calendar');
  await page.key('c');
  await page.wait('document.activeElement.id === "event-title"', 'focus in the title');
  await page.text('#event-title', 'N10 Quick undo');
  await page.click('[role="dialog"] button', 'Save');
  await page.wait('!document.querySelector("#event-title")', 'the editor closes');
  await page.wait(undoToast, 'the Undo toast');
  assert.equal(await live('N10 Quick undo'), 1, 'the server holds the new event');
  await page.click('button', 'Undo');
  await until(() => live('N10 Quick undo'), 0, 'Undo cancels the new event');
  assert.deepEqual(problems(/./), []);
});

test('N10 Undo after a delete: the agenda row comes back and the server has the event again', { timeout: 240000 }, async () => {
  assert.equal(await postEvent('N10 Delete undo', '2026-12-16', '15:00', '15:30'), 200);
  await open(`${app.url}/?n10d#/agenda/2026-12-14`);
  await page.wait(signedInSelector + ' && !!(' + agendaRow('N10 Delete undo') + ')', 'the row in the agenda');
  await rightClick(agendaRow('N10 Delete undo'));
  await page.click('[role=menu] [role=menuitem]', 'Delete');
  await page.wait('!!document.querySelector("[role=alertdialog]")', 'the confirmation');
  await page.click('[role=alertdialog] button', 'Delete');
  await page.wait('!' + agendaRow('N10 Delete undo'), 'the row is gone');
  assert.equal(await live('N10 Delete undo'), 0, 'the server cancelled it');
  await page.wait(undoToast, 'the Undo toast');
  await page.click('button', 'Undo');
  await page.wait(`!!(${agendaRow('N10 Delete undo')})`, 'the row is back');
  assert.equal(await live('N10 Delete undo'), 1, 'the server has it again');
  assert.deepEqual(problems(/./), []);
});

test('N10 a drag the server refuses springs back and the toast says why (Bob is no longer a writer of the team calendar)', { timeout: 240000 }, async () => {
  await signInAs('Bob Hansen', 'bob@example.com');
  const day = await dayOfShownWeek(2);
  const calendars = await page.evaluate(`fetch('calendar/v3/users/me/calendarList').then(r => r.json())`);
  const team = calendars.items.find(c => c.summary === 'Warehouse team');
  assert.equal(team?.accessRole, 'writer', 'Bob writes the team calendar');
  assert.equal(await postEvent('N10 Refused', day, '17:00', '18:00', encodeURIComponent(team.id)), 200);
  await showGridWith('N10 Refused');
  // Ada (the owner) makes Bob a reader while his page still shows him as a writer: the cookie
  // is switched to Ada and back by the API, the page keeps what it loaded.
  const role = async value => page.evaluate(`(async () => {
    await fetch('auth/demo', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email: 'ada@example.com' }) });
    const r = await fetch('calendar/v3/calendars/${encodeURIComponent(team.id)}/acl', { method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ role: '${value}', scope: { type: 'user', value: 'bob@example.com' } }) });
    await fetch('auth/demo', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email: 'bob@example.com' }) });
    return r.status;
  })()`);
  // The role and the user are put back even when the case fails: the cases after it read as Ada
  // with Bob a writer (CI B30: one failure here left Bob signed in and failed four cases more).
  try {
    assert.equal(await role('reader'), 200);
    await dragTwoSlotsDown('N10 Refused');
    await page.wait('/The event could not be moved: /.test(document.body.innerText)', "the toast with the server's message");
    await page.wait(`(${gridEvent('N10 Refused')})?.getAttribute('aria-label').includes('17:00 to 18:00')`, 'the event springs back to 17:00');
    const stored = await page.evaluate(`fetch('api/occurrences?from=${day}&to=${day}&zone=Europe/Oslo').then(r => r.json()).then(j => j.items.find(i => i.title === 'N10 Refused'))`);
    assert.equal(stored.startMs, Date.parse(`${day}T17:00:00+01:00`), 'the server kept the time');
  } finally {
    assert.equal(await role('writer'), 200);
    await beAda();
  }
  assert.deepEqual(problems(/./).filter(e => !/api\/events/.test(e.url || '')), []);
});

test('N10 the editor asks which events: Edit on the page of one date shows that date, "This event" changes only it', { timeout: 240000 }, async () => {
  const made = await newApiWrite('POST', 'api/events', { title: 'N10 Planning', start: '2026-12-08T08:00', end: '2026-12-08T08:30', zone: 'Europe/Oslo', rrule: 'FREQ=WEEKLY;COUNT=4' }, `n10e-${Date.now()}`);
  assert.equal(made.status, 201);
  const { calendarId, id } = made.body.event;
  const at = Date.parse('2026-12-15T08:00:00+01:00');
  await open(`${app.url}/?n10e#/event/${encodeURIComponent(calendarId)}/${encodeURIComponent(id)}?at=${at}`);
  await page.wait('!!document.querySelector("#event-edit") && document.body.innerText.includes("N10 Planning")', 'the page of the second date');
  await page.evaluate('document.querySelector("#event-edit").click()');
  await page.wait('!!document.querySelector("#event-form") && !!document.querySelector("input[type=radio][name=edit-scope]")', 'the editor with the scope question');
  assert.match(await page.evaluate('document.querySelector("#event-form").innerText'), /This and following events/);
  assert.equal(await page.evaluate(`(${fieldOf('Starts on')}).value`).then(v => /15/.test(v)), true, 'the form shows the date of the occurrence');
  await page.evaluate(`(() => { const i = ${fieldOf('Title')}; i.focus(); i.select(); })()`);
  await page.send('Input.insertText', { text: 'N10 Planning (moved)' });
  await page.wait(`(${fieldOf('Title')}).value === 'N10 Planning (moved)'`, 'the new title');
  await saveForm();
  await page.wait('location.hash.startsWith("#/event/") && document.body.innerText.includes("N10 Planning (moved)")', 'the page of the changed date');
  const week = await page.evaluate(`fetch('api/occurrences?from=2026-12-07&to=2026-12-27&zone=Europe/Oslo').then(r => r.json()).then(j => j.items.filter(i => i.title.startsWith('N10 Planning')).map(i => i.title + '@' + i.startMs))`);
  assert.deepEqual(week, [`N10 Planning@${Date.parse('2026-12-08T08:00:00+01:00')}`, `N10 Planning (moved)@${at}`, `N10 Planning@${Date.parse('2026-12-22T08:00:00+01:00')}`], 'only that date changed');
  assert.deepEqual(problems(/./).filter(e => !/api\/events/.test(e.url || '')), []);
});

// N8b: the events list, the pattern for lists (C4 search, sort, filter, page 2, reload and the
// count; C12 no hits and offline; C15's CSV part).
// The page stays loaded between cases: a new address is a change of the hash.
const goEvents = async hash => {
  await page.evaluate(`location.hash = ${JSON.stringify(hash)}`);
  await page.wait(`location.hash.startsWith(${JSON.stringify(hash.split('?')[0])}) && !!document.querySelector('table[aria-label="Events"]')`, `the events list at ${hash}`);
};
const eventRows = 'table[aria-label="Events"] tbody tr';
const eventsApi = query => page.evaluate(`fetch('api/events?${query}').then(r => r.json())`);
const firstCells = () => page.evaluate(`[...document.querySelectorAll('${eventRows} td')].slice(0, 12).map(c => c.textContent.trim()).join('|')`);

test('C4 events list: search, sort, filter, page 2, reload; the count equals the API total', { timeout: 240000 }, async () => {
  // The 401s of requests that were in flight when J16 and J17 signed out were judged by those cases (they allow them);
  // from here the errors are the ones this case causes.
  page.errors.splice(0, page.errors.length);
  const day = await dayOfShownWeek(2);
  for (const [title, from, to] of [['=N8b First', '10:00', '11:00'], ['N8b Second', '10:30', '11:30'], ['N8b Zebra', '15:00', '16:00']]) {
    await page.evaluate(`fetch('calendar/v3/calendars/primary/events', { method: 'POST', headers: { 'Content-Type': 'application/json' },
      body: JSON.stringify({ summary: ${JSON.stringify(title)}, start: { dateTime: '${day}T${from}:00', timeZone: 'Europe/Oslo' }, end: { dateTime: '${day}T${to}:00', timeZone: 'Europe/Oslo' } }) }).then(r => r.status)`);
  }
  await goEvents('#/events');
  await page.wait(`document.querySelectorAll('${eventRows}').length > 0`, 'rows in the events list');
  const total = (await eventsApi('pageSize=25')).total;
  assert.ok(total > 25, `more than one page of upcoming events (${total})`);
  await page.wait(`document.body.innerText.replace(/,/g, '').includes(' of ${total}')`, `the count ${total} on the screen`);
  assert.equal(await page.evaluate(`document.querySelector('h1')?.textContent`), 'Events');
  assert.deepEqual(await checkPage(), []);

  // search
  await page.text('#events-search', 'N8b');
  await page.wait(`location.hash.includes('search=N8b') && document.querySelectorAll('${eventRows}').length === 3`, 'three rows for N8b');
  assert.equal((await eventsApi('q=N8b')).total, 3);

  // sort by title, both ways
  await page.click('#events-sort-title');
  await page.wait(`location.hash.includes('sort=title')`, 'the sort in the address');
  const sorted = (await eventsApi('q=N8b&sort=title')).items.map(i => i.title);
  await page.wait(`document.querySelector('${eventRows} td:nth-child(3)')?.textContent.trim() === ${JSON.stringify(sorted[0])}`, 'the first row by title');
  await page.text('#events-search', '');
  await page.wait(`!location.hash.includes('search=')`, 'the search cleared');

  await page.wait(`document.querySelectorAll('${eventRows}').length === 25 && (document.querySelector('${eventRows} td:nth-child(2)')?.textContent.trim() || '') !== ''`, 'a full page again');
  // page 2 and a reload keep the page, the sort and the rows
  // A toast of an earlier case may cover the pager: press the button without a pointer.
  await page.evaluate('document.querySelector(\'button[aria-label="Next page"]\').click()');
  await page.wait(`location.hash.includes('page=2')`, 'page 2 in the address');
  await page.wait(`document.querySelectorAll('${eventRows}').length > 0`, 'rows on page 2');
  const second = (await eventsApi('sort=title&page=2')).items.map(i => i.title);
  await page.wait(`document.querySelector('${eventRows} td:nth-child(3)')?.textContent.trim() === ${JSON.stringify(second[0])}`, 'the first row of page 2');
  const before = await firstCells();
  await page.evaluate('location.reload()');
  await page.wait(`(document.querySelector('${eventRows} td:nth-child(2)')?.textContent.trim() || '') !== ''`, 'rows after the reload');
  assert.equal(await firstCells(), before, 'the same rows after a reload');

  // a saved view: "Conflicts this week" shows what the server counts
  await goEvents('#/events?view=Conflicts%20this%20week');
  const conflicts = (await eventsApi('conflict=yes&period=week')).total;
  assert.ok(conflicts >= 2, `the seeded double bookings (${conflicts})`);
  await page.wait(`document.body.innerText.replace(/,/g, '').includes(' of ${conflicts}') || document.querySelectorAll('${eventRows}').length === ${conflicts}`, `${conflicts} conflicts on the screen`);
  assert.deepEqual(problems(), []);
});

test('C12 events list: no hits shows the empty state with its clear action; offline keeps the old rows with a retry', { timeout: 240000 }, async () => {
  await goEvents('#/events');
  await page.wait(`document.querySelectorAll('${eventRows}').length > 0`, 'rows');
  await page.text('#events-search', 'zzzz no such event');
  await page.wait(`document.body.innerText.includes('No event matches') && [...document.querySelectorAll('button')].some(b => b.textContent.trim() === 'Clear search and filters')`, 'the no-hits state');
  await page.click('button', 'Clear search and filters');
  await page.wait(`document.querySelectorAll('${eventRows}').length > 0 && !document.body.innerText.includes('No event matches')`, 'the rows back after Clear');

  await page.setOffline(true);
  await page.text('#events-search', 'N8b');
  await page.wait(`[...document.querySelectorAll('button')].some(b => b.textContent.trim() === 'Try again')`, 'the failure with Try again');
  assert.ok(await page.evaluate(`document.querySelectorAll('${eventRows}').length`) > 0, 'the old rows stay');
  await page.setOffline(false);
  await page.click('button', 'Try again');
  await page.wait(`document.querySelectorAll('${eventRows}').length === 3 && ![...document.querySelectorAll('button')].some(b => b.textContent.trim() === 'Try again')`, 'the rows after Try again');
  // The request that went offline on purpose is not an error of the page.
  page.errors.splice(0, page.errors.length);
});

test('C15 events CSV: the file follows the filters and a title that starts with = is guarded', { timeout: 120000 }, async () => {
  await goEvents('#/events');
  await page.wait(`document.querySelectorAll('${eventRows}').length > 0`, 'rows');
  await page.text('#events-search', 'N8b');
  await page.wait(`location.hash.includes('search=N8b') && document.querySelectorAll('${eventRows}').length === 3`, 'three rows');
  await page.click('#events-export');
  await page.wait(`!!document.querySelector('a[download="events.csv"]')`, 'the download link');
  const text = await page.evaluate(`decodeURIComponent(document.querySelector('a[download="events.csv"]').getAttribute('href').replace(/^data:[^,]*,/, ''))`);
  assert.match(text, /Start,End,Title,Calendar,Organiser,Room,Attendees,My reply,Repeats/);
  assert.equal(text.trim().split('\n').length, 4, 'a header and the three rows');
  assert.ok(text.includes("'=N8b First"), 'the formula is guarded');
  assert.ok(!/(^|,)=/m.test(text), 'no cell starts with =');
});

test('g1-2 a dated address follows the calendar: Back from an event and a reload come to the period on screen', { timeout: 240000 }, async () => {
  const shown = 'document.querySelector("main h1")?.textContent || ""';
  await page.evaluate('location.hash = "#/day/2026-12-14"');
  await page.wait(`/^14 December 2026/.test(${shown})`, 'the day');
  const length = await page.evaluate('history.length');
  await page.click('main button, main label', 'Week');
  await page.wait('location.hash === "#/week/2026-12-14"', 'the address of the week');
  await page.click('main button[aria-label^="Next"]');
  await page.wait(`location.hash === '#/week/2026-12-21' && /^21 – 27 December 2026/.test(${shown})`, 'the address of the next week');
  assert.equal(await page.evaluate('document.activeElement.getAttribute("aria-label")'), 'Next week', 'the focus stays on the button');
  assert.equal(await page.evaluate('history.length'), length, 'the periods are no steps of Back');
  await page.evaluate('location.hash = "#/people"');
  await page.wait('document.querySelector("main h1")?.textContent === "People"', 'another page');
  await page.evaluate('history.back()');
  await page.wait(`location.hash === '#/week/2026-12-21' && /^21 – 27 December 2026/.test(${shown})`, 'Back');
  await page.send('Page.reload');
  await page.wait(`document.readyState === 'complete' && location.hash === '#/week/2026-12-21' && /^21 – 27 December 2026/.test(${shown})`, 'a reload');
});

// N8c: the event page, the pattern for detail pages. C2 with an event address, the guests
// through VirtualList, Private for Cleo, Not found, the rule in both languages.
const eventPageHash = (calendar, id) => `#/event/${encodeURIComponent(calendar)}/${encodeURIComponent(id)}`;
const onEventPage = (text) => `location.hash.startsWith("#/event/") && document.querySelector("h1")?.textContent === "Event" && document.body.innerText.includes(${JSON.stringify(text)})`;

test('N8c event page: reached from the list, the rule and the guests are drawn, Back keeps the list query, and the address survives sign-in (C2)', { timeout: 300000 }, async () => {
  await beAda();
  assert.equal(await post('calendar/v3/calendars/primary/events', { summary: 'N8c Review', description: 'The **agenda** is short.',
    recurrence: ['RRULE:FREQ=WEEKLY;BYDAY=WE;COUNT=6'], attendees: [{ email: 'cleo@example.com' }, { email: 'bob@example.com' }],
    start: { dateTime: '2026-12-16T09:30:00', timeZone: 'Europe/Oslo' }, end: { dateTime: '2026-12-16T10:30:00', timeZone: 'Europe/Oslo' } }), 200);
  const review = await eventByTitle('N8c Review');

  // From the list: the title is a link; Back returns to the list with its query.
  await goEvents('#/events?search=N8c');
  await page.wait(`document.querySelectorAll('${eventRows}').length > 0`, 'the rows for N8c');
  await page.click(`${eventRows} a`, 'N8c Review');
  await page.wait(onEventPage('N8c Review'), 'the event page from the list');
  assert.equal(await page.evaluate('document.querySelectorAll("h1").length'), 1, 'one h1');
  await page.wait('/Weekly on Wednesday/.test(document.body.innerText)', 'the rule in words');
  await page.wait('document.body.innerText.includes("Going 1") && document.body.innerText.includes("Awaiting reply 2")', 'the tally');
  assert.ok(await page.evaluate('document.body.innerText.includes("cleo@example.com") || document.body.innerText.includes("Cleo")'), 'the guests are listed');
  assert.ok(await page.evaluate('document.body.innerText.includes("The agenda is short.")'), 'the description as Markdown');
  assert.deepEqual(await checkPage(), [], 'event page checks');
  await page.click('[role=tab]', 'History');
  await page.wait('/Ada Lovelace/.test(document.querySelector("main").innerText) && document.querySelector("main").innerText.includes("Created the event")', 'the history begins with who made it');
  await page.evaluate('history.back()');
  await page.wait('location.hash.startsWith("#/events") && location.hash.includes("search=N8c") && document.querySelectorAll(\'' + eventRows + '\').length > 0', 'the list with its query after Back');

  // The rule in Norwegian, then English again.
  await page.evaluate(`location.hash = ${JSON.stringify(eventPageHash('ada@example.com', review.id))}`);
  await page.wait(onEventPage('N8c Review'), 'the event page by its address');
  await chooseFromUserMenu('Norsk bokmål');
  await page.wait('document.querySelector("h1")?.textContent === "Hendelse" && !/Weekly/.test(document.body.innerText) && /onsdag/i.test(document.body.innerText)', 'the page and the rule in Norwegian');
  assert.deepEqual(await checkPage(), [], 'Norwegian event page checks');
  await chooseFromUserMenu('English');
  await page.wait('document.querySelector("h1")?.textContent === "Event"', 'English again');

  // C2: the address opened signed out comes back after sign-in.
  await page.click('button', 'Sign out');
  await page.wait('!!document.querySelector("#auth-email")', 'the sign-in form');
  const address = `${app.url}/?c2${eventPageHash('ada@example.com', review.id)}`;
  await open(address);
  await page.wait('!!document.querySelector("#auth-email")', 'the sign-in form on the event address');
  await page.click('button', 'Ada Lovelace (ada@example.com)');
  await page.wait(onEventPage('N8c Review'), 'the event page after sign-in');
  assert.equal(await page.evaluate('location.hash'), eventPageHash('ada@example.com', review.id), 'the address is the same');
  assert.deepEqual(problems(/./), []);
});

test('N8c event page: 240 guests are drawn through a virtual list and the page passes the checks', { timeout: 240000 }, async () => {
  await beAda();
  const guests = Array.from({ length: 240 }, (_, i) => ({ email: `employee${String(i + 1).padStart(4, '0')}@example.test` }));
  assert.equal(await post('calendar/v3/calendars/primary/events', { summary: 'N8c All-hands', attendees: guests,
    start: { dateTime: '2026-12-17T14:00:00', timeZone: 'Europe/Oslo' }, end: { dateTime: '2026-12-17T15:00:00', timeZone: 'Europe/Oslo' } }), 200);
  const hands = await eventByTitle('N8c All-hands');
  await page.evaluate(`location.hash = ${JSON.stringify(eventPageHash('ada@example.com', hands.id))}`);
  await page.wait(onEventPage('N8c All-hands'), 'the event page');
  await page.wait('document.body.innerText.includes("241 guests")', 'the number of guests');
  await page.wait('document.querySelectorAll(\'[role=list][aria-label="Guests"] li\').length > 0', 'the guest rows');
  const drawn = await page.evaluate('document.querySelectorAll(\'[role=list][aria-label="Guests"] li\').length');
  assert.ok(drawn > 0 && drawn < 100, `only the rows in view are on the page (${drawn})`);
  assert.deepEqual(await checkPage(), [], 'the checks with 240 guests');
  assert.deepEqual(problems(/./), []);
});

test('N8c event page: Cleo reads Private for a private event, and an event without a role and an unknown address are Not found with one h1', { timeout: 300000 }, async () => {
  await beAda();
  const calendars = await page.evaluate(`fetch('calendar/v3/users/me/calendarList').then(r => r.json())`);
  const team = calendars.items.find(c => c.summary === 'Warehouse team');
  const secret = (await page.evaluate(`fetch('calendar/v3/calendars/${encodeURIComponent(team.id)}/events?q=J16%20Secret').then(r => r.json())`)).items[0];
  assert.ok(secret, 'the private event of J16');
  const plain = await eventByTitle('J1 Supplier review');
  await page.evaluate('location.hash = "#/"');
  await page.wait(signedInSelector, 'the calendar');
  await signInAs('Cleo Berg', 'cleo@example.com');
  await page.evaluate(`location.hash = ${JSON.stringify(eventPageHash(team.id, secret.id))}`);
  await page.wait(onEventPage('Private'), 'the private event page');
  assert.equal(await page.evaluate('document.body.innerText.includes("J16 Secret")'), false, 'the title is not on the page');
  assert.equal(await page.evaluate('document.querySelectorAll("[role=tab]").length'), 0, 'no tabs, no guests, no history');
  const raw = await page.evaluate(`fetch('api/events/${encodeURIComponent(team.id)}/${encodeURIComponent(secret.id)}').then(r => r.text())`);
  assert.equal(raw.includes('J16 Secret'), false, 'the API does not leak the title');
  assert.deepEqual(await checkPage(), [], 'the private page checks');

  for (const hash of [eventPageHash('ada@example.com', plain.id), eventPageHash(team.id, 'nothing-here'), '#/nowhere']) {
    await page.evaluate(`location.hash = ${JSON.stringify(hash)}`);
    await page.wait('document.body.innerText.includes("Page not found")', `Not found at ${hash}`);
    assert.equal(await page.evaluate('document.querySelectorAll("h1").length'), 1, `one h1 at ${hash}`);
    assert.deepEqual(await checkPage(), [], `Not found checks at ${hash}`);
  }
  // The 404s of the API are what these pages are for.
  page.errors.splice(0, page.errors.length);
  assert.equal(await page.evaluate('document.body.innerText.includes("J1 Supplier")'), false, 'nothing of the other event');
  await page.click('a', 'Go to the calendar');
  await page.wait('location.hash === "#/" && !!document.querySelector("#create-event")', 'the calendar again');
  await signInAs('Ada Lovelace', 'ada@example.com');
  assert.deepEqual(problems(/./), []);
});

// N9: the event editor, the pattern for forms (C5 empty form, a server-only rule on its field,
// success in the list and the API; C6 409 with both versions, resolve, saved; C7 two fast
// saves make one event; J9's invite half).
// The 422 and 409 these cases cause on purpose are not errors of later cases.
function forgetEditorErrors() {
  for (let i = page.errors.length - 1; i >= 0; i--) if (/api\/events/.test(page.errors[i].url || '') && /4(09|22)/.test(page.errors[i].text || '')) page.errors.splice(i, 1);
}
async function beAda() {
  if (!(await page.evaluate('location.href')).startsWith(app.url)) await open(`${app.url}/`);
  await page.wait('!!document.querySelector("#auth-email") || !!document.querySelector(\'a[href="#/workplace"]\')', 'the app');
  const me = await page.evaluate(`fetch('auth/me').then(r => r.ok ? r.json() : null)`);
  if (me?.email === 'ada@example.com') return;
  if (me) await page.click('button', 'Sign out');
  await page.wait('!!document.querySelector("#auth-email")', 'the sign-in form');
  await page.click('button', 'Ada Lovelace (ada@example.com)');
  // Sign-in returns to the address the page had, which need not be the calendar (an event
  // page has no #create-event): wait for the signed-in shell and the session of Ada.
  await page.wait('!!document.querySelector(\'a[href="#/workplace"]\')', 'the app of Ada');
  assert.equal((await page.evaluate(`fetch('auth/me').then(r => r.json())`)).email, 'ada@example.com', 'Ada is signed in');
}
// The control of a form field by its label.
const fieldOf = label => `document.getElementById([...document.querySelectorAll('#event-form label')].find(l => l.textContent.trim().replace(/\\s*\\*$/, '') === ${JSON.stringify(label)})?.htmlFor || '')`;
const typeInto = async (label, value) => {
  const id = await page.evaluate(`(${fieldOf(label)})?.id`);
  assert.ok(id, `the field ${label}`);
  await page.text(`[id="${id}"]`, value);
  await page.key('Tab');
};
const fieldMessage = label => page.evaluate(`(() => {
  const input = ${fieldOf(label)};
  const ids = (input?.getAttribute('aria-describedby') || '').split(/\\s+/).filter(Boolean);
  return ids.map(id => document.getElementById(id)?.textContent || '').join(' ');
})()`);
const apiWrite = (method, path, body, key) => page.evaluate(`fetch(${JSON.stringify(path)}, { method: ${JSON.stringify(method)},
  headers: { 'Content-Type': 'application/json', 'Idempotency-Key': ${JSON.stringify(key)} }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
const countTitled = title => page.evaluate(`fetch('api/events?q=' + encodeURIComponent(${JSON.stringify(title)}) + '&period=upcoming&pageSize=50').then(r => r.json()).then(j => j.items.filter(i => i.title === ${JSON.stringify(title)}).length)`);
// Save by a DOM click: the "Saved." toast of the case before may lie over the button, and a
// mouse click at its centre then lands on the toast.
const saveForm = () => page.evaluate('document.querySelector("#event-form button[type=submit]").click()');
const openEditor = async hash => {
  await page.evaluate(`location.hash = ${JSON.stringify(hash)}`);
  await page.wait(`!!document.querySelector('#event-form') && !!(${fieldOf('Title')})`, `the editor at ${hash}`);
};

test('C5 event editor: an empty form names its field, a server-only rule lands on its field, success shows in the list and the API (and J9 invites a guest)', { timeout: 240000 }, async () => {
  await beAda();
  await openEditor('#/event/new');
  assert.equal(await page.evaluate('document.querySelectorAll("h1").length'), 1, 'one h1');
  await saveForm();
  await page.wait(`/Fill in|required|Required/i.test(document.querySelector('#event-form').innerText)`, 'the empty title is named');
  await typeInto('Title', 'N9 Planning');
  await typeInto('Start time', '10:00');
  await typeInto('End time', '10:02');
  await saveForm();
  await page.wait(`document.querySelector('#event-form')?.innerText.includes('An event lasts at least 5 minutes.')`, 'the server rule on End time');
  assert.match(await fieldMessage('End time'), /at least 5 minutes/, 'the message is on its field');
  await typeInto('End time', '11:00');
  const guests = await page.evaluate(`(${fieldOf('Guests')})?.id`);
  await page.click(`[id="${guests}"]`);
  await page.send('Input.insertText', { text: 'bob@' });
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes('bob@example.com'))`, 'the picker finds Bob');
  await page.evaluate(`[...document.querySelectorAll('[role=option]')].find(o => o.textContent.includes('bob@example.com')).click()`);
  await page.key('Escape');
  await page.wait(`document.querySelector('#event-form').innerText.includes('Bob')`, 'Bob is a chip');
  await saveForm();
  await page.wait(onEventPage('N9 Planning'), 'the event page after the save');
  assert.equal(await countTitled('N9 Planning'), 1, 'the API lists it once');
  await goEvents('#/events?search=N9%20Planning');
  await page.wait(`[...document.querySelectorAll('${eventRows}')].some(r => r.textContent.includes('N9 Planning'))`, 'the list shows it');
  const id = (await eventsApi('q=N9%20Planning&period=upcoming')).items[0].eventId;
  const detail = await page.evaluate(`fetch('api/events/ada%40example.com/${id}').then(r => r.json())`);
  assert.ok(detail.attendees.some(a => a.email === 'bob@example.com' && a.response === 'needsAction'), 'J9: Bob is invited and has not answered');
  assert.deepEqual(problems(/./).filter(e => !/api\/events/.test(e.url || '')), []);
  forgetEditorErrors();
});

// C6 and C7 (unskipped in B25 L24: AppView draws the editor in a keyed node, so an editor message no longer reaches Page.Event).
test('C6 and C7 event editor: a 409 shows both versions, resolving saves; two fast saves make one event', { timeout: 240000 }, async () => {
  await beAda();
  const day = await dayOfShownWeek(3);
  const made = await apiWrite('POST', 'api/events', { title: 'N9 Shared', start: `${day}T13:00`, end: `${day}T14:00`, zone: 'Europe/Oslo' }, 'c6-create');
  assert.equal(made.status, 201);
  const ev = made.body.event;
  await openEditor(`#/event/${encodeURIComponent(ev.calendarId)}/${encodeURIComponent(ev.id)}/edit`);
  await page.wait(`(${fieldOf('Title')}).value === 'N9 Shared'`, 'the stored title');
  // Someone else saves first.
  const theirs = await apiWrite('PATCH', `api/events/${encodeURIComponent(ev.calendarId)}/${ev.id}`,
    { title: 'N9 Shared (moved)', start: `${day}T13:00`, end: `${day}T14:00`, zone: 'Europe/Oslo', guests: [{ email: 'cleo@example.com' }], visibility: 'private', rrule: 'FREQ=WEEKLY;COUNT=2', version: 0 }, 'c6-theirs');
  assert.equal(theirs.status, 200);
  await typeInto('Location', 'Galdhøpiggen');
  await saveForm();
  try {
    await page.wait(`document.body.innerText.includes('N9 Shared (moved)')`, 'the resolver with their version');
  } catch (error) {
    const server = await page.evaluate(`fetch('api/events/${encodeURIComponent(ev.calendarId)}/${ev.id}/edit').then(r => r.json())`);
    const shown = await page.evaluate(`({ hash: location.hash, buttons: [...document.querySelectorAll('button')].map(b => b.textContent.trim()).filter(Boolean).slice(-12),
      form: document.querySelector('#event-form')?.innerText, title: (${fieldOf('Title')})?.value, location: (${fieldOf('Location')})?.value })`);
    throw new Error(error.message + '\nSERVER ' + JSON.stringify(server) + '\nPAGE ' + JSON.stringify(shown) + '\nERRORS ' + JSON.stringify(page.errors.slice(-5)));
  }
  // The way on is in sight, has the focus, and is told once; a second Save says the same.
  const told = `document.activeElement?.id === 'event-elsewhere' && (r => r.top >= 0 && r.bottom <= innerHeight)(document.activeElement.getBoundingClientRect())`;
  await page.wait(told, 'the notice in sight with the focus');
  const reads = `performance.getEntriesByType('resource').filter(r => r.name.endsWith('/${ev.id}/edit')).length`;
  const before = await page.evaluate(reads);
  await saveForm();
  await page.wait(`${reads} > ${before}`, 'refused again, and the stored event read again');
  await page.wait(told, 'the same after another Save');
  assert.doesNotMatch(await page.evaluate('document.querySelector("main").innerText'), /Reload|1 error|conflicts with/, 'nothing asks for a reload, and nothing is told twice');
  const apply = await page.evaluate(`[...document.querySelectorAll('button')].map(b => b.textContent.trim()).find(t => /apply|use/i.test(t))`);
  assert.ok(apply, 'the resolver offers to apply');
  await page.wait(`(b => !b.disabled && b.getAttribute('aria-disabled') !== 'true' && b.getAttribute('aria-busy') !== 'true')([...document.querySelectorAll('button')].find(b => b.textContent.trim() === ${JSON.stringify(apply)}) || { disabled: true })`, 'the two versions are here again');
  // A DOM click: the toast of an earlier save may lie over the button.
  await page.evaluate(`[...document.querySelectorAll('button')].find(b => b.textContent.trim() === ${JSON.stringify(apply)}).click()`);
  await page.wait(`(${fieldOf('Title')}).value === 'N9 Shared (moved)' && (${fieldOf('Location')}).value === 'Galdhøpiggen'`, 'both changes in the form');
  await page.wait(`document.activeElement === (${fieldOf('Title')})`, 'the focus goes on in the form');
  await saveForm();
  await page.wait(onEventPage('N9 Shared (moved)'), 'saved after resolving');
  const stored = await page.evaluate(`fetch('api/events/${encodeURIComponent(ev.calendarId)}/${ev.id}/edit').then(r => r.json())`);
  assert.equal(stored.location, 'Galdhøpiggen');
  assert.equal(stored.version, 2);
  assert.deepEqual([stored.guests.map(g => g.email), stored.visibility, /FREQ=WEEKLY/.test(stored.rrule)], [['cleo@example.com'], 'private', true], 'what they added is not undone by the save');

  // C7: Save pressed twice in a row makes one event.
  await openEditor('#/event/new');
  await typeInto('Title', 'N9 Twice');
  await page.evaluate(`(() => { const b = document.querySelector('#event-form button[type=submit]'); b.click(); b.click(); })()`);
  await page.wait(onEventPage('N9 Twice'), 'the event page after the double save');
  assert.equal(await countTitled('N9 Twice'), 1, 'one event');
  assert.deepEqual(problems(/./).filter(e => !/api\/events/.test(e.url || '')), []);
  forgetEditorErrors();
});

// N9: the editor asks before it is left with unsaved work, and C13: the draft survives a lost session.
test('C13 and the leave guard: an address change asks, and a draft survives a lost session and the sign-in', { timeout: 240000 }, async () => {
  await beAda();
  await openEditor('#/event/new');
  await typeInto('Title', 'N9 Draft');
  // A link of the shell asks first; Stay keeps the form.
  await page.click('a[href="#/events"]');
  await page.wait(`document.body.innerText.includes('Leave without saving')`, 'the question');
  await page.click('button', 'Stay');
  await page.wait(`!document.body.innerText.includes('Leave without saving') && (${fieldOf('Title')}).value === 'N9 Draft'`, 'the form is kept');
  // Back asks too, and Leave goes there.
  await page.evaluate(`location.hash = '#/events'`);
  await page.wait(`document.body.innerText.includes('Leave without saving')`, 'the question after the address changed');
  await page.click('button', 'Leave');
  await page.wait(`location.hash.startsWith('#/events') && !document.querySelector('#event-form')`, 'the events list after Leave');
  // C13: the session ends with a draft open; Save asks for a sign-in, and the same page comes back with the draft.
  await openEditor('#/event/new');
  await typeInto('Title', 'N9 After sign-in');
  const out = await page.evaluate(`fetch('auth/logout', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}' }).then(r => r.status)`);
  assert.equal(out, 200);
  await saveForm();
  await page.wait('!!document.querySelector("#auth-email")', 'the sign-in form after the lost session');
  assert.equal(await page.evaluate('location.hash'), '#/event/new');
  await page.click('button', 'Ada Lovelace (ada@example.com)');
  await page.wait(`!!document.querySelector('#event-form') && (${fieldOf('Title')})?.value === 'N9 After sign-in'`, 'the draft after signing in');
  await saveForm();
  await page.wait(onEventPage('N9 After sign-in'), 'saved after signing in');
  assert.equal(await countTitled('N9 After sign-in'), 1, 'one event');
  forgetEditorErrors();
});

// Holds back the writes that match, until `letGo()`: a slow net for one request.
const holdWrites = pattern => page.evaluate(`(() => {
  const send = XMLHttpRequest.prototype.send, open = XMLHttpRequest.prototype.open, held = [];
  XMLHttpRequest.prototype.open = function (method, url) { this.heldAs = method + ' ' + url; return open.apply(this, arguments); };
  XMLHttpRequest.prototype.send = function (body) { ${pattern}.test(this.heldAs) ? held.push(() => send.call(this, body)) : send.call(this, body); };
  window.heldWrites = () => held.length;
  window.letGo = () => { XMLHttpRequest.prototype.send = send; XMLHttpRequest.prototype.open = open; held.splice(0).forEach(go => go()); };
})()`);

test('a save that is answered after the editor was left leaves the next form as it is, and says what was saved', { timeout: 240000 }, async () => {
  await beAda();
  await openEditor('#/event/new');
  await typeInto('Title', 'Left behind');
  await holdWrites('/^POST .*api\\/events/');
  await saveForm();
  await page.wait('window.heldWrites() === 1', 'the save on its way');
  await page.evaluate(`location.hash = '#/events'`);
  await page.wait(`document.body.innerText.includes('Leave without saving')`, 'the question');
  await page.click('button', 'Leave');
  await page.wait(`location.hash.startsWith('#/events') && !document.querySelector('#event-form')`, 'the events list');
  await openEditor('#/event/new');
  await typeInto('Title', 'Typed meanwhile');
  await page.evaluate('window.letGo()');
  await page.wait(`document.body.innerText.includes('“Left behind” is saved.')`, 'what was saved');
  assert.equal(await page.evaluate('location.hash'), '#/event/new', 'the person stays');
  assert.equal(await page.evaluate(`(${fieldOf('Title')}).value`), 'Typed meanwhile');
  await page.evaluate(`location.hash = '#/events'`);
  await page.wait(`document.body.innerText.includes('Leave without saving')`, 'the new form is still unsaved');
  await page.click('button', 'Leave');
  await page.wait(`location.hash.startsWith('#/events') && !document.querySelector('#event-form')`, 'the events list again');
  assert.equal(await countTitled('Left behind'), 1);
  forgetEditorErrors();
});

test('a sign-out that fails says that the person is still signed in, and the page stays', { timeout: 120000 }, async () => {
  await beAda();
  await page.send('Network.enable');
  await page.send('Network.setBlockedURLs', { urls: ['*/auth/logout*'] });
  await page.click('button', 'Sign out');
  await page.wait(`document.body.innerText.includes('You are still signed in.')`, 'the reason');
  assert.ok(await page.evaluate('!document.querySelector("#auth-email")'), 'the page stays');
  await page.send('Network.setBlockedURLs', { urls: [] });
  page.errors.splice(0); // the blocked address
  await page.click('button', 'Sign out');
  await page.wait('!!document.querySelector("#auth-email")', 'the sign-in form');
});

// N9 rest: the location is free text with the sites as suggestions, a guest may be an outside
// address, a weekly all-day event is saved through the form, and the event page offers Edit for it.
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
const allDaySwitch = `document.querySelector('#event-form [role=switch]')`;
const switchOn = `((s) => s && (s.type === 'checkbox' ? s.checked : s.getAttribute('aria-checked') === 'true'))(${allDaySwitch})`;

test('N9 a weekly all-day event with a suggested location and an outside guest is saved through the form, then edited', { timeout: 240000 }, async () => {
  await beAda();
  await openEditor('#/event/new');
  await typeInto('Title', 'N9 Weekly review');
  await page.evaluate(`${allDaySwitch}.click()`);
  await page.wait(`${switchOn} && !(${fieldOf('Start time')})`, 'all day on, the times hidden');
  // The location: typing shows the sites; a suggestion is picked, and free text stays possible.
  const where = await page.evaluate(`(${fieldOf('Location')})?.id`);
  assert.ok(where, 'the location field');
  await page.click(`[id="${where}"]`);
  await page.send('Input.insertText', { text: 'Oslo' });
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes('Oslo head office'))`, 'the site as a suggestion');
  // The option also shows the address, so it is picked by keyboard (the first hit).
  await page.key('ArrowDown');
  await page.key('Enter');
  await page.wait(`(${fieldOf('Location')}).value === 'Oslo head office'`, 'the picked site in the field');
  // An outside address is a guest as typed.
  const guests = await page.evaluate(`(${fieldOf('Guests')})?.id`);
  await page.click(`[id="${guests}"]`);
  await page.send('Input.insertText', { text: 'dana@partner.example' });
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => /dana@partner\\.example/.test(o.textContent) && /Create|Opprett/.test(o.textContent))`, 'the row that adds the address');
  await page.key('Enter');
  await page.key('Escape');
  await page.wait(`document.querySelector('#event-form').innerText.includes('dana@partner.example')`, 'the address is a chip');
  await chooseWeekly();
  await saveForm();
  await page.wait(onEventPage('N9 Weekly review'), 'the event page after the save');
  const [cal, id] = (await page.evaluate('location.hash')).replace(/^#\/event\//, '').split(/[?]/)[0].split('/').map(decodeURIComponent);
  const editShape = () => page.evaluate(`fetch('api/events/${encodeURIComponent(cal)}/${encodeURIComponent(id)}/edit').then(r => r.json())`);
  const stored = await editShape();
  assert.equal(stored.allDay, true, 'stored all-day');
  assert.match(stored.rrule, /FREQ=WEEKLY/, 'stored weekly');
  assert.equal(stored.location, 'Oslo head office');
  assert.ok(stored.guests.some(g => g.email === 'dana@partner.example'), 'the outside guest is invited');
  // All-day Edit: the page offers Edit, the form opens with dates only and the rule, and saves.
  await page.wait('!!document.querySelector("#event-edit")', 'Edit on the page of an all-day event');
  await page.evaluate('document.querySelector("#event-edit").click()');
  await page.wait(`!!document.querySelector('#event-form') && (${fieldOf('Title')})?.value === 'N9 Weekly review'`, 'the stored event in the form');
  assert.equal(await page.evaluate(switchOn), true, 'All day is on');
  assert.equal(await page.evaluate(`!!(${fieldOf('Start time')})`), false, 'no times');
  assert.equal(await page.evaluate(`(${fieldOf('Location')}).value`), 'Oslo head office', 'the location in its field');
  await typeInto('Title', 'N9 Weekly review (edited)');
  await saveForm();
  await page.wait(onEventPage('N9 Weekly review (edited)'), 'saved after the edit');
  const edited = await editShape();
  assert.equal(edited.allDay, true);
  assert.equal(edited.rrule, stored.rrule, 'the rule is kept');
  assert.equal(edited.from, stored.from);
  assert.equal(edited.version, stored.version + 1);
  assert.deepEqual(problems(/./).filter(e => !/api\/events/.test(e.url || '')), []);
  forgetEditorErrors();
});

// First parts of C9 and C10: the language and the mode chosen in the user menu are kept on
// the server and in localStorage, so a reload and a new sign-in have them.
async function chooseFromUserMenu(name) {
  await page.click('#user-menu-trigger');
  await page.wait('!!document.querySelector("[role=menuitemradio]")', 'the user menu');
  await page.click('[role=menuitemradio]', name);
  await page.wait('!document.querySelector("[role=menuitemradio]")', 'the menu closes');
}

async function checkedInUserMenu() {
  await page.click('#user-menu-trigger');
  await page.wait('!!document.querySelector("[role=menuitemradio]")', 'the user menu');
  const checked = await page.evaluate(`[...document.querySelectorAll('[role=menuitemradio][aria-checked="true"]')].map(e => e.textContent.trim())`);
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=menuitemradio]")', 'the menu closes');
  return checked;
}

test('C9 and C10 first parts: Norwegian and dark survive a reload and a new sign-in', { timeout: 180000 }, async () => {
  forgetEditorErrors(); // also when an editor case above stopped before its own cleanup
  await open(`${app.url}/`);
  await page.wait(signedInSelector, 'the calendar');
  await chooseFromUserMenu('Norsk bokmål');
  await page.wait('(localStorage.getItem("northstar.preferences") || "").includes("nb")', 'the language kept');
  await chooseFromUserMenu('Mørkt');
  await page.wait('(localStorage.getItem("northstar.preferences") || "").includes("dark")', 'the mode kept');
  const kept = await page.evaluate('JSON.parse(localStorage.getItem("northstar.preferences"))');
  assert.equal(kept.locale, 'nb');
  assert.equal(kept.mode, 'dark');
  // The save to the server is a request of its own: wait until it has landed before reloading.
  await page.wait("(window.__seen = fetch('api/session').then(r => r.json()).then(s => { window.__mode = s.preferences.mode; window.__locale = s.preferences.locale; }), true) && window.__mode === 'dark' && window.__locale === 'nb'", 'the preferences saved on the server');
  const session = await page.evaluate(`fetch('api/session').then(r => r.json())`);
  assert.equal(session.preferences.locale, 'nb');
  assert.equal(session.preferences.mode, 'dark');
  assert.ok(session.permissions.includes('calendar.read'));

  await open(`${app.url}/`);
  await page.wait(signedInSelector, 'the calendar after a reload');
  await expectChoices();

  // A new sign-in on a browser that kept nothing locally: the server's choices apply.
  await page.evaluate('localStorage.removeItem("northstar.preferences")');
  await page.click('button', 'Logg ut');
  await page.wait('!!document.querySelector("#auth-email")', 'the sign-in form');
  await page.click('button', 'Ada Lovelace (ada@example.com)');
  await page.wait(signedInSelector, 'the calendar after a new sign-in');
  await page.wait(`document.querySelector('#user-menu-trigger') !== null`);
  await expectChoices();
  // Signing out while the page still loads leaves requests in flight whose 401 is not an error of the page; any other error fails.
  assert.deepEqual(problems(/./), []);
});

// The session answer is applied a moment after the page shows: look again until the menu
// holds the kept choices.
async function expectChoices() {
  let seen = [];
  for (let attempt = 0; attempt < 10; attempt++) {
    seen = (await checkedInUserMenu()).filter(t => t !== 'Normal');
    if (seen.join() === 'Norsk bokmål,Mørkt') return;
    await new Promise(resolve => setTimeout(resolve, 500));
  }
  assert.deepEqual(seen, ['Norsk bokmål', 'Mørkt']);
}
