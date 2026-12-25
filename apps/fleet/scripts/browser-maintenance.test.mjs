// Fleet browser cases of the maintenance screen (F26): the mechanic lands on it, EL 10001 is first in
// the Due tab with its overdue days, and a tile click filters the table.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, api, apiSignIn, see, signIn, checkPage, problems, press, hiddenColumns, dayAt } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/api/health').catch(() => {});
  page = await browser({ waitMs: 30000 });
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

test('F26 the mechanic lands on maintenance: EL 10001 is first and overdue 12 days, a tile click filters the table', { timeout: 150000 }, async () => {
  await signIn(page, server.url, people.mona, '/');
  await page.wait(`location.pathname === '/maintenance'`, 'the maintenance screen');
  await see(page, 'Maintenance');
  await page.wait(`!!document.querySelector('tbody tr') && /[A-Z]{2} \\d/.test(document.querySelector('tbody tr').innerText)`, 'the due plans drawn, not the skeleton rows');
  const first = await page.evaluate(`document.querySelector('tbody tr').innerText`);
  assert.match(first, /EL 10001/, 'the most overdue plan is first: ' + first);
  assert.match(first, /Overdue 12 days/, 'it says how late: ' + first);
  const all = await page.evaluate(`document.querySelectorAll('tbody tr').length`);
  await page.click('#tile-overdue');
  await page.wait(`document.querySelectorAll('tbody tr').length > 0 && Array.from(document.querySelectorAll('tbody tr')).every(r => /Overdue|Forfalt/.test(r.innerText))`, 'only the overdue plans');
  const overdue = await page.evaluate(`document.querySelectorAll('tbody tr').length`);
  assert.ok(overdue <= all, 'the filter keeps no more rows: ' + overdue + ' of ' + all);
  // the due-soon tile shows the others, and Show all brings every plan back
  await page.click('#tile-soon');
  await page.wait(`!!document.querySelector('#maintenance-show-all') && !Array.from(document.querySelectorAll('tbody tr')).some(r => /Overdue|Forfalt/.test(r.innerText))`, 'no overdue plan among the due-soon ones');
  await page.click('#maintenance-show-all');
  await page.wait(`document.querySelectorAll('tbody tr').length === ${all}`, 'every plan again');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of 40[13]|Failed to load resource/), []);
});

const choose = label => page.evaluate(`Array.from(document.querySelectorAll('#plan-form label, #plan-form button, #plan-form [role=radio]')).find(e => e.textContent.trim() === ${JSON.stringify(label)}).click()`);

test('F26 the plan drawer: an interval plan is added from the vehicle, a calendar plan needs its rule, and a plan is edited', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mona);
  const found = (await api(server.url, cookie, 'GET', '/api/vehicles?q=EL%2010001&pageSize=5')).body.items[0];
  await signIn(page, server.url, people.mona, `/vehicles/${found.id}`);
  await see(page, 'Registered');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=tab]')).find(e => e.textContent.trim().startsWith('Maintenance')).click()`);
  await page.click('#plan-new');
  await page.wait('!!document.querySelector("#plan-form")', 'the plan drawer');
  // an empty save names what is missing and sends nothing
  await page.click('#plan-save');
  await see(page, 'Required');
  const before = (await api(server.url, cookie, 'GET', `/api/maintenance/plans?vehicle=${found.id}`)).body.length;
  // a calendar plan without a rule is refused on the page
  await choose('Fixed dates');
  await page.wait('!!document.querySelector("#plan-recurrence")', 'the recurrence picker');
  await page.click('#plan-save');
  await see(page, 'Choose how the plan repeats');
  assert.equal((await api(server.url, cookie, 'GET', `/api/maintenance/plans?vehicle=${found.id}`)).body.length, before);
  // an interval plan: name and days
  await choose('Time or distance');
  await page.text('#plan-name', 'F26 brake check');
  await page.text('#plan-every-days', '90');
  await page.click('#plan-save');
  await page.wait('!document.querySelector("#plan-form")', 'the drawer to close');
  await see(page, 'F26 brake check');
  const stored = (await api(server.url, cookie, 'GET', `/api/maintenance/plans?vehicle=${found.id}`)).body.find(p => p.title === 'F26 brake check');
  assert.ok(stored, 'the plan is stored');
  assert.equal(stored.everyDays, 90);
  assert.equal(stored.basis, 'interval');
  // editing: a click on the row opens the drawer with the plan in it
  await page.evaluate(`Array.from(document.querySelectorAll('tbody tr')).find(r => r.textContent.includes('F26 brake check')).click()`);
  await page.wait('!!document.querySelector("#plan-name") && document.querySelector("#plan-name").value === "F26 brake check"', 'the plan in the drawer');
  await page.text('#plan-every-days', '120');
  await page.click('#plan-save');
  await page.wait('!document.querySelector("#plan-form")', 'the drawer to close again');
  const edited = (await api(server.url, cookie, 'GET', `/api/maintenance/plans?vehicle=${found.id}`)).body.find(p => p.id === stored.id);
  assert.equal(edited.everyDays, 120);
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of 40[13]|status of 422|Failed to load resource/), []);
});

test('F26 a calendar plan: the rule is described, the next dates are listed and the server stores rule and dates', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mona);
  const found = (await api(server.url, cookie, 'GET', '/api/vehicles?q=EL%2010001&pageSize=5')).body.items[0];
  await signIn(page, server.url, people.mona, `/vehicles/${found.id}`);
  await see(page, 'Registered');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=tab]')).find(e => e.textContent.trim().startsWith('Maintenance')).click()`);
  await page.click('#plan-new');
  await page.wait('!!document.querySelector("#plan-form")', 'the plan drawer');
  await choose('Fixed dates');
  await page.text('#plan-name', 'F26 tyre change');
  await page.evaluate(`Array.from(document.querySelectorAll('#plan-recurrence-fieldset label, #plan-recurrence-fieldset button, #plan-recurrence-fieldset [role=radio]')).find(e => e.textContent.trim() === 'Yearly').click()`);
  await page.wait('!!document.querySelector("#plan-describe") && !!document.querySelector("#plan-dates")', 'the rule described and its dates');
  assert.match(await page.evaluate(`document.querySelector('#plan-describe').innerText`), /year/i);
  await page.click('#plan-save');
  await page.wait('!document.querySelector("#plan-form")', 'the drawer to close');
  const stored = (await api(server.url, cookie, 'GET', `/api/maintenance/plans?vehicle=${found.id}`)).body.find(p => p.title === 'F26 tyre change');
  assert.ok(stored, 'the plan is stored');
  assert.equal(stored.basis, 'calendar');
  assert.match(stored.rrule, /FREQ=YEARLY/);
  assert.ok(stored.dates.length >= 4 && stored.dates.length <= 60, 'dates: ' + stored.dates.length);
  assert.deepEqual(problems(page, /status of 40[13]|status of 422|Failed to load resource/), []);
});

test('QA 2-4 a plan with fixed dates starts on the day that is chosen, and its repeat choices follow it', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mona);
  const found = (await api(server.url, cookie, 'GET', '/api/vehicles?q=EL%2010001&pageSize=5')).body.items[0];
  await signIn(page, server.url, people.mona, `/vehicles/${found.id}`);
  await see(page, 'Registered');
  await press(page, '[role=tab]', /^Maintenance/);
  await page.click('#plan-new');
  await page.wait('!!document.querySelector("#plan-form")', 'the plan drawer');
  assert.ok(!(await page.evaluate('!!document.querySelector("#plan-first-day")')), 'an interval plan has no first day');
  await choose('Fixed dates');
  await page.wait('!!document.querySelector("#plan-first-day")', 'the first day');
  assert.equal(await page.evaluate('document.querySelector("#plan-first-day").value'), dayAt(0), 'today until another day is chosen');
  await page.text('#plan-name', 'QA inspection');
  await page.text('#plan-first-day', '2027-03-20');
  await page.key('Tab');
  await page.evaluate(`Array.from(document.querySelectorAll('#plan-recurrence-fieldset label, #plan-recurrence-fieldset button, #plan-recurrence-fieldset [role=radio]')).find(e => e.textContent.trim() === 'Yearly').click()`);
  await page.wait('document.querySelector("#plan-dates")?.innerText.includes("2027-03-20, 2028-03-20")', 'the dates from the chosen day');
  assert.ok(await page.evaluate('/20 March/.test(document.querySelector("#plan-recurrence-fieldset").innerText)'), 'the yearly choice is the chosen day');
  await page.click('#plan-save');
  await page.wait('!document.querySelector("#plan-form")', 'the drawer to close');
  const stored = (await api(server.url, cookie, 'GET', `/api/maintenance/plans?vehicle=${found.id}`)).body.find(p => p.title === 'QA inspection');
  assert.equal(stored.startOn, '2027-03-20');
  assert.deepEqual(stored.dates.slice(0, 2), ['2027-03-20', '2028-03-20']);
  assert.equal(stored.nextDueOn, '2027-03-20');
});

test('QA 2-5, 2-6 the mechanic sees Book workshop and the status at 1280 px, and starts a work order from the page', { timeout: 150000 }, async () => {
  await page.send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 900, deviceScaleFactor: 1, mobile: false });
  await signIn(page, server.url, people.mona, '/maintenance');
  await page.wait('document.querySelectorAll("tbody tr a").length > 0', 'the due plans');
  assert.deepEqual(await hiddenColumns(page, ['Vehicle', 'Plan', 'Due', 'Book workshop']), []);
  await press(page, '[role=tab]', /^Work orders/);
  await page.wait('!!document.querySelector("#orders-filter-all") && document.querySelectorAll("tbody tr a").length > 0', 'the work orders');
  assert.deepEqual(await hiddenColumns(page, ['Number', 'Vehicle', 'Status', 'Title', 'Due']), []);
  await page.click('#workorder-new');
  await page.wait('location.pathname === "/work-orders/new" && !!document.querySelector("#workorder-form")', 'the empty work order');
  assert.deepEqual(await checkPage(page), []);
});
