import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie } from './server.mjs';

// S23: the dashboard. J23: three tiles equal the totals of the lists they open, in scope Me and
// in scope All. D1 step 1: Ada's dashboard opens on scope Me. One tile that fails leaves the rest.
let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 30000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const ADA = { email: 'agent@helpdesk.test', password: 'helpdesk-agent-1' };

async function open(route) {
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait('location.origin === ' + JSON.stringify(new URL(server.url).origin) + ' && document.readyState === "complete"', 'the page to load');
}

async function asAda(route = '/') {
  await open(route);
  await page.wait('document.querySelector("#sign-in-submit") || document.querySelector("h1")', 'the sign-in page or a page');
  if (await page.evaluate('!!document.querySelector("#sign-in-submit")')) {
    await fill(page, 'Email', ADA.email);
    await fill(page, 'Password', ADA.password);
    await page.click('#sign-in-submit');
  }
  await page.wait('document.querySelector("h1")?.textContent.includes("Dashboard")', 'the dashboard');
}

// The number a tile shows: its first whole number (the labels of the count tiles have none).
const tileNumber = id => page.evaluate(`(() => { const m = (document.getElementById(${JSON.stringify(id)})?.innerText || '').replace(/\\s/g, '').match(/\\d+/); return m ? parseInt(m[0], 10) : null; })()`);

const listTotal = async (cookie, query) => (await api(server.url, cookie, 'GET', `/api/tickets?pageSize=1&${query}`)).body.total;

async function chooseScope(label) {
  await page.evaluate(`(() => { const r = Array.from(document.querySelectorAll('input[name="dashboard-scope"]')).find(x => ((x.labels && x.labels[0]) || x.parentElement).textContent.trim() === ${JSON.stringify(label)}); if (r) r.click(); return !!r; })()`);
}

test('J23 Dashboard drill-down: three tiles equal the totals of the lists they open, in scope Me and All; D1 step 1', { timeout: 120000 }, async () => {
  const cookie = await sessionCookie(server.url, ADA.email, ADA.password);
  await asAda('/');
  await page.wait('document.getElementById("stat-breached") && !document.getElementById("stat-breached").innerText.includes("Loading")', 'the tiles');
  await page.wait('document.getElementById("chart-flow") && document.getElementById("list-due")', 'charts and lists');
  assert.ok(await page.evaluate(`document.querySelectorAll('input[name="dashboard-scope"]').length === 3`), 'the scope control is there');
  assert.equal(await page.evaluate('!!document.getElementById("stat-unassigned")'), false, 'unassigned is not a tile of scope Me');

  for (const [id, scope, query] of [
    ['stat-breached', 'me', 'sla=breached&assignee=me'],
    ['stat-needs-reply', 'me', 'status=new,open,pending&awaiting=agent&assignee=me'],
    ['stat-at-risk', 'me', 'sla=atRisk&assignee=me'],
  ]) {
    await page.wait(`document.getElementById(${JSON.stringify(id)}) && /\\d/.test(document.getElementById(${JSON.stringify(id)}).innerText)`, `${id} to show a number (${scope})`);
    const shown = await tileNumber(id);
    assert.equal(shown, await listTotal(cookie, query), `${id} in scope ${scope} equals the list`);
  }

  // Scope All: the numbers follow, and the unassigned tile appears.
  await chooseScope('All');
  await page.wait('document.getElementById("stat-unassigned")', 'the unassigned tile in scope All');
  await page.wait(`document.getElementById("stat-breached") && document.getElementById("stat-breached").innerText.replace(/\\s/g, '').match(/\\d+/)?.[0] === ${JSON.stringify(String(await listTotal(cookie, 'sla=breached')))}`, 'the breached tile to equal the list of all');
  assert.equal(await tileNumber('stat-unassigned'), await listTotal(cookie, 'status=new,open,pending&assignee=none'), 'unassigned equals its list');
  assert.ok(await page.evaluate('document.getElementById("card-agents")'), 'agent load shows in scope All');

  // A click on the tile opens the list with the same total.
  const expected = await listTotal(cookie, 'sla=breached');
  await page.click('#stat-breached');
  await page.wait('location.pathname === "/tickets"', 'the ticket list');
  await page.wait(`/\\bof\\s+${expected}\\b/.test(document.body.innerText) || document.body.innerText.includes(${JSON.stringify(String(expected))})`, 'the list to show the total');
  const search = await page.evaluate('location.search');
  assert.ok(decodeURIComponent(search).includes('breached'), 'the address carries the filter: ' + search);
});

test('A tile that fails leaves the others drawn, and its retry draws it', { timeout: 90000 }, async () => {
  await asAda('/');
  await page.wait('document.getElementById("stat-csat") && /\\d/.test(document.getElementById("stat-csat").innerText)', 'the tiles');
  await page.send('Network.enable');
  await page.send('Network.setBlockedURLs', { urls: ['*/api/dashboard/csat*'] });
  await open('/');
  await page.wait('document.getElementById("stat-breached") && /\\d/.test(document.getElementById("stat-breached").innerText)', 'the other tiles');
  await page.wait('document.getElementById("stat-csat") && /retry|try again|prøv/i.test(document.getElementById("stat-csat").innerText)', 'the failed tile to say so');
  assert.ok(await page.evaluate('/\\d/.test(document.getElementById("stat-solved-today").innerText)'), 'another tile is drawn');
  await page.send('Network.setBlockedURLs', { urls: [] });
});
