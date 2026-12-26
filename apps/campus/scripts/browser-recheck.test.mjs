// What a recheck by two testers found (campus-r-1 to r-9): the absence queue at the large seed and with a
// follow-up that has no section, the rooms of the day view, closing a term early, and starting grading.
import test, { after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, gone, toast, goto, signIn, checkPage, problems, englishBrowser } from './server.mjs';

const work = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-campus-recheck-'));
after(() => fs.rmSync(work, { recursive: true, force: true, maxRetries: 10, retryDelay: 200 }));

const expected = /status of 40[139]|Failed to load resource/;
const settled = (page) => page.wait('!document.querySelector("[aria-busy=true]")', 'the page to finish loading');

// One server and one browser per case: the cases need different seeds and clocks.
async function withApp(args, use) {
  const server = await startApp({ args });
  let page;
  try {
    page = await browser({ waitMs: 20000 });
    await englishBrowser(page);
    await use(page, server.url);
    assert.deepEqual(problems(page, expected), []);
  } finally {
    await page?.close();
    await server.close();
  }
}

test('the large seed: the absence queue has its real total, loads more, searches on the server, and the day view gives the grid only its own rooms', { timeout: 280000 }, () =>
  withApp(['--seed-size', 'full'], async (page, url) => {
    // campus-r-1: the homeroom teacher's only follow-up has no section
    await signIn(page, url, people.ingrid, '/attendance/follow-up');
    await see(page, 'Chronic absence');

    // campus-r-3
    const marte = await apiSignIn(url, people.marte);
    const total = (await api(url, marte, 'GET', '/api/followups')).body.total;
    assert.ok(total > 100, `${total} follow-ups`);
    await signIn(page, url, people.marte, '/attendance/follow-up');
    await see(page, `50 of 50 loaded · ${total} in queue`);
    await page.click('#followups-queue button', 'Load more');
    await see(page, `100 of 100 loaded · ${total} in queue`);
    // the student in the last place is far outside what is loaded
    const last = (await api(url, marte, 'GET', `/api/followups?pageSize=1&page=${total}`)).body.items[0];
    assert.ok(last, 'the last follow-up');
    await page.text('#followups-search', last.number);
    const found = (await api(url, marte, 'GET', `/api/followups?q=${last.number}`)).body.total;
    await see(page, `${found} of ${found} loaded · ${found} in queue`);
    await see(page, last.student);
    await page.text('#followups-search', 'nobody has this name');
    await see(page, 'No follow-up matches the search');
    assert.deepEqual(await checkPage(page), []);

    // campus-r-4
    for (const person of [people.marte, people.ingrid]) {
      await signIn(page, url, person, '/timetable?date=2026-12-14&building=B');
      for (const rooms of ['Rooms 1–10 of', 'Rooms 11–20 of', 'Rooms 21–']) {
        await see(page, rooms);
        await settled(page);
        await page.wait('!!document.querySelector("[id^=timetable-event-]")', 'lessons in the grid');
        assert.ok(!(await page.evaluate('document.body.innerText.includes("TimeGrid.resources")')), `no message for a developer at ${rooms}`);
        if (rooms !== 'Rooms 21–') await page.click('#timetable-rooms-next');
      }
    }
  }));

test('a follow-up without a section is in the queue; an early close warns, keeps the registers and the portal, and the cards carry the seeded marks', { timeout: 280000 }, () =>
  withApp([], async (page, url) => {
    // campus-r-1: Zara is away in three lessons in a row
    const marte = await apiSignIn(url, people.marte);
    for (const id of [29, 32, 79]) {
      const register = (await api(url, marte, 'GET', `/api/lessons/${id}/register`)).body;
      const zara = register.rows.findIndex((r) => r.name === 'Zara Kowalski');
      assert.ok(zara >= 0, `Zara in lesson ${id}`);
      if (id === 29) {
        await signIn(page, url, people.marte, `/attendance/lessons/${id}`);
        await see(page, 'Zara Kowalski');
      } else {
        await goto(page, `${url}/attendance/lessons/${id}`);
        await see(page, 'Zara Kowalski');
      }
      await page.click(`#register-grid [role=row]:nth-child(${zara + 1}) [role=gridcell]:nth-child(2), #register-grid-cell-${zara}-1`);
      await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'a', text: 'a' });
      await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'a' });
      await page.key('Enter');
      await page.click('#register-save');
      await toast(page, 'Register saved');
    }
    await goto(page, `${url}/attendance/follow-up`);
    await see(page, 'Three unexplained in a row');
    await see(page, 'Zara Kowalski, 9A');

    // campus-r-7: a term with every card published has nothing to publish
    await goto(page, `${url}/report-cards`);
    await page.wait('document.querySelector("#cards-publish-all")?.getAttribute("aria-disabled") === "true"', 'Publish all to be off');

    // campus-r-2: every other section through the API, as in J10
    const astrid = await apiSignIn(url, people.astrid);
    const list = (await api(url, astrid, 'GET', '/api/gradebooks?term=2&pageSize=100')).body.items;
    for (const r of list.filter((x) => x.gradeStatus !== 'approved')) {
      const base = `/api/sections/${r.id}`;
      if (r.gradeStatus !== 'submitted') {
        const book = (await api(url, astrid, 'GET', `${base}/final-grades`)).body;
        const rows = book.rows.map((x) => { const mark = x.finalMark || x.suggestion || '4'; return { studentId: x.studentId, finalMark: mark, reason: mark === x.suggestion ? '' : (x.reason || 'Set by the office'), comment: x.comment, version: x.version }; });
        if (rows.length > 0) assert.equal((await api(url, astrid, 'PUT', `${base}/final-grades`, { rows })).status, 200, r.name);
        assert.equal((await api(url, astrid, 'POST', `${base}/grades/submit`, {})).status, 200, r.name);
      }
      assert.equal((await api(url, astrid, 'POST', `${base}/grades/approve`, {})).status, 200, r.name);
    }

    // campus-r-5: 14 December, the term runs to the 25th
    await signIn(page, url, people.astrid, '/terms/2/close');
    await page.wait('/2026-12-25 and \\d+ lessons have no register yet/.test(document.querySelector("#close-early")?.innerText)', 'the warning in step 1');
    await page.click('#close-next');
    await page.wait('!!document.querySelector("#close-term-issuedon")', 'step 2');
    await page.text('#close-term-issuedon', '2026-12-18');
    await page.text('#close-term-signatory', 'Astrid Lund');
    await page.click('#close-next');
    await page.wait('!!document.querySelector("#close-confirm")', 'step 3');
    assert.ok(await page.evaluate('!!document.querySelector("#close-early")'), 'the warning stands where the term is closed');
    await page.click('#close-next');
    await page.wait('!!document.querySelector("#close-done")', 'the term is closed');

    // the cards have a mark in every course
    let cards = 0;
    for (const group of (await api(url, marte, 'GET', '/api/report-cards?term=2')).body.groups) {
      for (const card of (await api(url, marte, 'GET', `/api/report-cards?term=2&group=${group.groupId}`)).body.items) {
        const lines = (await api(url, marte, 'GET', `/api/report-cards/${card.id}`)).body.lines;
        cards++;
        for (const line of lines) assert.notEqual(line.mark, '', `${card.id}: ${JSON.stringify(line)}`);
      }
    }
    assert.ok(cards > 40, `${cards} cards`);

    await signIn(page, url, people.ingrid, '/attendance/lessons/13');
    await see(page, 'Emilie Andersen');
    await page.click('#register-save');
    await toast(page, 'Register saved');
    await signIn(page, url, people.kari, '/portal');
    await see(page, '4 lessons, the first 08:15');
  }));

test('grading waits for the term to start, and asks before it begins', { timeout: 200000 }, async () => {
  const db = ['--db', path.join(work, 'campus.sqlite')];
  await withApp(db, async (page, url) => {
    await signIn(page, url, people.astrid, '/admin/school');
    await page.click('button[aria-expanded]', 'Terms');
    await see(page, 'Grading can start when the term begins, 2027-01-04.');
    assert.equal(await page.evaluate('(() => { const b = document.querySelector("#term-status-3-event-1"); return b.disabled || b.getAttribute("aria-disabled") === "true"; })()'), true);

    // campus-r-8: a save says what was saved
    await goto(page, `${url}/rooms`);
    await page.click('#room-edit-14');
    await page.click('#room-save');
    await toast(page, 'Room saved');
  });
  // the same school three weeks later
  await withApp([...db, '--clock', '2027-01-05T09:20:00Z'], async (page, url) => {
    const astrid = await apiSignIn(url, people.astrid);
    const status = async () => { const { body } = await api(url, astrid, 'GET', '/api/terms'); return (body.items ?? body).find((t) => t.id === 3).status; };
    await signIn(page, url, people.astrid, '/admin/school');
    await page.click('button[aria-expanded]', 'Terms');
    await page.click('#term-status-3-event-1');
    await page.wait('!!document.querySelector("[role=alertdialog]")', 'the question');
    await page.click('[role=alertdialog] button', 'Keep it open');
    await page.wait('!document.querySelector("[role=alertdialog]")', 'the question to close');
    assert.equal(await status(), 'open');
    await page.click('#term-status-3-event-1');
    await page.wait('!!document.querySelector("[role=alertdialog]")', 'the question again');
    await page.click('[role=alertdialog] button', 'Start grading');
    await gone(page, 'Current state: Open');
    assert.equal(await status(), 'grading');
  });
});

test('a refusal says why: a bulk change, an edit form that cannot be read, a waiting list somebody else changed', { timeout: 280000 }, () =>
  withApp([], async (page, url) => {
    const marte = await apiSignIn(url, people.marte);
    const dialog = (text) => page.wait(`document.querySelector('[role=alertdialog]')?.innerText.includes(${JSON.stringify(text)})`, `the dialog to say "${text}"`);
    const pick = async (names) => {
      for (const name of names) {
        await page.wait(`[...document.querySelectorAll('main tbody tr')].some((r) => r.innerText.includes(${JSON.stringify(name)}))`, name);
        await page.evaluate(`document.querySelectorAll('[data-row]').forEach((e) => e.removeAttribute('data-row')), [...document.querySelectorAll('main tbody tr')].find((r) => r.innerText.includes(${JSON.stringify(name)})).querySelector('[type=checkbox]').setAttribute('data-row', '')`);
        await page.click('[data-row]');
      }
    };

    // campus-g1-1
    await signIn(page, url, people.marte, '/students');
    await pick(['Aas, Selma', 'Ali, Chloe']);
    await page.click('#student-bulk-group');
    await page.click('[role=option]', '9A');
    await page.click('#bulk-move');
    await page.click('[role=alertdialog] button', 'Apply');
    await dialog('1 selected student is in another year than the group.');
    await page.click('[role=alertdialog] button', 'Cancel');

    const leaver = (await api(url, marte, 'GET', '/api/students?q=S-20006')).body.items[0];
    assert.equal((await api(url, marte, 'POST', `/api/students/${leaver.id}/withdraw`, { date: '2026-12-14', reason: 'Moved' })).status, 200);
    await goto(page, `${url}/students?status=withdrawn`);
    await settled(page);
    await page.evaluate("document.querySelector('main tbody [type=checkbox]').setAttribute('data-first', '')");
    await page.click('[data-first]');
    await page.click('#bulk-active');
    await page.click('[role=alertdialog] button', 'Apply');
    await dialog('1 selected student has graduated, withdrawn or not started.');

    // campus-g1-2
    for (const [record, form] of [['/students/6', '#student-form'], ['/courses/14', '#course-form']]) {
      await goto(page, url + record);
      await settled(page);
      await page.setOffline(true);
      await page.click(`main a[href="${record}/edit"]`);
      await see(page, "Can't reach the service");
      await page.setOffline(false);
      await page.click('main button', 'Try again');
      await page.wait(`!!document.querySelector('${form}')`, 'the form after "Try again"');
      await goto(page, `${url}${record.replace(/\d+$/, '9999')}/edit`);
      await see(page, "We couldn't find that");
    }

    // campus-g1-7
    await goto(page, `${url}/sections/117?tab=waiting`);
    const order = () => page.evaluate("[...document.querySelectorAll('[id^=section-waiting-order-down]')].map((e) => e.id)");
    await page.wait("document.querySelectorAll('[id^=section-waiting-order-down]').length > 1", 'the waiting list');
    const roster = (await api(url, marte, 'GET', '/api/sections/117/roster')).body;
    const theirs = roster.waiting.map((r) => r.id).reverse();
    assert.equal((await api(url, marte, 'PUT', '/api/sections/117/waitlist', { version: roster.version, order: theirs })).status, 200);
    const before = await order();
    await page.click(`#${before[0]}`);
    await see(page, 'Your move was not saved; the list shows the order as it is now.');
    assert.ok(!(await page.evaluate("document.body.innerText.includes('Compare and choose')")));
    await page.wait(`[...document.querySelectorAll('[id^=section-waiting-order-down]')].map((e) => e.id).join() === ${JSON.stringify([...before].reverse().join())}`, "the other person's order");
  }));
