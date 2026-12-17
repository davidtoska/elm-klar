// Browser cases for the rollouts board (COMMON 4.3), slice E4: JE4 move a card one stage and it is
// saved; a second move is refused with the soak text; a skip is not sent. Then the drawer with the
// health numbers, and pause and resume. One server and one browser for the file, on port 0.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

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
  await see(page, 'has not soaked long enough');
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
