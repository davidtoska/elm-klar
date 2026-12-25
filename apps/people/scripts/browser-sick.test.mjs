import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, see, gone, api, sessionCookie, signIn, checkPage, problems, frames } from './server.mjs';

// Sick leave follow-up (S28), on Wednesday 10 June 2026: an open sick leave with a grade, a
// manager who registers for a report and closes it, and the follow-up task in the Inbox.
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

const dateInput = label => `(() => { const l = [...document.querySelectorAll('label')].find(x => x.textContent.trim().startsWith(${JSON.stringify(label)})); return l && (l.control || document.getElementById(l.htmlFor)); })()`;

async function setDate(label, iso) {
  await page.wait(dateInput(label), label);
  await page.click('#' + await page.evaluate(`${dateInput(label)}.id`));
  await page.evaluate(`${dateInput(label)}.select()`);
  await page.send('Input.insertText', { text: iso });
  await page.key('Tab');
  await frames(page);
}

const requestId = async () => {
  await page.wait('/^\\/leave\\/requests\\/\\d+$/.test(location.pathname)', 'the request page');
  return Number((await page.evaluate('location.pathname')).split('/').at(-1));
};

test('a person reports half sick without a last day, and the page says which day it is', { timeout: 180000 }, async () => {
  await signOutAndIn('employee');
  await page.click('nav a[href="/leave"]');
  await page.click('#register-sick');
  await page.wait('document.querySelector("#send-absence")', 'the form');
  await looks();
  // Without a first day the form says so and sends nothing.
  await page.click('#send-absence');
  await page.wait('document.querySelector("[aria-invalid=true]")', 'the missing first day');
  await setDate('First day of absence', '2026-06-08');
  await see(page, '3 working days');
  await page.text('input[inputmode]', '50');
  await page.key('Tab');
  await see(page, '1.5 working days');
  await see(page, 'The absence runs until');
  await page.click('#send-absence');
  const id = await requestId();
  await see(page, 'no last day yet');
  await see(page, 'Day 3 of 16');
  await see(page, '50 %');
  await looks();
  const stored = (await api(server.url, await cookieOf('employee'), 'GET', `/api/leave/requests/${id}`)).body.request;
  assert.deepEqual([stored.open, stored.gradePercent, stored.amountC, stored.status], [true, 50, 150, 'approved']);
  // Back at work: yesterday is proposed; a day before the first one is refused at the field.
  await page.click('#back-at-work');
  await setDate('Last day of absence', '2026-06-01');
  await page.click('#return-save');
  await see(page, 'The last day cannot be before the first day.');
  await setDate('Last day of absence', '2026-06-09');
  await page.click('#return-save');
  await gone(page, 'no last day yet');
  await page.wait('!document.querySelector("#back-at-work")', 'the button to go');
  const closed = (await api(server.url, await cookieOf('employee'), 'GET', `/api/leave/requests/${id}`)).body.request;
  assert.deepEqual([closed.open, closed.endDate, closed.amountC], [false, '2026-06-09', 100]);
  await looks();
});

test('a manager registers an open sick leave for a report from the record and closes it', { timeout: 180000 }, async () => {
  await signOutAndIn('manager');
  await page.navigate(server.url + '/people/20/leave');
  await page.click('#register-absence');
  await see(page, 'For Maja Lunde');
  await setDate('First day of absence', '2026-06-10');
  await see(page, '1 working day');
  await looks();
  await page.click('#send-absence');
  const id = await requestId();
  await see(page, 'Registered by');
  await see(page, 'Day 1 of 16');
  // The record offers the running absence, and the matrix has the day.
  await page.navigate(server.url + '/people/20/leave');
  await page.wait('document.querySelector("#open-spell")', 'the link to the running absence');
  await looks();
  await page.click('#open-spell');
  assert.equal(await requestId(), id);
  await page.click('#back-at-work');
  await page.click('#return-save');
  await gone(page, 'no last day yet');
  const days = (await api(server.url, await cookieOf('manager'), 'GET', '/api/leave/calendar?from=2026-06-01&to=2026-06-30')).body;
  const mine = JSON.stringify(days).match(new RegExp(`\\{[^{}]*"requestId":${id}[^{}]*\\}|\\{[^{}]*"id":${id}[^{}]*\\}`))?.[0] ?? '';
  assert.match(mine, /2026-06-10/);
  assert.doesNotMatch(mine, /2026-06-11/);
  // The person was told.
  const told = (await api(server.url, await cookieOf('employee'), 'GET', '/api/notifications')).body.items.map(n => n.kind);
  assert.ok(told.includes('leave.registered') && told.includes('leave.returned'), told.join());
});

test('the follow-up plan of a long sick leave waits in the manager\'s Inbox', { timeout: 180000 }, async () => {
  await signOutAndIn('manager');
  await page.click('nav a[href="/inbox"]');
  const line = `[...document.querySelectorAll('[role=option], li button, button')].find(e => e.textContent.includes('Follow-up plan'))`;
  await page.wait(line, 'the follow-up in the queue');
  await page.evaluate(`${line}.click()`);
  await see(page, 'Make a follow-up plan with the person within four weeks');
  await looks();
  // The keys fit the line: a marks it as done, there is no Reject, and u brings it back.
  const hints = await page.evaluate('document.querySelector("#inbox-queue").innerText');
  assert.ok(hints.includes('Mark as done') && !/Reject|Approve/.test(hints), hints);
  const ofPlan = async () => (await api(server.url, await cookieOf('manager'), 'GET', '/api/inbox')).body.items.filter(i => i.kind === 'followup').length;
  const waiting = await ofPlan();
  await page.key('a');
  await see(page, 'The follow-up is marked as done.');
  assert.equal(await ofPlan(), waiting - 1);
  await page.click('[role="status"] button, [aria-live] button', 'Undo');
  await see(page, 'The follow-up is open again.');
  assert.equal(await ofPlan(), waiting);
  await page.wait(line, 'the line is back');
  await page.evaluate(`${line}.click()`);
  await page.wait('document.querySelector("#inbox-note")', 'the detail');
  await page.text('#inbox-note', 'Two short days a week');
  await page.click('#inbox-done');
  await see(page, 'The follow-up is marked as done.');
  await page.wait(`!(${line})`, 'the line to go');
  assert.ok(!(await api(server.url, await cookieOf('manager'), 'GET', '/api/inbox')).body.items.some(i => i.kind === 'followup'));
});

test('payroll cannot report an absence for somebody else', { timeout: 120000 }, async () => {
  await signOutAndIn('payroll');
  await page.navigate(server.url + '/people/20/absence');
  await see(page, 'No access');
  const refused = await api(server.url, await cookieOf('payroll'), 'POST', '/api/leave/requests', { employeeId: 20, type: 'sick', startDate: '2026-06-10', endDate: '' });
  assert.equal(refused.status, 403);
});

test('an open sick leave has no last day on Home, in the calendar and in the preview of a colleague', { timeout: 180000 }, async () => {
  const day = '2026-06-10';
  const made = await api(server.url, await cookieOf('manager'), 'POST', '/api/leave/requests', { employeeId: 10, type: 'sick', startDate: day, endDate: '' });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  await signOutAndIn('manager');
  await page.wait(`[...document.querySelectorAll('main tbody tr')].some(r => r.innerText.includes('Ingrid') && r.innerText.includes('No last day yet'))`, 'the row of the team block');
  await page.navigate(server.url + '/leave/calendar');
  const marks = `[...([...document.querySelectorAll('tbody tr, [role=row]')].find(r => r.innerText.includes('Ingrid'))?.querySelectorAll('[data-absence]') ?? [])].length`;
  await page.wait(`${marks} > 5`, 'marks on the days ahead');
  await signOutAndIn('employee');
  await page.navigate(server.url + '/leave/new');
  for (const [id, day] of [['leave-period-from', '2026-06-22'], ['leave-period-to', '2026-06-23']]) {
    await page.wait(`!!document.getElementById('${id}')`, id);
    await page.evaluate(`(() => { const c = document.getElementById('${id}'); c.focus(); c.select(); })()`);
    await page.send('Input.insertText', { text: day });
    await page.evaluate(`document.getElementById('${id}').blur()`);
  }
  await see(page, 'Ingrid');
  await see(page, 'no last day yet');
  await looks();
});
