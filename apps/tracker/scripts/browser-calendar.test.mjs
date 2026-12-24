// Tracker browser cases for the calendar over the projects (E9): the page shows what the API gives, asks
// again for another month and for chosen projects, and opens the record of a span.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, problems } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 40000 });
}, { timeout: 560000 });

after(async () => {
  const within = (work, ms) => Promise.race([work, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const spans = text => `Array.from(document.querySelectorAll('[id^="calendar-grid"] button')).filter(b => b.innerText.includes(${JSON.stringify(text)}))`;
async function tap(find, what) {
  await page.wait(`!!(${find})`, what);
  await page.evaluate(`document.querySelectorAll('[data-tap]').forEach(e => e.removeAttribute('data-tap')); (${find}).setAttribute('data-tap', '')`);
  await page.click('[data-tap]');
}
async function key(k, code) {
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: k, text: k, windowsVirtualKeyCode: code });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: k, windowsVirtualKeyCode: code });
}

test('E9 calendar: g k opens it, projects narrow it, another month asks again, a release opens', { timeout: 300000 }, async () => {
  const lead = await apiSignIn(server.url, people.ivar);
  const web = (await api(server.url, lead, 'GET', '/api/projects/WEB')).body;
  const made = await api(server.url, lead, 'POST', '/api/releases', { projectId: web.project?.id ?? web.id, name: 'web 7.7', targetDate: '2027-02-10', notes: '' });
  assert.equal(made.status, 201, JSON.stringify(made.body));

  await signIn(page, server.url, people.mia);
  await goto(page, server.url + '/activity');
  await page.wait('document.activeElement !== document.body || !!document.querySelector("main h1")', 'the page');
  await key('g', 71);
  await key('k', 75);
  await page.wait('location.pathname === "/calendar"', 'g k');
  await page.wait(`(${spans('WEB-10')}).length > 0 && (${spans('API-14')}).length > 0`, 'the epics of two projects');

  await page.evaluate(`(() => { const real = XMLHttpRequest.prototype.open; window.asked = []; XMLHttpRequest.prototype.open = function (m, u) { if (u.includes('/calendar')) window.asked.push(u); return real.apply(this, arguments); }; })()`);
  await tap(`document.getElementById('calendar-projects')`, 'the projects');
  await tap(`Array.from(document.querySelectorAll('[role=option]')).find(e => /WEB/.test(e.textContent))`, 'WEB');
  await page.wait(`(${spans('API-14')}).length === 0 && (${spans('WEB-10')}).length > 0`, 'only WEB');
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'Escape', windowsVirtualKeyCode: 27 });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'Escape', windowsVirtualKeyCode: 27 });
  await page.click('#calendar-next');
  await see(page, 'January 2027');
  await page.click('#calendar-next');
  await see(page, 'February 2027');
  await page.wait(`(${spans('web 7.7')}).length === 1`, 'the release on its day');
  const asked = await page.evaluate('window.asked');
  assert.match(asked.at(-1), /from=2027-02-01&to=2027-03-07&projects=WEB$|from=2027-02-01&to=2027-02-28&projects=WEB$/);
  assert.equal(asked.length, 3, 'one request for the project and one for each month: ' + asked.join(' '));

  await tap(`(${spans('web 7.7')})[0]`, 'the release');
  await see(page, '10 February 2027');
  await page.click('#calendar-open');
  await page.wait(`location.pathname === '/releases/${made.body.id}'`, 'the release page');
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('E9 calendar: a customer is refused, by the page and by the API', { timeout: 200000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.gus);
  await goto(page, server.url + '/calendar');
  await see(page, 'report.read');
  const guest = await apiSignIn(server.url, people.gus);
  assert.equal((await api(server.url, guest, 'GET', '/api/calendar?from=2026-12-01&to=2026-12-31')).status, 403);
});
