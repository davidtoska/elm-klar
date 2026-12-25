import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, see, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// Leave administration (S12): an adjustment with a note, a policy edit with the statutory
// warning, a company day off that gives days back, and a bulk adjustment of three people.
let server;
let page;
const hr = { email: 'hr@people.example', password: 'people-hr-1' };
const admin = { email: 'admin@people.example', password: 'people-admin-1' };
const auditor = { email: 'auditor@people.example', password: 'people-auditor-1' };
const allowed = /status of (401|409|422)|[/]api[/](leave|holidays|inbox|audit)/;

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

async function openRowOf(name) {
  await page.wait(`Array.from(document.querySelectorAll('[role=row], tr')).some(r => r.textContent.includes(${JSON.stringify(name)}))`, `the row of ${name}`);
  const at = await page.evaluate(`(() => { const r = Array.from(document.querySelectorAll('[role=row], tr')).find(r => r.textContent.includes(${JSON.stringify(name)})); const c = r.querySelectorAll('td, [role=gridcell], [role=cell]')[1]; c.scrollIntoView({ block: 'center' }); const b = c.getBoundingClientRect(); return { x: b.x + b.width / 2, y: b.y + b.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...at, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...at, button: 'left', clickCount: 1 });
}

test('J16 Adjustment: one person gets days with a note, the ledger and the audit trail show it', { timeout: 150000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const first = (await api(server.url, cookie, 'GET', '/api/leave/balances?pageSize=25')).body.items[0];
  const before = first.balances.find(b => b.type === 'vacation').availableC;
  await signIn(page, server.url, hr, 'Home');
  await page.navigate(`${server.url}/leave/balances`);
  await openRowOf(first.name);
  await page.wait('!!document.querySelector("#adjust-one")', 'the adjust button in the drawer');
  await page.click('#adjust-one');
  await page.wait('!!document.querySelector("#adjust-save")', 'the adjustment dialog');
  await fill(page, 'Days', '2');
  await fill(page, 'Note', 'Goodwill after the move');
  await page.click('#adjust-save');
  await page.wait('document.querySelector("#balances-notice") && document.querySelector("#balances-notice").innerText.includes("saved")', 'the notice');
  const now = (await api(server.url, cookie, 'GET', '/api/leave/balances?pageSize=25')).body.items[0].balances.find(b => b.type === 'vacation').availableC;
  assert.equal(now, before + 200, 'the balance moved by two days');
  const ledger = (await api(server.url, cookie, 'GET', `/api/leave/ledger?employee=${first.id}`)).body.items;
  assert.ok(ledger.some(l => l.kind === 'adjustment' && l.note === 'Goodwill after the move'), 'the ledger row has the note');
  await see(page, 'Goodwill after the move');
  const audit = (await api(server.url, cookie, 'GET', '/api/audit?q=Goodwill')).body;
  assert.ok(JSON.stringify(audit).includes('Goodwill after the move'), 'the audit row has the note');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('J16b Bulk adjustment: three selected people get the same days, or nobody does', { timeout: 150000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const rows = (await api(server.url, cookie, 'GET', '/api/leave/balances?pageSize=25')).body.items.slice(0, 3);
  const before = rows.map(r => r.balances.find(b => b.type === 'vacation').availableC);
  await page.navigate(`${server.url}/leave/balances`);
  await page.wait('document.querySelectorAll("[role=row] input[type=checkbox], tbody input[type=checkbox]").length >= 3', 'the row checkboxes');
  await page.evaluate('Array.from(document.querySelectorAll("tbody input[type=checkbox], [role=row] input[type=checkbox]")).filter(c => !c.closest("thead")).slice(0, 3).forEach(c => c.click())');
  await page.wait('!!document.querySelector("#bulk-adjust")', 'the bulk action');
  await page.click('#bulk-adjust');
  await page.wait('!!document.querySelector("#adjust-save")', 'the dialog');
  await fill(page, 'Days', '1');
  await fill(page, 'Note', 'Year end gesture');
  await page.click('#adjust-save');
  await page.wait('document.querySelector("#balances-notice") && document.querySelector("#balances-notice").innerText.includes("saved for 3 people")', 'the notice for three people');
  const after = (await api(server.url, cookie, 'GET', '/api/leave/balances?pageSize=25')).body.items.slice(0, 3).map(r => r.balances.find(b => b.type === 'vacation').availableC);
  assert.deepEqual(after, before.map(n => n + 100));
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('J16c Policies: a negative cap is refused on its field; below the statutory minimum saves with a warning', { timeout: 150000 }, async () => {
  await page.navigate(`${server.url}/leave/policies`);
  await page.wait('!!document.querySelector("#edit-policy-NO")', 'the edit button of Norway');
  await page.click('#edit-policy-NO');
  await page.wait('!!document.querySelector("#policy-save")', 'the drawer');
  await fill(page, 'Largest carry-over', '-3');
  await page.click('#policy-save');
  await page.wait('/0 or more|at least 0|0 or higher|between 0/i.test(document.querySelector("[role=dialog]")?.innerText || "") || !!document.querySelector("[role=dialog] [role=alert]")', 'the refusal on the field');
  assert.ok(await page.evaluate('!!document.querySelector("#policy-save")'), 'the drawer stays open');
  await fill(page, 'Largest carry-over', '5');
  await fill(page, 'Days a year', '10');
  await page.click('#policy-save');
  await page.wait('document.querySelector("#policies-notice") && document.querySelector("#policies-notice").innerText.includes("statutory minimum")', 'the warning');
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const policies = (await api(server.url, cookie, 'GET', '/api/leave/policies')).body.items;
  assert.equal(policies.find(p => p.type === 'vacation' && p.country === 'NO').annualC, 1000, 'it saved');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('A save the server refuses says so in the dialog, and typed changes are not thrown away without a question', { timeout: 200000 }, async () => {
  const boss = await sessionCookie(server.url, admin.email, admin.password);
  const grant = async granted => assert.equal((await api(server.url, boss, 'PUT', '/api/roles/grants', { changes: [{ role: 'hr', permission: 'leave.manage', granted }] })).status, 200);
  const said = async (save, dialog) => {
    await page.click(save);
    await page.wait(`/may not|no access/i.test(document.querySelector('${dialog}')?.innerText || '')`, 'the refusal in ' + dialog);
    assert.ok(await page.evaluate(`!!document.querySelector('${save}')`), 'the dialog stays');
  };
  const question = '#policy-discard-cancel';
  await page.navigate(`${server.url}/leave/policies`);
  await page.click('#edit-policy-SE');
  await page.wait('!!document.querySelector("#policy-carry-cap")', 'the drawer');
  // Nothing changed: it closes at once.
  await page.click('#policy-drawer-close');
  await page.wait('!document.querySelector("#policy-carry-cap")', 'an unchanged drawer to close');
  await page.click('#edit-policy-SE');
  await page.wait('!!document.querySelector("#policy-carry-cap")', 'the drawer again');
  const before = await page.evaluate('document.querySelector("#policy-carry-cap").value');
  await fill(page, 'Largest carry-over', '14');
  for (const leave of ['x', 'Escape', 'Cancel']) {
    if (leave === 'x') await page.click('#policy-drawer-close');
    else if (leave === 'Escape') await page.key('Escape');
    else await page.click('#policy-cancel');
    await page.wait(`!!document.querySelector('${question}')`, 'the question after ' + leave);
    await see(page, 'Discard the changes?');
    await page.click(question);
    await page.wait(`!document.querySelector('${question}')`, 'the question to go');
    await page.wait('document.activeElement?.id === "policy-drawer-close"', 'the focus back in the drawer');
    assert.equal(await page.evaluate('document.querySelector("#policy-carry-cap").value'), '14', 'what was typed stands after ' + leave);
  }
  await grant(false);
  try {
    await said('#policy-save', '#policy-drawer');
  } finally {
    await grant(true);
  }
  await page.click('#policy-drawer-close');
  await page.click('button', 'Discard');
  await page.wait('!document.querySelector("#policy-carry-cap")', 'the drawer to close');
  await page.wait('document.activeElement?.id === "edit-policy-SE"', 'the focus back on Edit');
  await page.click('#edit-policy-SE');
  await page.wait('!!document.querySelector("#policy-carry-cap")', 'the drawer a third time');
  assert.equal(await page.evaluate('document.querySelector("#policy-carry-cap").value'), before, 'nothing was saved');

  await page.navigate(`${server.url}/leave/balances`);
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  await openRowOf((await api(server.url, cookie, 'GET', '/api/leave/balances?pageSize=25')).body.items[0].name);
  await page.click('#adjust-one');
  await page.wait('!!document.querySelector("#adjust-save")', 'the adjustment dialog');
  await fill(page, 'Days', '2');
  await fill(page, 'Note', 'Refused');
  await grant(false);
  try {
    await said('#adjust-save', '#adjust-dialog');
  } finally {
    await grant(true);
  }
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of (401|403|409|422)|[/]api[/](leave|holidays|inbox|audit)/), []);
});

test('J16d Company day off: the count of requests that got the day back is reported and the ledger has the reversal rows', { timeout: 150000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  // An approved vacation of a Norwegian employee, on its first working day.
  const found = (await api(server.url, cookie, 'GET', '/api/leave/requests?status=approved&type=vacation&pageSize=100')).body.items;
  let pick;
  for (const r of found) {
    const e = (await api(server.url, cookie, 'GET', `/api/employees/${r.employeeId}`)).body;
    const dow = new Date(r.startDate + 'T00:00:00Z').getUTCDay();
    if ((e.country === 'NO' || e.employee?.country === 'NO') && dow >= 1 && dow <= 5) { pick = r; break; }
  }
  assert.ok(pick, 'a Norwegian approved vacation exists');
  const reversals = async () => (await api(server.url, cookie, 'GET', `/api/leave/ledger?employee=${pick.employeeId}&year=${pick.startDate.slice(0, 4)}`)).body.items.filter(l => l.kind === 'reversal').length;
  const rows = await reversals();
  await page.navigate(`${server.url}/leave/policies`);
  await page.wait('document.querySelectorAll("[role=tab]").length > 1', 'the tabs');
  await page.evaluate('Array.from(document.querySelectorAll("[role=tab]")).find(t => t.textContent.includes("Days off")).click()');
  await page.wait('!!document.querySelector("#add-holiday")', 'the add button');
  await page.click('#add-holiday');
  await page.wait('!!document.querySelector("#holiday-save")', 'the dialog');
  await fill(page, 'Day', pick.startDate);
  await fill(page, 'Name', 'Founders day');
  await page.click('#holiday-save');
  await page.wait('document.querySelector("#policies-notice") && /requests? got/.test(document.querySelector("#policies-notice").innerText)', 'the count of requests');
  const text = await page.evaluate('document.querySelector("#policies-notice").innerText');
  assert.ok(!/ 0 requests got/.test(text), 'at least one request got the day back: ' + text);
  assert.equal(await reversals(), rows + 1, 'the ledger has the reversal row');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('The auditor reads the balances and the ledger of a person and is offered no adjustment', { timeout: 150000 }, async () => {
  await page.navigate(server.url + '/');
  await page.click('#sign-out');
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  await signIn(page, server.url, auditor, 'Home');
  const cookie = await sessionCookie(server.url, auditor.email, auditor.password);
  const first = (await api(server.url, cookie, 'GET', '/api/leave/balances?pageSize=25')).body.items[0];
  await page.navigate(`${server.url}/leave/balances`);
  await openRowOf(first.name);
  const rows = (await api(server.url, cookie, 'GET', `/api/leave/ledger?employee=${first.id}`)).body.items;
  assert.ok(rows.length > 0, 'the ledger has rows');
  await page.wait(`document.querySelectorAll('#ledger-drawer tbody tr').length === ${Math.min(rows.length, 25)}`, 'the rows of the ledger');
  assert.deepEqual(await page.evaluate(`['#adjust-one', '#bulk-adjust', 'tbody input[type=checkbox]', 'thead input[type=checkbox]'].filter(s => document.querySelector(s))`), [], 'nothing to adjust with');
  assert.equal((await api(server.url, cookie, 'POST', '/api/leave/adjustments', { employeeId: first.id, type: 'vacation', amountC: 100, note: 'x' })).status, 403, 'the server refuses it too');
  assert.deepEqual(await checkPage(page), []);
});
