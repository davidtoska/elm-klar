// The way on after something went wrong (campus-g2-1 and g2-2): a late save that is refused shows the record as it
// is now and the next save works, a list of a form that could not be read is read again, a refusal is told once, and a
// press whose answer was lost can be pressed again.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, toast, goto, signIn, loseAnswer, checkPage, problems, englishBrowser } from './server.mjs';

let server, page, url, astrid;
before(async () => {
  server = await startApp();
  url = server.url;
  astrid = await apiSignIn(url, people.astrid);
  page = await browser({ waitMs: 20000 });
  await englishBrowser(page);
});
after(async () => {
  await page?.close();
  await server?.close();
});

const clean = () => assert.deepEqual(problems(page, /status of 409|Failed to load resource/), []);
const settled = () => page.wait('!document.querySelector("[aria-busy=true]")', 'the page to finish loading');
const value = (selector, part) => page.wait(`document.querySelector(${JSON.stringify(selector)})?.value.includes(${JSON.stringify(part)})`, `"${part}" in ${selector}`);
const focused = (selector) => page.wait(`document.activeElement === document.querySelector(${JSON.stringify(selector)})`, `the focus in ${selector}`);
const read = async (route) => (await api(url, astrid, 'GET', route)).body;
const write = async (method, route, body) => {
  const reply = await api(url, astrid, method, route, body);
  assert.equal(reply.status, 200, `${method} ${route}: ${JSON.stringify(reply.body)}`);
  return reply.body;
};
const refused = () => see(page, 'Your change was not saved');

// One page with a list and a dialog: `theirs(n)` is the other person's save, `edit` opens the dialog.
async function lateSave({ edit, field, save, cancel, reload, theirs, shown, mine, saved }) {
  await page.click(edit);
  await page.wait(`!!document.querySelector('${field}')`, 'the dialog');
  await theirs(1);
  await page.text(field, mine);
  await page.click(save);
  await refused();
  // the list behind the dialog is read again, so closing and opening starts from the other person's save
  await page.wait(`document.querySelector('main').innerText.includes(${JSON.stringify(shown(1))})`, 'the list with their change');
  await page.click(cancel);
  await page.wait(`!document.querySelector('${field}')`, 'the dialog to close');
  await page.click(edit);
  await value(field, shown(1));
  // and without closing: "Load again" shows the record as it is, and the next save works
  await theirs(2);
  await page.text(field, mine);
  await page.click(save);
  await refused();
  await page.click(reload);
  await value(field, shown(2));
  await focused(field);
  await page.text(field, mine);
  await page.click(save);
  await toast(page, saved);
}

test('the price list: a late save is refused, and the next one is saved', { timeout: 120000 }, async () => {
  const item = async () => (await read('/api/fee-items')).find((i) => i.name === 'Activity fee');
  const { id } = await item();
  await signIn(page, url, people.henrik, '/fees/items');
  await lateSave({
    edit: `#fee-edit-${id}`, field: '#fee-amount', save: '#fee-save', cancel: '#fee-cancel', reload: '#fee-reload', saved: 'Price saved', mine: '1820',
    shown: (n) => `1,8${n}5.00`,
    theirs: async (n) => { const now = await item(); await write('PUT', `/api/fee-items/${id}`, { version: now.version, name: now.name, amountMinor: 180500 + n * 1000, active: true }); },
  });
  assert.equal((await item()).amountMinor, 182000);
  clean();
});

test('the users: a late save is refused, and the next one is saved', { timeout: 120000 }, async () => {
  const user = async () => (await read('/api/users?pageSize=100&q=jonas.berg')).items[0];
  const { id } = await user();
  await signIn(page, url, people.astrid, '/admin/users');
  await lateSave({
    edit: `#user-edit-${id}`, field: '#user-name', save: '#user-save', cancel: '#user-cancel', reload: '#user-reload', saved: 'User saved', mine: 'Jonas Berg',
    shown: (n) => `Jonas Berg the ${n}.`,
    theirs: async (n) => { const now = await user(); await write('PUT', `/api/users/${id}`, { version: now.version, name: `Jonas Berg the ${n}.`, email: now.email, role: now.role, active: true }); },
  });
  assert.equal((await user()).name, 'Jonas Berg');
  clean();
});

test('the absence notices: a late save is refused and the next one saved; a deleted notice leaves the list', { timeout: 120000 }, async () => {
  const list = async () => (await read('/api/absence-notices?pageSize=25')).items;
  await signIn(page, url, people.marte, '/attendance/notices');
  await page.wait('!!document.querySelector("[id^=notice-edit-]")', 'the notices');
  const id = Number(await page.evaluate('document.querySelector("[id^=notice-edit-]").id.slice(12)'));
  const notice = async () => (await list()).find((n) => n.id === id);
  const theirs = async (n) => {
    const now = await notice();
    await write('PUT', `/api/absence-notices/${id}`, { version: now.version, studentId: now.studentId, from: now.from, to: now.to, reason: now.reason, text: `Remark ${n} of the office`, reportedBy: now.reportedBy });
  };
  // the list has no column for the remark, so the reason is what shows there
  await page.click(`#notice-edit-${id}`);
  await page.wait('!!document.querySelector("#notice-text")', 'the drawer');
  await theirs(1);
  await page.text('#notice-text', 'Mine');
  await page.click('#notice-save');
  await refused();
  await settled();
  await page.click('#notice-cancel');
  await page.wait('!document.querySelector("#notice-text")', 'the drawer to close');
  await page.click(`#notice-edit-${id}`);
  await value('#notice-text', 'Remark 1 of the office');
  await theirs(2);
  await page.text('#notice-text', 'Mine');
  await page.click('#notice-save');
  await refused();
  await page.click('#notice-reload');
  await value('#notice-text', 'Remark 2 of the office');
  await page.text('#notice-text', 'Mine');
  await page.click('#notice-save');
  await toast(page, 'Absence notice saved');
  assert.equal((await notice()).text, 'Mine');
  await page.wait('!document.querySelector("#notice-text")', 'the drawer to close');

  await page.click(`#notice-edit-${id}`);
  await page.wait('!!document.querySelector("#notice-text")', 'the drawer');
  await write('DELETE', `/api/absence-notices/${id}`, {});
  await page.click('#notice-save');
  await page.wait(`!document.querySelector('#notice-edit-${id}')`, 'the deleted notice to leave the list');
  clean();
});

test('the gradebook setup: a late save is refused, "Load again" shows it as it is, and the next save works', { timeout: 120000 }, async () => {
  const path = '/api/sections/45/gradebook';
  const first = async () => (await read(path)).assessments[0];
  const theirs = async (title) => {
    const book = await read(path);
    await write('PUT', `${path}/setup`, {
      categories: book.categories.map((c) => ({ id: c.id, version: c.version, name: c.name, weight: c.weight, dropLowest: c.dropLowest })),
      assessments: book.assessments.map((a, i) => ({ id: a.id, version: a.version, title: i === 0 ? title : a.title, category: book.categories.findIndex((c) => c.id === a.categoryId), maxPointsX10: a.maxPointsX10, dueOn: a.dueOn, counts: a.counts, published: a.published })),
    });
  };
  await signIn(page, url, people.ingrid, '/gradebook/45/setup');
  await page.wait('[...document.querySelectorAll("#setup-form input")].some((i) => /title/.test(i.id))', 'the setup');
  const title = '#' + await page.evaluate('CSS.escape([...document.querySelectorAll("#setup-form input")].find((i) => /title/.test(i.id)).id)');
  await theirs('Test 1, theirs');
  await page.text(title, 'Test 1, mine');
  await page.click('#setup-save');
  await refused();
  await page.click('#setup-reload');
  await value(title, 'Test 1, theirs');
  await page.wait('!document.querySelector("#setup-reload")', 'the notice to go');
  assert.notEqual(await page.evaluate('document.activeElement.tagName'), 'BODY');
  await page.text(title, 'Test 1, mine');
  await page.click('#setup-save');
  await toast(page, 'Setup saved');
  assert.equal((await first()).title, 'Test 1, mine');
  clean();
});

test('the places of a year level and a message draft: "Load again" and the next save works', { timeout: 120000 }, async () => {
  const board = () => read('/api/applications?yearLevel=8');
  await signIn(page, url, people.astrid, '/admissions?yearLevel=8');
  await page.click('#places-open');
  await page.wait('!!document.querySelector("#intake-places")', 'the dialog');
  const now = await board();
  await write('PUT', '/api/intakes', { version: now.intakeVersion, yearId: now.intakeYearId, yearLevel: 8, places: now.places + 3 });
  await page.text('#intake-places', String(now.places + 7));
  await page.click('#places-save');
  await refused();
  await page.click('#places-reload');
  await value('#intake-places', String(now.places + 3));
  await page.text('#intake-places', String(now.places + 7));
  await page.click('#places-save');
  await page.wait('!document.querySelector("#intake-places")', 'the dialog to close');
  assert.equal((await board()).places, now.places + 7);

  const draft = (await api(url, astrid, 'POST', '/api/messages', { version: 0, subject: 'Trip', body: 'Bring food.', subjectNb: '', bodyNb: '', audience: [{ kind: 'school', id: 0 }] })).body;
  await goto(page, `${url}/messages/${draft.id}`);
  await value('#message-subject', 'Trip');
  await write('PUT', `/api/messages/${draft.id}`, { version: draft.version, subject: 'Trip on Friday', body: 'Bring food.', subjectNb: '', bodyNb: '', audience: [{ kind: 'school', id: 0 }] });
  await page.text('#message-subject', 'Trip, mine');
  await page.click('#message-save');
  await refused();
  await page.click('#message-reload');
  await value('#message-subject', 'Trip on Friday');
  await page.text('#message-subject', 'Trip, mine');
  await page.click('#message-save');
  await toast(page, 'Draft saved');
  assert.equal((await read(`/api/messages/${draft.id}`)).subject, 'Trip, mine');
  clean();
});

// The select with this label: its button, and the text on it.
const select = (label) => `[...document.querySelectorAll('main label, main [id$=-label]')].filter((l) => l.innerText.trim().replace(/\\s*\\*$/, '') === ${JSON.stringify(label)}).map((l) => l.control || document.querySelector('[aria-labelledby~="' + l.id + '"]')).find(Boolean)`;
const mark = async (label) => {
  await page.wait(`!!(${select(label)})`, `the list ${label}`);
  await page.evaluate(`document.querySelectorAll('[data-list]').forEach((e) => e.removeAttribute('data-list')), (${select(label)}).setAttribute('data-list', '')`);
};
const says = (label, text) => page.wait(`(${select(label)})?.innerText.includes(${JSON.stringify(text)})`, `${label} to say "${text}"`);
const offline = async (link) => {
  await settled();
  await page.setOffline(true);
  await page.click(link);
};

test('"Try again" of an edit form reads its lists too', { timeout: 120000 }, async () => {
  const one = (await read('/api/applications?yearLevel=8')).stages.flatMap((s) => s.cards).find((a) => a.lastName === 'Dahl' && a.firstName === 'Sebastian');
  const detail = (await read(`/api/applications/${one.id}`));
  await signIn(page, url, people.marte, '/admissions?yearLevel=8');
  await page.click(`[id*="card-${one.id}"], main button`, 'Sebastian Dahl');
  await page.wait(`!!document.querySelector('a[href="/admissions/${one.id}/edit"]')`, 'the drawer of the application');
  await offline(`a[href="/admissions/${one.id}/edit"]`);
  await see(page, "Can't reach the service");
  await page.setOffline(false);
  await page.click('main button', 'Try again');
  await page.wait('!!document.querySelector("#application-form")', 'the form');
  await says('Year level', String((detail.application ?? detail).yearLevel));
  await page.wait(`!/Could not be loaded|Unknown value/.test(document.querySelector('#application-form').innerText)`, 'the lists');

  await signIn(page, url, people.henrik, '/fees/invoices/92');
  await offline('a[href="/fees/invoices/92/edit"]');
  await see(page, "Can't reach the service");
  await page.setOffline(false);
  await page.click('main button', 'Try again');
  await page.wait('!!document.querySelector("#invoice-form")', 'the form');
  await says('Term', '20');
  await page.wait(`!/Could not be loaded|Unknown value/.test(document.querySelector('#invoice-form').innerText)`, 'the lists');
  clean();
});

test('a new form opened without the network: each list has its own "Try again"', { timeout: 180000 }, async () => {
  await signIn(page, url, people.marte, '/');
  for (const [from, link, form, field, typed, list, option] of [
    ['/admissions?yearLevel=8', 'a[href="/admissions/new"]', '#application-form', '#application-firstname', 'Ada', 'Intake', /20/],
    ['/courses', 'a[href="/courses/new"]', '#course-form', '#course-title', 'Astronomy', 'Department', /Math|Science/],
    ['/students', 'a[href="/students/new"]', '#student-form', '#student-firstname', 'Ada', 'Group', null],
  ]) {
    await goto(page, url + from);
    await offline(link);
    await page.wait(`!!document.querySelector('${form}')`, 'the form');
    await page.text(field, typed);
    await mark(list);
    await page.setOffline(false);
    await page.click('[data-list]');
    await page.wait("[...document.querySelectorAll('button')].some((b) => b.innerText.trim() === 'Try again')", 'the "Try again" of the list');
    await page.click('button', 'Try again');
    // the groups wait for the year of the student, so there the list only stops saying that it failed
    if (list === 'Group') await page.wait("![...document.querySelectorAll('button')].some((b) => b.innerText.trim() === 'Try again')", 'the groups to be read');
    else await page.wait(`[...document.querySelectorAll('[role=option]')].some((o) => ${option}.test(o.innerText))`, 'the choices');
    await value(field, typed);
    assert.deepEqual(await checkPage(page), []);
    await page.key('Escape');
  }
  clean();
});

// ---- a refusal is told once, and what is pressed again after a lost answer

const refusal = (page) => problems(page, /status of 422|Failed to load resource/);
const clickText = async (selector, text) => {
  const found = `[...document.querySelectorAll(${JSON.stringify(selector)})].find((e) => e.innerText.includes(${JSON.stringify(text)}) && !e.disabled)`;
  await page.wait(`!!${found}`, `"${text}" in ${selector}`);
  await page.evaluate(`${found}.click()`);
};
const cell = (grid, row, column) => `document.querySelectorAll('${grid} [role=row]')[${row}].querySelectorAll('[role=gridcell]')[${column}]`;
const typeInCell = async (grid, row, title, typed) => {
  await page.wait(`document.querySelectorAll('${grid} [role=gridcell]').length > 6`, 'the grid');
  const column = await page.evaluate(`[...document.querySelectorAll('${grid} [role=columnheader]')].findIndex((h) => h.innerText.includes(${JSON.stringify(title)}))`);
  assert.ok(column > 0, `the column ${title}`);
  const spot = await page.evaluate(`(() => { const c = ${cell(grid, row, column)}; c.scrollIntoView({ block: 'center', inline: 'center' }); const r = c.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  for (const type of ['mousePressed', 'mouseReleased']) await page.send('Input.dispatchMouseEvent', { type, ...spot, button: 'left', clickCount: 1 });
  await page.wait(`${cell(grid, row, column)}.contains(document.activeElement) && document.activeElement.matches('input, textarea')`, 'the focus in the cell');
  await page.send('Input.insertText', { text: typed });
  await page.wait(`document.activeElement.value?.length === ${typed.length}`, 'the typed text');
  await page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
  await page.key('Enter');
  await page.wait(`${cell(grid, row, column)}.innerText.includes(${JSON.stringify(typed.slice(0, 5).trim())})`, 'the text in the cell');
};
const times = (text, part) => text.split(part).length - 1;

test('the student page: a note, and then the student is withdrawn', { timeout: 120000 }, async () => {
  const student = (await read('/api/students?status=active&pageSize=50')).items[3];
  await signIn(page, url, people.astrid, `/students/${student.id}?tab=notes`);
  await page.wait('!!document.querySelector("#notes-body")', 'the notes');
  await page.click('#notes-body');
  await page.send('Input.insertText', { text: 'Moves in January.' });
  await page.click('#notes-add');
  await page.wait('document.querySelector("#student-notes")?.innerText.includes("Moves in January.")', 'the note');
  await page.click('#student-withdraw');
  await page.wait('!!document.querySelector("#student-withdraw-reason")', 'the question');
  await page.text('#student-withdraw-reason', 'Moves away');
  await clickText('[role=alertdialog] button', 'Withdraw');
  await page.wait('!document.querySelector("[role=alertdialog]")', 'the question to close');
  assert.equal((await read(`/api/students/${student.id}`)).status, 'withdrawn');
  clean();
});

test('the gradebook: a refused score is told once, with its cell', { timeout: 120000 }, async () => {
  const { id } = (await read('/api/gradebooks')).items.find((g) => g.name === 'Mathematics 10-2');
  const path = `/api/sections/${id}/gradebook`;
  const book = await read(path);
  const test4 = book.assessments.find((a) => a.title === 'Test 4');
  const row = book.students.findIndex((s) => !s.scores.some((c) => c.assessmentId === test4.id && c.pointsX10 !== null));
  await signIn(page, url, people.ingrid, `/gradebook/${id}`);
  await typeInCell('#gradebook-grid', row + 1, 'Test 4', '15');
  await see(page, '1 unsaved cell.');
  // somebody lowers the maximum meanwhile, which the page has not heard of
  await write('PUT', `${path}/setup`, {
    categories: book.categories.map((c) => ({ id: c.id, version: c.version, name: c.name, weight: c.weight, dropLowest: c.dropLowest })),
    assessments: book.assessments.map((a) => ({ id: a.id, version: a.version, title: a.title, category: book.categories.findIndex((c) => c.id === a.categoryId), maxPointsX10: a.id === test4.id ? 100 : a.maxPointsX10, dueOn: a.dueOn, counts: a.counts, published: a.published })),
  });
  await page.click('#gradebook-save');
  await page.wait('!!document.querySelector("#gradebook-error")', 'the refusal');
  const text = await page.evaluate('document.querySelector("#gradebook-error").innerText');
  assert.equal(times(text, 'over the maximum'), 1, text);
  assert.ok(text.includes(`Test 4, ${book.students[row].firstName} ${book.students[row].lastName}: `), text);
  assert.deepEqual(refusal(page), []);
});

test('the final grades: a refusal is told once', { timeout: 120000 }, async () => {
  const { id } = (await read('/api/gradebooks')).items.find((g) => g.name.startsWith('Physics 11'));
  await signIn(page, url, people.astrid, `/gradebook/${id}`);
  await clickText('[role=tab]', 'Final grades');
  await typeInCell('#final-grid', 1, 'Comment', 'Long. '.repeat(400));
  await clickText('#final-save', '');
  await page.wait('!!document.querySelector("#final-error")', 'the refusal');
  const text = await page.evaluate('document.querySelector("#final-error").innerText');
  assert.equal(times(text, 'The text is too long.'), 1, text);
  assert.deepEqual(refusal(page), []);
});

test('a message whose send got no answer is sent once, and the next press says so', { timeout: 120000 }, async () => {
  const audience = [{ kind: 'school', id: 0 }];
  const draft = async (subject) => (await api(url, astrid, 'POST', '/api/messages', { version: 0, subject, body: 'Bring skates.', subjectNb: '', bodyNb: '', audience })).body;
  const press = async () => {
    await page.wait('document.querySelector("#message-send")?.disabled === false', 'the button that sends');
    await page.click('#message-send');
    await clickText('[role=alertdialog] button', 'Send the message');
  };
  const lost = async (subject) => {
    const { id } = await draft(subject);
    await signIn(page, url, people.astrid, `/messages/${id}`);
    await value('#message-subject', subject);
    await loseAnswer(page, 'POST', `/api/messages/${id}/send`);
    await press();
    await page.wait('!!document.querySelector("#message-failure") && window.__lost === 200', 'the failure');
    assert.equal((await read(`/api/messages/${id}`)).status, 'sent');
    await page.wait('!document.querySelector("[role=alertdialog]")', 'the question to close');
    return id;
  };
  const id = await lost('Skating day');
  await press();
  await toast(page, 'Message sent');
  await see(page, 'Read by recipients');
  assert.equal((await read(`/api/audit?entity=message&action=message.send&pageSize=100`)).items.filter((e) => e.entityId === id).length, 1);
  clean();

  // what is written after that is another message than the one that went out, and the page does not pretend otherwise
  const other = await lost('Skiing day');
  await page.text('#message-subject', 'Skiing day, changed');
  await press();
  await see(page, 'This message has been sent and can no longer be changed.');
  assert.equal((await read(`/api/messages/${other}`)).subject, 'Skiing day');
  clean();
});

test('a bulk excuse whose answer was lost and that somebody undid is done when it is asked for again', { timeout: 120000 }, async () => {
  const filter = 'from=2026-12-01&to=2026-12-14&status=absent';
  const total = async () => (await read(`/api/attendance/log?${filter}`)).total;
  const before = await total();
  assert.ok(before > 0);
  await signIn(page, url, people.astrid, `/attendance/log?${filter}`);
  await page.wait(`document.querySelectorAll('input[type=checkbox][aria-label^="Select "]').length > 1`, 'the rows');
  await page.evaluate(`document.querySelector('input[type=checkbox][aria-label*="all" i]').click()`);
  await page.text('#log-reason', 'Storm');
  await loseAnswer(page, 'POST', '/api/attendance/log/excuse');
  const press = async () => {
    await page.click('#log-excuse');
    await see(page, `Mark ${before} as excused?`);
    await clickText('[role=alertdialog] button', 'Mark excused');
  };
  await press();
  await page.wait('window.__lost === 200', 'the lost answer');
  await clickText('[role=alertdialog] button', 'Cancel');
  await page.wait('!document.querySelector("[role=alertdialog]")', 'the question to close');
  assert.equal(await total(), 0, 'the first press was heard');
  const batch = (await read('/api/audit?action=attendance.excuse')).items[0].entityId;
  await write('POST', `/api/attendance/batches/${batch}/revert`, {});
  assert.equal(await total(), before);
  await press();
  await toast(page, 'marked as excused');
  assert.equal(await total(), 0, 'the second press was done too');
  clean();
});
