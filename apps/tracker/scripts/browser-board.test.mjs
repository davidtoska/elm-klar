// Tracker board (S18): J7 as Mia and as Ivar. The limit of "In review" refuses a member and asks a lead for a
// reason; the drawer of WEB-9 cuts its long description and its long comment with "Show more".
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

async function openBoard(person) {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, person);
  await goto(page, server.url + '/board');
  await page.wait('!!document.querySelector("[id^=board-move-]")', 'the cards of the board');
}

// Opens a card's "Move to" panel, picks the stage by its name in the destination list and confirms.
async function moveTo(cardId, stage) {
  await page.click(`#board-move-${cardId}`);
  await page.wait('!!document.querySelector("select")', 'the destination list');
  await page.evaluate(`(() => {
    const select = Array.from(document.querySelectorAll('select')).find(s => Array.from(s.options).some(o => o.textContent.startsWith(${JSON.stringify(stage)})));
    const option = Array.from(select.options).find(o => o.textContent.startsWith(${JSON.stringify(stage)}));
    select.value = option.value;
    select.dispatchEvent(new Event('input', { bubbles: true }));
    select.dispatchEvent(new Event('change', { bubbles: true }));
  })()`);
  await page.click('button', 'Move here');
}

async function boardOf(cookie, query = '') {
  return (await api(server.url, cookie, 'GET', `/api/board?project=WEB${query}`)).body;
}

const cardsIn = (board, status) => board.columns.find(c => c.key === status).items.filter(i => i.type !== 'epic');
const statusOf = async (cookie, id) => (await api(server.url, cookie, 'GET', `/api/issues/${id}`)).body.status;

test('J7 board as Mia: In review holds 5 of 5, a card moves with the panel, the full column refuses, the server agrees', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mia);
  const board = await boardOf(cookie);
  const review = board.columns.find(c => c.key === 'review');
  assert.equal(review.limit, 5);
  assert.equal(review.count, 5, 'the count the server gives is the number of cards in the column');
  assert.equal(review.items.length, 5);
  await openBoard(people.mia);
  await see(page, '5 / 5');
  const head = await page.evaluate(`Array.from(document.querySelectorAll('.klar-kanban__column-head')).find(h => h.innerText.includes('In review')).innerText`);
  assert.ok(/5\s*\/\s*5/.test(head), `the label of the column: ${head}`);

  // A card moves with the panel: In progress -> To do, saved, focus back on the card.
  const [card, other] = cardsIn(board, 'in_progress');
  await moveTo(card.id, 'To do');
  await page.wait(`document.querySelector('#board-stage-todo').textContent.includes(${JSON.stringify(card.key)})`, 'the card in To do');
  await page.wait(`(async () => (await (await fetch('/api/issues/${card.id}')).json()).status === 'todo')()`, 'the move saved');
  assert.equal(await statusOf(cookie, card.id), 'todo');
  await page.wait(`document.activeElement && document.activeElement.id === 'board-move-${card.id}'`, 'focus back on the moved card');

  // The full column is offered only as full, and the server refuses the same move.
  await page.click(`#board-move-${other.id}`);
  await page.wait('!!document.querySelector("select")', 'the destination list');
  const offered = await page.evaluate(`Array.from(document.querySelectorAll('select option')).filter(o => /^In review/.test(o.textContent) && !o.disabled).map(o => o.textContent)`);
  assert.ok(offered.every(text => /full|limit/i.test(text)), `In review is offered only as full: ${offered}`);
  await page.key('Escape');
  const direct = await api(server.url, cookie, 'POST', '/api/board/move', { issue: other.id, version: other.version, status: 'review' });
  assert.equal(direct.status, 409);
  assert.equal(direct.body.code, 'wipLimitReached');
  assert.equal(await statusOf(cookie, other.id), 'in_progress');
  const refused = await api(server.url, cookie, 'POST', '/api/board/move', { issue: other.id, version: other.version, status: 'review', override: true, reason: 'I say so' });
  assert.equal(refused.status, 403, 'a member cannot override');
  assert.deepEqual(problems(page, refusals), []);
});

test('J7 board as Ivar: the same move asks for a reason, the override is audited, WEB-9 opens in a drawer with Show more', { timeout: 300000 }, async () => {
  const cookie = await apiSignIn(server.url, people.ivar);
  const board = await boardOf(cookie);
  const [card] = cardsIn(board, 'in_progress');
  await openBoard(people.ivar);
  await moveTo(card.id, 'In review');
  await page.wait('!!document.querySelector("#board-override-reason")', 'the override dialog');
  await see(page, 'In review is at its limit of 5. Move anyway?');
  assert.equal(await statusOf(cookie, card.id), 'in_progress', 'nothing is written before the reason');
  // A reason that is too short is refused on the field.
  await page.text('#board-override-reason', 'ok');
  await page.click('#board-override-submit');
  await see(page, 'at least 3 characters');
  await page.text('#board-override-reason', 'Release blocker');
  await page.click('#board-override-submit');
  await page.wait(`(async () => (await (await fetch('/api/issues/${card.id}')).json()).status === 'review')()`, 'the override saved');
  await page.wait(`document.querySelector('#board-stage-review').textContent.includes(${JSON.stringify(card.key)})`, 'the card in In review');
  const ada = await apiSignIn(server.url, people.ada);
  const audit = await api(server.url, ada, 'GET', '/api/audit?pageSize=50');
  assert.ok(audit.body.items.some(row => row.action === 'board.override' && row.entityId === card.id && row.summary.includes('Release blocker')), 'the override and its reason are in the audit log');

  // The drawer of WEB-9: the description and the 40-line comment are cut and open with Show more.
  const nine = (await api(server.url, cookie, 'GET', '/api/issue-keys/WEB-9')).body;
  const lines = nine.description.split('\n').filter(line => line.trim());
  await page.evaluate(`(() => {
    const target = Array.from(document.querySelectorAll('#board *')).filter(e => e.children.length === 0 && e.textContent.includes('WEB-9 ·')).pop();
    target.click();
  })()`);
  await page.wait('!!document.querySelector("#board-drawer-open")', 'the drawer with Open issue');
  await page.wait(`Array.from(document.querySelectorAll('button')).filter(e => e.textContent.trim() === 'Show more').length >= 2`, 'Show more under the description and under the long comment');
  assert.equal(await page.evaluate(`document.querySelectorAll('[id^=board-drawer-comment-]').length <= 6`), true);
  await page.evaluate(`Array.from(document.querySelectorAll('button')).find(e => e.textContent.trim() === 'Show more').setAttribute('data-press', 'now')`);
  await page.click('[data-press="now"]');
  await page.wait(`Array.from(document.querySelectorAll('button')).some(e => e.textContent.trim() === 'Show less')`, 'the description opened');
  await see(page, lines[lines.length - 1].replace(/^(\d+\.|[-*])\s*(\[.\]\s*)?/, '').slice(0, 30));
  await see(page, 'Latest comments');
  await page.click('#board-drawer-open');
  await page.wait('location.pathname === "/issues/WEB-9"', 'Open issue leads to the full page');
  assert.deepEqual(problems(page, refusals), []);
});

test('board filters: the scope switch and the assignee filter change what the column counts say', { timeout: 200000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mia);
  const all = await boardOf(cookie, '&scope=all');
  const sprint = await boardOf(cookie);
  assert.equal(sprint.scope, 'sprint');
  assert.equal(all.scope, 'all');
  const filtered = await boardOf(cookie, `&assignee=me`);
  assert.equal(filtered.filtered, true);
  await openBoard(people.mia);
  await page.click('#board-scope-option-1');
  await page.wait(`(() => { const h = Array.from(document.querySelectorAll('.klar-kanban__column-head')).find(h => h.innerText.includes('In review')); return !!h && !/\\/\\s*5/.test(h.innerText); })()`, 'no component limit in the wider scope');
  assert.deepEqual(problems(page, refusals), []);
});

test('the status change on the issue page meets the same limit: Mia sees the sentence, Ivar gives a reason', { timeout: 240000 }, async () => {
  const mia = await apiSignIn(server.url, people.mia);
  const board = await boardOf(mia);
  const [first, second] = cardsIn(board, 'in_progress');
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.mia);
  await goto(page, `${server.url}/issues/${first.key}`);
  await page.wait('!!document.querySelector("#issue-status")', 'the issue page');
  await page.wait(`Array.from(document.querySelectorAll('button')).some(e => e.textContent.includes('Request review'))`, 'the transition button');
  await page.evaluate(`Array.from(document.querySelectorAll('button')).find(e => e.textContent.includes('Request review')).setAttribute('data-press', 'now')`);
  await page.click('[data-press="now"]');
  await see(page, 'at its limit of 5');
  assert.equal(await statusOf(mia, first.id), 'in_progress');

  const ivar = await apiSignIn(server.url, people.ivar);
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.ivar);
  await goto(page, `${server.url}/issues/${second.key}`);
  await page.wait('!!document.querySelector("#issue-status")', 'the issue page');
  await page.wait(`Array.from(document.querySelectorAll('button')).some(e => e.textContent.includes('Request review'))`, 'the transition button');
  await page.evaluate(`Array.from(document.querySelectorAll('button')).find(e => e.textContent.includes('Request review')).setAttribute('data-press', 'now')`);
  await page.click('[data-press="now"]');
  await page.wait('!!document.querySelector("#issue-wip-reason")', 'the reason dialog');
  await see(page, 'In review is at its limit of 5. Move anyway?');
  await page.text('#issue-wip-reason', 'Customer escalation');
  await page.click('#issue-wip-submit');
  await page.wait(`(async () => (await (await fetch('/api/issues/${second.id}')).json()).status === 'review')()`, 'the override saved');
  assert.equal(await statusOf(ivar, second.id), 'review');
  assert.deepEqual(problems(page, refusals), []);
});

test('JE6 lanes: the lanes add up to the columns, a card moves in its lane, and the full column still refuses', { timeout: 300000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mia);
  const before = await boardOf(cookie, '&lanes=assignee');
  for (const [i, col] of before.columns.entries()) assert.equal(before.lanes.reduce((n, lane) => n + lane.columns[i].count, 0), col.count, col.key);
  const mine = before.lanes[0];
  assert.equal(mine.name, 'Mia Dahl');

  await openBoard(people.mia);
  await page.click('#board-lanes-choice-option-1');
  await page.wait(`!!document.querySelector('[id^="board-${mine.key}-move-"]')`, 'the cards of my lane');
  const heads = await page.evaluate(`Array.from(document.querySelectorAll('[id^="board-lanes"] h2, h2')).map(h => h.innerText.replace(/\\s+/g, ' ')).filter(Boolean)`);
  for (const lane of before.lanes) {
    const name = { none: 'Unassigned', others: 'Others' }[lane.key] ?? lane.name;
    assert.ok(heads.some(h => h.includes(name) && h.includes(String(lane.count))), `${name} ${lane.count} in ${heads}`);
  }

  // A move inside the lane is saved; then the move into the full In review is refused by the server.
  const laneCards = (board, key) => board.lanes[0].columns.find(c => c.key === key).items.filter(i => i.type !== 'epic');
  const pick = async (card, stage) => {
    await page.click(`#board-${mine.key}-move-${card.id}`);
    await page.wait('!!document.querySelector("select")', 'the destination list');
    await page.evaluate(`(() => {
      const select = Array.from(document.querySelectorAll('select')).find(s => Array.from(s.options).some(o => o.textContent.startsWith(${JSON.stringify(stage)})));
      select.value = Array.from(select.options).find(o => o.textContent.startsWith(${JSON.stringify(stage)})).value;
      select.dispatchEvent(new Event('input', { bubbles: true }));
      select.dispatchEvent(new Event('change', { bubbles: true }));
    })()`);
    await page.click('button', 'Move here');
  };
  const [card] = laneCards(before, 'in_progress').length ? laneCards(before, 'in_progress') : [];
  assert.ok(card, 'Mia has a card in progress');
  await pick(card, 'To do');
  await page.wait(`(async () => (await (await fetch('/api/issues/${card.id}')).json()).status === 'todo')()`, 'the move saved');
  await page.wait(`document.activeElement && document.activeElement.id === 'board-${mine.key}-move-${card.id}'`, 'focus back on the card in its lane');
  await pick(card, 'In progress');
  await page.wait(`(async () => (await (await fetch('/api/issues/${card.id}')).json()).status === 'in_progress')()`, 'the move back');

  // Fill In review to its limit, then try from the lane.
  const lead = await apiSignIn(server.url, people.ivar);
  for (let left = 10; left > 0; left--) {
    const now = await boardOf(cookie);
    const review = now.columns.find(c => c.key === 'review');
    if (review.count >= review.limit) break;
    const other = now.columns.find(c => c.key === 'in_progress').items.find(i => i.id !== card.id && i.type !== 'epic');
    assert.equal((await api(server.url, lead, 'POST', '/api/board/move', { issue: other.id, version: other.version, status: 'review' })).status, 200);
  }
  await page.wait(`!document.querySelector('[aria-busy=true]')`, 'the board at rest');
  await pick(card, 'In review');
  await see(page, 'In review');
  await page.wait(`Array.from(document.querySelectorAll('[role=status], [role=alert]')).some(e => /limit|full|at most/i.test(e.innerText))`, 'the refusal of the server');
  assert.equal(await statusOf(cookie, card.id), 'in_progress');
  await page.wait(`!!document.querySelector('#board-${mine.key}-move-${card.id}')`, 'the card back in its lane');
  assert.deepEqual(problems(page, refusals), []);
});
