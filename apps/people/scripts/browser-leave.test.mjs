import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, see, gone, type, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// The Inbox and the leave list (S11a): J3 approve from the Inbox with `a`, J6 reject and
// undo, J19 a question on a pending request, J17 a saved view. One server, small seed.
let server;
let page;
const employee = { email: 'employee@people.example', password: 'people-employee-1' };
const auditor = { email: 'auditor@people.example', password: 'people-auditor-1' };
const manager = { email: 'manager@people.example', password: 'people-manager-1' };
const allowed = /status of (401|409|422)|[/]api[/](leave|inbox|saved-views)[/]?/;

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

async function signOutAndIn(user) {
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-out") || document.querySelector("#sign-in")', 'the shell or the sign-in page');
  if (await page.evaluate('!!document.querySelector("#sign-out")')) {
    await page.click('#sign-out');
    await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  }
  await signIn(page, server.url, user, 'Home');
}

const selectedRow = '#inbox-queue [aria-selected="true"], #inbox-queue [aria-current="true"], #inbox-queue [data-selected="true"]';

async function focusSelected() {
  await page.wait(`!!document.querySelector(${JSON.stringify(selectedRow)})`, 'a selected line');
  await page.evaluate(`document.querySelector(${JSON.stringify(selectedRow)}).focus()`);
}

async function request(cookie, from, to) {
  const made = await api(server.url, cookie, 'POST', '/api/leave/requests', { type: 'vacation', startDate: from, endDate: to, reason: 'S11a' });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  return made.body.id;
}

test('On a phone the message of a decision leaves the buttons of the next request free, and Undo is above them', { timeout: 180000 }, async () => {
  const mine = await sessionCookie(server.url, employee.email, employee.password);
  await request(mine, '2027-03-01', '2027-03-02');
  await request(mine, '2027-03-08', '2027-03-09');
  await signOutAndIn(manager);
  const under = `['inbox-approve', 'inbox-reject', 'inbox-open'].filter(id => { const e = document.getElementById(id), r = e.getBoundingClientRect(); return !e.contains(document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2)); })`;
  const line = month => `Array.from(document.querySelectorAll('[id^=inbox-queue-item-leave-]')).find(e => e.innerText.includes('${month}'))`;
  try {
    for (const [height, first, next] of [[844, '2027-03-01', '2027-03-08'], [700, '2027-03-08', '2027-03-01']]) {
      await page.setViewport(390, height, { mobile: true });
      await page.navigate(server.url + '/inbox');
      await page.wait(`!!(${line(first)}) && !!(${line(next)})`, 'both requests');
      await page.click('#' + await page.evaluate(`(${line(first)}).id`));
      await page.click('#inbox-approve');
      await see(page, 'Approved.');
      await page.wait(`!(${line(first)}) && !!(${line(next)})`, 'the queue without the decided line');
      await page.click('#' + await page.evaluate(`(${line(next)}).id`));
      await page.wait('document.querySelector("#inbox-approve")?.getBoundingClientRect().height > 0', 'the buttons of the next request');
      await page.evaluate('document.querySelector("#inbox-approve").scrollIntoView({ block: "end" })');
      assert.deepEqual(await page.evaluate(under), [], `nothing lies over the buttons at 390 x ${height}`);
      assert.ok(await page.evaluate('document.querySelector("#inbox-undo").getBoundingClientRect().bottom < document.querySelector("#inbox-approve").getBoundingClientRect().top - 40'), 'Undo is not where Approve was');
      await page.click('#inbox-undo');
      await see(page, 'Decision undone.');
      await page.wait(`!!(${line(first)})`, 'the line is back');
    }
  } finally {
    await page.setViewport(1280, 860);
  }
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
  // The case below counts its own requests.
  const theirs = (await api(server.url, mine, 'GET', '/api/leave/requests?status=pending&pageSize=100')).body.items.filter(r => /^2027-03-0[18]$/.test(r.startDate) && r.employeeId === 20);
  for (const r of theirs) assert.ok((await api(server.url, mine, 'POST', `/api/leave/requests/${r.id}/cancel`, {})).status < 300);
});

test('J3 and J6: the manager approves with a, takes it back with u, rejects only with a reason', { timeout: 180000 }, async () => {
  const mine = await sessionCookie(server.url, employee.email, employee.password);
  const theirs = await sessionCookie(server.url, manager.email, manager.password);
  const first = await request(mine, '2027-02-01', '2027-02-03');
  const second = await request(mine, '2027-02-08', '2027-02-09');
  // The seeded sick leave follow-ups are older than any request: this case is about decisions.
  for (const i of (await api(server.url, theirs, 'GET', '/api/inbox')).body.items.filter(i => i.kind === 'followup')) {
    assert.equal((await api(server.url, theirs, 'POST', `/api/leave/follow-ups/${i.id}/done`, { note: '' })).status, 200);
  }
  // So is a seeded request of two steps, which is still pending after the manager's yes.
  for (const i of (await api(server.url, theirs, 'GET', '/api/inbox')).body.items.filter(i => i.id !== first && i.id !== second)) {
    assert.ok((await api(server.url, theirs, 'POST', `/api/leave/requests/${i.id}/decision`, { approve: true, comment: '' })).status < 300);
  }
  const queued = (await api(server.url, theirs, 'GET', '/api/inbox')).body;
  assert.ok(queued.items.some(i => i.id === first) && queued.items.some(i => i.id === second), 'both requests are in the inbox');
  await signOutAndIn(manager);
  await page.click('nav a[href="/inbox"]');
  await page.wait('location.pathname === "/inbox" && document.querySelector("h1")', 'the Inbox');
  await page.wait(`document.querySelector('nav a[href="/inbox"]').innerText.includes(${JSON.stringify(String(queued.total))})`, 'the count in the navigation');
  await page.wait('document.querySelector("#inbox-approve")', 'the detail of the first line');

  // The line that is selected is the oldest one; approve it with a.
  const head = queued.items[0].id;
  await focusSelected();
  await page.key('a');
  await see(page, 'Approved.');
  const approved = (await api(server.url, theirs, 'GET', `/api/leave/requests/${head}`)).body.request;
  assert.equal(approved.status, 'approved', 'the key approved the selected request');
  const after = (await api(server.url, theirs, 'GET', '/api/inbox')).body;
  assert.equal(after.total, queued.total - 1);
  await page.wait(`document.querySelector('nav a[href="/inbox"]').innerText.includes(${JSON.stringify(String(after.total))})`, 'the count follows');

  // Undo from the toast: pending again, and the ledger has a reversal row.
  await page.click('[role="status"] button, [aria-live] button', 'Undo');
  await see(page, 'Decision undone.');
  const back = (await api(server.url, theirs, 'GET', `/api/leave/requests/${head}`)).body.request;
  assert.equal(back.status, 'pending');
  const ledger = JSON.stringify((await api(server.url, mine, 'GET', '/api/leave/ledger?year=2027')).body);
  const owner = (await api(server.url, theirs, 'GET', `/api/leave/requests/${head}`)).body.request.employeeId;
  if (owner === 20) assert.ok(ledger.includes('reversal'), 'the ledger has a reversal row: ' + ledger.slice(0, 400));

  // Reject needs a reason: the dialog's button stays disabled until there is one.
  await page.wait('document.querySelector("#inbox-reject")', 'the reject button');
  // The toast of the undo sits over the button for a few seconds: use the key, as a person would.
  await focusSelected();
  await page.key('x');
  await page.wait('document.querySelector("#inbox-reject-reason")', 'the reject dialog');
  const confirms = `Array.from(document.querySelectorAll('button')).filter(b => b.textContent.trim() === 'Reject' && b.id !== 'inbox-reject')`;
  const disabled = await page.evaluate(`${confirms}.length > 0 && ${confirms}.every(b => b.disabled || b.getAttribute('aria-disabled') === 'true')`);
  assert.ok(disabled, 'Reject is disabled without a reason');
  // The dialog opens in the reason: what is typed at once lands there, spaces too.
  await page.wait('document.activeElement?.id === "inbox-reject-reason"', 'the focus in the reason');
  await type(page, 'Not that week');
  assert.equal(await page.evaluate('document.querySelector("#inbox-reject-reason").value'), 'Not that week');
  await page.wait(`${confirms}.some(b => !b.disabled && b.getAttribute('aria-disabled') !== 'true')`, 'Reject enabled');
  await page.click('button:not(#inbox-reject)', 'Reject');
  await see(page, 'Rejected.');
  const rejected = (await api(server.url, theirs, 'GET', `/api/leave/requests/${head}`)).body.request;
  assert.equal(rejected.status, 'rejected');
  assert.equal(rejected.decisionComment, 'Not that week');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('J19 A question leaves the request pending and starts its line with "Question asked"', { timeout: 120000 }, async () => {
  const mine = await sessionCookie(server.url, employee.email, employee.password);
  const theirs = await sessionCookie(server.url, manager.email, manager.password);
  const id = await request(mine, '2027-03-01', '2027-03-02');
  const comment = await api(server.url, theirs, 'POST', `/api/leave/requests/${id}/comments`, { body: 'Can you move it a week?' });
  assert.equal(comment.status, 201, JSON.stringify(comment.body));
  assert.equal((await api(server.url, theirs, 'GET', `/api/leave/requests/${id}`)).body.request.status, 'pending');
  await signOutAndIn(manager);
  await page.navigate(server.url + '/inbox');
  await page.wait('document.querySelector("#inbox-queue")', 'the queue');
  await page.wait(`Array.from(document.querySelectorAll('#inbox-queue li, #inbox-queue [role="option"]')).some(l => l.innerText.includes('Question asked'))`, 'a line that starts with Question asked');
  // A step is due on a day: the approval shows the day without a time.
  await page.navigate(server.url + '/leave/requests/' + id);
  await page.wait('/Due 2026-06-\\d\\d/.test(document.body.innerText)', 'the due day of the step');
  assert.equal(await page.evaluate('/Due 2026-06-\\d\\d \\d\\d:/.test(document.body.innerText)'), false, 'a day has no time');
});

test('J17 A saved view: save, reload, apply; the address carries the view and the filter', { timeout: 150000 }, async () => {
  const theirs = await sessionCookie(server.url, manager.email, manager.password);
  await signOutAndIn(manager);
  await page.navigate(server.url + '/leave/requests?view=Rejected');
  await page.wait('document.querySelector("h1")?.textContent.includes("Leave requests")', 'the list');
  await page.wait('document.querySelectorAll("tbody tr").length >= 1', 'rows');
  const rejected = (await api(server.url, theirs, 'GET', '/api/leave/requests?status=rejected&pageSize=1')).body.total;
  await page.wait(`document.body.innerText.includes(${JSON.stringify(String(rejected))})`, 'the rejected count');
  assert.ok((await page.evaluate('location.search')).includes('view=Rejected'), 'the view is in the address');
  const statuses = await page.evaluate(`Array.from(document.querySelectorAll('tbody tr')).map(r => r.innerText)`);
  assert.ok(statuses.every(s => s.includes('Rejected')), 'only rejected rows: ' + JSON.stringify(statuses).slice(0, 300));

  // Save the current filter under a new name, reload, apply it again.
  await page.click('#leave-requests-views button');
  await page.click('button', 'Save current view ...');
  await page.wait('document.querySelector("input[type=text]:focus, [role=dialog] input")', 'the name field');
  await page.send('Input.insertText', { text: 'My rejected' });
  await page.key('Enter');
  await page.wait(`(async () => (await (await fetch('/api/saved-views?list=leave')).json()).items.some(v => v.name === 'My rejected'))()`, 'the view on the server');
  await page.navigate(server.url + '/leave/requests?view=My%20rejected');
  await page.wait('document.querySelectorAll("tbody tr").length >= 1', 'rows after a reload');
  assert.ok((await page.evaluate('location.search')).includes('view=My'), 'the saved view is in the address after a reload');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('Bulk approve: three rows selected, one is decided meanwhile; the outcome names the refused row', { timeout: 150000 }, async () => {
  const mine = await sessionCookie(server.url, employee.email, employee.password);
  const theirs = await sessionCookie(server.url, manager.email, manager.password);
  const ids = [await request(mine, '2027-04-05', '2027-04-06'), await request(mine, '2027-04-12', '2027-04-13'), await request(mine, '2027-04-19', '2027-04-20')];
  await signOutAndIn(manager);
  await page.navigate(server.url + '/leave/requests?status=pending');
  await page.wait('document.querySelectorAll("tbody tr").length >= 3', 'rows');
  const rowOf = id => `Array.from(document.querySelectorAll('tbody tr')).find(r => r.querySelector('a[href="/leave/requests/${id}"]'))`;
  for (const id of ids) {
    await page.wait(`!!(${rowOf(id)})`, `the row of request ${id} on this page`);
    await page.evaluate(`${rowOf(id)}.querySelector('input[type=checkbox]').scrollIntoView({block: 'center'})`);
    const at = await page.evaluate(`(() => { const r = ${rowOf(id)}.querySelector('input[type=checkbox]').getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
    await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...at, button: 'left', clickCount: 1 });
    await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...at, button: 'left', clickCount: 1 });
  }
  await page.wait(`!!document.querySelector('#bulk-approve')`, 'the bulk action');
  // Another approver decides the middle row after it was selected: the server refuses it.
  const decided = await api(server.url, theirs, 'POST', `/api/leave/requests/${ids[1]}/decision`, { approve: true });
  assert.ok(decided.status < 300, JSON.stringify(decided.body));
  await page.click('#bulk-approve');
  await page.wait('document.querySelector("#bulk-outcome")', 'the outcome');
  const text = await page.evaluate('document.querySelector("#bulk-outcome").innerText');
  assert.ok(text.includes('2 approved, 1 refused'), text);
  await page.wait('document.activeElement?.id === "bulk-outcome"', 'the focus on the outcome, since the button is gone');
  assert.ok(text.includes(`#${ids[1]}: already decided`), text);
  assert.ok(!text.includes(`#${ids[0]}:`) && !text.includes(`#${ids[2]}:`), 'only the decided row is named: ' + text);
  for (const id of ids) assert.equal((await api(server.url, theirs, 'GET', `/api/leave/requests/${id}`)).body.request.status, 'approved');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('Select all N matching: 27 more requests wait, one click decides every row of the filter on the server', { timeout: 240000 }, async () => {
  const mine = await sessionCookie(server.url, employee.email, employee.password);
  const theirs = await sessionCookie(server.url, manager.email, manager.password);
  // Unpaid leave has a manager step and then an HR step: the manager's approval leaves the
  // request pending, but it no longer waits for the manager. One working day each.
  let day = new Date(Date.UTC(2026, 8, 7));
  for (let made = 0; made < 27; day.setUTCDate(day.getUTCDate() + 1)) {
    if (day.getUTCDay() === 0 || day.getUTCDay() === 6) continue;
    const iso = day.toISOString().slice(0, 10);
    const sent = await api(server.url, mine, 'POST', '/api/leave/requests', { type: 'unpaid', startDate: iso, endDate: iso, reason: 'S11a all matching' });
    assert.equal(sent.status, 201, JSON.stringify(sent.body));
    made += 1;
  }
  const waiting = (await api(server.url, theirs, 'GET', '/api/leave/requests?waitingFor=me&pageSize=1')).body.total;
  assert.ok(waiting >= 27, 'requests wait for the manager: ' + waiting);
  await signOutAndIn(manager);
  await page.navigate(server.url + '/leave/requests?view=' + encodeURIComponent('Waiting for my decision'));
  await page.wait('document.querySelectorAll("tbody tr").length >= 25', 'a full page of rows');
  await page.click('thead input[type=checkbox]');
  const more = `Array.from(document.querySelectorAll('button')).find(b => /^Select all \\d+ matching/.test(b.textContent.trim()))`;
  await page.wait(`!!(${more})`, 'the "Select all N matching" button');
  assert.ok((await page.evaluate(`${more}.textContent`)).includes(String(waiting)), 'the button names the total ' + waiting);
  await page.click('button', await page.evaluate(`${more}.textContent.trim()`));
  await page.click('#bulk-approve');
  await page.wait('document.querySelector("#bulk-outcome")', 'the outcome');
  const text = await page.evaluate('document.querySelector("#bulk-outcome").innerText');
  assert.ok(text.includes(`${waiting} approved.`), 'the server decided all ' + waiting + ' rows, not one page: ' + text);
  assert.equal((await api(server.url, theirs, 'GET', '/api/leave/requests?waitingFor=me&pageSize=1')).body.total, 0);
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('The request page: the manager decides there, and a cancelled request waits for nobody', { timeout: 180000 }, async () => {
  const mine = await sessionCookie(server.url, employee.email, employee.password);
  const theirs = await sessionCookie(server.url, manager.email, manager.password);
  const yes = await request(mine, '2027-05-03', '2027-05-04');
  const no = await request(mine, '2027-05-10', '2027-05-11');
  const gives = await request(mine, '2027-05-24', '2027-05-25');
  await signOutAndIn(manager);
  await page.navigate(server.url + `/leave/requests/${yes}`);
  await page.wait('document.querySelector("h1")', 'the request');
  await see(page, 'Waiting for approval');
  assert.ok(!(await page.evaluate('document.body.innerText')).includes('You cannot'), 'the page does not say that the manager cannot decide');
  await page.click('main button', 'Approve → Approved');
  await gone(page, 'Waiting for approval');
  assert.equal((await api(server.url, theirs, 'GET', `/api/leave/requests/${yes}`)).body.request.status, 'approved');
  await page.navigate(server.url + `/leave/requests/${no}`);
  await see(page, 'Waiting for approval');
  await page.click('main button', 'Reject → Rejected');
  await page.wait('document.activeElement?.id === "reject-reason"', 'the focus in the reason');
  await type(page, 'Not that week');
  await page.click('#reject-leave-dialog-confirm');
  await gone(page, 'Waiting for approval');
  const rejected = (await api(server.url, theirs, 'GET', `/api/leave/requests/${no}`)).body.request;
  assert.deepEqual([rejected.status, rejected.decisionComment], ['rejected', 'Not that week']);
  assert.deepEqual(await checkPage(page), []);
  // The employee takes the third back.
  await signOutAndIn(employee);
  await page.navigate(server.url + `/leave/requests/${gives}`);
  await see(page, 'Waiting for approval');
  await page.click('main button', 'Cancel the request → Cancelled');
  await page.click('#cancel-leave-dialog-confirm');
  await see(page, 'Nobody has to decide on it.');
  assert.ok(!/In progress|Waiting for approval/.test(await page.evaluate('document.querySelector("main").innerText')), 'the approval is over');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('The auditor reads the requests without a way to decide or comment', { timeout: 120000 }, async () => {
  await signOutAndIn(auditor);
  await page.navigate(server.url + '/leave/requests');
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'the requests');
  assert.equal(await page.evaluate('document.querySelectorAll("tbody input[type=checkbox], #bulk-approve").length'), 0, 'nothing to select or approve');
  const cookie = await sessionCookie(server.url, auditor.email, auditor.password);
  const some = (await api(server.url, cookie, 'GET', '/api/leave/requests?pageSize=1')).body.items[0];
  await page.navigate(server.url + `/leave/requests/${some.id}`);
  await see(page, 'Comments');
  assert.equal(await page.evaluate('document.querySelectorAll("main textarea").length'), 0, 'no comment form');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});
