// Tracker browser cases from the second closing test (tracker-g2-1 to g2-5): two people who change the same
// thing, also over a session that ended, and the keyboard after a write that did not go through.
// One server and one browser for the file.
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

const expected = /status of (40[139]|422)|Failed to load resource|ERR_INTERNET_DISCONNECTED/;
const ready = async () => {
  await page.wait('!!document.querySelector("h1")', 'a heading');
  await page.wait('!document.querySelector("[aria-busy=true]")', 'the page to finish loading');
};
const there = selector => page.wait(`!!document.querySelector(${JSON.stringify(selector)})`, selector);
async function signedInAs(person) {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, person);
}
// The cookie goes as when the twelve hours have passed; the page finds out by itself or by the next request.
async function sessionEnds(act = async () => {}) {
  await page.send('Network.clearBrowserCookies');
  await act();
  await there('#login-email');
}
async function signBackIn(person) {
  await page.text('#login-email', person.email);
  await page.click('input[type=password]');
  await page.send('Input.insertText', { text: person.password });
  await page.click('#sign-in');
  await page.wait('!document.querySelector("#login-email")', 'the app after sign-in');
}
const holds = (selector, text) => page.wait(`document.querySelector(${JSON.stringify(selector)})?.value === ${JSON.stringify(text)}`, `${selector} with "${text}"`);
const labelled = label => page.evaluate(`Array.from(document.querySelectorAll('main label')).find(l => l.innerText.trim().startsWith(${JSON.stringify(label)})).htmlFor`);
const issueOf = async (cookie, key) => (await api(server.url, cookie, 'GET', `/api/issue-keys/${key}`)).body;
const projectOf = async (cookie, key) => (await api(server.url, cookie, 'GET', `/api/projects/${key}`)).body;

test('the issue form that comes back after a lost session does not write over what someone else saved (tracker-g2-1)', { timeout: 400000 }, async () => {
  const ivar = await apiSignIn(server.url, people.ivar);
  const cases = [['WEB-15', async () => {}], ['WEB-16', () => page.click('#issue-save')]];
  for (const [key, act] of cases) {
    await signedInAs(people.mia);
    await goto(page, `${server.url}/issues/${key}/edit`);
    await there('#issue-title');
    await ready();
    await page.text('#issue-title', `${key} by Mia`);
    await sessionEnds(act);
    const now = await issueOf(ivar, key);
    assert.equal((await api(server.url, ivar, 'PATCH', `/api/issues/${now.id}`, { version: now.version, set: { priority: 'urgent', description: 'Written by Ivar' } })).status, 200);

    await signBackIn(people.mia);
    await holds('#issue-title', `${key} by Mia`);
    await see(page, 'Your unsaved draft is back.');
    await page.click('#issue-save');
    await there('#issue-conflict-view');
    const between = await issueOf(ivar, key);
    assert.deepEqual([between.title, between.priority, between.description], [now.title, 'urgent', 'Written by Ivar'], 'nothing is written before the choice');

    // Only the title is Mia's: the other two fields are Ivar's without a question.
    await page.click('#issue-conflict-view button', 'Apply resolved values');
    await page.wait(`location.pathname === '/issues/${key}'`, 'the saved issue page');
    const after = await issueOf(ivar, key);
    assert.deepEqual([after.title, after.priority, after.description], [`${key} by Mia`, 'urgent', 'Written by Ivar']);
  }

  // Nobody else changed anything: the draft saves at once.
  await signedInAs(people.mia);
  await goto(page, server.url + '/issues/WEB-17/edit');
  await there('#issue-title');
  await ready();
  await page.text('#issue-title', 'WEB-17 by Mia');
  await sessionEnds();
  await signBackIn(people.mia);
  await holds('#issue-title', 'WEB-17 by Mia');
  await page.click('#issue-save');
  await page.wait("location.pathname === '/issues/WEB-17'", 'the saved issue page');
  assert.equal((await issueOf(ivar, 'WEB-17')).title, 'WEB-17 by Mia');
  assert.deepEqual(problems(page, expected), []);
});

test('two people change a project: other fields merge, the same field is a choice, also after a lost session (tracker-g2-2, g2-5)', { timeout: 400000 }, async () => {
  const ivar = await apiSignIn(server.url, people.ivar);
  const byIvar = (key, set) => api(server.url, ivar, 'PUT', `/api/projects/${key}`, set);
  await signedInAs(people.ada);
  const open = async key => {
    await goto(page, `${server.url}/projects/${key}/settings`);
    await there('#project-form input');
    await ready();
  };

  // Different fields, with the session and without it.
  for (const [key, ended] of [['WEB', false], ['API', true]]) {
    await open(key);
    await page.text('#project-form input', `${key} by Ada`);
    if (ended) await sessionEnds();
    assert.equal((await byIvar(key, { description: `${key} described by Ivar` })).status, 200);
    if (ended) { await signBackIn(people.ada); await holds('#project-form input', `${key} by Ada`); await ready(); }
    await page.click('#project-save');
    await see(page, 'Project saved.');
    const saved = await projectOf(ivar, key);
    assert.deepEqual([saved.name, saved.description], [`${key} by Ada`, `${key} described by Ivar`]);
    await holds('#project-form textarea', `${key} described by Ivar`);
    assert.match(await page.evaluate('document.querySelector("#project-form").innerText'), /Saved/);
  }

  // The same field: nothing is written before Ada has chosen.
  for (const ended of [false, true]) {
    await open('WEB');
    const before = await projectOf(ivar, 'WEB');
    const mine = `Ada's description ${ended}`;
    const theirs = `Ivar's description ${ended}`;
    await page.text('#project-form textarea', mine);
    if (ended) await sessionEnds();
    assert.equal((await byIvar('WEB', { description: theirs, name: `Web of Ivar ${ended}` })).status, 200);
    if (ended) { await signBackIn(people.ada); await holds('#project-form textarea', mine); await ready(); }
    await page.click('#project-save');
    await there('#project-conflict-view');
    await see(page, 'Someone else changed this project');
    await page.wait('document.activeElement.id === "project-conflict"', 'the focus on the reason');
    const view = await page.evaluate('document.querySelector("#project-conflict-view").innerText');
    for (const text of [before.description, mine, theirs]) assert.ok(view.includes(text), `the view shows ${text}`);
    assert.equal((await projectOf(ivar, 'WEB')).description, theirs, 'nothing is written before the choice');
    await page.click('#project-conflict-view button', 'Use all yours');
    await page.click('#project-conflict-view button', 'Apply resolved values');
    await see(page, 'Project saved.');
    const saved = await projectOf(ivar, 'WEB');
    assert.deepEqual([saved.name, saved.description], [`Web of Ivar ${ended}`, mine]);
  }

  // Ada takes what Ivar wrote.
  await open('WEB');
  await page.text('#project-form textarea', 'Not to be kept');
  await byIvar('WEB', { description: 'What Ivar wrote last' });
  await page.click('#project-save');
  await page.click('#project-take-current');
  await holds('#project-form textarea', 'What Ivar wrote last');
  assert.equal((await projectOf(ivar, 'WEB')).description, 'What Ivar wrote last');

  // Two people add a member each.
  const users = (await api(server.url, ivar, 'GET', '/api/users')).body.items;
  const members = (await projectOf(ivar, 'WEB')).members.map(m => m.id);
  const [first, second] = users.filter(u => !members.includes(u.id));
  await goto(page, server.url + '/projects/WEB/settings/members');
  await there('#member-add');
  await ready();
  assert.equal((await api(server.url, ivar, 'PUT', '/api/projects/WEB/members', { add: [first.id] })).status, 200);
  await page.click('#member-add');
  await page.click('[role=option]', second.name);
  await page.click('#member-add-button');
  await see(page, 'Members saved.');
  const after = (await projectOf(ivar, 'WEB')).members.map(m => m.id);
  assert.deepEqual([...members, first.id, second.id].sort((a, b) => a - b), after.sort((a, b) => a - b), 'both are members');
  assert.deepEqual(problems(page, expected), []);
});

test('a release that someone else saved meanwhile keeps their fields when it is saved again (tracker-g2-2)', { timeout: 240000 }, async () => {
  const ivar = await apiSignIn(server.url, people.ivar);
  const release = (await api(server.url, ivar, 'GET', '/api/releases?project=WEB')).body.items.find(r => r.state === 'planned');
  await signedInAs(people.ada);
  await goto(page, `${server.url}/releases/${release.id}`);
  await there('#release-edit');
  await ready();
  await page.click('#release-edit');
  await there('#release-save');
  await page.text('#release-name', 'Named by Ada');
  assert.equal((await api(server.url, ivar, 'PUT', `/api/releases/${release.id}`, { version: release.version, notes: 'Notes by Ivar' })).status, 200);
  await page.click('#release-save');
  await there('#release-behind');
  await see(page, 'Someone else changed this release');
  await page.wait('document.activeElement.id === "release-behind"', 'the focus on the reason');
  await page.wait('Array.from(document.querySelectorAll("[role=dialog] textarea")).some(t => t.value === "Notes by Ivar")', 'the notes of the other person in the form');
  await holds('#release-name', 'Named by Ada');
  // The same field a moment later: the form says so before anything is replaced.
  const now = (await api(server.url, ivar, 'GET', `/api/releases/${release.id}`)).body;
  assert.equal((await api(server.url, ivar, 'PUT', `/api/releases/${release.id}`, { version: (now.release ?? now).version, name: 'Named by Ivar' })).status, 200);
  await page.click('#release-save');
  await see(page, 'You have both changed: Name.');
  await page.click('#release-save');
  await page.wait('!document.querySelector("#release-save")', 'the dialog to close');
  const saved = (await api(server.url, ivar, 'GET', `/api/releases/${release.id}`)).body;
  assert.deepEqual([saved.release?.name ?? saved.name, saved.release?.notes ?? saved.notes], ['Named by Ada', 'Notes by Ivar']);
  assert.deepEqual(problems(page, expected), []);
});

test('the profile that comes back after a lost session does not write over what an administrator changed (tracker-g2-1)', { timeout: 240000 }, async () => {
  const ada = await apiSignIn(server.url, people.ada);
  const mia = (await api(server.url, ada, 'GET', '/api/admin/users?q=mia')).body.items[0];
  await signedInAs(people.mia);
  await goto(page, server.url + '/settings/profile');
  await there('#profile-color');
  await ready();
  await page.text('#profile-color', '#123456');
  await sessionEnds();
  assert.equal((await api(server.url, ada, 'PUT', `/api/users/${mia.id}`, { version: mia.version, title: 'Set by Ada' })).status, 200);
  await signBackIn(people.mia);
  await holds('#profile-color', '#123456');
  await page.click('#profile-save');
  await see(page, 'Your profile changed in another window');
  assert.equal((await api(server.url, ada, 'GET', '/api/admin/users?q=mia')).body.items[0].title, 'Set by Ada');
  await holds('#profile-title', 'Set by Ada');
  assert.deepEqual(problems(page, expected), []);
});

const keyboardAt = async (id, what) => {
  await page.evaluate('new Promise(r => setTimeout(r, 500))');
  assert.equal(await page.evaluate('document.activeElement.id || document.activeElement.tagName'), id, what);
};

test('the keyboard stays where it was when a write does not go through (tracker-g2-4)', { timeout: 400000 }, async () => {
  const lost = 'The server could not be reached.';
  await signedInAs(people.ivar);
  await goto(page, server.url + '/issues/WEB-14');
  await there('#issue-thread-draft');
  await ready();
  const offline = async (act, said = lost) => {
    await page.setOffline(true);
    try { await act(); await see(page, said); } finally { await page.setOffline(false); }
  };
  await page.text('#issue-thread-draft', 'Written without a connection');
  await offline(() => page.click('main button', 'Post comment'));
  await keyboardAt('issue-thread-draft', 'the comment field');
  await holds('#issue-thread-draft', 'Written without a connection');
  await page.click('main button', 'Post comment');
  await holds('#issue-thread-draft', '');
  await keyboardAt('issue-thread-draft', 'the empty comment field');

  // The same for a posted comment that is changed.
  await page.click('[id^="comment-edit-"]');
  await there('#edit-comment-text');
  await page.text('#edit-comment-text', 'Changed without a connection');
  await offline(async () => {
    await page.key('Tab');
    await page.key('Enter');
  });
  await keyboardAt('edit-comment-text', 'the changed comment');

  // Each label is saved as it is chosen, and the list stays open for the next one.
  const tagged = (await api(server.url, await apiSignIn(server.url, people.ivar), 'GET', '/api/issue-keys/WEB-14')).body;
  await page.click('#issue-labels');
  await there('[role=option][aria-selected=false]');
  // Both in one go, so that the second is chosen before the first save has answered.
  const picked = await page.evaluate(`(async () => {
    const names = [];
    for (let i = 0; i < 2; i++) {
      const option = document.querySelector('[role=option][aria-selected=false]');
      names.push(option.innerText.trim());
      option.click();
      await new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)));
    }
    return names;
  })()`);
  await page.wait(`(async () => { const l = (await (await fetch('/api/issues/${tagged.id}')).json()).labels; return ${JSON.stringify(picked)}.every(n => l.includes(n)); })()`, 'both labels saved');
  assert.equal(await page.evaluate('document.activeElement.id'), 'issue-labels-search');

  await goto(page, server.url + '/issues/WEB-14');
  await there('#issue-labels');
  await ready();
  for (const off of [true, false]) {
    if (off) await page.setOffline(true);
    try {
      await page.click('#issue-labels');
      await page.click('[role=option]:not([aria-selected=true])');
      await page.key('Escape');
      await page.evaluate('new Promise(r => setTimeout(r, 1000))');
      assert.notEqual(await page.evaluate('document.activeElement.tagName'), 'BODY', `the labels, offline ${off}`);
    } finally { if (off) await page.setOffline(false); }
    await goto(page, server.url + '/issues/WEB-14');
    await there('#issue-labels');
    await ready();
  }

  await goto(page, server.url + '/triage');
  await there('#triage-accept');
  await ready();
  await offline(() => page.click('#triage-accept'));
  await keyboardAt('triage-accept', 'the Accept button');
  await page.wait('document.querySelector("[id^=triage-same-]")', 'a possible duplicate');
  const same = await page.evaluate('document.querySelector("[id^=triage-same-]").id');
  await offline(() => page.click(`#${same}`));
  await keyboardAt(same, 'the Close as duplicate button');

  await goto(page, server.url + '/issues/new');
  await there('#issue-save-another');
  await ready();
  await page.text('#issue-title', 'Another without a connection');
  await offline(() => page.click('#issue-save-another'), "Can't reach the service");
  await keyboardAt('issue-save-another', 'the button that was pressed');

  // A card moved with the keyboard goes back, and the keyboard with it.
  await goto(page, server.url + '/board');
  await there('[id^="board-move-"]');
  await ready();
  const card = await page.evaluate('document.querySelector("#board-stage-todo [id^=board-move-]").id');
  await page.evaluate(`document.getElementById(${JSON.stringify(card)}).focus()`);
  await offline(async () => {
    await page.key('Enter');
    await page.key('ArrowRight');
    await page.key('Enter');
  }, 'Try again');
  await keyboardAt(card, 'the move button of the card');
  assert.deepEqual(problems(page, expected), []);
});

test('the word beside Save is in the language of the page (tracker-g2-5)', { timeout: 240000 }, async () => {
  await signedInAs(people.ivar);
  await page.click('header button', 'Norsk');
  await see(page, 'Logg ut');
  try {
    await goto(page, server.url + '/projects/WEB/settings');
    await there('#project-form input');
    await ready();
    await page.text('#project-form input', 'Nettbutikken');
    await page.click('#project-save');
    await see(page, 'Prosjektet er lagret.');
    const text = await page.evaluate('document.querySelector("#project-form").innerText');
    assert.match(text, /Lagret/);
    assert.doesNotMatch(text, /saved/i);
  } finally {
    await page.click('header button', 'English');
    await see(page, 'Sign out');
  }
  assert.deepEqual(problems(page, expected), []);
});
