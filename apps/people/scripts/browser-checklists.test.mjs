import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, see, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// Checklists (S17): J11 as the new hire and as HR, J12's run part, the list. One server, small seed.
let server;
let page;
const hr = { email: 'hr@people.example', password: 'people-hr-1' };
const newhire = { email: 'newhire@people.example', password: 'people-newhire-1' };
const allowed = /status of (401|403|409|422)|[/]api[/](checklist|employees)/;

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

async function signOutIn(who) {
  await page.evaluate(`fetch('/api/session', { method: 'DELETE', headers: { 'Idempotency-Key': 'out-' + Math.random() } })`);
  await signIn(page, server.url, who, 'Home');
}

async function stageStatus(id) {
  return page.evaluate(`document.querySelector('#stage-${id}')?.getAttribute('data-status')`);
}

test('J11 Checklist: a Fill in task refuses a tick and completes itself; the stage moves on; Process agrees', { timeout: 240000 }, async () => {
  const hrCookie = await sessionCookie(server.url, hr.email, hr.password);
  const nhCookie = await sessionCookie(server.url, newhire.email, newhire.password);
  const run = (await api(server.url, nhCookie, 'GET', '/api/checklists?kind=onboarding&status=running')).body.items[0];
  assert.ok(run, 'the new hire has a run');
  const detail = (await api(server.url, nhCookie, 'GET', `/api/checklists/${run.id}`)).body;
  assert.equal(detail.activeNode, 'before');
  const bank = detail.tasks.find(t => t.itemId === 'bank');
  const handbook = detail.tasks.find(t => t.itemId === 'handbook');
  const laptop = detail.tasks.find(t => t.itemId === 'laptop');

  await signOutIn(newhire);
  await page.navigate(server.url + `/checklists/${run.id}`);
  await page.wait('document.querySelector("#tasks-active-before")', 'the Tasks tab marks the first stage');
  // A self-completing task has no tick and says why; the server refuses one all the same.
  assert.ok(!(await page.evaluate(`!!document.querySelector('#task-done-${bank.id}')`)), 'no Mark as done');
  await see(page, 'Done by itself when the details are saved.');
  const ticked = await api(server.url, nhCookie, 'POST', `/api/checklist-tasks/${bank.id}/done`, {});
  assert.ok(ticked.status === 409 || ticked.status === 422, String(ticked.status));
  assert.match(ticked.body.message, /completes itself/);
  // The process is for those who run checklists, not for the new employee.
  assert.ok(!(await page.evaluate(`[...document.querySelectorAll('[role=tab]')].some(t => t.textContent.includes('Process'))`)), 'no Process tab for the new hire');

  // The details are saved on the record (the form is S6's); the task completes itself.
  const person = (await api(server.url, nhCookie, 'GET', '/api/employees/27')).body;
  const saved = await api(server.url, nhCookie, 'PUT', '/api/employees/27', { bankAccount: 'NO9386011117947', version: person.employee?.version ?? person.version });
  assert.equal(saved.status, 200, JSON.stringify(saved.body));
  assert.equal((await api(server.url, hrCookie, 'POST', `/api/checklist-tasks/${laptop.id}/done`, {})).status, 200);
  await page.navigate(server.url + `/checklists/${run.id}`);
  await page.wait(`document.querySelector('#task-${bank.id}[data-status="done"]')`, 'the details task is done');

  // The last task of the stage: accept the handbook.
  await page.click(`#task-read-${handbook.id}`);
  await see(page, 'I have read the employee handbook and accept it.');
  await page.click(`#task-accept-${handbook.id}`);
  await page.wait('document.querySelector("#tasks-active-wait")', 'the wait is the active stage in the Tasks tab');
  assert.equal(await page.evaluate('document.activeElement?.id.startsWith("task-")'), true, 'the focus is still in the list');
  await signOutIn(hr);
  await page.navigate(server.url + `/checklists/${run.id}`);
  await page.click('[role=tab]', 'Process');
  await page.wait('document.querySelector("#stage-wait")', 'the Process tab');
  assert.equal(await stageStatus('wait'), 'active');
  assert.equal(await stageStatus('before'), 'done');
  assert.ok(!/operator/.test(await page.evaluate('document.querySelector("main").innerText')), 'the owners in the words of the app');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('Focus goes to the next task when one is done, skipped or accepted, and the text to accept is Norwegian in Norwegian', { timeout: 200000 }, async () => {
  const focused = async (id, why) => page.wait(`document.activeElement?.id === ${JSON.stringify(id)}`, why).catch(async e => { throw Error(`${e.message}: focus is on ${await page.evaluate('document.activeElement?.id || document.activeElement?.tagName')}`); });
  const hrCookie = await sessionCookie(server.url, hr.email, hr.password);
  const people = (await api(server.url, hrCookie, 'GET', '/api/checklists?status=running&pageSize=50')).body.items;
  let detail;
  for (const row of people) {
    const d = (await api(server.url, hrCookie, 'GET', `/api/checklists/${row.id}`)).body;
    if (['details', 'acknowledge', 'tick'].every(kind => d.tasks.some(t => t.kind === kind && t.status === 'open' && t.canAct))) { detail = d; break; }
  }
  assert.ok(detail, 'a run with a form, a text and a tick open');
  const [bank, handbook, laptop] = detail.tasks.filter(t => t.status === 'open');
  await signOutIn(hr);
  await page.navigate(server.url + `/checklists/${detail.id}`);
  await page.click('#task-skip-' + handbook.id);
  await page.wait('document.activeElement?.id === "checklist-skip-reason"', 'the reason');
  await page.send('Input.insertText', { text: 'On paper' });
  await page.click('[aria-modal=true] button', 'Skip');
  await page.wait(`document.querySelector('#task-${handbook.id}[data-status="skipped"]')`, 'skipped');
  await focused('task-done-' + laptop.id, 'the button of the task after the skipped one');
  await page.key('Enter');
  await page.wait(`document.querySelector('#task-${laptop.id}[data-status="done"]')`, 'done');
  await focused('task-fill-' + bank.id, 'the button of the task that is left');
  assert.deepEqual(await checkPage(page), []);
  const texts = detail.tasks.filter(t => t.kind === 'acknowledge');
  for (const t of texts) assert.equal(t.paramNb, 'Jeg har lest personalhåndboken og godtar den.');
  assert.deepEqual(problems(page, allowed), []);
});

test('J11 Probation: HR answers Extended and First month is active a second time', { timeout: 240000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const list = (await api(server.url, cookie, 'GET', '/api/checklists?kind=onboarding&status=running&pageSize=200')).body.items;
  const run = list.find(r => r.activeNode === 'probation');
  assert.ok(run, 'a run waits for the probation decision');
  await signOutIn(hr);
  await page.navigate(server.url + `/checklists/${run.id}`);
  await page.wait('document.querySelector("#decide-Extended")', 'the decision buttons');
  await page.click('#decide-Extended');
  // One press decides nothing: the question names the outcome and the person.
  const question = `document.querySelector('[aria-modal=true]')`;
  await page.wait(`${question}?.innerText.includes(${JSON.stringify('Extend the probation of ' + run.employeeName + '?')})`, 'the question');
  await page.wait(`${question}.contains(document.activeElement)`, 'the focus in the question');
  await page.key('Escape');
  await page.wait(`!${question}`, 'the question to close');
  assert.equal((await api(server.url, cookie, 'GET', `/api/checklists/${run.id}`)).body.activeNode, 'probation', 'Escape decides nothing');
  await page.click('#decide-Extended');
  await page.click('#checklist-decision-dialog-confirm');
  await page.wait('document.querySelector("#tasks-active-month1")', 'First month is active in the Tasks tab');
  await page.wait('document.activeElement?.id === "checklist-answers"', 'the focus on the saved outcome');
  const fresh = (await api(server.url, cookie, 'GET', `/api/checklists/${run.id}`)).body.tasks.filter(t => t.nodeId === 'month1' && t.status === 'open');
  assert.ok(fresh.length > 0 && fresh.every(t => !t.overdue && t.dueDate > '2026-06-10'), 'the tasks that come again are due after today: ' + JSON.stringify(fresh.map(t => t.dueDate)));
  await page.navigate(server.url + `/checklists/${run.id}`);
  await page.wait('document.querySelector("#checklist-answers")', 'the outcome after a reload');
  assert.match(await page.evaluate('document.querySelector("#checklist-answers").innerText'), /Extended · Kari Moen/);
  await page.click('[role=tab]', 'Process');
  await page.wait('document.querySelector("#stage-month1")', 'the Process tab');
  assert.equal(await stageStatus('month1'), 'active');
  await see(page, '2 visits');
  assert.equal(await stageStatus('probation'), 'done');
  assert.match(await page.evaluate('document.querySelector("#stage-probation").innerText'), /Extended/);
  assert.deepEqual(await checkPage(page), []);
});

test('J12 Terminate: the person has an offboarding run, and the list shows it', { timeout: 180000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const made = await api(server.url, cookie, 'POST', '/api/employees/20/termination', { lastDay: '2026-06-30', reason: 'resignation' });
  assert.equal(made.status, 200, JSON.stringify(made.body));
  const runs = (await api(server.url, cookie, 'GET', '/api/employees/20/checklists')).body.items;
  assert.ok(runs.some(r => r.kind === 'offboarding' && r.status === 'running'), 'an offboarding run');
  await page.navigate(server.url + '/checklists?kind=offboarding');
  await page.wait('document.querySelector("h1")?.textContent.includes("Onboarding and offboarding")', 'the list');
  await page.click('main input[type=search], main .klar-table input');
  await page.send('Input.insertText', { text: 'Maja Lunde' });
  await page.wait('/search=Maja/.test(location.search)', 'the search in the address');
  assert.match((await page.rows('main')).join(' '), /^Maja Lunde 2026-06-30 /);
  await page.click('main [role=tab]:nth-child(1)');
  await page.wait(`[...document.querySelectorAll('main th')].some(h => h.innerText.includes('First day'))`, 'the first day in the other tab');
  assert.deepEqual(await checkPage(page), []);
});

test('Every running checklist of the full company is counted and reached: the last page, the search, and one that starts now', { timeout: 400000 }, async () => {
  const big = await startApp({ seedSize: 'full', args: ['--clock', '2026-12-14T09:00:00+01:00'] });
  const other = await browser({ waitMs: 30000 });
  try {
    await other.navigate(big.url + '/');
    await other.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
    await signIn(other, big.url, hr, 'Home');
    const cookie = await sessionCookie(big.url, hr.email, hr.password);
    const running = async (kind, more = '') => (await api(big.url, cookie, 'GET', `/api/checklists?status=running&kind=${kind}${more}`)).body;
    const [joining, leaving] = [(await running('onboarding')).total, (await running('offboarding')).total];
    assert.ok(joining > 200, 'more than one answer of the server can hold: ' + joining);
    const tabs = (a, b) => other.wait(`[...document.querySelectorAll('main [role=tab]')].map(t => t.innerText.replace(/\\D/g, '')).join() === '${a},${b}'`, `${a} and ${b} on the tabs`);
    await other.navigate(big.url + '/checklists');
    await tabs(joining, leaving);
    // The last page ends with the last person to start.
    const last = (await running('onboarding', '&sort=anchorDate&dir=desc&pageSize=1')).items[0];
    await other.rows('main', { atLeast: 25 });
    const pages = Math.ceil(joining / 25);
    await other.evaluate(`[...document.querySelectorAll('main nav button')].find(b => b.innerText.trim() === '${pages}').scrollIntoView({ block: 'center' })`);
    await other.click('main nav button', String(pages));
    await other.wait(`location.search.includes('page=${pages}')`, 'the last page');
    assert.ok((await other.rows('main')).at(-1).startsWith(last.employeeName), 'the last to start: ' + last.employeeName);
    // Sofie Dahl of the guided tour starts on 23 December, after the first 200.
    await other.click('main input[type=search], main .klar-table input');
    await other.send('Input.insertText', { text: 'Sofie Dahl' });
    await other.wait('/search=Sofie/.test(location.search) && !location.search.includes("page=")', 'the search on its first page');
    assert.match((await other.rows('main')).join(' | '), /^Sofie Dahl 2026-12-23 /);
    await tabs(joining, leaving);
    // An employment that ends is in the list and in the count.
    const ended = await api(big.url, cookie, 'POST', '/api/employees/20/termination', { lastDay: '2027-01-31', reason: 'resignation' });
    assert.equal(ended.status, 200, JSON.stringify(ended.body));
    await other.navigate(big.url + '/checklists?kind=offboarding&search=Maja%20Lunde');
    await tabs(joining, leaving + 1);
    assert.match((await other.rows('main')).join(' | '), /Maja Lunde 2027-01-31 /);
    assert.deepEqual(await checkPage(other), []);
    assert.deepEqual(problems(other, allowed), []);
  } finally {
    await other.close();
    await big.close();
  }
});
