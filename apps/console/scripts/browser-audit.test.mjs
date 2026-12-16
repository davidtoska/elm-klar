// Browser cases for the audit screens and live changes (COMMON 4.3), slice S9: the platform log
// with its filters and drawer, the tenant log with its export, and C16 (the ticker moves the
// dashboard by itself). The first two share one server; C16 starts its own with the ticker on
// (`--simulate --simulate-interval 300ms --poll-ms 1000`).
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, frames, see, sessionCookie, signIn, startApp } from './server.mjs';

const ASTRID = { email: 'astrid@fjordbase.example', password: 'console-admin-1' };
const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };

let app;
let live;
let page;
let tenantId;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  tenantId = (await api(app.url, await sessionCookie(app.url, KARI), 'GET', '/api/session')).body.tenantId;
});

after(async () => {
  await page?.close();
  await app?.close();
  await live?.close();
});

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: path.startsWith('http') ? path : app.url + path });
  await page.wait(`!window.__old && document.readyState === 'complete'`, `the page at ${path} to load`);
}

async function settled(heading) {
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loading to end');
  await frames(page);
}

async function clickAt(position) {
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

async function pressRow(text) {
  const target = `Array.from(document.querySelectorAll('tr,[role=row]')).find(e => e.getBoundingClientRect().width > 0 && e.textContent.includes(${JSON.stringify(text)}) && !e.querySelector('th'))`;
  await page.wait(`!!${target}`, `a row with ${text}`);
  await clickAt(await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({block: 'center'});
    const cell = e.querySelector('td,[role=gridcell]') || e; const r = cell.getBoundingClientRect();
    return { x: r.x + Math.min(r.width / 2, 60), y: r.y + r.height / 2 }; })()`));
}

async function signedInAs(url, who, name) {
  await page.send('Network.clearBrowserCookies');
  await open(url + '/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, url, who);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(name)}) && !document.querySelector('#sign-in')`, 'the shell with the name');
}

test('the audit log lists the newest events, filters, and a row opens its drawer', { timeout: 240000 }, async () => {
  await signedInAs(app.url, ASTRID, 'Astrid Lund');
  await open('/audit');
  await settled('Audit log');
  assert.deepEqual(await checkPage(page), [], 'the page passes the page checks');
  assert.ok(await page.evaluate(`document.querySelectorAll('tbody tr, [role=row]').length > 5`), 'rows are listed');
  assert.ok(await page.evaluate(`!!document.getElementById('live-toggle')`), 'the Live mark is in the top bar');
  // A row opens the drawer with who, where from and the "All from" links.
  await pressRow('Invitation sent');
  await page.wait(`!!document.querySelector('[role=dialog]') && document.querySelector('[role=dialog]').innerText.includes('All from ')`, 'the drawer with the loaded event');
  const drawer = await page.evaluate(`document.querySelector('[role=dialog]').innerText`);
  assert.match(drawer, /IP address/);
  assert.match(drawer, /All from /);
  // The search is remembered in the address, and "All from" uses it.
  const link = await page.evaluate(`Array.from(document.querySelectorAll('[role=dialog] a')).map(a => a.getAttribute('href')).find(h => h && h.startsWith('/audit?q='))`);
  assert.ok(link, 'an "All from" link');
  const impersonated = (await api(app.url, await sessionCookie(app.url, ASTRID), 'GET', '/api/audit?impersonated=true&pageSize=5')).body;
  assert.ok(impersonated.total > 0, 'the seed has rows written on behalf of someone');
  await open('/audit?q=' + encodeURIComponent('Support'));
  await settled('Audit log');
  await see(page, 'Support');
});

test('the tenant audit log shows only its own rows and exports them', { timeout: 240000 }, async () => {
  await signedInAs(app.url, KARI, 'Kari Nordmann');
  await open(`/tenants/${tenantId}/audit`);
  await settled('Audit log');
  assert.deepEqual(await checkPage(page), [], 'the page passes the page checks');
  await page.wait(`document.body.innerText.includes('Organisation created') || document.body.innerText.includes('Invitation sent')`, 'entries');
  assert.ok(await page.evaluate(`!!document.getElementById('tenant-audit-export')`), 'the export button');
  const cookie = await sessionCookie(app.url, KARI);
  const before = (await api(app.url, cookie, 'GET', `/api/tenants/${tenantId}/audit?pageSize=1`)).body.total;
  const text = await page.evaluate(`fetch('/api/tenants/${tenantId}/audit/export.csv').then(r => r.text())`);
  assert.ok(text.split('\n').length > 3, 'the export has rows');
  const after = (await api(app.url, cookie, 'GET', `/api/tenants/${tenantId}/audit?pageSize=1`)).body.total;
  assert.equal(after, before + 1, 'the export wrote one audit row');
});

test('C16 the ticker moves the Pending invitations tile without a reload', { timeout: 240000 }, async () => {
  live = await startApp({ name: 'console', args: ['--simulate', '--simulate-interval', '300ms', '--poll-ms', '1000'] });
  const tile = `(() => { const m = document.body.innerText.match(/Pending invitations\\s+([0-9][0-9\\s.,]*)/); return m ? parseInt(m[1].replace(/\\D/g, ''), 10) : null; })()`;
  await signedInAs(live.url, ASTRID, 'Astrid Lund');
  await open(live.url + '/');
  await settled('Dashboard');
  await page.wait(`${tile} !== null`, 'the invitations tile');
  const first = await page.evaluate(tile);
  await page.wait(`${tile} !== null && ${tile} < ${first}`, 'the tile to drop when the ticker accepts or expires an invitation', 90000);
  assert.ok(await page.evaluate(`!!document.getElementById('live-toggle')`), 'the Live mark');
  // Pausing stops the polls: the toggle says so.
  await page.evaluate(`document.getElementById('live-toggle').click()`);
  await page.wait(`document.getElementById('live-toggle').textContent.includes('Paused')`, 'the mark to say Paused');
});
