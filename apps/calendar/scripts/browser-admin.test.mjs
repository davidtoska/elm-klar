// Northstar browser cases of N13b: the audit log for an administrator and an auditor (C8), users and
// roles, leaving the company (J18), and cancelling several meetings from the events list.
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
const send = (method, path, body) => page.evaluate(`fetch(${JSON.stringify(path)}, { method: '${method}', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'admin-test-${++writes}' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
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
// The list, not the table of permissions below it.
const list = 'main table:not(#role-access table)';
const row = n => `(document.querySelector("${list} tbody tr:nth-child(${n})")?.innerText || "")`;
const person = email => `api/people/${encodeURIComponent(email)}`;
async function menu(name, item) {
  await page.wait(`${row(1)}.includes(${JSON.stringify(name)}) && document.querySelectorAll('${list} tbody tr').length === 1`, `only ${name}`);
  await page.click(`${list} tbody tr button[aria-haspopup]`);
  await page.click('[role=menuitem]', item);
}
async function choose(id, text) {
  await page.click(id);
  await page.wait(`[...document.querySelectorAll('[role="option"]')].some(e => e.textContent.trim() === ${JSON.stringify(text)})`, `the choice ${text}`);
  await page.click('[role="option"]', text);
}

test('C8 an auditor reads the log and changes nothing; users and roles are the administrator\'s', { timeout: 120000 }, async () => {
  await open('evan@example.com', 'audit');
  await page.wait(`document.querySelectorAll('${list} tbody tr').length === 25 && ${row(1)}.trim().length > 20`, 'the log');
  await checkPage(page, 'the audit log');
  assert.equal(await page.evaluate('!!document.querySelector(\'a[href="#/audit"]\')'), true, 'in the navigation');
  assert.equal(await page.evaluate('!!document.querySelector(\'a[href="#/admin/users"]\')'), false);
  assert.equal(await page.evaluate('[...document.querySelectorAll("button")].some(b => /Create event|New person/.test(b.textContent))'), false, 'no write control');
  await page.click('main table tbody tr td:nth-child(2)');
  await page.wait('/You may not open this event/.test(document.querySelector("[role=dialog]")?.innerText || "")', 'an event that is not shared stays closed');
  await page.key('Escape');
  await load('events');
  await page.wait(`document.querySelectorAll('${list} tbody tr').length > 5 && ${row(1)}.trim().length > 20`, 'the events');
  await page.wait('document.querySelectorAll("main table input[type=checkbox]").length === 0', 'nothing to select');
  assert.deepEqual(problems(), []);
  const before = (await get('api/audit')).total;
  assert.equal((await send('POST', 'api/people', { name: 'X' })).status, 403);
  assert.equal((await send('PATCH', person('cleo@example.com'), { role: 'admin', version: 1 })).status, 403);
  assert.equal((await send('POST', `${person('cleo@example.com')}/offboard`, { meetings: 'cancel', version: 1 })).status, 403);
  assert.equal((await send('POST', 'api/events/cancel', { items: [] })).status, 403);
  assert.equal((await get('api/audit')).total, before, 'and nothing was written');
  problems(); // the refused requests

  for (const email of ['evan@example.com', 'bob@example.com', 'cleo@example.com', 'employee5000@example.test']) {
    await open(email, 'admin/users');
    await page.wait(`${main}.includes('It needs the permission "Manage people and roles".')`, `No access for ${email}`);
  }
  await load('audit');
  await page.wait(`${main}.includes('It needs the permission "Read the audit log".')`, 'nor the log');
  assert.equal(await status('api/audit'), 403);
  problems();
});

test('a new person, with an address that is taken first', { timeout: 90000 }, async () => {
  await open('ada@example.com', 'admin/users');
  await page.wait(`document.querySelectorAll('${list} tbody tr').length === 25 && ${row(1)}.trim().length > 20`, 'everybody');
  await page.wait('document.querySelectorAll("#role-access [role=row], #role-access tr").length > 10', 'the table of permissions');
  await checkPage(page, 'users and roles');
  await page.click('#users-new');
  await page.click('#new-person-save');
  await page.wait('/Name/.test(document.querySelector("#new-person-form [role=alert], #new-person-form")?.innerText || "") && document.querySelectorAll("#new-person-form [aria-invalid=true]").length >= 4', 'what is missing is marked');
  await page.text('#new-person-name', 'Nina Ny');
  await page.text('#new-person-email', 'bob@example.com');
  await choose('#new-person-department', 'Sales');
  await choose('#new-person-site', 'New York');
  await page.click('#new-person-save');
  await page.wait('/already has this address/.test(document.querySelector("#new-person-form").innerText)', 'the address is taken, on its field');
  await page.text('#new-person-email', 'nina@example.com');
  await page.click('#new-person-save');
  await page.wait('!document.querySelector("#new-person-form") && /Nina Ny is added/.test(document.body.innerText)', 'saved');
  const made = (await get(person('nina@example.com'))).item;
  assert.deepEqual([made.role, made.active, made.hasAccount, made.zone], ['employee', true, false, 'America/New_York']);
  problems(); // the 422
});

test('a role changed by two administrators: 409, then saved; the log shows the diff, in Norwegian too', { timeout: 120000 }, async () => {
  await load('admin/users?search=cleo%20berg');
  await menu('Cleo Berg', 'Change role or manager');
  const version = (await get(person('cleo@example.com'))).item.version;
  assert.equal((await send('PATCH', person('cleo@example.com'), { manager: 'dana@example.com', version })).status, 200);
  await choose('#change-person-role', 'Auditor');
  await page.click('#change-person-save');
  await page.wait('document.activeElement?.id === "person-elsewhere"', 'changed elsewhere, and it has the focus');
  assert.doesNotMatch(await page.evaluate('document.querySelector("#change-person-form").innerText'), /error|Reload/i, 'no second message: no field is wrong');
  await page.click('#person-show-saved');
  await page.wait('!document.querySelector("#person-elsewhere") && document.activeElement?.id === "change-person-role"', 'what is saved, and the focus goes on in the form');
  await choose('#change-person-role', 'Facilities');
  await page.click('#change-person-save');
  await page.wait(`!document.querySelector("#change-person-form") && ${row(1)}.includes('Facilities')`, 'saved');
  const now = (await get(person('cleo@example.com'))).item;
  assert.deepEqual([now.role, now.manager.email], ['facilities', 'dana@example.com'], 'the other change is kept');
  problems(); // the 409

  const own = await send('PATCH', person('ada@example.com'), { role: 'employee', version: 1 });
  assert.equal(own.status, 403, 'nobody changes their own role');
  problems();
  await load('admin/users?search=ada%20lovelace');
  await page.wait(`${row(1)}.includes('Ada Lovelace')`, 'the own row');
  assert.equal(await page.evaluate(`!!document.querySelector("${list} tbody tr button[aria-haspopup]")`), false, 'has no menu');

  await load('audit');
  await page.wait(`${row(1)}.includes('Changed a person')`, 'the newest change first');
  await page.click('main table tbody tr td:nth-child(2)');
  await page.wait('/Employee[\\s\\S]*Facilities/.test(document.querySelector("[role=dialog]")?.innerText || "")', 'before and after');
  await checkPage(page, 'the drawer with the change');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]") && document.activeElement?.id === "audit-row-0"', 'the first closing gives the focus back to the row');
  await page.click('main button', 'Add filter');
  await choose('#audit-filters-draft-n1-field', 'Record');
  await choose('#audit-filters-draft-n1-v0', 'Person');
  await page.click('#audit-filters-popup button', 'Add');
  const total = (await get('api/audit?entity=person')).total;
  await page.wait(`location.hash.includes('entity') && ${main}.includes('${total} match')`, 'the filter');
  const filtered = await page.evaluate('location.hash.slice(2)');
  await page.click('#audit-export');
  await page.wait('!!document.querySelector(\'a[download="audit.csv"]\')', 'the file');
  const csv = decodeURIComponent((await page.evaluate('document.querySelector(\'a[download="audit.csv"]\').href')).split(',').slice(1).join(','));
  assert.equal(csv.trim().split('\n').length, 1 + total, 'the rows on the screen');
  assert.equal((await send('PUT', 'api/preferences', { ...(await get('api/session')).preferences, locale: 'nb' })).status, 200);
  await load(filtered);
  await page.wait(`document.querySelector('main h1')?.textContent === 'Revisjonslogg' && ${row(1)}.includes('Endret en person')`, 'Norwegian');
  await page.click('main table tbody tr td:nth-child(2)');
  await page.wait('/Ansatt[\\s\\S]*Eiendom og drift/.test(document.querySelector("[role=dialog]")?.innerText || "")', 'the roles by their Norwegian names');
  await send('PUT', 'api/preferences', { ...(await get('api/session')).preferences, locale: 'en' });
  assert.deepEqual(problems(), []);
});

test('an address of a record that is not there has one sentence and a way back', { timeout: 90000 }, async () => {
  for (const [hash, back] of [['rooms/nope', '#/rooms/list'], ['people/nobody', '#/people'], ['booking-pages/999', '#/booking-pages'], ['booking-pages/999/edit', '#/booking-pages'], ['rooms/nope/edit', '#/rooms/list']]) {
    await load(hash);
    await page.wait('!!document.querySelector("#status-list")', `${hash}: the way back`);
    const words = await page.evaluate(main);
    assert.equal(words.split("We couldn't find that").length, 2, `${hash}: said once: ${words}`);
    assert.doesNotMatch(words, /notFound|404/);
    assert.equal(await page.evaluate('document.querySelector("#status-list").getAttribute("href")'), back);
    assert.equal(await page.evaluate('document.querySelectorAll("h1").length'), 1);
  }
  problems();
});

test('J18 offboarding: the counts, the meetings to the manager, and no way in afterwards', { timeout: 120000 }, async () => {
  await load('admin/users?search=bob%20hansen');
  await menu('Bob Hansen', 'Deactivate');
  await page.wait('!!document.querySelector("#leave-person-form")', 'the counts');
  const plan = (await get(`${person('bob@example.com')}/offboard`)).item;
  assert.ok(plan.meetings > 0);
  assert.ok(await page.evaluate(`document.querySelector('#leave-person-form').innerText.includes('organises ${plan.meetings} coming meeting')`), 'as the server counts');
  const held = (await get('api/audit?entity=person')).total;
  await page.click('#leave-person-save');
  await page.wait('/Choose what happens/.test(document.querySelector("#leave-person-form").innerText)', 'a choice is needed');
  assert.equal((await get('api/audit?entity=person')).total, held, 'nothing was sent');
  assert.ok(await page.evaluate(`document.querySelector('#leave-person-form').innerText.includes('Give them to ${plan.manager.name}')`));
  await page.click('#leave-person-form input[type=radio]');
  await page.text('#leave-person-form textarea', 'Bob has a new job');
  await page.click('#leave-person-save');
  await page.wait(`!document.querySelector("#leave-person-form") && /Bob Hansen is deactivated/.test(document.body.innerText)`, 'done');
  const after = (await get(`${person('bob@example.com')}/offboard`)).item;
  assert.deepEqual([after.person.active, after.meetings], [false, 0]);
  await load('booking-pages?search=bob');
  await page.wait('/Closed: the owner is not active/.test(document.querySelector("main table")?.innerText || "")', 'his booking page is said to be closed');
  assert.equal(await page.evaluate('!!document.querySelector("#booking-active-bob-intro")'), false, 'and has no switch');
  await load('admin/users?search=bob%20hansen');
  const mine = await get(`${person(plan.manager.email)}/offboard`);
  assert.ok(mine.item.meetings >= plan.meetings, 'the manager organises them');
  assert.deepEqual(problems(), []);
  assert.equal((await send('POST', 'auth/demo', { email: 'bob@example.com' })).status, 403, 'and Bob is not let in');
  problems();
  // Back again: the account, not the meetings.
  await menu('Bob Hansen', 'Activate again');
  await page.wait('/Bob Hansen is active again/.test(document.body.innerText)', 'active');
  assert.equal((await get(person('bob@example.com'))).item.active, true);
});

test('several meetings are cancelled with a note; one that is somebody else\'s stops them all', { timeout: 120000 }, async () => {
  await open('dana@example.com', 'events');
  const made = [];
  for (const title of ['Zebra one', 'Zebra two']) {
    const got = await send('POST', 'api/events', { title, start: '2026-12-15T06:00', end: '2026-12-15T06:30', zone: 'Europe/Oslo', guests: [{ email: 'cleo@example.com' }] });
    assert.equal(got.status, 201);
    made.push(got.body.event.id);
  }
  await open('cleo@example.com', 'events');
  assert.equal((await send('POST', 'api/events', { title: 'Zebra three', start: '2026-12-15T07:00', end: '2026-12-15T07:30', zone: 'Europe/Oslo', guests: [{ email: 'dana@example.com' }] })).status, 201);
  await open('dana@example.com', 'events?search=zebra');
  await page.wait(`document.querySelectorAll('${list} tbody tr').length === 3 && ${row(3)}.includes('Zebra')`, 'three');
  await page.click('main table thead input[type=checkbox]');
  await page.click('#events-cancel');
  await page.click('[role=alertdialog] button, [role=dialog] button', 'Cancel the meetings');
  await page.wait('/Only meetings you organise/.test(document.querySelector("[role=alertdialog], [role=dialog]")?.innerText || "")', 'refused as a whole');
  assert.equal((await get('api/events?q=zebra')).total, 3, 'none was cancelled');
  problems(); // the 403
  await page.click('[role=alertdialog] button, [role=dialog] button', 'Keep them');
  await page.wait('!document.querySelector("[role=alertdialog], [role=dialog]")', 'closed');
  await page.click('main table tbody tr:nth-child(3) input[type=checkbox]');
  await page.click('#events-cancel');
  await page.text('#events-cancel-note', 'The room floods');
  await page.click('[role=alertdialog] button, [role=dialog] button', 'Cancel the meetings');
  await page.wait('/2 meetings are cancelled/.test(document.body.innerText)', 'both');
  await page.wait('!document.querySelector("#events-cancel")', 'the selection is gone');
  assert.deepEqual(problems(), []);
  await open('cleo@example.com', 'events');
  const told = (await get('api/notifications?code=event.cancelled')).items.filter(n => n.data.reason === 'The room floods');
  assert.equal(told.length, 2, 'the guest reads the note');
});
