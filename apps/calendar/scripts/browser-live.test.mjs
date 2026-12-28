// Northstar browser cases of N15c, the page that follows the company. C16: a server with --simulate;
// the bell's count changes without a reload while the focus stays in a field that holds text, and
// the bell button's accessible description holds the count. A move held with the keyboard over two
// polls lands where it is dropped. The bell: open a notification, mark all as read, pause. Own file,
// own servers.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { startApp } from './server.mjs';

let lively;
let quiet;
let page;

before(async () => {
  quiet = await startApp({ prefix: '/calendar-app' });
  page = await browser({ waitMs: 30000 });
  await page.send('Emulation.setTimezoneOverride', { timezoneId: 'Europe/Oslo' });
  await page.setViewport(1280, 900);
});

after(async () => {
  await page?.close();
  await quiet?.close();
  await lively?.close();
});

const problems = () => page.errors.filter(e => !/\/auth\/me/.test(e.url || ''));
const text = 'document.body.innerText';
const pause = ms => new Promise(done => setTimeout(done, ms));
let writes = 0;
const send = (method, path, body) => page.evaluate(`fetch(${JSON.stringify(path)}, { method: '${method}', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'live-test-${++writes}' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
const get = path => page.evaluate(`fetch(${JSON.stringify(path)}).then(r => r.json())`);
async function open(app, email, hash) {
  await page.send('Page.navigate', { url: `${app.url}/` });
  await page.wait('document.readyState === "complete" && location.pathname === "/calendar-app/"', 'the app');
  assert.equal((await send('POST', 'auth/demo', { email })).status, 200);
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/${hash}` });
  await page.wait('!!document.querySelector(\'a[href="#/workplace"]\')', `${email} signed in`);
}
const bell = '[aria-describedby="bell-unread"]';
const count = 'Number((document.getElementById("bell-unread")?.textContent || "0").replace(/\\D/g, "") || 0)';

test('C16: the count on the bell changes by itself while a field keeps its focus and text', async () => {
  lively = await startApp({ prefix: '/calendar-app', args: ['--simulate', '--simulate-interval', '300ms'] });
  await open(lively, 'bob@example.com', 'event/new');
  await page.wait('!!document.querySelector("#event-form")', 'the editor');
  const title = await page.evaluate(`document.getElementById([...document.querySelectorAll('#event-form label')].find(l => /^Title/.test(l.textContent.trim())).htmlFor).id`);
  await page.text(`[id="${title}"]`, 'Half a thought');
  await pause(1000);
  const first = await page.evaluate(count);
  await page.wait(`${count} > ${first}`, 'a higher count without a reload');
  assert.deepEqual(await page.evaluate('[document.activeElement.id, document.activeElement.value]'), [title, 'Half a thought'], 'the field has its focus and text');
  assert.equal(await page.evaluate(`document.querySelector('${bell}').getAttribute('aria-label') || document.querySelector('${bell}').innerText`), 'Notifications');
  assert.match(await page.evaluate('document.getElementById("bell-unread").textContent'), /\d+ new/, 'the description of the button holds the count');
  await checkPage(page);
  assert.deepEqual(problems(), []);
  // The page stops asking before its server goes away.
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.wait('location.href === "about:blank"', 'the page is left');
  await lively.close();
  lively = undefined;
});

test('a move held with the keyboard over two polls lands where it is dropped', async () => {
  await open(quiet, 'ada@example.com', 'week/2027-03-08');
  const made = await send('POST', 'api/events', { title: 'N15c held', start: '2027-03-10T10:00', end: '2027-03-10T10:30', zone: 'Europe/Oslo' });
  assert.equal(made.status, 201);
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${quiet.url}/#/week/2027-03-08` });
  const event = `[...document.querySelectorAll('main [id]')].find(e => /N15c held/.test(e.getAttribute('aria-label') || e.textContent) && e.tabIndex >= -1 && e.getAttribute('role') !== 'grid' && /BUTTON/.test(e.tagName))`;
  await page.wait(`!!(${event})`, 'the meeting in the grid');
  await page.evaluate(`(${event}).focus()`);
  await page.key(' ');
  await page.key('ArrowDown');
  // Two polls with something new in each: others write while the meeting is held.
  for (const n of [1, 2]) {
    await send('POST', 'api/events', { title: `N15c other ${n}`, start: `2027-03-11T1${n}:00`, end: `2027-03-11T1${n}:30`, zone: 'Europe/Oslo' });
    await page.wait(`${text}.includes('N15c other ${n}')`, `poll ${n} shows the other meeting`);
  }
  await page.key('ArrowDown');
  await page.key(' ');
  await page.wait(`fetch('api/events?q=N15c%20held&from=2027-03-08&to=2027-03-14').then(r => r.json()).then(r => r.items.length === 1 && new Date(r.items[0].startMs).toISOString().slice(11, 16) === '10:00')`, 'eleven o\'clock in Oslo: two steps of thirty minutes');
  assert.deepEqual(problems(), []);
});

test('a mark that gets no answer is told, and the inbox shows what the server has', async () => {
  await open(quiet, 'ada@example.com', 'workplace');
  const made = await send('POST', 'api/events', { title: 'Lost mark', start: '2027-03-13T10:00', end: '2027-03-13T10:30', zone: 'Europe/Oslo', guests: [{ email: 'cleo@example.com' }] });
  assert.equal(made.status, 201);
  await open(quiet, 'cleo@example.com', 'events');
  await page.wait(`${count} >= 1`, 'one unread');
  const before = await page.evaluate(count);
  await page.click(bell);
  await page.wait(`${text}.includes('Lost mark')`, 'the notification');
  await page.send('Network.enable');
  await page.send('Network.setBlockedURLs', { urls: ['*/api/notifications/read*'] });
  await page.click('#bell-center button', 'Mark loaded as read');
  await page.wait(`${text}.includes('It is not certain that the notifications were changed')`, 'the reason');
  assert.equal(await page.evaluate(count), before, 'the server has them unread');
  await page.send('Network.setBlockedURLs', { urls: [] });
  page.errors.splice(0); // the blocked address
});

test('the bell opens a notification, marks all as read and pauses; in Norwegian on a phone', async () => {
  await open(quiet, 'ada@example.com', 'workplace');
  for (const n of [1, 2]) {
    const made = await send('POST', 'api/events', { title: `N15c invites ${n}`, start: `2027-03-1${n}T10:00`, end: `2027-03-1${n}T10:30`, zone: 'Europe/Oslo', guests: [{ email: 'cleo@example.com' }] });
    assert.equal(made.status, 201);
  }
  await open(quiet, 'cleo@example.com', 'events');
  await page.wait(`${count} >= 2`, 'two unread');
  await page.click(bell);
  await page.wait(`${text}.includes('N15c invites 2') && ${text}.includes('Ada Lovelace invites you.')`, 'the sentences');
  await checkPage(page);
  const before = await page.evaluate(count);
  await page.click('#bell-center button', 'N15c invites 2');
  await page.wait(`location.hash.startsWith('#/event/ada%40example.com/') && ${text}.includes('N15c invites 2')`, 'the meeting');
  await page.wait(`${count} === ${before - 1}`, 'one less');

  await page.click('#live-toggle');
  await page.wait('document.querySelector("#live-toggle").innerText.trim() === "Paused" && document.querySelector("#live-toggle").getAttribute("aria-pressed") === "false"', 'paused');
  await page.click('#live-toggle');
  await page.wait('document.querySelector("#live-toggle").innerText.trim() === "Live"', 'live again');

  assert.equal((await send('PUT', 'api/preferences', { locale: 'nb' })).status, 200);
  await page.setViewport(390, 844);
  await open(quiet, 'cleo@example.com', 'events');
  await page.wait(`document.querySelector('${bell}')?.getAttribute('aria-label') === 'Varsler' && ${count} > 0`, 'in Norwegian');
  await page.click(bell);
  await page.wait(`${text}.includes('Ada Lovelace inviterer deg.')`, 'the sentence');
  assert.ok(await page.evaluate(`(() => { const r = document.querySelector('#bell-center').getBoundingClientRect(); return r.left >= 0 && r.right <= innerWidth; })()`), 'the panel is inside the window');
  await checkPage(page);
  await page.evaluate(`[...document.querySelectorAll('#bell-center button')].find(b => /lest/i.test(b.innerText) && !b.closest('li, article')).click()`);
  await page.wait(`${count} === 0`, 'all read');
  assert.equal((await get('api/changes')).unread, 0);
  assert.deepEqual(problems(), []);
});
