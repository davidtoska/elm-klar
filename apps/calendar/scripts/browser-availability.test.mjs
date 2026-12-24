// Northstar browser cases of N14a, availability in the event editor: the first half of J12 (Maya
// in New York reads "Outside working hours" with her local time before Save, and is free once the
// meeting moves to the Oslo afternoon), an outside guest without a calendar, a stored meeting that
// does not count against its own guests, and the list in Norwegian on a phone.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { startApp } from './server.mjs';

let app;
let page;
const maya = 'employee0002@example.test';
let day; // a weekday on which the seed leaves Ada free at 10 (nine is her stand-up), and Ada and Maya at 15
let both; // an hour in which Ada and Bob are free

before(async () => {
  app = await startApp({ prefix: '/calendar-app' });
  page = await browser({ waitMs: 20000 });
  await page.send('Emulation.setTimezoneOverride', { timezoneId: 'Europe/Oslo' });
  await page.setViewport(1280, 900);
  await page.send('Page.navigate', { url: `${app.url}/` });
  await page.wait('!!document.querySelector("#auth-email")', 'the sign-in form');
  await send('POST', 'auth/demo', { email: 'ada@example.com' }, 200);
  const free = async (date, from, to, people) => {
    const got = await page.evaluate(`fetch('api/freebusy?zone=Europe/Oslo&from=${date}T${from}&to=${date}T${to}&people=${people}').then(r => r.json())`);
    return got.items.every(i => i.status === 'free');
  };
  for (let i = 1; i <= 28 && !(day && both); i++) {
    const date = `2027-02-${String(i).padStart(2, '0')}`;
    if (!day && await free(date, '10:00', '11:00', 'ada@example.com') && await free(date, '15:00', '16:00', `ada@example.com,${maya}`)) day = date;
    for (const hour of ['08', '09', '10', '11', '12', '13', '14', '15']) {
      const next = String(Number(hour) + 1).padStart(2, '0');
      if (!both && date !== day && await free(date, `${hour}:00`, `${next}:00`, 'ada@example.com,bob@example.com')) both = { start: `${date}T${hour}:00`, end: `${date}T${next}:00` };
    }
  }
  assert.ok(day && both, `a day with room (${day}, ${JSON.stringify(both)})`);
});

after(async () => {
  await page?.close();
  await app?.close();
});

const problems = () => page.errors.filter(e => !/\/auth\/me/.test(e.url || ''));
let writes = 0;
const send = async (method, path, body, status) => {
  const got = await page.evaluate(`fetch(${JSON.stringify(path)}, { method: ${JSON.stringify(method)}, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'availability-${++writes}' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
  assert.equal(got.status, status, JSON.stringify(got.body));
  return got.body;
};

async function as(email, hash) {
  await send('POST', 'auth/demo', { email }, 200);
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/${hash}` });
  await page.wait('!!document.querySelector("#event-form")', 'the editor');
}

const fieldOf = label => `document.getElementById([...document.querySelectorAll('#event-form label')].find(l => l.textContent.trim().replace(/\\s*\\*$/, '') === ${JSON.stringify(label)})?.htmlFor || '')`;
const typeInto = async (label, value) => {
  await page.text(`[id="${await page.evaluate(`(${fieldOf(label)})?.id`)}"]`, value);
  await page.key('Tab');
};
async function invite(text, option) {
  await page.click(`[id="${await page.evaluate(`(${fieldOf('Guests')})?.id`)}"]`);
  await page.send('Input.insertText', { text });
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes(${JSON.stringify(option)}))`, `the picker finds ${option}`);
  await page.evaluate(`[...document.querySelectorAll('[role=option]')].find(o => o.textContent.includes(${JSON.stringify(option)})).click()`);
  await page.key('Escape');
}
// The row of a person in the list under the guest field, as text.
const row = (name, list = 'Availability') => `([...document.querySelectorAll('ul[aria-label="${list}"] li')].find(li => li.innerText.includes(${JSON.stringify(name)}))?.innerText || '')`;
const reads = (name, words, what) => page.wait(`${JSON.stringify(words)}.every(w => ${row(name)}.includes(w))`, what);
const says = (words, what) => page.wait(`document.querySelector('#event-form').innerText.includes(${JSON.stringify(words)})`, what);

test('J12 first half: the New York person is outside working hours at 10:00 in Oslo, and free in the afternoon', { timeout: 180000 }, async () => {
  await as('ada@example.com', `event/new?title=Planning&start=${day}T10:00&end=${day}T11:00`);
  assert.equal(await page.evaluate(`!!document.querySelector('ul[aria-label="Availability"]')`), false, 'nothing to say without guests');
  await invite('Maya', 'Maya Okafor');
  await reads('Maya Okafor', ['Outside working hours', '04:00 – 05:00 in New York'], 'her status with her own time');
  await reads('Ada Lovelace (you)', ['Free'], 'the organiser is in the list');
  await says('1 of 2 free', 'the count');
  await checkPage(page, 'the editor with availability at 1280');
  // An address the company does not know has no calendar, and is not counted.
  await invite('dana@partner.example', 'dana@partner.example');
  await reads('dana@partner.example', ['No calendar'], 'an outside guest');
  await says('1 of 2 free, 1 without a calendar', 'the count leaves the unknown out');
  // Three in the afternoon in Oslo is nine in New York.
  await typeInto('End time', '16:00');
  await typeInto('Start time', '15:00');
  await reads('Maya Okafor', ['Free'], 'inside her day now');
  await says('2 of 2 free', 'everybody can');
  assert.equal(await page.evaluate(`(${fieldOf('Title')}).value`), 'Planning', 'the draft is untouched');
  assert.deepEqual(problems(), []);
});

test('a busy guest reads Busy, and a stored meeting does not make its own guests busy', { timeout: 180000 }, async () => {
  const at = { ...both, zone: 'Europe/Oslo' };
  const made = await send('POST', 'api/events', { title: 'N14a taken', ...at, guests: [{ email: 'bob@example.com' }] }, 201);
  await as('ada@example.com', `event/new?title=Second&start=${at.start}&end=${at.end}`);
  await invite('bob@', 'bob@example.com');
  await reads('Bob', ['Busy'], 'taken by the first meeting');
  await says('0 of 2 free', 'nobody can');
  await as('ada@example.com', `event/${encodeURIComponent('ada@example.com')}/${made.event.id}/edit`);
  await reads('Bob', ['Free'], 'the meeting itself does not count');
  await says('2 of 2 free', 'both can keep it');
  assert.deepEqual(problems(), []);
});

test('the list in Norwegian on a phone', { timeout: 120000 }, async () => {
  const made = await send('POST', 'api/events', { title: 'N14a phone', start: `${day}T10:00`, end: `${day}T11:00`, zone: 'Europe/Oslo', guests: [{ email: maya }] }, 201);
  await send('PUT', 'api/preferences', { locale: 'nb' }, 200);
  await page.setViewport(390, 844, { mobile: true });
  await as('ada@example.com', `event/${encodeURIComponent('ada@example.com')}/${made.event.id}/edit`);
  await page.wait(`['Utenfor arbeidstid', '04:00 – 05:00 i New York'].every(w => ${row('Maya Okafor', 'Tilgjengelighet')}.includes(w))`, 'her row in Norwegian');
  await says('1 av 2 ledige', 'the count in Norwegian');
  for (const label of ['Tittel', 'Starttid', 'Gjester', 'Synlighet']) await says(label, `the label ${label}`);
  await says('Søk etter en person', 'the hint of the guest field');
  await checkPage(page, 'the editor with availability at 390');
  assert.deepEqual(problems(), []);
});
