// T1, the tour of the README (the demo script of plan section 1): eight steps in order, as one journey, on one
// server. Each step has cases of its own in the other files; this one proves that they fit together.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, checkPage, englishBrowser, goto, people, problems, see, signIn } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  await englishBrowser(page);
});

after(async () => {
  await page?.close();
  await server?.close();
});

const expected = /status of 40[139]|status of 422|Failed to load resource/;
const ctrl = process.platform === 'darwin' ? 4 : 2;
const frames = () => page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
const present = (selector) => page.wait(`!!document.querySelector(${JSON.stringify(selector)})`, selector);
const press = async (selector) => { await present(selector); await page.evaluate(`document.querySelector(${JSON.stringify(selector)}).click()`); await frames(); };
const choose = async (selector, label) => { await page.click(selector); await page.click('[role=option]', label); };
const get = async (person, path) => (await api(server.url, await apiSignIn(server.url, person), 'GET', path)).body;
const typeKey = async (character) => {
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: character, text: character, unmodifiedText: character, windowsVirtualKeyCode: character.toUpperCase().charCodeAt(0) });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: character, windowsVirtualKeyCode: character.toUpperCase().charCodeAt(0) });
  await frames();
};
const clickCell = async (grid, row, column) => {
  const cell = `document.querySelectorAll('${grid} [role=row]')[${row}].querySelectorAll('[role=gridcell]')[${column}]`;
  const spot = await page.evaluate(`(() => { ${cell}.scrollIntoView({ block: 'center', inline: 'center' }); const r = ${cell}.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...spot, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...spot, button: 'left', clickCount: 1 });
  await frames();
};

test('T1 the tour: register, gradebook, final grades, approval, timetable, waiting list and the guardian portal in one journey', { timeout: 280000 }, async () => {
  // 1 and 2: the teacher takes the register of the lesson that runs, by keyboard
  await signIn(page, server.url, people.ingrid, '/');
  await see(page, 'Register not taken');
  const due = (await get(people.ingrid, '/api/attendance/day?date=2026-12-14')).items.find((l) => l.section === 'Mathematics 10-2' && l.state === 'missing');
  await page.click(`a[href="/attendance/lessons/${due.id}"]`);
  await present('#register-grid [role=gridcell]');
  await clickCell('#register-grid', 1, 1);
  await typeKey('A');
  await page.key('Enter');
  await page.key('ArrowDown');
  await typeKey('L');
  await page.key('Tab');
  await typeKey('1');
  await typeKey('0');
  await page.key('Enter');
  await page.key('s', ctrl);
  await see(page, 'Register saved');

  // 3: g then b, the gradebook, a pasted column
  await page.evaluate('document.getElementById("app-shell").focus()');
  await typeKey('g');
  await typeKey('b');
  await page.wait('location.pathname === "/gradebook"', 'the gradebooks from the keys');
  const maths = (await get(people.ingrid, '/api/gradebooks')).items.find((r) => r.name === 'Mathematics 10-2');
  await page.click(`a[href="/gradebook/${maths.id}"]`);
  await page.wait('document.querySelectorAll("#gradebook-grid [role=gridcell]").length > 20', 'the scores');
  const test4 = await page.evaluate(`[...document.querySelectorAll('#gradebook-grid [role=columnheader]')].findIndex((h) => h.innerText.includes('Test 4'))`);
  await clickCell('#gradebook-grid', 1, test4);
  await page.evaluate(`(() => { const t = document.activeElement; t.value = '12\\n14\\n16\\n18\\n20'; t.dispatchEvent(new InputEvent('input', { inputType: 'insertFromPaste', bubbles: true })); })()`);
  await page.wait(`document.querySelector('#gradebook-status').innerText.includes('5 unsaved cells')`, 'five unsaved cells');
  assert.ok((await page.evaluate(`document.querySelector('#gradebook-status').innerText`)).includes('Class average after save'));
  await page.key('s', ctrl);
  await see(page, 'Scores saved');

  // 4: the final grades go to the office
  await page.click('[role=tab]', 'Final grades');
  await present('#final-grid [role=gridcell]');
  await page.wait('document.querySelector("#final-submit").disabled === false', 'every student has a mark');
  await press('#final-submit');
  await see(page, 'Submitted to the office');

  // 5: the registrar approves, and the next section is selected
  await signIn(page, server.url, people.marte, '/grades/approvals');
  await press(`#approvals-queue-item-${maths.id}`);
  await present('#approvals-distribution');
  await press('#approvals-approve');
  await page.wait(`!document.querySelector('#approvals-queue-item-${maths.id}')`, 'Mathematics 10-2 to leave the queue');
  await present('#approvals-approve');
  assert.equal((await get(people.marte, `/api/sections/${maths.id}/final-grades`)).gradeStatus, 'approved');

  // 6: the palette opens the timetable; a move into a taken room is refused with the reason and a free slot is taken
  await page.key('k', ctrl);
  await present('[role=dialog] input');
  await page.send('Input.insertText', { text: 'timetable' });
  await see(page, 'Go to timetable');
  await page.key('Enter');
  await page.wait('location.pathname === "/timetable"', 'the timetable from the palette');
  const day = '2026-12-16';
  const free = (await get(people.marte, `/api/timetable?from=${day}&to=${day}`)).lessons.filter((l) => l.status === 'scheduled' && l.roomId && l.length === 1);
  const lesson = free[0];
  const other = free.find((l) => l.period !== lesson.period && l.room !== lesson.room && l.building === lesson.building);
  const rooms = await get(people.marte, '/api/rooms');
  await goto(page, `${server.url}/timetable?date=${day}&building=${lesson.building}`);
  await press(`#timetable-event-${lesson.id}`);
  await press('#lesson-action-move');
  await present('#lesson-period');
  await choose('#lesson-period', `Period ${other.period}`);
  await choose('#lesson-room', `${other.room} (${(rooms.items ?? rooms).find((r) => r.code === other.room).capacity})`);
  await page.click('#lesson-save');
  await see(page, 'The room is taken then by');
  await page.click('#lesson-suggestion-0');
  await page.wait('!document.querySelector("#lesson-suggestion-0")', 'the free slot to be used');
  assert.equal((await get(people.marte, `/api/timetable?from=${day}&to=2026-12-18`)).lessons.find((l) => l.id === lesson.id)?.status, 'moved');

  // 7: a full section with a waiting list
  const term = (await get(people.marte, '/api/terms')).find((t) => t.status === 'open');
  const chemistry = (await get(people.marte, `/api/sections?term=${term.id}&q=Chemistry`)).items.find((s) => s.name === 'Chemistry 11-1');
  await goto(page, `${server.url}/sections/${chemistry.id}`);
  await press('[id^=section-drop-]');
  await see(page, 'Next on the waiting list: Jonas Lie');
  await page.click('[role=alertdialog] button', 'Drop');
  await see(page, 'Jonas Lie moved up from the waiting list');

  // 8: the guardian sees the children, reports tomorrow, has no staff page, and reads it all in Norwegian
  await signIn(page, server.url, people.kari, '/');
  await see(page, 'Your children');
  await see(page, 'Magnus');
  const emma = (await get(people.kari, '/api/portal/children')).items.find((c) => c.firstName === 'Emma' || c.name?.startsWith('Emma'));
  const card = (await get(people.kari, `/api/portal/children/${emma.id}/report-cards`)).items[0];
  await page.click(`#portal-open-${emma.id}`);
  await page.click('[role=tab]', 'Report cards');
  await page.click(`#portal-card-${card.id}`);
  await present('#print-lines');
  await goto(page, `${server.url}/portal/absence`);
  await present('#portal-absence-form');
  await choose('#portal-absence-child', 'Emma Haugen');
  await page.text('#portal-absence-period-from', '2026-12-15');
  await page.text('#portal-absence-period-to', '2026-12-15');
  await choose('#portal-absence-reason', 'Illness');
  await page.click('#portal-absence-save');
  await see(page, 'The school has your report');
  await goto(page, `${server.url}/students`);
  await see(page, 'No access');
  await goto(page, `${server.url}/settings`);
  await page.click('label, [role=radio]', 'Norsk');
  await see(page, 'Innstillinger');
  await page.click('label, [role=radio]', 'Mørk');
  await page.wait(`(() => { const c = getComputedStyle(document.body).backgroundColor.match(/\\d+/g).map(Number); return (c[0] + c[1] + c[2]) / 3 < 100; })()`, 'a dark page');
  await goto(page, `${server.url}/`);
  await see(page, 'Barna dine');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, expected), []);
});
