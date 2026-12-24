// Pulse browser file, slice X14: the error groups. J18: an error that is resolved comes back when the simulated platform
// writes it again, says which deploy it came back in, and tells the person it is assigned to. The list with its quick
// filters, search and bulk decision with Undo; one group with its stack trace, charts, newest event, assignee and the
// three decisions; a conflict; and who may what.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';
import { steps } from './steps.mjs';

let app;
let page;
let s;

before(async () => {
  app = await startPulse();
  page = await browser({ waitMs: 20000 });
  s = steps(app, page);
});

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

const rows = () => page.evaluate('Array.from(document.querySelectorAll("tbody tr")).map(e => e.innerText)');
const everyRow = (word, what) => page.wait(`document.querySelectorAll('tbody tr').length > 0 && Array.from(document.querySelectorAll('tbody tr')).every(r => r.innerText.includes(${JSON.stringify(word)}))`, what);
const list = async (at = s) => (await at.call('GET', '/errors?pageSize=100')).body.items;
const group = async (id) => (await s.call('GET', `/errors/${id}`)).body;
const heading = (word) => page.wait(`document.querySelector('main h1')?.closest('header, div')?.parentElement.innerText.includes(${JSON.stringify(word)})`, `"${word}" by the heading`);

test('the list: unresolved first, quick filters, search, and a bulk decision that Undo takes back', { timeout: 150000 }, async () => {
  await s.signIn('lead');
  await s.open('/errors');
  await everyRow('Unresolved', 'only unresolved errors');
  const open = (await list()).filter((e) => e.status === 'unresolved');
  assert.ok(open.length > 3);
  await s.press('button', 'Regressed');
  await everyRow('Regressed', 'only those that came back');
  await s.press('button', 'Regressed'); // a quick filter is a toggle beside the others
  await page.wait(`document.querySelectorAll('tbody tr').length === ${open.length}`, 'all the unresolved again');
  await page.wait('!!document.querySelector("tbody input[type=checkbox]")', 'the row boxes');
  await page.click('tbody tr:nth-child(1) input[type=checkbox]');
  await page.click('tbody tr:nth-child(2) input[type=checkbox]');
  await page.click(await s.mark('document.querySelector("#errors-ignored")', 'Ignore'));
  await s.see('2 errors ignored.');
  assert.equal((await list()).filter((e) => e.status === 'unresolved').length, open.length - 2);
  await s.press('button', 'Undo');
  await s.see('Undone');
  const back = await list();
  assert.deepEqual(back.filter((e) => e.status === 'unresolved').map((e) => e.id).sort(), open.map((e) => e.id).sort());
  const name = open.find((e) => e.serviceName !== 'Payments').serviceName; // the culprit of many is a file in payments/
  await page.text('input[placeholder="Search errors"]', name);
  await page.wait('/[?&](search|q)=/.test(location.search)', 'the search in the address');
  await everyRow(name, 'one service');
  await checkPage(page);
});

test('one error: the trace with its own line, resolve in the next deploy, ignore, reopen, Undo and assign', { timeout: 150000 }, async () => {
  await s.signIn('lead');
  const e = (await list()).find((x) => x.status === 'unresolved' && !x.regressed && x.assigneeId === null);
  await s.open('/errors');
  await page.text('input[placeholder="Search errors"]', e.title);
  await page.wait(`!!document.querySelector('tbody a[href="/errors/${e.id}"]')`, 'its row');
  await page.click(`tbody a[href="/errors/${e.id}"]`);
  await page.wait(`location.pathname === '/errors/${e.id}'`, 'the address');
  await s.see('Stack trace');
  const d = await group(e.id);
  const own = d.frames.find((f) => f.inApp);
  await s.see(own.file);
  await s.see('Newest event');
  if (d.introduced) await s.see(`Introduced in ${d.introduced.versionTag} by ${d.introduced.authorName}`);
  await s.see(d.byHost[0].name);
  await page.click('#error-decide-trigger').catch(async () => page.click(await s.mark('document.querySelector("[id^=error-decide][aria-haspopup]")', 'the arrow')));
  await s.press('menuitem', 'Resolve in next deploy');
  await s.see('Events before the next deploy of the service do not bring it back.');
  assert.equal((await group(e.id)).inNextDeploy, true);
  await s.press('button', 'Undo');
  await page.wait('!document.body.innerText.includes("Events before the next deploy")', 'unresolved again');
  assert.equal((await group(e.id)).status, 'unresolved');
  await s.press('button', 'Resolve');
  await s.press('button', 'Reopen');
  await page.wait('Array.from(document.querySelectorAll("button")).some(b => b.innerText.trim() === "Resolve")', 'Resolve again');
  assert.equal((await group(e.id)).status, 'unresolved');
  await s.choose('Assigned to', 'Aisha Rahman');
  await s.see('Assigned to Aisha Rahman.');
  assert.equal((await group(e.id)).assigneeName, 'Aisha Rahman');
  // Somebody else decides first: the group is shown as they left it.
  const other = await s.other('admin');
  assert.equal((await other('PATCH', `/errors/${e.id}`, { status: 'ignored', version: (await group(e.id)).version })).status, 200);
  await s.press('button', 'Resolve');
  await s.see('Someone else changed this error first.');
  await page.wait('Array.from(document.querySelectorAll("button")).some(b => b.innerText.trim() === "Reopen")', 'the ignored group');
  await checkPage(page);
});

test('comms reads and decides nothing; a viewer has no access', { timeout: 120000 }, async () => {
  await s.signIn('comms');
  const id = (await list())[0].id;
  await s.open('/errors');
  await page.wait('document.querySelectorAll("tbody tr").length > 0', 'rows');
  assert.equal(await page.evaluate('document.querySelectorAll("tbody input[type=checkbox]").length'), 0);
  await s.open(`/errors/${id}`);
  await s.see('Stack trace');
  assert.equal(await s.has('button', 'Resolve') || await s.has('button', 'Reopen'), false);
  assert.equal((await s.call('PATCH', `/errors/${id}`, { status: 'ignored', version: 1 })).status, 403);
  await s.signIn('viewer');
  await s.open('/errors');
  await s.see('No access');
  assert.equal(await page.evaluate('!!document.querySelector(\'nav a[href="/errors"]\')'), false);
  assert.equal((await s.call('GET', '/errors')).status, 403);
});

test('J18 live: a resolved error comes back in the simulator, names the deploy and tells its assignee', { timeout: 240000 }, async () => {
  const live = await startPulse({ args: ['--simulate', '--simulate-interval', '300ms'], fixedClock: null });
  const l = steps(live, page);
  try {
    await l.signIn('lead');
    const me = (await l.call('GET', '/session')).body.user.id;
    // The busiest error through the page; the others, so that one of them is sure to be written soon, by the API.
    const [first, ...rest] = (await list(l)).sort((a, b) => b.events - a.events);
    if (first.status !== 'unresolved') await l.call('POST', '/errors/bulk', { ids: [first.id], status: 'unresolved' });
    await l.open(`/errors/${first.id}`);
    await l.see('Stack trace');
    await l.press('button', 'Resolve');
    await l.see('1 error resolved.');
    for (const e of [first, ...rest]) {
      const now = (await l.call('GET', `/errors/${e.id}`)).body;
      assert.equal((await l.call('PATCH', `/errors/${e.id}`, { status: 'resolved', assigneeId: me, version: now.version })).status, 200);
    }
    const back = () => page.evaluate("fetch('/api/errors?pageSize=100').then(r => r.json()).then(b => b.items.filter(e => e.regressed && e.status === 'unresolved'))");
    let found = [];
    for (let i = 0; i < 300 && found.length === 0; i++) {
      found = await back();
      if (found.length === 0) await new Promise((r) => setTimeout(r, 400));
    }
    assert.ok(found.length > 0, 'an error came back');
    await l.open('/errors');
    await l.press('button', 'Regressed');
    await page.wait(`!!document.querySelector('tbody a[href="/errors/${found[0].id}"]')`, 'the error that came back');
    await page.click(`tbody a[href="/errors/${found[0].id}"]`);
    await l.see('Came back in v');
    const notices = (await l.call('GET', '/notifications')).body.items;
    assert.ok(notices.some((n) => n.kind === 'error.regressed' && n.entityId === String(found[0].id)), 'a notification');
  } finally {
    await live.close();
  }
});
