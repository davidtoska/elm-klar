import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, see, api, sessionCookie, signIn, checkPage, problems, frames } from './server.mjs';

// Goals (S19b): the employee adds a goal, edits a title in place and updates the progress with a
// note that appears in the history; the manager sees the goals on the record and beside the
// review form; a peer gets 404.
let server;
let page;
const users = {
  employee: { email: 'employee@people.example', password: 'people-employee-1' },
  manager: { email: 'manager@people.example', password: 'people-manager-1' },
  payroll: { email: 'payroll@people.example', password: 'people-payroll-1' },
};
const allowed = /status of (401|403|404|409|422)/;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  await page.navigate(server.url + '/');
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const cookieOf = who => sessionCookie(server.url, users[who].email, users[who].password);
const goalsOf = async who => (await api(server.url, await cookieOf(who), 'GET', '/api/goals?employee=20')).body.items;
const looks = async () => { assert.deepEqual(await checkPage(page), []); assert.deepEqual(problems(page, allowed), []); };

async function signOutAndIn(who) {
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-out") || document.querySelector("#sign-in")', 'the shell or the sign-in page');
  if (await page.evaluate('!!document.querySelector("#sign-out")')) {
    await page.click('#sign-out');
    await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  }
  await signIn(page, server.url, users[who], 'Home');
}

async function openGoals() {
  await page.click('nav a[href="/reviews"]');
  const tab = `[...document.querySelectorAll('[role=tab]')].find(t => t.textContent.startsWith('My goals'))`;
  await page.wait(tab, 'the tab');
  await page.click('#' + await page.evaluate(`${tab}.id`));
  await page.wait('document.querySelector("[id^=goal-update-]")', 'the goals');
}

test('an employee adds a goal, edits a title in place and updates the progress with a note', { timeout: 180000 }, async () => {
  await signOutAndIn('employee');
  await openGoals();
  await looks();
  // New goal: the server's messages stand at the fields, then it is in the table.
  await page.click('#new-goal');
  await page.wait('document.querySelector("#goal-new-title")', 'the dialog');
  await page.click('#goal-new-save');
  await see(page, 'The title is 1 to 120 characters.');
  await see(page, 'Choose a due date.');
  await page.wait('document.activeElement?.id === "goal-new-title"', 'the focus on the first field that is wrong');
  await page.text('#goal-new-title', 'Speak at one conference');
  const due = await page.evaluate(`(document.querySelector('input#goal-due') ?? document.querySelector('[id^=goal-due] input') ?? document.querySelector('input[id^=goal-due]')).id`);
  await page.click('#' + due);
  await page.send('Input.insertText', { text: '2026-12-01' });
  await page.key('Tab');
  await frames(page);
  await looks();
  await page.click('#goal-new-save');
  await page.wait('!document.querySelector("#goal-new-title")', 'the dialog to close');
  await page.wait(`document.body.innerText.includes('Speak at one conference')`, 'the new goal in the table');
  const made = (await goalsOf('employee')).find(g => g.title === 'Speak at one conference');
  assert.deepEqual([made.progress, made.status, made.dueDate], [0, 'open', '2026-12-01']);
  // The title, in place.
  const text = `[...document.querySelectorAll('button')].find(b => b.textContent.includes('Speak at one conference') && !b.id.startsWith('goal-update-'))`;
  await page.evaluate(`${text}.click()`);
  await page.wait(`document.querySelector('#goal-title-${made.id}')?.tagName === 'INPUT'`, 'the editor');
  await page.text(`#goal-title-${made.id}`, 'Speak at two conferences');
  await page.key('Enter');
  await page.wait(`document.body.innerText.includes('Speak at two conferences')`, 'the new title');
  for (let i = 0; i < 40 && !(await goalsOf('employee')).some(g => g.title === 'Speak at two conferences'); i++) await frames(page);
  assert.ok((await goalsOf('employee')).some(g => g.title === 'Speak at two conferences'), 'the title is saved');
  // The progress with a note, by keyboard on the slider.
  await page.click(`#goal-update-${made.id}`);
  await page.wait('document.querySelector("#goal-save")', 'the drawer');
  await see(page, 'No updates yet.');
  await page.evaluate(`document.querySelector('#goal-progress').focus()`);
  for (let i = 0; i < 6; i++) await page.key('ArrowRight');
  await page.text('#goal-note', 'One proposal is accepted');
  await looks();
  await page.click('#goal-save');
  await page.wait(`document.querySelector('#goal-history')?.innerText.includes('One proposal is accepted')`, 'the update in the history');
  assert.match(await page.evaluate(`document.querySelector('#goal-history').innerText`), /30 %, In progress[^]*Maja Lunde|Maja Lunde[^]*30 %, In progress/);
  await looks();
  const after = (await goalsOf('employee')).find(g => g.id === made.id);
  assert.deepEqual([after.progress, after.updates.length, after.updates[0].note], [30, 1, 'One proposal is accepted']);
  await page.key('Escape');
  await page.wait('!document.querySelector("#goal-save")', 'the drawer to close');
});

test('the manager sees them on the record and beside the review form; payroll gets 404', { timeout: 180000 }, async () => {
  await signOutAndIn('manager');
  await page.navigate(server.url + '/people/20/reviews');
  await page.wait('document.querySelector("[id^=goal-update-]")', 'the goals on the record');
  await see(page, 'Speak at two conferences');
  await looks();
  const mine = (await api(server.url, await cookieOf('manager'), 'GET', '/api/reviews/mine')).body;
  const form = mine.toWrite.find(f => f.employeeId === 20 || f.employeeName === 'Maja Lunde') ?? mine.toWrite[0];
  await page.navigate(server.url + '/reviews/forms/' + form.id);
  await page.wait('document.querySelector("#review-goals")', 'the goals beside the form');
  await looks();
  const stranger = await api(server.url, await cookieOf('payroll'), 'GET', '/api/goals?employee=20');
  assert.equal(stranger.status, 404);
});
