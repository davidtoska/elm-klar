// Northstar browser cases of E4. X5: on the team day a meeting is dragged to another time in its own
// column, stays out of another person's column, and a free hour invites its person. Then: who is shown is
// in the address, a team goes eight at a time, what a reader sees, "Show a colleague" on the calendar,
// `g` `t`, and the page in Norwegian on a phone.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { drag, startApp } from './server.mjs';

let app;
let page;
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
  const got = await page.evaluate(`fetch(${JSON.stringify(path)}, { method: ${JSON.stringify(method)}, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'team-${++writes}' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
  assert.equal(got.status, status, JSON.stringify(got.body));
  return got.body;
};
const get = path => page.evaluate(`fetch(${JSON.stringify(path)}).then(r => r.json())`);

async function as(email, hash, ready) {
  await send('POST', 'auth/demo', { email }, 200);
  await open(hash, ready);
}
async function open(hash, ready) {
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/${hash}` });
  await page.wait(ready, `the page ${hash}`);
}
const shows = text => page.wait(`document.body.innerText.includes(${JSON.stringify(text)})`, `the page says ${text}`);
const grid = names => `(t => ${JSON.stringify(names)}.every(n => t.includes(n)))(document.querySelector('#team-grid')?.innerText || '')`;
const event = (id, title) => page.evaluate(`[...document.querySelectorAll('#${id} [aria-label], #${id} button')].map(e => { const r = e.getBoundingClientRect(); return { name: e.getAttribute('aria-label') || e.innerText, x: r.x, y: r.y, width: r.width, height: r.height }; }).filter(e => e.name.includes(${JSON.stringify(title)}) && e.height > 5)`);
// The grid scrolls itself to the morning when the day comes: measure when it stands still.
async function still(title) {
  await page.evaluate(`document.querySelector('#team-grid').scrollIntoView({ block: 'start' })`);
  let last = [];
  for (let same = 0, i = 0; same < 4 && i < 60; i++) {
    await new Promise(r => setTimeout(r, 100));
    const now = await event('team-grid', title);
    const hit = now[0] && await page.evaluate(`(document.elementFromPoint(${now[0].x + now[0].width / 2}, ${now[0].y + 6})?.closest('[aria-label]')?.getAttribute('aria-label') || '').includes(${JSON.stringify(title)})`);
    same = hit && JSON.stringify(now) === JSON.stringify(last) ? same + 1 : 0;
    last = now;
  }
  assert.equal(last.length, 1, `${title} is drawn once: ${JSON.stringify(last)}`);
  return last[0];
}
const lines = () => page.evaluate(`(() => { const at = t => [...document.querySelectorAll('#team-grid *')].find(e => !e.children.length && e.textContent.trim() === t).getBoundingClientRect(); return { hour: at('11:00').y - at('10:00').y }; })()`);
// The middle of a person's column, by the head of it.
const column = name => page.evaluate(`(() => { const r = [...document.querySelectorAll('#team-grid [role=columnheader]')].find(e => e.textContent.includes(${JSON.stringify(name)})).getBoundingClientRect(); return r.x + r.width / 2; })()`);
const two = `team/${day}?people=ada@example.com,bob@example.com`;
const both = grid(['Ada Lovelace (you)', 'Bob Hansen']);

test('X5: a meeting is dragged to another time in its column, not into another, and a free hour invites', { timeout: 240000 }, async () => {
  await send('POST', 'auth/demo', { email: 'ada@example.com' }, 200);
  const made = await send('POST', 'api/events', { title: 'Team day X5', start: `${day}T09:00`, end: `${day}T10:00`, zone: 'Europe/Oslo' }, 201);
  const start = async () => (await get(`api/events/${encodeURIComponent('ada@example.com')}/${made.event.id}`)).occurrence.startMs;
  const nine = await start();
  await as('ada@example.com', two, `${both} && ${grid(['Team day X5'])}`);
  await checkPage(page, 'the team day at 1280');

  let at = await still('Team day X5');
  const { hour } = await lines();
  await drag(page, { x: at.x + at.width / 2, y: at.y + 8 }, { x: await column('Bob Hansen'), y: at.y + 8 }, 12);
  await shows('A meeting stays with its people');
  assert.equal(await start(), nine, 'nothing was saved');

  at = await still('Team day X5');
  await drag(page, { x: at.x + at.width / 2, y: at.y + 8 }, { x: at.x + at.width / 2, y: at.y + 8 + hour * 2 }, 12);
  for (let i = 0; i < 100 && await start() === nine; i++) await new Promise(r => setTimeout(r, 100));
  assert.equal(await start(), nine + 2 * 3600000, 'two hours later on the server');
  await page.wait(`[...document.querySelectorAll('#team-grid [aria-label]')].some(e => /Team day X5.*11:00/s.test(e.getAttribute('aria-label')))`, 'and in the grid');

  // Enter on the meeting opens its page; Back comes back to the same day and people.
  const label = (await still('Team day X5')).name;
  await page.evaluate(`[...document.querySelectorAll('#team-grid [aria-label]')].find(e => e.getAttribute('aria-label') === ${JSON.stringify(label)}).focus()`);
  await page.key('Enter');
  await page.wait('location.hash.startsWith("#/event/")', 'the page of the meeting');
  await page.evaluate('history.back()');
  await page.wait(both, 'the team day again');

  // 07:30 is free for Bob.
  await still('Team day X5');
  const free = await page.evaluate(`[...document.querySelectorAll('#team-grid *')].find(e => !e.children.length && e.textContent.trim() === '10:00').getBoundingClientRect().y`);
  const x = await column('Bob Hansen');
  await drag(page, { x, y: free - hour * 1.4 }, { x, y: free - hour * 1.4 + 2 }, 2);
  await page.wait('location.hash.startsWith("#/event/new?") && !!document.querySelector("#event-form")', 'the editor');
  assert.match(await page.evaluate('decodeURIComponent(location.hash)'), new RegExp(`start=${day}T08:\\d\\d.*guest=bob@example.com`), 'the hour and the person are filled in');
  assert.deepEqual(problems(), []);
});

test('who is shown is in the address; a team goes eight at a time; an unknown team is named', { timeout: 240000 }, async () => {
  await as('ada@example.com', `team/${day}`, grid(['Ada Lovelace (you)', 'Bob Hansen']));
  await shows('The people nearest to you');
  await page.click('#team-people');
  await page.send('Input.insertText', { text: 'Maya' });
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes('Maya Okafor'))`, 'the picker finds Maya');
  await page.evaluate(`[...document.querySelectorAll('[role=option]')].find(o => o.textContent.includes('Maya Okafor')).click()`);
  assert.ok(!(await page.evaluate('location.hash')).includes('people='), 'nothing is read while the list is open');
  await page.key('Escape');
  await page.wait(`location.hash.includes('people=') && ${grid(['Maya Okafor'])} && !${grid(['Bob Hansen'])}`, 'only Maya');
  await page.click('#team-next');
  await page.wait(`location.hash.includes('2027-02-04') && location.hash.includes('people=')`, 'the next day keeps the people');

  // The largest team of the demo has more than eight.
  const groups = (await get('api/people?groups=1&q=0')).groups.sort((a, b) => b.members - a.members);
  assert.ok(groups[0].members > 8, JSON.stringify(groups));
  await open(`team/${day}?people=${encodeURIComponent(groups[0].id)}`, '!!document.querySelector("#team-pages")');
  const first = await get(`api/team-day?date=${day}&zone=Europe/Oslo&people=${encodeURIComponent(groups[0].id)}`);
  assert.equal(first.items.length, 8);
  await page.wait(grid(first.items.map(p => p.name)), 'eight people');
  await page.evaluate(`[...document.querySelectorAll('#team-pages button, #team-pages a')].find(b => /next/i.test(b.getAttribute('aria-label') || b.innerText)).click()`);
  await page.wait(`location.hash.includes('page=2') && !${grid([first.items[0].name])}`, 'the rest of the team');

  await open(`team/${day}?people=team:Nobody`, '!!document.querySelector("#team-retry")');
  await shows('The day could not be fetched');
  assert.deepEqual(problems().filter(e => !/api\/team-day/.test(e.url || e.text || JSON.stringify(e))), []);
  page.errors.length = 0;
});

test('a colleague is laid over the calendar, follows the period, and goes again', { timeout: 180000 }, async () => {
  await as('ada@example.com', `week/${day}`, '!!document.querySelector("#show-colleague")');
  await page.evaluate(`document.querySelector('#show-colleague').scrollIntoView({ block: 'center' })`);
  await page.click('#show-colleague');
  await page.send('Input.insertText', { text: 'Maya' });
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes('Maya Okafor'))`, 'the field finds Maya');
  await page.evaluate(`[...document.querySelectorAll('[role=option]')].find(o => o.textContent.includes('Maya Okafor')).click()`);
  const drawn = `[...document.querySelectorAll('#calendar-grid [aria-label]')].filter(e => e.getAttribute('aria-label').includes('Maya: ')).length`;
  await page.wait(`${drawn} > 0`, 'her hours in the week');
  const asked = () => page.evaluate(`performance.getEntriesByType('resource').filter(r => r.name.includes('overlay=1')).map(r => new URL(r.name).searchParams.get('from')).at(-1)`);
  assert.equal(await asked(), '2027-02-01T00:00');
  await page.evaluate(`[...document.querySelectorAll('span')].find(b => !b.children.length && b.textContent.trim() === 'Month').click()`);
  await page.wait(`performance.getEntriesByType('resource').some(r => r.name.includes('overlay=1') && new URL(r.name).searchParams.get('to') > '2027-03-01')`, 'the month is asked for too');
  // A month of the demo has more than fits in a day ("+14 more"), so what is drawn is read in a week.
  await page.evaluate(`[...document.querySelectorAll('span')].find(b => !b.children.length && b.textContent.trim() === 'Week').click()`);
  await page.wait(`${drawn} > 0`, 'her hours in the week again');
  await page.evaluate(`document.querySelector('#show-colleague').focus()`);
  await page.key('Delete');
  await page.wait(`${drawn} === 0`, 'gone when the field is cleared');
  assert.deepEqual(problems(), []);
});

test('it opens at the working hours each time', { timeout: 90000 }, async () => {
  const top = `(() => { const e = [...document.querySelectorAll('#team-grid, #team-grid *')].find(e => e.scrollHeight > e.clientHeight + 50 && /auto|scroll/.test(getComputedStyle(e).overflowY)); return e ? e.scrollTop : -1; })()`;
  await as('ada@example.com', two, `${both} && ${top} > 100`);
  await page.click('a[href="#/people"]');
  await page.wait('location.hash.startsWith("#/people") && !document.querySelector("#team-grid")', 'another page');
  // Inside the same page load, and at once: what the list of people asked for comes after it was left, and
  // must not write its address over this one.
  await page.evaluate(`location.hash = ${JSON.stringify('#/' + two)}`);
  await page.wait(`${both} && ${top} > 100`, 'the second time');
  assert.deepEqual(problems(), []);
});

test('an answer that comes after a list is left does not lead back to it', { timeout: 90000 }, async () => {
  await as('ada@example.com', two, both);
  // Every answer takes 800 ms longer, so the choices of the list of people come when it is left.
  await page.evaluate('(send => { XMLHttpRequest.prototype.send = function (...a) { setTimeout(() => send.apply(this, a), 800); }; })(XMLHttpRequest.prototype.send)');
  await page.click('a[href="#/people"]');
  await page.wait('location.hash.startsWith("#/people") && !document.querySelector("#team-grid")', 'the list of people');
  await page.evaluate(`location.hash = ${JSON.stringify('#/' + two)}`);
  await page.wait(both, 'the team day');
  await page.evaluate('new Promise(done => setTimeout(done, 3000))');
  assert.match(await page.evaluate('location.hash'), /^#\/team/, 'still the team day');
  assert.equal(await page.evaluate('!!document.querySelector("#team-grid")'), true);
  assert.deepEqual(problems(), []);
});

test('g t opens it; a reader sees hours without names; Norwegian on a phone', { timeout: 180000 }, async () => {
  await send('POST', 'auth/demo', { email: 'ada@example.com' }, 200);
  await send('POST', 'api/events', { title: 'Hidden from Evan', start: `${day}T14:00`, end: `${day}T15:00`, zone: 'Europe/Oslo' }, 201);
  await as('evan@example.com', 'dashboard', '!!document.querySelector("a[href=\\"#/team\\"]")');
  await page.key('g');
  await page.key('t');
  await page.wait('location.hash === "#/team" && !!document.querySelector("#team-grid")', 'the team day');
  await open(two, grid(['Ada Lovelace', 'Bob Hansen']));
  await page.wait(`[...document.querySelectorAll('#team-grid [aria-label]')].some(e => /14:00/.test(e.getAttribute('aria-label')))`, 'the hour is taken');
  assert.equal(await page.evaluate(`document.body.innerText.includes('Hidden from Evan')`), false, 'without its name');
  await send('PUT', 'api/preferences', { locale: 'nb' }, 200);
  await page.setViewport(390, 844);
  await open(two, `${grid(['Ada Lovelace', 'Bob Hansen'])} && document.body.innerText.includes('Teamets dag')`);
  await checkPage(page, 'the team day in Norwegian at 390');
  await send('PUT', 'api/preferences', { locale: 'en' }, 200);
  await page.setViewport(1280, 1000);
  assert.deepEqual(problems(), []);
});
