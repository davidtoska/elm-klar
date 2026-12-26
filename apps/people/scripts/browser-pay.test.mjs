import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, see, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// Pay and bands (S21): payroll reads everyone's pay with money columns, sorts it and sees totals
// per currency; a band row with the minimum over the midpoint is refused in the grid before
// anything is sent; HR reads the bands read only; a manager gets No access; the record's pay
// chart is there with the compensation group and absent without it.
let server;
let page;
let cookies;
const users = {
  payroll: { email: 'payroll@people.example', password: 'people-payroll-1' },
  hr: { email: 'hr@people.example', password: 'people-hr-1' },
  manager: { email: 'manager@people.example', password: 'people-manager-1' },
};
const allowed = /status of (401|403|404|409|422)|[/]api[/]pay/;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  await page.navigate(server.url + '/');
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
  cookies = {};
  for (const [key, u] of Object.entries(users)) cookies[key] = await sessionCookie(server.url, u.email, u.password);
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const frames = () => page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
const cell = (row, column) => `document.querySelectorAll('#bands-grid [role=row]')[${row}].querySelectorAll('[role=gridcell]')[${column}]`;
const MIN = 2;

async function signOutAndIn(who, heading = 'Home') {
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-out") || document.querySelector("#sign-in")', 'the shell or the sign-in page');
  if (await page.evaluate('!!document.querySelector("#sign-out")')) {
    await page.click('#sign-out');
    await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  }
  await signIn(page, server.url, users[who], heading);
}

async function clickCell(row, column) {
  const spot = await page.evaluate(`(() => { ${cell(row, column)}.scrollIntoView({ block: 'center', inline: 'center' }); const r = ${cell(row, column)}.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...spot, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...spot, button: 'left', clickCount: 1 });
  await frames();
}

async function typeKey(character) {
  const code = character.toUpperCase().charCodeAt(0);
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: character, text: character, unmodifiedText: character, windowsVirtualKeyCode: code });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: character, windowsVirtualKeyCode: code });
  await frames();
}

async function setMin(row, digits) {
  await clickCell(row, MIN);
  for (const d of digits) await typeKey(d);
  await page.key('Enter');
  await frames();
}

async function openBands() {
  await page.navigate(server.url + '/pay/bands');
  await page.wait('document.querySelectorAll("#bands-grid [role=gridcell]").length > 8', 'the bands grid');
}

test('J22 Pay: payroll reads salaries as money, sorts by them and sees one total per currency', { timeout: 300000 }, async () => {
  await signOutAndIn('payroll');
  await page.navigate(server.url + '/pay');
  await page.wait('document.querySelectorAll("table tbody tr").length > 5', 'the pay table');
  assert.deepEqual(await checkPage(page), []);
  const text = await page.evaluate('document.body.innerText');
  assert.match(text, /Pay and bands/);
  assert.match(text, /NOK/, 'salaries carry their currency');
  // a total tile per currency over everything the filter matches
  const api1 = (await api(server.url, cookies.payroll, 'GET', '/api/pay/people?pageSize=100')).body;
  assert.ok(api1.totals.length >= 2, 'several currencies in the seed');
  for (const t of api1.totals) assert.ok(text.includes(t.currency + ': total annual salary'), 'a tile for ' + t.currency);
  // the scatter per currency
  assert.ok(await page.evaluate('!!document.querySelector("#pay-chart-NOK")'), 'a scatter for NOK');
  // sort by salary: ascending then descending changes the first row
  const first = () => page.evaluate('document.querySelector("table tbody tr")?.innerText');
  const unsorted = await first();
  await page.evaluate(`Array.from(document.querySelectorAll('th button, [role=columnheader] button')).find(b => b.innerText.includes('Annual salary'))?.click()`);
  await page.wait(`location.search.includes('sort')`, 'the sort in the address');
  await page.wait(`document.querySelector("table tbody tr")?.innerText !== ${JSON.stringify(unsorted)}`, 'the sorted first row');
  const asc = await first();
  await page.evaluate(`Array.from(document.querySelectorAll('th button, [role=columnheader] button')).find(b => b.innerText.includes('Annual salary'))?.click()`);
  await page.wait(`document.querySelector("table tbody tr")?.innerText !== ${JSON.stringify(asc)}`, 'the reversed first row');
  assert.deepEqual(problems(page, allowed), []);
});

test('Outside band filter and the record chart: present with pay access, absent without', { timeout: 300000 }, async () => {
  const outside = (await api(server.url, cookies.payroll, 'GET', '/api/pay/people?outside=1&pageSize=100')).body;
  assert.ok(outside.total > 0, 'the seed has people outside their band');
  const withBand = (await api(server.url, cookies.payroll, 'GET', '/api/pay/people?pageSize=1')).body.items[0];
  await page.navigate(server.url + `/people/${withBand.id}/job`);
  await page.wait('document.querySelector("#pay-chart-card")', 'the pay chart card');
  assert.ok(await page.evaluate('!!document.querySelector("#pay-over-time")'), 'the line chart');
  assert.ok(await page.evaluate('!!document.querySelector("#pay-band-card [role=progressbar], #pay-band-card progress")') || (await page.evaluate('document.querySelector("#pay-band-card")?.innerText')).includes('Compa-ratio'), 'the band position');
  assert.deepEqual(await checkPage(page), []);
  // a manager sees a report's record without the pay group: no chart card at all
  await signOutAndIn('manager');
  const reports = (await api(server.url, cookies.manager, 'GET', '/api/employees?managerId=me&pageSize=5')).body.items;
  assert.ok(reports.length > 0, 'the manager has reports');
  await page.navigate(server.url + `/people/${reports[0].id}/job`);
  await page.wait('document.querySelectorAll("h1").length > 0 && document.body.innerText.includes("Job")', 'the job tab');
  await frames();
  assert.ok(await page.evaluate('!document.querySelector("#pay-chart-card") && !document.querySelector("#pay-over-time")'), 'no chart without the compensation group');
  assert.deepEqual(problems(page, allowed), []);
});

test('A manager gets No access on Pay and no entry in the navigation', { timeout: 300000 }, async () => {
  await page.navigate(server.url + '/pay');
  await see(page, 'No access');
  await see(page, "See everyone's pay");
  assert.ok(await page.evaluate('!document.querySelector("a[href=\\"/pay\\"]")'), 'no navigation entry');
  assert.equal((await api(server.url, cookies.manager, 'GET', '/api/pay/people')).status, 403);
});

test('Bands: a minimum over the midpoint is refused in the grid before saving; a good change saves', { timeout: 300000 }, async () => {
  await signOutAndIn('payroll');
  await openBands();
  assert.deepEqual(await checkPage(page), []);
  const before = (await api(server.url, cookies.payroll, 'GET', '/api/pay/bands?currency=NOK')).body.rows;
  await page.evaluate(`window.__puts = 0; const o = XMLHttpRequest.prototype.open; XMLHttpRequest.prototype.open = function (m, ...rest) { if (m === 'PUT') window.__puts++; return o.call(this, m, ...rest); };`);
  // far above the midpoint (a figure in whole kroner)
  await setMin(1, '9999999');
  await page.wait('document.body.innerText.includes("Unsaved changes")', 'the unsaved mark');
  await page.click('#bands-save');
  await see(page, 'in the wrong order');
  await see(page, 'The minimum cannot be above the midpoint.');
  await page.wait(`document.activeElement?.closest('#bands-grid [role=gridcell]')?.innerText.includes('The minimum cannot be above')`, 'the focus in the first marked cell');
  assert.equal(await page.evaluate('window.__puts'), 0, 'nothing was sent');
  assert.equal((await api(server.url, cookies.payroll, 'GET', '/api/pay/bands?currency=NOK')).body.rows[0].minMinor, before[0].minMinor);
  // the same request straight at the server is refused as well
  const row = before[0];
  const direct = await api(server.url, cookies.payroll, 'PUT', '/api/pay/bands', { currency: 'NOK', rows: [{ id: row.id, minMinor: row.midMinor + 100, midMinor: row.midMinor, maxMinor: row.maxMinor, version: row.version }] });
  assert.equal(direct.status, 422);
  // a good figure saves
  await setMin(1, '1000');
  await page.wait('document.querySelector("#bands-save") && !document.querySelector("#bands-save").disabled', 'save enabled');
  await page.click('#bands-save');
  await see(page, '1 band saved.');
  await page.wait('document.activeElement?.id === "bands-said"', 'the focus on the message');
  await setMin(1, '2000');
  await page.click('#bands-discard');
  await page.wait("document.activeElement?.closest('#bands-grid')", 'the focus in the grid after Discard');
  assert.equal(await page.evaluate('window.__puts'), 1);
  const after = (await api(server.url, cookies.payroll, 'GET', '/api/pay/bands?currency=NOK')).body.rows;
  assert.equal(after[0].minMinor, 100000);
  assert.equal(after[0].version, before[0].version + 1);
  assert.deepEqual(problems(page, allowed), []);
});

// One slip in a band, then the number is corrected: the row is free again and nothing else typed is lost.
test('Bands: correcting the number that was typed wrong takes the mark away and frees the save', { timeout: 300000 }, async () => {
  await signOutAndIn('payroll');
  await openBands();
  const bands = async () => (await api(server.url, cookies.payroll, 'GET', '/api/pay/bands?currency=NOK')).body.rows;
  const kroner = minor => Math.round(minor / 100);
  const [, two, three, four] = await bands();
  const put = async (row, column, value) => {
    await clickCell(row, column);
    for (const digit of String(value)) await typeKey(digit);
    await page.key('Enter');
    await frames();
  };
  const marks = () => page.evaluate(`[...document.querySelectorAll('#bands-grid [role=gridcell]')].map(c => /The (minimum|midpoint|maximum) cannot be (above|below) the \\w+\\./.exec(c.innerText)?.[0]).filter(Boolean)`);
  const free = () => page.wait('!document.querySelector("#bands-save").disabled', 'save enabled');
  await put(4, 2, kroner(four.minMinor) + 1000);
  for (const [row, column, bad, good, said] of [
    [2, 3, kroner(two.minMinor) - 1000, kroner(two.midMinor) + 1000, 'The midpoint cannot be below the minimum.'],
    [3, 4, kroner(three.midMinor) - 1000, kroner(three.maxMinor) + 1000, 'The maximum cannot be below the midpoint.'],
  ]) {
    await put(row, column, bad);
    await page.click('#bands-save');
    await see(page, 'in the wrong order');
    await page.wait(`document.activeElement?.closest('#bands-grid [role=gridcell]')?.innerText.includes(${JSON.stringify(said)})`, 'the focus in the cell that was typed');
    assert.deepEqual(await marks(), [said]);
    assert.match(await page.evaluate('document.querySelector("#bands-said").innerText'), new RegExp(`: ${said}$`), 'the message above the grid names the band');
    await put(row, column, good);
    await see(page, 'The bands are in order again.');
    assert.deepEqual(await marks(), []);
    await free();
  }
  // Both cells typed: the mark is on the minimum, and correcting the midpoint takes it away.
  await put(2, 2, kroner(two.minMinor) + 2000);
  await put(2, 3, kroner(two.minMinor) + 1000);
  await page.click('#bands-save');
  await see(page, 'in the wrong order');
  assert.deepEqual(await marks(), ['The minimum cannot be above the midpoint.']);
  await put(2, 3, kroner(two.midMinor) + 3000);
  await see(page, 'The bands are in order again.');
  assert.deepEqual(await marks(), []);
  assert.deepEqual(await checkPage(page), []);
  await free();
  await page.click('#bands-save');
  await see(page, '3 bands saved.');
  const now = await bands();
  assert.deepEqual([now[1].minMinor, now[1].midMinor, now[2].maxMinor, now[3].minMinor], [two.minMinor + 200000, two.midMinor + 300000, three.maxMinor + 100000, four.minMinor + 100000]);
  assert.deepEqual(problems(page, allowed), []);
});

test('HR reads the bands and cannot change them', { timeout: 300000 }, async () => {
  await signOutAndIn('hr');
  await openBands();
  await see(page, 'You can see the bands but not change them.');
  assert.ok(await page.evaluate('document.querySelector("#bands-save")?.disabled'), 'Save is off');
  assert.equal((await api(server.url, cookies.hr, 'PUT', '/api/pay/bands', { currency: 'NOK', rows: [{ id: 1, minMinor: 1, midMinor: 2, maxMinor: 3, version: 1 }] })).status, 403);
  assert.deepEqual(problems(page, allowed), []);
});

test('A salary in another currency is compared with the band in that currency', { timeout: 120000 }, async () => {
  const records = (await api(server.url, cookies.hr, 'GET', '/api/employees/20/records')).body;
  const pay = records.pay.find(r => r.state === 'current');
  assert.deepEqual([pay.currency, records.band.currency, records.band.convertedFrom], ['DKK', 'DKK', 'NOK']);
  await signOutAndIn('hr');
  await page.navigate(server.url + '/people/20/job');
  await page.wait('document.querySelector("#pay-band-card")', 'the band card');
  const card = (await page.evaluate('document.querySelector("#pay-band-card").innerText')).replace(/\s/g, ' ');
  assert.ok(!/NOK \d/.test(card) && /DKK \d/.test(card), card);
  await see(page, 'The band is set in NOK and converted to DKK');
  assert.ok(card.includes((pay.salaryMinor * 100 / records.band.midMinor).toFixed(1) + ' %'), 'the compa-ratio of the converted band: ' + card);
  assert.deepEqual(await checkPage(page), []);
});

test('Payroll changes the pay of one person from the record, and not the job', { timeout: 150000 }, async () => {
  // Somebody at work with no change ahead.
  let id;
  for (let n = 40; n <= 66 && !id; n++) {
    const e = (await api(server.url, cookies.hr, 'GET', `/api/employees/${n}`)).body;
    const records = (await api(server.url, cookies.hr, 'GET', `/api/employees/${n}/records`)).body;
    if (e.state === 'active' && e.hireDate < '2026-01-01' && ![...records.job, ...records.pay].some(r => r.state === 'scheduled')) id = n;
  }
  assert.ok(id, 'an active person');
  await signOutAndIn('payroll');
  await page.navigate(`${server.url}/people/${id}`);
  await page.click('button[aria-haspopup="menu"][id^="employee-actions-' + id + '"]');
  await page.click('[role=menuitem]', 'Change pay');
  await page.wait('document.querySelector("#change-kind-of-change")', 'the form');
  await page.click('#change-kind-of-change');
  await page.wait('document.querySelector("#change-kind-of-change-opt-0")', 'the kinds');
  assert.deepEqual(await page.evaluate('[...document.querySelectorAll("[id^=change-kind-of-change-opt-]")].map(o => o.textContent.trim())'), ['Pay change', 'Correction']);
  await page.click('#change-kind-of-change-opt-0');
  await fill(page, 'Effective from', '2026-07-01');
  const before = (await api(server.url, cookies.payroll, 'GET', `/api/employees/${id}`)).body;
  await fill(page, 'Bonus percent', String(before.bonusPercent + 3));
  assert.ok(!(await page.evaluate('document.querySelector("main").innerText')).includes('Job title'), 'no job field');
  assert.deepEqual(await checkPage(page), []);
  await page.click('#save-change');
  await page.wait(`location.pathname === "/people/${id}/job"`, 'the record after saving');
  const pay = (await api(server.url, cookies.payroll, 'GET', `/api/employees/${id}/records`)).body.pay.find(r => r.state === 'scheduled');
  assert.deepEqual([pay.effectiveFrom, pay.bonusPercent, pay.salaryMinor], ['2026-07-01', before.bonusPercent + 3, before.salaryMinor]);
});

test('Bands at 390 px: the band and its three amounts stand side by side, also while one is changed', { timeout: 180000 }, async () => {
  await signOutAndIn('payroll');
  await page.setViewport(390, 844, { mobile: true });
  try {
    await openBands();
    await page.click('#bands-grid [role=row]:nth-child(1) [role=gridcell]:nth-child(2)');
    const row = await page.evaluate(`Array.from(document.querySelectorAll('#bands-grid [role=row]')[1].querySelectorAll('[role=gridcell]')).map(c => { const r = c.getBoundingClientRect(); return { x: r.x, right: r.right, text: c.innerText.trim(), cut: c.scrollWidth > c.clientWidth }; })`);
    assert.equal(row.length, 4, JSON.stringify(row));
    assert.match(row[0].text, /^\D+ \d$/, 'the job family and the level');
    assert.ok(row[0].x >= 0 && row[2].right <= 390, 'the name stays in view: ' + JSON.stringify(row));
    assert.deepEqual(await checkPage(page), []);
  } finally {
    await page.setViewport(1280, 900);
  }
});
