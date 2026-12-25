import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, see, fill, api, sessionCookie, signIn, checkPage, problems, frames } from './server.mjs';

// The pay round (S22, J21): a manager fills the sheet of the team, over budget blocks Submit
// with the amounts, and after two approvals Apply schedules the new salary on the record.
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


// Opens the Inbox line of a person and presses a button of its detail.
async function inInbox(name, button) {
  await page.click('nav a[href="/inbox"]');
  const line = `[...document.querySelectorAll('#inbox-queue *')].findLast(e => e.textContent.trim() === ${JSON.stringify(name)})`;
  await page.wait(line, 'the line of ' + name);
  await page.evaluate(`${line}.click()`);
  await page.wait(`!!document.querySelector('${button}') && document.querySelector('main').innerText.includes(${JSON.stringify(name)})`, 'the detail');
  await looks();
  await page.click(button);
}

// Types a new salary in the grid cell of a person, with real keys.
async function type(person, amount) {
  const cell = `[...document.querySelectorAll('#round-grid [role=row]')].find(r => r.textContent.includes(${JSON.stringify(person)}))?.querySelectorAll('[role=gridcell],[role=rowheader]')[1]`;
  await page.wait(cell, 'the cell of ' + person);
  const at = await page.evaluate(`(() => { const e = ${cell}; e.scrollIntoView({ block: 'center' }); const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  for (const kind of ['mousePressed', 'mouseReleased']) await page.send('Input.dispatchMouseEvent', { type: kind, ...at, button: 'left', clickCount: 1 });
  await frames(page);
  for (const ch of String(amount)) {
    await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: ch, text: ch });
    await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: ch });
  }
  await page.key('Enter');
  await frames(page);
}

test('J21 a manager fills the sheet, over budget blocks Submit, two approvals, and Apply schedules the pay', { timeout: 300000 }, async () => {
  const pay = await cookieOf('payroll');
  const round = (await api(server.url, pay, 'GET', '/api/pay/rounds')).body.items[0];
  const before = (await api(server.url, pay, 'GET', '/api/employees/20/records')).body.pay.find(p => p.state === 'current');
  const units = before.salaryMinor / 100;
  await signOutAndIn('manager');
  await page.click('nav a[href="/pay/rounds"]');
  await page.wait(`document.querySelector('a[href="/pay/rounds/${round.id}"]')`, 'the round');
  assert.equal(await page.evaluate('!!document.querySelector("#new-round")'), false, 'a manager opens no round');
  await page.click(`a[href="/pay/rounds/${round.id}"]`);
  await page.wait('document.querySelector("#round-grid")', 'the sheet');
  await looks();
  assert.equal(await page.evaluate('!!document.querySelector("#round-submit")'), false, 'a manager does not submit');
  await type('Maja Lunde', units - 1000);
  await page.click('#round-save');
  await see(page, 'The new pay cannot be below the current one.');
  await page.wait("document.activeElement?.closest('#round-grid [role=gridcell]')?.innerText.includes('cannot be below')", 'the focus in the marked cell');
  await type('Maja Lunde', Math.round(units * 1.9));
  await see(page, 'over by');
  await page.click('#round-save');
  await see(page, '1 line saved.');
  await page.wait('document.activeElement?.id === "round-said"', 'the focus on the message');

  // Payroll cannot submit: the raise of one person is over nobody's budget but the currency's.
  await signOutAndIn('payroll');
  // Every other person of the currency has room for some of it, so the whole team is raised.
  const mine = (await api(server.url, pay, 'GET', '/api/pay/rounds/' + round.id)).body;
  for (const sheet of mine.sheets) {
    const lines = (await api(server.url, pay, 'GET', `/api/pay/rounds/${round.id}?department=${sheet.id}`)).body.lines.filter(l => l.canEdit && l.currency === before.currency);
    if (lines.length) assert.equal((await api(server.url, pay, 'PUT', `/api/pay/rounds/${round.id}/lines`, { rows: lines.map(l => ({ employeeId: l.employeeId, proposedMinor: Math.round(l.currentMinor * 1.5), note: 'Test', version: l.version })) })).status, 200);
  }
  await page.navigate(`${server.url}/pay/rounds/${round.id}`);
  await page.click('#round-submit');
  await see(page, 'The raises are over the budget:');
  await looks();
  for (const sheet of mine.sheets) {
    const lines = (await api(server.url, pay, 'GET', `/api/pay/rounds/${round.id}?department=${sheet.id}`)).body.lines.filter(l => l.canEdit && l.currency === before.currency);
    if (lines.length) await api(server.url, pay, 'PUT', `/api/pay/rounds/${round.id}/lines`, { rows: lines.map(l => ({ employeeId: l.employeeId, proposedMinor: l.employeeId === 20 ? l.currentMinor + 500000 : l.currentMinor, note: 'Good year', version: l.version })) });
  }
  await page.navigate(`${server.url}/pay/rounds/${round.id}`);
  await page.click('#round-submit');
  await see(page, 'The pay round is sent for approval.');
  await page.wait('document.querySelector("#round-approval")', 'the approval steps');
  await looks();
  await signOutAndIn('hr');
  await inInbox(round.name, '#inbox-approve');
  await see(page, 'Approved.');
  await signOutAndIn('director');
  await inInbox(round.name, '#inbox-approve');
  await see(page, 'Approved.');
  await signOutAndIn('payroll');
  await page.navigate(`${server.url}/pay/rounds/${round.id}`);
  await page.click('#round-apply');
  await page.wait(`[...document.querySelectorAll('[role=alertdialog] button, dialog button, [role=dialog] button')].some(b => b.textContent.trim() === 'Apply')`, 'the question');
  await looks();
  await page.evaluate(`[...document.querySelectorAll('[role=alertdialog] button, dialog button, [role=dialog] button')].find(b => b.textContent.trim() === 'Apply').click()`);
  await see(page, 'New salaries: 1.');
  const after = (await api(server.url, pay, 'GET', '/api/employees/20/records')).body.pay;
  assert.ok(after.some(p => p.state === 'scheduled' && p.reason === 'merit' && p.salaryMinor === before.salaryMinor + 500000 && p.effectiveFrom === round.effectiveDate), 'the scheduled pay');
  await page.navigate(server.url + '/people/20/job');
  await see(page, 'Scheduled');
});

test('payroll opens the next round; an auditor and an employee have no access', { timeout: 180000 }, async () => {
  await signOutAndIn('payroll');
  await page.navigate(server.url + '/pay/rounds');
  await page.click('#new-round');
  await page.wait('document.querySelector("#round-create")', 'the dialog');
  await page.click('#round-create');
  await page.wait('document.querySelector("[aria-invalid=true]")', 'the empty fields');
  await fill(page, 'Name', 'Pay review 2027');
  await fill(page, 'Effective from', '2027-09-01');
  await fill(page, 'Budget in percent', '4.5');
  await looks();
  await page.click('#round-create');
  await page.wait('/^\\/pay\\/rounds\\/\\d+$/.test(location.pathname) && document.querySelector("#round-grid")', 'the new round');
  await see(page, 'budget 4.50 %');
  // The suggestions of the guide fill the sheet and one press throws them away.
  await page.click('#round-suggest');
  await page.wait('!document.querySelector("#round-discard").disabled', 'typed suggestions');
  await page.click('#round-discard');
  await page.wait('document.querySelector("#round-discard").disabled', 'the sheet as it was');
  for (const who of ['auditor', 'employee']) {
    await signOutAndIn(who);
    await page.navigate(server.url + '/pay/rounds');
    await see(page, 'No access');
  }
});
