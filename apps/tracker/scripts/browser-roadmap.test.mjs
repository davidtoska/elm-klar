// Tracker browser cases for the roadmap and its schedule (E1): JE1, the due date in place, and the `g r` key.
// One server and one browser for the file.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, problems } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/health').catch(() => {});
  page = await browser({ waitMs: 40000 });
}, { timeout: 560000 });

after(async () => {
  const within = (work, ms) => Promise.race([work, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const expectedRefusals = /status of 40[13]|Failed to load resource/;
const rowOf = key => `Array.from(document.querySelectorAll('[role=row]')).find(r => r.innerText.includes(${JSON.stringify(key + ' ·')}))`;
const rowText = key => page.evaluate(`(${rowOf(key)})?.innerText.replace(/\\s+/g, ' ')`);

async function press(key, code, modifiers = 0) {
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key, ...(modifiers ? {} : key === 'Enter' ? { text: '\r' } : { text: key }), windowsVirtualKeyCode: code, modifiers });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key, windowsVirtualKeyCode: code, modifiers });
}

test('JE1 roadmap: outlooks of the seeded epics, progress equals the children, and the schedule shows the epic as a span', { timeout: 300000 }, async () => {
  await signIn(page, server.url, people.vera);
  const cookie = await apiSignIn(server.url, people.vera);
  const road = (await api(server.url, cookie, 'GET', '/api/projects/WEB/roadmap')).body.items;
  await goto(page, server.url + '/projects/WEB/roadmap');
  await page.wait(`!!(${rowOf('WEB-7')})`, 'the first epic');
  assert.match(await rowText('WEB-7'), /At risk .*days late/);
  assert.match(await rowText('WEB-10'), /Stalled/);
  const early = road.find(e => e.slip !== null && e.slip < 0);
  assert.match(await rowText(early.key), /On track .*days early/);

  // The sums of the epic equal its children in the issue list.
  const search = road.find(e => e.key === 'WEB-10');
  const kids = (await api(server.url, cookie, 'GET', '/api/issues?pageSize=100&parent=WEB-10')).body;
  assert.equal(kids.total, search.childCount);
  assert.equal(kids.items.reduce((n, i) => n + i.estimate, 0), search.points);
  assert.equal(kids.items.filter(i => i.statusCategory === 'done').reduce((n, i) => n + i.estimate, 0), search.donePoints);
  assert.match(await rowText('WEB-10'), new RegExp(`${search.donePoints} of ${search.points}`));

  // Open the row: the children are listed.
  await page.evaluate(`(${rowOf('WEB-10')}).querySelector('button').setAttribute('data-expand', 'now')`);
  await page.click('[data-expand="now"]');
  for (const kid of kids.items) await see(page, kid.key + ' ·');
  await see(page, `Show all ${kids.total} issues`);
  // A viewer reads the due date but cannot edit it.
  assert.equal(await page.evaluate(`Array.from((${rowOf('WEB-7')}).querySelectorAll('button:not([aria-disabled=true])')).filter(b => /Due WEB-7/.test(b.getAttribute('aria-label') || b.innerText)).length`), 0);

  // The schedule: the same epic as a span, opened in a drawer.
  await page.evaluate(`Array.from(document.querySelectorAll('main button, main label, main [role=radio]')).find(e => e.textContent.trim() === 'Schedule').setAttribute('data-to', 'schedule')`);
  await page.click('[data-to="schedule"]');
  await page.wait('location.pathname === "/projects/WEB/roadmap/schedule"', 'the schedule address');
  const span = `Array.from(document.querySelectorAll('[id^="schedule-grid"] button')).find(b => b.innerText.includes('WEB-10 Faster search'))`;
  await page.wait(`!!(${span})`, 'the span of WEB-10');
  await page.wait(`Array.from(document.querySelectorAll('[id^="schedule-grid"] button')).some(b => /WEB Sprint/.test(b.innerText))`, 'a sprint period');
  await page.evaluate(`(${span}).setAttribute('data-span', 'now')`);
  await page.click('[data-span="now"]');
  await page.wait('!!document.querySelector("[role=dialog]")', 'the drawer');
  assert.match(await page.evaluate('document.querySelector("[role=dialog]").innerText'), /WEB-10 · Faster search[\s\S]*15 January 2027|WEB-10 · Faster search[\s\S]*Stalled/);
  await page.click('#schedule-open');
  await page.wait('location.pathname === "/issues/WEB-10"', 'the epic');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('E1 due date in place: a member moves it, the quarter and the slip follow, and the schedule pages by month', { timeout: 300000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.mia);
  await goto(page, server.url + '/');
  await page.wait('!!document.querySelector("h1")', 'a heading');
  await page.evaluate('document.activeElement && document.activeElement.blur()');
  await press('g', 71);
  await press('r', 82);
  await page.wait('location.pathname === "/projects/WEB/roadmap"', 'g r');
  await page.wait(`!!(${rowOf('WEB-7')})`, 'the first epic');
  const before = await rowText('WEB-7');
  await page.evaluate(`Array.from((${rowOf('WEB-7')}).querySelectorAll('button')).find(b => /2026/.test(b.innerText)).setAttribute('data-due', 'now')`);
  await page.click('[data-due="now"]');
  const input = '(() => { const e = document.activeElement; return e && e.tagName === "INPUT" && /^roadmap-due-/.test(e.id); })()';
  await page.wait(input, 'the date field with the focus');
  await press('a', 65, 2);
  await page.send('Input.insertText', { text: '2028-05-15' });
  await press('Enter', 13);
  await page.wait(`(() => { const r = ${rowOf('WEB-7')}; return !!r && /early/.test(r.innerText); })()`, 'the new slip');
  assert.notEqual(await rowText('WEB-7'), before);
  await see(page, 'Q2 2028');
  assert.match(await rowText('WEB-7'), /On track/);
  const cookie = await apiSignIn(server.url, people.mia);
  assert.equal((await api(server.url, cookie, 'GET', '/api/projects/WEB/roadmap')).body.items.find(e => e.key === 'WEB-7').dueDate, '2028-05-15');

  await goto(page, server.url + '/projects/WEB/roadmap/schedule');
  const title = 'document.querySelector("#schedule-today").parentElement.innerText';
  await page.wait('!!document.querySelector("#schedule-today")', 'the toolbar');
  const first = await page.evaluate(title);
  await page.click('#schedule-next');
  await page.wait(`${title} !== ${JSON.stringify(first)}`, 'the next month');
  await page.click('#schedule-today');
  await page.wait(`${title} === ${JSON.stringify(first)}`, 'this month again');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('E1 roadmap: a failed load has its retry, and a customer is refused', { timeout: 300000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.mia);
  await page.send('Network.enable');
  await page.send('Network.setBlockedURLs', { urls: ['*/api/projects/WEB/roadmap'] });
  await goto(page, server.url + '/projects/WEB/roadmap');
  await see(page, 'Try again');
  await page.send('Network.setBlockedURLs', { urls: [] });
  await page.evaluate(`Array.from(document.querySelectorAll('button')).find(b => /try again/i.test(b.textContent)).setAttribute('data-retry', 'now')`);
  await page.click('[data-retry="now"]');
  await page.wait(`!!(${rowOf('WEB-7')})`, 'the epics after the retry');
  const guest = await apiSignIn(server.url, people.gus);
  assert.equal((await api(server.url, guest, 'GET', '/api/projects/SUP/roadmap')).status, 403);
  assert.deepEqual(problems(page, /status of 40[13]|Failed to load resource|ERR_BLOCKED_BY_CLIENT/), []);
});
