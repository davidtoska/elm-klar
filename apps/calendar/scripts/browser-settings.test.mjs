// Northstar browser cases of N19b: the person's own settings (C9 and C10 in full, from the Settings
// page), the organisation for an administrator, and the list and the page of calendars.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { startApp } from './server.mjs';

let app;
let page;
const gro = 'employee5000@example.test';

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
const send = (method, path, body) => page.evaluate(`fetch(${JSON.stringify(path)}, { method: '${method}', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'settings-test-${++writes}' }, body: JSON.stringify(${JSON.stringify(body)}) }).then(async r => ({ status: r.status, body: await r.json() }))`);
const get = path => page.evaluate(`fetch(${JSON.stringify(path)}).then(r => r.json())`);
async function load(hash) {
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/${hash}` });
  await page.wait('!!document.querySelector(\'a[href="#/workplace"]\')', `${hash} loaded`);
}
async function open(email, hash) {
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/` });
  await page.wait('document.readyState === "complete" && location.pathname === "/calendar-app/"', 'the app');
  assert.equal((await send('POST', 'auth/demo', { email })).status, 200);
  await load(hash);
}
const heading = 'document.querySelector("main h1")?.textContent';
async function choose(id, text) {
  await page.wait('!document.querySelector("[role=listbox]")', 'no other list open');
  await page.click(id);
  await page.wait(`[...document.querySelectorAll('[role="option"]')].some(e => e.textContent.trim() === ${JSON.stringify(text)})`, `the choice ${text}`);
  await page.click('[role="option"]', text);
  await page.wait(`document.querySelector(${JSON.stringify(id)}).innerText.includes(${JSON.stringify(text)})`, `${text} chosen`);
}
const ready = '!!document.querySelector("#settings-save") && !!document.querySelector("#hours-form")';
const saved = async (form, text) => page.wait(`document.querySelector(${JSON.stringify(form)}).innerText.includes(${JSON.stringify(text)})`, text);
const newEventTimes = 'document.querySelector("#event-editor-start-time")?.value + "-" + document.querySelector("#event-editor-end-time")?.value';

test('C9 and C10: language, mode and density from the Settings page survive a reload and a new sign-in', { timeout: 120000 }, async () => {
  await open('cleo@example.com', 'settings');
  await page.wait(ready, 'the page');
  await checkPage(page, 'settings');
  await page.click('label', 'Norsk bokmål');
  await page.wait(`${heading} === 'Innstillinger'`, 'Norwegian at once');
  const light = await page.evaluate('getComputedStyle(document.querySelector("main h1")).color');
  await page.click('label', 'Mørk');
  await page.wait(`getComputedStyle(document.querySelector("main h1")).color !== ${JSON.stringify(light)}`, 'dark at once');
  await page.click('label', 'Kompakt');
  const kept = `document.querySelector('#settings-language-group input:checked')?.closest('label').innerText.trim() + '/' + document.querySelector('#settings-mode-group input:checked')?.closest('label').innerText.trim() + '/' + document.querySelector('#settings-density-group input:checked')?.closest('label').innerText.trim()`;
  await page.wait(`${kept} === 'Norsk bokmål/Mørk/Kompakt'`, 'the three choices');
  await page.wait("(window.__p = fetch('api/session').then(r => r.json()).then(s => { window.__kept = s.preferences.density; }), true) && window.__kept === 'compact'", 'kept on the server');
  await page.evaluate('location.reload()');
  await page.wait(`${ready} && ${kept} === 'Norsk bokmål/Mørk/Kompakt'`, 'after a reload');

  await page.evaluate('localStorage.removeItem("northstar.preferences")');
  await page.click('button', 'Logg ut');
  await page.wait('!!document.querySelector("#auth-email")', 'signed out');
  await page.evaluate('localStorage.removeItem("northstar.preferences")');
  await page.evaluate('location.reload()');
  await page.wait('!!document.querySelector("#auth-email")', 'a browser that kept nothing');
  await page.click('button', 'Cleo Berg (cleo@example.com)');
  await page.wait(`${ready} && ${kept} === 'Norsk bokmål/Mørk/Kompakt'`, 'after a new sign-in');
  await page.setViewport(390, 844);
  assert.equal(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), true, 'fits a phone');
  await checkPage(page, 'innstillinger');
  await page.setViewport(1280, 900);
  await page.click('label', 'English');
  await page.click('label', 'Light');
  await page.click('label', 'Normal');
  await page.wait(`${heading} === 'Settings' && ${kept} === 'English/Light/Normal'`, 'back');
  problems(); // requests on their way when signing out
});

test('how the calendar opens: view, first day, zone, second zone, length; all kept after a new sign-in', { timeout: 180000 }, async () => {
  await open('cleo@example.com', 'settings');
  await page.wait(ready, 'the page');
  await page.text('#settings-length', '1000');
  await page.click('#settings-save');
  await page.wait('document.querySelector("#settings-length").getAttribute("aria-invalid") === "true"', 'a length the form refuses');
  await page.text('#settings-length', '45');
  await choose('#settings-time-zone', 'America/New_York');
  await choose('#settings-second-time-zone', 'Europe/Oslo');
  await choose('#settings-opens-in', 'Month');
  await choose('#settings-week-starts-on', 'Sunday');
  await choose('#settings-reminder', '1 hour before');
  await page.click('#settings-save');
  await saved('#settings-form', 'Settings saved.');
  const stored = (await get('api/session')).settings;
  assert.deepEqual([stored.zone, stored.zoneChosen, stored.secondZone, stored.defaultView, stored.weekStart, stored.defaultMinutes, stored.reminderMinutes], ['America/New_York', true, 'Europe/Oslo', 'month', 0, 45, 60]);

  // A new event right away: 45 minutes, in New York.
  await page.click('a[href="#/events"]');
  await page.wait('location.hash.startsWith("#/events")', 'nothing unsaved to ask about');
  await load('event/new');
  await page.wait(`${newEventTimes} === '09:00-09:45'`, '45 minutes');
  await page.wait('document.querySelector("#event-editor-time-zone").innerText.includes("America/New_York")', 'in New York');

  const opensRight = async () => {
    await page.wait(`document.querySelector('input[type=radio][value], main input:checked') && [...document.querySelectorAll('main input:checked')].some(i => i.closest('label')?.innerText.trim() === 'Month')`, 'the month');
    await page.wait('/New York \\d\\d:\\d\\d = Oslo \\d\\d:\\d\\d/.test(document.querySelector("#second-zone")?.innerText || "")', 'both clocks');
    await page.wait('[...document.querySelectorAll("#calendar-grid-grid span")].map(e => e.innerText.trim()).find(t => /^(Sun|Mon)day$/.test(t)) === "Sunday"', 'Sunday first');
  };
  await load('');
  await opensRight();
  await page.click('button', 'Sign out');
  await page.wait('!!document.querySelector("#auth-email")', 'signed out');
  await page.click('button', 'Cleo Berg (cleo@example.com)');
  await opensRight();
  problems();

  // Another person in the same window has the clock of the device again.
  await page.click('button', 'Sign out');
  await page.wait('!!document.querySelector("#auth-email")', 'signed out');
  await page.click('button', 'Bob Hansen (bob@example.com)');
  await page.wait('!!document.querySelector(\'a[href="#/event/new"], a[href="#/workplace"]\')', 'Bob');
  await page.evaluate('location.hash = "#/event/new"');
  await page.wait(`(document.querySelector("#event-editor-time-zone")?.innerText || '').includes('Europe/Oslo')`, 'Bob is in Oslo');
  problems();
});

test('a change in another window is kept apart, leaving asks, and "the same as this device" goes back', { timeout: 120000 }, async () => {
  await open('cleo@example.com', 'settings');
  await page.wait(ready, 'the page');
  await page.wait('document.querySelector("#settings-length").value === "45"', 'what was saved');
  await page.text('#settings-length', '20');
  const now = (await get('api/session')).settings;
  assert.equal((await send('PUT', 'api/settings', { version: now.version, defaultMinutes: 90 })).status, 200);
  await page.click('#settings-save');
  await page.wait('!!document.querySelector("#settings-elsewhere")', 'the change elsewhere');
  assert.equal(await page.evaluate('document.querySelector("#settings-length").value'), '20', 'the typed length is there');
  problems(); // the 409
  await page.click('a[href="#/events"]');
  await page.wait('!!document.querySelector("#leave-dialog-stay")', 'the question');
  await page.click('#leave-dialog-stay');
  await page.wait('!document.querySelector("#leave-dialog-stay")', 'still here');
  await page.click('#settings-show-saved');
  await page.wait('document.querySelector("#settings-length").value === "90" && !document.querySelector("#settings-elsewhere") && document.activeElement?.id === "settings-time-zone"', 'what is stored, and the focus goes on in the form');
  await page.text('#settings-length', '30');
  await choose('#settings-time-zone', 'The same as this device');
  await choose('#settings-second-time-zone', 'None');
  await choose('#settings-opens-in', 'Week');
  await choose('#settings-week-starts-on', 'Monday');
  await page.click('#settings-save');
  await saved('#settings-form', 'Settings saved.');
  await page.evaluate('location.hash = "#/event/new"');
  await page.wait(`(document.querySelector("#event-editor-time-zone")?.innerText || '').includes('Europe/Oslo') && ${newEventTimes} === '09:00-09:30'`, 'the zone of the device without a reload');

  // The working hours of the Settings page are those of the person's page, and shade the grid.
  await load('settings');
  await page.wait(ready, 'the page');
  await page.text('#hours-working-hours-1-to', '14:00');
  await page.key('Tab');
  await page.click('#hours-save');
  await saved('#hours-form', 'Working hours saved.');
  assert.equal((await get('api/session')).workingHours[0].to, '14:00');
  assert.deepEqual(problems(), []);
});

test('the organisation: speedy meetings make a new event 25 minutes, and a site\'s country moves its holidays', { timeout: 180000 }, async () => {
  const holidays = async day => (await get(`api/suggestions?people=ada@example.com&minutes=30&from=${day}T00:00&to=${day}T23:00&zone=Europe/Oslo`)).excluded;
  await open('ada@example.com', 'admin/organization');
  await page.wait('!!document.querySelector("#organization-save") && !!document.querySelector("#site-edit-oslo")', 'the page');
  await checkPage(page, 'the organisation');
  assert.ok((await holidays('2027-05-17')).length > 0, '17 May is a holiday in Norway');
  await page.click('#site-edit-oslo');
  await page.wait('!!document.querySelector("#site-form")', 'the dialog');
  await choose('#site-holiday-country', 'United Kingdom');

  // Somebody else changes the site first.
  const site = (await get('api/sites')).items.find(s => s.id === 'oslo');
  assert.equal((await send('PATCH', 'api/sites/oslo', { zone: site.zone, country: 'SE', version: site.version })).status, 200);
  await page.click('#site-save');
  await page.wait('!!document.querySelector("#site-elsewhere")', 'the change elsewhere');
  problems(); // the 409
  await page.click('#site-show-saved');
  await page.wait('document.querySelector("#site-holiday-country").innerText.includes("Sweden") && document.activeElement?.id === "site-time-zone"', 'what is stored, and the focus goes on in the form');
  await choose('#site-holiday-country', 'United Kingdom');
  await page.click('#site-save');
  await page.wait('!document.querySelector("#site-form") && document.querySelector("#organization-sites").innerText.includes("United Kingdom · Europe/Oslo")', 'saved');
  assert.deepEqual(await holidays('2027-05-17'), [], 'a working day now');
  assert.ok((await holidays('2027-05-31')).length > 0, 'and 31 May is a holiday');

  await page.click('#organization-speedy-meetings');
  await page.click('#organization-save');
  await saved('#organization-form', 'Settings saved.');
  await page.evaluate('location.hash = "#/event/new"');
  await page.wait(`${newEventTimes} === '09:00-09:25'`, '25 minutes at once');
  await open('bob@example.com', 'event/new');
  await page.wait(`${newEventTimes} === '09:00-09:25'`, 'and for everybody');
  await load('');
  await page.wait('!!document.querySelector("#create-event")', 'the calendar');
  await page.click('#create-event');
  await page.wait('!!document.querySelector("#event-end-time")', 'the quick dialog');
  const minutes = await page.evaluate(`(() => { const at = id => { const [h, m] = (document.querySelector(id).value.match(/(\\d\\d):(\\d\\d)/) || []).slice(1).map(Number); return h * 60 + m; }; return at('#event-end-time') - at('#event-start-time'); })()`);
  assert.equal(minutes, 25, 'and from the calendar');
  await page.key('Escape');
  await load('settings');
  await page.wait('document.querySelector("#settings-length-hint")?.innerText.includes("25 minutes")', 'the Settings page says so');
  assert.deepEqual(problems(), []);
});

test('the organisation is the administrator\'s: the four other roles have no entry, no page and get 403', { timeout: 120000 }, async () => {
  for (const email of ['bob@example.com', 'cleo@example.com', 'evan@example.com', gro]) {
    await open(email, 'admin/organization');
    await page.wait(`document.querySelector('main').innerText.includes('It needs the permission "Manage the organisation".')`, `${email}: no access, and why`);
    assert.equal(await page.evaluate('!!document.querySelector(\'a[href="#/admin/organization"]\')'), false);
    assert.equal(await page.evaluate('!!document.querySelector(\'a[href="#/settings"]\')'), true, 'the own settings are theirs');
    assert.equal((await send('PUT', 'api/org', { workingHours: [], speedyMeetings: false, version: 2 })).status, 403);
    assert.equal((await send('PATCH', 'api/sites/oslo', { country: 'NO', version: 3 })).status, 403);
  }
  await load('settings');
  await page.wait(ready, 'Gro\'s settings');
  problems(); // the 403s asked for here
});

test('calendars: off the list and on again, a new one with its page, and deleting it with its name', { timeout: 180000 }, async () => {
  await open('cleo@example.com', 'calendars');
  await page.wait('!!document.querySelector("#calendar-row-cleo-example-com")', 'her own');
  await checkPage(page, 'calendars');
  await page.click('#calendars-tabs-tab-1');
  await page.wait('document.querySelectorAll("main [id^=calendar-list-]").length > 0', 'those shared with her');
  const first = await page.evaluate('document.querySelector("main [id^=calendar-list-]").id');
  const name = await page.evaluate(`document.querySelector('#${first.replace('list', 'row')}').innerText.split('\\n')[0].trim()`);
  const inSideBar = `[...document.querySelectorAll('aside label, nav label, [id^=show-]')].some(e => (e.closest('label') || e).innerText?.trim() === ${JSON.stringify(name)})`;
  await page.wait(inSideBar, `${name} in the side bar`);
  await page.click(`#${first}`);
  await page.wait(`document.querySelector('#${first}').innerText.trim() === 'Add to your list' && !(${inSideBar})`, 'gone from the side bar');
  await page.click(`#${first}`);
  await page.wait(`document.querySelector('#${first}').innerText.trim() === 'Remove from your list' && ${inSideBar}`, 'and back');

  await page.click('#calendars-new');
  await page.wait('!!document.querySelector("#calendar-name")', 'the dialog');
  await page.text('#calendar-name', 'Choir practice');
  await page.click('button', 'Create calendar');
  await page.wait('!document.querySelector("#calendar-name") && document.activeElement.id === "calendars-new"', 'the dialog is gone');
  await page.click('#calendars-tabs-tab-0');
  await page.wait('[...document.querySelectorAll("main a[id^=calendar-row-]")].some(a => a.innerText.includes("Choir practice"))', 'the new calendar');
  await page.evaluate('[...document.querySelectorAll("main a[id^=calendar-row-]")].find(a => a.innerText.includes("Choir practice")).id = "choir"');
  await page.click('#choir');
  await page.wait(`location.hash.startsWith('#/calendars/') && ${heading} === 'Choir practice' && !!document.querySelector('#calendar-page-name')`, 'its page');
  const id = decodeURIComponent((await page.evaluate('location.hash')).split('/').pop());
  await page.text('#calendar-page-name', 'Choir and band');
  await choose('#calendar-page-zone', 'Europe/London');
  await page.click('main button', 'Save name and description');
  await page.wait(`${heading} === 'Choir and band' && document.querySelector('main').innerText.includes('Europe/London')`, 'renamed, in London');
  await page.click('#calendar-page-share-with');
  await page.text('#calendar-page-share-with-search', 'Bob Hansen');
  await page.wait('document.querySelector("[role=option]")?.innerText.includes("bob@example.com")', 'the people');
  await page.click('[role="option"]');
  await page.wait('!document.querySelector("[role=listbox]") && document.activeElement.id === "calendar-page-share-with"', 'Bob chosen, and the focus is back');
  // The toasts of what was done above lie over the lower right corner for a few seconds.
  await page.wait(`(() => { const b = [...document.querySelectorAll('main button')].find(e => e.textContent.trim() === 'Share'); b.scrollIntoView({ block: 'center' }); const r = b.getBoundingClientRect(); return b.contains(document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2)); })()`, 'nothing lies over the button');
  await page.click('main button', 'Share');
  await page.wait('document.querySelector("#share-sent")?.innerText.includes("bob@example.com is invited")', 'the invitation is on its way');
  await page.click('#calendar-page-export');
  await page.wait('!!document.querySelector(\'main a[download$=".ics"]\')', 'the file');
  await checkPage(page, 'a calendar');
  await page.setViewport(390, 844);
  assert.equal(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), true, 'fits a phone');
  await page.setViewport(1280, 900);

  // Bob accepts, and sees it from the other side.
  await open('bob@example.com', 'invitations');
  await page.wait('document.querySelector("main").innerText.includes("Choir and band")', 'the invitation to Bob');
  await page.click('main button', 'Accept calendar');
  await page.wait("(window.__p = fetch('api/calendars').then(r => r.json()).then(s => { window.__shared = s.items.some(c => c.name === 'Choir and band' && c.role === 'reader'); }), true) && window.__shared", 'accepted');
  await open('bob@example.com', `calendars/${encodeURIComponent(id)}`);
  await page.wait(`${heading} === 'Choir and band'`, 'Bob reads it');
  assert.equal(await page.evaluate('!!document.querySelector("#calendar-page-name") || !!document.querySelector("#calendar-page-delete")'), false, 'and changes nothing');
  await open(gro, `calendars/${encodeURIComponent(id)}`);
  await page.wait('document.querySelector("main").innerText.includes("Calendar not found")', 'Gro is told nothing');

  await open('cleo@example.com', `calendars/${encodeURIComponent(id)}`);
  await page.wait('!!document.querySelector("#calendar-page-delete")', 'the owner again');
  // Taking the access away asks first, and the focus goes on to the field for one more.
  const stop = '#calendar-page-stop-bob-example-com';
  await page.wait(`!!document.querySelector('${stop}')`, 'Bob in the list');
  await page.evaluate(`document.querySelector('${stop}').focus()`);
  await page.key('Enter');
  await page.wait('[...document.querySelectorAll("[role=alertdialog]")].some(d => d.innerText.includes("Stop sharing with Bob"))', 'the question');
  await page.key('Escape');
  await page.wait(`!document.querySelector('[role=alertdialog]') && document.activeElement === document.querySelector('${stop}')`, 'still shared, and the focus is back');
  await page.key('Enter');
  await page.wait('!!document.querySelector("[role=alertdialog]")', 'the question again');
  await page.click('[role=alertdialog] button', 'Stop sharing');
  await page.wait(`!document.querySelector('${stop}') && document.activeElement.id === 'calendar-page-share-with' && document.body.innerText.includes('no longer shared with Bob')`, 'Bob is out, it is told, and the focus is on the field');
  await page.click('#calendar-page-delete');
  await page.wait('!!document.querySelector("[role=dialog] input, [role=alertdialog] input")', 'the question');
  await page.evaluate('document.querySelector("[role=dialog] input, [role=alertdialog] input").id ||= "type-name"');
  await page.text(`#${await page.evaluate('document.querySelector("[role=dialog] input, [role=alertdialog] input").id')}`, 'Choir and band');
  await page.click('[role=dialog] button, [role=alertdialog] button', 'Delete calendar');
  await page.wait('location.hash === "#/calendars" && !!document.querySelector("#calendar-row-cleo-example-com") && !document.querySelector("main").innerText.includes("Choir and band")', 'back at the list, without it');
  assert.deepEqual(problems(), []);
});

test('an auditor answers, makes and imports nothing, on the screen and on the server', { timeout: 90000 }, async () => {
  await open('evan@example.com', '');
  await page.wait('!!document.querySelector("#calendar-grid .klar-time-grid__event")', 'the week');
  for (const id of ['create-event', 'create-event-side', 'new-calendar']) assert.equal(await page.evaluate(`!!document.querySelector('#${id}')`), false, id);
  assert.equal(await page.evaluate(`!!document.querySelector('nav a[href="#/import"]')`), false, 'no import in the navigation');
  await page.evaluate('document.querySelector("#calendar-grid .klar-time-grid__event").scrollIntoView({ block: "center" })');
  await page.evaluate('document.querySelector("#calendar-grid .klar-time-grid__event").focus()');
  await page.key('Enter');
  await page.wait('!!document.querySelector("[role=dialog]")', 'the details');
  assert.equal(await page.evaluate(`[...document.querySelectorAll('[role=dialog] button, [role=dialog] label')].some(b => /^(Yes|Maybe|No|Edit|Delete|Remove.*)$/.test(b.textContent.trim()))`), false, 'nothing to answer or change');
  await page.key('Escape');
  await load('import');
  await page.wait(`document.querySelector('main').innerText.includes('It needs the permission "Import calendars".')`, 'No access');
  const refused = await page.evaluate(`fetch('calendar/v3/calendars', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ summary: 'Audit plan' }) }).then(r => r.status)`);
  assert.equal(refused, 403);
  problems();
});

test('an auditor reads the list of calendars and changes nothing on it', { timeout: 60000 }, async () => {
  await open('evan@example.com', 'calendars');
  await page.wait('!!document.querySelector("#calendar-row-evan-example-com")', 'his own');
  await page.click('#calendars-tabs-tab-1');
  assert.equal(await page.evaluate('!!document.querySelector("#calendars-new") || !!document.querySelector("main [id^=calendar-list-]")'), false);
  const refused = await send('DELETE', `api/calendars/${encodeURIComponent('bob@example.com')}/subscribe`, {});
  assert.equal(refused.status, 403);
  problems(); // the 403
});

test('a new company: the first account is administrator at once, makes the first site, and then a room', { timeout: 240000 }, async () => {
  const fresh = await startApp({ prefix: '/calendar-app', demo: false });
  try {
    const says = text => page.wait(`document.body.innerText.includes(${JSON.stringify(text)})`, text);
    const register = async (name, email) => {
      await page.send('Network.clearBrowserCookies');
      await page.send('Page.navigate', { url: 'about:blank' });
      await page.send('Page.navigate', { url: `${fresh.url}/` });
      await page.wait('!!document.querySelector("#auth-email")', 'the sign-in page');
      await page.click('label', 'Register');
      await page.text('#auth-name', name);
      await page.text('#auth-email', email);
      await page.text('#auth-password', 'calendar123');
      await page.key('Enter');
      await page.wait('!!document.querySelector("#create-event")', `${name} is signed in`);
    };
    const go = async (hash, selector) => { await page.evaluate(`location.hash = ${JSON.stringify(hash)}`); await page.wait(`!!document.querySelector(${JSON.stringify(selector)})`, hash); };
    await register('Olga First', 'olga@example.net');
    await page.wait(`['#/admin/organization', '#/admin/users', '#/audit', '#/reports/meetings', '#/room-requests'].every(h => document.querySelector(\`nav a[href="\${h}"]\`))`, 'the menu of an administrator, without a reload');

    await go('#/rooms', '#no-sites-add');
    await says('There are no sites yet');
    assert.equal(await page.evaluate("document.body.innerText.includes('Unknown value') || !!document.querySelector('#rooms-site')"), false, 'no filters without a site');
    await checkPage(page, 'the rooms of a company without sites');
    await go('#/rooms/new', '#no-sites');
    await page.click('#no-sites-add');
    await page.wait('location.hash === "#/admin/organization" && !!document.querySelector("#site-new")', 'the organisation');
    await says('There are no sites yet');
    await checkPage(page, 'the organisation without sites');

    await page.click('#site-new');
    await page.wait('!!document.querySelector("#site-save")', 'the dialog');
    await page.click('#site-save');
    await says('Required');
    await page.text('#site-name', 'Bergen office');
    await page.text('#site-city', 'Bergen');
    await choose('#site-holiday-country', 'Norway');
    await checkPage(page, 'the dialog of a new site');
    await page.click('#site-save');
    await page.wait('document.querySelector("#site-saved")?.innerText.includes("Bergen office was saved.") && document.activeElement.id === "site-new"', 'saved, and the focus is back');
    const [site] = (await get('api/sites')).items;
    assert.deepEqual([site.name, site.city, site.zone, site.country], ['Bergen office', 'Bergen', 'Europe/Oslo', 'NO']);

    await page.click(`#site-edit-${site.id}`);
    await page.text('#site-name', 'Bergen');
    await page.click('#site-save');
    await page.wait('document.querySelector("#site-saved")?.innerText.includes("Bergen was saved.")', 'renamed');

    await go('#/rooms', '#rooms-site');
    await says('There are no rooms yet');
    await go('#/rooms/new', '#room-form');
    assert.equal(await page.evaluate("!!document.querySelector('#no-sites')"), false);
    await page.wait('!!document.querySelector("#room-site")', 'the site field');
    // g1-1: the first room of a site may be on any floor.
    await choose('#room-site', 'Bergen');
    await page.text('#room-name', 'Fløyen');
    await page.text('#room-seats', '6');
    await page.text('#room-floor', '3');
    await checkPage(page, 'the form of the first room');
    await page.click('#room-save');
    await page.wait("/^#\\/rooms\\/(?!new)/.test(location.hash) && document.querySelector('main').innerText.includes('Fløyen')", 'the room on the third floor');
    assert.deepEqual((await get('api/rooms')).items.map(r => [r.name, r.floor]), [['Fløyen', 3]]);

    // f3-4: the second account is an employee, and the directory knows the calendar and the clock.
    await register('Per Second', 'per@example.net');
    assert.equal(await page.evaluate(`!!document.querySelector('nav a[href="#/admin/users"]')`), false);
    await go('#/rooms', 'main h1');
    await go('#/people/per%40example.net', '#person-week');
    assert.equal(await page.evaluate("document.body.innerText.includes('has no calendar')"), false);
    assert.equal((await get('api/people/per@example.net')).item.zone, 'Europe/Oslo');
  } finally {
    await fresh.close();
  }
  assert.deepEqual(problems(), []);
});
