import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, see, api, sessionCookie, checkPage, problems, frames, type } from './server.mjs';

// Two people change the same thing. The page is read first, then somebody else saves through the
// API, then the page saves: it is refused once, says what is new, and the next save goes through.
let server;
let page;
const roles = ['employee', 'manager', 'hr', 'payroll', 'admin'];
const cookies = {};
const allowed = /status of (401|409)/;

before(async () => {
  server = await startApp();
  for (const who of roles) cookies[who] = await sessionCookie(server.url, `${who}@people.example`, `people-${who}-1`);
  page = await browser({ waitMs: 20000 });
  await page.navigate(server.url + '/');
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const get = async (who, route) => (await api(server.url, cookies[who], 'GET', route)).body;
const department = async id => (await get('admin', `/api/departments/${id}`)).department;
async function put(who, route, body) {
  const answer = await api(server.url, cookies[who], 'PUT', route, body);
  assert.equal(answer.status, 200, `${route}: ${JSON.stringify(answer.body)}`);
  return answer.body;
}

// The page as this person: the session of the API is the session of the page.
async function open(who, path, ready) {
  await page.navigate('about:blank');
  const [name, ...value] = cookies[who].split('; ')[0].split('=');
  await page.send('Network.setCookie', { name, value: value.join('='), url: server.url, path: '/', httpOnly: true });
  await page.navigate(server.url + path);
  await page.wait(`!!document.querySelector(${JSON.stringify(ready)})`, `${ready} on ${path}`);
  await frames(page);
}

const focused = id => page.wait(`document.activeElement?.id === ${JSON.stringify(id)}`, `the focus on ${id}`);
const inView = selector => page.wait(`(() => { const r = document.querySelector(${JSON.stringify(selector)})?.getBoundingClientRect(); return r && r.top >= 0 && r.bottom <= innerHeight; })()`, `${selector} on the screen`);
const looks = async () => { assert.deepEqual(await checkPage(page), []); assert.deepEqual(problems(page, allowed), []); };

// The dialogs and forms that go on from the current record.
async function refusedOnce(save, box, lines) {
  await page.click(save);
  await focused(box);
  await inView('#' + box);
  const said = await page.evaluate(`document.getElementById('${box}').innerText`);
  for (const line of ['Someone else saved this first', ...lines]) assert.ok(said.includes(line), `${line} in: ${said}`);
  await looks();
}

test('Department: a newer version comes into the dialog, the typed value stays, and the next save goes through', { timeout: 180000 }, async () => {
  const { name, parentId, headId, hrPartnerId, version } = await department(2);
  const other = { name, parentId, headId, hrPartnerId, version };
  await open('admin', '/org/2', '#org-edit');
  await page.click('#org-edit');
  await page.wait('document.querySelector("#department-cost-center")', 'the dialog');
  await page.text('#department-cost-center', 'CC888');
  await put('hr', '/api/departments/2', { ...other, costCenter: 'CC777', minCoveragePercent: 63 });
  await refusedOnce('#department-save', 'department-conflict', ['Cost center is now CC777. Saving changes it to CC888.', 'Minimum coverage (%) is now 63.']);
  await page.click('#department-save');
  await page.wait('!document.querySelector("#department-save")', 'the dialog to close');
  const now = await department(2);
  assert.deepEqual([now.costCenter, now.minCoveragePercent, now.version], ['CC888', 63, version + 2]);
});

test('Department: a dialog that is given up and opened again starts from the current record', { timeout: 180000 }, async () => {
  const d = await department(3);
  await open('admin', '/org/3', '#org-edit');
  await page.click('#org-edit');
  await page.wait('document.querySelector("#department-cost-center")', 'the dialog');
  await page.text('#department-cost-center', 'CC111');
  await put('hr', '/api/departments/3', { name: d.name, parentId: d.parentId, headId: d.headId, hrPartnerId: d.hrPartnerId, minCoveragePercent: d.minCoveragePercent, costCenter: 'CC999', version: d.version });
  await refusedOnce('#department-save', 'department-conflict', ['Cost center is now CC999.']);
  await page.click('#department-cancel');
  const discard = `[...document.querySelectorAll('[role=dialog] button, [role=alertdialog] button')].find(b => b.textContent.trim() === 'Discard')`;
  await page.wait(discard, 'the question');
  await page.evaluate(`${discard}.click()`);
  await page.wait('!document.querySelector("#department-save")', 'the dialog to close');
  await page.click('#org-edit');
  await page.wait('document.querySelector("#department-cost-center")?.value === "CC999"', 'the current cost center');
  assert.equal(await page.evaluate('!!document.querySelector("#department-conflict")?.innerText.trim()'), false, 'the message is gone');
  await page.text('#department-cost-center', 'CC222');
  await page.click('#department-save');
  await page.wait('!document.querySelector("#department-save")', 'the dialog to close');
  assert.equal((await department(3)).costCenter, 'CC222');
});

test('Leave policy and account: the same, in the drawer and in the dialog', { timeout: 240000 }, async () => {
  const policies = async () => (await get('admin', '/api/leave/policies?type=vacation')).items.find(p => p.country === 'SE' && p.type === 'vacation');
  const policy = await policies();
  await open('admin', '/leave/policies', '#edit-policy-SE');
  await page.click('#edit-policy-SE');
  await page.wait('document.querySelector("#policy-notice")', 'the drawer');
  await page.text('#policy-notice', '3');
  const { annualC, extraFromAge, extraC, carryExpiry, halfDays, minNoticeDays, maxDays, negativeLimitC, version } = policy;
  await put('hr', `/api/leave/policies/${policy.id}`, { annualC, extraFromAge, extraC, carryCapC: 700, carryExpiry, halfDays, minNoticeDays, maxDays, negativeLimitC, version });
  await refusedOnce('#policy-save', 'policy-conflict', ['Largest carry-over (days) is now 7.\n']);
  await page.click('#policy-save');
  await page.wait('!document.querySelector("#policy-save")', 'the drawer to close');
  assert.deepEqual([(await policies()).carryCapC, (await policies()).minNoticeDays], [700, 3]);

  const accounts = async () => (await get('admin', '/api/users?pageSize=100')).items;
  const account = (await accounts()).find(a => a.role === 'employee' && a.active);
  await open('admin', '/admin/users', `#edit-user-${account.id}`);
  await page.click(`#edit-user-${account.id}`);
  await page.wait('document.querySelector("#account-active")', 'the dialog');
  await page.evaluate('document.querySelector("#account-active").click()');
  await put('admin', `/api/users/${account.id}`, { role: 'hr', active: true, version: account.version });
  await refusedOnce('#account-save', 'account-conflict', ['Role is now HR']);
  await page.click('#account-save');
  await page.wait('!document.querySelector("#account-save")', 'the dialog to close');
  const now = (await accounts()).find(a => a.id === account.id);
  assert.deepEqual([now.role, now.active], ['hr', false]);
});

test('Review form, cycle and goal: what was written stays and the next save goes through', { timeout: 300000 }, async () => {
  const draft = (await get('employee', '/api/reviews/mine')).mine.find(f => f.cycleName === '2027 goals check-in');
  const form = await get('employee', `/api/review-forms/${draft.id}`);
  await open('employee', `/reviews/forms/${draft.id}`, '#save-review');
  const area = await page.evaluate(`[...document.querySelectorAll('label')].find(l => l.textContent.startsWith('Strengths')).htmlFor`);
  await page.text('#' + area, 'Written here');
  await put('employee', `/api/review-forms/${draft.id}`, { overall: 0, summary: 'Written there', strengths: '', growth: '', competencies: form.competencies.map(c => ({ competency: c.competency, rating: c.rating, comment: c.comment })), version: form.version });
  await refusedOnce('#save-review', 'review-conflict', ['Summary is now Written there.']);
  await page.click('#save-review');
  await see(page, 'The draft was saved.');
  const saved = await get('employee', `/api/review-forms/${draft.id}`);
  assert.deepEqual([saved.summary, saved.strengths], ['Written there', 'Written here']);

  const made = await api(server.url, cookies.hr, 'POST', '/api/review-cycles', { name: 'Pilot', periodFrom: '2027-01-01', periodTo: '2027-06-30', selfDue: '2027-07-10', managerDue: '2027-07-20', calibrationDue: '2027-07-30', audience: '' });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  await open('admin', `/reviews/cycles/${made.body.id}/edit`, '#review-cycle-name');
  await page.wait('document.querySelector("#review-cycle-name").value === "Pilot"', 'the cycle in the form');
  await page.text('#review-cycle-name', 'Pilot of the admin');
  const { name, periodFrom, periodTo, selfDue, managerDue, calibrationDue, audience, version } = made.body;
  await put('hr', `/api/review-cycles/${made.body.id}`, { name, periodFrom, periodTo, selfDue: '2027-07-12', managerDue, calibrationDue, audience, version });
  await refusedOnce('#save-cycle', 'review-cycle-conflict', ['Self reviews due is now']);
  await page.click('#save-cycle');
  await page.wait(`location.pathname === '/reviews/cycles/${made.body.id}'`, 'the saved cycle');
  const cycle = (await get('hr', `/api/review-cycles/${made.body.id}`)).cycle;
  assert.deepEqual([cycle.name, cycle.selfDue], ['Pilot of the admin', '2027-07-12']);

  const goal = (await get('employee', '/api/goals')).items[0];
  await open('employee', '/people/20/reviews', `#goal-update-${goal.id}`);
  await page.click(`#goal-update-${goal.id}`);
  await page.wait('document.querySelector("#goal-note")', 'the drawer');
  await page.text('#goal-note', 'From the employee');
  await api(server.url, cookies.manager, 'POST', `/api/goals/${goal.id}/updates`, { progress: 95, status: goal.status, note: 'From the manager', version: goal.version }).then(a => assert.ok(a.status < 300, JSON.stringify(a.body)));
  await page.click('#goal-save');
  await see(page, 'Someone else changed this goal first');
  await see(page, '95 %');
  await focused('goal-said');
  await page.click('#goal-save');
  await page.wait(`document.querySelector('#goal-history')?.innerText.includes('From the employee')`, 'the update in the history');
  const after = (await get('employee', '/api/goals')).items.find(g => g.id === goal.id);
  assert.equal(after.progress, 95, 'the slider nobody touched here follows the newer value');
  await looks();
});

test('Goal title in the table: a refused title can be read, sent again as it is, and Cancel shows the current one', { timeout: 300000 }, async () => {
  const goal = async () => (await get('employee', '/api/goals')).items[0];
  const { id } = await goal();
  const text = '#goal-title-' + id + '-display';
  const button = name => `[...document.querySelectorAll('main td button')].find(b => b.textContent.trim() === '${name}')`;
  const rename = async title => { const g = await goal(); await put('manager', `/api/goals/${id}`, { title, description: g.description, dueDate: g.dueDate, version: g.version }); };
  const write = async (mine, theirs) => {
    await page.click(text);
    await page.wait(`document.activeElement?.id === 'goal-title-${id}'`, 'the editor');
    await page.text('#goal-title-' + id, mine);
    await rename(theirs);
    await page.key('Enter');
    await see(page, `“${theirs}”`);
    await page.wait(button('Try again'), 'the button that sends it again');
    // The whole message is inside its column, and the title after it.
    assert.equal(await page.evaluate(`(() => { const cell = document.querySelector('${text}').closest('td'); const box = cell.getBoundingClientRect(); const said = [...cell.querySelectorAll('span')].find(e => !e.children.length && e.textContent.includes('Try again to save your title.') && e.getBoundingClientRect().width > 1); const r = said.getBoundingClientRect(); return r.right <= box.right && r.bottom <= box.bottom && said.closest('td').scrollWidth <= cell.clientWidth; })()`), true, 'the message is cut');
    await looks();
  };
  const stored = async title => { await page.wait(`document.querySelector('${text}')?.innerText.trim() === ${JSON.stringify(title)} && !${button('Cancel')}`, 'the saved title'); assert.equal((await goal()).title, title); };
  await open('employee', '/people/20/reviews', text);
  await write('Mine one', 'Theirs one');
  await page.evaluate(`${button('Try again')}.click()`);
  await stored('Mine one');
  // Enter on the refused text sends it as well.
  await write('Mine two', 'Theirs two');
  await page.click(text);
  await page.wait(`document.activeElement?.id === 'goal-title-${id}'`, 'the editor again');
  await page.key('Enter');
  await stored('Mine two');
  await write('Mine three', 'Theirs three');
  await page.evaluate(`${button('Cancel')}.click()`);
  await stored('Theirs three');
  await looks();
});

// The sheets: a cell by the name of its row, typed with keys.
async function write(grid, name, column, text) {
  const cell = `[...document.querySelectorAll('#${grid} [role=row]')].find(r => r.textContent.includes(${JSON.stringify(name)}))?.querySelectorAll('[role=gridcell],[role=rowheader]')[${column}]`;
  await page.wait(cell, `the cell of ${name}`);
  const at = await page.evaluate(`(() => { const e = ${cell}; e.scrollIntoView({ block: 'center', inline: 'center' }); const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  for (const kind of ['mousePressed', 'mouseReleased']) await page.send('Input.dispatchMouseEvent', { type: kind, ...at, button: 'left', clickCount: 1 });
  await frames(page);
  await type(page, text);
  await page.key('Enter');
  await frames(page);
}

const enabled = save => page.wait(`document.querySelector('${save}:not([disabled]):not([aria-disabled=true])')`, `${save} to be free`);

// The mark stands in the cell that was typed in, with the value of the other person.
async function marked(save, grid, text) {
  await page.click(save);
  await page.wait(`document.activeElement?.closest('#${grid} [role=gridcell]')?.innerText.includes(${JSON.stringify(text)})`, `the focus in the cell that says ${text}`);
  assert.equal(await page.evaluate(`[...document.querySelectorAll('#${grid} [role=gridcell]')].filter(c => c.innerText.includes('Changed by someone else')).length`), 1, 'one cell is marked');
  await see(page, 'choose whose values to use');
  await looks();
}

test('Calibration: a note both wrote is marked on the note and can be kept or replaced without touching the rating', { timeout: 300000 }, async () => {
  const route = '/api/review-cycles/4/calibration';
  const rows = (await get('hr', route)).rows;
  const [one, two] = rows;
  const note = async (row, text) => put('hr', route, { rows: [{ employeeId: row.employeeId, final: row.final, potential: row.potential, note: text, version: row.version }] });
  const names = async () => (await get('hr', route)).rows.filter(r => [one.employeeId, two.employeeId].includes(r.employeeId)).map(r => [r.final, r.note]);
  await open('admin', '/reviews/cycles/4/calibration', '#calibration-grid [role=gridcell]');
  await write('calibration-grid', one.name, 7, 'From admin');
  await write('calibration-grid', two.name, 7, 'Another row');
  await note(one, 'From HR');
  await marked('#calibration-save', 'calibration-grid', 'The note is now From HR.');
  await page.click('#sheet-keep-mine');
  await enabled('#calibration-save');
  await page.click('#calibration-save');
  await see(page, '2 notes saved.');
  assert.deepEqual(await names(), [[one.final, 'From admin'], [two.final, 'Another row']]);

  // The other answer: the new value is taken, and the other row still waits for its save.
  const now = (await get('hr', route)).rows;
  await write('calibration-grid', one.name, 7, 'Second of admin');
  await write('calibration-grid', two.name, 7, 'Another row again');
  await note(now[0], 'Second of HR');
  await marked('#calibration-save', 'calibration-grid', 'The note is now Second of HR.');
  await page.click('#sheet-take-theirs');
  await enabled('#calibration-save');
  await page.click('#calibration-save');
  await see(page, '1 note saved.');
  assert.deepEqual(await names(), [[one.final, 'Second of HR'], [two.final, 'Another row again']]);
});

test('Bands and pay round: a midpoint and a note are saved after a conflict without a new minimum or salary', { timeout: 300000 }, async () => {
  const bands = async () => (await get('payroll', '/api/pay/bands?currency=NOK')).rows;
  const band = (await bands())[1];
  const middle = (band.midMinor / 100) | 0;
  await open('admin', '/pay/bands', '#bands-grid [role=gridcell]');
  const family = await page.evaluate(`document.querySelectorAll('#bands-grid [role=row]')[2].querySelectorAll('[role=gridcell],[role=rowheader]')[0].innerText.trim()`);
  await write('bands-grid', family + '2', 3, String(middle + 2000));
  await put('payroll', '/api/pay/bands', { currency: 'NOK', rows: [{ id: band.id, minMinor: band.minMinor, midMinor: (middle + 1000) * 100, maxMinor: band.maxMinor, version: band.version }] });
  await marked('#bands-save', 'bands-grid', 'The midpoint is now');
  await page.click('#sheet-keep-mine');
  await enabled('#bands-save');
  await page.click('#bands-save');
  await see(page, '1 band saved.');
  const stored = (await bands()).find(b => b.id === band.id);
  assert.deepEqual([stored.minMinor, stored.midMinor], [band.minMinor, (middle + 2000) * 100]);
  // The new value taken is what the server has: nothing is left to save.
  await write('bands-grid', family + '2', 3, String(middle + 4000));
  await put('payroll', '/api/pay/bands', { currency: 'NOK', rows: [{ id: band.id, minMinor: band.minMinor, midMinor: (middle + 3000) * 100, maxMinor: band.maxMinor, version: stored.version }] });
  await marked('#bands-save', 'bands-grid', 'The midpoint is now');
  await page.click('#sheet-take-theirs');
  await page.wait(`!document.querySelector('#sheet-take-theirs') && !document.body.innerText.includes('Unsaved changes')`, 'nothing unsaved');

  const round = (await get('payroll', '/api/pay/rounds')).items[0];
  const sheet = await get('manager', `/api/pay/rounds/${round.id}`);
  const line = sheet.lines.find(l => l.canEdit);
  const lineNow = async () => (await get('manager', `/api/pay/rounds/${round.id}`)).lines.find(l => l.employeeId === line.employeeId);
  await open('manager', `/pay/rounds/${round.id}`, '#round-grid [role=gridcell]');
  const column = await page.evaluate(`[...document.querySelectorAll('#round-grid [role=columnheader]')].findIndex(h => h.innerText.trim().startsWith('Note'))`);
  await write('round-grid', line.name, column, 'From the manager');
  await put('hr', `/api/pay/rounds/${round.id}/lines`, { rows: [{ employeeId: line.employeeId, proposedMinor: line.proposedMinor, note: 'From HR', version: line.version }] });
  await marked('#round-save', 'round-grid', 'The note is now From HR.');
  await page.click('#sheet-keep-mine');
  await enabled('#round-save');
  await page.click('#round-save');
  await see(page, '1 line saved.');
  assert.deepEqual([(await lineNow()).note, (await lineNow()).proposedMinor], ['From the manager', line.proposedMinor]);
});

test('At 390 px the view and the focus go to the card where the versions are chosen, and back to the button', { timeout: 300000 }, async () => {
  await page.setViewport(390, 844, { mobile: true });
  try {
    const start = '2026-10-05';
    const made = await api(server.url, cookies.employee, 'POST', '/api/leave/requests', { type: 'vacation', startDate: start, endDate: '2026-10-06', reason: '' });
    assert.equal(made.status, 201, JSON.stringify(made.body));
    const path = `/leave/requests/${made.body.id}/edit`;
    await open('employee', path, '#leave-note');
    await page.text('#leave-note', 'From the phone');
    await put('employee', `/api/leave/requests/${made.body.id}`, { type: 'vacation', startDate: start, endDate: '2026-10-06', reason: 'From the desk', version: made.body.version });
    await page.click('#send-leave');
    await focused('leave-conflict-said');
    await inView('#leave-conflict-said');
    await see(page, 'Choose the values to keep at the top of the page.');
    await looks();
    // A second press by the button comes back to the card.
    await page.click('#send-leave');
    await focused('leave-conflict-said');
    await inView('#leave-conflict-said');
    await page.evaluate(`[...document.querySelectorAll('#leave-conflict-card button')].find(b => b.textContent.trim() === 'Cancel').click()`);
    await focused('send-leave');

    const person = await get('admin', '/api/employees/36');
    await open('admin', '/people/36/edit', '#employee-private-phone');
    await page.text('#employee-private-phone', '+47 922 22 222');
    await put('hr', '/api/employees/36', { version: person.version, privatePhone: '+47 911 11 111' });
    await page.click('#save-employee');
    await focused('employee-conflict-said');
    await inView('#employee-conflict-said');
    const mine = `[...document.querySelectorAll('#employee-conflict-card button')].find(b => b.textContent.trim() === 'Use all yours')`;
    await page.wait(mine, 'the versions');
    await page.evaluate(`${mine}.click()`);
    const apply = `[...document.querySelectorAll('#employee-conflict-card button')].find(b => b.textContent.trim() === 'Apply resolved values')`;
    await page.wait(`${apply} && !${apply}.disabled`, 'the merged values');
    await page.evaluate(`${apply}.click()`);
    await page.wait(`location.pathname === '/people/36'`, 'the saved record');
    assert.equal((await get('admin', '/api/employees/36')).privatePhone, '+47 922 22 222');
  } finally {
    await page.setViewport(1280, 860);
  }
});
