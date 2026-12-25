// Tracker browser cases for the forms beyond the issue form (S26): C13 session ended, offline writes
// that keep the draft, C14 narrow with a form filled and saved, C9 Norwegian messages on the forms.
// One server and one browser for the file.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, checkPage, problems } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/health').catch(() => {});
  page = await browser({ waitMs: 40000 });
}, { timeout: 560000 });

after(async () => {
  const within = (work, ms) => Promise.race([work, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const expectedRefusals = /status of 40[13]|Failed to load resource|ERR_INTERNET_DISCONNECTED|ERR_NETWORK/;

const ready = async () => {
  await page.wait('!!document.querySelector("h1")', 'a heading');
  await page.wait('!document.querySelector("[aria-busy=true]")', 'the page to finish loading');
};

async function signedInAs(person) {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, person);
}

async function signInAgain(person) {
  await page.wait('!!document.querySelector("#login-email")', 'the sign-in form');
  await page.text('#login-email', person.email);
  await page.click('input[type=password]');
  await page.key('a', 2);
  await page.send('Input.insertText', { text: person.password });
  await page.click('#sign-in');
  await page.wait('!document.querySelector("#login-email")', 'the app after sign-in');
}

const value = selector => `(document.querySelector(${JSON.stringify(selector)}) || {}).value`;
const profileLoaded = () => page.wait('!!document.getElementById("profile-name") && document.getElementById("profile-name").value !== ""', 'the profile to load');
const projectLoaded = () => page.wait('!!document.querySelector("#project-form input") && document.querySelector("#project-form input").value !== ""', 'the project form to load');

test('C13 session ended on the profile and the project form: sign-in comes, then the same page with the draft, and Save works', { timeout: 240000 }, async () => {
  await signedInAs(people.ada);
  await goto(page, server.url + '/settings/profile');
  await profileLoaded();
  await page.text('#profile-title', 'C13 profile draft');
  await page.send('Network.clearBrowserCookies');
  await page.click('#profile-save');
  await page.wait('!!document.querySelector("#login-email")', 'the sign-in form');
  assert.equal(await page.evaluate('location.pathname'), '/settings/profile', 'the address stays');
  await signInAgain(people.ada);
  await page.wait('!!document.getElementById("profile-title")', 'the profile again');
  await page.wait(`${value('#profile-title')} === "C13 profile draft"`, 'the draft title');
  await page.click('#profile-save');
  await see(page, 'Profile saved.');
  const cookie = await apiSignIn(server.url, people.ada);
  assert.equal((await api(server.url, cookie, 'GET', '/api/profile')).body.title, 'C13 profile draft');

  await goto(page, server.url + '/projects/WEB/settings');
  await ready();
  await projectLoaded();
  const original = await page.evaluate(value('#project-form input'));
  await page.text('#project-form input', 'WEB C13 draft');
  await page.send('Network.clearBrowserCookies');
  await page.click('#project-save');
  await page.wait('!!document.querySelector("#login-email")', 'the sign-in form');
  await signInAgain(people.ada);
  await projectLoaded();
  await page.wait(`${value('#project-form input')} === "WEB C13 draft"`, 'the draft project name');
  assert.equal((await api(server.url, cookie, 'GET', '/api/projects/WEB')).body.name, original, 'nothing was saved while signed out');
  await page.click('#project-save');
  await page.wait(`!document.querySelector('#project-form [aria-busy=true]')`, 'the save to finish');
  await page.wait(`document.body.innerText.includes("WEB C13 draft")`, 'the new name on the page');
  await api(server.url, cookie, 'PUT', `/api/projects/${(await api(server.url, cookie, 'GET', '/api/projects/WEB')).body.id}`, { name: original, version: (await api(server.url, cookie, 'GET', '/api/projects/WEB')).body.version });
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('offline writes keep the draft: the profile and the project form fail with a retry and save once online', { timeout: 240000 }, async () => {
  await signedInAs(people.ada);
  const cookie = await apiSignIn(server.url, people.ada);
  await goto(page, server.url + '/settings/profile');
  await profileLoaded();
  await page.text('#profile-title', 'Offline profile draft');
  await page.setOffline(true);
  try {
    await page.click('#profile-save');
    await page.wait('/connection|try again|retry|offline/i.test(document.body.innerText)', 'the failure of the profile save');
    assert.equal(await page.evaluate(value('#profile-title')), 'Offline profile draft', 'the draft stays');
    assert.notEqual((await api(server.url, cookie, 'GET', '/api/profile')).body.title, 'Offline profile draft', 'nothing was written');
  } finally {
    await page.setOffline(false);
  }
  await page.click('#profile-save');
  await see(page, 'Profile saved.');
  assert.equal((await api(server.url, cookie, 'GET', '/api/profile')).body.title, 'Offline profile draft');

  await goto(page, server.url + '/projects/WEB/settings');
  await ready();
  await projectLoaded();
  const project = (await api(server.url, cookie, 'GET', '/api/projects/WEB')).body;
  await page.text('#project-form input', 'WEB offline draft');
  await page.setOffline(true);
  try {
    await page.click('#project-save');
    await page.wait('/connection|try again|retry|offline/i.test(document.querySelector("#project-form").innerText)', 'the failure under the form');
    assert.equal(await page.evaluate(value('#project-form input')), 'WEB offline draft', 'the draft stays');
    assert.equal((await api(server.url, cookie, 'GET', '/api/projects/WEB')).body.name, project.name, 'nothing was written');
  } finally {
    await page.setOffline(false);
  }
  const retry = await page.evaluate(`(() => { const b = Array.from(document.querySelectorAll('#project-form button')).find(e => /try again|retry/i.test(e.textContent)); return b ? b.textContent.trim() : ''; })()`);
  if (retry) await page.click('#project-form button', retry); else await page.click('#project-save');
  await page.wait(`document.body.innerText.includes("WEB offline draft")`, 'the saved name');
  const saved = (await api(server.url, cookie, 'GET', '/api/projects/WEB')).body;
  assert.equal(saved.name, 'WEB offline draft');
  await api(server.url, cookie, 'PUT', `/api/projects/${saved.id}`, { name: project.name, version: saved.version });
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('offline issue form: a failed create keeps every field and the retry creates one issue', { timeout: 240000 }, async () => {
  await signedInAs(people.mia);
  const cookie = await apiSignIn(server.url, people.mia);
  await goto(page, server.url + '/issues/new');
  await page.wait('!!document.querySelector("#issue-save")', 'the issue form');
  await page.click('#issue-project');
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(e => /^WEB/.test(e.textContent))`, 'the WEB option');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).find(e => /^WEB/.test(e.textContent)).setAttribute('data-hit', 'now')`);
  await page.click('[data-hit="now"]');
  await page.text('#issue-title', 'Offline create draft');
  await page.text('#issue-description', 'Typed while the network was away.');
  await page.setOffline(true);
  try {
    await page.click('#issue-save');
    await page.wait('/connection|try again|retry|offline/i.test(document.querySelector("#issue-form").innerText)', 'the failure under the form');
    assert.equal(await page.evaluate('location.pathname'), '/issues/new');
    assert.equal(await page.evaluate(value('#issue-title')), 'Offline create draft');
    assert.equal(await page.evaluate(value('#issue-description')), 'Typed while the network was away.');
  } finally {
    await page.setOffline(false);
  }
  await page.click('#issue-save');
  await page.wait('/^\\/issues\\/WEB-\\d+$/.test(location.pathname)', 'the new issue page');
  const found = (await api(server.url, cookie, 'GET', `/api/issues?q=${encodeURIComponent('Offline create draft')}&pageSize=10`)).body;
  assert.equal(found.total, 1, 'one issue after the retry');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('C14 narrow: the navigation opens from its button, and the profile and the issue form are filled and saved at 390 px', { timeout: 240000 }, async () => {
  await signedInAs(people.mia);
  const cookie = await apiSignIn(server.url, people.mia);
  await page.setViewport(390, 844, { mobile: true });
  try {
    await goto(page, server.url + '/issues');
    await ready();
    const opener = await page.evaluate(`(() => { const b = Array.from(document.querySelectorAll('header button, button')).find(e => /menu|navigation/i.test(e.getAttribute('aria-label') || '') && e.offsetParent !== null); if (!b) return false; b.setAttribute('data-nav', 'now'); return true; })()`);
    assert.ok(opener, 'a visible button opens the navigation at 390 px');
    await page.click('[data-nav="now"]');
    await page.wait('Array.from(document.querySelectorAll("a")).some(a => a.getAttribute("href") === "/projects" && a.offsetParent !== null && a.getBoundingClientRect().left >= 0 && a.getBoundingClientRect().right <= innerWidth)', 'the navigation drawn inside the screen');
    await page.key('Escape');

    await goto(page, server.url + '/settings/profile');
    await profileLoaded();
    await page.text('#profile-title', 'Narrow profile');
    await page.click('#profile-save');
    await see(page, 'Profile saved.');
    assert.equal((await api(server.url, cookie, 'GET', '/api/profile')).body.title, 'Narrow profile');
    assert.deepEqual(await checkPage(page), []);

    await goto(page, server.url + '/issues/new');
    await page.wait('!!document.querySelector("#issue-save")', 'the issue form');
    await page.click('#issue-project');
    await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(e => /^WEB/.test(e.textContent))`, 'the WEB option');
    await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).find(e => /^WEB/.test(e.textContent)).setAttribute('data-hit', 'now')`);
    await page.click('[data-hit="now"]');
    await page.text('#issue-title', 'C14 narrow create');
    assert.equal(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), true, 'no sideways scroll on the form');
    await page.click('#issue-save');
    await page.wait('/^\\/issues\\/WEB-\\d+$/.test(location.pathname)', 'the new issue page');
    const found = (await api(server.url, cookie, 'GET', `/api/issues?q=${encodeURIComponent('C14 narrow')}&pageSize=10`)).body;
    assert.equal(found.total, 1);
  } finally {
    await page.resetViewport();
  }
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('C9 Norwegian on the forms: the project form and the profile show Norwegian labels, messages and saved notice', { timeout: 240000 }, async () => {
  await signedInAs(people.ada);
  const cookie = await apiSignIn(server.url, people.ada);
  await goto(page, server.url + '/settings');
  await page.wait('!!document.querySelector("#setting-theme")', 'the appearance controls');
  await page.click('button', 'Norsk');
  await see(page, 'Innstillinger');
  try {
    await goto(page, server.url + '/projects/WEB/settings');
    await ready();
    await projectLoaded();
    await page.text('#project-form input', '');
    await page.click('#project-save');
    await page.wait('document.querySelector("#project-form").innerText.includes("Navn")', 'the Norwegian field name in the summary');
    const text = await page.evaluate('document.querySelector("#project-form").innerText');
    for (const english of ['Required', 'The form has', 'Name:']) assert.ok(!text.includes(english), `no English "${english}" in the project form: ${text.slice(0, 200)}`);
    assert.equal((await api(server.url, cookie, 'GET', '/api/projects/WEB')).body.name.length > 0, true, 'nothing was written');

    await goto(page, server.url + '/settings/profile');
    await profileLoaded();
    await page.text('#profile-title', 'Norsk tittel');
    await page.click('#profile-save');
    await see(page, 'Profilen er lagret.');
    assert.deepEqual(problems(page, expectedRefusals), []);
  } finally {
    await goto(page, server.url + '/settings');
    await page.click('button', 'English');
    await see(page, 'Settings');
  }
});

const failureShown = 'document.body.innerText.match(/connection|try again|retry|offline|interrupted|forbindelsen/i)';

test('offline writes in dialogs: the user form and the sprint form stay open with what was typed, and save once online', { timeout: 240000 }, async () => {
  await signedInAs(people.ada);
  const cookie = await apiSignIn(server.url, people.ada);
  await goto(page, server.url + '/admin/users');
  await ready();
  await page.click('#new-user');
  await page.wait('!!document.querySelector("#user-name")', 'the user form');
  await page.text('#user-name', 'Offline Person');
  await page.text('#user-email', 'offline.person@northwind.test');
  await page.setOffline(true);
  try {
    await page.click('#user-save');
    await page.wait(failureShown, 'the failure of the user save');
    assert.equal(await page.evaluate(value('#user-name')), 'Offline Person', 'the dialog keeps the draft');
    assert.equal((await api(server.url, cookie, 'GET', '/api/admin/users?q=offline.person')).body.total, 0, 'nothing was written');
  } finally {
    await page.setOffline(false);
  }
  await page.click('#user-save');
  await see(page, 'Created Offline Person');
  assert.equal((await api(server.url, cookie, 'GET', '/api/admin/users?q=offline.person')).body.total, 1, 'one person after the retry');

  await goto(page, server.url + '/sprints');
  await page.wait('document.querySelectorAll("table tbody tr, [role=row]").length > 2', 'the rows of the list');
  const before = (await api(server.url, cookie, 'GET', '/api/sprints?pageSize=200')).body.total;
  await page.click('#sprint-new');
  await page.wait('!!document.querySelector("[role=dialog] #sprint-save")', 'the sprint form');
  const nameId = await page.evaluate(`Array.from(document.querySelectorAll('[role=dialog] label')).find(l => l.innerText.trim().startsWith('Name')).htmlFor`);
  await page.text(`[id="${nameId}"]`, 'Offline sprint draft');
  for (const [label, day] of [['Start date', '2027-03-01'], ['End date', '2027-03-14']]) {
    const id = await page.evaluate(`Array.from(document.querySelectorAll('[role=dialog] label')).find(l => l.innerText.trim().startsWith(${JSON.stringify(label)})).htmlFor`);
    await page.text(`[id="${id}"]`, day);
  }
  await page.setOffline(true);
  try {
    await page.click('#sprint-save');
    await page.wait(failureShown, 'the failure of the sprint save');
    assert.equal(await page.evaluate(value(`[id="${nameId}"]`)), 'Offline sprint draft', 'the dialog keeps the draft');
    assert.equal((await api(server.url, cookie, 'GET', '/api/sprints?pageSize=200')).body.total, before, 'nothing was written');
  } finally {
    await page.setOffline(false);
  }
  await page.click('#sprint-save');
  await page.wait('!document.querySelector("[role=dialog]")', 'the dialog to close after the retry');
  assert.equal((await api(server.url, cookie, 'GET', '/api/sprints?pageSize=200')).body.total, before + 1, 'one sprint after the retry');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

// ---- C11 extended (S26): the board move of J7 and the list keys of J6 with the keyboard alone

async function pressKey(key, code, modifiers = 0) {
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key, ...(modifiers ? {} : key === 'Enter' ? { text: '\r' } : key.length === 1 ? { text: key } : {}), windowsVirtualKeyCode: code, modifiers });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key, windowsVirtualKeyCode: code, modifiers });
}

test('C11 keys only on the board and the list: a card moves with Enter, an arrow and Enter; rows open with Enter, ] steps on and u comes back', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mia);
  await signedInAs(people.mia);
  const board = (await api(server.url, cookie, 'GET', '/api/board?project=WEB')).body;
  const card = board.columns.find(c => c.key === 'in_progress').items.find(i => i.type !== 'epic');
  await goto(page, server.url + '/board');
  await page.wait(`!!document.getElementById("board-move-${card.id}")`, 'the card of the board');
  await page.evaluate(`document.getElementById("board-move-${card.id}").focus()`);
  await pressKey('Enter', 13);
  // The component's own keys: Left picks the column before In progress, Enter confirms (Tab would cancel).
  await page.wait('!!document.querySelector("select")', 'the move panel');
  const frames = () => page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 150))))');
  await frames();
  await pressKey('ArrowLeft', 37);
  await frames();
  await pressKey('Enter', 13);
  await page.wait(`(async () => (await (await fetch('/api/issues/${card.id}')).json()).status === 'todo')()`, 'the move saved');
  await page.wait(`document.activeElement && document.activeElement.id === 'board-move-${card.id}'`, 'focus back on the moved card');

  // The list: Enter opens the focused row, ] goes to the next issue of the list, u returns to the same address.
  await goto(page, server.url + '/issues?sort=key&dir=asc');
  await ready();
  await page.wait('!!document.querySelector("tbody tr[tabindex]")', 'a focusable row');
  await page.evaluate('document.querySelector("tbody tr[tabindex]").focus()');
  await pressKey('Enter', 13);
  await page.wait('/^\\/issues\\/[A-Z]+-\\d+$/.test(location.pathname)', 'the first issue');
  const first = await page.evaluate('location.pathname');
  await page.wait('!!document.querySelector("#issue-status")', 'the issue page');
  await page.evaluate('document.activeElement && document.activeElement.blur(); document.body.focus()');
  await pressKey(']', 221);
  await page.wait(`/^\\/issues\\/[A-Z]+-\\d+$/.test(location.pathname) && location.pathname !== ${JSON.stringify(first)}`, 'the next issue');
  await page.evaluate('document.activeElement && document.activeElement.blur(); document.body.focus()');
  await pressKey('u', 85);
  await page.wait('location.pathname === "/issues" && location.search.includes("sort=key")', 'the list with its sort');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('the mark of a changed form is Norwegian on a Norwegian page (tracker-f1-4)', { timeout: 240000 }, async () => {
  await signedInAs(people.ada);
  await page.click('button', 'Norsk');
  await see(page, 'Innstillinger');
  const fresh = async path => {
    // A changed form asks before it is left: a blank page in between drops it.
    await page.send('Page.navigate', { url: 'about:blank' });
    await goto(page, server.url + path);
    await ready();
  };
  try {
    for (const [path, opener, field] of [
      ['/issues/new', null, '#issue-title'],
      ['/issues/WEB-15/edit', null, '#issue-title'],
      ['/projects/WEB/settings', null, '#project-form textarea'],
      ['/projects/WEB/releases', '#release-new', '#release-form input'],
      ['/sprints', '#sprint-new', '#sprint-form textarea'],
    ]) {
      await fresh(path);
      if (opener) await page.click(opener);
      await page.click(field);
      await page.send('Input.insertText', { text: 'x' });
      await see(page, 'Ulagrede endringer');
      assert.ok(!(await page.evaluate('document.body.innerText')).includes('Unsaved changes'), `no English on ${path}`);
    }
  } finally {
    await page.send('Page.navigate', { url: 'about:blank' });
    await goto(page, server.url + '/');
    await page.click('button', 'English');
    await see(page, 'Settings');
  }
  assert.deepEqual(problems(page, expectedRefusals), []);
});
