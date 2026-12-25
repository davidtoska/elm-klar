// J17: the demo script of the plan's section 1, steps 1 to 10, as one long journey on the full seed.
// The guided tour of the README is the same ten steps. A step builds on the ones before it.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, problems } from './server.mjs';

let server;
let page;
const ola = { email: 'ola@northwind.test', password: 'tracker-member-2', name: 'Ola Haugen' };
const cookies = {};

before(async () => {
  server = await startApp({ args: ['--seed-size', 'full'] });
  for (const [name, person] of Object.entries({ ...people, ola })) cookies[name] = await apiSignIn(server.url, person);
  page = await browser({ waitMs: 20000 });
}, { timeout: 560000 });

after(async () => {
  const within = (work, ms) => Promise.race([work, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const refusals = /status of 40[139]|status of 422|Failed to load resource/;
const get = async (who, route) => (await api(server.url, cookies[who], 'GET', route)).body;
const byKey = (who, key) => get(who, `/api/issue-keys/${key}`);
const ready = async () => {
  await page.wait('!!document.querySelector("h1")', 'a heading');
  await page.wait('!document.querySelector("[aria-busy=true]")', 'the page to finish loading');
};
const as = async person => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, person);
  await ready();
};
const leaveFields = () => page.evaluate('document.activeElement && document.activeElement.blur(); document.body.focus()');
const go = async second => { await leaveFields(); await page.key('g'); await page.key(second); };

// A visible control by its accessible name or text, pressed with a real mouse click.
async function press(name, scope = 'body') {
  const find = `Array.from(document.querySelectorAll('${scope} button, ${scope} a, ${scope} [role=menuitem], ${scope} [role=option]')).find(e => e.getClientRects().length && !e.disabled && (e.getAttribute('aria-label') || e.textContent).trim().includes(${JSON.stringify(name)}))`;
  await page.wait(`!!(${find})`, `the control ${name}`);
  await page.evaluate(`(${find}).setAttribute('data-press', 'now')`);
  await page.click('[data-press="now"]');
  await page.evaluate(`document.querySelectorAll('[data-press]').forEach(e => e.removeAttribute('data-press'))`);
}
const choose = async (selector, label) => { await page.click(selector); await page.click('[role=option]', label); };
// A picker of the filter bar's editor by the end of its id, and one of its options.
async function chooseIn(end, value) {
  await page.click(`[role=dialog] [id*="-draft-n"][id$="${end}"]`);
  await page.click('[role=option]', value);
}
const until = async (what, check) => {
  for (let i = 0; i < 80; i++) { if (await check()) return; await new Promise(r => setTimeout(r, 250)); }
  assert.fail(`never happened: ${what}. The page: ${await page.evaluate('document.activeElement.id + " | " + location.pathname + " | " + (document.querySelector("main") || document.body).innerText.slice(0, 1200)')}`);
};

test('J17 the demo script, steps 1 to 10', { timeout: 900000 }, async t => {
  const step = async (name, run) => { assert.ok(await t.test(name, run) === undefined); };

  await step('1. Mia signs in: her work, the burndown of WEB and two unread notifications', async () => {
    await as(people.mia);
    await page.wait('/burn-?down/i.test(document.body.innerText)', 'the burndown tile');
        await page.wait('/2/.test((document.getElementById("bell-unread") || {}).textContent)', 'two on the bell');
    await see(page, 'Live');
  });

  await step('2. g i: all issues; the saved view gives six bugs, the label customer three', async () => {
    await go('i');
    await page.wait('location.pathname === "/issues"', 'g i opens all issues');
    await ready();
    const total = (await get('mia', '/api/issues/summary')).total;
    assert.ok(total > 25000, `${total} issues`);
    await page.click('a', 'My open WEB bugs');
    await ready();
    await see(page, '6 issues');

    // The chip "Label is customer", with the filter bar's own controls.
    await press('Add filter');
    await chooseIn('-field', 'Label');
    await chooseIn('-v0', 'customer');
    await press('Add', '[role=dialog]');
    await see(page, '3 issues');
    assert.match(await page.evaluate('decodeURIComponent(location.search)'), /customer/, 'the address carries the filter');
    await press('Remove filter: Label');
    await see(page, '6 issues');
    await page.click('#issues-sort-priority');
    await page.wait('location.search.includes("sort=priority")', 'the sort in the address');
  });

  const bugs = async () => (await get('mia', '/api/issues?project=WEB&type=bug&category=open&assignee=me&pageSize=50')).items;
  await step('3. bulk: three of the six go to the active sprint, three are already there; Ctrl+Z takes it back', async () => {
    const before = await bugs();
    assert.equal(before.length, 6);
    const active = (await get('mia', '/api/sprints?project=WEB&state=active')).items[0];
    await page.click('thead input[type=checkbox]');
    await press('Edit selected');
    await choose('#bulk-sprint', active.name);
    await page.click('#bulk-preview');
    await see(page, '3 will change, 3 already have it');
    await page.click('#bulk-apply');
    await see(page, '3 issues updated');
    assert.ok((await bugs()).every(i => i.sprintId === active.id), 'all six are in the sprint');
    await page.wait('!document.querySelector("[role=dialog][open], dialog[open]")', 'the dialog to close');
    await leaveFields();
    await page.key('z', 2);
    await until('Ctrl+Z puts the sprints back', async () => (await bugs()).filter(i => i.sprintId === active.id).length === 3);
  });

  await step('4. WEB-311: title in place, s and Start work, a comment with a key, blocked by API-87', async () => {
    await page.wait('!!document.querySelector("tbody tr[tabindex]")', 'the rows');
    await page.evaluate(`Array.from(document.querySelectorAll('tbody tr[tabindex]')).find(r => r.textContent.includes('WEB-311')).focus()`);
    await page.key('Enter');
    await page.wait('location.pathname === "/issues/WEB-311" && !!document.querySelector("#issue-status")', 'Enter opens WEB-311');
    const issue = await byKey('mia', 'WEB-311');
    assert.equal(issue.status, 'todo');
    await press(issue.title, 'main');
    await page.text('#issue-title', 'Demo title');
    await page.key('Enter');
    await until('the title is saved', async () => (await byKey('mia', 'WEB-311')).title === 'Demo title');
    await leaveFields();
    await page.key('s');
    await page.wait('!!document.querySelector("[role=option]")', 's opens the status');
    await page.wait('(() => { const e = Array.from(document.querySelectorAll("[role=option]")).pop(); const r = e.getBoundingClientRect(); return e.contains(document.elementFromPoint(r.x + 20, r.y + r.height / 2)); })()', 'the whole list in sight');
    const offered = await page.evaluate('Array.from(document.querySelectorAll("[role=option]")).map(e => e.textContent.trim())');
    assert.ok(!offered.some(text => /^Done/.test(text)), `only allowed moves are offered: ${offered}`);
    await page.click('[role=option]', 'In progress');
    await until('the status is saved', async () => (await byKey('mia', 'WEB-311')).status === 'in_progress');
    await page.text('#issue-thread-draft', 'Looks like WEB-12');
    await press('Post comment');
    await page.wait('!!document.querySelector(\'#issue-thread a[href="/issues/WEB-12"]\')', 'the key as a link');
    await choose('#issue-link-kind', 'Blocked by');
    await page.click('#issue-link-target');
    await page.send('Input.insertText', { text: 'API-87' });
    await press('API-87', '[role=listbox]');
    await press('Add relation');
    await see(page, 'blocked by another issue that is still open');
  });

  await step('5. Ola changes the priority: merged; both change the description: the diff, and Keep mine', async () => {
    let now = await byKey('mia', 'WEB-311');
    const priority = now.priority === 'low' ? 'high' : 'low';
    assert.equal((await api(server.url, cookies.ola, 'PATCH', `/api/issues/${now.id}`, { version: now.version, set: { priority } })).status, 200);
    await press('Demo title', 'main');
    await page.text('#issue-title', 'Demo title, merged');
    await page.key('Enter');
    await until('both changes hold', async () => { now = await byKey('mia', 'WEB-311'); return now.title === 'Demo title, merged' && now.priority === priority; });
    await page.click('#edit-description');
    await page.wait('!!document.querySelector("#issue-description-editor")', 'the editor');
    now = await byKey('mia', 'WEB-311');
    assert.equal((await api(server.url, cookies.ola, 'PATCH', `/api/issues/${now.id}`, { version: now.version, set: { description: 'Written by Ola' } })).status, 200);
    await page.text('#issue-description-editor', 'Written by Mia');
    await page.click('#save-description');
    await see(page, 'Written by Ola');
    await page.click('#keep-mine');
    await until('the description is saved', async () => (await byKey('mia', 'WEB-311')).description === 'Written by Mia');
  });

  const reviewCard = async who => (await get(who, '/api/board?project=WEB')).columns.find(c => c.key === 'in_progress').items.find(i => i.type !== 'epic');
  await step('6. g b: the board; In review holds 5 of 5 and refuses Mia', async () => {
    await go('b');
    await page.wait('location.pathname === "/board" && !!document.querySelector("[id^=board-move-]")', 'the board');
    await see(page, '5 / 5');
    await page.click(`#board-move-${(await reviewCard('mia')).id}`);
    await page.wait('!!document.querySelector("select")', 'the destination list');
    const review = await page.evaluate('Array.from(document.querySelectorAll("select option")).filter(o => /^In review/.test(o.textContent)).map(o => o.textContent + (o.disabled ? " disabled" : ""))');
    assert.ok(review.length && review.every(text => /full|limit|disabled/i.test(text)), `the reason is on the choice: ${review}`);
    await page.key('Escape');
  });

  await step('7. Ivar overrides with a reason that the audit keeps, reads and prints the closed sprint, plans and starts the next', async () => {
    await as(people.ivar);
    await goto(page, server.url + '/board');
    const card = await reviewCard('ivar');
    await page.click(`#board-move-${card.id}`);
    await page.wait('!!document.querySelector("select")', 'the destination list');
    await page.evaluate(`(() => { const s = Array.from(document.querySelectorAll('select')).find(s => Array.from(s.options).some(o => o.textContent.startsWith('In review'))); s.value = Array.from(s.options).find(o => o.textContent.startsWith('In review')).value; s.dispatchEvent(new Event('input', { bubbles: true })); s.dispatchEvent(new Event('change', { bubbles: true })); })()`);
    await page.click('button', 'Move here');
    await see(page, 'In review is at its limit of 5. Move anyway?');
    await page.text('#board-override-reason', 'Demo release');
    await page.click('#board-override-submit');
    await until('the override is in the audit log', async () => (await get('ada', '/api/audit?pageSize=50')).items.some(r => r.action === 'board.override' && r.summary.includes('Demo release')));

    const sprints = (await get('ivar', '/api/sprints?project=API&pageSize=100')).items;
    const closed = sprints.filter(s => s.state === 'closed').sort((a, b) => b.id - a.id)[0];
    const next = sprints.filter(s => s.state === 'planned').sort((a, b) => a.id - b.id)[0];
    const report = await get('ivar', `/api/sprints/${closed.id}/report`);
    await goto(page, `${server.url}/sprints/${closed.id}`);
    await page.wait(`!!document.querySelector('#sprint-tile-committed') && document.querySelector('#sprint-tile-committed').innerText.includes('${report.committedPoints}')`, 'the commitment');
    assert.equal(report.items.filter(i => i.outcome === 'carried').length, 3);
    assert.equal(await page.evaluate('document.querySelector("#sprint-print").getAttribute("href")'), `/print/sprint/${closed.id}`);
    await goto(page, `${server.url}/print/sprint/${closed.id}`);
    await see(page, closed.name);

    await goto(page, `${server.url}/sprints/${next.id}/plan`);
    await page.wait('!!document.querySelector("#plan-over-capacity") && document.querySelector("#plan-over-capacity").innerText.includes("more points than capacity")', 'one person over capacity');
    await see(page, 'Velocity:');
    const missing = (await get('ivar', `/api/issues?sprint=${next.id}&pageSize=200`)).items.filter(i => !i.estimate);
    assert.equal(missing.length, 2, 'two issues without an estimate');
    await page.click(`#plan-estimate-${missing[0].key}`);
    await page.click('[role=option]', '3 points');
    await until('the estimate is saved', async () => (await byKey('ivar', missing[0].key)).estimate === 3);
    await goto(page, `${server.url}/sprints/${next.id}`);
    await page.click('#sprint-start');
    await see(page, 'The commitment is frozen');
    await press('Start sprint', '[role=alertdialog]');
    await until('the sprint runs', async () => (await get('ivar', `/api/sprints/${next.id}`)).state === 'active');
  });

  await step('8. the workflow of WEB gets QA with two transitions, undo, redo, save; the issue page has the state', async () => {
    await goto(page, server.url + '/projects/WEB/workflow');
    await page.wait('!!document.querySelector("#workflow-diagram")', 'the editor');
    await page.click('#workflow-add-status');
    await page.wait('!!document.querySelector("#status-name")', 'the new status');
    await page.text('#status-name', 'QA');
    const made = await page.evaluate('Array.from(document.querySelectorAll("[id^=status-status_]")).pop().id.slice(7)');
    await page.click('#status-review');
    await page.click(`#target-review-${made}`);
    await page.click(`#status-${made}`);
    await page.click(`#target-${made}-done`);
    await page.wait(`document.getElementById('target-${made}-done').checked`, 'the second transition');
    await press('Undo');
    await page.wait(`!document.getElementById('target-${made}-done').checked`, 'undo');
    await press('Redo');
    await page.wait(`document.getElementById('target-${made}-done').checked`, 'redo');
    await page.click('#workflow-save');
    await see(page, 'Workflow saved.');
    await goto(page, server.url + '/issues/WEB-311');
    await page.wait('!!document.querySelector("#issue-status") && document.querySelector("main").innerText.includes("QA")', 'QA on the issue page');
  });

  await step('9. Ctrl+K: WEB-12 by its key, then assign ola', async () => {
    await goto(page, server.url + '/');
    await ready();
    await page.key('k', 2);
    await page.text('#palette-input', 'WEB-12');
    await page.wait('(document.querySelector("[role=option]") || {}).textContent?.includes("WEB-12")', 'the key first');
    await page.key('Enter');
    await page.wait('location.pathname === "/issues/WEB-12" && !!document.querySelector("#issue-status")', 'WEB-12');
    await page.key('k', 2);
    await page.text('#palette-input', 'assign ola');
    await page.wait('(document.querySelector("[role=option]") || {}).textContent?.includes("Assign to Ola")', 'the command');
    await page.key('Enter');
    const people = (await get('ivar', '/api/users')).items;
    await until('Ola has it', async () => (await byKey('ivar', 'WEB-12')).assigneeId === people.find(u => u.email === ola.email).id);
    // A g sequence on the issue page goes where it says, although s alone opens the status there.
    await go('s');
    await page.wait('location.pathname === "/sprints" && !document.querySelector("[role=option]")', 'g s from an issue');
  });

  await step('10. Vera reads and cannot write, in Norwegian and dark after a reload; Gus sees his five requests', async () => {
    await as(people.vera);
    await goto(page, server.url + '/issues/WEB-12');
    await see(page, 'Needs issue.edit');
    assert.equal(await page.evaluate('!!document.querySelector("#edit-issue, #edit-description")'), false);
    const issue = await byKey('vera', 'WEB-12');
    assert.equal((await api(server.url, cookies.vera, 'PATCH', `/api/issues/${issue.id}`, { version: issue.version, set: { title: 'No' } })).status, 403);
    await goto(page, server.url + '/settings');
    await page.wait('!!document.querySelector("#setting-theme")', 'the appearance controls');
    await press('Norsk');
    await see(page, 'Alle saker');
    await page.click('label, button, span', 'Mørkt');
    await until('dark is stored', async () => (await get('vera', '/api/session')).user.preferences?.mode === 'dark' || JSON.stringify(await get('vera', '/api/session')).includes('"dark"'));
    await goto(page, server.url + '/issues');
    await see(page, 'Alle saker');
    assert.equal(await page.evaluate('document.documentElement.lang'), 'nb');

    await goto(page, server.url + '/issues/WEB-12');
    await page.wait('!!document.querySelector("#issue-status")', 'the issue');
    await leaveFields();
    await page.key('?');
    await see(page, 'Tilbake til listen');

    await as(people.gus);
    const open = await get('gus', '/api/issues?category=open&pageSize=50');
    assert.equal(open.total, 5);
    const all = await get('gus', '/api/issues?pageSize=200');
    assert.ok(all.items.every(i => i.projectKey === 'SUP'), 'nothing but his own requests');
    await goto(page, server.url + '/issues/WEB-12');
    await page.wait('document.querySelector("h1") && !document.body.innerText.includes("Demo") && !document.querySelector("#issue-status")', 'WEB-12 does not exist for him');
  });
  assert.deepEqual(problems(page, refusals), []);
});
