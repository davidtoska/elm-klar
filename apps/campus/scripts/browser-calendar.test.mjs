// Campus browser case J20 (S32, the term calendar): a future day is marked "no school", the question
// names the lessons, the API cancels them and the timetable says so; unmarking puts them back. One server
// and one browser for the file.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, checkPage, problems, englishBrowser } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  await englishBrowser(page);
});

after(async () => {
  await page?.close();
  await server?.close();
});

const expected = /status of 40[1349]|status of 422|Failed to load resource/;
const day = '2026-12-17';
const lessonsOf = async (cookie) => (await api(server.url, cookie, 'GET', `/api/timetable?from=${day}&to=${day}`)).body.lessons;
const eventsOf = async (cookie) => (await api(server.url, cookie, 'GET', '/api/calendar?from=2026-12-01&to=2026-12-31')).body.events;
const settled = () => page.wait('!!document.querySelector("#term-calendar") && !document.querySelector("[aria-busy=true]")', 'the calendar');
const formGone = () => page.wait('!document.querySelector("#event-form")', 'the dialog to close');
const openEvent = async (id) => {
  await page.click(`[id="term-calendar-event-${id}"]`);
  await page.wait('!!document.querySelector("#event-form")', 'the form of the event');
};

test('campus-2-1, 2-13 and 2-14: the school settings mark each refused field in its opened section, and ask before typed values are lost', { timeout: 180000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  const school = async () => (await api(server.url, astrid, 'GET', '/api/school')).body;
  const before = await school();
  const invalid = (id) => page.wait(`document.querySelector('[id="${id}"]')?.getAttribute('aria-invalid') === 'true'`, `${id} to be marked`);
  const openSection = async (name) => {
    const button = `[...document.querySelectorAll('button[aria-expanded]')].find((b) => b.innerText.includes(${JSON.stringify(name)}))`;
    await page.wait(`!!${button}`, `the section ${name}`);
    if (!(await page.evaluate(`${button}.getAttribute('aria-expanded') === 'true'`))) await page.click('button[aria-expanded]', name);
    await page.wait(`${button}.getAttribute('aria-expanded') === 'true' && document.getAnimations().every((a) => a.playState !== 'running')`, `the section ${name} to open`);
  };
  await signIn(page, server.url, people.astrid, '/admin/school');
  await page.wait('!!document.querySelector("#school-save")', 'the settings');
  await openSection('Grade bands');
  await page.text('#band-5', '95');
  await openSection('Absence rules and portal');
  await page.text('#rule-limit', 'abc');
  // closed again: the refusal has to open the section of the field
  await page.click('button[aria-expanded]', 'Grade bands');
  await page.click('#school-save');
  await invalid('band-5');
  await openSection('Grade bands');
  await see(page, 'Must be lower than the limit of mark 6');
  await invalid('rule-limit');
  assert.deepEqual((await school()).bands, before.bands, 'nothing was saved');
  assert.deepEqual(await checkPage(page), []);

  // the menu asks before the typed values go; Stay keeps them
  await page.click('nav a', 'Rooms');
  await see(page, 'Leave without saving?');
  await page.click('button', 'Stay');
  assert.equal(await page.evaluate('document.querySelector("#band-5").value'), '95');

  // corrected: the marks go and the settings are saved
  const original = String(before.bands.find((b) => b.mark === '5').minBp / 100);
  await page.text('#band-5', original);
  await page.text('#rule-limit', '12');
  await page.click('#school-save');
  await see(page, 'Settings saved');
  assert.equal((await school()).absenceLimitBp, 1200);
  await page.click('nav a', 'Rooms');
  await page.wait('location.pathname === "/rooms"', 'no question once everything is saved');
  assert.deepEqual(problems(page, expected), []);
});

test('J20 a day is marked no school: the confirm names the lessons, they are cancelled, and unmarking restores them', { timeout: 240000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const before = await lessonsOf(marte);
  const live = before.filter(l => l.status !== 'cancelled');
  assert.ok(live.length > 3);

  await signIn(page, server.url, people.marte, '/calendar');
  await settled();
  assert.deepEqual(await checkPage(page), []);
  await page.click('#event-new');
  await page.wait('!!document.querySelector("#event-form")', 'the form');
  await page.click('#event-save');
  await page.wait(`document.querySelector('#event-title').getAttribute('aria-invalid') === 'true'`, 'the title to be asked for');
  await page.text('#event-title', 'Planning day');
  await page.text('#event-period-from', day);
  await page.key('Tab');
  await page.text('#event-period-to', day);
  await page.key('Tab');
  await page.click('#event-noschool');
  await page.wait('!document.querySelector("#event-starts")', 'the times to go');
  assert.deepEqual(await checkPage(page), []);
  await page.click('#event-save');
  await see(page, `${live.length} lessons will be cancelled.`);
  await page.click('button', 'Cancel');
  assert.equal((await lessonsOf(marte)).filter(l => l.status === 'cancelled').length, before.length - live.length, 'nothing happens before the answer');
  await page.wait('!document.body.innerText.includes("lessons will be cancelled")', 'the question to go');
  await page.click('#event-save');
  await see(page, `${live.length} lessons will be cancelled.`);
  await page.click('button', 'Save and change the lessons');
  await formGone();
  await page.wait('document.querySelector("#term-calendar").innerText.includes("Planning day")', 'the event in the month');
  assert.ok((await lessonsOf(marte)).every(l => l.status === 'cancelled'));

  await goto(page, `${server.url}/timetable?date=${day}`);
  await see(page, 'No school');

  await goto(page, server.url + '/calendar');
  await settled();
  const event = (await eventsOf(marte)).find(e => e.title === 'Planning day');
  await openEvent(event.id);
  await page.click('#event-noschool');
  await page.click('#event-save');
  await see(page, `${live.length} lessons will be put back.`);
  await page.click('button', 'Save and change the lessons');
  await formGone();
  const after = await lessonsOf(marte);
  assert.deepEqual(after.map(l => [l.id, l.status]), before.map(l => [l.id, l.status]), 'every lesson is as it was');
  assert.deepEqual(problems(page, expected), []);
});

test('J20 a day with registers is refused in the form, an event moves by the keys, a lost race shows both, and it is deleted', { timeout: 240000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const made = await api(server.url, marte, 'POST', '/api/calendar', { title: 'Concert', kind: 'event', fromDate: '2026-12-15', toDate: '2026-12-15', startsMin: 1080, endsMin: 1200, noSchool: false, audience: 'all', description: '' });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const id = made.body.event.id;
  await signIn(page, server.url, people.marte, '/calendar');
  await settled();
  await see(page, '18:00 Concert');

  // Space, Right, Enter: the form opens with the next day, and nothing is saved before Save
  await page.evaluate(`document.getElementById('term-calendar-event-${id}').focus()`);
  await page.key(' ');
  await page.key('ArrowRight');
  await page.key('Enter');
  await page.wait(`document.querySelector('#event-period-from')?.value === '2026-12-16'`, 'the new day in the form');
  assert.equal((await eventsOf(marte)).find(e => e.id === id).fromDate, '2026-12-15');

  // somebody else changes the title meanwhile
  await page.text('#event-title', 'Winter concert');
  const other = await api(server.url, marte, 'PUT', `/api/calendar/${id}`, { version: 1, title: 'School concert', kind: 'event', fromDate: '2026-12-15', toDate: '2026-12-15', startsMin: 1080, endsMin: 1200, noSchool: false, audience: 'all', description: '' });
  assert.equal(other.status, 200, JSON.stringify(other.body));
  await page.click('#event-save');
  await see(page, 'Someone else changed this event');
  await see(page, 'School concert');
  assert.equal(await page.evaluate(`document.querySelector('#event-title').value`), 'Winter concert');
  await page.click('#event-cancel');
  await formGone();

  // a day that has registers cannot be closed: the reason with the count stands in the form
  const taken = (await api(server.url, marte, 'GET', '/api/timetable?from=2026-12-07&to=2026-12-11')).body.lessons.filter(l => l.registerStatus === 'taken');
  assert.ok(taken.length > 0, 'the seed has registers last week');
  const closed = taken[0].date;
  const count = taken.filter(l => l.date === closed).length;
  await goto(page, server.url + '/calendar');
  await settled();
  await openEvent(id);
  await page.text('#event-period-from', closed);
  await page.key('Tab');
  await page.text('#event-period-to', closed);
  await page.key('Tab');
  await page.click('#event-noschool');
  await page.click('#event-save');
  await see(page, `${count} lessons on these days have a register`);
  await page.click('#event-remove');
  await see(page, 'No lessons change.');
  await page.click('button', 'Delete event');
  await formGone();
  assert.ok(!(await eventsOf(marte)).some(e => e.id === id));
  assert.deepEqual(problems(page, expected), []);
});

test('campus-f2-2: after Cancel the live region no longer says where a moved event went', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.astrid, '/calendar');
  await settled();
  const id = await page.evaluate('[...document.querySelectorAll("[id^=term-calendar-event-]")].find((e) => /Christmas holiday/.test(e.innerText + e.getAttribute("aria-label"))).id');
  const said = '[...document.querySelectorAll("#term-calendar [aria-live], #term-calendar [role=status]")].some((e) => e.textContent.includes("Moved to"))';
  await page.evaluate(`document.getElementById(${JSON.stringify(id)}).focus()`);
  await page.key(' ');
  await page.key('ArrowLeft');
  await page.key('Enter');
  await page.wait('!!document.querySelector("#event-form")', 'the form of the event');
  await page.click('#event-dialog button', 'Cancel');
  await formGone();
  await page.wait(`!(${said})`, 'the text of the move to go');
  await page.wait(`document.activeElement?.id === ${JSON.stringify(id)}`, 'the focus on the event');
  assert.deepEqual(problems(page, expected), []);
});

test('J20 roles, a phone and Norwegian: a teacher reads an event and changes nothing, a guardian has no calendar', { timeout: 180000 }, async () => {
  await signIn(page, server.url, people.ingrid, '/calendar');
  await settled();
  assert.equal(await page.evaluate('!!document.querySelector("#event-new")'), false);
  await page.click('[id^="term-calendar-event-"]');
  await page.wait('/Everyone/.test(document.querySelector("#event-dialog")?.innerText || "")', 'the facts of the event');
  assert.equal(await page.evaluate('!!document.querySelector("#event-form")'), false);
  assert.deepEqual(await checkPage(page), []);
  await signIn(page, server.url, people.kari, '/calendar');
  await see(page, 'No access');

  await page.setViewport(390, 844, { mobile: true });
  try {
    const marte = await apiSignIn(server.url, people.marte);
    assert.equal((await api(server.url, marte, 'PUT', '/api/preferences', { locale: 'nb', mode: 'light', density: 'normal' })).status, 200);
    await signIn(page, server.url, people.marte, '/calendar');
    await settled();
    await see(page, 'Desember 2026');
    assert.deepEqual(await checkPage(page), []);
    await page.click('#event-new');
    await see(page, 'Skolefri: timene disse dagene avlyses');
    assert.deepEqual(await checkPage(page), []);
  } finally {
    await page.resetViewport();
  }
  assert.deepEqual(problems(page, expected), []);
});
