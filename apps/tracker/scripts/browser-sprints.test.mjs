// Tracker sprints (S19): J8 without the planning page (the case fills the sprint through the API, starts it in the
// browser, adds an issue, closes it and checks that the closed report does not change) and the print half of C15.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, problems } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/health').catch(() => {});
  page = await browser({ waitMs: 20000 });
}, { timeout: 560000 });

after(async () => {
  const within = (work, ms) => Promise.race([work, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const refusals = /status of 40[139]|status of 422|Failed to load resource/;

const reportOf = async (cookie, id) => (await api(server.url, cookie, 'GET', `/api/sprints/${id}/report`)).body;

// Click the button with this text inside the open dialog (the page behind has a button of the same name).
async function clickInDialog(text) {
  await page.wait(`!!document.querySelector('[role=alertdialog], [role=dialog]')`, 'the dialog');
  await page.evaluate(`(() => {
    const dialogs = Array.from(document.querySelectorAll('[role=alertdialog], [role=dialog]'));
    const button = dialogs.flatMap(d => Array.from(d.querySelectorAll('button'))).find(b => b.innerText.trim() === ${JSON.stringify(text)});
    button.click();
  })()`);
}

test('J8 sprint: the closed report of API shows commitment, added after start and carried issues; start, add, close, re-estimate', { timeout: 300000 }, async () => {
  const ivar = await apiSignIn(server.url, people.ivar);
  const sprints = (await api(server.url, ivar, 'GET', '/api/sprints?project=API&pageSize=100')).body.items;
  const closed = sprints.filter(s => s.state === 'closed').sort((a, b) => b.id - a.id)[0];
  const planned = sprints.filter(s => s.state === 'planned').sort((a, b) => a.id - b.id)[0];
  assert.ok(closed && planned, 'API has a closed and a planned sprint');

  // The sprint that closed last: commitment, added after start, three carried over (the API's numbers are on the page).
  const old = await reportOf(ivar, closed.id);
  assert.ok(old.committedPoints > 0 && old.addedIssues > 0, 'the seed fixture has commitment and scope added after start');
  assert.equal(old.items.filter(i => i.outcome === 'carried').length, 3, 'three issues were carried over');
  await signIn(page, server.url, people.ivar);
  await goto(page, `${server.url}/sprints/${closed.id}`);
  await page.wait('!!document.querySelector("#sprint-tile-committed")', 'the tiles of the report');
  await page.wait('!document.querySelector("[aria-busy=true]")', 'the report to finish loading');
  const tile = id => page.evaluate(`document.querySelector('#${id}').innerText.replace(/\\s+/g, ' ')`);
  assert.ok((await tile('sprint-tile-committed')).includes(String(old.committedPoints)), 'the committed tile');
  assert.ok((await tile('sprint-tile-added')).includes(String(old.addedPoints)), 'the added-after-start tile');
  await see(page, 'Added after start');
  await see(page, '2 Not completed');
  assert.equal(await page.evaluate('!!document.querySelector("#sprint-start, #sprint-close, #sprint-plan")'), false, 'a closed sprint has no write control');
  const days = old.days.filter(d => d.remaining !== null);
  assert.equal(days[days.length - 1].remaining, old.remainingPoints, 'the last point of the burndown is the remaining tile');

  // Plan it in the browser (S20): one person is over capacity, two issues are added from the left table, the
  // sprint is put in order with the keys, an estimate is set and a capacity is saved.
  const sprintIssues = async () => (await api(server.url, ivar, 'GET', `/api/issues?sprint=${planned.id}&pageSize=200&sort=rank&dir=asc`)).body.items;
  const before = await sprintIssues();
  await goto(page, `${server.url}/sprints/${planned.id}/plan`);
  await page.wait('!!document.querySelector("#plan-add, #plan-velocity") && document.querySelectorAll("tbody input[type=checkbox]").length > 2', 'the plan page');
  await page.wait('document.querySelector("#plan-over-capacity").innerText.includes("more points than capacity")', 'one person over capacity');
  assert.equal(await page.evaluate('document.querySelectorAll("#plan-over-capacity [role=alert], #plan-over-capacity > *").length') >= 1, true);
  await see(page, 'Velocity:');
  await page.evaluate('document.querySelectorAll("tbody input[type=checkbox]")[1].click(); document.querySelectorAll("tbody input[type=checkbox]")[2].click()');
  await page.click('#plan-add');
  await page.wait(`(async () => (await (await fetch('/api/issues?sprint=${planned.id}&pageSize=200')).json()).total === ${before.length + 2})()`, 'two issues in the sprint');
  await page.wait('!!document.querySelector("#plan-undo")', 'the undo button');
  const ordered = await sprintIssues();
  assert.equal(ordered.length, before.length + 2);
  // The order, with the keys: pick up the last issue, move it to the top, drop it.
  const last = ordered[ordered.length - 1];
  await page.wait(`Array.from(document.querySelectorAll('button')).some(b => (b.getAttribute('aria-label') || '').startsWith(${JSON.stringify(last.key)}) && !(b.getAttribute('aria-label') || '').startsWith('Move'))`, 'the handle of the added issue');
  await page.evaluate(`(() => { const h = Array.from(document.querySelectorAll('button')).find(b => (b.getAttribute('aria-label') || '').startsWith(${JSON.stringify(last.key)}) && !(b.getAttribute('aria-label') || '').startsWith('Move')); h.focus(); })()`);
  await page.key(' ');
  for (let i = 0; i < ordered.length; i++) await page.key('ArrowUp');
  await page.key(' ');
  await page.wait(`(async () => (await (await fetch('/api/issues?sprint=${planned.id}&pageSize=200&sort=rank&dir=asc')).json()).items[0].key === ${JSON.stringify(last.key)})()`, 'the API order to change');
  // An estimate from the select of the second row.
  const second = (await sprintIssues())[1];
  const newEstimate = second.estimate === 8 ? 5 : 8;
  await page.evaluate(`(() => { const row = Array.from(document.querySelectorAll('li')).find(li => li.textContent.includes(${JSON.stringify(second.key)}) && li.querySelector('[role=combobox], input')); if (!row) throw new Error(document.querySelector('#plan-remote').innerHTML.slice(0, 1500)); row.querySelector('[role=combobox], input').setAttribute('data-test', 'estimate'); })()`);
  await page.click('[data-test=estimate]');
  await page.click('[role=option]', newEstimate === 1 ? '1 point' : `${newEstimate} points`);
  await page.wait(`(async () => (await (await fetch('/api/issues/${second.id}')).json()).estimate === ${newEstimate})()`, 'the new estimate');
  // A capacity of 99 for the first person.
  const person = (await reportOf(ivar, planned.id)).capacity[0];
  await page.evaluate(`(() => { const i = document.querySelector('[id^="plan-capacity-${person.user}"]'); i.setAttribute('data-test', 'capacity'); })()`);
  await page.text('[data-test=capacity]', '99');
  await page.click('#plan-capacity-save');
  await page.wait(`(async () => (await (await fetch('/api/sprints/${planned.id}/report')).json()).capacity.find(c => c.user === ${person.user}).points === 99)()`, 'the saved capacity');
  assert.deepEqual(problems(page, refusals), []);

  // Start the planned sprint in the browser: the dialog names the commitment, the report then shows it.
  await goto(page, `${server.url}/sprints/${planned.id}`);
  await page.wait('!!document.querySelector("#sprint-start")', 'the start button');
  await page.click('#sprint-start');
  await see(page, 'The commitment is frozen');
  await clickInDialog('Start sprint');
  await page.wait(`(async () => (await (await fetch('/api/sprints/${planned.id}')).json()).state === 'active')()`, 'the sprint to be active');
  const started = await reportOf(ivar, planned.id);
  assert.ok(started.committedPoints > 0);
  await page.wait('!!document.querySelector("#sprint-close")', 'the close button after the start');
  assert.ok((await tile('sprint-tile-committed')).includes(String(started.committedPoints)));

  // An issue added later is "added after start".
  const backlog = (await api(server.url, ivar, 'GET', `/api/issues?project=API&sprint=none&category=open&pageSize=5`)).body.items.find(i => i.type !== 'epic');
  const added = await api(server.url, ivar, 'PATCH', `/api/issues/${backlog.id}`, { version: backlog.version, set: { sprintId: planned.id } });
  assert.equal(added.status, 200);
  await goto(page, `${server.url}/sprints/${planned.id}`);
  await page.wait('!!document.querySelector("#sprint-tile-added")', 'the tiles');
  const afterAdd = await reportOf(ivar, planned.id);
  assert.equal(afterAdd.addedIssues, 1);
  assert.equal(afterAdd.committedPoints, started.committedPoints, 'the commitment did not move');
  assert.ok((await tile('sprint-tile-added')).match(/\b1 issue\b/), 'one issue is singular (tracker-1-26)');

  // Close it: the open issues go back to the backlog; the report of the closed sprint then never changes.
  await page.click('#sprint-close');
  await see(page, 'Move open issues to');
  await page.click('#sprint-close-confirm');
  await page.wait(`(async () => (await (await fetch('/api/sprints/${planned.id}')).json()).state === 'closed')()`, 'the sprint to be closed');
  await page.wait('!document.querySelector("#sprint-close")', 'the close button to go');
  const closedReport = await reportOf(ivar, planned.id);
  const done = closedReport.items.find(i => i.group === 1 && i.points > 0) ?? closedReport.items.find(i => i.group === 1);
  if (done) {
    const detail = (await api(server.url, ivar, 'GET', `/api/issues/${done.id}`)).body;
    await api(server.url, ivar, 'PATCH', `/api/issues/${done.id}`, { version: detail.version, set: { estimate: 13 } });
  }
  const again = await reportOf(ivar, planned.id);
  assert.deepEqual({ ...again, today: '' }, { ...closedReport, today: '' }, 'the closed report is unchanged after a re-estimate');
  assert.deepEqual(problems(page, refusals), []);
});

test('C15 print: the report as a document has no shell and carries the numbers of the report', { timeout: 120000 }, async () => {
  const ada = await apiSignIn(server.url, people.ada);
  const sprints = (await api(server.url, ada, 'GET', '/api/sprints?project=WEB&state=active&pageSize=5')).body.items;
  const sprint = sprints[0];
  const report = (await api(server.url, ada, 'GET', `/api/print/sprint/${sprint.id}`)).body;
  assert.equal(report.sprint.id, sprint.id);
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.ada);
  await goto(page, `${server.url}/print/sprint/${sprint.id}`);
  await page.wait('!!document.querySelector("#print-sprint h1")', 'the document');
  await page.wait('!document.querySelector("[aria-busy=true]")', 'the document to finish loading');
  const text = await page.evaluate('document.body.innerText');
  assert.ok(text.includes(sprint.name), 'the name of the sprint');
  assert.ok(text.includes(`${report.committedPoints} points`), 'the committed points of the report');
  assert.ok(!text.includes('Sign out') && !text.includes('Audit log'), 'no navigation in the document');
  assert.equal(await page.evaluate(`!!document.querySelector('a[href="/dashboard"], a[href="/projects"]')`), false);
  await page.send('Emulation.setEmulatedMedia', { media: 'print' });
  assert.equal(await page.evaluate('getComputedStyle(document.querySelector(".print-hide")).display'), 'none', 'the print button is hidden in print');
  await page.send('Emulation.setEmulatedMedia', { media: '' });
  assert.deepEqual(problems(page, refusals), []);
});

test('a sprint that has not started has planned points and no days left, on the page and on paper (tracker-f2-2)', { timeout: 180000 }, async () => {
  const ivar = await apiSignIn(server.url, people.ivar);
  const sprints = (await api(server.url, ivar, 'GET', '/api/sprints?project=WEB&pageSize=100')).body.items;
  const waiting = sprints.find(s => s.state === 'planned');
  const running = sprints.find(s => s.state === 'active');
  const closed = sprints.find(s => s.state === 'closed');
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.ivar);
  const read = async (path, ready) => {
    await goto(page, server.url + path);
    await page.wait(`!!document.querySelector('${ready}') && !document.querySelector('main [aria-busy=true]')`, path);
    return page.evaluate('document.querySelector("main").innerText');
  };
  for (const [path, ready] of [['/sprints/', '#sprint-tile-committed'], ['/print/sprint/', '#print-sprint dl']]) {
    const plan = await read(path + waiting.id, ready);
    assert.ok(/^Planned$/m.test(plan) && !/^Committed$/m.test(plan) && !plan.includes('Days left'), `${path} of a planned sprint: ${plan.slice(0, 400)}`);
    const run = await read(path + running.id, ready);
    assert.ok(/^Committed$/m.test(run) && run.includes('Days left'), `${path} of the running sprint: ${run.slice(0, 400)}`);
    const old = await read(path + closed.id, ready);
    assert.ok(/^Committed$/m.test(old) && !old.includes('Days left'), `${path} of a closed sprint: ${old.slice(0, 400)}`);
  }
  // Over capacity: the warning speaks of what is planned, too.
  const members = (await api(server.url, ivar, 'GET', `/api/sprints/${waiting.id}/report`)).body.capacity.map(({ user, points }) => ({ user, points }));
  const give = async rows => assert.equal((await api(server.url, ivar, 'PUT', `/api/sprints/${waiting.id}/capacity`, { members: rows })).status, 200);
  assert.ok(members.length > 0, 'the sprint has a capacity per person');
  await give(members.map(({ user }, at) => ({ user, points: at === 0 ? 1 : 0 })));
  const over = await read('/sprints/' + waiting.id, '#sprint-tile-committed');
  assert.match(over, /Planned: \d+ points?, above the capacity of 1\./);
  assert.doesNotMatch(over, /The commitment of/);
  await give(members);
  assert.deepEqual(problems(page, refusals), []);
});

test('S19 list: sprints of the current project in a server list, the form in a modal, a stale write refused', { timeout: 200000 }, async () => {
  const ada = await apiSignIn(server.url, people.ada);
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.ada);
  await goto(page, `${server.url}/sprints`);
  await page.wait('document.querySelectorAll("table tbody tr, [role=row]").length > 2', 'the rows of the list');
  // Only the sprints of the project in the filter: a list that forgets its parameter shows them all.
  const current = (await api(server.url, ada, 'GET', '/api/session')).body.currentProject;
  const keys = await page.evaluate(`Array.from(document.querySelectorAll('tbody a[href^="/sprints/"]')).map(a => a.closest('tr').innerText).join(' ')`);
  for (const other of ['WEB', 'API'].filter(k => k !== current)) assert.ok(!keys.includes(other), `the list of ${current} shows no sprint of ${other}`);
  const listed = (await api(server.url, ada, 'GET', '/api/sprints?pageSize=100')).body;
  assert.ok(listed.items.every(s => typeof s.version === 'number'), 'the sprints carry a version');
  assert.equal(await page.evaluate('!!document.querySelector("[role=progressbar], [role=img], svg")'), true, 'a sparkline or progress is drawn');
  // The form is a modal on the list, not a route.
  await page.click('#sprint-new');
  await page.wait('!!document.querySelector("[role=dialog] form, [role=dialog] #sprint-form")', 'the form in a dialog');
  assert.ok(new URL(await page.evaluate('location.href')).pathname === '/sprints', 'the address stays /sprints');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]")', 'the dialog to close');
  await goto(page, `${server.url}/sprints/new`);
  await see(page, 'This page does not exist');
  // Edit a planned sprint from its plan page in the modal; the version moves on, and an old version is refused.
  const planned = listed.items.filter(s => s.state === 'planned').sort((a, b) => a.id - b.id)[0];
  await goto(page, `${server.url}/sprints/${planned.id}/plan`);
  await page.wait('!!document.querySelector("#sprint-edit")', 'the edit button');
  await page.click('#sprint-edit');
  await page.wait('!!document.querySelector("[role=dialog] #sprint-save")', 'the form');
  const nameId = await page.evaluate(`Array.from(document.querySelectorAll('[role=dialog] label')).find(l => l.innerText.trim().startsWith('Name')).htmlFor`);
  await page.text(`[id="${nameId}"]`, 'Renamed in the modal');
  await page.click('#sprint-save');
  await page.wait(`(async () => (await (await fetch('/api/sprints/${planned.id}')).json()).name === 'Renamed in the modal')()`, 'the new name');
  const after = (await api(server.url, ada, 'GET', `/api/sprints/${planned.id}`)).body;
  assert.equal(after.version, planned.version + 1);
  const stale = await api(server.url, ada, 'PUT', `/api/sprints/${planned.id}`, { name: 'Late', version: planned.version });
  assert.equal(stale.status, 409);
  await page.wait('!document.querySelector("[role=dialog]")', 'the dialog to close after saving');
  assert.deepEqual(problems(page, refusals), []);
});

test('S20 backlog: WEB in one grouped table, the group footers equal the API, drawn fast', { timeout: 200000 }, async () => {
  const ada = await apiSignIn(server.url, people.ada);
  const projects = (await api(server.url, ada, 'GET', '/api/projects?pageSize=100')).body.items;
  const web = projects.find(p => p.key === 'WEB');
  const answer = (await api(server.url, ada, 'GET', `/api/projects/${web.id}/backlog`)).body;
  assert.ok(answer.items.length > 20);
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.ada);
  await goto(page, `${server.url}/backlog`);
  // The table draws skeleton rows while it loads: only a row with an issue key is a row of the answer.
  await page.wait('Array.from(document.querySelectorAll("tbody tr, [role=row]")).filter(r => /WEB-\\d+/.test(r.innerText)).length > 5', 'the rows of the backlog');
  const drawn = await page.evaluate('(() => { const r = performance.getEntriesByType("resource").filter(e => e.name.includes("/backlog")).pop(); return r ? performance.now() - r.responseEnd : -1; })()');
  assert.ok(drawn >= 0 && drawn < 500, `the backlog draws in ${drawn} ms`);
  await see(page, `${answer.total} issues, ${answer.points} points`);
  // Group by priority: a group row for each priority with its count and the sum of points.
  await page.evaluate('Array.from(document.querySelectorAll("#backlog-group label, #backlog-group button, #backlog-group [role=radio], label, button")).find(e => e.textContent.trim() === "Priority").click()');
  const byPriority = {};
  for (const row of answer.items) {
    const p = byPriority[row.priority] ??= { count: 0, points: 0 };
    p.count++; p.points += row.estimate;
  }
  const names = { urgent: 'Urgent', high: 'High', medium: 'Medium', low: 'Low' };
  await page.wait('/(Urgent|High|Medium|Low)\\s+\\d+ rows/.test(document.body.innerText)', 'the group rows');
  const groups = await page.evaluate('Array.from(document.body.innerText.matchAll(/(Urgent|High|Medium|Low)\\s+(\\d+) rows\\s+SUM\\s*(\\d+)/g)).map(m => [m[1], Number(m[2]), Number(m[3])])');
  assert.ok(groups.length >= 2, `group rows are drawn: ${JSON.stringify(groups)}`);
  for (const [name, count, points] of groups) {
    const sums = byPriority[Object.keys(names).find(k => names[k] === name)];
    assert.deepEqual([count, points], [sums.count, sums.points], `the group ${name}`);
  }
  assert.deepEqual(problems(page, refusals), []);
});

test('a lead plans only the sprints of their own projects, and the plan can be read (tracker-2-2, 1-14, 2-8)', { timeout: 240000 }, async () => {
  const tora = { email: 'tora@northwind.test', password: 'tracker-lead-2' };
  const cookie = await apiSignIn(server.url, tora);
  const planned = (await api(server.url, cookie, 'GET', '/api/sprints?pageSize=100')).body.items.find(s => s.state === 'planned' && s.projectKey === 'WEB');
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, tora);
  await goto(page, `${server.url}/sprints/${planned.id}/plan`);
  await see(page, 'Those who lead the project plan it.');
  assert.equal(await page.evaluate('!!document.querySelector("#sprint-edit, #sprint-start, [id^=plan-remove-]")'), false, 'nothing Tora may not do');
  await goto(page, `${server.url}/sprints`);
  await page.wait('!!document.querySelector("tbody a")', 'the list');
  // A new sprint only in a project of her own: WEB, the current one, is neither chosen nor offered.
  if (await page.evaluate('!!document.querySelector("#sprint-new")')) {
    await page.click('#sprint-new');
    await page.wait('!!document.querySelector("[role=dialog] [role=combobox]")', 'the form');
    await page.click('[role=dialog] [role=combobox]');
    await page.wait('!!document.querySelector("[role=option]")', 'the projects');
    assert.equal(await page.evaluate('document.querySelector("[role=dialog]").innerText.includes("WEB")'), false, 'WEB is not offered');
  }
  // Ivar leads WEB: key, title and estimate of an issue in the sprint are all in sight.
  const ada = await apiSignIn(server.url, people.ada);
  const issue = (await api(server.url, ada, 'GET', `/api/issues?sprint=${planned.id}&pageSize=100`)).body.items.find(i => i.estimate > 1 && i.type !== 'epic');
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.ivar);
  await goto(page, `${server.url}/sprints/${planned.id}/plan`);
  await page.wait(`!!document.querySelector('#plan-remove-${issue.key}')`, 'the issue in the plan');
  const seen = await page.evaluate(`(() => {
    const item = document.querySelector('#plan-remove-${issue.key}').closest('li, [role=listitem]');
    const key = item.querySelector('a');
    const box = item.querySelector('[role=combobox]');
    return { lines: key.getClientRects().length, width: box.getBoundingClientRect().width, clipped: [box, ...box.querySelectorAll("*")].some(e => e.scrollWidth > e.clientWidth + 1 && e.clientWidth > 1), text: item.innerText };
  })()`);
  assert.equal(seen.lines, 1, 'the key is on one line');
  assert.ok(seen.width >= 80 && !seen.clipped && seen.text.includes(`${issue.estimate} points`), JSON.stringify(seen));
  assert.deepEqual(problems(page, refusals), []);
});

test('Escape asks before a typed sprint is dropped (tracker-2-7)', { timeout: 180000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.ivar);
  await goto(page, `${server.url}/sprints`);
  await page.wait('!!document.querySelector("#sprint-new")', 'the button');
  await page.click('#sprint-new');
  await page.wait('!!document.querySelector("[role=dialog] textarea")', 'the form');
  await page.text('[role=dialog] textarea', 'A goal worth keeping');
  await page.key('Escape');
  await see(page, 'Discard the changes?');
  await clickInDialog('Keep editing');
  await page.wait('!document.body.innerText.includes("Discard the changes?")', 'the question to close');
  assert.equal(await page.evaluate('document.querySelector("[role=dialog] textarea").value'), 'A goal worth keeping');
  // The question gives the focus back two frames after it closes; a key before that reaches no dialog.
  await page.wait('!!document.activeElement.closest("[role=dialog]")', 'the focus back in the form');
  await page.key('Escape');
  await see(page, 'Discard the changes?');
  await clickInDialog('Discard');
  await page.wait('!document.querySelector("[role=dialog], [role=alertdialog]")', 'both to close');
  assert.deepEqual(problems(page, refusals), []);
});

test('a sprint is planned, edited and started on one page without a reload (tracker-r-1)', { timeout: 240000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.ivar);
  const ivar = await apiSignIn(server.url, people.ivar);
  const sprints = (await api(server.url, ivar, 'GET', '/api/sprints?pageSize=100')).body.items;
  const planned = sprints.find(s => s.state === 'planned' && !sprints.some(o => o.state === 'active' && o.projectId === s.projectId)) ?? sprints.find(s => s.state === 'planned');
  for (const running of sprints.filter(s => s.state === 'active' && s.projectId === planned.projectId)) {
    assert.equal((await api(server.url, ivar, 'POST', `/api/sprints/${running.id}/close`, {})).status, 200);
  }
  const now = async () => (await api(server.url, ivar, 'GET', `/api/sprints/${planned.id}`)).body;
  const issues = async () => (await api(server.url, ivar, 'GET', `/api/issues?sprint=${planned.id}&pageSize=200`)).body.total;
  await goto(page, `${server.url}/sprints/${planned.id}/plan`);
  await page.wait('document.querySelectorAll("tbody input[type=checkbox]").length > 0', 'the backlog');
  const before = await issues();
  await page.click('tbody input[type=checkbox]');
  await page.click('#plan-add');
  await page.wait('!!document.querySelector("#plan-undo")', 'the issue in the sprint');
  assert.equal(await issues(), before + 1);
  // The first write of the page after the first write of the plan: each has its own Idempotency-Key.
  await page.click('main button', 'Edit');
  await page.wait('!!document.querySelector("[role=dialog] #sprint-save")', 'the form');
  const goal = await page.evaluate('Array.from(document.querySelectorAll("[role=dialog] label")).find(l => l.innerText.trim().startsWith("Goal")).htmlFor');
  await page.text(`[id="${goal}"]`, 'Planned in one go');
  await page.click('#sprint-save');
  await page.wait('!document.querySelector("[role=dialog]")', 'the form to close');
  assert.equal((await now()).goal, 'Planned in one go');
  await page.click('main button', 'Start sprint');
  await page.wait('!!document.querySelector("[role=alertdialog]")', 'the question');
  await clickInDialog('Start sprint');
  await page.wait('!document.querySelector("[role=alertdialog]")', 'the sprint to start');
  assert.equal((await now()).state, 'active');
  assert.deepEqual(problems(page, refusals), []);
});

test('a person without a project chooses one on the backlog, and works in it from then on (tracker-f1-2)', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.vera);
  const current = async () => (await api(server.url, cookie, 'GET', '/api/session')).body.currentProject;
  assert.equal(await current(), null, 'Vera works in no project yet');
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.vera);
  await page.click('nav a[href="/backlog"]');
  await see(page, 'Choose a project');
  for (const key of ['WEB', 'API']) {
    await page.click('#backlog-project');
    await page.click('[role=option]', `${key} · ${key === 'WEB' ? 'Web Platform' : 'Public API'}`);
    await page.wait(`document.querySelector('h1').textContent.trim() === 'Backlog ${key}' && !!document.querySelector('a[href^="/issues/${key}-"]')`, `the backlog of ${key}`);
    await page.wait('document.activeElement.id === "backlog-project"', 'the focus in the field');
    await page.wait(`(async () => (await (await fetch('/api/session')).json()).currentProject === '${key}')()`, 'the project on the server');
  }
  await goto(page, server.url + '/backlog');
  await page.wait(`document.querySelector('h1')?.textContent.trim() === 'Backlog API'`, 'the same project after a reload');
  assert.deepEqual(problems(page, refusals), []);
});

test('the keyboard stays in the plan when issues move in and out (tracker-f1-3)', { timeout: 240000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, people.ivar);
  const ivar = await apiSignIn(server.url, people.ivar);
  const planned = (await api(server.url, ivar, 'GET', '/api/sprints?pageSize=100')).body.items.find(s => s.state === 'planned' && ['WEB', 'API'].includes(s.projectKey));
  await goto(page, `${server.url}/sprints/${planned.id}/plan`);
  await page.wait('document.querySelectorAll("tbody input[type=checkbox]").length > 2', 'the backlog');
  const inSprint = async () => (await api(server.url, ivar, 'GET', `/api/issues?sprint=${planned.id}&pageSize=1`)).body.total;
  const start = await inSprint();
  const enter = async (id, expected, total) => {
    await page.wait(`!!document.getElementById('${id}')`, id);
    await page.evaluate(`document.getElementById('${id}').focus()`);
    await page.key('Enter');
    await page.wait(`(async () => (await (await fetch('/api/issues?sprint=${planned.id}&pageSize=1')).json()).total === ${total})()`, `${total} issues`);
    await page.wait(`document.activeElement.id === '${expected}'`, `the focus on ${expected}`);
  };
  await page.evaluate(`Array.from(document.querySelectorAll('tbody input[type=checkbox]')).slice(0, 2).forEach((e, i) => e.setAttribute('data-tick', i))`);
  for (const i of [0, 1]) await page.click(`[data-tick="${i}"]`);
  await enter('plan-add', 'plan-backlog-scroll', start + 2);
  await enter('plan-undo', 'plan-undo', start);
  await enter('plan-undo', 'plan-undo', start + 2);
  await page.wait('document.querySelectorAll("[id^=plan-remove-]").length > 1', 'the sprint');
  const [first, second] = await page.evaluate('Array.from(document.querySelectorAll("[id^=plan-remove-]")).map(e => e.id)');
  await enter(first, second, start + 1);
  assert.deepEqual(problems(page, refusals), []);
});
