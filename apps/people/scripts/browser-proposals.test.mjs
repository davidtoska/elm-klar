import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, see, fill, api, sessionCookie, signIn, checkPage, problems, frames } from './server.mjs';

// Proposals (S27, J20): a manager proposes a promotion, the director and HR approve it from
// the Inbox, and the record has a scheduled change; a new bank account waits for Payroll.
let server;
let page;
const users = {
  employee: { email: 'employee@people.example', password: 'people-employee-1' },
  manager: { email: 'manager@people.example', password: 'people-manager-1' },
  director: { email: 'director@people.example', password: 'people-director-1' },
  hr: { email: 'hr@people.example', password: 'people-hr-1' },
  auditor: { email: 'auditor@people.example', password: 'people-auditor-1' },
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

async function choose(page, id, index) {
  await page.click('#' + id);
  await page.wait(`document.querySelector('#${id}-opt-${index}')`, `the options of ${id}`);
  await page.click(`#${id}-opt-${index}`);
}

// Opens the Inbox line of a person and presses a button of its detail.
async function inInbox(name, button) {
  await page.click('nav a[href="/inbox"]');
  const line = `[...document.querySelectorAll('#inbox-queue *')].findLast(e => e.textContent.trim() === ${JSON.stringify(name)})`;
  await page.wait(line, 'the line of ' + name);
  await page.evaluate(`${line}.click()`);
  await page.wait(`!!document.querySelector('${button}') && document.querySelector('main').innerText.includes(${JSON.stringify('Person\n' + name.split(':')[0])})`, 'the detail');
  await looks();
  await page.click(button);
}

test('J20 a proposed promotion goes to the director and HR and is then scheduled on the record', { timeout: 240000 }, async () => {
  const hrCookie = await cookieOf('hr');
  const person = (await api(server.url, hrCookie, 'GET', '/api/employees/20')).body;
  await signOutAndIn('manager');
  await page.navigate(server.url + '/people/20');
  await page.wait('document.querySelector("[id^=employee-actions-20]")', 'the actions');
  await page.click('#' + await page.evaluate(`[...document.querySelectorAll('button')].find(b => b.textContent.trim() === 'Actions').id`));
  const item = `[...document.querySelectorAll('[role=menuitem]')].find(i => i.textContent.includes('Propose a change'))`;
  await page.wait(item, 'the menu');
  await page.evaluate(`${item}.click()`);
  await page.wait('document.querySelector("#change-kind-of-change")', 'the form');
  await choose(page, 'change-kind-of-change', 0); // Promotion
  // Only what is changed is listed: pay the manager may not see is not shown as removed.
  await see(page, 'Nothing is changed yet.');
  assert.ok(!(await page.evaluate('document.querySelector("main").innerText')).includes('Hidden from you'), 'no pay row before pay is touched');
  await fill(page, 'Effective from', '2026-07-01');
  await fill(page, 'Job title', 'J20 Lead Designer');
  await fill(page, 'Annual salary', String(person.salaryMinor / 100 + 1000));
  await page.wait(`/(Inside|Outside) the band/.test(document.body.innerText)`, 'the side of the band');
  assert.ok(!(await page.evaluate('document.body.innerText')).includes('Salary must be between'), 'no ends of the band');
  await see(page, 'Hidden from you');
  await looks();
  // The pay needs a reason in words; then it is sent and stands on the record.
  await page.click('#save-change');
  await see(page, 'Say why the pay should change');
  await fill(page, 'Note', 'Leads the design of the new product');
  if (await page.evaluate(`document.body.innerText.includes('Outside the band')`)) await page.evaluate(`[...document.querySelectorAll('label')].find(l => l.textContent.includes('Outside the band')).click()`);
  await page.click('#save-change');
  await page.wait('document.querySelector("#pending-change")', 'the pending change on the record');
  await see(page, 'J20 Lead Designer');
  await looks();

  await signOutAndIn('director');
  await inInbox('Maja Lunde: Promotion', '#inbox-approve');
  await see(page, 'Approved.');
  await signOutAndIn('hr');
  await inInbox('Maja Lunde: Promotion', '#inbox-approve');
  await see(page, 'Approved.');
  const jobs = (await api(server.url, hrCookie, 'GET', '/api/employees/20/records')).body;
  assert.ok(jobs.job.some(r => r.state === 'scheduled' && r.title === 'J20 Lead Designer' && r.effectiveFrom === '2026-07-01'), 'the job change is scheduled');
  assert.ok(jobs.pay.some(r => r.state === 'scheduled' && r.salaryMinor === person.salaryMinor + 100000), 'the pay change is scheduled');
  await page.navigate(server.url + '/people/20');
  await see(page, 'J20 Lead Designer');
  assert.equal(await page.evaluate('!!document.querySelector("#pending-change")'), false);
});

test('J20 a new bank account of one\'s own is in force when Payroll has approved it', { timeout: 240000 }, async () => {
  const mine = await cookieOf('employee');
  const before = (await api(server.url, mine, 'GET', '/api/employees/20')).body.bankAccount;
  await signOutAndIn('employee');
  await page.navigate(server.url + '/people/20/edit');
  await page.wait('document.querySelector("#save-employee")', 'the form');
  await fill(page, 'Bank account', '86011117947');
  await page.click('#save-employee');
  await page.wait('document.querySelector("#pending-bank")', 'the account that waits');
  await see(page, 'pending approval by Payroll');
  assert.equal((await api(server.url, mine, 'GET', '/api/employees/20')).body.bankAccount, before);
  await looks();
  await page.navigate(server.url + '/people/20/edit');
  await page.wait('document.querySelector("#pending-bank")', 'the pending value beside the one in force');
  await looks();
  // Taken back, the form says so; then sent again for Payroll.
  await page.evaluate(`Array.from(document.querySelectorAll('button')).find(b => b.textContent.trim() === 'Withdraw').click()`);
  await see(page, 'The change is withdrawn.');
  assert.equal(await page.evaluate('!!document.querySelector("#pending-bank")'), false);
  await fill(page, 'Bank account', '86011117947');
  await page.click('#save-employee');
  await page.wait('document.querySelector("#pending-bank")', 'the account that waits again');
  // Payroll's Inbox, also at 390 px.
  await signOutAndIn('payroll');
  await page.setViewport(390, 800, { mobile: true });
  await page.navigate(server.url + '/inbox');
  await see(page, 'Maja Lunde: New bank account');
  await page.setViewport(1280, 900);
  await inInbox('Maja Lunde: New bank account', '#inbox-approve');
  await see(page, 'Approved.');
  const after = (await api(server.url, mine, 'GET', '/api/employees/20')).body.bankAccount;
  assert.match(after.replaceAll(/\D/g, ''), /86011117947$/);
  assert.ok((await api(server.url, mine, 'GET', '/api/notifications')).body.items.some(n => n.kind === 'bank.approved'));
});

test('an auditor may not propose, and a manager not for somebody outside the team', { timeout: 120000 }, async () => {
  await signOutAndIn('auditor');
  await page.navigate(server.url + '/people/20/change');
  await see(page, 'No access');
  const refused = await api(server.url, await cookieOf('manager'), 'POST', '/api/employees/22/change-requests', { effectiveFrom: '2026-07-01', reason: 'promotion', title: 'X' });
  assert.equal(refused.status, 403);
});
