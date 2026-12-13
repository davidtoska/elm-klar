import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { browser } from './lib/browser.mjs';
import { startCalendar } from './lib/calendar.mjs';

test('workplace: large SQL pages, keyboard search, task workflow, invitations and six sign-in personas', { timeout: 300000 }, async t => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-workplace-browser-'));
  const server = await startCalendar({ db: path.join(directory, 'company.sqlite'), prefix: '/calendar-app' });
  // 5000 employees and 30000 tasks from SQL take longer than 12 s under a parallel test run.
  const b = await browser({ waitMs: 90000 });
  t.after(async () => {
    await b.close(); await server.close();
    assert.equal(path.dirname(directory), path.resolve(os.tmpdir()));
    assert.ok(path.basename(directory).startsWith('klar-workplace-browser-'));
    fs.rmSync(directory, { recursive: true, force: true });
  });
  const base = server.url;
  const api = expression => b.evaluate(`fetch('api/workplace${expression}').then(r=>r.json())`);
  async function signIn(name, email) {
    await b.navigate(base + '#/workplace');
    await b.click('button', `${name} (${email})`);
    await b.wait('!!document.querySelector("#work-data [role=tab]")');
  }
  async function signOut() {
    await b.wait('Array.from(document.querySelectorAll("button")).some(e=>e.textContent.trim()==="Refresh data" && e.getAttribute("aria-disabled")!=="true")');
    await b.click('button', 'Sign out');
    await b.wait('Array.from(document.querySelectorAll("button")).some(e=>e.textContent.includes("Ada Lovelace (ada@example.com)"))');
  }
  async function findTask(id) {
    await b.click('[role=tab]', 'Tasks');
    await b.text('#work-search', id); await b.key('Enter');
    await b.wait(`document.querySelectorAll('#work-tasks tbody tr').length === 1 && document.querySelector('#work-tasks').textContent.includes(${JSON.stringify(id)})`);
    await b.click('button', 'Open task');
    await b.wait(`!!document.getElementById(${JSON.stringify('approval-' + id)})`);
  }
  await b.navigate(base);
  await b.wait('Array.from(document.querySelectorAll("button")).filter(b=>b.textContent.includes("@example.com")).length === 6');
  await signIn('Ada Lovelace', 'ada@example.com');
  let data = await api('');
  assert.equal(data.stats.employees, 5006); assert.equal(data.stats.tasks, 30000);
  assert.equal(data.tasks.length, 25);
  await b.text('#work-title', 'Browser enterprise delivery');
  await b.text('#work-project', 'Browser operations');
  await b.click('#work-assignee');
  await b.text('#work-assignee-search', 'Cleo');
  await b.wait('Array.from(document.querySelectorAll("[role=option]")).some(e=>e.textContent.includes("Cleo Berg"))');
  await b.key('ArrowDown'); await b.key('Enter');
  await b.text('#work-due', '2026-11-04');
  await b.click('button', 'Create task');
  await b.wait('document.body.textContent.includes("Saved.")');
  data = await api('?q=Browser%20enterprise%20delivery');
  assert.equal(data.total, 1); const task = data.tasks[0];
  assert.equal(task.assignee, 'cleo@example.com');
  await findTask(task.id);
  await b.click('#work-calendar'); await b.key('ArrowDown'); await b.key('Enter');
  await b.click('button', 'Schedule deadline & invite assignee');
  await b.wait('document.body.textContent.includes("Deadline scheduled; assignee invited")');
  await b.click('[role=tab]', 'Employees');
  await b.text('#work-people-search', 'Engineering'); await b.key('Enter');
  await b.wait('!!document.querySelector("#work-employees tbody tr")');
  data = await api('?people=Engineering');
  assert.ok(data.employeeTotal > 500); assert.ok(data.employees.every(e=>e.department === 'Engineering'));
  await signOut();
  await signIn('Cleo Berg', 'cleo@example.com');
  assert.equal(await b.evaluate('!!document.querySelector("#work-title")'), false);
  await findTask(task.id);
  const checks = await b.evaluate('Array.from(document.querySelectorAll("input[type=checkbox]")).filter(e=>!e.disabled && e.id !== "").map(e=>e.id)');
  // The task checklist and the separate "Assigned to me" filter are distinguishable by label.
  for (const index of [0, 1]) {
    await b.click(`#work-check-${task.id}-${index}`);
    await b.wait(`fetch('api/workplace?q=${task.id}').then(r=>r.json()).then(d=>d.tasks[0].checklist[${index}].done)`, `checklist ${index} persisted`);
    // Mouse click is the change; ensure the SQL response has reached Elm before the next step.
    await b.wait(`document.getElementById('work-check-${task.id}-${index}').checked && document.getElementById('work-check-${task.id}-${index}').getAttribute('aria-readonly') !== 'true'`);
    await b.wait('!document.querySelector("#work-data[aria-busy=true], #work-data [aria-busy=true]")');
  }
  assert.ok(checks.length >= 2);
  await b.wait('Array.from(document.querySelectorAll("button")).some(e=>e.textContent.trim()==="Request approval" && !e.disabled && e.getAttribute("aria-disabled")!=="true")');
  await b.click('button', 'Request approval');
  await b.wait('document.body.textContent.includes("Review queue") || !Array.from(document.querySelectorAll("button")).some(e=>e.textContent.trim()==="Request approval")');
  await signOut();
  await signIn('Bob Hansen', 'bob@example.com'); await findTask(task.id);
  await b.click('button', 'Approve');
  await b.wait('document.body.textContent.includes("Saved.")');
  await signOut();
  await signIn('Ada Lovelace', 'ada@example.com'); await findTask(task.id);
  await b.click('button', 'Approve');
  await b.wait('document.body.textContent.includes("Saved.")');
  data = await api('?q=' + task.id); assert.equal(data.tasks[0].status, 'done');
  await b.click('[role=tab]', 'Overview');
  await b.wait('!!document.querySelector("#work-title")');
  await b.wait('Array.from(document.querySelectorAll("button")).some(e=>e.textContent.trim()==="Refresh data" && e.getAttribute("aria-disabled")!=="true")');
  const badAria = await b.evaluate(String.raw`Array.from(document.querySelectorAll('[aria-controls],[aria-labelledby],[aria-describedby],[aria-activedescendant]')).flatMap(e=>['aria-controls','aria-labelledby','aria-describedby','aria-activedescendant'].flatMap(a=>(e.getAttribute(a)||'').split(/\s+/).filter(id=>id&&!document.getElementById(id))))`);
  assert.deepEqual(badAria, [], 'all ARIA references exist');
  if (process.env.KLAR_WORKPLACE_SCREENSHOT) {
    const screenshot = await b.send('Page.captureScreenshot', { format: 'png' });
    fs.writeFileSync(process.env.KLAR_WORKPLACE_SCREENSHOT, Buffer.from(screenshot.data, 'base64'));
  }
  assert.deepEqual(b.errors.filter(e=>!(e.url?.endsWith('/auth/me') && e.text?.includes('401'))), []);
});
