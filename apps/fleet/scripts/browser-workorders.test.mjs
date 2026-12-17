// Fleet browser cases of the work orders (F27): the Work orders tab and its tiles, one order with its
// actions (J10: the mechanic books the workshop from a due plan, schedules, starts and finishes it),
// and a line's server error on its row.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, api, apiSignIn, see, signIn, checkPage, problems } from './server.mjs';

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

test('F27 the Work orders tab lists open orders, the in-progress tile filters it and a number opens the order', { timeout: 150000 }, async () => {
  await signIn(page, server.url, people.mona, '/maintenance');
  await see(page, 'Maintenance');
  await page.click('#tile-progress');
  await page.wait(`document.querySelector('#orders-filter-inProgress') !== null`, 'the Work orders tab with its filters');
  await page.wait(`document.querySelectorAll('tbody tr').length > 0 && Array.from(document.querySelectorAll('tbody tr')).every(r => /In progress|I arbeid/.test(r.innerText))`, 'only orders in progress');
  const number = await page.evaluate(`document.querySelector('tbody tr a').innerText.trim()`);
  await page.evaluate(`document.querySelector('tbody tr a').click()`);
  await page.wait(`location.pathname.startsWith('/work-orders/')`, 'the order page');
  await see(page, number);
  await see(page, 'Labour');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of 40[13]|Failed to load resource/), []);
});

test('F27 J10 book the workshop from a due plan, schedule, start and finish; the plan moves on', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mona);
  await signIn(page, server.url, people.mona, '/maintenance');
  await page.wait(`document.querySelectorAll('tbody tr').length > 0`, 'the due plans');
  const plate = await page.evaluate(`document.querySelector('tbody tr').innerText.split(/\\s/)[0] + ' ' + document.querySelector('tbody tr').innerText.split(/\\s/)[1]`);
  await page.evaluate(`Array.from(document.querySelectorAll('tbody tr a')).find(a => /Book workshop|Bestill verksted/.test(a.innerText)).click()`);
  await page.wait(`!!document.querySelector('#workorder-form')`, 'the work order form');
  const prefilled = await page.evaluate(`Array.from(document.querySelectorAll('#workorder-form input')).map(i => i.value).join('|')`);
  assert.ok(prefilled.length > 3, 'the title is filled from the plan: ' + prefilled);
  // an empty form names what is missing
  await page.evaluate(`Array.from(document.querySelectorAll('#workorder-form button')).find(b => b.textContent.trim() === 'Add line').click()`);
  await page.evaluate(`Array.from(document.querySelectorAll('#workorder-form button')).find(b => b.textContent.trim() === 'Create').click()`);
  await see(page, 'Required');
  // the line's server error lands on its row: a quantity of zero
  const due = await api(server.url, cookie, 'GET', '/api/maintenance/due');
  const plan = due.body[0];
  const refused = await api(server.url, cookie, 'POST', '/api/work-orders', { vehicleId: plan.vehicleId, planId: plan.id, kind: 'planned', title: plan.title, dueOn: '2026-12-14', lines: [{ description: '', qtyX100: 0, unitMinor: 5 }] });
  assert.equal(refused.status, 422);
  assert.ok(refused.body.fields['lines.0.description'] && refused.body.fields['lines.0.qtyX100'], JSON.stringify(refused.body));
  const made = await api(server.url, cookie, 'POST', '/api/work-orders', { vehicleId: plan.vehicleId, planId: plan.id, kind: 'planned', title: plan.title, dueOn: '2026-12-14', lines: [{ description: 'Labour, workshop', qtyX100: 150, unitMinor: 95000 }, { description: 'Filter', qtyX100: 100, unitMinor: 25000 }] });
  assert.equal(made.status, 201);
  await signIn(page, server.url, people.mona, `/work-orders/${made.body.id}/edit`);
  await page.wait(`!!document.querySelector('#workorder-form') && !!document.querySelector('#workorder-total')`, 'the form with its lines');
  assert.match(await page.evaluate(`document.querySelector('#workorder-total').innerText`), /1\s?675|1.675/, 'the total of the two lines');
  await signIn(page, server.url, people.mona, `/work-orders/${made.body.id}`);
  await see(page, 'Open');
  const day = '2026-12-13';
  const sched = await api(server.url, cookie, 'PUT', `/api/work-orders/${made.body.id}`, { version: made.body.version, kind: 'planned', title: plan.title, dueOn: '2026-12-14', fromOn: day, toOn: day, lines: [{ description: 'Labour, workshop', qtyX100: 150, unitMinor: 95000 }] });
  assert.equal(sched.status, 200);
  await signIn(page, server.url, people.mona, `/work-orders/${made.body.id}`);
  await page.click('#workorder-scheduled');
  await see(page, 'Scheduled');
  await page.click('#workorder-in_progress');
  await see(page, 'In progress');
  await page.click('#workorder-done');
  await page.wait(`!!document.querySelector('#workorder-odometer')`, 'the odometer field');
  await page.click('#workorder-done');
  await see(page, 'Done');
  const after = (await api(server.url, cookie, 'GET', `/api/maintenance/plans?vehicle=${plan.vehicleId}`)).body.find(p => p.id === plan.id);
  assert.equal(after.lastDoneOn, '2026-12-13', 'the plan moved: ' + JSON.stringify(after));
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of 40[13]|status of 422|Failed to load resource/), []);
});

test('F27 the form round trip: book from a plan, one line, save, the order opens with its total', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mona);
  const vehicle = (await api(server.url, cookie, 'GET', '/api/vehicles?q=EL%2010001&pageSize=5')).body.items[0];
  const plan = await api(server.url, cookie, 'POST', '/api/maintenance/plans', { vehicleId: vehicle.id, title: 'F27 round trip', kind: 'service', basis: 'interval', everyDays: 30, leadDays: 7, lastDoneOn: '2026-10-01' });
  assert.equal(plan.status, 201);
  await signIn(page, server.url, people.mona, '/maintenance');
  const book = `Array.from(document.querySelectorAll('tbody tr')).filter(r => r.innerText.includes('F27 round trip')).map(r => r.querySelector('a')).filter(Boolean)[0]`;
  await page.wait(book, 'the new plan to book');
  await page.evaluate(book + '.click()');
  await page.wait(`!!document.querySelector('#workorder-form')`, 'the work order form');
  await page.evaluate(`Array.from(document.querySelectorAll('#workorder-form button')).find(b => b.textContent.trim() === 'Add line').click()`);
  await page.wait(`document.querySelectorAll('#workorder-form input').length > 6`, 'the line fields');
  await page.text('#workorder-due', '2026-12-20');
  await page.text('#workorder-lines-1-description', 'Labour, service');
  await page.text('#workorder-lines-1-quantity', '2');
  await page.text('#workorder-lines-1-unit-price', '950');
  await page.wait(`/1\\D?900/.test(document.querySelector('#workorder-total').innerText)`, 'the total of the line');
  await page.evaluate(`Array.from(document.querySelectorAll('#workorder-form button')).find(b => b.textContent.trim() === 'Create').click()`);
  await page.wait(`/^\\/work-orders\\/\\d+$/.test(location.pathname)`, 'the new order');
  await see(page, 'F27 round trip');
  await see(page, 'Labour, service');
  assert.deepEqual(await checkPage(page), []);
});
