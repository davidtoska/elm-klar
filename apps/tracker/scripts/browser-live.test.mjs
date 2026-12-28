// Tracker live parts (S24): J13 notifications (the bell, the inbox, one item for each issue) and
// C16 live (a simulated company moves, a dashboard number changes while a search box keeps its text).
// One server and one browser for the file; C16 starts a second server with --simulate.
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

const ola = { email: 'ola@northwind.test', password: 'tracker-member-2', name: 'Ola Haugen' };
const refusals = /status of 40[139]|Failed to load resource/;
// What the bell says: the hidden description of its indicator ("2 unread notifications") and the mark.
const bellText = `(document.getElementById('bell-unread')?.textContent || '').trim()`;
const bellCount = `(() => { const m = ${bellText}.match(/\\d+/); return m ? Number(m[0]) : 0; })()`;
const unreadOf = async (cookie, base = server.url) => (await api(base, cookie, 'GET', '/api/changes?since=0')).body.unread;

test('J13 the bell counts one item for each issue, keeps its focus through a poll and the inbox marks a group read', { timeout: 240000 }, async () => {
  const mia = await apiSignIn(server.url, people.mia);
  const olaCookie = await apiSignIn(server.url, ola);
  await signIn(page, server.url, people.mia);
  await goto(page, server.url + '/');
  await page.wait('!!document.getElementById("bell-unread")', 'the bell indicator');
  const start = await unreadOf(mia);
  assert.equal(start, 2, 'Mia has two unread items in the demo');
  await page.wait(`${bellCount} === ${start}`, 'the bell to read the same number as the server');
  // An issue Mia has no notification about: Ola mentions her twice on it.
  const list = (await api(server.url, mia, 'GET', '/api/notifications')).body.items.map(item => item.issue);
  const candidates = (await api(server.url, olaCookie, 'GET', '/api/issues?pageSize=40')).body.items;
  const issue = candidates.find(i => !list.includes(i.id));
  for (const text of ['@mia.dahl please look at this', '@mia.dahl one more thing']) {
    const reply = await api(server.url, olaCookie, 'POST', `/api/issues/${issue.id}/comments`, { body: text });
    assert.equal(reply.status, 201);
  }
  // The button has the focus while the poll changes the count: the indicator is always drawn.
  await page.evaluate(`document.querySelector('button[aria-describedby="bell-unread"]').focus()`);
  await page.wait(`${bellCount} === ${start + 1}`, 'the bell to rise by one item within the poll');
  assert.equal(await unreadOf(mia), start + 1, 'two mentions on one issue are one item');
  assert.equal(await page.evaluate(`document.activeElement === document.querySelector('button[aria-describedby="bell-unread"]')`), true, 'the bell button keeps its focus');
  // A mention shows a toast-like notice at the top of the page.
  await see(page, 'mentioned you on');
  // The popover shows the group with "+1 more".
  await page.click('button[aria-describedby="bell-unread"]');
  await page.wait(`document.body.innerText.includes('+1 more')`, 'the group "+1 more" in the bell');
  assert.ok(await page.evaluate(`document.body.innerText.includes('Ola Haugen')`), 'the actor is named');
  await page.key('Escape');
  // The Inbox entry in the navigation shows the same number, and the page lists the same items.
  await goto(page, server.url + '/inbox');
  await page.wait('!!document.querySelector("h1")', 'the Inbox heading');
  await see(page, '+1 more');
  assert.equal(await page.evaluate(`document.querySelector('h1').innerText`), 'Inbox');
  // Marking the group read through the API (as another tab would) lowers the bell by one.
  const reply = await api(server.url, mia, 'POST', '/api/notifications/read', { issues: [issue.id] });
  assert.equal(reply.body.unread, start);
  await page.wait(`${bellCount} === ${start}`, 'the bell to follow the read mark');
  // All read: the indicator shows no mark at zero but the button stays.
  await api(server.url, mia, 'POST', '/api/notifications/read', { all: true });
  await page.wait(`${bellCount} === 0`, 'the bell to reach zero');
  assert.equal(await page.evaluate(`!!document.querySelector('button[aria-describedby="bell-unread"]')`), true, 'the bell button is still there at zero');
  assert.equal(await page.evaluate(`/\\d/.test(Array.from(document.querySelectorAll('[aria-hidden=true]')).map(e => e.textContent).filter(t => /^\\d+\\+?$/.test(t.trim())).join(''))`), false, 'no number mark at zero');
  assert.deepEqual(problems(page, refusals), []);
});

test('J13 opening an item in the bell marks its whole group read and goes to the issue', { timeout: 240000 }, async () => {
  const mia = await apiSignIn(server.url, people.mia);
  const olaCookie = await apiSignIn(server.url, ola);
  const candidates = (await api(server.url, olaCookie, 'GET', '/api/issues?pageSize=40')).body.items;
  const issue = candidates[candidates.length - 1];
  await api(server.url, olaCookie, 'POST', `/api/issues/${issue.id}/comments`, { body: '@mia.dahl second case' });
  await api(server.url, olaCookie, 'POST', `/api/issues/${issue.id}/comments`, { body: '@mia.dahl and again' });
  await signIn(page, server.url, people.mia);
  await goto(page, server.url + '/inbox');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(issue.key)})`, 'the item of the issue in the inbox');
  const before = await unreadOf(mia);
  assert.ok(before >= 1);
  await page.click('button', 'Ola Haugen mentioned you on ' + issue.key);
  await page.wait(`location.pathname === '/issues/${issue.key}'`, 'the issue page');
  assert.equal(await unreadOf(mia), before - 1, 'the whole group is read');
  assert.deepEqual(problems(page, refusals), []);
});

test('Settings tabs: profile saves with its version, a notification kind switches off, shortcuts list the keys', { timeout: 240000 }, async () => {
  const mia = await apiSignIn(server.url, people.mia);
  await signIn(page, server.url, people.mia);
  await goto(page, server.url + '/settings/profile');
  await page.wait('!!document.getElementById("profile-name")', 'the profile form');
  await page.wait('document.getElementById("profile-name").value !== ""', 'the profile to load');
  await page.text('#profile-title', 'Developer, checkout');
  await page.click('#profile-save');
  await see(page, 'Profile saved.');
  const profile = (await api(server.url, mia, 'GET', '/api/profile')).body;
  assert.equal(profile.title, 'Developer, checkout');
  await goto(page, server.url + '/settings/notifications');
  await page.wait('!!document.getElementById("kind-mention")', 'the switches');
  await page.click('#kind-mention');
  await page.wait(`(async () => true)() && document.getElementById('kind-mention').checked === false`, 'the mention switch to be off');
  const kinds = (await api(server.url, mia, 'GET', '/api/notification-settings')).body;
  assert.equal(kinds.mention, false);
  await api(server.url, mia, 'PUT', '/api/notification-settings', { mention: true });
  await goto(page, server.url + '/settings/shortcuts');
  await see(page, 'Open the command palette');
  assert.deepEqual(problems(page, refusals), []);
});

test('C16 live: a simulated company changes a dashboard number while a search box keeps its text and focus', { timeout: 300000 }, async () => {
  const live = await startApp({ args: ['--simulate', '--simulate-interval', '300ms'] });
  try {
    await signIn(page, live.url, people.mia);
    await goto(page, live.url + '/');
    const number = id => `(() => { const e = document.getElementById(${JSON.stringify(id)}); const m = e && e.innerText.match(/\\d+/); return m ? Number(m[0]) : null; })()`;
    await page.wait(`${number('tile-untriaged')} !== null`, 'the untriaged tile');
    const first = await page.evaluate(number('tile-untriaged'));
    const marker = await page.evaluate('performance.now()');
    // The command palette's search box holds text and the focus while the page behind it moves.
    await page.key('k', 2);
    await page.wait('!!document.querySelector("input[type=search], input[role=combobox], [role=dialog] input")', 'the palette input');
    await page.send('Input.insertText', { text: 'checkout' });
    await page.wait(`(${number('tile-untriaged')} !== ${first}) || document.body.innerText.includes('Live')`, 'the page to follow the changes');
    await page.wait(`${number('tile-untriaged')} !== ${first}`, 'the untriaged number to change without a reload');
    assert.equal(await page.evaluate(`document.activeElement.tagName === 'INPUT' && document.activeElement.value === 'checkout'`), true, 'the search box keeps its text and focus');
    assert.ok(await page.evaluate(`performance.now()`) > marker, 'the page was not reloaded');
    // The Live mark pauses the poll.
    await page.key('Escape');
    await page.click('#live-mark');
    await page.wait(`document.getElementById('live-mark').getAttribute('aria-pressed') === 'true'`, 'the paused mark');
    await see(page, 'Paused');
    assert.deepEqual(problems(page, refusals), []);
  } finally {
    await live.close();
  }
});

test('a changed profile asks before the page is left (tracker-r-2)', { timeout: 240000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.mia);
  await goto(page, server.url + '/settings/profile');
  await page.wait('!!document.getElementById("profile-name")?.value', 'the profile to load');
  await page.text('#profile-title', 'Not saved yet');
  await page.click('nav a[href="/"]');
  await see(page, 'Leave without saving');
  await page.click('[role=dialog] button, [role=alertdialog] button', 'Stay');
  await page.wait('!document.body.innerText.includes("Leave without saving")', 'the question to close');
  assert.equal(await page.evaluate('document.getElementById("profile-title").value'), 'Not saved yet');
  await page.click('#profile-save');
  await see(page, 'Profile saved.');
  await page.click('nav a[href="/"]');
  await page.wait('location.pathname === "/"', 'a saved profile to leave without a question');
  assert.deepEqual(problems(page, refusals), []);
});

test('the Live mark says when the poll gets no answer, and Live again when it does (tracker-r-7)', { timeout: 240000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.mia);
  const mark = text => page.wait(`document.getElementById('live-mark')?.innerText.trim() === ${JSON.stringify(text)}`, `the mark "${text}"`);
  await mark('Live');
  await page.setOffline(true);
  try { await mark('Not updated'); } finally { await page.setOffline(false); }
  await mark('Live');
  assert.deepEqual(problems(page, /Failed to load resource|ERR_INTERNET_DISCONNECTED|status of 40[139]/), []);
});

test('a notification whose dismissal got no answer is still there, and the bell says that it is not certain', { timeout: 240000 }, async () => {
  const [mia, olaCookie] = [await apiSignIn(server.url, people.mia), await apiSignIn(server.url, ola)];
  const issue = (await api(server.url, olaCookie, 'GET', '/api/issues?pageSize=40')).body.items[3];
  await api(server.url, olaCookie, 'POST', `/api/issues/${issue.id}/comments`, { body: '@mia.dahl do not lose this' });
  await signIn(page, server.url, people.mia);
  await goto(page, server.url + '/projects');
  const count = await unreadOf(mia);
  await page.wait(`${bellCount} === ${count}`, 'the number on the bell');
  await page.send('Network.enable');
  await page.send('Network.setBlockedURLs', { urls: ['*/api/notifications/dismiss'] });
  const dismiss = `[...document.querySelectorAll('#bell-list button')].filter(b => /^Dismiss/.test(b.getAttribute('aria-label') || b.textContent.trim()))`;
  try {
    await page.click('button[aria-describedby="bell-unread"]');
    await page.wait(`${dismiss}.length > 0`, 'the button that dismisses');
    const there = await page.evaluate(`${dismiss}.length`);
    await page.evaluate(`${dismiss}[0].click()`);
    await see(page, 'It is not certain that the notifications were changed');
    assert.equal(await page.evaluate(`${dismiss}.length`), there, 'the item is back');
    assert.equal(await page.evaluate(bellCount), count, 'and so is the number');
    assert.ok(!/old data|try again/i.test(await page.evaluate(`document.querySelector('#bell-list').innerText`)), 'it is no failed read');
  } finally { await page.send('Network.setBlockedURLs', { urls: [] }); }
  await page.evaluate(`${dismiss}[0].click()`);
  await page.wait('!document.body.innerText.includes("It is not certain that the notifications were changed")', 'the sentence to go');
  for (let i = 0; (await unreadOf(mia)) !== count - 1; i++) { assert.ok(i < 60, 'the server has it dismissed'); await new Promise(r => setTimeout(r, 250)); }
  assert.deepEqual(problems(page, refusals), []);
});
