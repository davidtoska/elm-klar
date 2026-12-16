// Tracker sprints (S19): J8 without the planning page (the case fills the sprint through the API, starts it in the
// browser, adds an issue, closes it and checks that the closed report does not change) and the print half of C15.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, problems } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/health').catch(() => {});
  page = await browser({ waitMs: 20000 });
}, { timeout: 560000 });

after(async () => {
  const within = (work, ms) => Promise.race([work, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const refusals = /status of 40[139]|status of 422|Failed to load resource/;

const reportOf = async (cookie, id) => (await api(server.url, cookie, 'GET', `/api/sprints/${id}/report`)).body;

// Click the button with this text inside the open dialog (the page behind has a button of the same name).
async function clickInDialog(text) {
  await page.wait(`!!document.querySelector('[role=alertdialog], [role=dialog]')`, 'the dialog');
  await page.evaluate(`(() => {
    const dialogs = Array.from(document.querySelectorAll('[role=alertdialog], [role=dialog]'));
    const button = dialogs.flatMap(d => Array.from(d.querySelectorAll('button'))).find(b => b.innerText.trim() === ${JSON.stringify(text)});
    button.click();
  })()`);
}

test('J8 sprint: the closed report of API shows commitment, added after start and carried issues; start, add, close, re-estimate', { timeout: 300000 }, async () => {
  const ivar = await apiSignIn(server.url, people.ivar);
  const sprints = (await api(server.url, ivar, 'GET', '/api/sprints?project=API&pageSize=100')).body.items;
  const closed = sprints.filter(s => s.state === 'closed').sort((a, b) => b.id - a.id)[0];
  const planned = sprints.filter(s => s.state === 'planned').sort((a, b) => a.id - b.id)[0];
  assert.ok(closed && planned, 'API has a closed and a planned sprint');

  // The sprint that closed last: commitment, added after start, three carried over (the API's numbers are on the page).
  const old = await reportOf(ivar, closed.id);
  assert.ok(old.committedPoints > 0 && old.addedIssues > 0, 'the seed fixture has commitment and scope added after start');
  assert.equal(old.items.filter(i => i.outcome === 'carried').length, 3, 'three issues were carried over');
  await signIn(page, server.url, people.ivar);
  await goto(page, `${server.url}/sprints/${closed.id}`);
  await page.wait('!!document.querySelector("#sprint-tile-committed")', 'the tiles of the report');
  await page.wait('!document.querySelector("[aria-busy=true]")', 'the report to finish loading');
  const tile = id => page.evaluate(`document.querySelector('#${id}').innerText.replace(/\\s+/g, ' ')`);
  assert.ok((await tile('sprint-tile-committed')).includes(String(old.committedPoints)), 'the committed tile');
  assert.ok((await tile('sprint-tile-added')).includes(String(old.addedPoints)), 'the added-after-start tile');
  await see(page, 'Added after start');
  await see(page, '2 Not completed');
  assert.equal(await page.evaluate('!!document.querySelector("#sprint-start, #sprint-close, #sprint-plan")'), false, 'a closed sprint has no write control');
  const days = old.days.filter(d => d.remaining !== null);
  assert.equal(days[days.length - 1].remaining, old.remainingPoints, 'the last point of the burndown is the remaining tile');

  // Start the planned sprint in the browser: the dialog names the commitment, the report then shows it.
  await goto(page, `${server.url}/sprints/${planned.id}`);
  await page.wait('!!document.querySelector("#sprint-start")', 'the start button');
  await page.click('#sprint-start');
  await see(page, 'The commitment is frozen');
  await clickInDialog('Start sprint');
  await page.wait(`(async () => (await (await fetch('/api/sprints/${planned.id}')).json()).state === 'active')()`, 'the sprint to be active');
  const started = await reportOf(ivar, planned.id);
  assert.ok(started.committedPoints > 0);
  await page.wait('!!document.querySelector("#sprint-close")', 'the close button after the start');
  assert.ok((await tile('sprint-tile-committed')).includes(String(started.committedPoints)));

  // An issue added later is "added after start".
  const backlog = (await api(server.url, ivar, 'GET', `/api/issues?project=API&sprint=none&category=open&pageSize=5`)).body.items.find(i => i.type !== 'epic');
  const added = await api(server.url, ivar, 'PATCH', `/api/issues/${backlog.id}`, { version: backlog.version, set: { sprintId: planned.id } });
  assert.equal(added.status, 200);
  await goto(page, `${server.url}/sprints/${planned.id}`);
  await page.wait('!!document.querySelector("#sprint-tile-added")', 'the tiles');
  const afterAdd = await reportOf(ivar, planned.id);
  assert.equal(afterAdd.addedIssues, 1);
  assert.equal(afterAdd.committedPoints, started.committedPoints, 'the commitment did not move');
  assert.ok((await tile('sprint-tile-added')).includes('1 issues'));

  // Close it: the open issues go back to the backlog; the report of the closed sprint then never changes.
  await page.click('#sprint-close');
  await see(page, 'Move open issues to');
  await page.click('#sprint-close-confirm');
  await page.wait(`(async () => (await (await fetch('/api/sprints/${planned.id}')).json()).state === 'closed')()`, 'the sprint to be closed');
  await page.wait('!document.querySelector("#sprint-close")', 'the close button to go');
  const closedReport = await reportOf(ivar, planned.id);
  const done = closedReport.items.find(i => i.group === 1 && i.points > 0) ?? closedReport.items.find(i => i.group === 1);
  if (done) {
    const detail = (await api(server.url, ivar, 'GET', `/api/issues/${done.id}`)).body;
    await api(server.url, ivar, 'PATCH', `/api/issues/${done.id}`, { version: detail.version, set: { estimate: 13 } });
  }
  const again = await reportOf(ivar, planned.id);
  assert.deepEqual({ ...again, today: '' }, { ...closedReport, today: '' }, 'the closed report is unchanged after a re-estimate');
  assert.deepEqual(problems(page, refusals), []);
});

test('C15 print: the report as a document has no shell and carries the numbers of the report', { timeout: 120000 }, async () => {
  const ada = await apiSignIn(server.url, people.ada);
  const sprints = (await api(server.url, ada, 'GET', '/api/sprints?project=WEB&state=active&pageSize=5')).body.items;
  const sprint = sprints[0];
  const report = (await api(server.url, ada, 'GET', `/api/print/sprint/${sprint.id}`)).body;
  assert.equal(report.sprint.id, sprint.id);
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.ada);
  await goto(page, `${server.url}/print/sprint/${sprint.id}`);
  await page.wait('!!document.querySelector("#print-sprint h1")', 'the document');
  await page.wait('!document.querySelector("[aria-busy=true]")', 'the document to finish loading');
  const text = await page.evaluate('document.body.innerText');
  assert.ok(text.includes(sprint.name), 'the name of the sprint');
  assert.ok(text.includes(`${report.committedPoints} points`), 'the committed points of the report');
  assert.ok(!text.includes('Sign out') && !text.includes('Audit log'), 'no navigation in the document');
  assert.equal(await page.evaluate(`!!document.querySelector('a[href="/dashboard"], a[href="/projects"]')`), false);
  await page.send('Emulation.setEmulatedMedia', { media: 'print' });
  assert.equal(await page.evaluate('getComputedStyle(document.querySelector(".print-hide")).display'), 'none', 'the print button is hidden in print');
  await page.send('Emulation.setEmulatedMedia', { media: '' });
  assert.deepEqual(problems(page, refusals), []);
});

test('S19 list: sprints of the current project in a server list, the form in a modal, a stale write refused', { timeout: 200000 }, async () => {
  const ada = await apiSignIn(server.url, people.ada);
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.ada);
  await goto(page, `${server.url}/sprints`);
  await page.wait('document.querySelectorAll("table tbody tr, [role=row]").length > 2', 'the rows of the list');
  const listed = (await api(server.url, ada, 'GET', '/api/sprints?pageSize=100')).body;
  assert.ok(listed.items.every(s => typeof s.version === 'number'), 'the sprints carry a version');
  assert.equal(await page.evaluate('!!document.querySelector("[role=progressbar], [role=img], svg")'), true, 'a sparkline or progress is drawn');
  // The form is a modal on the list, not a route.
  await page.click('#sprint-new');
  await page.wait('!!document.querySelector("[role=dialog] form, [role=dialog] #sprint-form")', 'the form in a dialog');
  assert.ok(new URL(await page.evaluate('location.href')).pathname === '/sprints', 'the address stays /sprints');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]")', 'the dialog to close');
  await goto(page, `${server.url}/sprints/new`);
  await see(page, 'This page does not exist');
  // Edit a planned sprint from its plan page in the modal; the version moves on, and an old version is refused.
  const planned = listed.items.filter(s => s.state === 'planned').sort((a, b) => a.id - b.id)[0];
  await goto(page, `${server.url}/sprints/${planned.id}/plan`);
  await page.wait('!!document.querySelector("#sprint-edit")', 'the edit button');
  await page.click('#sprint-edit');
  await page.wait('!!document.querySelector("[role=dialog] #sprint-save")', 'the form');
  const nameId = await page.evaluate(`Array.from(document.querySelectorAll('[role=dialog] label')).find(l => l.innerText.trim().startsWith('Name')).htmlFor`);
  await page.text(`[id="${nameId}"]`, 'Renamed in the modal');
  await page.click('#sprint-save');
  await page.wait(`(async () => (await (await fetch('/api/sprints/${planned.id}')).json()).name === 'Renamed in the modal')()`, 'the new name');
  const after = (await api(server.url, ada, 'GET', `/api/sprints/${planned.id}`)).body;
  assert.equal(after.version, planned.version + 1);
  const stale = await api(server.url, ada, 'PUT', `/api/sprints/${planned.id}`, { name: 'Late', version: planned.version });
  assert.equal(stale.status, 409);
  await page.wait('!document.querySelector("[role=dialog]")', 'the dialog to close after saving');
  assert.deepEqual(problems(page, refusals), []);
});
