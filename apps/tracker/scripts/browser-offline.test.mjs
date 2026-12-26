// Tracker browser cases for a network that fails (S26): C12 on the form routes (each shows its failure
// with a retry that works), writes that keep what was typed (project wizard, workflow editor, comment,
// bulk edit), and the suggested dates of a new sprint. One server and one browser for the file.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, problems } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 40000 });
}, { timeout: 560000 });

after(async () => {
  const within = (work, ms) => Promise.race([work, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const expected = /status of 40[139]|Failed to load resource|ERR_INTERNET_DISCONNECTED|ERR_NETWORK|ERR_BLOCKED/;
const failureShown = '/connection|interrupted|offline/i.test(document.body.innerText)';
const ready = async () => {
  await page.wait('!!document.querySelector("h1")', 'a heading');
  await page.wait('!document.querySelector("[aria-busy=true]")', 'the page to finish loading');
};
async function signedInAs(person) {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, person);
}
async function pressRetry(scope = 'document') {
  await page.wait(`Array.from(${scope}.querySelectorAll('button')).some(b => /try again/i.test(b.textContent) && !b.disabled)`, 'a Try again button');
  await page.evaluate(`Array.from(${scope}.querySelectorAll('button')).find(b => /try again/i.test(b.textContent) && !b.disabled).setAttribute('data-retry', 'now')`);
  await page.click('[data-retry="now"]');
  await page.evaluate(`document.querySelectorAll('[data-retry]').forEach(e => e.removeAttribute('data-retry'))`);
}
async function offline(work) {
  await page.setOffline(true);
  try { await work(); } finally { await page.setOffline(false); }
}
const labelled = async label => page.evaluate(`Array.from(document.querySelectorAll('label')).find(l => l.innerText.trim().startsWith(${JSON.stringify(label)})).htmlFor`);

test('C12 on the form routes: a form whose record does not load says so and loads with Try again', { timeout: 240000 }, async () => {
  await signedInAs(people.ada);
  const cookie = await apiSignIn(server.url, people.ada);
  const sprint = (await api(server.url, cookie, 'GET', '/api/sprints?project=WEB&state=planned&pageSize=1')).body.items[0].id;
  await page.send('Network.enable');
  const routes = [
    ['/issues/WEB-12/edit', '*/api/issue-keys/*', '!!document.querySelector("#issue-title") && document.querySelector("#issue-title").value !== ""'],
    ['/projects/WEB/settings', '*/api/projects/WEB*', '!!document.querySelector("#project-form input") && document.querySelector("#project-form input").value !== ""'],
    ['/projects/WEB/workflow', '*/api/projects/WEB/workflow*', '!!document.querySelector("#workflow-diagram")'],
    [`/sprints/${sprint}/plan`, `*/api/sprints/${sprint}*`, 'document.body.innerText.includes("Capacity")'],
    ['/settings/profile', '*/api/profile*', '!!document.querySelector("#profile-name") && document.querySelector("#profile-name").value !== ""'],
    ['/admin/users', '*/api/admin/users*', 'document.querySelectorAll("tbody tr").length > 3'],
  ];
  for (const [route, blocked, loaded] of routes) {
    await page.send('Network.setBlockedURLs', { urls: [blocked] });
    await goto(page, server.url + route);
    await page.wait('!!document.querySelector("h1")', `a heading on ${route}`);
    await page.wait(`Array.from(document.querySelectorAll('button')).some(b => /try again/i.test(b.textContent))`, `the retry on ${route}`);
    assert.equal(await page.evaluate(loaded), false, `${route} shows no form without its record`);
    await page.send('Network.setBlockedURLs', { urls: [] });
    await pressRetry();
    await page.wait(loaded, `${route} after the retry`);
  }
  assert.deepEqual(problems(page, expected), []);
});

test('offline project wizard: the last step fails, every answer stays and one project is made once online', { timeout: 240000 }, async () => {
  await signedInAs(people.ada);
  const cookie = await apiSignIn(server.url, people.ada);
  await goto(page, server.url + '/projects/new');
  await ready();
  await page.text(`[id="${await labelled('Key')}"]`, 'OFF');
  await page.text(`[id="${await labelled('Name')}"]`, 'Offline project');
  await page.click('#wizard-next');
  await page.wait('!!document.querySelector("[role=radio], input[type=radio]")', 'the template step');
  await page.click('#wizard-next');
  await see(page, 'The lead is a member too');
  await page.click('#wizard-next');
  await see(page, 'Offline project');
  await offline(async () => {
    await page.click('#wizard-next');
    await page.wait(failureShown, 'the failure of the create');
    assert.ok(await page.evaluate('document.body.innerText.includes("Offline project")'), 'the answers stay');
    assert.equal((await api(server.url, cookie, 'GET', '/api/projects/OFF')).status, 404, 'nothing was written');
  });
  await page.click('#wizard-next');
  await page.wait('location.pathname === "/projects/OFF"', 'the new project');
  assert.equal((await api(server.url, cookie, 'GET', '/api/projects/OFF')).body.name, 'Offline project');
  assert.deepEqual(problems(page, expected), []);
});

test('offline workflow save: the edit stays in the editor and saves once online', { timeout: 240000 }, async () => {
  await signedInAs(people.ada);
  const cookie = await apiSignIn(server.url, people.ada);
  assert.equal((await api(server.url, cookie, 'POST', '/api/projects', { key: 'OWF', name: 'Offline workflow', template: 'simple' })).status, 201);
  const names = async () => (await api(server.url, cookie, 'GET', '/api/projects/OWF/workflow')).body.statuses.map(s => s.name);
  const original = await names();
  await goto(page, server.url + '/projects/OWF/workflow');
  await page.wait('!!document.querySelector("#workflow-diagram")', 'the editor');
  await page.click('#workflow-add-status');
  await page.wait('!!document.querySelector("#status-name")', 'the new status');
  await page.text('#status-name', 'Parked');
  await offline(async () => {
    await page.click('#workflow-save');
    await page.wait(failureShown, 'the failure of the save');
    assert.equal(await page.evaluate('document.querySelector("#status-name").value'), 'Parked', 'the edit stays');
    assert.deepEqual(await names(), original, 'nothing was written');
  });
  await page.click('#workflow-save');
  await see(page, 'Workflow saved.');
  assert.ok((await names()).includes('Parked'));
  assert.deepEqual(problems(page, expected), []);
});

test('offline comment: the draft stays in the composer and one comment is posted once online', { timeout: 240000 }, async () => {
  await signedInAs(people.mia);
  const cookie = await apiSignIn(server.url, people.mia);
  const issue = (await api(server.url, cookie, 'GET', '/api/issue-keys/WEB-12')).body;
  await goto(page, server.url + '/issues/WEB-12');
  await page.wait('!!document.querySelector("#issue-thread-draft")', 'the composer');
  await page.text('#issue-thread-draft', 'Written in a tunnel');
  await offline(async () => {
    await page.click('button', 'Post comment');
    await page.wait(failureShown, 'the failure of the comment');
    assert.equal(await page.evaluate('document.querySelector("#issue-thread-draft").value'), 'Written in a tunnel', 'the draft stays');
  });
  await page.wait(`Array.from(document.querySelectorAll('button')).some(b => ['Post comment', 'Try again'].includes(b.textContent.trim()) && !b.disabled && b.getAttribute('aria-disabled') !== 'true')`, 'a way to send it again');
  if (await page.evaluate(`Array.from(document.querySelectorAll('button')).some(b => b.textContent.trim() === 'Post comment' && !b.disabled && b.getAttribute('aria-disabled') !== 'true')`)) await page.click('button', 'Post comment');
  else await pressRetry();
  await page.wait('document.querySelector("#issue-thread-draft").value === ""', 'the composer emptied');
  const mine = (await api(server.url, cookie, 'GET', `/api/issues/${issue.id}/comments?pageSize=200`)).body.items.filter(c => c.body === 'Written in a tunnel');
  assert.equal(mine.length, 1, 'one comment');
  assert.deepEqual(problems(page, expected), []);
});

test('offline bulk edit: the dialog keeps its choices when the preview and the apply fail', { timeout: 240000 }, async () => {
  await signedInAs(people.mia);
  const cookie = await apiSignIn(server.url, people.mia);
  const made = [];
  for (const title of ['Tunnel bulk one', 'Tunnel bulk two']) made.push((await api(server.url, cookie, 'POST', '/api/issues', { projectId: 1, title })).body);
  await goto(page, server.url + '/issues?search=Tunnel%20bulk');
  await ready();
  await page.wait('document.querySelectorAll("tbody tr[tabindex]").length === 2', 'the two rows');
  await page.evaluate('document.querySelector("tbody tr[tabindex]").focus()');
  await page.key(' ');
  await page.key('ArrowDown');
  await page.key(' ');
  await page.click('#bulk-open');
  await see(page, 'Edit 2 issues');
  await page.click('#bulk-priority');
  await page.click('[role=option]', 'Urgent');
  await page.wait('!document.querySelector("[role=option]")', 'the options to close');
  const priorities = async () => Promise.all(made.map(async i => (await api(server.url, cookie, 'GET', `/api/issues/${i.id}`)).body.priority));
  await offline(async () => {
    await page.click('[role=dialog] button', 'Preview');
    await page.wait(failureShown, 'the failure of the preview');
    assert.ok(await page.evaluate('document.querySelector("#bulk-priority").innerText.includes("Urgent") || document.querySelector("#bulk-priority").value === "Urgent"'), 'the choice stays');
  });
  await page.click('[role=dialog] button', 'Preview');
  await see(page, '2 will change');
  await offline(async () => {
    await page.click('[role=dialog] button', 'Apply');
    await page.wait(failureShown, 'the failure of the apply');
    assert.ok(!(await priorities()).includes('urgent'), 'nothing was written');
  });
  // A failed apply goes back to the choices, which are kept: the counts are asked for again before the retry.
  await page.click('[role=dialog] button', 'Preview');
  await see(page, '2 will change');
  await page.click('[role=dialog] button', 'Apply');
  await see(page, '2 issues updated');
  assert.deepEqual(await priorities(), ['urgent', 'urgent']);
  assert.deepEqual(problems(page, expected), []);
});

test('a new sprint starts with the next number and the period after the last one, and saves as suggested', { timeout: 240000 }, async () => {
  await signedInAs(people.ivar);
  const cookie = await apiSignIn(server.url, people.ivar);
  const next = (await api(server.url, cookie, 'GET', '/api/projects/WEB/next-sprint')).body;
  await api(server.url, cookie, 'PUT', '/api/session/project', { project: 'WEB' });
  await goto(page, server.url + '/sprints');
  await page.wait('document.querySelectorAll("tbody tr").length > 2', 'the rows of the list');
  await page.click('#sprint-new');
  await page.wait('!!document.querySelector("[role=dialog] #sprint-save")', 'the sprint form');
  const name = await labelled('Name');
  await page.wait(`document.getElementById(${JSON.stringify(name)}).value === ${JSON.stringify(next.name)}`, 'the suggested name');
  await page.click('#sprint-save');
  await page.wait('!document.querySelector("[role=dialog]")', 'the dialog to close');
  const saved = (await api(server.url, cookie, 'GET', '/api/sprints?project=WEB&pageSize=100')).body.items.find(s => s.name === next.name);
  assert.deepEqual([saved.startDate, saved.endDate, saved.capacity], [next.startDate, next.endDate, next.capacity]);
  assert.deepEqual(problems(page, expected), []);
});

// The cookie goes as when the twelve hours have passed; the page finds out by itself or by the next request.
async function sessionEnds(act = async () => {}) {
  await page.send('Network.clearBrowserCookies');
  await act();
  await page.wait('!!document.querySelector("#login-email")', 'the sign-in page');
}
async function signBackIn(person) {
  await page.text('#login-email', person.email);
  await page.click('input[type=password]');
  await page.send('Input.insertText', { text: person.password });
  await page.click('#sign-in');
  await page.wait('!document.querySelector("#login-email")', 'the app after sign-in');
}
const holds = (selector, text) => page.wait(`document.querySelector(${JSON.stringify(selector)})?.value === ${JSON.stringify(text)}`, `${selector} with "${text}"`);

test('a comment and a description survive the end of the session, for the same person only (tracker-g1-2)', { timeout: 300000 }, async () => {
  await signedInAs(people.mia);
  await goto(page, server.url + '/issues/WEB-14');
  await page.wait('!!document.querySelector("#issue-thread-draft")', 'the comment box');
  await page.text('#issue-thread-draft', 'Written before the end');
  await sessionEnds(() => page.click('main button', 'Post comment'));
  await signBackIn(people.mia);
  await holds('#issue-thread-draft', 'Written before the end');
  assert.equal(await page.evaluate('location.pathname'), '/issues/WEB-14');

  // Nothing pressed: the live update finds out.
  await page.click('#edit-description');
  await page.wait('!!document.querySelector("#issue-description-editor")', 'the editor');
  await page.text('#issue-description-editor', 'A better description');
  await sessionEnds();
  await signBackIn(people.mia);
  await holds('#issue-thread-draft', 'Written before the end');
  await holds('#issue-description-editor', 'A better description');

  // Another person on the same address sees nothing of it.
  await sessionEnds();
  await signBackIn(people.ada);
  await page.wait('!!document.querySelector("#issue-thread-draft")', 'the comment box');
  assert.equal(await page.evaluate('document.querySelector("#issue-thread-draft").value'), '');
  assert.equal(await page.evaluate('!!document.querySelector("#issue-description-editor")'), false);
  assert.deepEqual(problems(page, expected), []);
});

test('the forms keep what was typed when the live update finds that the session is gone (tracker-g1-2)', { timeout: 400000 }, async () => {
  await signedInAs(people.ada);
  const forms = [
    ['/issues/new', '#issue-title', 'A title that waits'],
    ['/projects/WEB/settings', '#project-form input', 'Web, renamed'],
    ['/projects/WEB/workflow', '#status-name', 'Waiting'],
    ['/settings/profile', '#profile-name', 'Ada N.'],
    ['/projects/new', 'main input', 'NEWP'],
  ];
  for (const [route, field, text] of forms) {
    await goto(page, server.url + route);
    await page.wait(`!!document.querySelector(${JSON.stringify(field)})`, field);
    await ready();
    await page.text(field, text);
    await sessionEnds();
    await signBackIn(people.ada);
    await holds(field, text);
  }
  assert.deepEqual(problems(page, expected), []);
});

test('a lost connection is told in Norwegian to who reads Norwegian (tracker-g1-4)', { timeout: 300000 }, async () => {
  await signedInAs(people.ivar);
  await page.click('header button', 'Norsk');
  await see(page, 'Logg ut');
  try {
    const english = '/The connection was|Can.t reach|could not be/.test(document.body.innerText)';
    const steps = [
      ['/issues', 'main tbody tr', 'Forbindelsen ble brutt.', async () => { await page.click('[id^=issues-rowmenu-][id$=-trigger]'); await page.wait('!!document.querySelector("[role=menuitem]")', 'the menu'); await page.click('[role=menuitem]', 'Tildel meg'); }],
      ['/issues/WEB-14', '#issue-priority', 'Ikke lagret: Forbindelsen ble brutt.', async () => { await page.click('#issue-priority'); await page.click('[role=option]:not([aria-selected=true])'); }],
      ['/issues/WEB-15', '#issue-thread-draft', 'Forbindelsen ble brutt.', async () => { await page.text('#issue-thread-draft', 'Uten nett'); await page.click('main button', 'Publiser kommentar'); }],
      ['/projects/WEB/settings/labels', '#label-name', 'Forbindelsen ble brutt.', async () => { await page.text('#label-name', 'ny'); await page.click('#label-add'); }],
      ['/projects/WEB/workflow', '#status-name', 'Forbindelsen ble brutt.', async () => { await page.text('#status-name', 'Venter'); await page.click('#workflow-save'); }],
      ['/triage', '#triage-accept', 'Forbindelsen ble brutt.', () => page.click('#triage-accept')],
      ['/issues/new', '#issue-title', 'Ingen kontakt med tjenesten', async () => { await page.text('#issue-title', 'Uten nett'); await page.click('#issue-save'); }],
    ];
    for (const [route, control, said, act] of steps) {
      await goto(page, server.url + route);
      await page.wait(`!!document.querySelector(${JSON.stringify(control)})`, control);
      await ready();
      await offline(async () => { await act(); await see(page, said); });
      assert.equal(await page.evaluate(english), false, `no English on ${route}`);
    }
  } finally {
    await page.click('header button', 'English');
    await see(page, 'Sign out');
  }
  assert.deepEqual(problems(page, expected), []);
});
