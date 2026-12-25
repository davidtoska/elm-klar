// Tracker browser cases for the flow report and the trash (E4): the report's numbers equal the issue
// list, the trash restores and deletes for good, and each role gets what it may see.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, gone, goto, signIn, problems } from './server.mjs';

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

const refusals = /status of 40[139]|Failed to load resource/;

async function as(person, path) {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, person);
  await goto(page, server.url + path);
}

// Marks the first element the expression finds, waits for it, and clicks it with the mouse.
async function tap(find, what) {
  await page.wait(`!!(${find})`, what);
  await page.evaluate(`document.querySelectorAll('[data-tap]').forEach(e => e.removeAttribute('data-tap')); (${find}).setAttribute('data-tap', '')`);
  await page.click('[data-tap]');
}
const withText = (selector, text) => `Array.from(document.querySelectorAll(${JSON.stringify(selector)})).find(e => e.textContent.trim() === ${JSON.stringify(text)} && e.getClientRects().length)`;
const row = key => `Array.from(document.querySelectorAll('main [role=row], main tr')).find(r => r.innerText.includes(${JSON.stringify(key)}))`;

async function rowAction(key, label) {
  await page.wait(`!!(${row(key)})`, `the row of ${key}`);
  await tap(`Array.from((${row(key)}).querySelectorAll('button')).at(-1)`, 'the row menu');
  await tap(withText('[role=menuitem]', label), label);
}

test('E4 flow: the tiles equal the issue list, the project changes them, and an aging issue opens', { timeout: 300000 }, async () => {
  await as(people.vera, '/');
  await tap(`document.querySelector('nav a[href="/reports/flow"]')`, 'the navigation entry');
  const cookie = await apiSignIn(server.url, people.vera);
  const total = async q => (await api(server.url, cookie, 'GET', '/api/issues?pageSize=1&' + q)).body.total;
  const tile = id => `Number((document.getElementById(${JSON.stringify(id)})?.innerText.match(/\\n([\\d,]+)/) || [])[1]?.replace(',', ''))`;
  // The report opens on the person's current project; the seeded comparison is made on WEB.
  await tap(`document.getElementById('flow-project')`, 'the project');
  await tap(`Array.from(document.querySelectorAll('[role=option]')).find(e => /^WEB/.test(e.textContent.trim()))`, 'WEB');
  await page.wait(`${tile('flow-doing')} === ${await total('project=WEB&category=doing')}`, 'WEB in progress as in the list');
  assert.equal(await page.evaluate(tile('flow-todo')), await total('project=WEB&category=todo'));
  const table = await page.evaluate('document.getElementById("flow-chart-card").textContent');
  assert.ok(table.includes(String(await total('project=WEB'))), 'the chart ends at every issue of the project');
  await see(page, 'issues in progress were started more than');

  await tap(`document.getElementById('flow-project')`, 'the project');
  await tap(`Array.from(document.querySelectorAll('[role=option]')).find(e => /^API/.test(e.textContent.trim()))`, 'API');
  await page.wait(`${tile('flow-todo')} === ${await total('project=API&category=todo')}`, 'the numbers of API');
  const aging = (await api(server.url, cookie, 'GET', '/api/reports/aging?project=API')).body;
  await tap(withText('#aging-card a', aging.items[0].key), 'the oldest issue');
  await page.wait(`location.pathname === '/issues/${aging.items[0].key}'`, 'the issue');
  assert.deepEqual(problems(page, refusals), []);
});

test('E4 trash: a lead restores, only an administrator deletes for good, and the epic waits for its child', { timeout: 300000 }, async () => {
  const lead = await apiSignIn(server.url, people.ivar);
  const web = (await api(server.url, lead, 'GET', '/api/projects/WEB')).body;
  const projectId = web.project?.id ?? web.id;
  const make = async extra => (await api(server.url, lead, 'POST', '/api/issues', { projectId, ...extra })).body;
  const epic = await make({ title: 'E4 epic', type: 'epic' });
  const child = await make({ title: 'E4 child', parentId: epic.id });
  const lone = await make({ title: 'E4 lone' });
  for (const issue of [child, epic, lone]) assert.equal((await api(server.url, lead, 'DELETE', `/api/issues/${issue.id}`)).status, 204);

  await as(people.ivar, '/trash');
  await see(page, 'E4 lone');
  await see(page, 'Ivar Berg');
  await rowAction(child.key, 'Restore');
  await see(page, `Its epic ${epic.key} is deleted too. Restore the epic first.`);
  await rowAction(lone.key, 'Restore');
  await see(page, `${lone.key} is restored.`);
  await page.wait(`!(${row(lone.key)})`, 'the restored row to go');
  assert.equal((await api(server.url, lead, 'GET', `/api/issues/${lone.id}`)).status, 200);
  await tap(`Array.from((${row(child.key)}).querySelectorAll('button')).at(-1)`, 'the row menu');
  await page.wait(`!!(${withText('[role=menuitem]', 'Restore')})`, 'the menu');
  assert.equal(await page.evaluate(`!!(${withText('[role=menuitem]', 'Delete for good')})`), false, 'a lead cannot delete for good');

  await as(people.ada, '/trash');
  await rowAction(epic.key, 'Delete for good');
  await see(page, `Delete ${epic.key} for good?`);
  await tap(withText('[role=alertdialog] button, [role=dialog] button', 'Delete for good'), 'the confirmation');
  await see(page, 'Delete them for good first.');
  await tap(withText('[role=alertdialog] button, [role=dialog] button', 'Cancel'), 'cancel');
  await gone(page, `Delete ${epic.key} for good?`);
  for (const issue of [child, epic]) {
    await rowAction(issue.key, 'Delete for good');
    await see(page, `Delete ${issue.key} for good?`);
    await tap(withText('[role=alertdialog] button, [role=dialog] button', 'Delete for good'), 'the confirmation');
    await see(page, `${issue.key} is deleted for good.`);
    await page.wait(`!(${row(issue.key)})`, 'the row to go');
  }
  await see(page, 'The trash is empty');
  assert.deepEqual(problems(page, refusals), []);
});

test('E4 roles: a member has the report and no trash, a guest neither', { timeout: 300000 }, async () => {
  await as(people.mia, '/trash');
  await see(page, 'trash.restore');
  assert.equal(await page.evaluate(`!!document.querySelector('nav a[href="/trash"]')`), false);
  assert.equal(await page.evaluate(`!!document.querySelector('nav a[href="/reports/flow"]')`), true);
  await as(people.gus, '/reports/flow');
  await see(page, 'report.read');
  assert.equal(await page.evaluate(`!!document.querySelector('nav a[href="/reports/flow"]')`), false);
  assert.deepEqual(problems(page, refusals), []);
});

test('the keyboard goes to the row beside one that is restored or deleted for good (tracker-f1-3)', { timeout: 300000 }, async () => {
  const lead = await apiSignIn(server.url, people.ivar);
  const web = (await api(server.url, lead, 'GET', '/api/projects/WEB')).body;
  const ids = [];
  for (const title of ['F1 one', 'F1 two', 'F1 three']) {
    const issue = (await api(server.url, lead, 'POST', '/api/issues', { projectId: web.project?.id ?? web.id, title })).body;
    assert.equal((await api(server.url, lead, 'DELETE', `/api/issues/${issue.id}`)).status, 204);
    ids.push(issue.id);
  }
  await as(people.ada, '/trash');
  await see(page, 'F1 three');
  const menus = `Array.from(document.querySelectorAll('[id^=trash-rowmenu-][id$=-trigger]'))`;
  const order = await page.evaluate(`${menus}.map(e => e.id)`);
  const act = async (id, label) => {
    await page.evaluate(`document.getElementById('${id}').focus()`);
    await page.key('Enter');
    await tap(withText('[role=menuitem]', label), label);
  };
  await act(order[0], 'Restore');
  await page.wait(`!document.getElementById('${order[0]}') && document.activeElement.id === '${order[1]}'`, 'the focus on the next row after Restore');
  await act(order[1], 'Delete for good');
  await tap(withText('[role=alertdialog] button, [role=dialog] button', 'Delete for good'), 'the confirmation');
  await page.wait(`!document.getElementById('${order[1]}') && document.activeElement.id === '${order[2]}'`, 'the focus on the next row after Delete for good');
  await act(order[2], 'Restore');
  await see(page, 'The trash is empty');
  await page.wait('document.activeElement.id === "trash-scroll"', 'the focus on the empty table');
  assert.equal(ids.length, 3);
  assert.deepEqual(problems(page, refusals), []);
});
