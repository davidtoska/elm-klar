// Northstar browser cases of N20: no page is left in English. A Norwegian Ada walks every page of
// the navigation; the workplace and the connections, which came first and were English, are used in
// Norwegian, with an answer from the server on each. Own file, own server.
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
  await page.setViewport(1280, 1000);
});

after(async () => {
  await page?.close();
  await app?.close();
});

const problems = () => page.errors.splice(0).filter(e => !/\/auth\/me/.test(e.url || ''));
async function open(email, hash, locale = 'nb') {
  await page.send('Page.navigate', { url: `${app.url}/` });
  await page.wait('document.readyState === "complete" && location.pathname === "/calendar-app/"', 'the app');
  const kept = await page.evaluate(`(async () => {
    const json = { 'Content-Type': 'application/json' };
    await fetch('auth/demo', { method: 'POST', headers: json, body: JSON.stringify({ email: '${email}' }) });
    return (await fetch('api/preferences', { method: 'PUT', headers: { ...json, 'Idempotency-Key': 'nb-' + Math.random() }, body: JSON.stringify({ locale: '${locale}' }) })).status;
  })()`);
  assert.equal(kept, 200, 'the language is kept on the server');
  await go(hash);
}
async function go(hash) {
  await page.send('Page.navigate', { url: 'about:blank' });
  await page.send('Page.navigate', { url: `${app.url}/#/${hash}` });
  await page.wait('!!document.querySelector(\'a[href="#/workplace"]\')', 'signed in');
}
const says = (text, what = text) => page.wait(`document.body.innerText.includes(${JSON.stringify(text)})`, what);

// Words of the interface that no Norwegian page has: a name or a title of the demo data is English.
const english = /^(Loading|Settings|Search|Save|Cancel|Delete|Edit|Close|Create|Open|Next|Previous|Today|Week|Month|Day|Employees|Tasks|Projects|Overview|Actions|Status:|Due|Role|Department|Rooms|People|Sign out|Try again|Clear|Filters|Rows per page|All day|My calendars|Other calendars|Go to date|Pages|Description|Location|Guests|Calendar|Busy|Not set)$/;
const leftovers = () => page.evaluate(`(() => {
  const found = new Set();
  const visible = e => e.getClientRects().length > 0;
  for (const e of document.querySelectorAll('button, a, h1, h2, h3, label, legend, th, [role=tab], [role=radio], summary, p, span')) {
    if (!visible(e) || e.closest('td, tbody th, svg, figure')) continue; // a cell holds data: a department is called People
    const own = [...e.childNodes].filter(n => n.nodeType === 3).map(n => n.textContent).join(' ').trim();
    if (own && ${english}.test(own)) found.add(own);
    const label = e.getAttribute('aria-label');
    if (label && ${english}.test(label)) found.add('[' + label + ']');
  }
  return [...found];
})()`);

test('C9 every page of the navigation is Norwegian', { timeout: 240000 }, async () => {
  await open('ada@example.com', '');
  await page.wait('/^14\\.\\s–\\s20\\. desember 2026 · Uke 51$/.test(document.querySelector("main h1")?.textContent || "")', 'the week by its Norwegian name');
  const places = await page.evaluate(`[...new Set([...document.querySelectorAll('nav a[href^="#/"]')].map(a => a.getAttribute('href')))]`);
  assert.ok(places.length >= 16, `the pages of an administrator: ${places}`);
  for (const href of places) {
    await go(href.slice(2));
    await page.wait('!!document.querySelector("main h1")?.textContent && !document.querySelector("main [aria-busy=true]")', `${href} is drawn`);
    assert.deepEqual(await leftovers(), [], `English on ${href}`);
    assert.match(await page.evaluate('document.title'), / · (Kalender|Northstar)$/, `the window title of ${href}`);
    await checkPage(page);
  }
  assert.deepEqual(problems(), []);
});

test('C9 the workplace: roles, statuses and dates by their Norwegian names, and the refusal of the server', { timeout: 120000 }, async () => {
  await open('bob@example.com', 'workplace');
  await says('Logget inn som bob@example.com · Leder');
  await page.click('[role=tab]', 'Oppgaver');
  await page.wait('/Å gjøre|Pågår|Til godkjenning|Ferdig|Avvist/.test(document.querySelector("#work-tasks tbody")?.innerText || "")', 'a status in the table');
  assert.doesNotMatch(await page.evaluate('document.querySelector("#work-tasks tbody").innerText'), /in-progress|todo|\d{4}-\d\d-\d\d/, 'no key of the server and no ISO date');
  assert.deepEqual(await leftovers(), []);
  await page.click('[role=tab]', 'Oversikt');
  await page.wait('!!document.querySelector("#work-title:not(:disabled)")', 'the new tab has its data, so a write is sent');
  await page.click('#work-title');
  await page.text('#work-title', 'C9 uten ansvarlig');
  await page.click('button', 'Opprett oppgave');
  // What is missing stands at its field, and the first one has the focus.
  await page.wait('document.activeElement?.id === "work-project"', 'the first field that is empty');
  for (const words of ['Velg hvem som skal utføre oppgaven.', 'Velg en frist.']) await says(words);
  assert.equal(await page.evaluate('document.querySelectorAll("#work-data [aria-invalid=true]").length'), 3);
  await page.send('Input.insertText', { text: 'Operatoins' });
  await says('Prosjektet finnes ikke ennå. Et nytt blir laget: Operatoins');
  assert.equal(await page.evaluate('document.documentElement.lang'), 'nb', 'the document is read in Norwegian');
  assert.deepEqual(problems(), []);
});

test('the approval of a task: opened in sight, not sent, sent, refused with a reason that stays, in Norwegian', { timeout: 240000 }, async () => {
  await open('bob@example.com', 'workplace');
  const made = await page.evaluate(`fetch('api/workplace/tasks', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'nb-task-1' }, body: JSON.stringify({ title: 'Lager i Bergen', project: 'Operations', assignee: 'cleo@example.com', due: '2026-12-20', priority: 'normal', checklist: 'Tell' }) }).then(r => r.json())`);
  assert.ok(made.id, JSON.stringify(made));
  const inSight = `(e => !!e && e.getBoundingClientRect().top >= 0 && e.getBoundingClientRect().top < innerHeight - 100)(document.querySelector('[id^="work-task-"]'))`;
  // Among 25 rows: the first one's task comes into view.
  await page.click('[role=tab]', 'Oppgaver');
  await page.wait('document.querySelectorAll("#work-tasks tbody tr").length === 25', 'a full page of tasks');
  const button = await page.evaluate(`(() => { const b = document.querySelector('[id^="work-open-"]').getBoundingClientRect(); const t = document.querySelector('#work-tasks').getBoundingClientRect(); return b.right <= Math.min(t.right, innerWidth) + 1; })()`);
  assert.ok(button, 'the whole button is in the frame of the table');
  await page.click('[id^="work-open-"]');
  await page.wait(`${inSight} && document.activeElement?.id.startsWith('work-task-')`, 'the task is in sight and has the focus');
  await page.click('[id^="work-task-"] button', 'Lukk detaljer');
  await page.wait('document.activeElement?.id.startsWith("work-open-")', 'back on its row');

  const show = async (email, tab = 'Oppgaver') => {
    await open(email, 'workplace');
    await page.click('[role=tab]', tab);
    await page.text('#work-search', made.id);
    await page.key('Enter');
    await page.wait(`document.querySelectorAll('#work-tasks tbody tr').length === 1 && !!document.getElementById('work-open-${made.id}')`, 'the task');
    await page.click(`[id="work-open-${made.id}"]`);
    await page.wait(`!!document.getElementById('approval-${made.id}')`, 'open');
  };
  const flow = `document.getElementById('approval-${made.id}').innerText`;
  const card = `document.getElementById('work-task-${made.id}').innerText`;
  await show('cleo@example.com');
  assert.equal((await page.evaluate(flow)).trim(), 'Ikke sendt til godkjenning ennå.');
  await page.click(`[id="work-check-${made.id}-0"]`);
  await page.wait(`[...document.querySelectorAll('#work-data button')].some(b => b.textContent.trim() === 'Be om godkjenning' && b.getAttribute('aria-disabled') !== 'true')`, 'ready');
  await page.click('#work-data button', 'Be om godkjenning');
  await page.wait(`!/Ikke sendt/.test(${flow})`, 'sent');
  assert.match(await page.evaluate(flow), /steg 1 av 2/, 'the flow in Norwegian');
  assert.doesNotMatch(await page.evaluate(flow), /Pending|In progress|Waiting for|Not asked|\bstep\b/, 'no English');

  await show('bob@example.com', 'Godkjenninger');
  await page.click(`[id="approval-${made.id}"] button`, 'Avvis');
  await page.wait(`document.activeElement?.id === 'work-comment-${made.id}' && ${card}.includes('Skriv hvorfor du avviser oppgaven.')`, 'the reason is asked for at its field');
  await page.send('Input.insertText', { text: 'Kjølelageret mangler' });
  await page.click(`[id="approval-${made.id}"] button`, 'Avvis');
  await page.wait(`fetch('api/workplace?q=${made.id}').then(r => r.json()).then(d => d.tasks[0].status === 'rejected')`, 'refused');

  await show('cleo@example.com');
  await page.wait(`${card}.includes('Kjølelageret mangler')`, 'the reason');
  await page.click('#work-data button', 'Åpne igjen for endringer');
  await page.wait(`${flow}.trim() === 'Ikke sendt til godkjenning ennå.' && ${card}.includes('Avvist av bob@example.com') && ${card}.includes('Kjølelageret mangler')`, 'the reason stays until the task is approved');

  // Changed elsewhere: the words of the server, without its status code.
  await page.evaluate(`fetch('api/workplace?q=${made.id}').then(r => r.json()).then(d => fetch('api/workplace/tasks/${made.id}', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ version: d.tasks[0].version, action: 'comment', comment: 'Fra en annen fane' }) }))`);
  await page.text(`[id="work-comment-${made.id}"]`, 'Min kommentar');
  await page.click('#work-data button', 'Legg til kommentar');
  await page.wait(`${card}.includes('Oppgaven ble endret et annet sted.')`, 'the refusal of the server, in the task');
  assert.doesNotMatch(await page.evaluate(card), /409/);
  assert.equal(problems().filter(e => !/409/.test(e.text || '')).length, 0);
});

test('somebody who has not chosen a language reads page and server in the same', { timeout: 120000 }, async () => {
  await open('bob@example.com', 'settings'); // Norwegian, and the browser is English
  await page.wait('document.documentElement.lang === "nb"', 'the page of Bob');
  await page.evaluate("fetch('auth/demo', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email: 'dana@example.com' }) })");
  assert.equal(await page.evaluate("fetch('api/session').then(r => r.json()).then(s => s.preferences.locale)"), undefined, 'Dana has not chosen');
  await go('event/new');
  await page.wait('!!document.querySelector("#event-editor-ends-on")', 'the editor');
  await page.text('#event-editor-title', 'Språk');
  await page.text('#event-editor-ends-on', '01.12.2026');
  await page.key('Tab');
  await page.click('#event-form button', 'Lagre');
  await says('En hendelse varer minst 5 minutter.');
  assert.equal(await page.evaluate("document.body.innerText.includes('An event lasts')"), false);
  problems(); // the refused save
});

test('C9 the connections and a shared calendar', { timeout: 150000 }, async () => {
  await open('ada@example.com', 'import');
  await says('Tilkobling til Google Kalender');
  await page.click('button', 'Koble til en Google-demokonto');
  await says('Tilkoblet leverandør: dummy');
  await page.click('button', 'Velg Google-kalendere');
  await page.click('button', 'Synkroniser Demo Google calendar');
  await page.wait('/Venter på første synkronisering|Sist synkronisert for/.test(document.body.innerText)', 'the state of the mirror');
  await page.click('button', 'For mange forespørsler (429)');
  await page.wait('![...document.querySelectorAll("main button")].some(b => b.getAttribute("aria-disabled") === "true")', 'stored');
  await page.click('button', 'Synkroniser nå');
  await says('Google svarte HTTP 429', 'the failure in Norwegian');
  assert.deepEqual(await leftovers(), []);
  const shared = await page.evaluate(`fetch('api/collaboration/share', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ calendarId: 'ada@example.com', email: 'cleo@example.com', role: 'reader' }) }).then(r => r.status)`);
  assert.equal(shared, 200, 'Ada shares her calendar');
  await open('cleo@example.com', 'invitations');
  await says('ada@example.com inviterte deg til', 'the notice');
  await says('· venter', 'the state of the invitation');
  await page.click('button', 'Avslå kalenderen');
  await says('· avslått', 'answered');
  assert.deepEqual(await leftovers(), []);
  assert.deepEqual(problems(), []);
});

test('the event editor marks a changed form in Norwegian, and names what a role lacks in words', { timeout: 120000 }, async () => {
  await open('cleo@example.com', 'event/new');
  await page.wait('!!document.querySelector("#event-editor-title")', 'the editor');
  await page.text('#event-editor-title', 'Endret');
  await says('Ulagrede endringer');
  assert.equal(await page.evaluate('document.body.innerText.includes("Unsaved")'), false);
  assert.deepEqual(await leftovers(), []);
  await go('admin/users');
  await says('Den krever tillatelsen «Forvalte personer og roller».');
  assert.deepEqual(problems(), []);
});

test('C9 the dialogs of the calendar: make, read and delete an event', { timeout: 150000 }, async () => {
  await open('bob@example.com', '');
  await page.click('#create-event');
  await page.wait('document.activeElement?.id === "event-title"', 'the dialog');
  await page.text('#event-title', 'C9 møte');
  for (const word of ['Ny hendelse', 'Hele dagen', 'Starter', 'Gjenta', 'Kalenderens farge', 'Flere valg']) assert.ok(await page.evaluate(`document.querySelector('[role=dialog]').innerText.includes('${word}')`), word);
  assert.deepEqual(await leftovers(), []);
  await page.click('[role=dialog] button', 'Lagre');
  await says('“C9 møte” ble lagret.');
  await go('agenda/2026-12-14');
  await page.wait(`[...document.querySelectorAll('main button, main a')].some(e => e.textContent.includes('C9 møte'))`, 'in the agenda');
  const row = `[...document.querySelectorAll('main [id^="occurrence-"]')].find(e => e.textContent.includes('C9 møte'))`;
  await page.wait(`!!${row}`, 'its row');
  await page.click('#' + await page.evaluate(`CSS.escape(${row}.id)`));
  await page.wait(`document.querySelector('[role=dialog]')?.innerText.includes('Slett')`, 'the details');
  await page.click('#details-delete');
  await says('Slette hendelsen?');
  await says('slettes for alle som ser denne kalenderen');
  await page.click('[role=alertdialog] button', 'Slett');
  await says('“C9 møte” ble slettet.');
  assert.deepEqual(problems(), []);
});

test('the holidays carry their name in the reader\'s language', { timeout: 90000 }, async () => {
  await open('bob@example.com', 'week/2026-12-21');
  await says('Første juledag');
  await open('bob@example.com', 'week/2026-12-21', 'en');
  await says('Christmas Day');
  assert.deepEqual(problems(), []);
});
