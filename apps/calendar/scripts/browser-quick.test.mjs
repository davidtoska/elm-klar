// Northstar browser cases of the quick dialog (New event, Edit event): "More options" opens the event
// editor with everything that was filled in, a choice that cannot be used is told, the colour of an event
// is on the grid, and guests are found and shown by name.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp } from './server.mjs';

let app;
let page;
const day = '2027-02-02'; // a Tuesday

before(async () => {
  app = await startApp({ prefix: '/calendar-app' });
  page = await browser({ waitMs: 20000 });
  await page.send('Emulation.setTimezoneOverride', { timezoneId: 'Europe/Oslo' });
  await page.setViewport(1280, 1000);
});

after(async () => {
  await page?.close();
  await app?.close();
});

const problems = () => page.errors.splice(0).filter(e => !/\/auth\/me/.test(e.url || ''));
const get = path => page.evaluate(`fetch(${JSON.stringify(path)}).then(r => r.json())`);
const hash = () => page.evaluate('location.hash');

async function as(email) {
  await page.evaluate(`fetch('auth/demo', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email: ${JSON.stringify(email)} }) }).then(r => r.status)`)
    .catch(() => {});
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/day/${day}` });
  await page.wait('!!document.querySelector("#create-event")', `the calendar of ${email}`);
}

async function newEvent(title) {
  await page.click('#create-event');
  await page.wait('document.activeElement?.id === "event-title"', 'the dialog');
  await page.text('#event-title', title);
  await page.key('Tab');
}

async function choose(field, option) {
  await page.click(field);
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.trim() === ${JSON.stringify(option)})`, option);
  await page.click('[role=option]', option);
}

const guests = field => page.evaluate(`document.querySelector('${field}').innerText.replace(/\\s+/g, ' ')`);
const value = field => page.evaluate(`document.querySelector('#event-editor-${field}')?.value`);
const inEditor = () => page.wait('location.hash.startsWith("#/event/new?") && !!document.querySelector("#event-form")', 'the editor');

async function save(title) {
  await page.evaluate('document.querySelector("#event-form button[type=submit]").click()'); // a toast may lie over the button
  await page.wait(`/^#\\/event\\/(?!new)/.test(location.hash) && document.querySelector('main').innerText.includes(${JSON.stringify(title)})`, 'the page of the event');
  const [, calendar, id] = /^#\/event\/([^/?]+)\/([^/?]+)/.exec(await hash());
  return get(`api/events/${calendar}/${id}/edit`);
}

test('More options keeps the calendar, the colour, the guests, the repetition and the place', { timeout: 240000 }, async () => {
  await page.send('Page.navigate', { url: `${app.url}/` });
  await page.wait('!!document.querySelector("#auth-email")', 'the sign-in page');
  await as('bob@example.com');
  await newEvent('Q1 Shared');
  await choose('#event-calendar', 'Compliance planning');
  await choose('#event-color', 'Tomato');
  await page.text('#event-location', 'Café = nord');
  await page.key('Tab');
  await page.click('[role=dialog] label', 'Weekly');
  // An address that is typed and left is a guest, also without Enter.
  await page.click('#event-guests');
  await page.send('Input.insertText', { text: 'dana@example.com; sam@partner.example' });
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes('sam@partner'))`, 'the row that adds what was typed');
  await page.key('Tab');
  await page.wait(`document.querySelector('#event-guests').innerText.includes('sam@partner.example')`, 'both addresses');
  await page.text('#event-description', 'First & second');
  await page.click('button', 'More options');
  await inEditor();
  await page.wait(`document.querySelector('#event-editor-guests').innerText.includes('Dana Solberg')`, 'the guest by name');
  assert.deepEqual([await value('title'), await value('location'), await value('description'), await value('starts-on')], ['Q1 Shared', 'Café = nord', 'First & second', day]);
  assert.equal(await page.evaluate(`document.querySelector('#event-editor-calendar').innerText.trim()`), 'Compliance planning');
  assert.equal(await page.evaluate(`document.querySelector('#event-editor-color').innerText.trim()`), 'Tomato');
  assert.match(await page.evaluate(`document.querySelector('#event-form').innerText`), /Weekly on Tuesday/);

  const stored = await save('Q1 Shared');
  assert.match(stored.calendarId, /@group\.calendar\.local$/, 'the shared calendar, not that of Bob');
  assert.deepEqual([stored.colorId, stored.rrule, stored.guests.map(g => g.email).sort()], ['11', 'FREQ=WEEKLY;BYDAY=TU', ['dana@example.com', 'sam@partner.example']]);

  // The colour is on the grid.
  await page.evaluate(`location.hash = '#/day/${day}'`);
  const drawn = `[...document.querySelectorAll('[id^=calendar-grid-event-]')].find(e => /Q1 Shared/.test(e.getAttribute('aria-label') || e.textContent))`;
  await page.wait(`!!(${drawn})`, 'the event in the calendar');
  assert.match(await page.evaluate(`(e => [e, e.parentElement, ...e.querySelectorAll('*')].map(x => x.getAttribute('style') || '').join(' ') + ' ' + getComputedStyle(e).backgroundColor)(${drawn})`), /dc2127|220, 33, 39/i);
  assert.deepEqual(problems(), []);
});

test('More options keeps an all-day event on its own dates', { timeout: 240000 }, async () => {
  await as('dana@example.com');
  await newEvent('Q2 Whole');
  await page.click('#event-all-day');
  await page.text('#event-start-day', '2027-02-04');
  await page.key('Tab');
  await page.text('#event-end-day', '2027-02-05');
  await page.key('Tab');
  await page.click('button', 'More options');
  await inEditor();
  assert.deepEqual([await page.evaluate('document.querySelector("#event-editor-all-day").checked'), await value('starts-on'), await value('ends-on')], [true, '2027-02-04', '2027-02-05']);
  const stored = await save('Q2 Whole');
  assert.deepEqual([stored.allDay, stored.from, stored.to, stored.calendarId], [true, '2027-02-04', '2027-02-05', 'dana@example.com']);
  assert.deepEqual(problems(), []);
});

test('a guest who is no address is told by More options and by Save, and nothing is lost', { timeout: 240000 }, async () => {
  await as('cleo@example.com');
  await newEvent('Q3 Told');
  await page.click('#event-guests');
  await page.send('Input.insertText', { text: 'Nobody at all' });
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes('Nobody at all'))`, 'the row that adds what was typed');
  await page.evaluate(`[...document.querySelectorAll('[role=option]')].find(o => o.textContent.includes('Nobody at all')).click()`);
  await page.key('Escape');
  for (const button of ['More options', 'Save']) {
    await page.click('[role=dialog] button', button);
    await page.wait(`document.querySelector('[role=dialog]')?.innerText.includes('“Nobody at all” is not an email address')`, `told by ${button}`);
  }
  assert.ok(!(await hash()).startsWith('#/event/'), 'the dialog is still there');
  assert.equal(await page.evaluate('document.querySelector("#event-title").value'), 'Q3 Told');
  assert.deepEqual(problems(), []);
});

test('Edit event has the guests by name, finds a person by name, and takes a colour away', { timeout: 240000 }, async () => {
  await as('bob@example.com');
  const made = await page.evaluate(`fetch('api/events', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'quick-names' }, body: JSON.stringify({ title: 'Q4 Names', start: '${day}T18:00', end: '${day}T19:00', zone: 'Europe/Oslo', colorId: '10', guests: [{ email: 'employee0002@example.test' }] }) }).then(r => r.json())`);
  await page.send('Page.reload');
  const drawn = `[...document.querySelectorAll('[id^=calendar-grid-event-]')].find(e => /Q4 Names/.test(e.getAttribute('aria-label') || e.textContent))`;
  await page.wait(`!!(${drawn})`, 'the event in the calendar');
  await page.evaluate(`${drawn}.focus()`);
  await page.key('Enter');
  await page.wait(`[...document.querySelectorAll('[role=dialog] button')].some(b => b.textContent.trim() === 'Edit')`, 'the details');
  await page.click('[role=dialog] button', 'Edit');
  await page.wait('!!document.querySelector("#event-guests")', 'the dialog');
  assert.match(await guests('#event-guests'), /Maya Okafor/);
  await page.click('#event-guests');
  await page.send('Input.insertText', { text: 'Cleo' });
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes('Cleo Berg'))`, 'found by name');
  await page.evaluate(`[...document.querySelectorAll('[role=option]')].find(o => o.textContent.includes('Cleo Berg')).click()`);
  await page.key('Escape');
  await page.wait(`document.querySelector('#event-guests').innerText.includes('Cleo Berg')`, 'chosen');
  assert.match(await guests('#event-guests'), /Maya Okafor/, 'the first guest keeps the name');
  await choose('#event-color', 'Calendar color');
  await page.click('[role=dialog] button', 'Save');
  await page.wait('!document.querySelector("#event-guests")', 'saved');
  const stored = await get(`api/events/bob%40example.com/${made.event.id}/edit`);
  assert.deepEqual([stored.guests.map(g => g.email).sort(), stored.colorId], [['cleo@example.com', 'employee0002@example.test'], '']);
  assert.deepEqual(problems(), []);
});
