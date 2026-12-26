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
