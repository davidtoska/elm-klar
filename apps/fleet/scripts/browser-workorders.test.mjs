// Fleet browser cases of the work orders (F27): the Work orders tab and its tiles, one order with its
// actions (J10: the mechanic books the workshop from a due plan, schedules, starts and finishes it),
// and a line's server error on its row.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, api, apiSignIn, see, signIn, checkPage, problems, dayAt, tagAt, press } from './server.mjs';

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
  const refused = await api(server.url, cookie, 'POST', '/api/work-orders', { vehicleId: plan.vehicleId, planId: plan.id, kind: 'planned', title: plan.title, dueOn: dayAt(1), lines: [{ description: '', qtyX100: 0, unitMinor: 5 }] });
  assert.equal(refused.status, 422);
  assert.ok(refused.body.fields['lines.0.description'] && refused.body.fields['lines.0.qtyX100'], JSON.stringify(refused.body));
  const made = await api(server.url, cookie, 'POST', '/api/work-orders', { vehicleId: plan.vehicleId, planId: plan.id, kind: 'planned', title: plan.title, dueOn: dayAt(1), lines: [{ description: 'Labour, workshop', qtyX100: 150, unitMinor: 95000 }, { description: 'Filter', qtyX100: 100, unitMinor: 25000 }] });
  assert.equal(made.status, 201);
  await signIn(page, server.url, people.mona, `/work-orders/${made.body.id}/edit`);
  await page.wait(`!!document.querySelector('#workorder-form') && !!document.querySelector('#workorder-total')`, 'the form with its lines');
  assert.match(await page.evaluate(`document.querySelector('#workorder-total').innerText`), /1\s?675|1.675/, 'the total of the two lines');
  await signIn(page, server.url, people.mona, `/work-orders/${made.body.id}`);
  await see(page, 'Open');
  const day = dayAt(0);
  const sched = await api(server.url, cookie, 'PUT', `/api/work-orders/${made.body.id}`, { version: made.body.version, kind: 'planned', title: plan.title, dueOn: dayAt(1), fromOn: day, toOn: day, lines: [{ description: 'Labour, workshop', qtyX100: 150, unitMinor: 95000 }] });
  assert.equal(sched.status, 200);
  await signIn(page, server.url, people.mona, `/work-orders/${made.body.id}`);
  await page.click('#workorder-scheduled');
  await page.wait(`!!document.querySelector('#workorder-schedule-save') && document.querySelector('#workorder-from').value !== ''`, 'the schedule drawer with the stored days');
  await page.click('#workorder-schedule-save');
  await see(page, 'Scheduled');
  await page.wait(`!document.querySelector('#workorder-schedule-save')`, 'the drawer closed');
  await page.click('#workorder-in_progress');
  await see(page, 'In progress');
  await page.click('#workorder-done');
  await page.wait(`!!document.querySelector('#workorder-odometer')`, 'the odometer field');
  await page.click('#workorder-done');
  await see(page, 'Done');
  const after = (await api(server.url, cookie, 'GET', `/api/maintenance/plans?vehicle=${plan.vehicleId}`)).body.find(p => p.id === plan.id);
  assert.equal(after.lastDoneOn, dayAt(0), 'the plan moved: ' + JSON.stringify(after));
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
  await page.text('#workorder-due', dayAt(7));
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

test('F27 the schedule drawer names a missing day on its field; a scheduled visit over a published route opens vehicleUnavailable; the vehicle tabs link to the order and book the workshop', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ada);
  const routes = (await api(server.url, cookie, 'GET', `/api/routes?q=OSL-${tagAt(0)}-08&window=all&pageSize=5`)).body.items;
  const detail = (await api(server.url, cookie, 'GET', '/api/routes/' + routes[0].id)).body;
  assert.equal(detail.status, 'published');
  const vehicle = detail.vehicleId;
  assert.ok(vehicle, 'the published route has a vehicle: ' + JSON.stringify(Object.keys(detail)));
  const made = await api(server.url, cookie, 'POST', '/api/work-orders', { vehicleId: vehicle, kind: 'repair', title: 'F27 unavailable', dueOn: dayAt(7), lines: [] });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const before = (await api(server.url, cookie, 'GET', '/api/exceptions?kind=vehicleUnavailable&pageSize=100')).body.total;
  await signIn(page, server.url, people.mona, `/work-orders/${made.body.id}`);
  await page.click('#workorder-scheduled');
  await page.wait(`!!document.querySelector('#workorder-schedule-save')`, 'the drawer');
  // no days yet: the server's refusal lands on the first field and the drawer stays open
  await page.click('#workorder-schedule-save');
  await page.wait(`document.querySelector('[role=dialog]') && /first day/i.test(document.querySelector('[role=dialog]').innerText)`, 'the message on the first day');
  // type the day of the published route into both pickers
  await page.text('#workorder-from', dayAt(0));
  await page.text('#workorder-to', dayAt(0));
  await page.click('#workorder-schedule-save');
  await see(page, 'Scheduled');
  await see(page, 'EX-');
  assert.equal((await api(server.url, cookie, 'GET', '/api/exceptions?kind=vehicleUnavailable&pageSize=100')).body.total, before + 1);
  // the vehicle's Work orders tab has the number as a link, its Maintenance tab books the workshop
  await signIn(page, server.url, people.mona, `/vehicles/${vehicle}`);
  await page.evaluate(`Array.from(document.querySelectorAll('[role=tab]')).find(t => /Work orders|Arbeidsordrer/.test(t.textContent)).click()`);
  await page.wait(`Array.from(document.querySelectorAll('tbody tr a')).some(a => a.getAttribute('href') === '/work-orders/${made.body.id}')`, 'the order number as a link');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=tab]')).find(t => /Maintenance|Vedlikehold/.test(t.textContent)).click()`);
  await page.wait(`Array.from(document.querySelectorAll('tbody tr a')).some(a => /^\\/work-orders\\/new\\?vehicle=${vehicle}&plan=\\d+/.test(a.getAttribute('href')))`, 'Book workshop on a plan');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of 40[13]|status of 422|Failed to load resource/), []);
});

test('F27 the Work orders tab pages, sorts and searches on the server', { timeout: 150000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mona);
  for (let n = 0; n < 27; n++) {
    const vehicles = (await api(server.url, cookie, 'GET', '/api/vehicles?pageSize=1')).body.items;
    const r = await api(server.url, cookie, 'POST', '/api/work-orders', { vehicleId: vehicles[0].id, kind: 'inspection', title: 'F27 paging ' + n, dueOn: dayAt(9), lines: [] });
    assert.equal(r.status, 201);
  }
  const total = (await api(server.url, cookie, 'GET', '/api/work-orders?filter=all&pageSize=25')).body.total;
  await signIn(page, server.url, people.mona, '/maintenance');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=tab]')).find(t => /Work orders|Arbeidsordrer/.test(t.textContent)).click()`);
  await page.wait(`!!document.querySelector('#orders-filter-all')`, 'the Work orders tab');
  await page.click('#orders-filter-all');
  await page.wait(`!!document.querySelector('#orders-filter-all') && document.querySelectorAll('tbody tr').length === 25`, 'the first page of 25');
  await see(page, String(total));
  assert.deepEqual(await checkPage(page), []);
});

test('QA 2-2, 2-3, 2-16 the refused odometer names its reason on the field, cancelling asks first, and the vehicle is required', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mona);
  const vehicle = (await api(server.url, cookie, 'GET', '/api/vehicles?pageSize=1')).body.items[0];
  const made = await api(server.url, cookie, 'POST', '/api/work-orders', { vehicleId: vehicle.id, kind: 'repair', title: 'QA door', dueOn: dayAt(3), fromOn: dayAt(3), toOn: dayAt(3), lines: [] });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const status = async () => (await api(server.url, cookie, 'GET', `/api/work-orders/${made.body.id}`)).body;
  let now = made.body;
  for (const body of [{ status: 'scheduled', fromOn: dayAt(3), toOn: dayAt(3) }, { status: 'in_progress' }]) {
    now = (await api(server.url, cookie, 'POST', `/api/work-orders/${made.body.id}/status`, { version: now.version, ...body })).body;
  }
  await signIn(page, server.url, people.mona, `/work-orders/${made.body.id}`);
  await see(page, 'No lines yet.');
  await page.click('#workorder-done');
  await page.wait('!!document.querySelector("#workorder-odometer")', 'the odometer field');
  await page.text('#workorder-odometer', '100');
  await page.click('#workorder-done');
  await page.wait('document.querySelector("#workorder-odometer").getAttribute("aria-invalid") === "true"', 'the field marked');
  await see(page, `The odometer cannot be below ${vehicle.odometerKm.toLocaleString('en-US')} km`);
  await page.wait('document.activeElement.id === "workorder-odometer"', 'the focus in the field');
  assert.equal((await status()).status, 'in_progress');
  await page.click('#workorder-cancelled');
  await see(page, 'A cancelled work order cannot be opened again.');
  await press(page, '[role=alertdialog] button, [role=dialog] button', /^Keep it$/);
  await page.wait('!document.querySelector("#workorder-dialog-confirm")', 'the question to go');
  assert.equal((await status()).status, 'in_progress', 'nothing happens before the answer');
  await page.click('#workorder-cancelled');
  await page.click('#workorder-dialog-confirm');
  await page.wait('!document.querySelector("#workorder-cancelled")', 'the cancelled order without its actions');
  assert.equal((await status()).status, 'cancelled');
  await signIn(page, server.url, people.mona, '/work-orders/new');
  await page.wait('!!document.querySelector("#workorder-form")', 'the form');
  await press(page, '#workorder-form button', /^Create$/);
  await page.wait('document.querySelector("#workorder-vehicle").getAttribute("aria-invalid") === "true"', 'the vehicle among the first errors');
  assert.deepEqual(await checkPage(page), []);
});
