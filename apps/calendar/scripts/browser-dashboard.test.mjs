// Northstar browser cases of N18a, the dashboard: the tiles of each role, one tile that fails alone
// and comes back, and the numbers behind the links. Own file, own server.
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
let writes = 0;
const send = (method, path, body) => page.evaluate(`fetch(${JSON.stringify(path)}, { method: '${method}', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'dashboard-test-${++writes}' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
const get = path => page.evaluate(`fetch(${JSON.stringify(path)}).then(r => r.json())`);
const heading = 'document.querySelector("main h1")?.textContent';
async function load(hash) {
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/${hash}` });
}
async function open(email, hash) {
  await page.send('Page.navigate', { url: `${app.url}/` });
  await page.wait('document.readyState === "complete" && location.pathname === "/calendar-app/"', 'the app');
  assert.equal((await send('POST', 'auth/demo', { email })).status, 200);
  await load(hash);
  await page.wait('!!document.querySelector(\'a[href="#/workplace"]\')', `${email} signed in`);
}
const number = id => `(document.querySelector('#${id}')?.innerText.match(/^[0-9][0-9.,]*/m) || [])[0]`;

test('each role has its own tiles, with the numbers of the server', { timeout: 120000 }, async () => {
  for (const [email, team, rooms] of [['cleo@example.com', false, false], ['bob@example.com', true, false], ['employee5000@example.test', false, true], ['evan@example.com', false, false], ['ada@example.com', true, true]]) {
    await open(email, 'dashboard');
    await page.wait(`${heading} === 'Dashboard' && ${number('stat-conflicts')} !== undefined && ${number('stat-unanswered')} !== undefined && ${number('stat-focus')} !== undefined && document.querySelectorAll('#dashboard-weeks').length === 1`, `${email}: the own tiles`);
    await page.wait(`${team} === !!document.querySelector('#dashboard-team') && ${rooms} === !!document.querySelector('#stat-requests')`, `${email}: the tiles of the role`);
    if (rooms) {
      await page.wait(`${number('stat-requests')} !== undefined`, 'the requests');
      const queue = await get('api/room-requests');
      assert.equal(await page.evaluate(number('stat-requests')), String(queue.total), 'as many as the queue');
    }
    assert.equal(await page.evaluate(number('stat-unanswered')), String((await get('api/invitations')).waiting), 'as many as the inbox');
    if (email.startsWith('evan')) assert.ok(await page.evaluate(`!document.querySelector('main').innerText.includes('Create an event then')`), 'who may not write is not asked to');
    await checkPage(page);
  }
  assert.equal(await page.evaluate(`fetch('api/dashboard/team-hours').then(r => r.status)`), 200);
  assert.deepEqual(problems(), []);
});

test('a tile that fails is alone in it, and comes back with Try again', { timeout: 90000 }, async () => {
  await open('bob@example.com', 'events');
  await page.wait(`${heading} === 'Events'`, 'another page');
  await page.send('Network.enable');
  await page.send('Network.setBlockedURLs', { urls: ['*/api/dashboard/unanswered*'] });
  await page.key('g');
  await page.key('d');
  await page.wait(`location.hash === '#/dashboard' && ${number('stat-conflicts')} !== undefined && /Try again/.test(document.querySelector('#stat-unanswered')?.innerText || '')`, 'one tile failed');
  await page.wait(`document.querySelectorAll('#dashboard-next a').length === 3 && !!document.querySelector('#dashboard-team')`, 'the others stand');
  assert.equal(await page.evaluate(`[...document.querySelectorAll('main button')].filter(b => /Try again/.test(b.textContent)).length`), 1, 'one failure');
  await page.send('Network.setBlockedURLs', { urls: [] });
  await page.click('#stat-unanswered button', 'Try again');
  await page.wait(`${number('stat-unanswered')} !== undefined`, 'the number');
  assert.deepEqual(problems().filter(e => !/dashboard\/unanswered/.test(e.url || '') && !/ERR_BLOCKED/.test(e.text || '')), []);
});

test('the links: the conflicts of the saved view, the next meeting, a free time, a person of the team and a site', { timeout: 120000 }, async () => {
  await open('ada@example.com', 'dashboard');
  await page.wait(`${number('stat-conflicts')} !== undefined`, 'the conflicts');
  const conflicts = await page.evaluate(number('stat-conflicts'));
  assert.notEqual(conflicts, '0');
  await page.click('#stat-conflicts a, a#stat-conflicts');
  await page.wait(`${heading} === 'Events' && new RegExp('(^|\\\\s)${conflicts} match').test(document.querySelector('main').innerText)`, 'the same number in the events list');
  await load('dashboard');
  await page.wait(`Number(${number('stat-no-room')}) > 1`, 'meetings without a room');
  const without = await page.evaluate(number('stat-no-room'));
  await page.click('#stat-no-room a, a#stat-no-room');
  await page.wait(`${heading} === 'Events' && new RegExp('(^|\\\\s)${without} match').test(document.querySelector('main').innerText)`, 'the list shows those meetings');
  await load('dashboard');
  await page.wait(`!!document.querySelector('#dashboard-next a')`, 'the next meetings');
  await page.click('#dashboard-next a');
  await page.wait(`location.hash.startsWith('#/event/') && ${heading} === 'Event'`, 'the meeting');
  await load('dashboard');
  await page.wait(`!!document.querySelector('#dashboard-free a')`, 'a free time');
  const free = await page.evaluate(`document.querySelector('#dashboard-free').innerText.match(/\\d\\d:\\d\\d/)[0]`);
  await page.click('#dashboard-free a');
  await page.wait(`!!document.querySelector('#event-form') && [...document.querySelectorAll('#event-form input')].some(i => i.value === ${JSON.stringify(free)})`, 'the editor with that time');
  await load('dashboard');
  await page.wait(`!!document.querySelector('#dashboard-sites [role=button], #dashboard-sites button')`, 'the sites');
  await page.evaluate(`document.querySelector('#dashboard-sites').scrollIntoView({ block: 'center' })`);
  await page.click('#dashboard-sites button, #dashboard-sites [role=button]');
  await page.wait(`location.hash.startsWith('#/rooms/board/')`, 'the rooms of the site');
  assert.deepEqual(problems(), []);
});

test('on a phone in Norwegian nothing is cut off', { timeout: 60000 }, async () => {
  await send('PUT', 'api/preferences', { locale: 'nb', mode: 'dark' });
  await page.setViewport(390, 844);
  await load('dashboard');
  await page.wait(`${heading} === 'Dashbord' && ${number('stat-focus')} !== undefined && !!document.querySelector('#dashboard-sites')`, 'the page');
  assert.equal(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), true);
  await checkPage(page);
  await page.setViewport(1280, 900);
  assert.deepEqual(problems(), []);
});
