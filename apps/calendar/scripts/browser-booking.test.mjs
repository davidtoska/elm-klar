// Northstar browser cases of E1 and E2. X1: the wizard makes a booking page; a taken address goes back to
// the first step with its message. X2: a visitor without a session, in New York, books a time that the
// owner sees in Oslo. X3: the link of the booking moves and cancels it. Then: the switch of a page stays
// where it is when the server says no, who may not keep pages, an address nobody has, and the pages in
// Norwegian on a phone.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { startApp, zone } from './server.mjs';

let app;
let page;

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

const expected = /\/auth\/me|api\/public\/|api\/booking-pages/;
const problems = () => page.errors.filter(e => !expected.test(e.url || ''));
let writes = 0;
const send = async (method, path, body, status) => {
  const got = await page.evaluate(`fetch(${JSON.stringify(path)}, { method: ${JSON.stringify(method)}, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'booking-${++writes}' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: r.status === 204 ? null : await r.json() }))`);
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
const shows = text => page.wait(`document.body.innerText.includes(${JSON.stringify(text)})`, `the page says ${text}`);
const value = id => page.evaluate(`document.querySelector('#${id}').value`);
const focused = id => page.wait(`document.activeElement?.id === ${JSON.stringify(id)}`, `the focus is on ${id}`);
async function fill(id, text) {
  await page.click(`#${id}`);
  await page.key('a', 2);
  await page.send('Input.insertText', { text });
  await page.wait(`document.querySelector('#${id}').value === ${JSON.stringify(text)}`, `${id} holds ${text}`);
}
const times = () => page.evaluate(`[...document.querySelectorAll('#book-times button')].map(b => b.innerText.trim())`);
// A day of the calendar by its spoken name.
const pickDay = name => page.evaluate(`(() => { const b = [...document.querySelectorAll('#book-days button')].find(b => (b.getAttribute('aria-label') || '').includes(${JSON.stringify(name)})); b.click(); return b.getAttribute('aria-label'); })()`);

test('X1: the wizard makes a booking page, and a taken address goes back to its field', { timeout: 240000 }, async () => {
  await as('bob@example.com');
  await open('booking-pages', there('#booking-active-bob-intro'));
  await checkPage(page, 'the booking pages at 1280');
  await page.click('#booking-new');
  await page.wait(there('#booking-title'), 'the wizard');

  await page.click('#booking-next');
  await shows('Required');
  await fill('booking-title', '30 min Intro!');
  assert.equal(await value('booking-address'), '30-min-intro', 'the address follows the title');
  await fill('booking-address', 'Bob Intro!');
  await page.click('#booking-next');
  await shows('Use 3 to 40 small letters (a to z), digits and hyphens.');
  assert.ok(await page.evaluate(there('#booking-address')), 'the first step says it');
  await fill('booking-address', 'bob-intro');
  await fill('booking-title', 'Harbour tour');
  assert.equal(await value('booking-address'), 'bob-intro', 'until somebody writes one');
  await fill('booking-where', 'At the gate');
  await page.click('#booking-next');
  await page.wait(there('#booking-form [id*="working-hours"], #booking-form [id*="hours"]'), 'the rows of the week');
  // The row's name ("Row 5, ") is hidden text in the label, so it is read from the label and not from the page's text.
  await page.wait(`[...document.querySelectorAll('#booking-form label')].some(l => l.getClientRects().length && l.textContent.trim().startsWith('Row 5, Day'))`, 'the day of row 5');
  await page.click('#booking-next');
  await page.wait(there('#booking-length'), 'the rules');
  await fill('booking-length', '45');
  await page.key('Tab');
  assert.equal(await value('booking-starts-every'), '45', 'the steps between the times follow the length');
  await page.click('#booking-next');
  await shows('Is this right?');
  await shows('Friday 09:00–15:00');
  await checkPage(page, 'the last step');

  await page.click('#booking-next');
  await shows('This address is taken');
  await page.wait(there('#booking-address'), 'the step of the address');
  await fill('booking-address', 'harbour-tour');
  for (const next of ['#booking-form [id*="hours"]', '#booking-length']) { await page.click('#booking-next'); await page.wait(there(next), next); }
  await page.click('#booking-next');
  await shows('Is this right?');
  await page.click('#booking-next');
  await page.wait(there('#booking-link'), 'the page of the new booking page');
  await shows('Harbour tour is ready; send its link');
  assert.equal(await value('booking-link'), `${app.url}/#/book/harbour-tour`);
  const made = (await get('api/booking-pages?q=harbour')).items[0];
  assert.deepEqual([made.minutes, made.stepMinutes, made.location, made.windows.length, made.active], [45, 45, 'At the gate', 5, true]);
  assert.deepEqual(problems(), []);
});

test('the switch of a page saves at once, and stays put with the reason when the server says no', { timeout: 180000 }, async () => {
  await as('bob@example.com');
  await open('booking-pages', there('#booking-active-supplier-review'));
  const on = () => page.evaluate(`document.querySelector('#booking-active-supplier-review').getAttribute('aria-checked') ?? String(document.querySelector('#booking-active-supplier-review').checked)`);
  const stored = async () => (await get('api/booking-pages?q=supplier')).items[0];
  assert.equal(await on(), 'false');
  await page.click('#booking-active-supplier-review');
  await shows('Supplier review is open for booking');
  assert.equal(await on(), 'true');
  let row = await stored();
  assert.equal(row.active, true);

  // Another window changes the page: the row here is out of date.
  await send('PATCH', `api/booking-pages/${row.id}`, { title: 'Supplier review', description: 'Changed elsewhere', version: row.version }, 200);
  await page.click('#booking-active-supplier-review');
  await page.wait(`document.querySelector('#booking-active-supplier-review').closest('td').innerText.includes('Someone changed this meanwhile')`, 'the reason beside the switch');
  assert.equal(await on(), 'true', 'the switch goes back to what is stored');
  assert.equal((await stored()).active, true);
  // The rows were read again, so the next press goes through.
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'the rows are read');
  await page.click('#booking-active-supplier-review');
  await shows('Supplier review is closed');
  row = await stored();
  assert.equal(row.active, false);
  assert.equal(await on(), 'false');
});

test('a page changed in another window is told once, with the focus, and either version can be kept', { timeout: 180000 }, async () => {
  await as('bob@example.com');
  const row = (await get('api/booking-pages?q=supplier')).items[0];
  await open(`booking-pages/${row.id}/edit`, there('#booking-title'));
  await fill('booking-title', 'Supplier talk');
  const saved = await send('PATCH', `api/booking-pages/${row.id}`, { title: 'Supplier meeting', version: row.version }, 200);
  const save = async () => { for (const next of ['#booking-form [id*="hours"]', '#booking-length']) { await page.click('#booking-next'); await page.wait(there(next), next); } await page.click('#booking-next'); await shows('Is this right?'); await page.click('#booking-next'); };
  await save();
  await focused('booking-elsewhere');
  assert.doesNotMatch(await page.evaluate('document.querySelector("main").innerText'), /1 error|Reload/);
  await page.click('#booking-show-saved');
  await page.wait(`!document.querySelector('#booking-elsewhere')`, 'what is saved');
  await focused('booking-next');
  await page.click('#booking-next');
  await page.wait(there('#booking-link'), 'saved');
  assert.equal((await get('api/booking-pages?q=supplier')).items[0].title, 'Supplier meeting', JSON.stringify(saved).slice(0, 200));
});

let link;
test('X2: a visitor in another zone books a time without a session', { timeout: 240000 }, async () => {
  await send('POST', 'auth/logout', {}, 200).catch(() => {});
  await page.send('Emulation.setTimezoneOverride', { timezoneId: 'America/New_York' });
  try {
    await open('book/bob-intro', there('#book-times button'));
    assert.equal(await page.evaluate(`document.querySelectorAll('h1').length`), 1);
    assert.equal(await page.evaluate(there('nav')), false, 'no shell of the company');
    await shows('America/New_York');
    await checkPage(page, 'the public page at 1280');
    // A day with enough times for what follows; the demo has booked some.
    const all = (await get('api/public/booking/bob-intro/slots?from=2026-12-15&to=2026-12-31&zone=America/New_York')).items;
    const dayOf = ms => new Date(ms).toISOString().slice(0, 10);
    const date = all.map(dayOf).find(d => all.filter(ms => dayOf(ms) === d).length >= 5);
    const free = all.filter(ms => dayOf(ms) === date);
    const day = `${Number(date.slice(8))} December 2026`;
    const weekday = new Date(date).toLocaleDateString('en-GB', { weekday: 'long' });
    await pickDay(day);
    await shows(`Free times on ${weekday} ${day}`);
    const offsetAt = (await zone(app.url, 'America/New_York')).offsetAt;
    const clock = ms => new Date(ms + offsetAt(ms) * 60000).toISOString().slice(11, 16);
    assert.deepEqual(await times(), free.map(clock), 'the times on the clock of New York');

    const ms = free[2];
    await page.click(`#book-at-${ms}`);
    await focused('guest-name');
    await shows(`${weekday} ${day} ${clock(ms)}`);
    await page.click('#book-confirm');
    await shows('Required');
    await fill('guest-name', 'Kari Nordmann');
    await fill('guest-email', 'kari@example.net');
    await page.click('#book-change');
    await focused(`book-at-${ms}`);
    await page.click(`#book-at-${ms}`);
    assert.equal(await value('guest-name'), 'Kari Nordmann', 'what was typed is kept');

    // Somebody else is quicker.
    await send('POST', 'api/public/booking/bob-intro/book', { startMs: ms, name: 'Quick One', email: 'quick@example.net' }, 201);
    await page.click('#book-confirm');
    await page.wait(there('#book-taken'), 'the time was taken');
    await focused('book-taken');
    await page.wait(`${there('#book-times button')} && !${there(`#book-at-${ms}`)}`, 'the times without it');
    await page.click(`#book-at-${free[4]}`);
    await page.wait(there('#book-confirm'), 'the form');
    assert.equal(await value('guest-email'), 'kari@example.net', 'and nothing is typed twice');
    await page.click('#book-confirm');
    await shows('Your time is booked');
    await focused('book-manage');
    link = await value('book-link');
    assert.match(link, /#\/book\/manage\/[0-9a-f]{48}$/);
    await checkPage(page, 'the receipt');

    await as('bob@example.com');
    const week = await get(`api/occurrences?from=${date}&to=${date}&zone=Europe/Oslo`);
    const mine = week.items.filter(o => o.title === '30 min intro: Kari Nordmann');
    assert.equal(mine.length, 1);
    assert.equal(mine[0].startMs, free[4], 'the same moment in the calendar of the owner');
  } finally {
    await page.send('Emulation.setTimezoneOverride', { timezoneId: 'Europe/Oslo' });
  }
  assert.deepEqual(problems(), []);
});

test('X3: the link of the booking moves it and cancels it', { timeout: 240000 }, async () => {
  const token = link.split('/').pop();
  await send('POST', 'auth/logout', {}, 200).catch(() => {});
  await open(`book/manage/${token}`, there('#book-move'));
  await shows('America/New_York');
  await checkPage(page, 'the booking at 1280');
  const before = (await get(`api/public/bookings/${token}`)).item;
  // By the keyboard, twice: the second Enter must not land on "Cancel booking" (calendar-f3-5).
  await page.evaluate(`document.querySelector('#book-move').focus()`);
  await page.key('Enter');
  await focused('book-mover');
  await page.key('Enter');
  await page.wait(there('#book-times button'), 'the other times');
  assert.equal(await page.evaluate(`!!document.querySelector('#book-cancel, [role=alertdialog]')`), false, 'nothing to cancel by accident');
  await page.click('#book-move-stop');
  await focused('book-move');
  assert.equal(await page.evaluate(there('#book-cancel')), true, 'it is back afterwards');
  await page.click('#book-move');
  await page.wait(there('#book-times button'), 'the other times');
  await pickDay('17 December 2026');
  await shows('Free times on Thursday 17 December 2026');
  const id = await page.evaluate(`document.querySelector('#book-times button').id`);
  await page.click(`#${id}`);
  await page.wait(there('#book-move-confirm'), 'the question');
  await page.click('#book-move-confirm');
  await shows('Moved to Thursday 17 December 2026');
  const moved = (await get(`api/public/bookings/${token}`)).item;
  assert.equal(moved.startMs, Number(id.replace('book-at-', '')));
  assert.notEqual(moved.startMs, before.startMs);

  await page.click('#book-cancel');
  await shows('Cancel your booking?');
  await page.key('Escape');
  await focused('book-cancel');
  await page.click('#book-cancel');
  await page.wait(`[...document.querySelectorAll('button')].some(b => b.innerText.trim() === 'Yes, cancel')`, 'the question');
  await page.evaluate(`[...document.querySelectorAll('button')].find(b => b.innerText.trim() === 'Yes, cancel').click()`);
  await shows('This booking is cancelled');
  await focused('book-again');
  assert.equal((await get(`api/public/bookings/${token}`)).item.status, 'cancelled');

  await as('bob@example.com');
  const pages = await get('api/booking-pages?q=intro');
  const page1 = pages.items.find(p => p.slug === 'bob-intro');
  await open(`booking-pages/${page1.id}`, there('#booking-history'));
  await shows('Kari Nordmann cancelled');
  await shows('Kari Nordmann moved to');
  assert.deepEqual(problems(), []);
});

test('who may not keep booking pages, a page that cannot be deleted, and an address nobody has', { timeout: 180000 }, async () => {
  await as('bob@example.com');
  const intro = (await get('api/booking-pages')).items.find(p => p.slug === 'bob-intro');
  await open(`booking-pages/${intro.id}`, there('#booking-delete'));
  await page.click('#booking-delete');
  await page.wait(`[...document.querySelectorAll('button')].some(b => b.innerText.trim() === 'Delete the page')`, 'the question');
  await page.evaluate(`[...document.querySelectorAll('button')].find(b => b.innerText.trim() === 'Delete the page').click()`);
  await page.wait(`(document.querySelector('[role=alertdialog], [role=dialog]')?.innerText || '').includes('coming')`, 'the reason in the dialog');

  const config = await get('config.json');
  for (const user of config.demo) {
    await as(user.email);
    const session = await get('api/session');
    if (session.permissions.includes('booking.manage')) continue;
    await open('booking-pages', `document.body.innerText.includes('It needs the permission "Manage own booking pages".')`);
    assert.equal(await page.evaluate(there('nav a[href="#/booking-pages"]')), false, 'not in the navigation either');
  }
  await open('book/nobody-here', `document.querySelectorAll('h1').length === 1`);
  await shows('This booking page is not open');
  await open('book/manage/wrong', `document.querySelectorAll('h1').length === 1`);
  await shows('This booking page is not open');
});

test('the pages in Norwegian on a phone', { timeout: 180000 }, async () => {
  await as('bob@example.com');
  const before = (await get('api/session')).preferences;
  await send('PUT', 'api/preferences', { ...before, locale: 'nb' }, 200);
  await page.setViewport(390, 844);
  try {
    const intro = (await get('api/booking-pages')).items.find(p => p.slug === 'bob-intro');
    for (const [hash, ready, text] of [
      ['booking-pages', there('#booking-active-bob-intro'), 'Bestillingssider'],
      [`booking-pages/${intro.id}`, there('#booking-history'), 'Kommende bestillinger'],
      [`booking-pages/${intro.id}/edit`, there('#booking-title'), 'Tider du tilbyr'],
      ['book/bob-intro', there('#book-times button'), 'Ledige tider'],
    ]) {
      await open(hash, ready);
      await shows(text);
      await checkPage(page, `${hash} at 390`);
    }
  } finally {
    await send('PUT', 'api/preferences', before, 200);
    await page.setViewport(1280, 1000);
  }
  assert.deepEqual(problems(), []);
});
