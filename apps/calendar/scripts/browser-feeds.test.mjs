// Northstar browser cases of E6, the calendar feed: Cleo makes an address for her phone and one with
// busy times only, a program without a session reads them, she takes one away. Then who may not,
// Norwegian and a phone. Own file, own server.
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
  await page.send('Page.navigate', { url: `${app.url}/` });
  await page.wait('!!document.querySelector("#auth-email")', 'the sign-in form');
});

after(async () => {
  await page?.close();
  await app?.close();
});

const problems = allow => page.errors.splice(0).filter(e => !/\/auth\/me/.test(e.url || '') && !(allow && allow.test(e.url || '')));
let writes = 0;
const send = async (method, path, body, status) => {
  const got = await page.evaluate(`fetch(${JSON.stringify(path)}, { method: ${JSON.stringify(method)}, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'feeds-${++writes}' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
  assert.equal(got.status, status, JSON.stringify(got.body));
  return got.body;
};
const shows = text => page.wait(`document.body.innerText.includes(${JSON.stringify(text)})`, `the page says ${text}`);
async function as(email, hash) {
  await send('POST', 'auth/demo', { email }, 200);
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/${hash}` });
  await page.wait('!!document.querySelector(\'a[href="#/workplace"]\')', `${email} signed in`);
}
const address = () => page.evaluate('document.querySelector("#feed-address").value');
// As a calendar program does: no cookie, no page.
const read = async url => {
  const answer = await fetch(url);
  return { status: answer.status, type: answer.headers.get('content-type'), text: (await answer.text()).replaceAll('\r\n ', '') };
};

test('Cleo gives her calendar an address, a program reads it, and she takes it away', { timeout: 240000 }, async () => {
  await as('cleo@example.com', 'calendars/cleo%40example.com');
  await send('POST', 'api/events', { title: 'Feed me E6', location: 'Pier 4', start: '2026-12-17T07:00', end: '2026-12-17T07:30', zone: 'Europe/Oslo' }, 201);
  await send('POST', 'api/events', { title: 'Knee surgery E6', visibility: 'private', start: '2026-12-17T08:00', end: '2026-12-17T08:30', zone: 'Europe/Oslo' }, 201);
  await shows('No program reads this calendar.');

  await page.click('#feed-add');
  await page.wait('document.querySelector("#feed-name").getAttribute("aria-invalid") === "true"', 'a program without a name is refused at the field');
  problems(/\/feeds/);
  await page.text('#feed-name', 'Phone');
  await page.key('Enter');
  await shows('The address for Phone is ready');
  const full = await address();
  assert.match(full, new RegExp(`^${app.url}/api/feed/[0-9a-f]{48}\\.ics$`));
  await shows('Not read yet');

  let got = await read(full);
  assert.equal(got.status, 200);
  assert.match(got.type, /^text\/calendar/);
  assert.match(got.text, /SUMMARY:Feed me E6\r\n/);
  assert.match(got.text, /DTSTART:20261217T060000Z/);
  assert.doesNotMatch(got.text, /Knee surgery/);

  await page.text('#feed-name', 'Team screen');
  await page.click('label', 'Only busy times');
  await page.click('#feed-add');
  await shows('The address for Team screen is ready');
  const busy = await address();
  assert.notEqual(busy, full);
  got = await read(busy);
  assert.match(got.text, /SUMMARY:Busy/);
  assert.doesNotMatch(got.text, /Feed me E6|Pier 4/);

  await page.send('Page.reload', {});
  await page.wait('!document.querySelector("#feed-address")', 'another reading of the page');
  await shows('Last read');
  assert.equal(await page.evaluate('!!document.querySelector("#feed-address")'), false, 'the address is not shown again');

  await page.click('[id^="feed-remove-"][aria-label="Take away Phone"]');
  await shows('Take away the address for Phone?');
  await page.click('[role=dialog] button, dialog button, [role=alertdialog] button', 'Take away');
  await shows('Phone no longer reads the calendar.');
  assert.equal((await read(full)).status, 404);
  assert.equal((await read(busy)).status, 200);
  assert.deepEqual(problems(), []);
});

test('only the owner gives an address; an auditor and a delegate see none; Norwegian on a phone', { timeout: 240000 }, async () => {
  await as('evan@example.com', 'calendars/evan%40example.com');
  await page.wait('!!document.querySelector("#calendar-page-export")', 'the page of the auditor');
  assert.equal(await page.evaluate('!!document.querySelector("#feed-add")'), false, 'an auditor changes nothing');
  await as('frida@example.com', 'calendars/dana%40example.com');
  await page.wait('!!document.querySelector("#calendar-page-unsubscribe")', 'the calendar Frida keeps');
  assert.equal(await page.evaluate('!!document.querySelector("#feed-add")'), false, 'a writer gives no address');

  await as('cleo@example.com', 'settings');
  await page.click('label', 'Norsk bokmål');
  await shows('Innstillinger');
  await page.setViewport(390, 844);
  await page.send('Page.navigate', { url: `${app.url}/#/calendars/cleo%40example.com` });
  await shows('Abonner fra andre programmer');
  await page.text('#feed-name', 'Telefon');
  await page.click('#feed-add');
  await shows('Adressen til Telefon er klar');
  await checkPage(page, 'kalenderen med en adresse');
  assert.deepEqual(problems(), []);
});
