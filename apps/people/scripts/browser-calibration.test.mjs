import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, see, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// Calibration (S20, J14): in "H2 2026" HR changes final ratings in the grid; the chart and the
// nine-box follow the unsaved cells; leaving asks; a fill down over many rows saves as one
// request; a row someone else changed meanwhile comes back marked, the other changes stay.
let server;
let page;
let cookie;
const hr = { email: 'hr@people.example', password: 'people-hr-1' };
const allowed = /status of (401|403|404|409|422)|[/]api[/]review/;
const ctrl = process.platform === 'darwin' ? 4 : 2;
const shift = 8;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  await page.navigate(server.url + '/');
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
  cookie = await sessionCookie(server.url, hr.email, hr.password);
  await signIn(page, server.url, hr, 'Home');
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const frames = () => page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
const cell = (row, column) => `document.querySelectorAll('#calibration-grid [role=row]')[${row}].querySelectorAll('[role=gridcell]')[${column}]`;
const FINAL = 5;

async function clickCell(row, column) {
  const spot = await page.evaluate(`(() => { ${cell(row, column)}.scrollIntoView({ block: 'center', inline: 'center' }); const r = ${cell(row, column)}.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...spot, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...spot, button: 'left', clickCount: 1 });
  await frames();
}

async function typeKey(character) {
  const code = character.toUpperCase().charCodeAt(0);
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: character, text: character, unmodifiedText: character, windowsVirtualKeyCode: code });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: character, windowsVirtualKeyCode: code });
  await frames();
}

async function setFinal(row, value) {
  await clickCell(row, FINAL);
  await typeKey(String(value));
  await page.key('Enter');
}

async function chartText() {
  return page.evaluate(`document.querySelector('#calibration-distribution').innerText + '|' + document.querySelector('#calibration-ninebox').innerText`);
}

async function department() {
  const list = (await api(server.url, cookie, 'GET', '/api/review-cycles/4/calibration')).body.departments;
  return list.find(d => d.name === 'Platform') || list.slice().sort((a, b) => b.count - a.count)[0];
}

async function open(dept) {
  await page.navigate(server.url + `/reviews/cycles/4/calibration`);
  await page.wait('document.querySelectorAll("#calibration-grid [role=gridcell]").length > 8', 'the grid');
  if (dept) {
    const now = await page.evaluate('document.querySelector("#calibration-department")?.value ?? ""');
    void now;
  }
}

test('J14 Calibration: two ratings change, the charts follow, leaving asks, the save is one request and a reload keeps it', { timeout: 300000 }, async () => {
  await open();
  assert.deepEqual(await checkPage(page), []);
  const before = await chartText();
  await page.evaluate(`window.__puts = 0; const o = XMLHttpRequest.prototype.open; XMLHttpRequest.prototype.open = function (m, ...rest) { if (m === 'PUT') window.__puts++; return o.call(this, m, ...rest); };`);
  const first = (await api(server.url, cookie, 'GET', '/api/review-cycles/4/calibration')).body;
  const rows = first.rows;
  const wanted = r => (r.final === 5 ? 1 : 5);
  await setFinal(1, wanted(rows[0]));
  await setFinal(2, wanted(rows[1]));
  await page.wait('document.body.innerText.includes("Unsaved changes")', 'the unsaved mark');
  assert.notEqual(await chartText(), before, 'the charts follow the unsaved cells');
  // the server has not seen anything yet
  const unsaved = (await api(server.url, cookie, 'GET', '/api/review-cycles/4/calibration')).body.rows;
  assert.equal(unsaved[0].final, rows[0].final);
  await page.click('#calibration-save');
  await see(page, '2 ratings saved.');
  await page.wait('document.activeElement?.id === "calibration-said"', 'the focus on the message');
  assert.equal(await page.evaluate('window.__puts'), 1, 'one request');
  const saved = (await api(server.url, cookie, 'GET', '/api/review-cycles/4/calibration')).body.rows;
  assert.equal(saved[0].final, wanted(rows[0]));
  assert.equal(saved[1].final, wanted(rows[1]));
  await page.navigate(server.url + '/reviews/cycles/4/calibration');
  await page.wait('document.querySelectorAll("#calibration-grid [role=gridcell]").length > 8', 'the grid after a reload');
  assert.equal((await page.evaluate(`${cell(1, FINAL)}.innerText`)).trim(), String(wanted(rows[0])));
  assert.deepEqual(problems(page, allowed), []);
});

test('Fill down over the rows of a department saves as one request', { timeout: 300000 }, async () => {
  await open();
  const rows = (await api(server.url, cookie, 'GET', '/api/review-cycles/4/calibration')).body.rows;
  const n = Math.min(10, rows.length);
  assert.ok(n >= 3, 'rows to fill: ' + rows.length);
  await page.evaluate(`window.__puts = 0; const o = XMLHttpRequest.prototype.open; XMLHttpRequest.prototype.open = function (m, ...rest) { if (m === 'PUT') window.__puts++; return o.call(this, m, ...rest); };`);
  await setFinal(1, 2);
  await clickCell(1, FINAL);
  for (let i = 1; i < n; i++) await page.key('ArrowDown', shift);
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'd', modifiers: ctrl, windowsVirtualKeyCode: 68 });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'd', modifiers: ctrl, windowsVirtualKeyCode: 68 });
  await frames();
  await page.wait(`document.body.innerText.includes('Filled')`, 'the fill status');
  await page.click('#calibration-save');
  await page.wait(`document.body.innerText.includes(' ratings saved.')`, 'the save');
  assert.equal(await page.evaluate('window.__puts'), 1, 'one request for the fill');
  const after = (await api(server.url, cookie, 'GET', '/api/review-cycles/4/calibration')).body.rows;
  for (let i = 0; i < n; i++) assert.equal(after[i].final, 2, 'row ' + i);
  assert.deepEqual(problems(page, allowed), []);
});

test('A stale row is marked with the other value and the other changed rows stay unsaved', { timeout: 300000 }, async () => {
  await open();
  const body = (await api(server.url, cookie, 'GET', '/api/review-cycles/4/calibration')).body;
  const rows = body.rows;
  assert.ok(rows.length >= 3);
  const mine = [rows[0], rows[1]];
  await setFinal(1, mine[0].final === 4 ? 3 : 4);
  await setFinal(2, mine[1].final === 4 ? 3 : 4);
  // a second session saves row 1 first
  const other = await api(server.url, cookie, 'PUT', '/api/review-cycles/4/calibration', { rows: [{ employeeId: mine[1].employeeId, final: 1, potential: 'low', note: 'other', version: mine[1].version }] });
  assert.equal(other.status, 200, JSON.stringify(other.body));
  await page.click('#calibration-save');
  await page.wait('document.body.innerText.includes("changed by someone else")', 'the refusal');
  await see(page, 'The rating is now 1.');
  await page.wait("document.activeElement?.closest('#calibration-grid [role=gridcell]')?.innerText.includes('The rating is now 1.')", 'the focus in the marked cell');
  // nothing of mine was saved, the other row still shows my typed value and the page is dirty
  const now = (await api(server.url, cookie, 'GET', '/api/review-cycles/4/calibration')).body.rows;
  assert.equal(now[0].final, mine[0].final, 'the fresh row was not saved either');
  assert.ok(await page.evaluate('document.body.innerText.includes("Unsaved changes")'), 'still unsaved');
  const kept = await page.evaluate(`${cell(1, FINAL)}.innerText.trim().split('\\n')[0]`);
  assert.equal(kept, String(mine[0].final === 4 ? 3 : 4), 'the other row keeps my value');
  // retyping the stale cell hides the problem; the next save goes through with the new version
  await setFinal(2, 5);
  await page.wait('document.querySelector("#calibration-save") && !document.querySelector("#calibration-save").disabled', 'save enabled');
  await page.click('#calibration-save');
  await see(page, '2 ratings saved.');
  const end = (await api(server.url, cookie, 'GET', '/api/review-cycles/4/calibration')).body.rows;
  assert.equal(end[1].final, 5);
  assert.equal(end[0].final, mine[0].final === 4 ? 3 : 4);
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('Leaving with unsaved changes asks', { timeout: 300000 }, async () => {
  await open();
  await setFinal(1, 5);
  await page.wait('document.body.innerText.includes("Unsaved changes")', 'the unsaved mark');
  await page.evaluate(`document.querySelector('a[href="/reviews"]')?.click()`);
  await frames();
  await page.wait('document.querySelector("dialog[open], [role=alertdialog], [role=dialog]") || location.pathname.endsWith("/calibration")', 'the question or the page');
  assert.ok(await page.evaluate('location.pathname.endsWith("/calibration")'), 'still on the page');
  assert.ok(await page.evaluate('!!document.querySelector("dialog[open], [role=alertdialog], [role=dialog]")'), 'the leave question');
});
