// Northstar browser cases of N13a: the people directory as a list (C4, C12, C15) and a person's page:
// the week without titles, "Meet with", and working hours that only the person changes.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { startApp } from './server.mjs';

let app;
let page;
const maya = 'employee0002@example.test';
const gro = 'employee5000@example.test';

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
const send = (method, path, body) => page.evaluate(`fetch(${JSON.stringify(path)}, { method: '${method}', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'people-test-${++writes}' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
const get = path => page.evaluate(`fetch(${JSON.stringify(path)}).then(r => r.json())`);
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
const heading = 'document.querySelector("main h1")?.textContent';
const rows = 'document.querySelectorAll("table[aria-label=People] tbody tr")';
const firstName = 'document.querySelector("table[aria-label=People] tbody td a")?.textContent';
const matches = '(document.querySelector("main")?.innerText || "").replace(/,/g, "")';
const person = email => `people/${encodeURIComponent(email)}`;

test('C4 people list: search, sort, filter, page 2, reload; the count is the server\'s', { timeout: 150000 }, async () => {
  await open('bob@example.com', 'people');
  await page.wait(`${rows}.length === 25 && !!${firstName}`, 'the first page');
  const total = (await get('api/people')).total;
  assert.ok(total > 25);
  assert.ok(await page.evaluate(`${matches}.includes('${total} match')`), `${total} on the screen`);
  await checkPage(page, 'the people list');

  await page.text('#people-search', 'berg');
  const found = await get('api/people?q=berg');
  await page.wait(`location.hash.includes('search=berg') && ${matches}.includes('${found.total} match')`, 'the hits');
  await page.click('#people-sort-name');
  await page.wait(`/sort=/.test(location.hash) && ${firstName} === ${JSON.stringify((await get('api/people?q=berg&sort=name')).items[0].name)}`, 'by name');
  await page.click('#people-sort-name');
  const last = (await get('api/people?q=berg&sort=name&dir=desc')).items[0].name;
  await page.wait(`${firstName} === ${JSON.stringify(last)}`, 'by name, from the end');
  await page.click('button[aria-label="Next page"]');
  const second = (await get('api/people?q=berg&sort=name&dir=desc&page=2')).items[0].name;
  await page.wait(`location.hash.includes('page=2') && ${firstName} === ${JSON.stringify(second)}`, 'page 2');
  await page.evaluate('location.reload()');
  await page.wait(`${firstName} === ${JSON.stringify(second)} && document.querySelector('#people-search').value === 'berg'`, 'the same after a reload');

  // A filter through the bar: site is New York.
  await load('people');
  await page.wait(`${rows}.length === 25 && !!${firstName}`, 'everybody');
  await page.click('main button', 'Add filter');
  const choose = async (id, text) => {
    await page.click(id);
    await page.wait(`[...document.querySelectorAll('[role="option"]')].some(e => e.textContent.trim() === ${JSON.stringify(text)})`, `the choice ${text}`);
    await page.click('[role="option"]', text);
  };
  await choose('#people-filters-draft-n1-field', 'Site');
  await choose('#people-filters-draft-n1-v0', 'New York');
  await page.click('#people-filters-popup button', 'Add');
  const there = (await get('api/people?site=newyork')).total;
  await page.wait(`${matches}.includes('${there} match')`, `${there} in New York`);
  await page.evaluate('location.reload()');
  await page.wait(`${matches}.includes('${there} match')`, 'the filter is in the address');
  assert.deepEqual(problems(), []);
});

test('no hits and offline; the CSV follows the search, and an employee has none', { timeout: 90000 }, async () => {
  await load('people');
  await page.wait(`${rows}.length === 25 && !!${firstName}`, 'the list');
  await page.text('#people-search', 'nobody-has-this-name');
  await page.wait('document.querySelector("main").innerText.includes("No people match")', 'the empty state');
  await page.click('main button', 'Clear search and filters');
  await page.text('#people-search', 'maya okafor');
  await page.wait(`${firstName} === 'Maya Okafor'`, 'Maya');
  await page.click('#people-export');
  await page.wait('!!document.querySelector(\'a[download="people.csv"]\')', 'the file');
  const csv = decodeURIComponent((await page.evaluate('document.querySelector(\'a[download="people.csv"]\').href')).split(',').slice(1).join(','));
  assert.match(csv, /Name,Email/);
  assert.equal(csv.trim().split('\n').length, 1 + (await get('api/people?q=maya%20okafor')).total, 'the rows on the screen');

  problems();
  await page.send('Network.enable');
  await page.send('Network.setBlockedURLs', { urls: ['*/api/people?*'] });
  await page.text('#people-search', 'maya');
  await page.wait('/try again/i.test(document.querySelector("main").innerText)', 'the failure with a retry');
  await page.send('Network.setBlockedURLs', { urls: [] });
  await page.click('main button', 'Try again');
  await page.wait(`${firstName} && !/try again/i.test(document.querySelector("main").innerText)`, 'the rows again');
  problems(); // the blocked requests

  await open('cleo@example.com', 'people');
  await page.wait(`${rows}.length === 25`, 'an employee reads the directory');
  assert.equal(await page.evaluate('!!document.querySelector("#people-export")'), false, 'but takes no file');
  assert.equal(await page.evaluate("fetch('api/people/export.csv').then(r => r.status)"), 403);
  problems(); // the 403 asked for here
});

test('a person: their clock, a week without titles, Meet with', { timeout: 90000 }, async () => {
  await open('cleo@example.com', 'people?search=okafor');
  await page.wait(`${firstName} === 'Maya Okafor'`, 'Maya in the list');
  await page.click('table[aria-label=People] tbody td a');
  await page.wait(`location.hash === '#/${person(maya)}' && ${heading} === 'Maya Okafor'`, 'her page');
  assert.match(await page.evaluate('document.querySelector("#person-time").innerText'), /America\/New_York\. 6\sh behind you/);
  assert.equal(await page.evaluate('!!document.querySelector("#hours-form")'), false, 'her hours are hers');
  await page.wait('[...document.querySelectorAll("dt")].some(e => e.textContent === "Monday")', 'to read');

  await page.click('#person-meet');
  await page.wait('!!document.querySelector("#event-form") && document.querySelector("#event-form").innerText.includes("Maya Okafor")', 'the editor with her as guest');

  // A meeting of Bob's that Cleo may not read, in a week of its own.
  await open('bob@example.com', 'dashboard');
  const made = await send('POST', 'api/events', { calendarId: 'primary', title: 'Secret of Bob', allDay: false, start: '2027-03-10T15:00', end: '2027-03-10T16:00', zone: 'Europe/Oslo', guests: [], rooms: [], rrule: '', location: '', description: '', visibility: 'default' });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  await open('cleo@example.com', person('bob@example.com'));
  await page.wait('!!document.querySelector("#person-next")', 'the week');
  for (let i = 0; i < 20; i++) {
    if (await page.evaluate('document.querySelector("#person-next").parentElement.innerText.includes("2027-03-08")')) break;
    await page.click('#person-next');
    await new Promise(r => setTimeout(r, 120));
  }
  await page.wait('/Busy[\\s\\S]*15:00.16:00/.test(document.querySelector("main").innerText)', 'taken time');
  assert.equal(await page.evaluate('document.querySelector("main").innerHTML.includes("Secret of Bob")'), false, 'no title');
  await checkPage(page, 'a person');
  assert.deepEqual(problems(), []);
});

test('own working hours: a rule of the server at its field, saved, seen by others, and a change elsewhere', { timeout: 120000 }, async () => {
  await open('cleo@example.com', person('cleo@example.com'));
  await page.wait('document.querySelectorAll("#hours-form input").length >= 10', 'five days');
  assert.equal(await page.evaluate('!!document.querySelector("#person-meet")'), false, 'not with herself');
  const inputs = '[...document.querySelectorAll("#hours-form input")].filter(i => /^\\d\\d:\\d\\d$/.test(i.value))';
  const type = async (index, text) => {
    await page.evaluate(`${inputs}[${index}].id = ${inputs}[${index}].id || 'hour-${index}'`);
    const id = await page.evaluate(`${inputs}[${index}].id`);
    await page.text(`#${id}`, text);
    await page.key('Tab');
  };
  const before = (await get(`api/${person('cleo@example.com')}`)).item;
  await type(1, '07:00'); // Monday ends before it starts
  await page.click('#hours-save');
  await page.wait('/after|before/i.test(document.querySelector("#hours-form").innerText) && !!document.querySelector("#hours-form [aria-invalid=true]")', 'the server\'s words at the field');
  problems(); // the 422
  await type(1, '19:30');
  await page.click('#hours-save');
  await page.wait('document.body.innerText.includes("Working hours saved.")', 'saved');
  const saved = (await get(`api/${person('cleo@example.com')}`)).item;
  assert.equal(saved.version, before.version + 1);
  assert.equal(saved.workingHours[0].to, '19:30');
  const status = await get('api/freebusy?people=cleo@example.com&from=2027-05-03T18:30&to=2027-05-03T19:00&zone=Europe/Oslo');
  assert.equal(status.items[0].status, 'free', 'and free/busy knows');

  // Another window saves first: what is typed stays, and the saved hours are one press away.
  await type(1, '18:00');
  const other = await send('PATCH', `api/${person('cleo@example.com')}/working-hours`, { version: saved.version, hours: [{ weekday: 2, from: '10:00', to: '24:00' }] });
  assert.equal(other.status, 200);
  await page.click('#hours-save');
  await page.wait('!!document.querySelector("#hours-elsewhere")', 'the change elsewhere');
  assert.equal(await page.evaluate(`${inputs}[1].value`), '18:00', 'the typed time is there');
  problems(); // the 409

  // Leaving asks first.
  await page.click('a[href="#/events"]');
  await page.wait('!!document.querySelector("#leave-dialog-stay")', 'the question');
  await page.click('#leave-dialog-stay');
  await page.wait('!document.querySelector("[role=dialog]:not([hidden]), dialog[open]") && !!document.querySelector("#hours-elsewhere")', 'still here');
  await page.click('#hours-show-saved');
  await page.wait(`${inputs}.length === 2 && ${inputs}[0].value === '10:00' && ${inputs}[1].value === '00:00' && document.activeElement?.closest('#hours-form') && document.activeElement.getAttribute('role') === 'combobox'`, 'the saved hours, and the focus goes on in the form');
  await page.click('#hours-form button', 'Add hours');
  await page.wait('document.querySelectorAll("#hours-form [aria-label^=Remove]").length === 2', 'a second row');
  await page.click('#hours-form [aria-label^=Remove]');
  await page.wait('document.querySelectorAll("#hours-form [aria-label^=Remove]").length === 1', 'removed');
  assert.deepEqual(problems(), []);
});

test('the other roles: Evan and Gro change their own hours only; days away open from the page; Norwegian on a phone', { timeout: 120000 }, async () => {
  for (const email of ['evan@example.com', gro, 'ada@example.com']) {
    await open(email, person('bob@example.com'));
    await page.wait(`${heading} === 'Bob Hansen'`, `${email} reads Bob`);
    assert.equal(await page.evaluate('!!document.querySelector("#hours-form") || !!document.querySelector("#person-away")'), false);
    if (email === 'evan@example.com') assert.equal(await page.evaluate('!!document.querySelector("#person-meet")'), false, 'an auditor invites nobody');
    else await page.wait('!!document.querySelector("#person-meet")', `${email} may invite Bob`);
    const refused = await send('PATCH', `api/${person('bob@example.com')}/working-hours`, { version: 1, hours: [] });
    assert.equal(refused.status, 403);
    await load(person(email));
    await page.wait('!!document.querySelector("#hours-form")', `${email}: the own hours`);
    problems(); // the 403
  }
  await page.wait('!!document.querySelector("#person-away")', 'Ada\'s days away');
  await page.click('#person-away');
  await page.wait('document.querySelector("[role=dialog]")?.innerText.includes("Out of office")', 'the dialog');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]")', 'closed');

  await send('PUT', 'api/preferences', { locale: 'nb', mode: 'light' });
  await page.setViewport(390, 844);
  await load(person('ada@example.com'));
  await page.wait('document.querySelectorAll("#hours-form input").length >= 10 && document.querySelector("#hours-form").innerText.includes("Lagre arbeidstid")', 'the rows in Norwegian too');
  assert.equal(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), true);
  await checkPage(page, 'en person');
  await page.setViewport(1280, 900);
  assert.deepEqual(problems(), []);
});
