// Campus browser case J18 (S28, S29, admissions): the board, the drawer that asks for what a stage needs,
// the ranking with its bulk offer, the application form, and what each role may do. One server and one
// browser for the file.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, gone, goto, signIn, checkPage, problems, englishBrowser } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  await englishBrowser(page);
});

after(async () => {
  await page?.close();
  await server?.close();
});

const expected = /status of 40[1349]|status of 422|Failed to load resource/;
const boardOf = async (cookie, level = 8) => (await api(server.url, cookie, 'GET', `/api/applications?yearLevel=${level}`)).body;
const cards = (board, stage) => board.stages.find(s => s.stage === stage).cards;
const stageOf = async (cookie, id) => (await api(server.url, cookie, 'GET', `/api/applications/${id}`)).body.application.stage;

// Opens a card's "Move to" panel and picks the stage; confirming is the caller's step.
async function propose(id, stage) {
  // by the keyboard: the toast of the move before may lie over the card for some seconds
  await page.wait(`!!document.querySelector('#admissions-board-move-${id}')`, 'the move button');
  await page.evaluate(`document.querySelector('#admissions-board-move-${id}').focus()`);
  await page.key('Enter');
  await page.wait('!!document.querySelector("select")', 'the destination list');
  await page.evaluate(`(() => {
    const select = Array.from(document.querySelectorAll('select')).find(s => Array.from(s.options).some(o => o.textContent.startsWith(${JSON.stringify(stage)})));
    const option = Array.from(select.options).find(o => o.textContent.startsWith(${JSON.stringify(stage)}));
    select.value = option.value;
    select.dispatchEvent(new Event('input', { bubbles: true }));
    select.dispatchEvent(new Event('change', { bubbles: true }));
  })()`);
}

async function moveTo(id, stage) {
  await propose(id, stage);
  await page.click('button', 'Move here');
}

const openBoard = async (person, level = 8) => {
  await signIn(page, server.url, person, `/admissions?yearLevel=${level}`);
  await page.wait('!!document.querySelector("[id^=admissions-board-move-]")', 'the cards of the board');
};
// The drawer is gone and the focus is on the moved card's button in its new stage.
const drawerClosed = async (id) => {
  await page.wait('!document.querySelector("#stage-form")', 'the drawer to close');
  await page.wait(`document.activeElement?.id === "admissions-board-move-${id}"`, 'the focus on the moved card');
};

test('J18 the registrar enrols Aksel Brenna; he is an admitted student, and a full or illegal stage refuses', { timeout: 240000 }, async () => {
  const marte = await apiSignIn(server.url, people.marte);
  const board = await boardOf(marte);
  const aksel = cards(board, 'accepted').find(a => a.lastName === 'Brenna');
  assert.equal(cards(board, 'interview').length, 12, 'the seed fills Interview');

  await openBoard(people.marte);
  assert.deepEqual(await checkPage(page), []);
  await moveTo(aksel.id, 'Enrolled');
  await page.wait(`document.querySelector('#admissions-board-stage-enrolled').innerText.includes('Aksel Brenna')`, 'the card in Enrolled');
  await see(page, 'Saved 1 card');
  assert.equal(await stageOf(marte, aksel.id), 'enrolled');
  const students = (await api(server.url, marte, 'GET', '/api/students?status=admitted')).body.items;
  assert.ok(students.some(s => s.lastName === 'Brenna' && s.firstName === 'Aksel'), 'Aksel is an admitted student');

  // a 13th card into Interview: the board's own refusal
  const reviewing = cards(board, 'reviewing')[0];
  await page.click(`#admissions-board-move-${reviewing.id}`);
  await page.wait(`Array.from(document.querySelectorAll('select option')).some(o => o.disabled && o.textContent.startsWith('Interview (12'))`, 'Interview to be full in the panel');
  await page.key('ArrowRight');
  await see(page, 'Skipped full stages: Interview.');
  await page.key('Escape');
  assert.equal(await stageOf(marte, reviewing.id), 'reviewing');

  // Applied to Offered does not follow; the reason is said and nothing is sent
  const applied = cards(board, 'applied')[0];
  await propose(applied.id, 'Offered');
  await see(page, 'An application cannot go from Applied to Offered.');
  await page.key('Escape');
  await page.wait(`document.querySelector('#admissions-board-stage-applied').innerText.includes(${JSON.stringify(applied.lastName)})`, 'the card back in Applied');
  assert.equal(await stageOf(marte, applied.id), 'applied');

  // a registrar decides no offer
  const waiting = cards(board, 'waitlisted')[0];
  await propose(waiting.id, 'Offered');
  await see(page, 'Only an administrator decides offers and refusals.');
  await page.key('Escape');

  // the new student opens from the drawer, with the status in words
  await page.click('button, a', 'Aksel Brenna');
  await page.click('#application-student');
  await see(page, 'Admitted');
  assert.deepEqual(problems(page, expected), []);
});

test('J18 a stage that needs more asks in the drawer: contact, documents, interview, offer', { timeout: 240000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  const made = await api(server.url, astrid, 'POST', '/api/applications', { intakeYearId: (await boardOf(astrid, 9)).intakeYearId, yearLevel: 9, firstName: 'Tiril', lastName: 'Testmo', currentSchool: '', source: 'web', guardianName: '', guardianEmail: '', guardianPhone: '', dateOfBirth: null, siblingOf: null });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const id = made.body.application.id;
  await openBoard(people.astrid, 9);

  await moveTo(id, 'Applied');
  await page.wait('!!document.querySelector("#stage-form")', 'the drawer of the stage');
  await page.click('#stage-move');
  await see(page, 'Date of birth');
  assert.equal(await stageOf(astrid, id), 'inquiry', 'an empty form is not sent');
  await page.text('#stage-dateofbirth', '2013-05-04');
  await page.text('#stage-guardianname', 'Turid Testmo');
  await page.text('#stage-guardianemail', 'turid@example.org');
  await page.click('#stage-move');
  await drawerClosed(id);
  assert.equal(await stageOf(astrid, id), 'applied');

  await page.wait(`document.querySelector('#admissions-board-stage-applied').innerText.includes('Tiril')`, 'the card in Applied');
  await moveTo(id, 'Reviewing');
  await page.wait('!!document.querySelector("#document-form")', 'the documents');
  for (const kind of ['form', 'birthCertificate', 'schoolReport', 'reference', 'photo']) {
    await page.wait(`!document.querySelector("#document-${kind}").disabled`, 'the checkbox to be free');
    await page.click(`#document-${kind}`);
    await page.wait(`document.querySelector("#document-${kind}").checked && !document.querySelector("#document-${kind}").disabled`, `${kind} to be saved`);
  }
  await page.click('#stage-move');
  await drawerClosed(id);
  assert.equal(await stageOf(astrid, id), 'reviewing');

  await page.wait(`document.querySelector('#admissions-board-stage-reviewing').innerText.includes('Tiril')`, 'the card in Reviewing');
  await moveTo(id, 'Waitlisted');
  await page.wait(`document.querySelector('#admissions-board-stage-waitlisted').innerText.includes('Tiril')`, 'the card in Waitlisted');
  await see(page, 'Saved 1 card');
  const before = (await boardOf(astrid, 9)).taken;
  await moveTo(id, 'Offered');
  await page.text('#stage-score', '91');
  await page.text('#stage-decisionnote', 'Strong interview');
  assert.deepEqual(await checkPage(page), []);
  await page.click('#stage-move');
  await drawerClosed(id);
  const offered = (await api(server.url, astrid, 'GET', `/api/applications/${id}`)).body.application;
  assert.equal(offered.stage, 'offered');
  assert.equal(offered.score, 91);
  assert.ok(offered.offerExpiresOn, 'the offer has an answer date');
  assert.equal((await boardOf(astrid, 9)).taken, before + 1);
  assert.deepEqual(problems(page, expected), []);
});

test('J18 the ranking: an offer over the places is refused whole, one that fits goes to everyone chosen', { timeout: 240000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  const board = await boardOf(astrid);
  const left = board.places - board.taken;
  assert.ok(left > 0 && left < 12);
  await signIn(page, server.url, people.astrid, '/admissions?yearLevel=8');
  await page.click('.klar-segmented__label', 'Ranking');
  await page.wait('location.pathname === "/admissions/ranking" && !!document.querySelector("tbody tr")', 'the ranking');
  const scores = await page.evaluate(`Array.from(document.querySelectorAll('tbody tr')).map(r => Number(r.children[2].innerText)).filter(n => !Number.isNaN(n))`);
  assert.deepEqual(scores, [...scores].sort((a, b) => b - a), 'best score first');
  assert.deepEqual(await checkPage(page), []);

  const pick = async (name) => page.click(`input[aria-label="Select ${name}"]`);
  const open = cards(board, 'interview').filter(a => a.score !== null);
  const names = [...open, ...cards(board, 'waitlisted').filter(a => a.score !== null)].slice(0, left + 1).map(a => `${a.firstName} ${a.lastName}`);
  assert.equal(names.length, left + 1);
  for (const name of names) await pick(name);
  await page.click('#ranking-offer');
  await see(page, `${left + 1} chosen, ${left} places left.`);
  await page.text('#offer-note', 'Best scores');
  await page.click('[role=alertdialog] button, dialog button, [role=dialog] button', 'Offer a place');
  await page.wait(`/places/i.test((document.querySelector('[role=alertdialog] [role=alert], [role=dialog] [role=alert]') || {}).innerText || '')`, 'the refusal in the dialog');
  assert.equal((await boardOf(astrid)).taken, board.taken, 'nobody got an offer');
  await page.click('[role=alertdialog] button, dialog button, [role=dialog] button', 'Cancel');
  await gone(page, 'places left.');
  await pick(names[0]);
  await page.click('#ranking-offer');
  await page.text('#offer-note', 'Best scores');
  await page.click('[role=alertdialog] button, dialog button, [role=dialog] button', 'Offer a place');
  await see(page, 'Places offered');
  assert.equal((await boardOf(astrid)).taken, board.places, 'every place is offered');

  // the lapsed offer frees one again
  const lapsed = board.stages.flatMap(s => s.cards).find(a => a.lapsed);
  await page.click('td', `${lapsed.firstName} ${lapsed.lastName}`);
  await page.click('#application-lapse');
  await page.wait('!document.querySelector("#application-lapse")', 'the offer to be withdrawn');
  assert.equal(await stageOf(astrid, lapsed.id), 'withdrawn');
  assert.equal((await boardOf(astrid)).taken, board.places - 1);
  assert.deepEqual(problems(page, expected), []);
});

test('J18 the application form: required fields, a sibling, a lost race with both versions, and the places', { timeout: 240000 }, async () => {
  const astrid = await apiSignIn(server.url, people.astrid);
  await signIn(page, server.url, people.astrid, '/admissions/new');
  await page.wait('!!document.querySelector("#application-form")', 'the form');
  await page.click('#application-save');
  await page.wait(`document.querySelector('#application-firstname').getAttribute('aria-invalid') === 'true'`, 'the first name to be asked for');
  await page.text('#application-firstname', 'Solveig');
  await page.text('#application-lastname', 'Testdal');
  await page.click('#application-yearlevel');
  await page.click('[role=option]', '10');
  await page.click('#application-source');
  await page.click('[role=option]', 'Sibling');
  await page.click('#application-siblingof');
  await page.send('Input.insertText', { text: 'Emma Haugen' });
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(o => o.innerText.includes('Emma Haugen'))`, 'the sibling to be found');
  await page.key('Enter');
  assert.deepEqual(await checkPage(page), []);
  await page.click('#application-save');
  await see(page, 'Application saved');
  const made = cards(await boardOf(astrid, 10), 'inquiry').find(a => a.lastName === 'Testdal');
  assert.equal(made.source, 'sibling');
  assert.equal(made.sibling, 'Emma Haugen');

  await goto(page, `${server.url}/admissions/${made.id}/edit`);
  await page.wait(`!!document.querySelector('#application-currentschool')`, 'the edit form');
  await page.text('#application-currentschool', 'My school');
  const { application } = (await api(server.url, astrid, 'GET', `/api/applications/${made.id}`)).body;
  const other = await api(server.url, astrid, 'PUT', `/api/applications/${made.id}`, { version: application.version, intakeYearId: application.intakeYearId, yearLevel: application.yearLevel, firstName: application.firstName, lastName: application.lastName, dateOfBirth: application.dateOfBirth, currentSchool: 'Their school', guardianName: '', guardianEmail: '', guardianPhone: '', source: application.source, siblingOf: application.siblingOf });
  assert.equal(other.status, 200, JSON.stringify(other.body));
  await page.click('#application-save');
  await see(page, 'Someone else changed this application');
  await see(page, 'Their school');
  assert.equal(await page.evaluate(`document.querySelector('#application-currentschool').value`), 'My school', 'the draft is kept');

  await signIn(page, server.url, people.astrid, '/admissions?yearLevel=10');
  await page.click('#places-open');
  await page.text('#intake-places', '9');
  await page.click('#places-save');
  await page.wait('!document.querySelector("#places-form")', 'the dialog to close');
  assert.equal((await boardOf(astrid, 10)).places, 9);
  await page.wait(`document.querySelector('#stat-places-left').innerText.includes('of 9')`, 'the new places on the page');
  assert.deepEqual(problems(page, expected), []);
});

test('J18 roles: a teacher and a guardian have no admissions, a registrar no offer and no places', { timeout: 180000 }, async () => {
  for (const person of [people.ingrid, people.kari]) {
    await signIn(page, server.url, person, '/admissions');
    await see(page, 'No access');
    assert.equal(await page.evaluate(`!!document.querySelector('a[href="/admissions"]')`), false);
    const cookie = await apiSignIn(server.url, person);
    assert.equal((await api(server.url, cookie, 'GET', '/api/applications')).status, 403);
  }
  await signIn(page, server.url, people.marte, '/admissions/ranking?yearLevel=8');
  await page.wait('!!document.querySelector("tbody tr")', 'the ranking');
  assert.equal(await page.evaluate(`!!document.querySelector('#places-open') || !!document.querySelector('tbody input[type=checkbox]')`), false);
  await signIn(page, server.url, people.marte, '/');
  await see(page, 'Applications to review');
  assert.deepEqual(problems(page, expected), []);
});

test('J18 in Norwegian on a phone: the board and the ranking fit and say no English stage', { timeout: 180000 }, async () => {
  const cookie = await apiSignIn(server.url, people.marte);
  assert.ok(cookie);
  const { userAgent } = await page.send('Browser.getVersion');
  await page.setViewport(390, 844, { mobile: true });
  try {
    await page.send('Network.setUserAgentOverride', { userAgent, acceptLanguage: 'nb' });
    await signIn(page, server.url, people.marte, '/admissions?yearLevel=8');
    await see(page, 'Plasser igjen');
    await see(page, 'Forespørsel');
    assert.deepEqual(await checkPage(page), []);
    const words = await page.evaluate('document.body.innerText');
    for (const english of ['Inquiry', 'Waitlisted', 'documents', 'Places left']) assert.ok(!words.includes(english), english);
    await goto(page, server.url + '/admissions/ranking?yearLevel=8');
    await see(page, 'Rangering');
    assert.deepEqual(await checkPage(page), []);
  } finally {
    await page.resetViewport();
    await englishBrowser(page);
  }
  assert.deepEqual(problems(page, expected), []);
});
