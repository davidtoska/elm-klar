// Pulse browser file, slice X15: the rotation editor and the escalation policy editor. A monthly repeat is refused at
// the row; the preview marks the days the server's shifts start on, with the people in the chosen order; a schedule
// that leaves hours uncovered is saved and lists them; a policy with a schedule and a person; a second editor meets the
// conflict; and who may not come in.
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

const pathIs = (path) => page.wait(`location.pathname === ${JSON.stringify(path)}`, `the address ${path}`);
const pressRadio = async (name) => page.click(await s.mark(`Array.from(document.querySelectorAll('label')).filter(e => e.getClientRects().length > 0).find(e => e.innerText.trim() === ${JSON.stringify(name)})`, `the choice "${name}"`));
// The members field stays open between picks: type, press the option.
async function addPerson(name) {
  await s.press('field', 'Layer 1, People');
  await page.send('Input.insertText', { text: name });
  const marked = await s.mark(`Array.from(document.querySelectorAll('[role=option]')).find(o => o.innerText.includes(${JSON.stringify(name)}))`, `the option "${name}"`);
  await page.click(marked);
  await page.key('Escape');
  await page.wait(`document.querySelectorAll('[role=option]').length === 0`, 'the list to close');
}
const handoffs = () => page.evaluate(`Array.from(document.querySelectorAll('[aria-label="Next handoffs"] li, [aria-label="Next handoffs"] [role=listitem]')).map(e => e.innerText.replace(/\\s+/g, ' ').trim())`);

const inView = (id) => page.wait(`(e => e?.id === "${id}" && e.getBoundingClientRect().top >= 0 && e.getBoundingClientRect().bottom <= innerHeight && e.contains(document.elementFromPoint(e.getBoundingClientRect().x + 20, e.getBoundingClientRect().y + 6)))(document.activeElement)`, `the focus on ${id}, in view`);

let made;

test('X15 a rotation: monthly refused at the row, two people in the chosen order, and the preview is what the server gives', { timeout: 150000 }, async () => {
  await s.signIn('lead');
  await s.open('/oncall');
  await s.press('link', 'New schedule');
  await pathIs('/oncall/schedules/new');
  await s.fill('Name', 'Payments weekends');
  await s.fill('Layer 1, Name', 'Every second week');
  await pressRadio('Monthly');
  await s.see('A rotation is daily or weekly. Choose Daily or Weekly.');
  await page.click('#schedule-save');
  await page.wait('document.activeElement !== document.body', 'the summary');
  assert.equal(await s.where(), '/oncall/schedules/new', 'nothing is saved');
  assert.equal((await s.call('GET', '/schedules')).body.items.some((x) => x.name === 'Payments weekends'), false);
  await pressRadio('Weekly');
  await s.gone('A rotation is daily or weekly.');
  await addPerson('Aisha Rahman');
  await addPerson('Jonas Økland');
  await s.press('button', 'Move Jonas Økland up');
  await page.wait(`Array.from(document.querySelectorAll('[aria-label="Next handoffs"] *')).some(e => e.innerText?.trim() === 'Jonas Økland')`, 'the preview');
  await checkPage(page, 'the rotation editor');
  // Sunday 13 December is today and the first day: Jonas first, then Aisha a week later.
  const drawn = await handoffs();
  assert.match(drawn[0], /^Jonas Økland .*13 December 2026 09:00/);
  assert.match(drawn[1], /^Aisha Rahman .*20 December 2026 09:00/);
  await page.click('#schedule-save');
  await s.see('Saved Payments weekends.');
  // Before the first handoff at 09:00 nobody is on call, but it is past noon: no gap, so the schedule opens.
  await page.wait('/^\\/oncall\\/schedules\\/\\d+$/.test(location.pathname)', 'the new schedule');
  made = Number((await s.where()).split('/').pop());
  const from = Date.parse('2026-12-12T23:00:00Z');
  const shifts = (await s.call('GET', `/schedules/${made}/shifts?from=${from}&to=${from + 40 * 86400000}`)).body.layers[0].shifts;
  const served = shifts.slice(0, 5).map((x) => [x.user.name, new Intl.DateTimeFormat('en-GB', { timeZone: 'Europe/Oslo', day: 'numeric', month: 'long', year: 'numeric' }).format(x.startsAt)]);
  served.forEach(([who, day], i) => assert.ok(drawn[i].startsWith(who) && drawn[i].includes(day), `${drawn[i]} is ${who} on ${day}`));
  s.clean();
});

test('X15 a gap: office hours are saved, the hours without anyone are listed, and the link opens the schedule', { timeout: 120000 }, async () => {
  await s.signIn('lead');
  await s.open(`/oncall/schedules/${made}`);
  await s.press('link', 'Edit');
  await pathIs(`/oncall/schedules/${made}/edit`);
  await s.fill('Layer 1, On call only from', '08:00');
  await page.key('Tab');
  await page.click('#schedule-save');
  await s.see('Give both times, or neither.');
  await s.fill('Layer 1, On call only until', '16:00');
  await page.key('Tab');
  await page.click('#schedule-save');
  await page.wait('!!document.getElementById("schedule-gaps")', 'the list of gaps');
  const list = await page.evaluate('document.getElementById("schedule-gaps").innerText');
  assert.match(list, /Nobody is on call in these periods/);
  assert.match(list, /and \d+ more/);
  // each period, and what stands around them, on a line of its own
  const lines = list.split('\n').map((x) => x.trim()).filter(Boolean);
  assert.equal(lines.filter((x) => /^[\d-]+ \d\d:\d\d – [\d-]+ \d\d:\d\d$/.test(x)).length, 6, list);
  assert.equal((await s.call('GET', `/schedules/${made}`)).body.layers[0].restrictTo, 16 * 60);
  await page.click('#open-schedule');
  await pathIs(`/oncall/schedules/${made}`);
  s.clean();
});

test('X15 a policy: a schedule, then a person; edited; a save over someone else\'s meets the conflict', { timeout: 150000 }, async () => {
  await s.signIn('lead');
  await s.open('/oncall');
  await s.press('link', 'New escalation policy');
  await pathIs('/oncall/policies/new');
  await s.fill('Name', 'Payments nights');
  await page.click('#policy-save');
  await s.see('Level 1, Schedule');
  assert.equal(await s.where(), '/oncall/policies/new', 'a level without a schedule is not saved');
  await s.choose('Level 1, Schedule', 'Payments primary');
  await s.press('button', 'Add level');
  // the focus is in the first field of the new level: who is paged
  await page.wait('/target|page/i.test(document.activeElement?.id ?? "") && !/wait/.test(document.activeElement.id)', 'the focus in Page of level 2');
  await s.choose('Level 2, Page', 'A person');
  await s.choose('Level 2, Person', 'Marcus Lindqvist');
  await checkPage(page, 'the policy editor');
  await page.click('#policy-save');
  await pathIs('/oncall');
  await s.see('Payments nights');
  const policy = (await s.call('GET', '/policies')).body.items.find((p) => p.name === 'Payments nights');
  assert.deepEqual(policy.levels.map((x) => [x.targetKind, x.scheduleName || x.userName, x.delayMinutes]), [['schedule', 'Payments primary', 10], ['user', 'Marcus Lindqvist', 10]]);
  await s.press('link', 'Edit Payments nights');
  await pathIs(`/oncall/policies/${policy.id}/edit`);
  await page.wait('!!document.getElementById("policy-save")', 'the form');
  const admin = await s.other('admin');
  const body = { name: 'Payments nights', teamId: policy.teamId, repeat: 3, version: policy.version, levels: policy.levels.map((x) => ({ delayMinutes: 7, targetKind: x.targetKind, scheduleId: x.scheduleId, userId: x.userId })) };
  assert.equal((await admin('PUT', `/policies/${policy.id}`, body)).status, 200);
  await s.fill('Name', 'Payments by night');
  await page.click('#policy-save');
  await page.wait('!!document.getElementById("use-theirs")', 'the conflict');
  await inView('edit-conflict');
  await page.click('#use-theirs');
  await page.wait('document.activeElement?.id === "policy-name"', 'the focus in the form when the choice is gone');
  await page.wait(`Array.from(document.querySelectorAll('input')).some(i => i.value === '7')`, 'the other version');
  await s.fill('Name', 'Payments by night');
  await page.click('#policy-save');
  await pathIs('/oncall');
  const saved = (await s.call('GET', `/policies/${policy.id}`)).body;
  assert.deepEqual([saved.name, saved.repeat, saved.levels[0].delayMinutes], ['Payments by night', 3, 7]);
  s.clean(/status of 409/);
});

test('pulse-g1-2: a conflict met at Save, at the bottom of the form, comes into view with the focus, also a second time', { timeout: 150000 }, async () => {
  await s.signIn('lead');
  const lead = await s.other('admin');
  try {
    for (const [width, height] of [[1280, 900], [390, 844]]) {
      await page.setViewport(width, height, { mobile: width === 390 });
      const schedule = (await lead('GET', '/schedules/1')).body;
      await s.open('/oncall/schedules/1/edit');
      await s.fill('Name', 'Mine');
      const { name, teamId, timeZone, version, layers } = schedule;
      const saved = await lead('PUT', '/schedules/1', { name, teamId, timeZone, version, description: `Theirs at ${width}`, layers: layers.map((x) => ({ name: x.name, rrule: x.rrule, handoffMinute: x.handoffMinute, startsOn: x.startsOn, endsOn: x.endsOn ?? null, restrictFrom: x.restrictFrom ?? null, restrictTo: x.restrictTo ?? null, members: x.members.map((m) => m.id) })) });
      assert.equal(saved.status, 200, JSON.stringify(saved.body));
      for (let i = 0; i < 2; i++) {
        await page.click('#schedule-save');
        await inView('edit-conflict');
      }
      const policy = (await lead('GET', '/policies/1')).body;
      await s.open('/oncall/policies/1/edit');
      await s.fill('Name', 'Mine');
      assert.equal((await lead('PUT', '/policies/1', { name: `Theirs at ${width}`, teamId: policy.teamId, repeat: policy.repeat, version: policy.version, levels: policy.levels.map((x) => ({ delayMinutes: x.delayMinutes, targetKind: x.targetKind, scheduleId: x.scheduleId, userId: x.userId })) })).status, 200);
      for (let i = 0; i < 2; i++) {
        await page.click('#policy-save');
        await inView('edit-conflict');
      }
    }
  } finally {
    await page.setViewport(1280, 900, {});
  }
  s.clean(/status of 409/);
});

test('QA f1-4: a new layer repeats daily; one that does not repeat is told that a rotation is daily or weekly', { timeout: 90000 }, async () => {
  await s.signIn('lead');
  await s.open('/oncall/schedules/new');
  await s.fill('Name', 'Nights');
  await s.fill('Layer 1, Name', 'First line');
  await addPerson('Aisha Rahman');
  const chosen = () => page.evaluate(`Array.from(document.querySelectorAll('label')).find(e => e.innerText.trim() === 'Daily').querySelector('input')?.checked ?? document.getElementById(Array.from(document.querySelectorAll('label')).find(e => e.innerText.trim() === 'Daily').htmlFor)?.checked`);
  assert.equal(await chosen(), true, 'Daily from the start');
  await pressRadio('Does not repeat');
  await page.click('#schedule-save');
  await s.see('A rotation is daily or weekly. Choose Daily or Weekly.');
  assert.ok(!(await page.evaluate('/Repeat: Required/.test(document.body.innerText)')), 'not "Required"');
  s.clean();
});

test('X15 who may: a lead cannot change another team\'s schedule, and the other roles have no way in', { timeout: 120000 }, async () => {
  await s.signIn('lead');
  await s.open('/oncall/schedules/2');
  await s.see('Owned by team Platform');
  await s.open('/oncall/schedules/2/edit');
  await page.wait('!!document.getElementById("not-your-team")', 'whose it is');
  assert.equal(await page.evaluate('!!document.getElementById("schedule-form")'), false);
  for (const role of ['engineer', 'comms', 'viewer']) {
    await s.signIn(role);
    await s.open('/oncall');
    await s.see('Payments primary');
    assert.equal(await s.has('link', 'New schedule'), false, `${role} is offered no new schedule`);
    assert.equal(await page.evaluate('!!document.querySelector("[id^=edit-policy-]")'), false);
    await s.open('/oncall/schedules/new');
    await s.see('oncall.edit');
    await s.open('/oncall/policies/1/edit');
    await s.see('oncall.edit');
  }
  await s.signIn('admin');
  await s.open('/oncall/schedules/2/edit');
  await page.wait('!!document.getElementById("schedule-form")', 'the form for the administrator');
  s.clean();
});

// Two people save the same thing, and nobody's change is lost without a word (pulse-g2-1): the members of a team, seen
// from the team and from the person; an incident's title; a panel's query. The notice has to be seen where the person
// stands, and a second press must not undo what the other person did.
const wordsOf = (id) => page.evaluate(`document.getElementById(${JSON.stringify(id)}).innerText.replace(/\\s+/g, ' ')`);
// The two lists of the chooser: the people, and those in the team.
const list = (n) => `document.querySelectorAll('#team-members-group [role=listbox]')[${n}]`;
const inTeam = () => page.evaluate(`${list(1)}.innerText`);

async function move(name, from) {
  await page.click(await s.mark(`Array.from(${list(from)}?.querySelectorAll('[role=option]') ?? []).find(o => o.innerText.includes(${JSON.stringify(name)}))`, `${name} in the list`));
  await s.press('button', from === 1 ? 'Move selected to “People”' : 'Move selected to “In the team”');
  await page.wait(`${list(1 - from)}.innerText.includes(${JSON.stringify(name)})`, `${name} moved`);
}

const teamOf = async (as, key) => (await as('GET', '/teams')).body.items.find((t) => t.key === key);
const names = async (as, key) => (await teamOf(as, key)).members.map((m) => m.name).sort();
async function putMembers(as, key, change) {
  const team = await teamOf(as, key);
  const saved = await as('PUT', `/teams/${team.id}/members`, { version: team.version, members: change(team.members).map((m) => ({ userId: m.userId ?? m.id, isLead: m.isLead ?? false })) });
  assert.equal(saved.status, 200, JSON.stringify(saved.body));
}

test('pulse-g2-1: a team somebody else changed: the notice is seen and says what they did, and the next Save keeps it', { timeout: 200000 }, async () => {
  await s.signIn('admin');
  const other = await s.other('admin');
  try {
    for (const [key, name, width, height] of [['payments', 'Payments', 390, 844], ['platform', 'Platform', 1280, 700]]) {
      await page.setViewport(width, height, { mobile: width === 390 });
      await s.open('/admin/teams');
      await page.click(`#team-${key}`);
      await s.see(`Members of ${name}`);
      const before = await names(other, key);
      const outside = (await other('GET', '/users?active=1&pageSize=200')).body.items.filter((u) => !before.includes(u.name));
      const [theyAdd, iAdd] = outside;
      const members = (await teamOf(other, key)).members;
      const [iRemove, theyRemove] = [members.at(-1).name, members.at(-2).name];
      await move(iRemove, 1);
      await move(iAdd.name, 0);
      await putMembers(other, key, (all) => [...all.filter((m) => m.name !== theyRemove).map((m, i) => ({ ...m, isLead: m.isLead || i === 0 })), { ...theyAdd, isLead: true }]);
      const theirs = await names(other, key);
      await page.click('#team-save');
      await inView('team-problem');
      const words = await wordsOf('team-problem');
      assert.match(words, /Someone else changed this team first/);
      assert.ok(words.includes(`Added: ${theyAdd.name} (lead)`) && words.includes(`Removed: ${theyRemove}`), words);
      assert.deepEqual(await names(other, key), theirs, 'nothing is saved yet');
      const shown = await inTeam();
      assert.ok(shown.includes(theyAdd.name) && shown.includes(iAdd.name) && !shown.includes(theyRemove) && !shown.includes(iRemove), shown);
      await page.click('#team-save');
      await s.see(`Saved the members of ${name}.`);
      assert.deepEqual(await names(other, key), [...theirs.filter((n) => n !== iRemove), iAdd.name].sort(), 'both people\'s changes');
      assert.equal((await teamOf(other, key)).members.find((m) => m.name === theyAdd.name).isLead, true, 'the lead they set');
      assert.equal(await page.evaluate('!!document.getElementById("team-problem")'), false, 'the notice is over');
    }
  } finally {
    await page.setViewport(1280, 900, {});
  }
  s.clean(/status of 409/);
});

test('pulse-g2-1: a team changed from a person\'s page meanwhile, and a person changed from the team\'s', { timeout: 150000 }, async () => {
  await s.signIn('admin');
  const other = await s.other('admin');
  // the person is added to the team on the person's own page
  await s.open('/admin/teams');
  await page.click('#team-checkout');
  await s.see('Members of Checkout');
  const team = await teamOf(other, 'checkout');
  await move(team.members.at(-1).name, 1);
  const { id } = (await other('GET', '/users?active=1&pageSize=200')).body.items.find((u) => !team.members.some((m) => m.userId === u.id));
  const outside = (await other('GET', `/users/${id}`)).body;
  const teamsOf = (u) => u.teams.map((t) => ({ teamId: t.id, isLead: t.isLead }));
  const put = (u, teams) => other('PUT', `/users/${u.id}`, { name: u.name, email: u.email, role: u.role, title: u.title, timeZone: u.timeZone, teams, version: u.version });
  const added = await put(outside, [...teamsOf(outside), { teamId: team.id, isLead: false }]);
  assert.equal(added.status, 200, JSON.stringify(added.body));
  await page.click('#team-save');
  await inView('team-problem');
  assert.ok((await wordsOf('team-problem')).includes(`Added: ${outside.name}`));
  await page.click('#team-save');
  await s.see('Saved the members of Checkout.');
  assert.ok((await names(other, 'checkout')).includes(outside.name), 'still in the team');
  // the person is taken out of the team on the team's page while their own page is open
  await s.open(`/admin/users/${outside.id}/edit`);
  await page.wait('!!document.getElementById("user-save")', 'the form');
  await putMembers(other, 'checkout', (all) => all.filter((m) => m.name !== outside.name));
  await s.fill('Job title', 'Conflict tester');
  await page.click('#user-save');
  await inView('user-conflict');
  await s.press('button', 'Apply resolved values');
  await s.see(`Saved ${outside.name}`);
  assert.equal((await names(other, 'checkout')).includes(outside.name), false, 'still out of the team');
  s.clean(/status of 409/);
});

test('pulse-g2-1: an incident somebody else renamed while the title was edited is not renamed back without a word', { timeout: 150000 }, async () => {
  await s.signIn('engineer');
  const other = await s.other('lead');
  const made = (await s.call('POST', '/incidents', { title: 'Slow checkout', severity: 'sev3', serviceKey: 'checkout' })).body;
  const title = async () => (await other('GET', `/incidents/${made.number}`)).body.title;
  const rename = async (to) => assert.equal((await other('PATCH', `/incidents/${made.number}`, { title: to, version: (await other('GET', `/incidents/${made.number}`)).body.version })).status, 200);
  await s.open(`/incidents/${made.number}`);
  await page.click('#incident-title-display');
  await page.text('#incident-title', 'Checkout is slow in Norway');
  await rename('Checkout times out');
  await page.key('Enter');
  await s.see('Someone else renamed it first: It is now “Checkout times out”.');
  assert.equal(await title(), 'Checkout times out');
  // knowing it, the person may still choose their own
  await s.press('button', 'Try again');
  await page.wait('document.querySelector("h1").innerText.includes("Checkout is slow in Norway")', 'the title in the header');
  assert.equal(await title(), 'Checkout is slow in Norway');
  // and cancel keeps theirs
  await page.click('#incident-title-display');
  await page.text('#incident-title', 'Checkout fails');
  await rename('Payments are declined');
  await page.key('Enter');
  await s.see('Someone else renamed it first: It is now “Payments are declined”.');
  await s.press('button', 'Cancel');
  await page.wait('document.getElementById("incident-title-display").innerText.includes("Payments are declined")', 'their title in the field');
  assert.equal(await title(), 'Payments are declined');
  // a change of something else is no reason to lose the title
  await page.click('#incident-title-display');
  await page.text('#incident-title', 'Checkout fails');
  const { version } = (await other('GET', `/incidents/${made.number}`)).body;
  assert.equal((await other('PATCH', `/incidents/${made.number}`, { severity: 'sev2', version })).status, 200);
  await page.key('Enter');
  await s.see('The title is as it was. Try again to save yours.');
  await s.press('button', 'Try again');
  await page.wait('document.querySelector("h1").innerText.includes("Checkout fails")', 'the own title in the header');
  assert.equal((await other('GET', `/incidents/${made.number}`)).body.severity, 'sev2', 'and their severity');
  s.clean(/status of 409/);
});

test('pulse-g2-1: a panel somebody else gave another query is not overwritten without a word', { timeout: 150000 }, async () => {
  await s.signIn('admin');
  const other = await s.other('admin');
  const row = (await other('GET', '/dashboards')).body.items[0];
  const read = async () => (await other('GET', `/dashboards/${row.id}`)).body;
  const before = await read();
  await s.open(`/dashboards/${row.id}/edit`);
  await page.click(await s.mark(`Array.from(document.querySelectorAll('main a[href*="/explore?"]')).find(a => a.getClientRects().length)`, 'the way to the query of a panel'));
  await page.wait('!!document.getElementById("update-panel")', 'the explorer for the panel');
  const id = Number(await page.evaluate('new URLSearchParams(location.search).get("panel")'));
  const panel = before.panels.find((p) => p.id === id);
  const metric = panel.metric === 'latency_p95' ? 'request_rate' : 'latency_p95';
  const body = { title: before.title, description: before.description, version: before.version, panels: before.panels.map((p) => (p.id === id ? { ...p, metric } : p)) };
  const saved = await other('PUT', `/dashboards/${row.id}`, body);
  assert.equal(saved.status, 200, JSON.stringify(saved.body));
  await page.click('#update-panel');
  await s.see('Someone else changed the query of this panel first.');
  assert.equal((await read()).panels.find((p) => p.id === id).metric, metric, 'their query stands');
  s.clean(/status of 409/);
});
