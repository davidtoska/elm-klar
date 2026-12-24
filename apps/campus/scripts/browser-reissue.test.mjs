// J22 Reissue, batch print, transcript and the undo of a bulk excuse (S34), with a server of its own:
// the cases change published cards and absence marks that other files read.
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

const expected = /status of 40[1349]|status of 422|Failed to load resource/;
const option = async (text) => {
  await page.wait(`[...document.querySelectorAll('[role=option]')].some((o) => o.innerText.startsWith(${JSON.stringify(text)}))`, `the option ${text}`);
  await page.evaluate(`[...document.querySelectorAll('[role=option]')].find((o) => o.innerText.startsWith(${JSON.stringify(text)})).setAttribute('data-pick', '')`);
  await page.click('[data-pick]');
};

// The latest closed term, Emma Haugen's group and its cards.
const emmasCard = async (cookie) => {
  const terms = (await api(server.url, cookie, 'GET', '/api/terms')).body;
  const term = (Array.isArray(terms) ? terms : terms.items).filter((t) => t.status === 'closed').sort((a, b) => (a.startsOn < b.startsOn ? 1 : -1))[0];
  const emma = (await api(server.url, cookie, 'GET', '/api/students?q=Emma+Haugen')).body.items[0];
  const student = (await api(server.url, cookie, 'GET', `/api/students/${emma.id}`)).body;
  const groups = (await api(server.url, cookie, 'GET', `/api/report-cards?term=${term.id}`)).body.groups;
  const group = groups.find((g) => g.name === emma.group);
  const items = (await api(server.url, cookie, 'GET', `/api/report-cards?term=${term.id}&group=${group.groupId}`)).body.items;
  const id = items.find((i) => i.studentId === emma.id).id;
  return { emma, student, group, term, items, card: (await api(server.url, cookie, 'GET', `/api/report-cards/${id}`)).body };
};

test('J22 reissue: the registrar corrects a mark on a published card with a reason, the old card stays, and the guardian sees the corrected one', { timeout: 120000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const { emma, card } = await emmasCard(marte);
  const line = card.lines[0];
  const mark = line.mark === '2' ? '3' : '2';
  await signIn(page, server.url, people.marte, `/report-cards/${card.id}`);
  await see(page, card.studentName);
  await page.click('#card-reissue');
  await see(page, 'A new card takes the place of this one');

  // an empty form names what is missing and sends nothing
  await page.click('#reissue-save');
  await page.wait('document.querySelectorAll("#reissue-form [aria-invalid=true]").length >= 3', 'the missing fields to be marked');
  assert.deepEqual(await checkPage(page), []);

  await page.click('#reissue-line');
  await option(line.courseTitle);
  await page.wait(`document.querySelector('#reissue-mark').innerText.includes(${JSON.stringify(line.mark)}) || document.querySelector('#reissue-mark').value === ${JSON.stringify(line.mark)}`, 'the mark on the card to be filled in');
  await page.click('#reissue-mark');
  await option(mark);
  await page.text('#reissue-reason', 'The exam was counted twice');
  await page.click('#reissue-save');
  await see(page, 'Corrected on');
  await see(page, 'The exam was counted twice');
  const now = (await emmasCard(marte)).card;
  assert.notEqual(now.id, card.id);
  assert.equal(now.lines[0].mark, mark);
  assert.equal(now.replaces, card.id);
  assert.equal(await page.evaluate('location.pathname'), `/report-cards/${now.id}`);
  assert.deepEqual(await checkPage(page), []);

  // the old card still says what it said, and links to the new one
  await page.click('a', 'See the card it replaces');
  await see(page, 'This card is replaced by a corrected one');
  assert.equal(await page.evaluate('!!document.querySelector("#card-reissue")'), false, 'a replaced card is not corrected again');
  assert.equal((await api(server.url, marte, 'GET', `/api/report-cards/${card.id}`)).body.lines[0].mark, line.mark);

  // a homeroom teacher has no button and the server refuses
  const ingrid = await apiSignIn(server.url, people.ingrid);
  assert.equal((await api(server.url, ingrid, 'POST', `/api/report-cards/${now.id}/reissue`, { version: now.version, reason: 'x', lines: [] })).status, 403);

  await signIn(page, server.url, people.kari, `/portal/children/${emma.id}`);
  await see(page, 'Emma Haugen');
  assert.equal(await page.evaluate('[...document.querySelectorAll("main a")].find((a) => a.innerText.includes("All children"))?.getAttribute("href")'), '/portal', 'the way back');
  await page.click('[role=tab]', 'Report cards');
  await see(page, 'Corrected on');
  await page.click(`#portal-card-${now.id}`);
  await page.wait('!!document.querySelector("#print-lines")', 'the printed card');
  assert.equal(await page.evaluate('document.querySelector("#print-lines tbody tr").querySelectorAll("td")[3].innerText.trim()'), mark);
  await see(page, 'corrected');
  assert.ok(!(await page.evaluate('document.body.innerText')).includes('The exam was counted twice'), 'the reason is for the school');
  assert.deepEqual(problems(page, expected), []);
});

test('the batch print of a group has one card per student, each on its own page', { timeout: 90000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const { group, term, items } = await emmasCard(marte);
  await signIn(page, server.url, people.marte, '/report-cards');
  await page.wait(`!!document.querySelector("#cards-show-${group.groupId}")`, 'the groups');
  await page.click(`#cards-show-${group.groupId}`);
  await page.wait('!!document.querySelector("#cards-print-all")', 'Print all');
  const link = await page.evaluate('(() => { const a = document.querySelector("#cards-print-all"); return { href: a.getAttribute("href"), target: a.target }; })()');
  assert.equal(link.href, `/print/report-cards?term=${term.id}&group=${group.groupId}`);
  assert.equal(link.target, '_blank');
  await goto(page, server.url + link.href);
  await page.wait('!!document.querySelector("#print-count")', 'the cards');
  const sheets = () => page.evaluate('document.querySelectorAll("section.print-page").length');
  assert.equal(await sheets(), items.length);
  assert.equal(items.length, (await api(server.url, marte, 'GET', `/api/students?group=${group.groupId}&pageSize=100`)).body.total, 'as many cards as students');
  assert.equal(await page.evaluate('!!document.querySelector("nav")'), false, 'no shell');
  await page.emulateMedia('print');
  assert.equal(await page.evaluate('getComputedStyle(document.querySelector(".print-hide")).display'), 'none', 'the button is not printed');
  assert.equal(await page.evaluate('getComputedStyle(document.querySelector("section.print-page")).breakAfter'), 'page');
  await page.emulateMedia('');
  assert.deepEqual(problems(page, expected), []);
});

test('the transcript adds up its credits; the homeroom teacher may open it, for another group the server says no', { timeout: 90000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const { emma } = await emmasCard(marte);
  await signIn(page, server.url, people.marte, `/students/${emma.id}`);
  await page.click('[role=tab]', 'Grades');
  await page.wait('!!document.querySelector("#student-transcript")', 'the Transcript button');
  assert.equal(await page.evaluate('document.querySelector("#student-transcript").getAttribute("href")'), `/print/transcript/${emma.id}`);
  await goto(page, `${server.url}/print/transcript/${emma.id}`);
  await page.wait('!!document.querySelector("#transcript-credits")', 'the transcript');
  const sums = await page.evaluate(`[...document.querySelectorAll('table[id^=transcript-]')].map((t) => ({
    lines: [...t.querySelectorAll('tbody tr')].reduce((n, r) => n + Number(r.querySelectorAll('td')[3].innerText), 0),
    foot: Number(t.querySelector('tfoot td').innerText) }))`);
  assert.ok(sums.length > 0);
  for (const s of sums) assert.equal(s.lines, s.foot);
  const total = Number(/\d+/.exec(await page.evaluate('document.querySelector("#transcript-credits strong").innerText'))[0]);
  assert.equal(total, sums.reduce((n, s) => n + s.foot, 0));

  // Ingrid is homeroom teacher of 10B, Emma is in 10A
  await signIn(page, server.url, people.ingrid, `/print/transcript/${emma.id}`);
  await see(page, 'own homeroom group');
  assert.deepEqual(problems(page, expected), []);
});

test('Undo in the toast sets a bulk excuse back; "Undo the bulk change" on the audit entry does the same', { timeout: 120000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  const filter = 'from=2026-12-01&to=2026-12-14&status=absent';
  const absent = async () => (await api(server.url, astrid, 'GET', `/api/attendance/log?${filter}`)).body.total;
  const total = await absent();
  assert.ok(total > 0);
  const excuse = async () => {
    await page.wait(`document.querySelectorAll('input[type=checkbox][aria-label^="Select "]').length > 1`, 'the rows');
    await page.evaluate(`document.querySelector('input[type=checkbox][aria-label*="all" i]').click()`);
    await page.text('#log-reason', 'School trip');
    await page.click('#log-excuse');
    await see(page, `Mark ${total} as excused?`);
    await page.click('[role=alertdialog] button, [role=dialog] button', 'Mark excused');
    await see(page, 'marked as excused');
    assert.equal(await absent(), 0);
  };
  await signIn(page, server.url, people.astrid, `/attendance/log?${filter}`);
  await excuse();
  await page.click('button', 'Undo');
  await see(page, 'marks are what they were');
  assert.equal(await absent(), total);
  await see(page, 'Haugen, Emma');

  await goto(page, `${server.url}/attendance/log?${filter}`);
  await excuse();
  await goto(page, `${server.url}/audit?action=attendance.excuse`);
  await see(page, 'excused in bulk');
  await page.evaluate(`[...document.querySelectorAll('table td button')].at(-1).click()`);
  await page.wait('!!document.querySelector("#audit-revert")', 'the older entry');
  await page.click('#audit-revert');
  await see(page, 'already undone');
  await goto(page, `${server.url}/audit?action=attendance.excuse`);
  await see(page, 'excused in bulk');
  await page.click('table td button'); // the newest entry
  await page.wait('!!document.querySelector("#audit-revert")', 'the button on the entry');
  await page.click('#audit-revert');
  await page.wait('!!document.querySelector("#audit-reverted")', 'the answer');
  assert.equal(await absent(), total);
  assert.equal(await page.evaluate('document.querySelector("#audit-revert").disabled'), true, 'once is enough');
  assert.deepEqual(problems(page, expected), []);
});
