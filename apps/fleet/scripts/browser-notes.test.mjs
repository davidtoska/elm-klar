// Fleet browser cases of D6: the internal notes on an exception and on an order (who writes, who is
// told, who only reads), and the Calendar tab of the maintenance screen against the API.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, signIn, signOut, press, checkPage, problems } from './server.mjs';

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
const day = iso => new Date(iso + 'T12:00:00Z').toLocaleDateString('en-GB', { timeZone: 'UTC', weekday: 'long', month: 'long', day: 'numeric', year: 'numeric' }).replace(',', '');

test('D6 a note on an exception tells its assignee; the assignee answers, and a viewer reads without an input', { timeout: 240000 }, async () => {
  const dana = await apiSignIn(server.url, people.dana);
  const open = (await api(server.url, dana, 'GET', '/api/exceptions?pageSize=50')).body.items.find(e => e.status === 'open');
  await api(server.url, dana, 'POST', `/api/exceptions/${open.id}/acknowledge`, { version: open.version });

  await size(1280, 900);
  await signIn(page, server.url, people.mats, `/exceptions/${open.id}`);
  await see(page, 'Internal notes');
  await page.wait(`!!document.querySelector('#exception-notes textarea, [id^="exception-notes"][id$="input"], textarea[id^="exception-notes"]')`, 'the note field');
  await page.text('textarea[id^="exception-notes"]', 'The customer is **home** after 16:00.');
  await press(page, 'main button', /^(Post|Send|Comment|Post comment)$/);
  await page.wait(`document.querySelector('main').innerText.includes('The customer is home after 16:00.')`, 'the note in the list');
  await page.wait(`document.querySelector('textarea[id^="exception-notes"]').value === ''`, 'an empty field after the save');
  await page.wait('document.activeElement.id === "exception-notes-draft"', 'the focus in the field after the save');
  assert.deepEqual(await checkPage(page), []);
  await page.evaluate(`document.querySelector('textarea[id^="exception-notes"]').scrollIntoView({ block: 'end' })`);
  await shot('d6-exception-1280');
  await signOut(page);

  await signIn(page, server.url, people.dana, '/');
  await page.click('#notices-bell');
  await see(page, `Note on ${open.number} from Mats Manager`);
  await press(page, '[role=dialog] button', new RegExp('^Note on ' + open.number));
  await page.wait(`location.pathname === '/exceptions/${open.id}'`, 'the exception of the note');
  await see(page, 'The customer is home after 16:00.');
  await press(page, 'main button', /^Reply/);
  await page.text('textarea[id^="exception-notes"]', 'I will call at four');
  // the button under the field, not the "Reply" of the note
  await page.evaluate(`Array.from(document.querySelectorAll('main button')).findLast(e => /^(Post|Send|Comment|Reply)/.test(e.textContent.trim())).click()`);
  await page.wait(`document.querySelector('main').innerText.includes('I will call at four') && Array.from(document.querySelectorAll('main textarea[id^="exception-notes"]')).every(e => e.value === '')`, 'the answer under the note');
  await page.wait('document.activeElement.id === "exception-notes-draft"', 'the focus in the field after the answer');
  const notes = (await api(server.url, dana, 'GET', `/api/notes?entity=exception&id=${open.id}`)).body.items;
  assert.equal(notes[1].replyTo, notes[0].id);
  await shot('d6-reply-1280');
  await press(page, 'button', /^Norsk$/);
  await see(page, 'Interne notater');
  await page.click('#notices-bell');
  await see(page, `Notat på ${open.number} fra Mats Manager`);
  await page.key('Escape');
  await press(page, 'button', /^English$/);
  await signOut(page);

  await signIn(page, server.url, people.vera, `/exceptions/${open.id}`);
  await see(page, 'The customer is home after 16:00.');
  assert.equal(await page.evaluate(`document.querySelectorAll('main textarea').length`), 0, 'a viewer has no input');
  await signOut(page);
  assert.deepEqual(problems(page, refusals), []);
});

test('D6 the notes of an order stand in its Overview, and another order does not show them', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const items = (await api(server.url, cookie, 'GET', '/api/orders?window=all&pageSize=50')).body.items;
  await signIn(page, server.url, people.dana, `/orders/${items[0].id}`);
  await see(page, 'Internal notes');
  // a note that could not be sent stays in the field, and so does the focus
  await page.text('textarea[id^="order-notes"]', 'Gate code changed');
  const network = offline => page.send('Network.emulateNetworkConditions', { offline, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });
  await page.send('Network.enable');
  await network(true);
  try {
    await press(page, 'main button', /^(Post|Send|Comment|Post comment)$/);
    await page.wait('document.activeElement.id === "order-notes-draft" && document.activeElement.value === "Gate code changed" && !!document.querySelector("#order-notes [role=alert], #order-notes .klar-alert")', 'the note, the reason and the focus after a failure');
  } finally { await network(false); }
  await press(page, 'main button', /^(Post|Send|Comment|Post comment)$/);
  await page.wait(`document.querySelector('main').innerText.includes('Gate code changed') && document.querySelector('textarea[id^="order-notes"]').value === ''`, 'the note');
  await page.wait('document.activeElement.id === "order-notes-draft"', 'the focus in the field after the note');
  assert.equal((await api(server.url, cookie, 'GET', `/api/notes?entity=order&id=${items[0].id}`)).body.items.length, 1);
  assert.deepEqual(await checkPage(page), []);
  await size(390, 844);
  await new Promise(resolve => setTimeout(resolve, 400));
  assert.deepEqual(await checkPage(page), []);
  await page.evaluate(`document.querySelector('textarea[id^="order-notes"]').scrollIntoView({ block: 'end' })`);
  await shot('d6-order-390');
  await size(1280, 900);
  await signOut(page);
  await signIn(page, server.url, people.vera, `/orders/${items[1].id}`);
  await see(page, 'No notes.');
  assert.equal(await page.evaluate(`document.querySelectorAll('main textarea').length`), 0);
  await signOut(page);
  assert.deepEqual(problems(page, refusals), []);
});

test('D6 the calendar marks what the API counts, a day filters the table, and the next months are asked for', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mona);
  const get = async (from, to) => (await api(server.url, cookie, 'GET', `/api/maintenance/calendar?from=${from}&to=${to}`)).body;
  const body = await get('2026-12-01', '2027-01-31');
  await signIn(page, server.url, people.mona, '/maintenance');
  await press(page, '[role=tab]', /^Calendar/);
  await see(page, 'The number is the plans that fall due that day');
  const rows = () => page.evaluate(`Array.from(document.querySelectorAll('#maintenance-calendar-table tbody tr')).map(r => r.innerText)`);
  await page.wait(`document.querySelectorAll('#maintenance-calendar-table tbody tr').length === ${Math.min(25, body.items.length)}`, body.items.length + ' items');
  const labels = await page.evaluate(`Array.from(document.querySelectorAll('[id^="maintenance-calendar-"] [aria-label], [id^="maintenance-calendar"][aria-label]')).map(e => e.getAttribute('aria-label'))`);
  for (const d of body.days) {
    const label = labels.find(l => l.includes(day(d.day)));
    assert.ok(label, 'no cell for ' + day(d.day) + ' in ' + labels.slice(0, 40).join(' / '));
    assert.equal(label.includes('Plans due: ' + d.due), d.due > 0, label);
    assert.equal(label.includes('Vehicles in the workshop: ' + d.workshop), d.workshop > 0, label);
  }
  assert.equal(labels.filter(l => /Plans due|in the workshop/.test(l)).length, body.days.length, 'no other day has a mark');
  assert.deepEqual(await checkPage(page), []);
  await shot('d6-calendar-1280');

  const chosen = body.days.find(d => d.due > 0);
  const expected = body.items.filter(i => i.fromOn <= chosen.day && chosen.day <= i.toOn);
  await page.evaluate(`Array.from(document.querySelectorAll('[aria-label]')).find(e => e.getAttribute('aria-label').includes(${JSON.stringify(day(chosen.day))})).setAttribute('data-probe', 'day')`);
  await page.click('[data-probe=day]');
  await page.wait(`document.querySelectorAll('#maintenance-calendar-table tbody tr').length === ${expected.length}`, expected.length + ' items on ' + chosen.day);
  const shown = (await rows()).join('\n');
  for (const item of expected) assert.ok(shown.includes(item.plate) && shown.includes(item.title), item.title + ' in ' + shown);
  await page.click('#maintenance-all-days');
  await page.wait(`document.querySelectorAll('#maintenance-calendar-table tbody tr').length === ${Math.min(25, body.items.length)}`, 'every item again');

  const next = await get('2027-01-01', '2027-02-28');
  await page.evaluate(`Array.from(document.querySelectorAll('main button')).find(e => /next month/i.test(e.getAttribute('aria-label') || e.title || '')).click()`);
  await page.wait(`document.querySelectorAll('#maintenance-calendar-table tbody tr').length === ${Math.max(1, Math.min(25, next.items.length))}`, next.items.length + ' items in January and February');
  await press(page, 'button', /^Norsk$/);
  await see(page, 'Tallet er planer som forfaller den dagen');
  await size(390, 844);
  await new Promise(resolve => setTimeout(resolve, 400));
  assert.deepEqual(await checkPage(page), []);
  await shot('d6-calendar-nb-390');
  await size(1280, 900);
  await press(page, 'button', /^English$/);
  await signOut(page);
  assert.deepEqual(problems(page, refusals), []);
});
