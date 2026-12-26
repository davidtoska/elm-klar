// Browser cases for the rollouts board (COMMON 4.3), slice E4: JE4 move a card one stage and it is
// saved; a second move is refused with the soak text; a skip is not sent. Then the drawer with the
// health numbers, and pause and resume. One server and one browser for the file, on port 0.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';
import { driver } from './drive.mjs';

const ASTRID = { email: 'astrid@fjordbase.example', password: 'console-admin-1' };

let app;
let page;
let cookie;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  cookie = await sessionCookie(app.url, ASTRID);
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.wait(`!window.__old && document.readyState === 'complete'`, `the page at ${path} to load`);
}

async function settled(heading) {
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loading to end');
  await frames(page);
}

// Pick the card up, move it `steps` stages to the right and confirm.
async function move(id, steps) {
  await page.click(`#rollouts-board-move-${id}`);
  for (let i = 0; i < steps; i++) await page.key('ArrowRight');
  await page.key('Enter');
  await frames(page);
}

const card = async (id) => (await api(app.url, cookie, 'GET', `/api/rollouts/${id}`)).body.rollout;

test('JE4 move a card one stage, a second move is refused, a skip is not sent', { timeout: 240000 }, async () => {
  const created = await api(app.url, cookie, 'POST', '/api/rollouts', { flagKey: 'new-export-pipeline', env: 'production', variation: 'on' });
  assert.equal(created.status, 201);
  const id = created.body.rollout.id;
  await open('/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, ASTRID);
  await page.wait(`document.body.innerText.includes('Astrid Lund') && !document.querySelector('#sign-in')`, 'the shell');
  await open('/rollouts');
  await settled('Rollouts');
  assert.deepEqual(await checkPage(page), [], 'the board passes the page checks');
  // one stage: Draft to 1 %
  await move(id, 1);
  await see(page, 'Saved 1 card');
  assert.equal((await card(id)).percent, 1);
  assert.equal((await card(id)).status, 'running');
  // the next stage comes too early: the server's text, the card goes back
  const version = (await card(id)).version;
  await move(id, 1);
  await see(page, 'The rollout has not been at this stage long enough. It can move on at');
  assert.doesNotMatch(await page.evaluate('document.body.innerText'), / UTC/, 'the time is in the zone of the page (console-1-18)');
  assert.equal((await card(id)).percent, 1, 'the refused move changed nothing');
  // a skip is not sent
  await move(id, 2);
  await see(page, 'A rollout moves one stage at a time');
  const after = await card(id);
  assert.equal(after.percent, 1);
  assert.equal(after.version, version, 'nothing was sent for the skip');
  assert.deepEqual(problems(page, /409|Failed to load resource/), []);
});

test('The drawer shows the health, and a rollout is paused and resumed', { timeout: 240000 }, async () => {
  const list = (await api(app.url, cookie, 'GET', '/api/rollouts')).body.items;
  const running = list.find((r) => r.flagKey === 'new-export-pipeline' && r.status === 'running') || list.find((r) => r.status === 'running');
  await open('/rollouts');
  await settled('Rollouts');
  await page.click(`#rollouts-board-move-${running.id}`);
  await page.key('Escape');
  await page.evaluate(`document.querySelector('#rollouts-board-move-${running.id}').closest('li,article,div').querySelector('.klar-kanban__title').click()`);
  await see(page, 'Health, last 24 hours');
  await see(page, 'API errors');
  assert.deepEqual(await checkPage(page), [], 'the drawer passes the page checks');
  await page.click('#rollout-pause');
  await page.wait(`(Array.from(document.querySelectorAll('button')).some(b => b.id === 'rollout-resume'))`, 'the resume button');
  assert.equal((await card(running.id)).status, 'paused');
  await page.click('#rollout-resume');
  await page.wait(`!!document.querySelector('#rollout-pause')`, 'the pause button again');
  assert.equal((await card(running.id)).status, 'running');
});

const go = driver(() => ({ page, app }));

test('console-g1-3 on a rollout: someone else moved it first, the drawer and the board show it as it is and the next step goes through', { timeout: 240000 }, async () => {
  const running = (await api(app.url, cookie, 'GET', '/api/rollouts')).body.items.find((r) => r.status === 'running');
  await open('/rollouts');
  await settled('Rollouts');
  await go.id(`rollouts-board-title-${running.id}`);
  await see(page, 'Health, last 24 hours');
  assert.equal((await api(app.url, cookie, 'POST', `/api/rollouts/${running.id}/pause`, {})).status, 200);
  await go.id('rollout-pause');
  await see(page, 'Someone else changed this rollout. It is now shown as it is saved.');
  await go.id('rollout-resume');
  await page.wait(`!!document.getElementById('rollout-pause')`, 'the pause button again');
  assert.equal((await card(running.id)).status, 'running');
  // the same on the board: the card stands where the server has it, and the reason is above
  await go.id('rollout-close');
  await go.noDialog();
  assert.equal((await api(app.url, cookie, 'POST', `/api/rollouts/${running.id}/pause`, {})).status, 200);
  await move(running.id, 1);
  await page.wait(`document.getElementById('rollouts-notice')?.innerText.includes('Someone else changed this rollout.')`, 'the reason above the board');
  assert.equal((await api(app.url, cookie, 'POST', `/api/rollouts/${running.id}/resume`, {})).status, 200);
});

test('console-g2-2: a refused step puts the focus on the button for the way on, never on Roll back', { timeout: 240000 }, async () => {
  const running = (await api(app.url, cookie, 'GET', '/api/rollouts')).body.items.find((r) => r.status === 'running' && r.stage < r.stages.length - 1);
  const enter = async (id) => {
    await page.wait(`!!document.getElementById('${id}')`, id);
    await page.evaluate(`document.getElementById('${id}').focus()`);
    await page.key('Enter');
  };
  await open('/rollouts');
  await settled('Rollouts');
  await go.id(`rollouts-board-title-${running.id}`);
  await see(page, 'Health, last 24 hours');
  assert.equal((await api(app.url, cookie, 'POST', `/api/rollouts/${running.id}/pause`, {})).status, 200);
  await enter('rollout-advance');
  await page.wait(`document.activeElement.id === 'rollout-resume'`, 'the focus on Resume');
  await page.key('Enter');
  await page.wait(`document.activeElement.id === 'rollout-pause'`, 'the focus on Pause');
  assert.equal((await card(running.id)).status, 'running', 'a second Enter goes on');
  // the question about a roll back goes when someone else has rolled it back
  await enter('rollout-rollback');
  await page.wait(`document.activeElement.id === 'rollout-rollback-dialog-cancel'`, 'the question');
  assert.equal((await api(app.url, cookie, 'POST', `/api/rollouts/${running.id}/rollback`, {})).status, 200);
  await enter('rollout-rollback-dialog-confirm');
  await see(page, 'Someone else changed this rollout.');
  await page.wait(`!document.getElementById('rollout-rollback-dialog-confirm') && !document.getElementById('rollout-rollback')`, 'the question gone');
  await go.id('rollout-close');
  await go.noDialog();
});

test('console-1-8, 1-10: a role that may not move rollouts gets no active move button, and the drawer shows the stage', { timeout: 240000 }, async () => {
  const running = (await api(app.url, cookie, 'GET', '/api/rollouts')).body.items.find((r) => r.status === 'running' && r.percent >= 10);
  await go.as('ingrid');
  await go.open('/rollouts');
  await see(page, 'Your role can see the rollouts but not move them.');
  assert.equal(await page.evaluate(`Array.from(document.querySelectorAll('[id^=rollouts-board-move-]')).every(b => b.disabled || b.getAttribute('aria-disabled') === 'true')`), true, 'every move button is disabled');
  await go.clickOn(`Array.from(document.querySelectorAll('.klar-kanban__title')).find(e => e.closest('li,article,div').querySelector('#rollouts-board-move-${running.id}') || e.closest('[id*="${running.id}"]')) || document.querySelector('.klar-kanban__title')`, 'a card');
  await see(page, 'Health, last 24 hours');
  const shown = await page.evaluate(`(() => { const p = document.querySelector('[role=dialog] [role=progressbar]'); return { now: Number(p.getAttribute('aria-valuenow')), text: p.getAttribute('aria-valuetext') }; })()`);
  assert.equal(`${shown.now} %`, shown.text, 'the bar is as full as its text says');
  const facts = await go.dialog();
  assert.match(facts, /Shortest time at each stage\s+\d+ hours?/, facts);
  assert.doesNotMatch(facts, /flag\.write/);
});
