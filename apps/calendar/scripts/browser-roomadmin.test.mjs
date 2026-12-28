// Northstar browser cases of N11b: the rooms list for those who run the rooms and those who only book them
// (C4), taking rooms out of use, the form of a room (C6 with its conflict) and the door sign (C15).
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { startApp } from './server.mjs';

let app;
let page;

before(async () => {
  app = await startApp({ prefix: '/calendar-app' });
  page = await browser({ waitMs: 20000 });
  await page.send('Emulation.setTimezoneOverride', { timezoneId: 'Europe/Oslo' });
  await page.setViewport(1280, 900);
});

after(async () => {
  await page?.close();
  await app?.close();
});

const problems = () => page.errors.splice(0).filter(e => !/\/auth\/me/.test(e.url || ''));
let writes = 0;
const send = (method, path, body) => page.evaluate(`fetch(${JSON.stringify(path)}, { method: '${method}', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'roomadmin-test-${++writes}' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
const get = path => page.evaluate(`fetch(${JSON.stringify(path)}).then(r => r.json())`);
const status = path => page.evaluate(`fetch(${JSON.stringify(path)}).then(r => r.status)`);
async function load(hash) {
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/${hash}` });
}
async function open(email, hash) {
  await page.send('Page.navigate', { url: `${app.url}/` });
  await page.wait('document.readyState === "complete" && location.pathname === "/calendar-app/"', 'the app');
  assert.equal((await send('POST', 'auth/demo', { email })).status, 200);
  await load(hash);
  await page.wait('!!document.querySelector(\'a[href="#/workplace"]\')', `${email} signed in`);
}
const main = '(document.querySelector("main")?.innerText || "")';
const list = 'main table';
const row = n => `(document.querySelector("${list} tbody tr:nth-child(${n})")?.innerText || "")`;
async function choose(id, text) {
  await page.click(id);
  await page.wait(`[...document.querySelectorAll('[role="option"]')].some(e => e.textContent.trim() === ${JSON.stringify(text)})`, `the choice ${text}`);
  await page.click('[role="option"]', text);
}

const facilities = 'employee5000@example.test';
const roomNamed = async name => (await get('api/rooms?q=' + encodeURIComponent(name))).items[0];
async function fill(selector, text) {
  await page.click(selector);
  await page.evaluate(`document.querySelector(${JSON.stringify(selector)}).select()`);
  await page.send('Input.insertText', { text });
}

test('C4 the rooms list searches, filters, sorts, exports and survives a reload; who only books changes nothing', { timeout: 120000 }, async () => {
  await open('cleo@example.com', 'rooms/list');
  await page.wait(`${row(1)}.trim().length > 10`, 'the rooms');
  await checkPage(page, 'the rooms list');
  assert.equal(await page.evaluate('!!document.querySelector("#rooms-new")'), false, 'cleo adds no room');
  assert.equal(await page.evaluate(`!!document.querySelector('${list} input[type=checkbox]')`), false, 'and selects none');
  await page.click('main table thead button', 'Seats');
  await page.wait('location.hash.includes("sort=")', 'the sort in the address');
  const smallest = (await get('api/rooms?sort=capacity&limit=1')).items[0];
  await page.wait(`${row(1)}.includes(${JSON.stringify(smallest.name)})`, 'the smallest first');
  await fill('main input[type=search], main input[placeholder="Search by name"]', 'galdh');
  await page.wait(`document.querySelectorAll('${list} tbody tr').length === 1 && ${row(1)}.includes('Galdhøpiggen')`, 'the found room');
  await page.wait('location.hash.includes("galdh")', 'the search in the address');
  await page.send('Page.reload', {});
  await page.wait(`document.querySelectorAll('${list} tbody tr').length === 1 && ${row(1)}.includes('Galdhøpiggen')`, 'the same after a reload');
  await load('rooms/new');
  await page.wait(`!!document.querySelector('main') && !document.querySelector('#room-save') && ${main}.length > 20`, 'no form for cleo');
  problems();

  await open(facilities, 'rooms/list?search=galdh');
  await page.wait(`${row(1)}.includes('Galdhøpiggen')`, 'the room for facilities');
  await page.click('#rooms-export');
  await page.wait('!!document.querySelector("a[download=\'rooms.csv\']")', 'the file');
  const csv = await page.evaluate('decodeURIComponent(document.querySelector("a[download=\'rooms.csv\']").href)');
  assert.ok(csv.includes('Galdhøpiggen') && !csv.includes('Glittertind'), 'the searched rooms are in the file');
  assert.match(csv, /Who may book[\s\S]*Whiteboard, Step-free",Everybody,/, 'in the words of the page');
  assert.deepEqual(problems(), []);
});

test('C6 a new room: empty and taken names are refused at the field, and a restricted room asks for departments', { timeout: 120000 }, async () => {
  await open(facilities, 'rooms/list');
  await page.click('#rooms-new');
  await page.wait('!!document.querySelector("#room-save")', 'the form');
  await checkPage(page, 'the room form');
  await page.click('#room-save');
  await page.wait('document.querySelectorAll("main [aria-invalid=true]").length >= 4', 'name, site, floor and seats are asked for');
  const field = label => page.evaluate(`(() => { const l = [...document.querySelectorAll('main label')].find(e => e.textContent.trim().startsWith(${JSON.stringify(label)})); return '#' + CSS.escape(l.htmlFor); })()`);
  const name = await field('Name');
  await fill(name, 'galdhøpiggen');
  await choose(await field('Site'), 'Oslo head office');
  const floor = await field('Floor');
  await fill(floor, '201');
  await page.key('Tab');
  await page.wait(`document.querySelector(${JSON.stringify(floor)}).getAttribute('aria-invalid') === 'true'`, 'no such floor');
  await fill(floor, '17'); // no room of the site is on it
  await fill(await field('Seats'), '7');
  await page.click('main label', 'Some departments');
  await page.wait(`${main}.includes('Departments')`, 'the departments');
  await page.click('main label', 'Everybody');
  await page.click('#room-save');
  await page.wait(`document.querySelector(${JSON.stringify(name)}).getAttribute('aria-invalid') === 'true'`, 'the taken name');
  problems(); // the refused save
  await fill(name, 'Test room');
  await page.click('#room-save');
  await page.wait(`/#\\/rooms\\/(?!new)/.test(location.hash) && ${main}.includes('Test room')`, 'the page of the new room');
  const made = await roomNamed('Test room');
  assert.deepEqual([made.capacity, made.floor, made.policy, made.active], [7, 17, 'open', true]);
  await page.wait('document.querySelector("#room-history")?.innerText.length > 20', 'its history');
  await checkPage(page, 'the room');
  assert.deepEqual(problems(), []);
});

test('C6 a room somebody else changed: both versions are shown and both changes are kept; leaving asks', { timeout: 120000 }, async () => {
  await open(facilities, 'calendar');
  const room = await roomNamed('Glittertind');
  await load(`rooms/${encodeURIComponent(room.id)}/edit`);
  await page.wait('document.querySelector("main input")?.value === "Glittertind"', 'the filled form');
  await fill('main input', 'Glittertind north');
  await page.click('a[href="#/people"]');
  await page.wait('!!document.querySelector("dialog[open], [role=alertdialog], [role=dialog]")', 'the question');
  await page.key('Escape');
  await page.wait('location.hash.includes("/edit")', 'still in the form');
  const theirs = await send('PATCH', `api/rooms/${encodeURIComponent(room.id)}`, { version: room.version, capacity: 11 });
  assert.equal(theirs.status, 200);
  await page.click('#room-save');
  await page.wait(`${main}.includes('Glittertind north') && document.querySelector('#room-save').disabled`, 'the conflict');
  problems(); // the 409
  await page.wait('document.activeElement?.id === "room-elsewhere"', 'the notice has the focus');
  assert.doesNotMatch(await page.evaluate(main), /1 error|Reload/, 'and it is told once');
  await checkPage(page, 'the conflict');
  await page.click('main button', 'Apply resolved values');
  await page.wait('!document.querySelector("#room-save").disabled && document.activeElement === document.querySelector("main input")', 'the merged form has the focus');
  await page.click('#room-save');
  await page.wait('!location.hash.includes("/edit")', 'saved');
  const stored = (await get(`api/rooms/${encodeURIComponent(room.id)}`)).item;
  assert.deepEqual([stored.name, stored.capacity], ['Glittertind north', 11]);
  assert.deepEqual(problems(), []);
});

// Holds back the writes that match, until `letGo()`: a slow net for one request.
const holdWrites = pattern => page.evaluate(`(() => {
  const send = XMLHttpRequest.prototype.send, open = XMLHttpRequest.prototype.open, held = [];
  XMLHttpRequest.prototype.open = function (method, url) { this.heldAs = method + ' ' + url; return open.apply(this, arguments); };
  XMLHttpRequest.prototype.send = function (body) { ${pattern}.test(this.heldAs) ? held.push(() => send.call(this, body)) : send.call(this, body); };
  window.heldWrites = () => held.length;
  window.letGo = () => { XMLHttpRequest.prototype.send = send; XMLHttpRequest.prototype.open = open; held.splice(0).forEach(go => go()); };
})()`);

test('a room saved after its form was left leaves the form of the next room as it is', { timeout: 120000 }, async () => {
  await open(facilities, 'calendar');
  const [first, second] = [await roomNamed('Glittertind'), await roomNamed('Galdhøpiggen')];
  const edit = async room => {
    await page.evaluate(`location.hash = ${JSON.stringify(`#/rooms/${encodeURIComponent(room.id)}/edit`)}`);
    await page.wait(`document.querySelector("main input")?.value === ${JSON.stringify(room.name)}`, `the form of ${room.name}`);
  };
  await edit(first);
  await fill('main input', first.name + ' late');
  await holdWrites('/^PATCH .*api\\/rooms/');
  await page.click('#room-save');
  await page.wait('window.heldWrites() === 1', 'the save on its way');
  await page.evaluate('location.hash = "#/rooms/list"');
  await page.wait('!!document.querySelector("#leave-dialog")?.open || document.body.innerText.includes("Leave without saving")', 'the question');
  await page.click('button', 'Leave');
  await page.wait('location.hash.startsWith("#/rooms/list") && !document.querySelector("#room-save")', 'the list');
  await edit(second);
  await fill('main input', second.name + ' typed');
  await page.evaluate('window.letGo()');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(first.name + ' late is saved')})`, 'what was saved');
  assert.ok((await page.evaluate('location.hash')).includes(encodeURIComponent(second.id)), 'the person stays');
  assert.equal(await page.evaluate('document.querySelector("main input").value'), second.name + ' typed');
  // The same form can save after it.
  await page.click('#room-save');
  await page.wait('!location.hash.includes("/edit")', 'saved');
  assert.equal((await get(`api/rooms/${encodeURIComponent(second.id)}`)).item.name, second.name + ' typed');
  for (const room of [first, second]) {
    const now = (await get(`api/rooms/${encodeURIComponent(room.id)}`)).item;
    assert.equal((await send('PATCH', `api/rooms/${encodeURIComponent(room.id)}`, { version: now.version, name: room.name })).status, 200);
  }
  assert.deepEqual(problems(), []);
});

test('a room out of use is gone from the board, keeps its bookings, and comes back', { timeout: 120000 }, async () => {
  await open(facilities, 'rooms/list?search=galdh');
  await page.wait(`${row(1)}.includes('Galdhøpiggen')`, 'the room');
  const room = await roomNamed('galdh');
  const before = await get(`api/rooms/${encodeURIComponent(room.id)}?date=2026-12-16`);
  assert.ok(before.bookings.length > 0);
  await page.click(`${list} tbody tr input[type=checkbox]`);
  await page.click('#rooms-take-out');
  await page.click('[role=alertdialog] button, dialog button', 'Take out of use');
  await page.wait(`${row(1)}.includes('Out of use')`, 'the new status in the row');
  const board = await get(`api/rooms/board?date=2026-12-16&site=${encodeURIComponent(room.siteId)}`);
  assert.equal(JSON.stringify(board).includes('Galdhøpiggen'), false, 'gone from the board');
  assert.equal((await get(`api/rooms/${encodeURIComponent(room.id)}?date=2026-12-16`)).bookings.length, before.bookings.length);
  await page.click(`${list} tbody tr a`);
  await page.wait('document.querySelector("#room-active")?.innerText.includes("Put back in use")', 'the page of the room');
  await page.click('#room-active');
  await page.wait('document.querySelector("#room-active")?.innerText.includes("Take out of use")', 'back in use');
  assert.equal((await roomNamed('galdh')).active, true);
  assert.deepEqual(problems(), []);
});

test('C15 the door sign has no shell, is light in a dark app, hides its button on paper and calls print', { timeout: 120000 }, async () => {
  await open('cleo@example.com', 'calendar');
  await send('PUT', 'api/preferences', { locale: 'nb', mode: 'dark' });
  const room = await roomNamed('galdh');
  await load(`print/room/${encodeURIComponent(room.id)}?date=2026-12-16`);
  await page.wait('!!document.querySelector("#door-sign-print")', 'the sign');
  const text = await page.evaluate('document.body.innerText');
  assert.ok(text.includes('Galdhøpiggen') && text.includes('16. desember 2026') && text.includes('09:00–09:30'), text);
  assert.equal(await page.evaluate('!!document.querySelector("nav")'), false, 'no shell');
  assert.equal(await page.evaluate('(() => { let e = document.querySelector("h1"); const n = getComputedStyle(e).color.match(/[\\d.]+/g).map(Number); return n[0] + n[1] + n[2] < 300 || getComputedStyle(e).color.includes("oklch"); })()'), true, 'dark letters on light paper');
  await page.evaluate('window.printed = 0; window.print = () => { window.printed++; }; true');
  await page.click('#door-sign-print');
  await page.wait('window.printed === 1', 'the print dialog is asked for');
  await page.send('Emulation.setEmulatedMedia', { media: 'print' });
  assert.equal(await page.evaluate('document.querySelector("#door-sign-print").offsetParent === null'), true, 'no button on paper');
  await page.send('Emulation.setEmulatedMedia', { media: '' });
  assert.deepEqual(problems(), []);
});

test('the rooms list and a room on a phone in Norwegian', { timeout: 120000 }, async () => {
  await page.setViewport(390, 844);
  await open(facilities, 'calendar');
  await send('PUT', 'api/preferences', { locale: 'nb', mode: 'light' });
  await load('rooms/list');
  await page.wait(`${main}.includes('Romliste') && ${row(1)}.trim().length > 10`, 'the list');
  await checkPage(page, 'the list on a phone');
  const room = await roomNamed('galdh');
  await load(`rooms/${encodeURIComponent(room.id)}`);
  await page.wait(`${main}.includes('Hvem kan booke') || ${main}.includes('Hvem kan')`, 'the room');
  await checkPage(page, 'the room on a phone');
  assert.deepEqual(problems(), []);
});
