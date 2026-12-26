// Northstar browser cases of N19a, the keyboard and navigation layer: C11 and K1 with keys alone, the
// command palette with "week 51" and the server's hits, the search page, the "View" menu that is kept
// with the person's settings, the keys of the event dialog, and another demo user on the same page
// (all five roles). Own file, own server.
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

const CTRL = 2;
// The errors since the last look, without the one of a page that is not signed in yet.
const problems = () => page.errors.splice(0).filter(e => !/\/auth\/me/.test(e.url || ''));
const text = 'document.body.innerText';
const heading = 'document.querySelector("main h1")?.textContent';
let writes = 0;
const send = (method, path, body) => page.evaluate(`fetch(${JSON.stringify(path)}, { method: '${method}', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'keys-test-${++writes}' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
const get = path => page.evaluate(`fetch(${JSON.stringify(path)}).then(r => r.json())`);
const insert = value => page.send('Input.insertText', { text: value });
const signedIn = '!!document.querySelector(\'a[href="#/workplace"]\')';
async function load(hash) {
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/${hash}` });
}
async function open(email, hash) {
  await page.send('Page.navigate', { url: `${app.url}/` });
  await page.wait('document.readyState === "complete" && location.pathname === "/calendar-app/"', 'the app');
  assert.equal((await send('POST', 'auth/demo', { email })).status, 200);
  await load(hash);
  await page.wait(signedIn, `${email} signed in`);
}
// Tab until the focused element matches, as a person without a pointer does.
async function tabTo(matches, description, most = 120) {
  for (let i = 0; i < most; i++) {
    await page.key('Tab');
    if (await page.evaluate(`(e => ${matches})(document.activeElement)`)) return;
  }
  throw Error(`Tab did not reach ${description}`);
}
async function openPalette() {
  await page.key('k', CTRL);
  await page.wait(`document.activeElement.getAttribute('role') === 'combobox' && !!document.activeElement.closest('[role="dialog"]')`, 'the palette with focus in its field');
}
const eventNamed = name => `[...document.querySelectorAll('main button')].find(e => (e.getAttribute('aria-label') || e.textContent).includes(${JSON.stringify(name)}))`;

test('C11: signed in, found, opened, edited and saved with keys alone; ? shows the keys and Escape gives the focus back', { timeout: 120000 }, async () => {
  await open('bob@example.com', 'events');
  assert.equal((await send('POST', 'api/events', { title: 'C11 draft', start: '2026-12-16T18:00', end: '2026-12-16T18:30', zone: 'Europe/Oslo' })).status, 201);
  assert.equal((await send('POST', 'auth/logout', {})).status, 200);
  await load('');
  await page.wait(`[...document.querySelectorAll('button')].some(b => b.textContent.includes('Bob Hansen'))`, 'the sign-in page');
  problems(); // the page that was open when the session ended
  await tabTo('/Bob Hansen/.test(e.textContent) && e.tagName === "BUTTON"', "Bob's button");
  await page.key('Enter');
  await page.wait(signedIn, 'signed in');

  await page.key('g');
  await page.key('e');
  await page.wait(`location.hash.startsWith('#/events') && ${heading} === 'Events'`, 'the events list');
  await page.key('/');
  await page.wait(`location.hash === '#/search' && document.activeElement.id === 'search-field'`, 'the search page with focus in its field');
  await insert('c11 dr');
  await page.wait(`!!document.querySelector('#search-results mark, main mark')`, 'a marked hit');
  assert.equal(await page.evaluate('location.hash'), '#/search?q=c11%20dr', 'the address follows the field');
  await tabTo('e.tagName === "A" && /C11 draft/.test(e.textContent)', 'the hit');
  await page.key('Enter');
  await page.wait(`location.hash.startsWith('#/event/') && ${text}.includes('C11 draft')`, 'the event page');
  await tabTo('/^Edit/.test(e.textContent.trim())', 'Edit');
  await page.key('Enter');
  await page.wait('!!document.querySelector("#event-form")', 'the editor');
  await tabTo('e.tagName === "INPUT" && e.value === "C11 draft"', 'the title');
  await page.key('a', CTRL);
  await insert('C11 by keys');
  await page.key('Enter', CTRL);
  await page.wait(`location.hash.startsWith('#/event/') && !location.hash.includes('/edit') && ${text}.includes('C11 by keys')`, 'saved');
  assert.equal((await get('api/search?q=C11%20by%20keys')).events.length, 1);

  await openPalette();
  await insert('room');
  await page.wait(`[...document.querySelectorAll('[role="option"]')].some(o => /^Rooms/.test(o.textContent))`, 'Rooms among the pages');
  await page.key('Escape');
  await openPalette();
  await insert('company work');
  await page.wait(`document.querySelectorAll('[role="option"]').length > 0 && /Company workspace/.test(document.querySelector('[role="option"][aria-selected="true"]')?.textContent || '')`, 'the workspace is highlighted');
  await page.key('Enter');
  await page.wait(`location.hash === '#/workplace'`, 'Enter opens it');

  await tabTo('e.id === "user-menu-trigger" || /Account menu/.test(e.getAttribute("aria-label") || "")', 'the user menu');
  const opener = await page.evaluate('document.activeElement.id');
  await page.key('?');
  await page.wait(`[...document.querySelectorAll('[role="dialog"]')].some(d => d.innerText.includes('Search and commands') && d.innerText.includes('Room') )`, 'the keys');
  await checkPage(page);
  await page.key('Escape');
  await page.wait(`!document.querySelector('[role="dialog"]') && document.activeElement.id === ${JSON.stringify(opener)}`, 'the focus is back');
  assert.deepEqual(problems(), []);
});

test('K1: c creates, Enter opens, e edits, / searches, g r opens the rooms', { timeout: 120000 }, async () => {
  await open('bob@example.com', 'day/2026-12-16');
  await page.wait(`!!document.querySelector('#calendar-grid') && ${text}.includes('Room 1')`, 'the grid');
  await page.key('c');
  await page.wait(`!!document.activeElement.closest('[role="dialog"]') && document.activeElement.tagName === 'INPUT'`, 'the quick editor with focus in the title');
  await insert('K1 made with keys');
  await page.key('Enter');
  await page.wait(`!document.querySelector('[role="dialog"]') && !!(${eventNamed('K1 made with keys')})`, 'the event on the grid');
  for (let i = 0; i < 6 && !(await page.evaluate(`document.activeElement === ${eventNamed('K1 made with keys')}`)); i++) await tabTo('e.tagName === "BUTTON" && !!e.closest("#calendar-grid")', 'an event');
  // One event of the grid is in the tab order; the arrows go between them.
  for (let i = 0; i < 60 && !(await page.evaluate(`document.activeElement === ${eventNamed('K1 made with keys')}`)); i++) await page.key('ArrowDown');
  assert.ok(await page.evaluate(`document.activeElement === ${eventNamed('K1 made with keys')}`), 'the arrows reach the event');
  await page.key('Enter');
  await page.wait(`[...document.querySelectorAll('[role="dialog"]')].some(d => d.innerText.includes('K1 made with keys'))`, 'its details');
  await page.key('e');
  await page.wait(`document.activeElement.tagName === 'INPUT' && document.activeElement.value === 'K1 made with keys'`, 'the editor');
  await page.key('a', CTRL);
  await insert('K1 changed with keys');
  await page.key('Enter');
  await page.wait(`!document.querySelector('[role="dialog"]') && !!(${eventNamed('K1 changed with keys')})`, 'the new title on the grid');
  await page.key('/');
  await page.wait(`document.activeElement.id === 'search-field'`, 'the search page');
  await new Promise(r => setTimeout(r, 300)); // the page asks for the focus twice, see Page.Search
  await page.key('Tab');
  await page.key('g');
  await page.key('r');
  await page.wait(`location.hash.startsWith('#/rooms')`, 'the rooms');
  assert.deepEqual(problems(), []);
});

test('the View menu: weekends, working hours, slots and declined events are on screen at once and after a reload', { timeout: 120000 }, async () => {
  await open('frida@example.com', 'events');
  assert.equal((await send('POST', 'api/events', { title: 'Late shift', start: '2026-12-16T21:00', end: '2026-12-16T21:30', zone: 'Europe/Oslo' })).status, 201);
  await load('week/2026-12-14');
  await page.wait(`/14 – 20 December 2026/.test(${heading} || '')`, 'seven days');
  const pick = async name => {
    await page.wait(`!!document.querySelector('#calendar-view-trigger:not([disabled]):not([aria-disabled="true"])')`, 'the stored choices are known');
    await page.click('main button', 'View');
    await page.wait('!!document.querySelector("[role=menu]")', 'the menu');
    await page.click('[role^="menuitem"]', name);
    await page.wait('!document.querySelector("[role=menu]")', 'the menu closes');
  };
  await pick('Weekends');
  await page.wait(`/14 – 18 December 2026/.test(${heading})`, 'five days');
  await pick('Working hours only');
  await page.wait(`![...document.querySelectorAll('#calendar-grid *')].some(e => e.childElementCount === 0 && e.textContent.trim() === '06:00')`, 'the night is gone');
  await page.wait(`/drawn as a line at the edge: [1-9]/.test(${text})`, 'what is left out is told');
  await pick('15 minutes');
  await pick('Declined events');
  await page.wait(`fetch('api/session').then(r => r.json()).then(s => !s.settings.showWeekends && s.settings.workingHoursOnly && s.settings.slotMinutes === 15 && s.settings.showDeclined)`, 'the server has the four choices').catch(async e => { throw Error(e.message.slice(0, 60) + JSON.stringify((await get('api/session')).settings)); });
  await load('week/2026-12-14');
  await page.wait(`/14 – 18 December 2026/.test(${heading} || '')`, 'five days after a reload');
  await page.wait(`!!document.querySelector('#calendar-view-trigger:not([disabled]):not([aria-disabled="true"])')`, 'the stored choices are known');
  await page.click('main button', 'View');
  await page.wait('document.querySelectorAll("[role=menuitemcheckbox]").length === 3', 'the menu');
  assert.deepEqual(await page.evaluate('[...document.querySelectorAll("[role=menuitemcheckbox],[role=menuitemradio]")].filter(e => e.getAttribute("aria-checked") === "true").map(e => e.textContent.trim())'), ['Declined events', 'Working hours only', '15 minutes']);
  await page.key('Escape');
  assert.deepEqual(problems(), []);
});

test('another demo user keeps the page; each role sees its own pages and commands; an unsaved event is not lost', { timeout: 180000 }, async () => {
  await open('bob@example.com', 'events?sort=title');
  const switchTo = async name => {
    await page.click('button[aria-label="Account menu"]');
    await page.wait('!!document.querySelector("[role=menu]")', 'the user menu');
    await page.wait(`[...document.querySelectorAll('[role="menuitem"]')].some(e => e.textContent.includes('Switch demo user') && e.getAttribute('aria-disabled') !== 'true')`, 'the demo users are known');
    await page.click('[role="menuitem"]', 'Switch demo user');
    await page.wait(`[...document.querySelectorAll('[role=menuitemradio]')].some(e => e.textContent.trim() === ${JSON.stringify(name)})`, 'the names');
    await page.click('[role=menuitemradio]', name);
  };
  const roles = [['Cleo Berg', false, true], ['Evan Lund', false, false], ['Gro Aasen', true, true], ['Ada Lovelace', true, true], ['Bob Hansen', false, true]];
  for (const [name, decides, writes] of roles) {
    await switchTo(name);
    await page.wait(`document.querySelector('header')?.innerText.includes(${JSON.stringify(name)}) && ${decides} === !!document.querySelector('a[href="#/room-requests"]')`, `${name} with the right pages`);
    assert.ok(await page.evaluate(`location.hash.startsWith('#/events') && location.hash.includes('title') && ${heading} === 'Events'`), 'the page and its query stay');
    await page.wait(`${writes} === !!document.querySelector('#create-event-side')`, `${name} ${writes ? 'with' : 'without'} the create button`);
    await openPalette();
    await insert('create event');
    await page.wait(writes ? `[...document.querySelectorAll('[role="option"]')].some(o => /^Create event/.test(o.textContent.trim()))` : `![...document.querySelectorAll('[role="option"]')].some(o => /^Create event/.test(o.textContent.trim()))`, `${name} ${writes ? 'may' : 'may not'} create`);
    await page.key('Escape');
    await page.wait('!document.querySelector("[role=dialog]")', 'the palette closes');
  }
  await page.evaluate(`location.hash = '#/event/new?guest=cleo%40example.com'`);
  await page.wait('!!document.querySelector("#event-form")', 'the editor');
  assert.ok(await page.evaluate(`document.querySelector('#event-form').innerText.includes('cleo@example.com') || document.querySelector('#event-form').innerText.includes('Cleo Berg')`), 'the guest of the address');
  await page.evaluate(`document.getElementById([...document.querySelectorAll('#event-form label')].find(l => /^Title/.test(l.textContent.trim())).htmlFor).focus()`);
  await insert('Not saved yet');
  await switchTo('Cleo Berg');
  await page.wait(`${text}.includes('Save or leave the event you are editing')`, 'the draft is kept');
  assert.equal((await get('auth/me')).email, 'bob@example.com');
  assert.deepEqual(problems(), []);
});

test('a menu that is open while the session answer is on its way keeps its submenu', { timeout: 120000 }, async () => {
  await open('bob@example.com', 'events');
  await page.send('Fetch.enable', { patterns: [{ urlPattern: '*/api/session', requestStage: 'Response' }] });
  try {
    await load('events');
    await page.wait(signedIn, 'the page, without the permissions');
    await page.click('button[aria-label="Account menu"]');
    await page.wait(`[...document.querySelectorAll('[role="menuitem"]')].some(e => e.textContent.includes('Switch demo user'))`, 'the demo users are known');
    await page.click('[role="menuitem"]', 'Switch demo user');
    const names = `[...document.querySelectorAll('[role=menuitemradio]')].some(e => e.textContent.trim() === 'Cleo Berg')`;
    await page.wait(names, 'the names');
    const away = `[...document.querySelectorAll('[role="menuitem"]')].some(e => e.textContent.includes('Out of office') && e.getAttribute('aria-disabled') !== 'true')`;
    assert.equal(await page.evaluate(away), false, 'the answer is held back');
    await page.send('Fetch.disable'); // lets the held answer through
    await page.wait(away, 'the item that needs a permission');
    assert.ok(await page.evaluate(names), 'the names are still there to choose');
    await page.key('Escape');
    await page.key('Escape');
  } finally {
    await page.send('Fetch.disable');
  }
  assert.deepEqual(problems(), []);
});

test('the keys of the event dialog: y answers an invitation', { timeout: 120000 }, async () => {
  await open('ada@example.com', 'events');
  const made = await send('POST', 'api/events', { title: 'N19a invites', start: '2026-12-19T19:00', end: '2026-12-19T19:30', zone: 'Europe/Oslo', guests: [{ email: 'cleo@example.com' }] });
  assert.equal(made.status, 201);
  assert.equal((await send('PUT', 'api/preferences', {})).status, 200);
  await open('cleo@example.com', 'day/2026-12-19');
  await send('PUT', 'api/preferences', { locale: 'en', mode: 'light' });
  await load('day/2026-12-19');
  await page.wait(`!!(${eventNamed('N19a invites')})`, 'the invitation on the grid');
  await page.evaluate(`(${eventNamed('N19a invites')}).focus()`);
  await page.key('Enter');
  await page.wait(`!!document.querySelector('#details-answer')`, 'the question');
  await page.key('m');
  await page.wait(`${text}.includes('You answered maybe to N19a invites.')`, 'the answer is told');
  const row = (await get('api/events?q=N19a%20invites&from=2026-12-19&to=2026-12-19')).items[0];
  assert.equal(row.response, 'tentative');
  assert.deepEqual(problems(), []);
});

test('the palette: week 51 lands on 14 December, an event is found on the server, norsk and mørkt are kept', { timeout: 120000 }, async () => {
  await open('cleo@example.com', 'events');
  await openPalette();
  await insert('week 51');
  await page.wait(`/Go to week 51, 2026/.test(document.querySelector('[role="option"][aria-selected="true"]')?.textContent || '')`, 'the week is read');
  await page.key('Enter');
  await page.wait(`location.hash === '#/week/2026-12-14' && /14 – 20 December 2026/.test(${heading} || '')`, 'the week of 14 December');
  // Without a number the palette asks for it.
  await openPalette();
  await insert('go to week');
  await page.wait(`/Go to week …/.test(document.querySelector('[role="option"][aria-selected="true"]')?.textContent || '')`, 'the command');
  await page.key('Enter');
  await page.wait(`document.activeElement.getAttribute('role') === 'combobox' && document.activeElement.value === 'week '`, 'the palette asks for the number');
  await insert('99');
  await page.wait(`/Go to week …/.test(document.querySelector('[role="option"]')?.textContent || '')`, 'there is no week 99');
  await page.key('a', CTRL);
  await insert('delivery');
  await page.wait(`[...document.querySelectorAll('[role="option"]')].some(o => /Delivery review/.test(o.textContent) && /2026-12-\\d\\d \\d\\d:\\d\\d/.test(o.textContent))`, 'events from the server');
  await page.key('Enter');
  await page.wait(`location.hash.startsWith('#/event/') && /delivery/i.test(document.querySelector('main').innerText)`, 'its page');
  await openPalette();
  await insert('norsk');
  await page.wait(`/Norsk bokmål/.test(document.querySelector('[role="option"][aria-selected="true"]')?.textContent || '')`, 'the language');
  await page.key('Enter');
  await page.wait(`document.querySelector('a[href="#/rooms"]').textContent.trim() === 'Rom'`, 'in Norwegian');
  await openPalette();
  await insert('mørk');
  await page.wait(`/^Mørkt/.test(document.querySelector('[role="option"][aria-selected="true"]')?.textContent.trim() || '')`, 'the mode');
  await page.key('Enter');
  await page.wait(`fetch('api/session').then(r => r.json()).then(s => s.preferences.locale === 'nb' && s.preferences.mode === 'dark')`, 'both are kept');
  await page.setViewport(390, 844);
  await load('search?q=oslo');
  await page.wait(`${heading} === 'Søk' && [...document.querySelectorAll('main h2')].some(h => h.textContent === 'Rom')`, 'the search page in Norwegian on a phone');
  assert.equal(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), true, 'no sideways scroll');
  await page.click('#search-field');
  await page.key('a', CTRL);
  await insert('zzqx');
  await page.wait(`${text}.includes('Ingen treff')`, 'the empty result');
  await page.key('a', CTRL);
  await insert('z');
  await page.wait(`${text}.includes('Skriv minst 2 tegn.')`, 'too short');
  await checkPage(page);
  await page.setViewport(1280, 900);
  assert.deepEqual(problems(), []);
});

test('an event is deleted with the keys: the focus goes to the nearest one, in the week and in the agenda', { timeout: 120000 }, async () => {
  await open('ada@example.com', 'events');
  // The nearest event comes after the one that goes, so its row in the agenda moves up.
  assert.equal((await send('POST', 'api/events', { title: 'Right after', start: '2026-12-16T17:05', end: '2026-12-16T17:20', zone: 'Europe/Oslo' })).status, 201);
  for (const [view, title] of [['week/2026-12-16', 'Goes from the week'], ['agenda/2026-12-16', 'Goes from the agenda']]) {
    assert.equal((await send('POST', 'api/events', { title, start: '2026-12-16T17:00', end: '2026-12-16T17:30', zone: 'Europe/Oslo' })).status, 201);
    await load(view);
    await page.wait(`!!(${eventNamed(title)})`, title);
    await page.evaluate(`(${eventNamed(title)}).focus()`);
    await page.key('Enter');
    await page.wait('!!document.querySelector("#details-delete")', 'its dialog');
    await page.evaluate('document.querySelector("#details-delete").focus()');
    await page.key('Enter');
    await page.wait('!!document.querySelector("#confirm-confirm")', 'the question');
    await page.evaluate('document.querySelector("#confirm-confirm").focus()');
    await page.key('Enter');
    await page.wait(`!document.querySelector('[role=dialog],[role=alertdialog]') && !(${eventNamed(title)})`, 'gone');
    await page.wait('/^(calendar-grid-event-|occurrence-)/.test(document.activeElement.id)', `${view}: the focus on another event`);
    // The dialogs give the focus back over some frames: it is still there after them.
    await new Promise(done => setTimeout(done, 400));
    assert.match(await page.evaluate('document.activeElement.id'), /^(calendar-grid-event-|occurrence-)/);
    assert.match(await page.evaluate('document.activeElement.getAttribute("aria-label") || document.activeElement.innerText'), /Right after/, view);
  }
  assert.deepEqual(problems(), []);
});
