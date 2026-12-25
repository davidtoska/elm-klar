import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, type, see, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// Home, the palette, search and the shortcuts (S13a): J16, the first C11, the blocks that
// fail alone, the auditor's Home and the tables beside the charts. One server, small seed.
let server;
let page;
const hr = { email: 'hr@people.example', password: 'people-hr-1' };
const manager = { email: 'manager@people.example', password: 'people-manager-1' };
const auditor = { email: 'auditor@people.example', password: 'people-auditor-1' };
const employee = { email: 'employee@people.example', password: 'people-employee-1' };
const ctrl = process.platform === 'darwin' ? 4 : 2;
// Sign-in probes and the blocks a case makes fail on purpose.
const allowed = /status of (401|403|404|500)|[/]api[/]me[/]home[/]/;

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

async function signOut() {
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-out") || document.querySelector("#sign-in")', 'the shell or the sign-in page');
  if (await page.evaluate('!!document.querySelector("#sign-out")')) {
    await page.wait('document.querySelector("h1")', 'the page');
    await page.click('#sign-out');
    await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  }
}

async function signOutAndIn(user) {
  await signOut();
  await signIn(page, server.url, user, 'Home');
}

// The number a tile shows: its own line of digits.
const tileNumber = id => page.evaluate(`(() => {
  const tile = document.getElementById(${JSON.stringify(id)});
  const line = tile && tile.innerText.split('\\n').map(l => l.trim()).find(l => /^[0-9][0-9 .,\\u00a0]*$/.test(l));
  return line ? Number(line.replace(/[^0-9]/g, '')) : null;
})()`);

// 2026-06 as the charts ("Jun 26") and the table ("June 2026") write it.
const months = ['January', 'February', 'March', 'April', 'May', 'June', 'July', 'August', 'September', 'October', 'November', 'December'];
const longMonth = iso => months[Number(iso.slice(5)) - 1] + ' ' + iso.slice(0, 4);
const shortMonth = iso => months[Number(iso.slice(5)) - 1].slice(0, 3) + ' ' + iso.slice(2, 4);

test('J16 Reports agree: the headcount tile is the Directory total and the last point of its chart table', { timeout: 120000 }, async () => {
  await signOutAndIn(hr);
  await page.wait('document.getElementById("tile-headcount")', 'the headcount tile');
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const total = (await api(server.url, cookie, 'GET', '/api/employees?state=active,on_leave,leaving&pageSize=1')).body.total;
  assert.equal(await tileNumber('tile-headcount'), total, 'the tile equals the API total');
  // The same number is the last row of the table beside the headcount chart.
  const series = (await api(server.url, cookie, 'GET', '/api/me/home/headcountByMonth')).body.items;
  assert.equal(series.at(-1).value, total, 'the API series ends on the total');
  await page.wait('document.querySelector("#block-headcount table")', 'the table beside the chart');
  const rows = await page.evaluate('Array.from(document.querySelectorAll("#block-headcount table tbody tr")).map(r => r.innerText.replace(/\\s+/g, " ").trim())');
  assert.ok(rows.some(row => row.endsWith(String(total))), `the table has ${total}: ${JSON.stringify(rows)}`);
  // The tile is a link that proves the number: the Directory with the same states.
  const href = await page.evaluate('document.querySelector("#tile-headcount a, a#tile-headcount")?.getAttribute("href") || document.getElementById("tile-headcount").closest("a")?.getAttribute("href")');
  assert.ok(href && href.startsWith('/people?'), `the tile links to the Directory: ${href}`);
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of (401|403)/), []);
});

test('Every chart has a table with the same numbers, and a segment opens the Directory filtered', { timeout: 120000 }, async () => {
  await signOutAndIn(hr);
  await page.wait('document.querySelector("#block-flow table") && document.querySelector("#block-departments table") && document.querySelector("#block-headcount table")', 'three tables');
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const flow = (await api(server.url, cookie, 'GET', '/api/me/home/hiresAndLeavers')).body.items;
  const departments = (await api(server.url, cookie, 'GET', '/api/me/home/byDepartment')).body.items;
  assert.equal(flow.length, 12);
  assert.ok(departments.length <= 8, 'at most seven departments and Other');
  const flowText = await page.evaluate('document.querySelector("#block-flow table").innerText');
  for (const row of flow) assert.ok(flowText.includes(shortMonth(row.month)), `the flow table has ${row.month}`);
  const departmentRows = await page.evaluate('Array.from(document.querySelectorAll("#block-departments table tbody tr")).map(r => r.innerText.replace(/\\s+/g, " ").trim())');
  assert.equal(departmentRows.length, departments.length);
  departments.forEach((d, i) => assert.ok(departmentRows[i].includes(String(d.value)) || departmentRows.some(r => r.endsWith(String(d.value))), `row for ${d.name}`));
  // A donut segment is a button in the legend: choosing the first opens the Directory with the department.
  await page.evaluate('document.querySelector("#chart-departments button, [id=chart-departments] button")?.click()');
  await page.wait('location.pathname === "/people" && location.search.includes("department")', 'the Directory filtered by department');
  await page.wait('document.querySelectorAll("tbody tr").length > 0', 'rows');
  assert.deepEqual(problems(page, /status of (401|403)/), []);
});

test('Each block fails and retries alone: with one request blocked the other blocks draw', { timeout: 120000 }, async () => {
  await signOutAndIn(manager);
  await page.click('nav a[href="/people"]');
  await page.wait('location.pathname === "/people"', 'the Directory');
  // The one XHR of the team block goes to a port nothing listens on: a network failure, which can be retried.
  await page.evaluate(`(() => { const open = XMLHttpRequest.prototype.open; window.__open = open;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { return open.call(this, method, String(url).includes('/api/me/home/team') ? 'http://127.0.0.1:1/blocked-on-purpose' : url, ...rest); }; })()`);
  try {
  await page.click('nav a[href="/"]');
  await page.wait('location.pathname === "/" && document.querySelector("#block-my-leave")', 'Home');
  await see(page, 'My time off');
  await page.wait('/Try again|Retry/i.test(document.querySelector("#block-team")?.innerText || "")', 'the retry in the team block');
  assert.ok(await page.evaluate('!!document.querySelector("#tile-my-vacation")'), 'the time off block drew');
  assert.ok(await page.evaluate('!document.querySelector("#block-my-leave")?.innerText.match(/Try again/)'), 'only the team block failed');
  // Unblock and retry just that block.
  await page.evaluate('XMLHttpRequest.prototype.open = window.__open');
  await page.evaluate('Array.from(document.querySelectorAll("#block-team button")).find(b => /Try again|Retry/i.test(b.innerText)).click()');
  await page.wait('document.querySelectorAll("#block-team tbody tr").length > 0 && !/Try again/.test(document.querySelector("#block-team").innerText)', 'the team rows after the retry');
  assert.ok(await page.evaluate('!/Try again/.test(document.querySelector("#block-team").innerText)'), 'no failure left: ' + await page.evaluate('document.querySelector("#block-team").innerText.slice(0, 400)'));
  } finally { page.errors.length = 0; }
  page.errors.length = 0; // the blocked request was on purpose
});

test('As the auditor Home has no "My time off" block and no failed request', { timeout: 120000 }, async () => {
  await signOutAndIn(auditor);
  await page.wait('document.getElementById("tile-headcount")', 'the company tiles');
  const text = await page.evaluate('document.body.innerText');
  assert.ok(!text.includes('My time off'), 'no My time off block');
  assert.ok(!text.includes('My team'), 'no My team block');
  assert.ok(!/Try again|went wrong|could not/i.test(text), 'no failed block');
  // The API agrees: the parts the auditor lacks answer 403, so the client must not ask.
  const cookie = await sessionCookie(server.url, auditor.email, auditor.password);
  assert.equal((await api(server.url, cookie, 'GET', '/api/me/home/me')).status, 403);
  assert.equal((await api(server.url, cookie, 'GET', '/api/me/home/team')).status, 403);
  assert.equal((await api(server.url, cookie, 'GET', '/api/me/home/company')).status, 200);
  assert.deepEqual(problems(page, /status of 401/), [], 'no request failed on the page');
  // Nothing leads to what the role cannot use: reviews, and a deputy for approvals it never gets.
  assert.equal(await page.evaluate('!!document.querySelector("nav a[href=\\"/reviews\\"]")'), false, 'no Reviews in the navigation');
  await page.click('nav a[href="/inbox"]');
  await see(page, 'Nothing is waiting for you');
  assert.ok(!/deputy/i.test(await page.evaluate('document.querySelector("main").innerText')), 'no deputy to choose');
});

test('The employee sees the personal blocks and no company figures', { timeout: 120000 }, async () => {
  await signOutAndIn(employee);
  await page.wait('document.querySelector("#tile-my-vacation")', 'the vacation tile');
  const text = await page.evaluate('document.body.innerText');
  assert.ok(text.includes('My tasks') && text.includes('My scheduled changes'));
  assert.ok(!text.includes('Headcount') && !text.includes('Latest activity'));
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('C11 first version, keys only: g i, g p, Mod+K "nyg" Enter opens 10010, ? opens the help and Escape closes it', { timeout: 150000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const ingrid = (await api(server.url, cookie, 'GET', '/api/employees?q=10010')).body.items.find(e => e.number === '10010');
  assert.ok(ingrid, 'the seed has 10010');
  await signOut();
  // Sign in with keys: type the email, Tab, the password, Enter.
  await page.evaluate('document.querySelector("#sign-in-email").focus()');
  await type(page, hr.email);
  await page.key('Tab');
  await type(page, hr.password);
  await page.key('Enter');
  await page.wait('document.querySelector("h1")?.textContent.includes("Home")', 'Home');
  await page.evaluate('document.activeElement && document.activeElement.blur()');
  await type(page, 'gi');
  await page.wait('location.pathname === "/inbox"', 'the Inbox after g i');
  await type(page, 'gp');
  await page.wait('location.pathname === "/people"', 'the Directory after g p');
  await type(page, 'gh');
  await page.wait('location.pathname === "/"', 'Home after g h');
  // The palette: Mod+K, three letters, the person arrives from the server, Enter opens the record.
  await page.key('k', ctrl);
  await page.wait('!!document.querySelector("[role=dialog] input, [role=combobox]")', 'the palette');
  await type(page, 'nyg');
  await page.wait(`document.body.innerText.includes(${JSON.stringify(ingrid.firstName + ' ' + ingrid.lastName)})`, 'the person in the palette');
  await page.key('Enter');
  await page.wait(`location.pathname === "/people/${ingrid.id}"`, 'the record of 10010');
  // The help: ? opens the list of shortcuts, Escape closes it.
  await page.evaluate('document.activeElement && document.activeElement.blur()');
  await type(page, '?');
  await page.wait('/Go to Home/.test(document.body.innerText) && /Keyboard shortcuts/.test(document.body.innerText)', 'the shortcut help');
  await page.key('Escape');
  await page.wait('!/Keyboard shortcuts/.test(document.body.innerText)', 'the help to close');
  assert.deepEqual(problems(page, /status of (401|403)/), []);
});

test('Search: the page finds people, departments and leave, and the palette offers All results', { timeout: 120000 }, async () => {
  await signOutAndIn(hr);
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const found = (await api(server.url, cookie, 'GET', '/api/search?q=nyg')).body;
  assert.ok(found.people.length > 0);
  await page.navigate(server.url + '/search?q=nyg');
  await page.wait('document.querySelector("#results-people")', 'the people group');
  await see(page, found.people[0].firstName + ' ' + found.people[0].lastName);
  assert.ok(await page.evaluate('document.querySelector("#results-people mark")'), 'the match is marked: ' + await page.evaluate('document.querySelector("#results-people").innerHTML.slice(0, 1500)'));
  assert.deepEqual(await checkPage(page), []);
  // "All results" in the palette goes to the same page with the text.
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("h1")', 'Home');
  await page.evaluate('document.activeElement && document.activeElement.blur()');
  await page.key('k', ctrl);
  await page.wait('!!document.querySelector("[role=dialog] input, [role=combobox]")', 'the palette');
  await type(page, 'nyg');
  await see(page, 'All results for "nyg"');
  await page.evaluate('Array.from(document.querySelectorAll("[role=option]")).find(o => o.innerText.includes("All results for")).click()');
  await page.wait('location.pathname === "/search" && location.search.includes("q=nyg")', 'the search page');
  assert.deepEqual(problems(page, /status of (401|403)/), []);
  await page.wait('!!document.querySelector("input[type=search]")', 'the search input');
  await page.evaluate('document.querySelector("input[type=search]").focus()');
  await page.key('a', ctrl);
  await type(page, 'Ingrid');
  await page.wait('location.search.includes("Ingrid")', 'the text in the address');
});

test('J16 Reports agree (S13b): the workforce report ends on the Home headcount, every chart has a table, definitions and CSV', { timeout: 120000 }, async () => {
  await signOutAndIn(hr);
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const total = (await api(server.url, cookie, 'GET', '/api/employees?state=active,on_leave,leaving&pageSize=1')).body.total;
  const report = (await api(server.url, cookie, 'GET', '/api/reports/workforce')).body;
  assert.equal(report.months.length, 24);
  assert.equal(report.months.at(-1).headcount, total, 'the last point of the report is the Directory total');
  await page.navigate(server.url + '/reports/workforce');
  await page.wait('document.getElementById("report-headcount") && document.querySelector("#report-card-months table tbody tr")', 'the report');
  assert.equal(await tileNumber('report-headcount'), total, 'the headcount tile is the Directory total');
  const turnover = await page.evaluate('document.getElementById("report-turnover").innerText');
  assert.ok(turnover.includes(String(report.months.at(-1).turnover)), `the turnover tile has ${report.months.at(-1).turnover}: ${turnover}`);
  assert.equal(await tileNumber('report-first-year'), report.firstYear.leavers, 'the first-year tile');
  const rows = await page.evaluate('Array.from(document.querySelectorAll("#report-card-months table tbody tr")).map(r => r.innerText.replace(/\\s+/g, " ").trim())');
  assert.ok(rows.some(row => row.includes(longMonth(report.months.at(-1).month)) && row.includes(String(total))), `the table has the last month and ${total}: ${JSON.stringify(rows.slice(-2))}`);
  for (const card of ['flow', 'turnover', 'voluntary', 'reasons']) {
    assert.ok(await page.evaluate(`!!document.querySelector("#report-card-${card} table")`), `the ${card} chart has a table`);
  }
  assert.ok(await page.evaluate('/Export/i.test(document.getElementById("report-card-months").innerText)'), 'the table can be exported');
  await see(page, 'Turnover: leavers in the last 12 months');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of (401|403)/), []);
});

test('The absence report: the rate tile, the heat map table and the table grouped by type', { timeout: 120000 }, async () => {
  await signOutAndIn(hr);
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const report = (await api(server.url, cookie, 'GET', '/api/reports/absence')).body;
  await page.navigate(server.url + '/reports/absence');
  await page.wait('document.getElementById("absence-rate") && document.querySelector("#absence-card-table table")', 'the report');
  const rate = await page.evaluate('document.getElementById("absence-rate").innerText');
  assert.ok(rate.includes(String(report.tiles.rate)), `the rate tile has ${report.tiles.rate}: ${rate}`);
  assert.ok(await page.evaluate('!!document.querySelector("#absence-card-rate table") && !!document.querySelector("#absence-card-heat table")'), 'both charts have a table');
  await see(page, 'Possible working days follow');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of (401|403)/), []);
});

test('As manager both report routes show No access and the navigation has no report entry', { timeout: 120000 }, async () => {
  await signOutAndIn(manager);
  assert.ok(await page.evaluate('!document.querySelector("nav a[href=\\"/reports/workforce\\"]")'), 'no report entry');
  for (const path of ['/reports/workforce', '/reports/absence']) {
    await page.navigate(server.url + path);
    await page.wait('!!document.getElementById("no-access")', 'No access');
    await see(page, 'See headcount, turnover and absence reports');
  }
  assert.deepEqual(problems(page, /status of (401|403)/), []);
});

test('Sign out does not move while the bar loads, and a sign-out that fails says so and stays', { timeout: 120000 }, async () => {
  const place = 'Math.round(document.querySelector("#sign-out").getBoundingClientRect().x)';
  await signOutAndIn(hr);
  await page.send('Network.enable');
  // Without the answer about the demo users the account menu is there, with Settings alone.
  await page.send('Network.setBlockedURLs', { urls: ['*/api/demo-users*'] });
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-out")', 'the shell');
  const alone = await page.evaluate(place);
  await page.click('button[aria-haspopup="menu"][id^="user-menu"]');
  await page.wait('document.querySelector("[role=menu] a[href=\\"/settings\\"]")', 'Settings in the account menu');
  assert.equal(await page.evaluate('document.querySelectorAll("[role=menuitemradio]").length'), 0);
  await page.send('Network.setBlockedURLs', { urls: [] });
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-out")', 'the shell again');
  await page.click('button[aria-haspopup="menu"][id^="user-menu"]');
  await page.wait('document.querySelectorAll("[role=menuitemradio]").length > 1', 'the demo users in the menu');
  assert.equal(await page.evaluate(place), alone, 'the button is where it was before the demo users came');
  await page.key('Escape');

  await page.send('Network.setBlockedURLs', { urls: ['*/api/session*'] });
  await page.click('#sign-out');
  await see(page, 'You are still signed in.');
  assert.ok(await page.evaluate('!!document.querySelector("#sign-out") && !document.querySelector("#sign-in")'), 'the page stays');
  await page.send('Network.setBlockedURLs', { urls: [] });
  await page.click('#sign-out');
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  page.errors.length = 0; // the two blocked addresses
});
