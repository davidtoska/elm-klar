import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, frames, see, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// Both languages, dark and compact, and the narrow screen (S14b): C9, C10, C14, N1 and the
// audit log. One server, small seed, the fixed clock. The cases run in this order: C9 sets
// Norwegian, C10 adds dark and compact, C14 and N1 keep them, the last case restores English.
let server;
let page;
const admin = { email: 'admin@people.example', password: 'people-admin-1' };
const hr = { email: 'hr@people.example', password: 'people-hr-1' };
const employee = { email: 'employee@people.example', password: 'people-employee-1' };
const allowed = /status of (401|403|404|409|422)/;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  await page.navigate(server.url + '/');
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

async function choose(id, index) {
  await page.click('#' + id);
  await page.wait(`document.querySelector('#${id}-opt-${index}')`, `the options of ${id}`);
  await page.click(`#${id}-opt-${index}`);
}

// The routes of the C9 and C14 sweeps: every screen built so far (the list grows with the slices).
const routes = ['/', '/people', '/people/new', '/people/5', '/people/5/job', '/people/5/activity', '/people/5/history', '/people/5/leave', '/people/5/reviews', '/people/5/documents', '/people/5/edit', '/people/5/change', '/people/5/absence',
  '/documents', '/reports/workforce', '/reports/absence', '/reports/equality', '/leave', '/leave/new', '/leave/absence', '/leave/requests', '/leave/calendar', '/leave/policies', '/leave/balances',
  '/inbox', '/checklists', '/org', '/reviews', '/reviews/cycles/new', '/pay', '/pay/bands', '/pay/rounds', '/pay/rounds/1', '/audit', '/admin/users', '/admin/roles', '/settings', '/search?q=a', '/not-found'];
// Routes of one thing get their number from the API, so the sweep opens what the seed made.
async function allRoutes() {
  const cookie = await sessionCookie(server.url, admin.email, admin.password);
  const first = async path => (await api(server.url, cookie, 'GET', path)).body;
  const cycle = (await first('/api/review-cycles')).items[0].id;
  const run = (await first('/api/checklists?pageSize=1')).items[0].id;
  const request = (await first('/api/leave/requests?pageSize=1')).items[0].id;
  return [...routes, `/reviews/cycles/${cycle}`, `/reviews/cycles/${cycle}/edit`, `/reviews/cycles/${cycle}/calibration`, `/checklists/${run}`, `/leave/requests/${request}`];
}

// Words of the interface in English that must not be on a page in Norwegian. The seed's
// own text (titles, department names) stays English, so none of these is one of those.
const english = ['Loading', 'Retry', 'Cancel', 'Save', 'Reload', 'Search', 'Settings', 'Previous', 'Next', 'Clear', 'Pending', 'Approved', 'Rejected', 'Employees', 'Department',
  'Sign out', 'Users', 'Roles', 'Inbox', 'Vacation', 'Working days', 'Location', 'Hire date', 'Download', 'Showing', 'No results', 'No entries', 'Edit', 'Delete', 'Close', 'Rows per page',
  'Name', 'Period', 'Contact', 'Level', 'Job', 'monthly', 'grant', 'Today', 'Month', 'Request', 'Audit log', 'Reviews', 'Absence', 'Balance', 'Holiday', 'Calendar'];
const englishPattern = new RegExp('(^|[^A-Za-zÆØÅæøå])(' + english.join('|') + ')($|[^A-Za-zÆØÅæøå])');

async function settled(path) {
  await page.navigate(server.url + path);
  await page.wait('document.querySelector("h1")', 'the heading of ' + path);
  await page.wait('!document.body.innerText.includes("Laster") && !document.body.innerText.includes("Loading")', 'the page of ' + path + ' to settle');
  await frames(page);
}

test('C9 Norwegian: the settings switch the interface, a client and a server message, a date and an amount, and the pages leave no English interface word', { timeout: 400000 }, async () => {
  await signIn(page, server.url, admin, 'Home');
  await page.navigate(server.url + '/settings');
  await page.wait('document.querySelector("#settings-language")', 'the settings page');
  await choose('settings-language', 1);
  await page.wait('document.title.startsWith("Innstillinger")', 'the page in Norwegian');
  // After a reload and after signing in again the language is the same.
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("h1")?.textContent.includes("Oversikt")', 'Home in Norwegian after a reload');

  // A client message and a server message on forms.
  await page.navigate(server.url + '/people/30/edit');
  await page.wait('document.querySelector("#save-employee")', 'the edit form');
  await page.evaluate(`(() => { const c = Array.from(document.querySelectorAll('label')).find(x => x.textContent.trim().startsWith('Fornavn')); const i = c.control; i.focus(); i.select(); })()`);
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'Backspace', code: 'Backspace', windowsVirtualKeyCode: 8 });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'Backspace', code: 'Backspace', windowsVirtualKeyCode: 8 });
  await frames(page);
  await page.click('#save-employee');
  await page.wait('document.querySelector("[aria-invalid=true]")', 'a field with a message');
  const clientText = await page.evaluate('document.body.innerText');
  assert.ok(/obligatorisk|må fylles ut|kreves|mangler|påkrevd/i.test(clientText), 'the client message is Norwegian: ' + clientText.slice(0, 600));
  assert.ok(!/is required|Required|This field/.test(clientText), 'no English client message');

  await page.navigate(server.url + '/');
  await page.click('#sign-out');
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  await fill(page, 'E-post', admin.email);
  await fill(page, 'Passord', 'ikke-passordet');
  await page.click('#sign-in');
  await see(page, 'E-posten eller passordet er feil.');
  await fill(page, 'Passord', admin.password);
  await page.click('#sign-in');
  await page.wait('document.querySelector("h1")?.textContent.includes("Oversikt")', 'Home after signing in again');

  // A date and an amount.
  await settled('/people/5/history');
  await page.wait('document.body.innerText.includes("→")', 'the changes');
  const record = await page.evaluate('document.body.innerText');
  assert.ok(/\d{1,2}\. (januar|februar|mars|april|mai|juni|juli|august|september|oktober|november|desember) \d{4}/.test(record), 'a Norwegian date on the record: ' + record.slice(0, 500));
  await settled('/people/5/job');
  await page.wait('document.body.innerText.includes("Lønnshistorikk")', 'the pay history');
  const pay = await page.evaluate('document.body.innerText');
  assert.ok(/\d[\u00a0 ]\d{3},\d{2}/.test(pay), 'an amount with Norwegian grouping and a decimal comma: ' + pay.slice(0, 300));
  assert.ok(!/\b(hire|promotion|market|contract|merit)\b/.test(pay), 'the reasons are words: ' + pay.slice(0, 600));

  // The sweep: no English interface word on any route.
  const found = [];
  for (const path of await allRoutes()) {
    await settled(path);
    const text = await page.evaluate('document.body.innerText');
    if (/Ingen tilgang/.test(text)) found.push(path + ': no access');
    // One date form: a Norwegian page writes 1. mai 2027 or 01.05.2027, never 2027-05-01.
    const iso = /\d{4}-\d{2}-\d{2}/.exec(text);
    if (iso) found.push(path + ': a raw date in ' + JSON.stringify(text.slice(Math.max(0, iso.index - 40), iso.index + 30)));
    const month = /(^|\s)20\d{2}-(0[1-9]|1[0-2])(\s|$)/.exec(text);
    if (month) found.push(path + ': a raw month in ' + JSON.stringify(text.slice(Math.max(0, month.index - 40), month.index + 30)));
    const hit = englishPattern.exec(text);
    if (hit) found.push(path + ': ' + hit[2] + ' in ' + JSON.stringify(text.slice(Math.max(0, hit.index - 40), hit.index + 60)));
  }
  assert.deepEqual(found, []);
  assert.deepEqual(problems(page, allowed), []);
});

test('C10 Dark and compact: both switch, persist, every route is clean and the background is dark', { timeout: 300000 }, async () => {
  await page.navigate(server.url + '/settings');
  await page.wait('document.querySelector("#settings-theme")', 'the settings page');
  await choose('settings-theme', 1);
  await choose('settings-density', 0);
  await page.wait(`JSON.parse(localStorage.getItem('people.preferences') || '{}').density === 'compact'`, 'the choice stored');
  await page.navigate(server.url + '/settings');
  await page.wait('document.querySelector("#settings-theme")', 'the settings page after a reload');
  assert.equal(await page.evaluate('document.querySelector("#settings-theme").textContent.trim()'), 'Mørkt');
  assert.equal(await page.evaluate('document.querySelector("#settings-density").textContent.trim()'), 'Kompakt');
  const unclean = [];
  for (const path of await allRoutes()) {
    await settled(path);
    for (const problem of await checkPage(page)) unclean.push(path + ': ' + JSON.stringify(problem));
    const dark = await page.evaluate(`(() => { const m = /rgba?\\((\\d+), (\\d+), (\\d+)/.exec(getComputedStyle(document.body).backgroundColor); const bg = m ? [1, 2, 3].map(i => Number(m[i])) : [255, 255, 255]; const root = document.querySelector('main') || document.body; const c = /rgba?\\((\\d+), (\\d+), (\\d+)/.exec(getComputedStyle(root).backgroundColor); const l = c ? [1, 2, 3].map(i => Number(c[i])) : bg; return Math.min(bg[0] + bg[1] + bg[2], c && Number(c[0]) + Number(c[1]) + Number(c[2]) || 999); })()`);
    assert.ok(dark < 300, `a dark background on ${path}: ${dark}`);
  }
  assert.deepEqual(unclean, []);
  assert.deepEqual(problems(page, allowed), []);
});

test('C14 Narrow: at 390 px nothing scrolls sideways on any route, the navigation opens from its button', { timeout: 300000 }, async () => {
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: false });
  try {
    const wide = [];
    for (const path of await allRoutes()) {
      await settled(path);
      const over = await page.evaluate('document.documentElement.scrollWidth - document.documentElement.clientWidth');
      if (over > 1) wide.push(path + ' by ' + over);
    }
    assert.deepEqual(wide, []);
    await settled('/');
    const opener = await page.evaluate(`(() => { const b = Array.from(document.querySelectorAll('button')).find(x => /navigasjon|meny|menu|navigation/i.test(x.getAttribute('aria-label') || x.textContent)); return b ? b.id || b.getAttribute('aria-label') : null; })()`);
    assert.ok(opener, 'a button that opens the navigation');
    await page.evaluate(`Array.from(document.querySelectorAll('button')).find(x => /navigasjon|meny|menu|navigation/i.test(x.getAttribute('aria-label') || x.textContent)).click()`);
    await page.wait('Array.from(document.querySelectorAll("a[href=\\"/audit\\"]")).some(a => a.getClientRects().length > 0)', 'the navigation open');
    await page.evaluate(`Array.from(document.querySelectorAll('a[href="/people"]')).find(a => a.getClientRects().length > 0).click()`);
    await page.wait('location.pathname === "/people"', 'the directory from the narrow navigation');
    // A form can be filled and saved.
    await settled('/people/30/edit');
    await page.wait('document.querySelector("#employee-address")', 'the edit form');
    await fill(page, 'Adresse', 'C14 Smalgata 14, Oslo');
    await page.click('#save-employee');
    await page.wait('location.pathname === "/people/30"', 'the record after saving');
    const cookie = await sessionCookie(server.url, hr.email, hr.password);
    assert.equal((await api(server.url, cookie, 'GET', '/api/employees/30')).body.address, 'C14 Smalgata 14, Oslo');
    assert.ok(await page.evaluate('document.documentElement.scrollWidth - document.documentElement.clientWidth <= 1'), 'the record is not wider than the screen');
  } finally {
    await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
  }
});

test('N1 Norwegian and dark together: time off in working days, a Norwegian server message, a Norwegian date and a dark page', { timeout: 150000 }, async () => {
  await page.navigate(server.url + '/');
  await page.click('#sign-out');
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  await fill(page, 'E-post', employee.email);
  await fill(page, 'Passord', employee.password);
  await page.click('#sign-in');
  // This person never chose: the page has the language of the browser, not that of the one before.
  await page.wait('document.querySelector("h1")?.textContent.includes("Home")', 'the signed-in page, in the language of the browser');
  assert.equal(JSON.parse(await page.evaluate('localStorage.getItem("people.preferences")')).locale, 'en', 'and so has the next sign-in page');
  const never = await api(server.url, await sessionCookie(server.url, employee.email, employee.password), 'GET', '/api/session');
  assert.equal(never.body.preferences, null, 'the server has no choice of theirs');
  await page.navigate(server.url + '/settings');
  await page.wait('document.querySelector("#settings-language")', 'the settings page');
  await choose('settings-language', 1);
  await choose('settings-theme', 1);
  await page.wait('document.title.startsWith("Innstillinger")', 'the page in Norwegian');
  await page.navigate(server.url + '/leave/new');
  await page.wait('document.querySelector("#send-leave")', 'the request form');
  const fillId = async (id, value) => {
    await page.wait('!!document.getElementById(' + JSON.stringify(id) + ')', id);
    await page.evaluate('(() => { const c = document.getElementById(' + JSON.stringify(id) + '); c.focus(); c.select(); })()');
    await page.send('Input.insertText', { text: value });
    await page.evaluate('document.getElementById(' + JSON.stringify(id) + ').blur()');
    await frames(page);
  };
  await fillId('leave-period-from', '2027-05-17');
  await fillId('leave-period-to', '2027-05-21');
  await page.wait('document.querySelector("#leave-preview") && /arbeidsdag/i.test(document.querySelector("#leave-preview").innerText)', 'the preview in working days');
  const preview = await page.evaluate('document.querySelector("#leave-preview").innerText');
  assert.ok(/arbeidsdager/.test(preview), 'arbeidsdager: ' + preview);
  assert.ok(!/working days/.test(preview), 'no English: ' + preview);
  assert.ok(/17\. mai 2027/.test(preview), 'a date such as 17. mai 2027: ' + preview);
  const dark = await page.evaluate(`getComputedStyle(document.body).backgroundColor`);
  const channels = /rgba?\((\d+), (\d+), (\d+)/.exec(dark).slice(1).map(Number);
  assert.ok(channels[0] + channels[1] + channels[2] < 300, 'a dark page: ' + dark);
  // A server message: the request is refused by the server's own rule (a period far ahead).
  await fillId('leave-period-from', '2029-02-08');
  await fillId('leave-period-to', '2029-02-12');
  await page.wait('/innen|ikke|fra og med|senere|tidligere|dager/i.test(document.querySelector("#leave-preview")?.innerText || document.body.innerText)', 'a Norwegian server message');
  assert.ok(!/within|must be|cannot|not allowed/i.test(await page.evaluate('document.body.innerText')), 'no English server message');
  assert.deepEqual(problems(page, allowed), []);
});

test('Audit log: a row opens a drawer with what changed and the raw detail, the date range narrows the list, and the CSV has total + 1 lines', { timeout: 150000 }, async () => {
  // Back to English for this case.
  await page.navigate(server.url + '/');
  await page.click('#sign-out');
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
  await signIn(page, server.url, hr, 'Home');
  await page.navigate(server.url + '/settings');
  await page.wait('document.querySelector("#settings-language")', 'the settings page');
  await choose('settings-language', 0);
  await choose('settings-theme', 0);
  await choose('settings-density', 1);
  await page.wait('document.title.startsWith("Settings")', 'the page in English');
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const e = (await api(server.url, cookie, 'GET', '/api/employees/32')).body;
  const saved = await api(server.url, cookie, 'PUT', '/api/employees/32', { phone: '+47 400 32 032', version: e.version });
  assert.equal(saved.status, 200);
  await settled('/audit');
  await page.wait('document.querySelector("tbody tr")', 'rows');
  const total = (await api(server.url, cookie, 'GET', '/api/audit?pageSize=1')).body.total;
  await see(page, String(total));
  await page.click('#audit-csv');
  const csv = await page.evaluate(`fetch('/api/audit/export.csv').then(r => r.text().then(t => ({ type: r.headers.get('content-type'), lines: t.replace(/\\r?\\n$/, '').split(/\\r?\\n/).length })))`);
  assert.ok(csv.type.startsWith('text/csv'), csv.type);
  assert.ok(csv.lines >= total + 1, `the CSV has the rows of the log and a header: ${JSON.stringify(csv)} for ${total}`);
  // A row of the edit opens the drawer.
  await page.evaluate(`(() => { const row = Array.from(document.querySelectorAll('tbody tr')).find(r => /Changed .*phone/.test(r.innerText)); row.click(); })()`);
  await page.wait('document.querySelector("[role=dialog]")', 'the drawer');
  const drawer = await page.evaluate('document.querySelector("[role=dialog]").innerText');
  assert.ok(/phone/i.test(drawer) && drawer.includes('+47 400 32 032'), 'the Diff shows the field and its new value: ' + drawer);
  assert.ok(/detail/.test(drawer) && drawer.includes('changes'), 'the raw detail: ' + drawer);
  assert.deepEqual(await checkPage(page), []);
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'Escape', code: 'Escape', windowsVirtualKeyCode: 27 });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'Escape', code: 'Escape', windowsVirtualKeyCode: 27 });
  await page.wait('!document.querySelector("[role=dialog]")', 'the drawer closed');
  assert.deepEqual(problems(page, allowed), []);
});

test('Norwegian on the record: no English state, relation, reason or permission code', { timeout: 200000 }, async () => {
  const cookie = await sessionCookie(server.url, 'manager@people.example', 'people-manager-1');
  assert.ok((await api(server.url, cookie, 'PUT', '/api/preferences', { locale: 'nb', mode: 'light', density: 'normal' })).status < 300);
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-out") || document.querySelector("#sign-in")', 'the shell or the sign-in page');
  if (await page.evaluate('!!document.querySelector("#sign-out")')) {
    await page.click('#sign-out');
    await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  }
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'nb' }))`);
  await page.navigate(server.url + '/');
  await fill(page, 'E-post', 'manager@people.example');
  await fill(page, 'Passord', 'people-manager-1');
  await page.click('#sign-in');
  await page.wait('document.querySelector("h1")?.textContent.includes("Oversikt")', 'Home in Norwegian');
  const main = async (path, ready) => { await page.navigate(server.url + path); await see(page, ready); return page.evaluate('document.querySelector("main").innerText'); };
  const history = await main('/people/20/history', 'Gjeldende');
  assert.doesNotMatch(history, /\b(current|past|scheduled)\b/);
  assert.doesNotMatch(await main('/people/20', 'Lunde'), /\((Parent|Sibling|Spouse|Partner|Friend)\)/);
  const activity = await main('/people/20/activity', 'Begrenset');
  assert.doesNotMatch(activity, /audit\.view|forbidden/);
  assert.match(activity, /Krever: /);
});
