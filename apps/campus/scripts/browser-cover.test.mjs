// Campus browser case J17 (S27, cover planning): record an absence for Ingrid today in the drawer; her
// lessons are listed; assign the first free teacher; the API has the substitute. One server and one
// browser for the file.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, signIn, checkPage, problems, englishBrowser } from './server.mjs';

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

const expected = /status of 40[149]|status of 422|Failed to load resource/;
const choose = async (selector, label) => { await page.click(selector); await page.click('[role=option]', label); };

test('J17 cover: record an absence for Ingrid, her lessons are listed, assign the first free teacher', { timeout: 150000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const before = (await api(server.url, marte, 'GET', '/api/cover?date=2026-12-14')).body;
  assert.equal(before.uncovered, 1, 'the seed leaves one lesson without cover');

  await signIn(page, server.url, people.marte, '/timetable/cover');
  await see(page, 'Teachers away');
  assert.deepEqual(await checkPage(page), []);

  await page.click('#cover-record');
  await page.wait('!!document.querySelector("#cover-form")', 'the absence form');
  await choose('#absence-teacher', 'Ingrid Solberg');
  await choose('#absence-reason', 'Illness');
  await page.click('#cover-save');
  await page.wait('!document.querySelector("#cover-form")', 'the drawer to close');
  await see(page, 'Ingrid Solberg');

  const after = (await api(server.url, marte, 'GET', '/api/cover?date=2026-12-14')).body;
  const hers = after.lessons.filter((l) => l.teacher === 'Ingrid Solberg' && !l.covered && l.free.length > 0);
  assert.ok(hers.length > 0, 'Ingrid has lessons today that can be covered');
  const lesson = hers[0];
  await page.wait(`!!document.querySelector("#cover-assign-${lesson.lessonId}")`, 'the Assign button of her lesson');
  await page.click(`#cover-pick-${lesson.lessonId}`);
  await page.click('[role=option]');
  await page.click(`#cover-assign-${lesson.lessonId}`);
  await see(page, 'Cover assigned');

  const lessons = (await api(server.url, marte, 'GET', '/api/cover?date=2026-12-14')).body.lessons;
  const done = lessons.find((l) => l.lessonId === lesson.lessonId);
  assert.equal(done.substitute, lesson.free[0].name);
  assert.equal(done.covered, true);
  assert.deepEqual(problems(page, expected), []);
});
