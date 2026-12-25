import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, see, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// The absence calendar, the deputy and the leave CSV (S11b): J5, the matrix of J3, the
// private type, the month that is refetched with the scope kept, the CSV of C15.
let server;
let page;
const employee = { email: 'employee@people.example', password: 'people-employee-1' };
const manager = { email: 'manager@people.example', password: 'people-manager-1' };
const director = { email: 'director@people.example', password: 'people-director-1' };
const hr = { email: 'hr@people.example', password: 'people-hr-1' };
const newhire = { email: 'newhire@people.example', password: 'people-newhire-1' };
const allowed = /status of (401|409|422)|[/]api[/](leave|inbox|saved-views|delegations|employee-options)[/]?/;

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

async function signOutAndIn(user, landing = 'Home') {
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-out") || document.querySelector("#sign-in")', 'the shell or the sign-in page');
  if (await page.evaluate('!!document.querySelector("#sign-out")')) {
    await page.click('#sign-out');
    await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  }
  await signIn(page, server.url, user, landing);
}

async function request(cookie, type, from, to) {
  const made = await api(server.url, cookie, 'POST', '/api/leave/requests', { type, startDate: from, endDate: to, reason: 'S11b' });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  return made.body.id;
}

async function decide(cookie, id, approve = true) {
  const done = await api(server.url, cookie, 'POST', `/api/leave/requests/${id}/decision`, { approve, comment: '' });
  assert.ok(done.status < 300, JSON.stringify(done.body));
}

// The marks of the matrix: one per person and day; the rows that have any.
const marked = `Array.from(new Set(Array.from(document.querySelectorAll('[data-absence]')).map(m => m.closest('tr, [role=row]')).filter(Boolean)))`;

async function openCalendar() {
  await page.navigate(server.url + '/leave/calendar');
  await page.wait('document.querySelector("h1")?.textContent.includes("Absence calendar")', 'the calendar');
  await page.wait('document.querySelector("[role=grid], table") && document.body.innerText.includes("June 2026")', 'the matrix of June');
}

async function nextMonth() {
  await page.click('#calendar-next');
  await page.wait('document.body.innerText.includes("July 2026")', 'July');
  await page.wait('!document.querySelector("[aria-busy=true]")', 'the matrix to settle');
}

async function chooseScope(label) {
  await page.click('#calendar-scope');
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(o => o.textContent.trim().startsWith(${JSON.stringify(label)}))`, 'the option ' + label);
  await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).find(o => o.textContent.trim().startsWith(${JSON.stringify(label)})).click()`);
  await page.wait(`document.querySelector('#calendar-scope')?.textContent.includes(${JSON.stringify(label)})`, 'the scope ' + label);
}

test('J3 and the matrix: an approved request marks the row of the person on its days; a private type reads by who looks', { timeout: 240000 }, async () => {
  const mine = await sessionCookie(server.url, employee.email, employee.password);
  const theirs = await sessionCookie(server.url, manager.email, manager.password);
  await request(mine, 'sick', '2026-06-11', '2026-06-12');
  const vacation = await request(mine, 'vacation', '2026-07-13', '2026-07-15');
  await decide(theirs, vacation);
  await signOutAndIn(manager);
  await openCalendar();
  const rowOf = name => `Array.from(document.querySelectorAll('tr, [role=row]')).find(r => r.textContent.includes(${JSON.stringify(name)}) && r.querySelector('[data-absence]'))`;
  // The manager reads the real type of a private leave.
  await page.wait(`!!${rowOf('Maja Lunde')}`, "the row of Maja with marks");
  const sick = await page.evaluate(`Array.from(${rowOf('Maja Lunde')}.querySelectorAll('[data-absence]')).map(m => m.dataset.absence + ':' + m.title)`);
  assert.deepEqual(sick.map(x => x.split(':')[0]), ['2026-06-11', '2026-06-12'], JSON.stringify(sick));
  assert.ok(sick.every(x => x.includes('Sick leave')), 'the manager sees the real type: ' + sick);
  // July: the next month is asked for again, and the scope stays "My team".
  await nextMonth();
  const days = await page.evaluate(`Array.from(${rowOf('Maja Lunde')}.querySelectorAll('[data-absence]')).map(m => m.dataset.absence)`);
  for (const day of ['2026-07-13', '2026-07-14', '2026-07-15']) assert.ok(days.includes(day), 'marked on ' + day + ': ' + days);
  const asked = await page.evaluate("performance.getEntriesByType('resource').map(e => e.name).filter(n => n.includes('/api/leave/calendar'))");
  assert.ok(asked.some(n => n.includes('from=2026-07-01') && n.includes('scope=team')), 'the next month is fetched with the scope: ' + asked.join(' '));
  assert.ok(await page.evaluate("document.querySelector('#calendar-scope').textContent.includes('My team')"), 'the scope is kept');
  // The footer counts the people away on a day.
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('The department in July: every person away has a row with a mark, nothing is cut with "+n more"', { timeout: 240000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  // The largest department that fits in 60 people and has someone away in July.
  const departments = (await api(server.url, cookie, 'GET', '/api/departments')).body.items.filter(d => d.employeeCount > 0).sort((x, y) => y.employeeCount - x.employeeCount);
  let api60, chosen;
  for (const d of departments) {
    const got = await api(server.url, cookie, 'GET', `/api/leave/calendar?from=2026-07-01&to=2026-07-31&scope=department&department=${d.id}`);
    if (got.status === 200 && got.body.absences.length > 0) { api60 = got; chosen = d; break; }
  }
  assert.ok(api60, 'a department with someone away in July');
  const away = new Set(api60.body.absences.map(a => a.employeeId)).size;
  await signOutAndIn(hr);
  await openCalendar();
  await chooseScope(chosen.name);
  const started = Date.now();
  await nextMonth();
  await page.wait(`document.querySelectorAll('[data-absence]').length > 0`, 'marks');
  const drawn = Date.now() - started;
  assert.equal(await page.evaluate(`${marked}.length`), away, 'rows with a mark = people away');
  assert.ok(!(await page.evaluate("/[+]\\d+ more|\\d+ more/.test(document.body.innerText)")), 'no "+n more" anywhere');
  assert.ok(drawn < 3000, 'the matrix of ' + api60.body.total + ' people drew in ' + drawn + ' ms');
  console.log('matrix of', api60.body.total, 'people x 31 days: marks drawn', drawn, 'ms after the click');
});

test('A private type of a colleague reads "Away" for a person who may not see it', { timeout: 180000 }, async () => {
  // HR registers a sick day for a colleague of Maja in her department (not one of her team).
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const mineId = (await api(server.url, cookie, 'GET', '/api/employees?q=Maja%20Lunde')).body.items[0];
  const colleagues = (await api(server.url, cookie, 'GET', `/api/leave/calendar?from=2026-06-01&to=2026-06-30&scope=department&department=${mineId.departmentId}`)).body.people.filter(p => p.id !== mineId.id);
  assert.ok(colleagues.length > 0, 'Maja has colleagues');
  const made = await api(server.url, cookie, 'POST', '/api/leave/requests', { employeeId: colleagues[0].id, type: 'sick', startDate: '2026-06-11', endDate: '2026-06-11', reason: 'S11b' });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  await signOutAndIn(employee);
  await openCalendar();
  await chooseScope('My department');
  await page.wait('document.querySelectorAll("[data-absence]").length > 0', 'marks');
  const titles = await page.evaluate(`Array.from(document.querySelectorAll('[data-absence]')).map(m => (m.closest('tr, [role=row]').textContent.includes('Maja Lunde') ? 'mine:' : 'other:') + m.title)`);
  const others = titles.filter(t => t.startsWith('other:'));
  assert.ok(others.some(t => t.startsWith('other:Away')), 'a colleague is "Away": ' + JSON.stringify(titles.slice(0, 12)));
  assert.ok(!others.some(t => /Sick|Care|Parental/.test(t)), 'no private type of another person is named');
});

const csvPath = '/api/leave/requests/export.csv';

test('C15 The CSV button downloads the list: total + 1 lines, the same filters', { timeout: 180000 }, async () => {
  await signOutAndIn(hr);
  await page.navigate(server.url + '/leave/requests?status=approved');
  await page.wait('document.querySelector("#export-csv")', 'the CSV button');
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const list = (await api(server.url, cookie, 'GET', '/api/leave/requests?status=approved&pageSize=1')).body;
  const file = await page.evaluate(`fetch('${csvPath}?status=approved', { credentials: 'same-origin' }).then(r => r.text().then(t => ({ type: r.headers.get('content-type'), disposition: r.headers.get('content-disposition'), text: t })))`);
  assert.ok(file.type.startsWith('text/csv') && file.disposition.startsWith('attachment'), JSON.stringify(file.type + file.disposition));
  assert.equal(file.text.replace(/^\uFEFF/, '').trim().split(/\r?\n/).length, list.total + 1, 'total + 1 lines');
});

async function typeInto(selector, text) {
  await page.evaluate(`(() => { const c = document.querySelector(${JSON.stringify(selector)}); c.focus(); c.select && c.select(); })()`);
  await page.send('Input.insertText', { text });
}

test('J5 Two steps and a deputy: the manager names the director, the director approves step 1 for the manager, HR step 2', { timeout: 240000 }, async () => {
  const waiting = await request(await sessionCookie(server.url, employee.email, employee.password), 'vacation', '2026-09-07', '2026-09-08');
  await signOutAndIn(manager);
  await page.navigate(server.url + '/settings');
  await page.wait('document.querySelector("#deputy-save")', 'the deputy form');
  await page.click('#deputy-save');
  await see(page, 'Choose who acts for you.');
  await page.wait('document.activeElement?.id === "deputy-person"', 'the focus on the first field that is wrong');
  await page.click('#deputy-person');
  await page.wait('document.querySelector("[role=dialog] input, [role=listbox] input, input[role=combobox]")', 'the search field of the select');
  await page.send('Input.insertText', { text: 'Astrid' });
  await page.wait("Array.from(document.querySelectorAll('[role=option]')).some(o => o.textContent.includes('Astrid Haugen'))", 'Astrid Haugen among the options');
  await page.evaluate("Array.from(document.querySelectorAll('[role=option]')).find(o => o.textContent.includes('Astrid Haugen')).click()");
  await page.wait("document.querySelector('#deputy-person').textContent.includes('Astrid Haugen')", 'the person chosen');
  await typeInto('#deputy-range-from', '2026-06-10');
  await page.key('Tab');
  await typeInto('#deputy-range-to', '2026-06-30');
  await page.key('Tab');
  await page.click('#deputy-save');
  await page.wait("document.body.innerText.includes('Astrid Haugen: 2026-06-10')", 'the deputy in the list');
  const deputies = (await api(server.url, await sessionCookie(server.url, manager.email, manager.password), 'GET', '/api/delegations')).body;
  assert.ok(deputies.some(d => d.delegateName === 'Astrid Haugen' && d.mine && d.active), JSON.stringify(deputies));

  // The request that already waited reaches the director too.
  const early = await sessionCookie(server.url, director.email, director.password);
  const inbox = (await api(server.url, early, 'GET', '/api/inbox?pageSize=200')).body.items;
  assert.ok(inbox.some(i => i.kind === 'leave' && i.id === waiting), 'the waiting request is in the Inbox of the deputy');

  // Twelve days of vacation: the manager's step, then HR's.
  const mine = await sessionCookie(server.url, employee.email, employee.password);
  const id = await request(mine, 'vacation', '2026-10-05', '2026-10-20');
  const boss = await sessionCookie(server.url, director.email, director.password);
  const step = await api(server.url, boss, 'GET', `/api/leave/requests/${id}`);
  assert.equal(step.body.steps.length, 2, 'Manager then HR: ' + JSON.stringify(step.body.steps.map(s => s.label)));
  assert.equal(step.body.canDecide, true, 'the director may decide as the deputy');
  await decide(boss, id);
  await signOutAndIn(director);
  await page.navigate(server.url + `/leave/requests/${id}`);
  await see(page, 'for Henrik Solberg');
  const after = await api(server.url, boss, 'GET', `/api/leave/requests/${id}`);
  assert.equal(after.body.request.status, 'pending', 'HR still has to decide');
  await decide(await sessionCookie(server.url, hr.email, hr.password), id);
  const done = await api(server.url, boss, 'GET', `/api/leave/requests/${id}`);
  assert.equal(done.body.request.status, 'approved');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('The Month view of my team: one event per request, a click opens the drawer; other scopes have no Month', { timeout: 180000 }, async () => {
  await signOutAndIn(manager);
  await openCalendar();
  await page.click('#calendar-view-1');
  await page.wait("document.body.innerText.includes('Maja Lunde: Sick leave')", 'the event of Maja in the month grid');
  await page.evaluate("Array.from(document.querySelectorAll('[role=button], button, [data-event-id], [role=gridcell] *')).find(e => e.textContent.trim().startsWith('Maja Lunde: Sick leave'))?.click()");
  await page.wait("document.body.innerText.includes('Open the request')", 'the drawer with the request');
  await page.key('Escape');
  await chooseScope('My department');
  assert.ok(!(await page.evaluate("!!document.querySelector('#calendar-view')")), 'no view switch outside my team');
  assert.deepEqual(await checkPage(page), []);
});

test('A month chosen in the Month view is the month of the Matrix too, one step ahead and then two back', { timeout: 180000 }, async () => {
  await signOutAndIn(manager);
  await openCalendar();
  const boss = await sessionCookie(server.url, manager.email, manager.password);
  // What the server says of a month, as "person day": the marks of the matrix are the same days.
  const months = { 'July 2026': ['2026-07-01', '2026-07-31'], 'May 2026': ['2026-05-01', '2026-05-31'] };
  for (const [button, presses, month] of [['#calendar-next', 1, 'July 2026'], ['#calendar-previous', 2, 'May 2026']]) {
    await page.click('#calendar-view-1');
    await page.wait('!document.querySelector("[data-absence]")', 'the Month view');
    for (let i = 0; i < presses; i++) await page.click(button);
    await page.wait(`document.body.innerText.includes(${JSON.stringify(month)})`, month);
    await page.click('#calendar-view-0');
    await page.wait('document.querySelector("[data-absence]") && !document.querySelector("[aria-busy=true]")', 'the matrix');
    const [from, to] = months[month];
    const shown = await page.evaluate('Array.from(new Set(Array.from(document.querySelectorAll("[data-absence]")).map(m => m.dataset.absence))).sort()');
    assert.ok(shown.length > 0 && shown.every(d => d >= from && d <= to), `${month}: ${shown}`);
    const cal = (await api(server.url, boss, 'GET', `/api/leave/calendar?scope=team&from=${from}&to=${to}`)).body;
    const away = new Set(cal.absences.map(a => a.employeeId)).size;
    assert.equal(await page.evaluate(`${marked}.length`), away, `the people who are away in ${month}`);
  }
  assert.deepEqual(await checkPage(page), []);
});

test('Speed: a matrix of up to 60 people x 31 days draws within a second of the data', { timeout: 300000 }, async () => {
  const big = await startApp({ seedSize: 'full' });
  const other = await browser({ waitMs: 30000 });
  try {
    await other.navigate(big.url + '/');
    await other.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
    await signIn(other, big.url, hr, 'Home');
    const cookie = await sessionCookie(big.url, hr.email, hr.password);
    const departments = (await api(big.url, cookie, 'GET', '/api/departments')).body.items.filter(d => d.employeeCount > 0 && d.employeeCount <= 60).sort((x, y) => y.employeeCount - x.employeeCount);
    assert.ok(departments.length > 0);
    const largest = departments[0];
    const got = await api(big.url, cookie, 'GET', `/api/leave/calendar?from=2026-07-01&to=2026-07-31&scope=department&department=${largest.id}`);
    assert.equal(got.status, 200, JSON.stringify(got.body).slice(0, 300));
    await other.navigate(big.url + '/leave/calendar?month=2026-07');
    await other.wait('document.querySelector("#calendar-scope")', 'the calendar');
    await other.click('#calendar-scope');
    await other.wait(`Array.from(document.querySelectorAll('[role=option]')).some(o => o.textContent.trim().startsWith(${JSON.stringify(largest.name)}))`, 'the department option');
    const before = Date.now();
    await other.evaluate(`Array.from(document.querySelectorAll('[role=option]')).find(o => o.textContent.trim().startsWith(${JSON.stringify(largest.name)})).click()`);
    await other.wait(`document.querySelectorAll('tbody tr, [role=row]').length > ${Math.min(got.body.total, 20)}`, 'the rows');
    const took = Date.now() - before;
    console.log(`matrix of ${got.body.total} people x 31 days, ${got.body.absences.length} absences: ${took} ms from the pick to the rows`);
    assert.ok(took < 1000, `drawn in ${took} ms`);
    // A group over the limit says how large it is, and the last group does not stand under its name.
    const crowd = (await api(big.url, cookie, 'GET', '/api/departments')).body.items.find(d => d.employeeCount > 60);
    const shown = got.body.people[0].name;
    await other.click('#calendar-scope');
    await other.wait(`Array.from(document.querySelectorAll('[role=option]')).some(o => o.textContent.trim().startsWith(${JSON.stringify(crowd.name)}))`, 'the large department');
    await other.evaluate(`Array.from(document.querySelectorAll('[role=option]')).find(o => o.textContent.trim().startsWith(${JSON.stringify(crowd.name)})).click()`);
    await see(other, 'the calendar shows at most 60. Choose a smaller group.');
    assert.ok(!(await other.evaluate('document.querySelector("main").innerText')).includes(shown), 'the people of the last group are gone');
  } finally {
    await other.close();
    await big.close();
  }
});
