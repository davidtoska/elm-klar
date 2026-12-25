// Northstar browser cases of N15b: J11 (Frida sets out of office from the account menu; Bob's
// invitation for that day is declined with her note and the editor tells him), the days removed
// again, the dialog in Norwegian on a phone, an auditor without the menu item, and the reminder of a
// meeting that starts soon: a toast that stays, opens the meeting and is not shown twice. Own file,
// own server.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { startApp } from './server.mjs';

let app;
let page;

before(async () => {
  app = await startApp({ prefix: '/calendar-app', clockValue: '2026-12-14T09:30:00+01:00' });
  page = await browser({ waitMs: 25000 });
  await page.send('Emulation.setTimezoneOverride', { timezoneId: 'Europe/Oslo' });
  await page.setViewport(1280, 900);
  await page.send('Page.navigate', { url: `${app.url}/` });
  await page.wait('!!document.querySelector("#auth-email")', 'the sign-in form');
});

after(async () => {
  await page?.close();
  await app?.close();
});

const problems = () => page.errors.filter(e => !/\/auth\/me/.test(e.url || ''));
const text = 'document.body.innerText';
const dialog = '(document.querySelector("[role=dialog]")?.innerText || "")';
const get = path => page.evaluate(`fetch(${JSON.stringify(path)}).then(r => r.json())`);
let writes = 0;
const post = async (path, body, status) => {
  const got = await page.evaluate(`fetch(${JSON.stringify(path)}, { method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'away-test-${++writes}' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
  assert.equal(got.status, status, JSON.stringify(got.body));
  return got.body;
};
async function as(email, hash) {
  await post('auth/demo', { email }, 200);
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/${hash}` });
  await page.wait('!!document.querySelector(\'a[href="#/workplace"]\')', `${email} signed in`);
}
// Presses the element an expression names, with the mouse.
async function press(expression, what) {
  await page.wait(`!!(${expression})`, what);
  await page.evaluate(`document.querySelectorAll('[data-press]').forEach(e => e.removeAttribute('data-press')), (${expression}).setAttribute('data-press', '')`);
  await page.click('[data-press]');
}
const type = async value => { await page.send('Input.insertText', { text: value }); await new Promise(done => setTimeout(done, 60)); };
const button = name => press(`[...document.querySelectorAll("button, [role=menuitem]")].find(b => (b.getAttribute("aria-label") || b.innerText).trim() === ${JSON.stringify(name)})`, name);
const language = async locale => assert.equal(await page.evaluate(`fetch('api/preferences', { method: 'PUT', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'away-${locale}' }, body: JSON.stringify({ locale: '${locale}' }) }).then(r => r.status)`), 200);
async function openAway(item, menu) {
  await button(menu);
  await page.wait(`[...document.querySelectorAll("[role=menuitem]")].some(b => b.innerText.trim() === ${JSON.stringify(item)})`, 'the account menu');
  await button(item);
  await page.wait('!!document.querySelector("[role=dialog]")', 'the dialog');
}
// The browser's own day: the picker's limits follow it, the server's clock only asks that it is not past.
const day = n => { const d = new Date(Date.now() + n * 86400000); return d.toLocaleDateString('sv-SE', { timeZone: 'Europe/Oslo' }); };
const typed = iso => iso.split('-').reverse().join('.');

test('J11: Frida sets out of office; an invitation for that day is declined with her note', async () => {
  const away = day(40);
  await as('bob@example.com', 'week/2026-12-14');
  const before = (await post('api/events', { title: 'Already planned', start: `${away}T10:00`, end: `${away}T11:00`, zone: 'Europe/Oslo', guests: [{ email: 'frida@example.com' }] }, 201)).event.id;
  await as('frida@example.com', 'week/2026-12-14');
  await openAway('Out of office…', 'Account menu');
  await page.wait(`${dialog}.includes('No days away are set.')`, 'the list has arrived');
  await button('Set out of office');
  await page.wait('document.activeElement && /Choose the first and the last day|date/i.test(document.querySelector("[role=dialog]").innerText)', 'the days are asked for');
  await press(`document.querySelectorAll('[role=dialog] input[type=text]')[0]`, 'the first day');
  await type(typed(away));
  await press(`document.querySelectorAll('[role=dialog] input[type=text]')[1]`, 'the last day');
  await type(typed(away));
  await press('document.querySelector("#away-note")', 'the note');
  await type('Moving house');
  await button('Set out of office');
  await page.wait(`${text}.includes('One meeting was declined.')`, 'the answer says what was declined');
  await page.wait(`${dialog}.includes('Moving house')`, 'the days are in the list');
  assert.deepEqual((await get('api/out-of-office')).items.map(i => [i.from, i.to, i.note]), [[away, away, 'Moving house']]);
  await checkPage(page);
  assert.deepEqual(problems(), []);

  await as('bob@example.com', `event/bob%40example.com/${before}`);
  await page.wait(`${text}.includes('Moving house')`, 'Bob reads her note');
  await page.send('Page.navigate', { url: `${app.url}/#/event/new?title=N15b%20later&start=${away}T13:00&end=${away}T14:00` });
  await page.wait('!!document.querySelector("#event-form")', 'the editor');
  await press(`document.getElementById([...document.querySelectorAll('#event-form label')].find(l => l.textContent.trim() === 'Guests').htmlFor)`, 'Guests');
  await type('Frida');
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes('Frida Nilsen'))`, 'the picker finds Frida');
  await page.evaluate(`[...document.querySelectorAll('[role=option]')].find(o => o.textContent.includes('Frida Nilsen')).click()`);
  await page.key('Escape');
  await page.wait(`[...document.querySelectorAll('ul[aria-label="Availability"] li')].some(li => /Frida/.test(li.innerText) && /Out of office/.test(li.innerText))`, 'Out of office in the availability list');
  await button('Save');
  await page.wait(`/Frida .* is out of office then and has declined/.test(${text})`, 'the editor says who declined');
  const [stored] = (await get('api/events?q=N15b%20later&from=' + away + '&to=' + away)).items;
  await page.send('Page.navigate', { url: `${app.url}/#/event/bob%40example.com/${stored.eventId ?? stored.id}` });
  await page.wait(`${text}.includes('Moving house')`, 'the later invitation is declined with her note');
});

test('the days are removed again, in Norwegian on a phone; an auditor has no such item', async () => {
  await page.setViewport(390, 844);
  await as('frida@example.com', 'week/2026-12-14');
  await language('nb');
  await as('frida@example.com', 'week/2026-12-14');
  await openAway('Fravær…', 'Kontomeny');
  await page.wait(`${dialog}.includes('Moving house')`, 'her days');
  assert.match(await page.evaluate(dialog), /Dagene du er borte/);
  await checkPage(page);
  await press('[...document.querySelectorAll("[role=dialog] button")].find(b => /^Fjern /.test(b.getAttribute("aria-label") || b.innerText))', 'remove');
  await page.wait(`${text}.includes('Fraværet er fjernet.')`, 'the toast');
  await page.wait(`${dialog}.includes('Ingen fraværsdager er satt.')`, 'an empty list');
  assert.equal((await get('api/out-of-office')).items.length, 0);
  await language('en');
  await page.setViewport(1280, 900);

  await page.evaluate('localStorage.clear()');
  await as('evan@example.com', 'week/2026-12-14');
  await button('Account menu');
  await page.wait('document.querySelectorAll("[role=menuitemradio]").length > 3', 'the menu');
  assert.equal(await page.evaluate('[...document.querySelectorAll("[role=menuitem]")].some(b => /Out of office/.test(b.innerText))'), false);
});

test('a reminder stays on screen, opens the meeting and is shown once', async () => {
  await as('ada@example.com', 'workplace');
  const made = await post('api/events', { title: 'Budget talk', start: '2026-12-14T11:00', end: '2026-12-14T11:30', zone: 'Europe/Oslo', location: 'Oslo office', reminderMinutes: 120 }, 201);
  // The server's timer runs once a minute.
  await new Promise(done => setTimeout(done, 45000));
  await page.wait(`fetch('api/notifications?code=event.reminder').then(r => r.json()).then(r => r.items.some(i => i.data.title === 'Budget talk'))`, 'the server writes the reminder');
  await as('ada@example.com', 'workplace');
  await page.wait(`${text}.includes('Soon: Budget talk') && ${text}.includes('Starts at 11:00 · Oslo office')`, 'the toast');
  await checkPage(page);
  await press(`[...document.querySelectorAll('button')].filter(b => b.innerText.trim() === 'Open').find(b => { let e = b; while (e && !/Soon: Budget talk/.test(e.innerText)) e = e.parentElement; return e && e.innerText.length < 200; })`, 'Open');
  await page.wait(`location.hash.includes(${JSON.stringify(made.event.id)}) && !${text}.includes('Soon: Budget talk')`, 'the meeting, without the toast');
  await page.wait(`fetch('api/notifications?code=event.reminder&seen=0').then(r => r.json()).then(r => !r.items.some(i => i.data.title === 'Budget talk'))`, 'and it counts as read');
  await as('ada@example.com', 'workplace');
  await new Promise(done => setTimeout(done, 1500));
  assert.equal(await page.evaluate(`${text}.includes('Soon: Budget talk')`), false);
  assert.deepEqual(problems(), []);
});

test('a reminder that is closed with the cross is read, and does not come back', async () => {
  await as('ada@example.com', 'workplace');
  await post('api/events', { title: 'Cross talk', start: '2026-12-14T11:30', end: '2026-12-14T12:00', zone: 'Europe/Oslo', reminderMinutes: 150 }, 201);
  await new Promise(done => setTimeout(done, 45000));
  await page.wait(`fetch('api/notifications?code=event.reminder').then(r => r.json()).then(r => r.items.some(i => i.data.title === 'Cross talk'))`, 'the server writes the reminder');
  // In the person's language also on a machine that does not know it yet.
  await language('nb');
  await page.evaluate('localStorage.clear()');
  await as('ada@example.com', 'workplace');
  await page.wait(`/(Soon|Snart): Cross talk/.test(${text})`, 'the toast');
  assert.match(await page.evaluate(text), /Snart: Cross talk/, 'in Norwegian');
  await language('en');
  await page.evaluate('localStorage.clear()');
  await as('ada@example.com', 'workplace');
  await page.wait(`${text}.includes('Soon: Cross talk')`, 'the toast');
  await press(`[...document.querySelectorAll('.klar-toast')].find(e => /Soon: Cross talk/.test(e.innerText))?.querySelector('button[aria-label]')`, 'the cross');
  await page.wait(`!${text}.includes('Soon: Cross talk')`, 'the toast is gone');
  await page.wait(`fetch('api/notifications?code=event.reminder&seen=0').then(r => r.json()).then(r => !r.items.some(i => i.data.title === 'Cross talk'))`, 'and it counts as read');
  await as('ada@example.com', 'workplace');
  await new Promise(done => setTimeout(done, 1500));
  assert.equal(await page.evaluate(`${text}.includes('Soon: Cross talk')`), false);
  assert.deepEqual(problems(), []);
});
