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
