import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, api, sessionCookie, checkPage, problems } from './server.mjs';

// X3: the shift plan. The week as a table, a day as a grid, a shift made in the dialog, moved
// with the keyboard and deleted; the opening hours nobody covers; reading without writing.
let server;
let page;
let lead;
const DAY = '2027-03-02'; // a Tuesday far from the demo plan: the test makes every shift
const QUEUE = 2;

before(async () => {
  server = await startApp();
  lead = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  page = await browser({ waitMs: 30000 });
  await page.setViewport(1280, 1100, { mobile: false });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

async function openAs(role, route) {
  const cookie = await sessionCookie(server.url, `${role}@helpdesk.test`, `helpdesk-${role}-1`);
  const [name, value] = cookie.split('=');
  await page.send('Network.clearBrowserCookies');
  await page.send('Network.setCookie', { name, value, url: server.url });
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait(`location.origin === ${JSON.stringify(new URL(server.url).origin)} && document.readyState === "complete" && !!document.querySelector("#shift-grid")`, 'the shift plan');
  return cookie;
}

const see = words => page.wait(`document.body.innerText.includes(${JSON.stringify(words)})`, words);
const shifts = async () => (await api(server.url, lead, 'GET', `/api/shifts?queue=${QUEUE}&date=${DAY}`)).body.shifts;
const clock = at => new Intl.DateTimeFormat('en-GB', { timeZone: 'Europe/Oslo', hour: '2-digit', minute: '2-digit' }).format(new Date(at));
const until = async (check, what) => {
  for (let i = 0; i < 100; i++) {
    if (await check()) return;
    await new Promise(done => setTimeout(done, 100));
  }
  assert.fail(`timed out: ${what}`);
};

test('X3: a lead plans a shift in the dialog, the gaps follow, moves it by keyboard and deletes it', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  await openAs('lead', `/shifts?queue=${QUEUE}&date=${DAY}`);
  await see('Nobody works this day. Opening hours with nobody on shift: 08:00–17:00.');
  assert.deepEqual(await checkPage(page), []);

  // The form says what is missing, then makes the shift 08 to 16.
  await page.click('#shift-new');
  await page.wait('!!document.querySelector("#shift-save")', 'the dialog');
  assert.deepEqual(await checkPage(page), []);
  await page.click('#shift-save');
  await page.wait('document.querySelectorAll("#shift-form [aria-invalid=true]").length === 1', 'the person is required');
  await page.click('#shift-form [role=combobox]');
  await page.wait('document.querySelectorAll("[role=option]").length > 0', 'the people');
  await page.evaluate('Array.from(document.querySelectorAll("[role=option]")).find(o => o.innerText.includes("Ada Lindqvist")).click()');
  await page.click('#shift-save');
  await until(async () => (await shifts()).length === 1, 'the shift is saved');
  const [made] = await shifts();
  assert.deepEqual([made.agent, clock(made.startsAt), clock(made.endsAt)], ['Ada Lindqvist', '08:00', '16:00']);
  await see('Opening hours with nobody on shift: 16:00–17:00.');
  await page.wait(`document.querySelector("#shift-day-${made.agentId}-${DAY}").innerText.includes("08:00–16:00")`, 'the week has it');

  // Space picks it up, Down moves it by a slot, Enter drops it.
  const event = `#shift-grid-event-${made.id}`;
  await page.wait(`!!document.querySelector(${JSON.stringify(event)})`, 'the shift in the grid');
  await page.evaluate(`document.querySelector(${JSON.stringify(event)}).focus()`);
  await page.key(' ');
  await page.key('ArrowDown');
  await page.key('ArrowDown');
  await page.key('Enter');
  await until(async () => (await shifts())[0].version === 2, 'the move is saved');
  const [moved] = await shifts();
  assert.deepEqual([clock(moved.startsAt), clock(moved.endsAt)], ['09:00', '17:00']);
  await see('Opening hours with nobody on shift: 08:00–09:00.');

  // The dialog opens on the shift; a clash with another shift stands at the person.
  await api(server.url, lead, 'POST', '/api/shifts', { queueId: 3, agentId: made.agentId, startsAt: moved.endsAt, endsAt: moved.endsAt + 3600000 });
  await page.click(event);
  await see('Change shift');
  await page.evaluate(`(() => { const i = document.querySelectorAll('#shift-form input'); const to = i[i.length - 1]; to.focus(); to.select(); })()`);
  await page.send('Input.insertText', { text: '17:30' });
  await page.click('#shift-save');
  await see('This person has another shift at that time: Onboarding, 17:00–18:00.');
  assert.equal((await shifts())[0].version, 2, 'nothing was changed');
  await page.click('#shift-delete');
  await see('Delete the shift of Ada Lindqvist?');
  await page.evaluate('Array.from(document.querySelectorAll("[role=alertdialog] button")).find(b => b.innerText.trim() === "Delete shift").click()');
  await until(async () => (await shifts()).length === 0, 'the shift is deleted');
  await see('Shift deleted.');
  await see('Nobody works this day.');
  assert.deepEqual(problems(page, /422/), []);
});

test('X3: days and queues are in the address, and Back to a day of the week table', { timeout: 90000 }, async () => {
  page.errors.length = 0;
  await openAs('lead', `/shifts?queue=${QUEUE}&date=${DAY}`);
  await see('Tuesday 2 March 2027');
  await page.evaluate('document.querySelector("button[aria-label=\\"Next day\\"]").click()');
  await page.wait('location.search.includes("date=2027-03-03")', 'the next day');
  await see('Wednesday 3 March 2027');
  await page.wait('!!document.querySelector("[id^=shift-day-][id$=\\"2027-03-06\\"]")', 'the week table');
  await page.evaluate('document.querySelector("[id^=shift-day-][id$=\\"2027-03-06\\"]").click()');
  await page.wait('location.search.includes("date=2027-03-06")', 'the day of the cell');
  await see('The desk is closed this day.');
  await page.click('#shift-today');
  await page.wait(`!location.search.includes("2027-03")`, 'today');
  await page.click('#shift-queue');
  await page.wait('document.querySelectorAll("[role=option]").length > 3', 'the queues');
  await page.evaluate('document.querySelectorAll("[role=option]")[3].click()');
  await page.wait('location.search.includes("queue=4")', 'the queue');
  assert.deepEqual(problems(page), []);
});

test('X3: an agent and an observer read the plan and change nothing, in Norwegian at 390 px too', { timeout: 90000 }, async () => {
  page.errors.length = 0;
  const seeded = (await api(server.url, lead, 'GET', `/api/shifts?queue=${QUEUE}`)).body.shifts[0];
  const date = new Intl.DateTimeFormat('en-CA', { timeZone: 'Europe/Oslo' }).format(new Date(seeded.startsAt));
  for (const role of ['agent', 'observer']) {
    await openAs(role, `/shifts?queue=${QUEUE}&date=${date}`);
    await page.wait(`!!document.querySelector("#shift-grid-event-${seeded.id}")`, `the plan for ${role}`);
    assert.equal(await page.evaluate('!!document.querySelector("#shift-new")'), false, `${role} has no New shift`);
    await page.click(`#shift-grid-event-${seeded.id}`);
    assert.equal(await page.evaluate('!!document.querySelector("#shift-save")'), false, `${role} opens no form`);
  }
  await page.setViewport(390, 844, { mobile: true });
  const cookie = await sessionCookie(server.url, 'agent@helpdesk.test', 'helpdesk-agent-1');
  await api(server.url, cookie, 'PUT', '/api/preferences', { locale: 'nb', mode: 'dark', density: 'normal' });
  await openAs('agent', `/shifts?queue=${QUEUE}&date=${DAY}`);
  await see('Ingen har vakt denne dagen.');
  assert.ok(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), 'no sideways scroll');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page), []);
});
