// Campus browser cases for the gradebook's side panel, cell conflict and final grades (S17): J4 and the first part of J10.
// Its own server and browser, so the register and absence-log cases of browser-teaching.test.mjs have not changed Yusuf Farah's absence.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, signIn, problems, englishBrowser } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp({ args: ['--clock-stopped'] });
  page = await browser({ waitMs: 20000 });
  await englishBrowser(page);
});

after(async () => {
  await page?.close();
  await server?.close();
});

const expected = /status of 40[139]|status of 422|Failed to load resource/;
const ctrl = process.platform === 'darwin' ? 4 : 2;

const typeKey = async (character) => {
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: character, text: character, unmodifiedText: character, windowsVirtualKeyCode: character.toUpperCase().charCodeAt(0) });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: character, windowsVirtualKeyCode: character.toUpperCase().charCodeAt(0) });
  await page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
};

const gridCell = (row, column) => `document.querySelectorAll('#gradebook-grid [role=row]')[${row}].querySelectorAll('[role=gridcell]')[${column}]`;
const columnOfHeader = (title) => page.evaluate(`[...document.querySelectorAll('#gradebook-grid [role=columnheader]')].findIndex((h) => h.innerText.includes(${JSON.stringify(title)}))`);

const clickGradeCell = async (row, column) => {
  const spot = await page.evaluate(`(() => { ${gridCell(row, column)}.scrollIntoView({ block: 'center', inline: 'center' }); const r = ${gridCell(row, column)}.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...spot, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...spot, button: 'left', clickCount: 1 });
  await page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
};


// Waits on what the server holds, not on a toast: an older "Scores saved" still on screen (or fading out) must not pass for the reply of this save.
const serverHolds = async (sectionId, token, check, what) => {
  const until = Date.now() + 60000;
  for (;;) {
    const book = (await api(server.url, token, 'GET', `/api/sections/${sectionId}/gradebook`)).body;
    if (check(book)) return book;
    assert.ok(Date.now() < until, 'the server to hold ' + what);
    await new Promise((r) => setTimeout(r, 250));
  }
};

// ---- J4 cell conflict and the side panel (S17)

const clickByText = async (selector, text) => {
  await page.wait(`[...document.querySelectorAll(${JSON.stringify(selector)})].some((e) => e.innerText.includes(${JSON.stringify(text)}))`, `"${text}" in ${selector}`);
  await page.evaluate(`[...document.querySelectorAll(${JSON.stringify(selector)})].find((e) => e.innerText.includes(${JSON.stringify(text)})).click()`);
};

test('J4 gradebook conflict: a cell saved through the API meanwhile; the resolver lists it; keep mine saves; a flag-only edit in the side panel is saved', { timeout: 180000 }, async () => {
  const ingrid = await apiSignIn(server.url, people.ingrid);
  const astrid = await apiSignIn(server.url, people.astrid);
  const row = (await api(server.url, ingrid, 'GET', '/api/gradebooks')).body.items.find((r) => r.name === 'Mathematics 10-2');
  await signIn(page, server.url, people.ingrid, `/gradebook/${row.id}`);
  await see(page, 'Scores: Mathematics 10-2');
  await page.wait('document.querySelectorAll("#gradebook-grid [role=gridcell]").length > 20', 'the grid rows');
  const gb = (await api(server.url, ingrid, 'GET', `/api/sections/${row.id}/gradebook`)).body;
  const test4 = gb.assessments.find((a) => a.title === 'Test 4');
  const empty = gb.students.findIndex((s) => !s.scores.some((c) => c.assessmentId === test4.id && c.pointsX10 !== null));
  assert.ok(empty >= 0, 'a student without a Test 4 score');
  const column = await columnOfHeader('Test 4');

  // Ingrid types 15 in the empty cell (not saved yet); someone else saves 11 there through the API
  await clickGradeCell(empty + 1, column);
  await typeKey('1');
  await typeKey('5');
  await page.key('Enter');
  await page.wait(`document.querySelector('#gradebook-status').innerText.includes('1 unsaved cell.')`, 'one unsaved cell');
  const other = await api(server.url, astrid, 'PUT', `/api/sections/${row.id}/scores`, { cells: [{ studentId: gb.students[empty].studentId, assessmentId: test4.id, pointsX10: 110, flag: 'none', version: 0 }] });
  assert.equal(other.status, 200);

  await page.key('s', ctrl);
  await page.wait('!!document.querySelector("#gradebook-conflict")', 'the resolver');
  const resolver = await page.evaluate('document.querySelector("#gradebook-conflict").innerText');
  assert.ok(resolver.includes('Test 4'), 'the resolver names the cell: ' + resolver);
  await clickByText('#gradebook-conflict label', 'Yours');
  await page.wait('document.querySelector("#gradebook-conflict").innerText.includes("0 unresolved")', 'the choice');
  await page.wait('[...document.querySelectorAll("#gradebook-conflict button")].some((b) => b.innerText.includes("Apply") && !b.disabled)', 'Apply enabled');
  await clickByText('#gradebook-conflict button', 'Apply');
  const after = await serverHolds(row.id, ingrid, (b) => b.students[empty].scores.find((c) => c.assessmentId === test4.id)?.pointsX10 === 150, 'her 15.0 in the cell');
  await page.wait(`document.querySelector('#gradebook-status').innerText.includes('No unsaved cells')`, 'the save drawn');
  const cell = after.students[empty].scores.find((c) => c.assessmentId === test4.id);
  assert.equal(cell.pointsX10, 150, 'the API holds hers');

  // a flag-only edit: focus a Test 4 cell with no score, choose "Excused" in the panel
  const free = after.students.findIndex((s) => !s.scores.some((c) => c.assessmentId === test4.id && (c.pointsX10 !== null || c.flag !== 'none')));
  await clickGradeCell(free + 1, column);
  await page.wait('!!document.querySelector("#gradebook-panel-title")', 'the side panel');
  await clickByText('#gradebook-panel label', 'Excused');
  await page.wait(`document.querySelector('#gradebook-status').innerText.includes('1 unsaved cell.')`, 'the flag makes the page dirty');
  await page.wait('document.querySelector("#gradebook-save").disabled === false', 'Save enabled');
  await page.evaluate('document.querySelector("#gradebook-save").click()');
  const flagged = await serverHolds(row.id, ingrid, (b) => b.students[free].scores.find((c) => c.assessmentId === test4.id)?.flag === 'excused', 'the Excused flag');
  assert.equal(flagged.students[free].scores.find((c) => c.assessmentId === test4.id).flag, 'excused');
  await page.wait(`document.querySelector('#gradebook-status').innerText.includes('No unsaved cells')`, 'the save drawn');
  assert.deepEqual(problems(page, expected), []);
});

// ---- the testers' findings

test('campus-1-5 a score typed in a cell flagged Excused takes the flag away and is stored; choosing Excused empties the cell', { timeout: 180000 }, async () => {
  const ingrid = await apiSignIn(server.url, people.ingrid);
  const row = (await api(server.url, ingrid, 'GET', '/api/gradebooks')).body.items.find((r) => r.name === 'Mathematics 10-2');
  const gb = (await api(server.url, ingrid, 'GET', `/api/sections/${row.id}/gradebook`)).body;
  const test4 = gb.assessments.find((a) => a.title === 'Test 4');
  const cellIn = (book, student) => book.students[student].scores.find((c) => c.assessmentId === test4.id);
  let excused = gb.students.findIndex((s, i) => cellIn(gb, i)?.flag === 'excused');
  if (excused < 0) {
    excused = gb.students.findIndex((s, i) => (cellIn(gb, i)?.pointsX10 ?? null) === null);
    const set = await api(server.url, ingrid, 'PUT', `/api/sections/${row.id}/scores`, { cells: [{ studentId: gb.students[excused].studentId, assessmentId: test4.id, pointsX10: null, flag: 'excused', version: cellIn(gb, excused)?.version ?? 0 }] });
    assert.equal(set.status, 200, JSON.stringify(set.body));
  }
  await signIn(page, server.url, people.ingrid, `/gradebook/${row.id}`);
  await see(page, 'Scores: Mathematics 10-2');
  await page.wait('document.querySelectorAll("#gradebook-grid [role=gridcell]").length > 20', 'the grid rows');
  const column = await columnOfHeader('Test 4');
  await clickGradeCell(excused + 1, column);
  await typeKey('2');
  await typeKey('0');
  await page.key('Enter');
  await page.wait(`document.querySelector('#gradebook-status').innerText.includes('1 unsaved cell.')`, 'one unsaved cell');
  await page.key('s', ctrl);
  const stored = await serverHolds(row.id, ingrid, (b) => cellIn(b, excused)?.pointsX10 === 200, 'the typed 20.0');
  assert.equal(cellIn(stored, excused).flag, 'none');
  await page.wait(`document.querySelector('#gradebook-status').innerText.includes('No unsaved cells')`, 'nothing left to save');
  await see(page, '1 cell');

  await clickGradeCell(excused + 1, column);
  await clickByText('#gradebook-panel label', 'Excused');
  await page.wait(`!${gridCell(excused + 1, column)}.innerText.includes('20')`, 'the score to go from the cell');
  await clickByText('#gradebook-panel label', 'None');
  await page.wait(`${gridCell(excused + 1, column)}.innerText.includes('20')`, 'the saved score to come back');
  assert.deepEqual(problems(page, expected), []);
});

test('campus-1-9 and 2-17: the report card gives the mark 1 no credits, as the transcript does; the grades report tells the courses of two years apart', { timeout: 150000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  let found;
  for (let id = 1; id < 80; id++) {
    const full = (await api(server.url, astrid, 'GET', `/api/report-cards/${id}`)).body;
    const failed = full.lines?.find((l) => l.mark === '1');
    if (failed) { found = { full, failed }; break; }
  }
  assert.ok(found, 'a card with the mark 1');
  assert.equal(found.failed.credits, 0, JSON.stringify(found.failed));

  await signIn(page, server.url, people.astrid, '/reports/grades');
  // the text version of the chart: a row per course
  const courses = `[...document.querySelectorAll('table')].find((t) => t.innerText.includes('ENG9'))`;
  await page.wait(`!!${courses}`, 'the courses of the chart');
  const names = await page.evaluate(`[...${courses}.querySelectorAll('tbody tr')].map((r) => r.cells[0].textContent.trim())`);
  assert.ok(names.includes('ENG9') && names.includes('ENG10'), names.join(', '));
  assert.equal(new Set(names).size, names.length, 'no course name stands twice: ' + names.join(', '));
  assert.deepEqual(problems(page, expected), []);
});

// ---- J10 first part: final grades and Submit (S17)

test('campus-f1-4: a typed score that cannot be saved counts as unsaved in the status line, and leaving asks', { timeout: 120000 }, async () => {
  const ingrid = await apiSignIn(server.url, people.ingrid);
  const book = (await api(server.url, ingrid, 'GET', '/api/gradebooks')).body.items.find((g) => g.name === 'Mathematics 10-2');
  assert.ok(book, 'a gradebook that is open');
  await signIn(page, server.url, people.ingrid, `/gradebook/${book.id}`);
  await page.wait('document.querySelectorAll("#gradebook-grid [role=row]").length > 2', 'the grid');
  const column = await page.evaluate(`(() => { const cells = [...document.querySelectorAll('#gradebook-grid [role=row]')[1].querySelectorAll('[role=gridcell]')]; return cells.findIndex((c, i) => i > 0 && c.getAttribute('aria-readonly') !== 'true'); })()`);
  await clickGradeCell(1, column);
  for (const c of '999') await typeKey(c);
  await page.key('Enter');
  await see(page, '1 cell cannot be saved until it is corrected.');
  assert.ok(!(await page.evaluate('document.querySelector("#gradebook-status").innerText')).includes('No unsaved cells'));
  await clickByText('nav a', 'Rooms');
  await see(page, 'Leave without saving?');
  assert.equal(await page.evaluate('location.pathname'), `/gradebook/${book.id}`);
  await clickByText('[role=alertdialog] button, [role=dialog] button', 'Leave');
  await page.wait('location.pathname === "/rooms"', 'the rooms');
  assert.deepEqual(problems(page, expected), []);
});

test('J10 final grades: Yusuf Farah\'s suggestion is IV with his absence share; a mark that differs without a reason disables Submit and names the row; Submit makes the Scores tab read-only', { timeout: 180000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  const sections = (await api(server.url, astrid, 'GET', '/api/gradebooks')).body.items.filter((r) => r.name.startsWith('Physics 11'));
  let target;
  for (const s of sections) {
    const book = (await api(server.url, astrid, 'GET', `/api/sections/${s.id}/final-grades`)).body;
    if (book.rows.some((r) => r.lastName === 'Farah')) target = { s, book };
  }
  assert.ok(target, 'a Physics section with Yusuf Farah');
  const yusuf = target.book.rows.find((r) => r.lastName === 'Farah');
  assert.equal(yusuf.suggestion, 'IV');
  await signIn(page, server.url, people.astrid, `/gradebook/${target.s.id}`);
  await see(page, 'Scores: ' + target.s.name);
  await clickByText('[role=tab]', 'Final grades');
  await page.wait('document.querySelectorAll("#final-grid [role=gridcell]").length > 6', 'the final grades grid');
  const text = await page.evaluate('document.querySelector("#final-grid").innerText');
  const line = text.split('\n').join(' ');
  assert.ok(/Yusuf Farah/.test(line) && /IV/.test(line), 'Yusuf Farah with IV: ' + line.slice(0, 300));
  assert.ok(line.includes(`${(yusuf.absenceBp / 100).toFixed(1)} %`), 'his absence share is shown');

  // change his mark to 3 with no reason: the alert names the row and Submit is disabled
  const header = await page.evaluate(`[...document.querySelectorAll('#final-grid [role=columnheader]')].findIndex((h) => h.innerText.includes('Final mark'))`);
  const rowIndex = target.book.rows.findIndex((r) => r.lastName === 'Farah') + 1;
  const spot = await page.evaluate(`(() => { const c = document.querySelectorAll('#final-grid [role=row]')[${rowIndex}].querySelectorAll('[role=gridcell]')[${header}]; c.scrollIntoView({ block: 'center', inline: 'center' }); const r = c.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...spot, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...spot, button: 'left', clickCount: 1 });
  await typeKey('3');
  await page.key('Enter');
  await page.wait('!!document.querySelector("#final-reasons")', 'the reason alert');
  assert.ok((await page.evaluate('document.querySelector("#final-reasons").innerText')).includes('Yusuf Farah'), 'the alert names Yusuf Farah');
  assert.equal(await page.evaluate('document.querySelector("#final-submit").disabled'), true, 'Submit is disabled');

  // back to the suggestion: Submit saves the marks first, then submits
  await clickByText('#final-grid [role=gridcell]', 'IV').catch(() => {});
  await page.key('z', ctrl);
  await page.wait('!document.querySelector("#final-reasons")', 'the alert gone after undo');
  await page.wait('document.querySelector("#final-submit").disabled === false', 'Submit enabled');
  await page.evaluate('document.querySelector("#final-submit").click()');
  await see(page, 'Submitted to the office');
  const stored = (await api(server.url, astrid, 'GET', `/api/sections/${target.s.id}/final-grades`)).body;
  assert.equal(stored.gradeStatus, 'submitted');
  assert.equal(stored.rows.find((r) => r.lastName === 'Farah').finalMark, 'IV');
  await clickByText('[role=tab]', 'Scores');
  await page.wait('!!document.querySelector("#gradebook-readonly")', 'the read-only note on Scores');
  assert.ok((await page.evaluate('document.querySelector("#gradebook-readonly").innerText')).includes('with the office'), 'the reason is shown');
  assert.equal(await page.evaluate('document.querySelector("#gradebook-save")?.disabled ?? true'), true);
  assert.deepEqual(problems(page, expected), []);
});

// ---- J10 second part: return, approve, close the term (S18)

const clickOf = async (expression, what) => {
  await page.wait(`!!(${expression})`, what);
  await page.evaluate(`(${expression}).click()`);
};

test('J10 approvals and close: return needs a note, approve selects the next section, the wizard refuses Next while a section is open, the close leaves draft report cards', { timeout: 240000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  const termList = (await api(server.url, astrid, 'GET', '/api/terms')).body;
  const term = (Array.isArray(termList) ? termList : termList.items).find((t) => t.status === 'grading');
  assert.ok(term, 'a term in grading');
  const books = async () => {
    const all = [];
    for (let pageNo = 1; ; pageNo++) {
      const reply = (await api(server.url, astrid, 'GET', `/api/gradebooks?term=${term.id}&pageSize=100&page=${pageNo}`)).body;
      all.push(...reply.items);
      if (all.length >= reply.total) return all;
    }
  };
  const english = (await books()).find((r) => r.name === 'English 9-2');
  const physics = (await books()).find((r) => r.name.startsWith('Physics 11') && r.gradeStatus === 'submitted');
  assert.ok(english && physics, 'English 9-2 and a submitted Physics 11 section');

  await signIn(page, server.url, people.astrid, '/grades/approvals');
  await see(page, 'Sections that teachers have submitted');
  const queueItem = (id) => `document.getElementById('approvals-queue-item-${id}')`;
  await clickOf(queueItem(english.id), 'the English 9-2 queue item');
  await page.wait('!!document.querySelector("#approvals-note")', 'the detail');
  assert.ok((await page.evaluate('document.querySelector("#approvals-distribution") ? 1 : 0')) === 1, 'the distribution chart');

  // Return with no note is refused on the page, nothing is sent
  await page.evaluate('document.querySelector("#approvals-return").click()');
  await see(page, 'Write a note for the teacher.');
  assert.equal((await api(server.url, astrid, 'GET', `/api/sections/${english.id}/final-grades`)).body.gradeStatus, 'submitted');
  await page.text('#approvals-note', 'Check the lab marks');
  await page.evaluate('document.querySelector("#approvals-return").click()');
  await page.wait(`!document.body.innerText.includes('Write a note for the teacher.') && !${queueItem(english.id)}`, 'English 9-2 gone from the queue');
  const returned = (await api(server.url, astrid, 'GET', `/api/sections/${english.id}/final-grades`)).body;
  assert.equal(returned.gradeStatus, 'returned');
  assert.equal(returned.gradeNote, 'Check the lab marks');

  // the next section of the queue is selected, without a click
  await page.wait('!!document.querySelector("#approvals-approve")', 'the next section is selected');
  assert.ok((await page.evaluate('document.querySelector("#approvals-approve").closest("section, div[role=region], article, div").parentElement.innerText')).includes('Mathematics 11-1'), 'Mathematics 11-1 follows English 9-2');
  await clickOf(queueItem(physics.id), 'the Physics queue item');
  await page.wait(`document.body.innerText.split(${JSON.stringify(physics.name)}).length > 2`, 'the Physics detail');
  await page.evaluate('document.querySelector("#approvals-approve").click()');
  await page.wait(`!${queueItem(physics.id)}`, 'the approved section left the queue');
  assert.equal((await api(server.url, astrid, 'GET', `/api/sections/${physics.id}/final-grades`)).body.gradeStatus, 'approved');

  // the returned note shows on the gradebook
  await page.send('Page.navigate', { url: `${server.url}/gradebook/${english.id}` });
  await page.wait('!!document.querySelector("#gradebook-returned")', 'the returned note on the gradebook');
  assert.ok((await page.evaluate('document.querySelector("#gradebook-returned").innerText')).includes('Check the lab marks'));

  // the wizard: Next is refused while a section is not approved, and the blocker links to it
  await page.send('Page.navigate', { url: `${server.url}/terms/${term.id}/close` });
  await page.wait('!!document.querySelector("#close-blockers")', 'the blockers');
  assert.equal(await page.evaluate('document.querySelector("#close-next").disabled'), true, 'Next is disabled');
  assert.ok(await page.evaluate('[...document.querySelectorAll("#close-blockers a")].some((a) => /^\\/gradebook\\/\\d+$/.test(a.getAttribute("href")))'), 'a blocker links to its gradebook');

  // the API refuses the close with the list
  const refused = await api(server.url, astrid, 'POST', `/api/terms/${term.id}/close`, { issuedOn: '2026-12-18', signatory: 'Astrid Lund', publish: false });
  assert.equal(refused.status, 409);
  assert.equal(refused.body.code, 'sectionsNotApproved');

  // approve every other section through the API
  for (const r of await books()) {
    if (r.gradeStatus === 'approved') continue;
    const base = `/api/sections/${r.id}`;
    if (r.gradeStatus !== 'submitted') {
      const book = (await api(server.url, astrid, 'GET', `${base}/final-grades`)).body;
      if (book.rows.length > 0) {
        const rows = book.rows.map((x) => { const mark = x.finalMark || x.suggestion || '4'; return { studentId: x.studentId, finalMark: mark, reason: mark === x.suggestion ? '' : (x.reason || 'Set by the office'), comment: x.comment, version: x.version }; });
        const saved = await api(server.url, astrid, 'PUT', `${base}/final-grades`, { rows });
        assert.equal(saved.status, 200, `${r.name}: ${JSON.stringify(saved.body)}`);
      }
      const submitted = await api(server.url, astrid, 'POST', `${base}/grades/submit`, {});
      assert.equal(submitted.status, 200, `${r.name}: ${JSON.stringify(submitted.body)}`);
    }
    assert.equal((await api(server.url, astrid, 'POST', `${base}/grades/approve`, {})).status, 200, r.name);
  }

  await page.send('Page.navigate', { url: `${server.url}/terms/${term.id}/close` });
  await page.wait('!!document.querySelector("#close-ready")', 'every section approved');
  await page.evaluate('document.querySelector("#close-next").click()');
  await page.wait('!!document.querySelector("#close-term-issuedon")', 'step 2');
  await page.text('#close-term-issuedon', '2026-12-18');
  await page.text('#close-term-signatory', 'Astrid Lund');
  await page.evaluate('document.querySelector("#close-next").click()');
  await page.wait('!!document.querySelector("#close-confirm")', 'step 3');
  await page.evaluate('document.querySelector("#close-next").click()');
  await page.wait('!!document.querySelector("#close-done")', 'the term is closed');
  const status = (await api(server.url, astrid, 'GET', `/api/terms/${term.id}/close-status`)).body;
  assert.equal(status.status, 'closed');
  assert.ok(status.cards > 0, 'draft report cards exist');
  assert.deepEqual(problems(page, expected), []);
});

// ---- J10 third part: publish a group's report cards and print one (S19); runs after the close above

test('J10 report cards: Marte publishes the cards of one group, the print route has no shell, shows the API\'s marks and, in Norwegian, Norwegian labels', { timeout: 240000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const terms = (await api(server.url, marte, 'GET', '/api/terms')).body;
  const term = (Array.isArray(terms) ? terms : terms.items).filter((t) => t.status === 'closed').sort((x, y) => (x.startsOn < y.startsOn ? 1 : -1))[0];
  const listing = (await api(server.url, marte, 'GET', `/api/report-cards?term=${term.id}`)).body;
  const group = listing.groups.find((g) => g.draft > 0);
  assert.ok(group, 'a group with draft cards');

  await signIn(page, server.url, people.marte, '/report-cards');
  await page.wait(`!!document.querySelector("#cards-show-${group.groupId}")`, 'the group rows');
  await see(page, 'Report cards');
  await page.evaluate(`document.querySelector("#cards-show-${group.groupId}").click()`);
  await page.wait('!!document.querySelector("a[href^=\\"/report-cards/\\"]")', 'the cards of the group');
  await page.evaluate(`document.querySelector("#cards-publish-${group.groupId}").click()`);
  await page.wait('[...document.querySelectorAll("button")].some((b) => b.innerText.trim() === "Publish" && b.id !== "cards-publish-all" && !b.id.startsWith("cards-publish-"))', 'the confirmation');
  await page.evaluate('[...document.querySelectorAll("button")].find((b) => b.innerText.trim() === "Publish" && !b.id.startsWith("cards-publish-")).click()');
  for (let i = 0; i < 40; i++) {
    const now = (await api(server.url, marte, 'GET', `/api/report-cards?term=${term.id}`)).body;
    if (now.groups.find((g) => g.groupId === group.groupId).draft === 0) break;
    await new Promise((r) => setTimeout(r, 250));
  }
  const after = (await api(server.url, marte, 'GET', `/api/report-cards?term=${term.id}&group=${group.groupId}`)).body;
  assert.ok(after.items.every((i) => i.status === 'published'));
  assert.ok(after.groups.some((g) => g.groupId !== group.groupId && g.draft > 0), 'another group is still in draft');

  const card = (await api(server.url, marte, 'GET', `/api/report-cards/${after.items[0].id}`)).body;
  await page.send('Page.navigate', { url: `${server.url}/print/report-card/${card.id}` });
  await page.wait('!!document.querySelector("#print-lines")', 'the printed card');
  assert.equal(await page.evaluate('!!document.querySelector("nav, [role=navigation], header[role=banner]")'), false, 'no shell');
  const printed = await page.evaluate('[...document.querySelectorAll("#print-lines tbody tr")].map((r) => [...r.querySelectorAll("td")].map((c) => c.innerText.trim()))');
  assert.deepEqual(printed.map((r) => [r[0], r[3]]), card.lines.map((l) => [l.courseTitle, l.mark]));
  await see(page, 'Lessons undocumented');

  // Norwegian: the labels are Norwegian, the marks the same
  const { userAgent } = await page.send('Browser.getVersion');
  await page.send('Network.setUserAgentOverride', { userAgent, acceptLanguage: 'nb-NO' });
  await page.evaluate('localStorage.removeItem("campus.preferences")');
  await page.send('Page.navigate', { url: `${server.url}/print/report-card/${card.id}` });
  await page.wait('!!document.querySelector("#print-lines")', 'the printed card in Norwegian');
  await see(page, 'Timer med udokumentert fravær');
  const printedNb = await page.evaluate('[...document.querySelectorAll("#print-lines tbody tr")].map((r) => r.querySelectorAll("td")[3].innerText.trim())');
  assert.deepEqual(printedNb, card.lines.map((l) => l.mark));
  await englishBrowser(page);
  assert.deepEqual(problems(page, expected), []);
});
