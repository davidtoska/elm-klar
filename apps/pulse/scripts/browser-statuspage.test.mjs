// Pulse browser file, slice X8: the status page editor. J14 (reorder, undo, redo, save, the public page follows, a
// second session's save is met with the conflict), a component added and refused, posts, and who may not come in.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';
import { steps } from './steps.mjs';

let app;
let page;
let s;

before(async () => {
  app = await startPulse();
  page = await browser({ waitMs: 20000 });
  s = steps(app, page);
});

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

const serverNames = async () => (await s.call('GET', '/public/status')).body.components.map((c) => c.name);
// The components of the preview, in the order it draws them: the lines with an uptime under the name.
const drawnNames = (root) => page.evaluate(`Array.from(document.querySelectorAll(${JSON.stringify(root + ' strong')})).filter(e => /uptime/.test(e.nextElementSibling?.innerText ?? '')).map(e => e.innerText.trim())`);
const names = (list) => list.join(' | ');
const previewIs = async (list) => {
  await page.wait(`Array.from(document.querySelectorAll('#status-preview strong')).filter(e => /uptime/.test(e.nextElementSibling?.innerText ?? '')).map(e => e.innerText.trim()).join(' | ') === ${JSON.stringify(names(list))}`, `the preview order ${names(list)}`);
};
const swap = (list, i) => { const next = [...list]; [next[i], next[i + 1]] = [next[i + 1], next[i]]; return next; };

test('J14 the order: three changes, undo to the first order, redo, save; the public page is the preview; a second session meets the conflict', { timeout: 150000 }, async () => {
  await s.signIn('comms');
  const first = await serverNames();
  await s.open('/status-page');
  await previewIs(first);
  await checkPage(page, 'the status page editor');
  const moved = swap(first, 0);
  await s.press('button', `Move ${first[0]} down`);
  await previewIs(moved);
  await s.press('button', `Move ${first[3]} down`);
  const both = swap(moved, 3);
  await previewIs(both);
  // The third change is a new name, typed in place.
  await page.click(await s.mark(`document.querySelector('[id^="component-name-3"]')`, 'the name Sign-in'));
  await page.wait('document.activeElement.tagName === "INPUT"', 'the name to be a field');
  await page.key('a', 2);
  await page.send('Input.insertText', { text: 'Login' });
  await page.key('Enter');
  const renamed = both.map((n) => (n === 'Sign-in' ? 'Login' : n));
  await previewIs(renamed);
  for (const list of [both, moved, first]) {
    await page.click('button[aria-label^="Undo"]');
    await previewIs(list);
  }
  assert.equal(await page.evaluate('document.getElementById("status-page-save").disabled || document.getElementById("status-page-save").getAttribute("aria-disabled") === "true"'), true, 'nothing to save after three undos');
  for (const list of [moved, both, renamed]) {
    await page.click('button[aria-label^="Redo"]');
    await previewIs(list);
  }
  assert.equal(names(await serverNames()), names(first), 'nothing is saved yet');
  await page.click('#status-page-save');
  await s.see('The status page is saved.');
  assert.equal(names(await serverNames()), names(renamed));

  // Someone else saves; this session still has the old version.
  const lead = await s.other('lead');
  const theirs = (await lead('GET', '/status-page')).body;
  const body = (p, title) => ({ version: p.version, title, intro: p.intro, components: p.components.map((c) => ({ id: c.id, group: c.group, name: c.name, description: c.description, services: (c.services || []).map((x) => x.key) })) });
  assert.equal((await lead('PUT', '/status-page', body(theirs, 'Title by Marcus'))).status, 200);
  await s.fill('Title', 'Title by Emma');
  await page.click('#status-page-save');
  await s.see('Someone else saved the status page first');
  await page.wait('document.activeElement?.id === "status-page-conflict"', 'the focus on the conflict');
  assert.equal((await s.call('GET', '/public/status')).body.title, 'Title by Marcus');
  await page.click('#status-keep-mine');
  await s.see('The status page is saved.');
  await page.wait('!document.getElementById("status-page-conflict")', 'the conflict to go');
  assert.equal((await s.call('GET', '/public/status')).body.title, 'Title by Emma');

  // The public page draws what the preview draws.
  const preview = names(await drawnNames('#status-preview'));
  await s.open('/status');
  await s.see('Title by Emma');
  assert.equal(names(await drawnNames('body')), preview);
  s.clean(/status-page/);
});

test('J14b a component: a taken name is stopped, a new one joins its group and is saved; one with an open post stays', { timeout: 150000 }, async () => {
  await s.signIn('comms');
  await s.open('/status-page');
  await page.click('#add-component');
  await s.fill('Name', 'shipping');
  await s.fill('Group', 'Delivery');
  await page.click('#status-component-apply');
  await s.see('Another component has this name.');
  await s.fill('Name', 'J14 Returns');
  await s.choose('Services', 'Shipping');
  await page.key('Escape');
  await page.click('#status-component-apply');
  await page.wait('!document.querySelector("[role=dialog]")', 'the dialog to close');
  await page.click('#status-page-save');
  await s.see('The status page is saved.');
  const saved = (await s.call('GET', '/status-page')).body.components.find((c) => c.name === 'J14 Returns');
  assert.equal(saved.group, 'Delivery');
  assert.deepEqual(saved.services.map((x) => x.key), ['shipping']);

  // A post on it, then the attempt to remove it.
  assert.equal((await s.call('POST', '/status-posts', { kind: 'incident', title: 'J14 returns stop', state: 'identified', impact: 'partial', body: 'We know.', componentIds: [saved.id] })).status, 201);
  await s.press('button', 'Remove J14 Returns');
  await page.click('#status-page-save');
  await s.see('The page was not saved');
  await s.see('J14 Returns has an open post.');
  assert.ok((await serverNames()).includes('J14 Returns'));
  s.clean(/status-page/);
});

test('J14c posts: a maintenance is published at once, an update closes a post, and the draft beside it stays', { timeout: 150000 }, async () => {
  await s.signIn('comms');
  await s.open('/status-page');
  await s.fill('Title', 'J14c draft title');
  await page.click('#new-status-post');
  await s.press('radio', 'Maintenance');
  await s.see('Starts');
  await s.fill('Title', 'J14c new scanners').catch(() => {});
  // The title of the dialog, not the one of the page behind it.
  await page.text(await s.mark('Array.from(document.querySelectorAll("[role=dialog] input")).find(e => e.labels?.[0]?.innerText.startsWith("Title"))', 'the title in the dialog'), 'J14c new scanners');
  await s.choose('Components', 'Shipping');
  await page.key('Escape');
  await s.fill('Text for the public', 'We replace the scanners.');
  await page.click('#status-post-publish');
  await s.see('The post is on the status page.');
  const post = (await s.call('GET', '/status-posts?open=1')).body.items.find((p) => p.title === 'J14c new scanners');
  assert.equal(post.state, 'scheduled');
  assert.equal(post.endsAt - post.startsAt, 2 * 3600000);

  const incident = (await s.call('POST', '/status-posts', { kind: 'incident', title: 'J14c labels late', state: 'identified', impact: 'degraded', body: 'We know.', componentIds: [post.components[0].id] })).body;
  await page.click(`#update-post-${post.id}`);
  await s.choose('Status', 'In progress');
  await s.fill('Text for the public', 'We have begun.');
  await page.click('#status-post-publish');
  await page.wait('!document.querySelector("[role=dialog]")', 'the dialog to close');
  await page.click(`#update-post-${incident.id}`);
  await s.choose('Status', 'Resolved');
  await s.fill('Text for the public', 'Labels print again.');
  await page.click('#status-post-publish');
  await page.wait(`!document.getElementById("update-post-${incident.id}")`, 'the closed post to leave the list');
  await page.wait('document.activeElement?.id === "status-posts"', 'the focus on the posts (pulse-g1-3)');
  const after = (await s.call('GET', `/status-posts`)).body.items;
  assert.equal(after.find((p) => p.id === incident.id).state, 'resolved');
  assert.equal(after.find((p) => p.id === post.id).state, 'in_progress');
  // The draft was not touched by the posts, and nothing of it is public.
  assert.equal(await page.evaluate('document.getElementById("status-title").value'), 'J14c draft title');
  assert.notEqual((await s.call('GET', '/public/status')).body.title, 'J14c draft title');
  s.clean();
});

test('J14d who may edit: lead and admin come in, engineer and viewer do not, on the page and in the API', { timeout: 120000 }, async () => {
  for (const [role, may] of [['admin', true], ['lead', true], ['engineer', false], ['viewer', false]]) {
    await s.signIn(role);
    await s.open('/status-page');
    if (may) await page.wait('!!document.getElementById("status-page-save")', `${role} sees the editor`);
    else {
      await s.see('status.edit');
      assert.equal(await page.evaluate('!!document.querySelector("nav a[href=\\"/status-page\\"]")'), false, `${role} has no entry`);
      assert.equal((await s.call('PUT', '/status-page', {})).status, 403);
    }
  }
  s.clean(/status-page/);
});

test('pulse-f2-3 the focus: after Remove on the next component or on Add, after Save still on Save', { timeout: 120000 }, async () => {
  await s.signIn('comms');
  await s.open('/status-page');
  await page.wait('!!document.querySelector("[id^=edit-component-]")', 'the components');
  const rows = await page.evaluate('Array.from(document.querySelectorAll("[id^=edit-component-]")).map(e => e.id)');
  const remove = async (i) => {
    await page.evaluate(`Array.from(document.querySelectorAll('main [id^=edit-component-]'))[${i}].nextElementSibling.focus()`);
    assert.match(await page.evaluate('document.activeElement.getAttribute("aria-label")'), /^Remove /);
    await page.key('Enter');
  };
  await remove(1);
  await page.wait(`document.activeElement.id === "${rows[2]}"`, 'the next component');
  await remove(rows.length - 2);
  await page.wait(`document.activeElement.id === "${rows[rows.length - 2]}"`, 'the last component left');
  for (let left = rows.length - 2; left > 0; left--) {
    await remove(0);
    await page.wait(`document.querySelectorAll("[id^=edit-component-]").length === ${left - 1}`, 'the row to leave');
  }
  await page.wait('document.activeElement.id === "add-component"', 'Add component');
  await s.open('/status-page');
  await s.fill('Title', 'Focus stays');
  await page.evaluate('document.getElementById("status-page-save").focus()');
  await page.key('Enter');
  await s.see('The status page is saved.');
  await page.wait('document.getElementById("status-page-save").getAttribute("aria-disabled") === "true"', 'nothing left to save');
  assert.equal(await page.evaluate('document.activeElement.id'), 'status-page-save');
  s.clean();
});

test('pulse-g1-4: the arrow of a group follows the group, so pressing the key again moves it on', { timeout: 90000 }, async () => {
  await s.signIn('admin');
  await s.open('/status-page');
  const groups = () => page.evaluate(`Array.from(document.querySelectorAll('[id^=group-up-]')).map(b => b.getAttribute('aria-label').replace(/^Move the group (.*) up$/, '$1'))`);
  await page.wait('document.querySelectorAll("[id^=group-up-]").length >= 3', 'the groups');
  const first = await groups();
  const last = first.at(-1);
  const focused = (step) => page.wait(`document.activeElement?.getAttribute('aria-label') === ${JSON.stringify(`Move the group ${last} ${step}`)}`, `the focus on ${last}, ${step}`);
  await page.evaluate(`Array.from(document.querySelectorAll('[id^=group-up-]')).at(-1).focus()`);
  for (let i = 1; i < first.length; i++) {
    await page.key('Enter');
    await page.wait(`Array.from(document.querySelectorAll('[id^=group-up-]'))[${first.length - 1 - i}]?.getAttribute('aria-label') === ${JSON.stringify(`Move the group ${last} up`)}`, `${last} one place up`);
    await focused('up');
  }
  assert.deepEqual(await groups(), [last, ...first.slice(0, -1)]);
  // at the top the arrow is off, keeps the focus and does nothing
  await page.key('Enter');
  assert.deepEqual(await groups(), [last, ...first.slice(0, -1)]);
  await focused('up');
  s.clean();
});
