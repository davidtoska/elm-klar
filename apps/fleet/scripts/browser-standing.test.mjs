// Fleet browser cases of the standing orders (D3): J17 "every Monday and Thursday" on a customer
// makes the orders of the next two weeks, the card lists the next five dates in the person's
// language, a viewer has no controls, and stopping one keeps its orders.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, signOut, press, choose, checkPage, problems, escapeAsks } from './server.mjs';

const refusals = /status of 40[0-9]|status of 422|Failed to load resource/;
let server;
let page;
const size = (width, height) => page.send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 600 });

async function shot(name) {
  if (!process.env.FLEET_SHOTS) return;
  const { data } = await page.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: true });
  fs.writeFileSync(path.join(process.env.FLEET_SHOTS, name + '.png'), Buffer.from(data, 'base64'));
}

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  try { await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US' }); } catch { /* the cases then run in the browser's language */ }
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const pick = text => page.evaluate(`Array.from(document.querySelectorAll('#standing-recurrence-fieldset label, #standing-recurrence-fieldset button, #standing-recurrence-fieldset [role=radio]')).find(e => e.textContent.trim() === ${JSON.stringify(text)} || e.getAttribute('aria-label') === ${JSON.stringify(text)}).click()`);

/** Presses one weekday of the picker, by its full name, and waits until it is on or off. */
const setDay = async (name, on) => {
  const day = `Array.from(document.querySelectorAll('#standing-recurrence-fieldset button, #standing-recurrence-fieldset input[type=checkbox]')).find(e => (e.getAttribute('aria-label') ?? e.closest('label')?.textContent ?? e.textContent).trim().toLowerCase().startsWith(${JSON.stringify(name.toLowerCase())}))`;
  const isOn = `(d => d.getAttribute('aria-pressed') === 'true' || d.getAttribute('aria-checked') === 'true' || d.checked === true)(${day})`;
  await page.wait(`!!${day}`, 'the day ' + name);
  if ((await page.evaluate(isOn)) !== on) await page.evaluate(`${day}.click()`);
  await page.wait(`${isOn} === ${on}`, `${name} ${on ? 'on' : 'off'}`);
};

let customer;
const rows = async cookie => (await api(server.url, cookie, 'GET', '/api/standing-orders?customer=' + customer)).body;
const orders = async cookie => (await api(server.url, cookie, 'GET', `/api/orders?window=all&customer=${customer}&sort=dueOn&dir=asc`)).body.items;

test('J17 "every Monday and Thursday" makes the orders of the next two weeks and lists the next five dates', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const created = await api(server.url, cookie, 'POST', '/api/customers', {
    name: 'D3 Fast AS', orgNo: '', segment: 'retail', serviceClass: 'standard', contact: 'Eva Dahl', phone: '+47 900 11 222', email: '', invoiceRef: '', note: '',
    addresses: [{ label: 'Lager', street: 'Testveien 1', postalCode: '0150', depotId: 1, accessNote: '' }],
  });
  assert.equal(created.status, 201, JSON.stringify(created.body));
  customer = created.body.id;

  await size(1280, 900);
  await signIn(page, server.url, people.dana, `/customers/${customer}`);
  await see(page, 'No standing orders');
  await page.click('#standing-new');
  await page.wait('!!document.querySelector("#standing-form")', 'the drawer');
  // fleet-f2-4: untouched it closes at once, with something typed it asks
  await page.key('Escape');
  await page.wait('!document.querySelector("#standing-form")', 'the untouched drawer to close');
  await page.click('#standing-new');
  await page.wait('!!document.querySelector("#standing-form")', 'the drawer again');
  await page.text('#standing-weight', '7');
  await page.key('Tab'); // in the field itself the first Escape takes the number back
  await escapeAsks(page, '#standing-weight', '!document.querySelector("#standing-form")');
  await page.click('#standing-new');
  await page.wait('document.querySelector("#standing-weight")?.value === ""', 'an empty drawer');
  // an empty save names what is missing and sends nothing
  await page.click('#standing-save');
  await see(page, 'Choose how the order repeats');
  assert.deepEqual(await rows(cookie), []);

  await page.evaluate(`document.querySelector('#standing-address').click()`);
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(o => o.textContent.includes('Testveien 1'))`, 'the site');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).find(o => o.textContent.includes('Testveien 1')).click()`);
  await pick('Weekly');
  if (process.env.FLEET_SHOTS) fs.writeFileSync(path.join(process.env.FLEET_SHOTS, 'picker.html'), await page.evaluate(`document.querySelector('#standing-recurrence-fieldset').outerHTML`));
  for (const [day, on] of [['Monday', true], ['Thursday', true], ['Sunday', false]]) await setDay(day, on);
  await see(page, 'Monday and Thursday');
  await page.text('#standing-weight', '12');
  await shot('d3-drawer-1280');
  await page.click('#standing-save');
  await page.wait('!document.querySelector("#standing-form")', 'the drawer to close');
  await see(page, '4 orders are made for the next 14 days');

  const [row] = await rows(cookie);
  assert.equal(row.rrule, 'FREQ=WEEKLY;BYDAY=MO,TH');
  const made = await orders(cookie);
  assert.deepEqual(made.filter(o => o.dueOn < '2026-12-21').map(o => o.dueOn), ['2026-12-14', '2026-12-17'], 'two orders next week');
  assert.equal(made.length, 4);
  assert.equal(made[0].weightG, 12000);
  await page.wait(`!!document.querySelector('#standing-${row.id}')`, 'the card of the standing order'); // the list is read again after a save
  const card = await page.evaluate(`document.querySelector('#standing-${row.id}').innerText`);
  assert.match(card, /Next: 14 Dec, 17 Dec, 21 Dec, 24 Dec, 28 Dec/);
  assert.deepEqual(await checkPage(page), []);
  await shot('d3-card-1280');
  await size(390, 844);
  assert.deepEqual(await checkPage(page), []);
  await shot('d3-card-390');

  // the order says where it came from
  await size(1280, 900);
  await goto(page, `${server.url}/orders/${made[0].id}`);
  await see(page, 'Standing order');
  await see(page, 'Monday and Thursday');
  await signOut(page);
  assert.deepEqual(problems(page, refusals), []);
});

test('D3 a change adds only the new days, the dates read in Norwegian, and a stopped one keeps its orders', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const [row] = await rows(cookie);
  await size(1280, 900);
  await signIn(page, server.url, people.dana, `/customers/${customer}`);
  await press(page, 'button', /^Norsk$/);
  await see(page, 'Neste:');
  await page.wait(`!!document.querySelector('#standing-${row.id}')`, 'the card of the standing order'); // the list is read again after a save
  const card = await page.evaluate(`document.querySelector('#standing-${row.id}').innerText`);
  assert.match(card, /mandag og torsdag/i);
  await size(390, 844);
  await page.wait(`!Array.from(document.querySelectorAll('nav a')).some(a => a.getBoundingClientRect().width > 0 && a.getBoundingClientRect().left >= 0 && a.textContent.includes('Kunder'))`, 'the narrow layout');
  assert.match(card, /14\. des\., 17\. des\./);
  await page.click(`#standing-edit-${row.id}`);
  await page.wait('!!document.querySelector("#standing-form")', 'the drawer');
  await setDay('tirsdag', true);
  await shot('d3-drawer-390');
  assert.deepEqual(await checkPage(page), []);
  await page.click('#standing-save');
  await page.wait('!document.querySelector("#standing-form")', 'the drawer to close');
  await see(page, '2 ordrer er opprettet');
  assert.equal((await orders(cookie)).length, 6);
  await page.click(`#standing-stop-${row.id}`);
  await see(page, 'Stoppet');
  assert.equal((await rows(cookie))[0].active, false);
  assert.equal((await orders(cookie)).length, 6, 'the orders stay');
  await size(1280, 900);
  await press(page, 'button', /^English$/);
  await signOut(page);
  assert.deepEqual(problems(page, refusals), []);
});

test('D3 a viewer reads the standing orders and has no controls', { timeout: 120000 }, async () => {
  await size(1280, 900);
  await signIn(page, server.url, people.vera, `/customers/${customer}`);
  await see(page, 'Monday, Tuesday and Thursday');
  assert.equal(await page.evaluate(`document.querySelectorAll('#standing-new, [id^=standing-edit], [id^=standing-stop]').length`), 0);
  await signOut(page);
  assert.deepEqual(problems(page, refusals), []);
});
