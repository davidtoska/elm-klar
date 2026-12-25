// Tracker browser cases for Home and the velocity report (S23): J14 numbers agree.
// One server and one browser for the file.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, problems } from './server.mjs';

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

const expectedRefusals = /status of 40[13]|Failed to load resource|ERR_BLOCKED_BY_CLIENT/;
const summaryText = `(() => { const m = document.body.innerText.match(/(\\d[\\d\\s]*) issues?, (\\d+) points?/); return m ? Number(m[1].replace(/\\s/g, '')) : null; })()`;
const tileNumber = id => `(() => { const e = document.getElementById(${JSON.stringify(id)}); const m = e && e.innerText.match(/\\d+/); return m ? Number(m[0]) : null; })()`;
const tiles = ['tile-mine', 'tile-due', 'tile-blocked', 'tile-untriaged'];

async function ready() {
  await page.wait('!!document.querySelector("h1")', 'a heading');
  for (const id of tiles) await page.wait(`${tileNumber(id)} !== null`, `the number of ${id}`);
}

test('J14 numbers agree: each tile equals the total of the list it opens, and Home is the landing page', { timeout: 300000 }, async () => {
  await signIn(page, server.url, people.mia);
  await goto(page, server.url + '/');
  await ready();
  assert.equal(await page.evaluate('location.pathname'), '/', 'Mia lands on Home');
  await see(page, 'Assigned to me');
  for (const id of tiles) {
    const number = await page.evaluate(tileNumber(id));
    const href = await page.evaluate(`document.getElementById(${JSON.stringify(id)}).closest('a, [href]')?.getAttribute('href') || document.getElementById(${JSON.stringify(id)}).querySelector('a')?.getAttribute('href')`);
    assert.ok(href && href.startsWith('/issues?rule='), `${id} links to a list: ${href}`);
    await goto(page, server.url + href);
    await page.wait('!!document.querySelector("h1")', 'a heading');
    await page.wait('!document.querySelector("[aria-busy=true]")', 'the list to finish loading');
    await page.wait(`${summaryText} === ${number}`, `the list behind ${id} to total ${number}`);
    await goto(page, server.url + '/');
    await ready();
  }
  // The assigned list has the first rows of the "mine" tile.
  const cookie = await apiSignIn(server.url, people.mia);
  const mine = (await api(server.url, cookie, 'GET', '/api/dashboard/mine')).body;
  assert.equal(await page.evaluate(tileNumber('tile-mine')), mine.total);
  // The rows and the burndown come from their own requests: wait for them, never read them at once.
  await page.wait(`document.querySelectorAll("[id^=home-issue-]").length === ${Math.min(8, mine.total)}`, 'the assigned rows');
  // Mia's current project is WEB: its burndown card is drawn while it loads and stays once the sprint arrives.
  await page.wait('(() => { const c = document.getElementById("home-burndown"); return !!c && c.innerText.includes("WEB"); })()', 'the burndown card with its sprint caption');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('J14 one tile that fails shows its own retry while the others stay', { timeout: 300000 }, async () => {
  await signIn(page, server.url, people.mia);
  await page.send('Network.enable');
  await page.send('Network.setBlockedURLs', { urls: ['*/api/dashboard/blocked*'] });
  await goto(page, server.url + '/');
  await page.wait(`!!document.getElementById('tile-blocked') && /Try again|try again/i.test(document.getElementById('tile-blocked').innerText)`, 'the retry of the blocked tile');
  for (const id of ['tile-mine', 'tile-due', 'tile-untriaged']) await page.wait(`${tileNumber(id)} !== null`, `the number of ${id}`);
  await page.send('Network.setBlockedURLs', { urls: [] });
  await page.evaluate(`Array.from(document.getElementById('tile-blocked').querySelectorAll('button')).find(b => /try again/i.test(b.textContent)).setAttribute('data-retry', 'now')`);
  await page.click('[data-retry="now"]');
  await page.wait(`${tileNumber('tile-blocked')} !== null`, 'the blocked tile to load after its retry');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('J14 a project without a sprint draws no sprint card', { timeout: 300000 }, async () => {
  const admin = await apiSignIn(server.url, people.ada);
  const mia = await apiSignIn(server.url, people.mia);
  const active = new Set((await api(server.url, admin, 'GET', '/api/sprints?state=active&pageSize=100')).body.items.map(s => s.projectKey));
  const projects = (await api(server.url, admin, 'GET', '/api/projects')).body.items.filter(p => !p.archived);
  const bare = projects.find(p => !active.has(p.key));
  assert.ok(bare, 'the seed has a project without an active sprint');
  const put = await api(server.url, mia, 'PUT', '/api/session/project', { project: bare.key });
  assert.equal(put.status, 200);
  await signIn(page, server.url, people.mia);
  await goto(page, server.url + '/');
  await ready();
  await see(page, 'Created and closed');
  // The card is drawn while its request is on the way and goes when the answer says "no sprint".
  await page.wait('!document.getElementById("home-burndown")', 'the sprint card to go');
  assert.equal(await page.evaluate('!!document.getElementById("home-burndown")'), false, 'no sprint card');
  await api(server.url, mia, 'PUT', '/api/session/project', { project: 'WEB' });
});

test('J14 the velocity chart equals the table beside it, and the lead sees My projects', { timeout: 300000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.ivar);
  await goto(page, server.url + '/');
  await ready();
  await see(page, 'My projects');
  await goto(page, server.url + '/reports/velocity');
  await page.wait('!!document.querySelector("h1")', 'a heading');
  const tables = `(() => Array.from(document.querySelectorAll('table')).map(t => ({
    label: t.getAttribute('aria-label') || '',
    head: Array.from(t.querySelectorAll('thead th')).map(c => c.innerText.trim()),
    rows: Array.from(t.querySelectorAll('tbody tr')).map(r => Array.from(r.querySelectorAll('th, td')).map(c => c.innerText.trim()))
  })))()`;
  await page.wait(`${tables}.some(t => t.label === 'Velocity per sprint' && t.rows.length > 0)`, 'the rows of the velocity table');
  const found = await page.evaluate(tables);
  const table = found.find(t => t.label === 'Velocity per sprint');
  const chart = found.find(t => t.head.includes('Committed') && t.head.includes('Completed') && t !== table);
  assert.ok(chart, 'the chart has its data table: ' + JSON.stringify(found.map(t => t.head)));
  const column = (t, name) => t.rows.map(r => r[t.head.indexOf(name)]);
  const clean = text => text.replace(/\s/g, '');
  const nameCol = table.head.findIndex(h => /Sprint/.test(h));
  assert.deepEqual(table.rows.map(r => r[nameCol]), chart.rows.map(r => r[0]), 'the same sprints');
  assert.deepEqual(table.rows.map(r => clean(r[table.head.indexOf('Completed')])), column(chart, 'Completed').map(clean), 'the completed points');
  assert.deepEqual(table.rows.map(r => clean(r[table.head.indexOf('Committed')])), column(chart, 'Committed').map(clean), 'the committed points');
  assert.deepEqual(problems(page, expectedRefusals), []);
});

test('the keyboard stays in the inbox when an item is read or dismissed (tracker-f1-3)', { timeout: 300000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.ivar);
  await goto(page, server.url + '/inbox');
  for (const name of ['Mark as read', 'Dismiss']) {
    const buttons = `Array.from(document.querySelectorAll('#inbox-list button')).filter(e => e.textContent.trim() === '${name}')`;
    await page.wait(`${buttons}.length > 0`, name);
    const before = await page.evaluate(`${buttons}.length`);
    await page.evaluate(`${buttons}[0].focus()`);
    await page.key('Enter');
    await page.wait(`${buttons}.length < ${before} && document.activeElement.id === 'inbox-list'`, `the focus in the list after ${name}`);
  }
});
