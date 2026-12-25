// Campus browser case J16 (S26, absence follow-up): the queue lists Yusuf Farah with "Limit exceeded";
// "Contacted" with a note selects the next item; the note is on his Notes tab. One server and one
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

test('J16 follow-up: the queue, Contacted with a note, the note on the Notes tab', { timeout: 120000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const queue = (await api(server.url, marte, 'GET', '/api/followups')).body.items;
  const yusuf = queue.find((f) => f.student === 'Yusuf Farah' && f.reason === 'limitExceeded');
  assert.ok(yusuf, 'Yusuf Farah has a limitExceeded follow-up');

  await signIn(page, server.url, people.marte, '/attendance/follow-up');
  await see(page, 'Absence follow-up');
  await see(page, 'Yusuf Farah');
  await see(page, 'Limit exceeded');
  assert.deepEqual(await checkPage(page), []);

  await see(page, 'Undocumented absence per course');
  await page.click('#followups-note textarea, textarea#followups-note');
  await page.send('Input.insertText', { text: 'J16 called Omar Farah.' });
  await page.click('#followups-contacted');
  await see(page, 'Follow-up saved');

  const notes = (await api(server.url, marte, 'GET', `/api/students/${yusuf.studentId}/notes`)).body.items;
  assert.ok(notes.some((n) => n.category === 'contact' && n.body === 'J16 called Omar Farah.'));
  const after = (await api(server.url, marte, 'GET', `/api/followups/${yusuf.id}`)).body.followup;
  assert.equal(after.status, 'contacted');

  await signIn(page, server.url, people.marte, `/students/${yusuf.studentId}`);
  await page.click('[role=tab]', 'Notes');
  await see(page, 'J16 called Omar Farah.');
  assert.deepEqual(problems(page, expected), []);
});

test('campus-2-21, 2-22 and 2-23: a typed note survives another row, "Contacted" marks the row, and the focus stays in the queue', { timeout: 150000 }, async () => {
  const typed = 'Not sent yet.';
  const rows = (id) => `[...document.querySelectorAll('#${id} li button[aria-controls]')]`;
  const pick = async (id, index) => {
    await page.evaluate(`${rows(id)}.forEach((o) => o.removeAttribute('data-row')), ${rows(id)}[${index}].setAttribute('data-row', '')`);
    await page.click('[data-row]');
    await page.wait(`${rows(id)}[${index}].getAttribute('aria-current') === 'true'`, 'the row to be chosen');
  };
  const note = (id) => page.evaluate(`document.querySelector('textarea#${id}, #${id} textarea').value`);

  await signIn(page, server.url, people.marte, '/attendance/follow-up');
  await page.wait(`${rows('followups-queue')}.length > 2`, 'the queue');
  assert.match(await page.evaluate('document.querySelector("#followups-queue").innerText'), /Contacted/, 'the row of J16 says that the guardians are contacted');
  await pick('followups-queue', 1);
  await page.click('#followups-note textarea, textarea#followups-note');
  await page.send('Input.insertText', { text: typed });
  await pick('followups-queue', 2);
  assert.equal(await note('followups-note'), '', 'the next student starts with an empty note');
  await pick('followups-queue', 1);
  assert.equal(await note('followups-note'), typed);

  await signIn(page, server.url, people.marte, '/grades/approvals');
  await page.wait(`${rows('approvals-queue')}.length > 1`, 'the sections to approve');
  const before = await page.evaluate(`${rows('approvals-queue')}.length`);
  await pick('approvals-queue', 0);
  await page.click('#approvals-note textarea, textarea#approvals-note');
  await page.send('Input.insertText', { text: typed });
  await pick('approvals-queue', 1);
  await pick('approvals-queue', 0);
  assert.equal(await note('approvals-note'), typed);
  await page.click('#approvals-approve');
  await page.wait(`${rows('approvals-queue')}.length === ${before - 1}`, 'the approved section to leave the queue');
  await page.wait('!!document.activeElement.closest("#approvals-queue")', 'the focus in the queue');
  assert.deepEqual(problems(page, expected), []);
});
