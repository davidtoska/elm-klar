// Browser cases for the shell's services (COMMON 4.3), slice S10: K1 keys only (Ctrl+K lands on an
// organisation by its number, `g t`, `e`, `?`), C14 narrow, the bell and its unread count, the
// Search page and a member's scope, and N1 (Norwegian + dark + compact). One server with a one
// second changes poll; every wait is for text the server or the app wrote.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, byRole, checkPage, fill, frames, see, sessionCookie, signIn, startApp } from './server.mjs';

const ASTRID = { email: 'astrid@fjordbase.example', password: 'console-admin-1' };
const INGRID = { email: 'ingrid@fjordbase.example', password: 'console-support-1' };
const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };
const MARTE = { email: 'marte@fjordbase.example', password: 'console-engineer-1' };

let app;
let page;
let astrid;
let nordlys;
let vestkyst;

before(async () => {
  app = await startApp({ name: 'console', args: ['--poll-ms', '1000'] });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  astrid = await sessionCookie(app.url, ASTRID);
  nordlys = (await api(app.url, astrid, 'GET', '/api/tenants?q=nordlys')).body.items[0];
  vestkyst = (await api(app.url, astrid, 'GET', '/api/tenants?q=vestkyst')).body.items[0];
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function settled(heading) {
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loading to end');
  await frames(page);
}

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.wait(`!window.__old && document.readyState === 'complete'`, `the page at ${path} to load`);
}

async function press(text) {
  const target = `Array.from(document.querySelectorAll('button,a,[role=radio],[role=menuitem],label')).find(e => e.getBoundingClientRect().width > 0 && e.textContent.includes(${JSON.stringify(text)}))`;
  await page.wait(`!!${target}`, `button with ${text}`);
  const position = await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

async function clickId(id) {
  await page.wait(`!!document.getElementById(${JSON.stringify(id)})`, `#${id}`);
  const position = await page.evaluate(`(() => { const r = document.getElementById(${JSON.stringify(id)}).getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

async function pressRow(text) {
  const target = `Array.from(document.querySelectorAll('tr,[role=row]')).find(e => e.getBoundingClientRect().width > 0 && e.textContent.includes(${JSON.stringify(text)}) && !e.querySelector('th'))`;
  await page.wait(`!!${target}`, `a row with ${text}`);
  const position = await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({block: 'center'});
    const cell = e.querySelector('td,[role=gridcell]') || e; const r = cell.getBoundingClientRect();
    return { x: r.x + Math.min(r.width / 2, 60), y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

async function pressCell(text) {
  const target = `Array.from(document.querySelectorAll('td,[role=gridcell]')).find(e => e.getBoundingClientRect().width > 0 && e.textContent.includes(${JSON.stringify(text)}))`;
  await page.wait(`!!${target}`, `a cell with ${text}`);
  const position = await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + Math.min(r.width / 2, 60), y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

async function signedInAs(who, name) {
  await page.send('Network.clearBrowserCookies');
  await open('/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, who);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(name)}) && !document.querySelector('#sign-in')`, 'the shell with the name');
}

const DIALOG = `document.querySelector('[role=dialog]')`;

test('K1 keys only: g t, open a tenant, e, change a field, save; Ctrl+K and a pasted number; ? and Escape', { timeout: 240000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await settled('Dashboard');
  // Focus on nothing (the body), then a key sequence changes the page: the shell puts focus on
  // the new page's content, so a keyboard or screen reader user is in the page, not before it.
  await page.evaluate(`document.activeElement && document.activeElement.blur()`);
  await page.key('g');
  await page.key('t');
  await page.wait(`location.pathname === '/tenants'`, 'g t to open the tenants');
  await settled('Tenants');
  await page.wait(`(() => { const a = document.activeElement; const h = document.querySelector('h1');
    return !!a && a !== document.body && !!h && (a.contains(h) || a.closest('main') !== null); })()`, 'focus on the new page content after g t');
  await page.evaluate(`document.querySelector('input[type=search], input[id$="-search"]').focus()`);
  await page.send('Input.insertText', { text: 'nordlys' });
  await see(page, 'Nordlys Energi AS');
  await pressCell('Nordlys Energi AS');
  await page.wait(`location.pathname === '/tenants/${nordlys.id}'`, 'the overview');
  await settled('Nordlys Energi AS');
  await page.evaluate(`document.activeElement && document.activeElement.blur()`);
  await page.key('e');
  await page.wait(`location.pathname === '/tenants/${nordlys.id}/edit'`, 'e to open the edit form');
  await settled('Edit tenant');
  await fill(page, 'Name', 'Nordlys Energi Keys AS');
  await page.key('Enter');
  await page.wait(`location.pathname === '/tenants/${nordlys.id}'`, 'the overview after the save');
  assert.equal((await api(app.url, astrid, 'GET', `/api/tenants/${nordlys.id}`)).body.name, 'Nordlys Energi Keys AS', 'the keys saved the change');
  // Ctrl+K, a pasted organisation number, one Enter
  const org = (await api(app.url, astrid, 'GET', `/api/tenants/${vestkyst.id}`)).body.orgNumber;
  assert.match(org, /^\d{9}$/, 'the seed gives a nine digit number');
  await page.key('k', 2);
  await page.wait(`!!${DIALOG} && document.activeElement && document.activeElement.tagName === 'INPUT'`, 'the palette with its search box focused');
  await page.send('Input.insertText', { text: org });
  await page.wait(`${DIALOG}.innerText.includes('Vestkyst Logistikk AS')`, 'the exact hit in the palette');
  await page.key('Enter');
  await page.wait(`location.pathname === '/tenants/${vestkyst.id}'`, 'Enter to land on the tenant');
  await settled('Vestkyst Logistikk AS');
  // ? opens the sheet, Escape closes it and focus is back on the page
  await page.evaluate(`document.activeElement && document.activeElement.blur()`);
  await page.key('?');
  await page.wait(`!!${DIALOG} && ${DIALOG}.innerText.toLowerCase().includes('open the command palette')`, 'the shortcut sheet lists the shortcuts');
  assert.ok(await page.evaluate(`${DIALOG}.innerText.includes('Go to the audit log')`), 'the sheet lists the g sequences');
  await page.key('Escape');
  await page.wait(`!${DIALOG}`, 'Escape to close the sheet');
});

// Tab (at most `max` times) until the focused element's text or label starts with `text`, then Enter.
// A table row that opens a record is reached with Tab and then moved along with the arrow keys.
async function tabToAndEnter(text, max = 80) {
  const at = `(() => { const a = document.activeElement; if (!a || a === document.body) return false;
    if (a.closest('tr,[role=row]') && a.closest('tbody,[role=rowgroup]')) return a.closest('tr,[role=row]').textContent.includes(${JSON.stringify(text)});
    const t = ((a.getAttribute('aria-label') || '') + '|' + (a.textContent || '').trim()).split('|');
    return t.some(s => s.trim().startsWith(${JSON.stringify(text)})); })()`;
  const inRows = `(() => { const a = document.activeElement; return !!a && !!a.closest('tbody,[role=rowgroup]') && !!a.closest('tr,[role=row]'); })()`;
  for (let i = 0; i < max && !(await page.evaluate(at)); i++) {
    await page.key((await page.evaluate(inRows)) ? 'ArrowDown' : 'Tab');
  }
  assert.ok(await page.evaluate(at), `Tab reaches "${text}"`);
  await page.key('Enter');
}

const focusInContent = `(() => { const a = document.activeElement; return !!a && a !== document.body; })()`;

async function palette(query) {
  await page.key('k', 2);
  await page.wait(`!!${DIALOG} && document.activeElement && document.activeElement.tagName === 'INPUT'`, 'the palette with its search box focused');
  await page.send('Input.insertText', { text: query });
  await page.wait(`${DIALOG}.innerText.includes(${JSON.stringify(query)})`, `"${query}" in the palette`);
  await page.key('Enter');
  await page.wait(`!${DIALOG}`, 'the palette to close');
}

test('K1 one journey per area with keys alone: audit, reports, flags, a tenant by the palette, a member\'s members, billing, webhooks and keys', { timeout: 240000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await settled('Dashboard');
  // Audit and reports: g a, g r; focus is in the new page each time.
  for (const [keys, path, heading] of [['a', '/audit', 'Audit log'], ['r', '/reports/revenue', 'Revenue report']]) {
    await page.evaluate(`document.activeElement && document.activeElement.blur()`);
    await page.key('g');
    await page.key(keys);
    await page.wait(`location.pathname === '${path}'`, `g ${keys}`);
    await settled(heading);
    await page.wait(focusInContent, `focus in the page after g ${keys}`);
  }
  // Flags: Tab to the side menu's Flags, Enter; Tab to the anchor flag, Enter.
  await tabToAndEnter('Flags');
  await page.wait(`location.pathname === '/flags'`, 'the flags list');
  await settled('Flags');
  await tabToAndEnter('New export pipeline', 150);
  await page.wait(`location.pathname === '/flags/new-export-pipeline'`, 'the flag page');
  await settled('New export pipeline');
  // A tenant by the palette: Enter lands on it.
  await palette('Vestkyst Logistikk AS');
  await page.wait(`location.pathname === '/tenants/${vestkyst.id}'`, 'the tenant from the palette');
  await settled('Vestkyst Logistikk AS');
  // A member's areas: Members and Billing from the side menu by Tab, webhooks and API keys from the palette.
  await signedInAs(KARI, 'Kari Nordmann');
  await tabToAndEnter('Members');
  await page.wait(`location.pathname === '/tenants/${nordlys.id}/members'`, 'Members by keys');
  await settled('Members');
  await tabToAndEnter('Billing');
  await page.wait(`location.pathname === '/tenants/${nordlys.id}/billing'`, 'Billing by keys');
  await settled('Billing');
  for (const [entry, tail] of [['Webhook endpoints', '/webhooks'], ['API keys', '/api-keys']]) {
    await palette(entry);
    await page.wait(`location.pathname.endsWith('${tail}')`, `${entry} from the palette`);
    await page.wait(`!!document.querySelector('h1') && !document.querySelector('[aria-busy="true"]')`, `the ${entry} page`);
    await page.wait(focusInContent, `focus in the page after ${entry}`);
  }
});

test('a sign-out or a switch that does not reach the server says so, and the person is still signed in', { timeout: 240000 }, async () => {
  const signedIn = () => page.evaluate("fetch('/api/session').then(r => r.status)");
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, KARI);
  // the first of each goes to an address the server does not know
  await page.evaluate(`(() => {
    const open = XMLHttpRequest.prototype.open;
    const once = new Set(['DELETE /api/session', 'POST /api/session/switch']);
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { return open.call(this, method, once.delete(method + ' ' + url) ? '/api/nowhere' : url, ...rest); };
  })()`);
  await page.click('button[aria-label="User menu"]');
  await page.wait("[...document.querySelectorAll('[role=menuitem]')].some(e => /Emma/.test(e.innerText))", 'the demo users');
  await page.evaluate("[...document.querySelectorAll('[role=menuitem]')].find(e => /Emma/.test(e.innerText)).click()");
  await see(page, 'Could not switch user');
  await page.click('button[aria-label="User menu"]');
  await page.click('[role=menuitem]', 'Sign out');
  await see(page, 'You may still be signed in');
  assert.equal(await page.evaluate("!!document.querySelector('#sign-in-email')"), false);
  assert.equal(await signedIn(), 200);
  await page.click('button[aria-label="User menu"]');
  await page.click('[role=menuitem]', 'Sign out');
  await page.wait("!!document.querySelector('#sign-in-email')", 'the sign-in page');
  assert.equal(await signedIn(), 401);
});

test('the bell counts unread, shows a support session after the next poll, and marks read', { timeout: 240000 }, async () => {
  await signedInAs(KARI, 'Kari Nordmann');
  const kari = await sessionCookie(app.url, KARI);
  const unread = (await api(app.url, kari, 'GET', '/api/notifications')).body.unread;
  assert.equal(unread, 4);
  const badge = `(document.getElementById('bell-unread') || {}).textContent`;
  await page.wait(`${badge} === '4'`, 'four unread on the bell');
  const ingrid = await sessionCookie(app.url, INGRID);
  const ola = (await api(app.url, kari, 'GET', `/api/tenants/${nordlys.id}/members?q=ola`)).body.items[0];
  const started = await api(app.url, ingrid, 'POST', '/api/impersonations', { tenantId: nordlys.id, memberId: ola.id, reason: 'ticket 4900: browser check of the bell', minutes: 15, mode: 'read' });
  assert.equal(started.status, 201, started.text);
  await page.wait(`${badge} === '5'`, 'five unread after the next poll');
  await clickId('bell');
  await page.wait(`!!${DIALOG} && ${DIALOG}.innerText.includes('Support accessed your organisation') && ${DIALOG}.innerText.includes('ticket 4900')`, 'the new notification in the inbox');
  await press('Mark loaded as read');
  await see(page, '0 unread · 13 loaded');
  assert.equal((await api(app.url, kari, 'GET', '/api/notifications')).body.unread, 0, 'the server holds the read state');
  // The pressed button is disabled now. Klar moves the focus to the drawer a moment later, and an Escape
  // before that reaches nothing (FINDINGS.md, a library matter).
  await page.wait(`document.activeElement.closest('[role=dialog]') !== null`, 'the focus back in the inbox');
  // the oldest notice is dismissed: gone from the inbox and from the server
  const before = (await api(app.url, kari, 'GET', '/api/notifications')).body.items.map((n) => n.id);
  await page.evaluate(`Array.from(${DIALOG}.querySelectorAll('button')).filter(e => /^Dismiss/.test(e.getAttribute('aria-label') || e.textContent.trim())).at(-1).click()`);
  await see(page, '0 unread · 12 loaded');
  assert.deepEqual((await api(app.url, kari, 'GET', '/api/notifications')).body.items.map((n) => n.id), before.slice(0, -1), 'the server dismissed the oldest');
  await page.key('Escape');
  await page.wait(`!${DIALOG}`, 'the inbox to close');
});

test('the Search page and the palette return only what Kari may read; the page passes the checks', { timeout: 240000 }, async () => {
  await signedInAs(KARI, 'Kari Nordmann');
  await open('/search?q=nordlys');
  await settled('Search');
  await see(page, 'Nordlys');
  assert.deepEqual(await checkPage(page), [], 'the Search page passes the page checks');
  await open('/search?q=vestkyst');
  await settled('Search');
  await see(page, 'No results');
  assert.ok(!(await page.evaluate('document.body.innerText')).includes('Vestkyst'), 'no other organisation');
  await page.key('k', 2);
  await page.wait(`!!${DIALOG}`, 'the palette');
  await page.send('Input.insertText', { text: 'vestkyst' });
  await page.wait(`${DIALOG}.innerText.includes('No results')`, 'the palette to say there is nothing');
  assert.ok(!(await page.evaluate(`${DIALOG}.innerText`)).includes('Vestkyst'), 'the palette shows nothing of another organisation');
  await page.key('Escape');
  // the same text as staff finds it
  await signedInAs(ASTRID, 'Astrid Lund');
  await open('/search?q=vestkyst');
  await settled('Search');
  await see(page, 'Vestkyst Logistikk AS');
  // console-g1-5: more hits than the answer holds are not given as a number of hits
  const hits = (await api(app.url, await sessionCookie(app.url, ASTRID), 'GET', '/api/search?q=hansen')).body;
  assert.deepEqual([hits.items.length, hits.more], [8, ['member']]);
  await open('/search?q=hansen');
  await settled('Search');
  assert.match(await page.evaluate(`document.querySelector('main').innerText`), /member \(the first 8\)/i);
});

test('C14 narrow: 390 x 844 has no sideways scroll on five routes, the navigation opens, a form saves', { timeout: 240000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
  try {
    const bad = [];
    for (const [path, heading] of [['/', 'Dashboard'], ['/tenants', 'Tenants'], ['/audit', 'Audit log'], ['/search?q=nordlys', 'Search'], ['/settings/appearance', 'Appearance']]) {
      await open(path);
      await settled(heading);
      const wide = await page.evaluate(`document.documentElement.scrollWidth - document.documentElement.clientWidth`);
      if (wide > 1) bad.push(`${path}: ${wide}px too wide`);
    }
    assert.deepEqual(bad, []);
    const menu = `Array.from(document.querySelectorAll('button')).find(e => e.getBoundingClientRect().width > 0 && /menu|navigation/i.test(e.getAttribute('aria-label') || ''))`;
    await page.wait(`!!${menu}`, 'the navigation button');
    const position = await page.evaluate(`(() => { const r = (${menu}).getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
    await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
    await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
    await page.wait(`!!${byRole('link', 'Tenants')}`, 'the navigation to open with its entries');
    await open(`/tenants/${nordlys.id}/edit`);
    await settled('Edit tenant');
    await fill(page, 'Name', 'Nordlys Energi Narrow AS');
    await page.key('Enter');
    await page.wait(`location.pathname === '/tenants/${nordlys.id}'`, 'the overview after the narrow save');
    assert.equal((await api(app.url, astrid, 'GET', `/api/tenants/${nordlys.id}`)).body.name, 'Nordlys Energi Narrow AS');
  } finally {
    await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
  }
});

test('N1 Norwegian, dark and compact: the shell services follow the person', { timeout: 240000 }, async () => {
  const kari = await sessionCookie(app.url, KARI);
  const set = (body) => api(app.url, kari, 'PUT', '/api/preferences', body);
  try {
    await set({ locale: 'nb', mode: 'dark', density: 'compact' });
    await signedInAs(KARI, 'Kari Nordmann');
    await open('/search?q=nordlys');
    await settled('Søk');
    assert.deepEqual(await checkPage(page), [], 'the Norwegian Search page passes the page checks');
    const dark = `(() => { let e = document.elementFromPoint(innerWidth - 40, innerHeight / 2);
      while (e) { const c = getComputedStyle(e).backgroundColor.match(/[\\d.]+/g).map(Number);
        if ((c[3] ?? 1) > 0) return (c[0] + c[1] + c[2]) / 3 < 100; e = e.parentElement; } return false; })()`;
    await page.wait(dark, 'a dark page background');
    await page.key('k', 2);
    await page.wait(`!!${DIALOG} && ${DIALOG}.innerText.toLowerCase().includes('gå til')`, 'the palette in Norwegian');
    await page.key('Escape');
    await page.wait(`!${DIALOG}`, 'the palette to close');
    await clickId('bell');
    await page.wait(`!!${DIALOG} && ${DIALOG}.innerText.includes('Support har åpnet organisasjonen din')`, 'the inbox in Norwegian');
    await page.key('Escape');
    await page.evaluate(`document.activeElement && document.activeElement.blur()`);
    await page.key('?');
    await page.wait(`!!${DIALOG} && ${DIALOG}.innerText.toLowerCase().includes('åpne kommandopaletten')`, 'the shortcut sheet in Norwegian');
  } finally {
    await set({ locale: 'en', mode: 'light', density: 'normal' });
  }
});

test('the bell keeps its notices when a mark fails, and says that they were not changed', { timeout: 240000 }, async () => {
  const ola = { email: 'ola@nordlys.example', password: 'console-integrations-1' };
  await page.send('Storage.clearDataForOrigin', { origin: app.url, storageTypes: 'local_storage' }); // the sign-in page keeps the language of the last person
  await signedInAs(ola, 'Ola');
  const cookie = await sessionCookie(app.url, ola);
  const unread = async () => (await api(app.url, cookie, 'GET', '/api/notifications')).body.unread;
  const before = await unread();
  assert.ok(before > 0, 'something is unread');
  await page.evaluate(`(() => { window.__broken = true; const open = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { return open.call(this, method, window.__broken && String(url).endsWith('/api/notifications/read') ? '/api/nowhere' : url, ...rest); }; })()`);
  await clickId('bell');
  await page.wait(`!!${DIALOG} && ${DIALOG}.innerText.includes('Mark loaded as read')`, 'the inbox');
  const rows = await page.evaluate(`${DIALOG}.querySelectorAll('li, article').length`);
  await press('Mark loaded as read');
  await see(page, 'The notifications were not changed.');
  assert.equal(await page.evaluate(`${DIALOG}.querySelectorAll('li, article').length`), rows, 'the inbox is as it was');
  assert.doesNotMatch(await page.evaluate(`${DIALOG}.innerText`), /Old data|Try again/, 'and no read failed');
  assert.equal(await unread(), before);
  await page.evaluate('window.__broken = false');
  await press('Mark loaded as read');
  await see(page, '0 unread');
  assert.equal(await unread(), 0);
  await page.key('Escape');
});

// The server answers a person who never chose a language in the browser's, so the page must be in it too.
test('a person who never chose a language gets the one of the browser, not that of the person before', { timeout: 240000 }, async () => {
  const kari = await sessionCookie(app.url, KARI);
  const lang = `document.querySelector('h1')?.closest('[lang]').lang`; // of the shell
  const set = (locale) => api(app.url, kari, 'PUT', '/api/preferences', { locale });
  assert.equal((await set('nb')).status, 200);
  await page.send('Storage.clearDataForOrigin', { origin: app.url, storageTypes: 'local_storage' }); // the sign-in page keeps the language of the last person
  try {
    await signedInAs(KARI, 'Kari Nordmann');
    await page.wait(`${lang} === 'nb'`, 'the language of Kari');
    await page.evaluate(`document.querySelector('button[aria-label="Brukermeny"]').click()`);
    await press('Logg ut');
    await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
    for (const [field, text] of [['input[type=email]', INGRID.email], ['input[type=password]', INGRID.password]]) {
      await page.evaluate(`(() => { const e = document.querySelector('#sign-in ${field}') || document.querySelector('${field}'); e.focus(); e.select(); })()`);
      await page.send('Input.insertText', { text });
    }
    await page.key('Enter');
    await page.wait(`document.body.innerText.includes('Ingrid Solberg') && !document.querySelector('#sign-in')`, 'the shell of Ingrid');
    assert.equal(await page.evaluate(lang), 'en');
  } finally {
    await set('en');
  }
});
