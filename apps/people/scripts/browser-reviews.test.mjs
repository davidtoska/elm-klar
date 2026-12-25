import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, see, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// Reviews (S19): J13 as the employee (the seeded draft self form, the manager form that stays
// hidden until a cycle is shared), and HR's cycle: audience count, launch, advance with
// unfinished forms. One server, small seed.
let server;
let page;
const employee = { email: 'employee@people.example', password: 'people-employee-1' };
const manager = { email: 'manager@people.example', password: 'people-manager-1' };
const hr = { email: 'hr@people.example', password: 'people-hr-1' };
const allowed = /status of (401|403|404|409|422)|[/]api[/](review|employees)/;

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

async function signOutIn(who) {
  await page.evaluate(`fetch('/api/session', { method: 'DELETE', headers: { 'Idempotency-Key': 'out-' + Math.random() } })`);
  await signIn(page, server.url, who, 'Home');
}

// A rating of a competency row (1 to 5): the inputs of its radio group, in order.
async function rate(row, value) {
  await page.wait(`document.querySelectorAll('#review-competencies-${row}-rating-group input').length === 5`, `the rating row ${row}`);
  await page.evaluate(`document.querySelectorAll('#review-competencies-${row}-rating-group input')[${value - 1}].click()`);
}

async function checked(group) {
  return page.evaluate(`Array.from(document.querySelectorAll('#${group} input')).findIndex(i => i.checked) + 1`);
}

test('J13 Review: the employee saves a draft, a failed submit keeps it, then submits and the form is read-only', { timeout: 240000 }, async () => {
  const cookie = await sessionCookie(server.url, employee.email, employee.password);
  const mine = (await api(server.url, cookie, 'GET', '/api/reviews/mine')).body;
  const draft = mine.mine.find(f => f.cycleName === '2027 goals check-in');
  assert.equal(draft.status, 'draft', 'the seeded draft self form');
  await signOutIn(employee);
  await page.navigate(server.url + `/reviews/forms/${draft.id}`);
  await page.wait('document.querySelector("#submit-review")', 'the editable form');
  await rate(1, 4);
  await page.click('#save-review');
  await see(page, 'The draft was saved.');
  await page.navigate(server.url + `/reviews/forms/${draft.id}`);
  await page.wait('document.querySelector("#submit-review")', 'the form after a reload');
  assert.equal(await checked('review-competencies-1-rating-group'), 4, 'the saved rating is back');

  // A submit with rows unrated is refused by the server; what was typed stays.
  await page.evaluate(`(() => { const t = document.querySelector('textarea'); t.focus(); })()`);
  await page.send('Input.insertText', { text: 'Typed before the failed save.' });
  await page.click('#submit-review');
  await see(page, 'Rate Collaboration before submitting');
  assert.ok(!(await page.evaluate('document.body.innerText')).includes('Rate Delivery'), 'the rated one is not named');
  assert.equal(await checked('review-competencies-1-rating-group'), 4, 'the rating survives a failed submit');
  assert.ok(await page.evaluate(`Array.from(document.querySelectorAll('textarea')).some(t => t.value.includes('Typed before the failed save.'))`), 'the typed text survives a failed submit');

  for (const row of [2, 3, 4, 5]) await rate(row, 3);
  await page.evaluate(`document.querySelectorAll('#review-overall-rating-group input')[3].click()`);
  await page.click('#submit-review');
  await see(page, 'The form was submitted.');
  await page.wait('document.activeElement?.id === "review-said"', 'the focus on what was said, since the button is gone');
  await page.wait('document.querySelector("#review-readonly") && !document.querySelector("#submit-review")', 'the read-only form');
  const stored = (await api(server.url, cookie, 'GET', `/api/review-forms/${draft.id}`)).body;
  assert.equal(stored.status, 'submitted');
  assert.equal(stored.canEdit, false);
  assert.equal((await api(server.url, cookie, 'PUT', `/api/review-forms/${draft.id}`, { overall: 1 })).status, 409);
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('J13 Visibility: the manager form is hidden in the open cycle and visible in a shared one', { timeout: 240000 }, async () => {
  const hrCookie = await sessionCookie(server.url, hr.email, hr.password);
  const cookie = await sessionCookie(server.url, employee.email, employee.password);
  const forms = async cycle => (await api(server.url, hrCookie, 'GET', `/api/review-cycles/${cycle}/participants?q=Maja&pageSize=5`)).body.items[0];
  const open = await forms(4);
  const closed = await forms(3);
  assert.equal((await api(server.url, cookie, 'GET', `/api/review-forms/${open.managerFormId}`)).status, 404);
  assert.equal((await api(server.url, cookie, 'GET', `/api/review-forms/${closed.managerFormId}`)).status, 200);
  await signOutIn(employee);
  await page.navigate(server.url + `/reviews/forms/${closed.managerFormId}`);
  await page.wait('document.querySelector("h1")?.textContent.includes("Manager")', 'the manager form of the closed cycle');
  await page.wait('document.querySelector("#review-readonly")', 'its content');
  await page.navigate(server.url + `/reviews/forms/${open.managerFormId}`);
  await page.wait('!document.querySelector("#review-readonly") && !document.querySelector("#submit-review")', 'no form in the open cycle');
  await page.navigate(server.url + `/reviews/forms/${closed.selfFormId}`);
  await page.wait('document.querySelector("#review-compare")', 'self beside manager');
  await page.wait('document.querySelector("#acknowledge-review")', 'the acknowledge button');
  await page.click('#acknowledge-review');
  await see(page, 'You acknowledged the result.');
  assert.deepEqual(problems(page, allowed), []);
});

test('Cycle: the audience count equals the employee list, launch, and advancing with unfinished forms asks', { timeout: 300000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const audience = 'employmentType=permanent';
  // Those who are employed today: somebody who has left or has not started gets no form.
  const everyone = [];
  for (let n = 1; ; n++) {
    const { items } = (await api(server.url, cookie, 'GET', `/api/employees?${audience}&pageSize=100&page=${n}`)).body;
    everyone.push(...items);
    if (items.length < 100) break;
  }
  const employed = everyone.filter(e => e.status !== 'terminated' && e.hireDate <= '2026-06-10');
  const total = employed.length;
  assert.ok(total < everyone.length, 'the filter also finds people who get no form');
  const made = await api(server.url, cookie, 'POST', '/api/review-cycles', {
    name: 'Browser cycle', periodFrom: '2027-01-01', periodTo: '2027-06-30', selfDue: '2027-07-10', managerDue: '2027-07-20', calibrationDue: '2027-07-30', audience,
  });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const id = made.body.id;
  assert.equal(made.body.audienceCount, total);

  await signOutIn(hr);
  // The form shows the count the server will use, from the employee list.
  await page.navigate(server.url + `/reviews/cycles/${id}/edit`);
  await page.wait('document.querySelector("#save-cycle")', 'the cycle form');
  await see(page, `${total} matches`);
  await page.navigate(server.url + `/reviews/cycles/${id}`);
  await page.wait('document.querySelector("#advance-cycle")', 'the cycle page');
  await page.click('#advance-cycle');
  await page.wait('document.querySelector("dialog[open], [role=alertdialog], [role=dialog]")', 'the confirmation');
  await see(page, `Forms are created for ${total} people in the audience.`);
  const press = label => page.evaluate(`Array.from(document.querySelectorAll('dialog button, [role=alertdialog] button, [role=dialog] button')).find(b => b.textContent.trim() === ${JSON.stringify(label)}).click()`);
  await press('Advance');
  await page.wait('document.querySelector("#advance-cycle")?.textContent.includes("Manager review")', 'the self phase is on');
  const launched = (await api(server.url, cookie, 'GET', `/api/review-cycles/${id}`)).body;
  assert.equal((launched.cycle ?? launched).formsTotal, total + employed.filter(e => e.managerId).length, 'a self form for each person the dialog counted, and one for the manager');
  await page.click('#advance-cycle');
  await page.wait('document.querySelector("dialog[open], [role=alertdialog], [role=dialog]")', 'the second confirmation');
  await press('Advance');
  await page.wait('document.querySelector("#advance-cycle")?.textContent.includes("Calibration")', 'the manager phase is on');
  await page.click('#advance-cycle');
  await page.wait('document.querySelector("dialog[open], [role=alertdialog], [role=dialog]")', 'the confirmation with the count');
  await see(page, 'forms are not submitted');
  await press('Advance');
  await page.wait('document.querySelector("#advance-cycle")?.textContent.includes("Shared")', 'calibration is on');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('Cycle: an audience that is not finished, or that cannot be stored, is not saved', { timeout: 240000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const count = async () => (await api(server.url, cookie, 'GET', '/api/review-cycles')).body.items.length;
  const before = await count();
  await signOutIn(hr);
  await page.navigate(server.url + '/reviews/cycles/new');
  await page.wait('document.querySelector("#save-cycle")', 'the cycle form');
  await page.text('#review-cycle-name', 'Half an audience');
  for (const [field, day] of [['period-from', '2028-01-01'], ['period-to', '2028-06-30'], ['self-reviews-due', '2028-06-10'], ['manager-reviews-due', '2028-06-20'], ['calibration-due', '2028-06-30']]) {
    await page.text('#review-cycle-' + field, day);
    await page.key('Tab');
  }
  const choose = async (id, label) => {
    await page.click('#' + id);
    await page.wait(`Array.from(document.querySelectorAll('[id^="${id}-opt-"]')).some(o => o.innerText.trim() === ${JSON.stringify(label)})`, 'the option ' + label);
    await page.click(`[id^="${id}-opt-"]`, label);
  };
  const stays = async () => {
    assert.equal(await page.evaluate('location.pathname'), '/reviews/cycles/new');
    assert.equal(await count(), before, 'nothing is saved');
  };
  await page.click('#review-audience-n0-add-rule');
  await page.click('#save-cycle');
  await page.wait('document.activeElement?.id === "review-audience-n1-v0"', 'the focus on the unfinished condition');
  await stays();
  // "Any" over two fields has no query of the employee list: it would become everyone.
  await choose('review-audience-n1-v0', 'Platform');
  await page.click('#review-audience-n0-add-rule');
  await choose('review-audience-n2-field', 'Location');
  await choose('review-audience-n2-v0', 'Oslo');
  await page.click('#review-audience-n0-combinator-option-1');
  await see(page, 'Choose "All".');
  await page.click('#save-cycle');
  await stays();
  await page.click('#review-audience-n0-combinator-option-0');
  await page.wait('!document.body.innerText.includes("Choose \\"All\\".")', 'the problem to go');
  assert.deepEqual(await checkPage(page), []);
  await page.click('#save-cycle');
  await page.wait('/^[/]reviews[/]cycles[/]\\d+$/.test(location.pathname)', 'the saved cycle');
  const id = await page.evaluate('location.pathname.split("/").pop()');
  const saved = (await api(server.url, cookie, 'GET', '/api/review-cycles/' + id)).body;
  assert.match((saved.cycle ?? saved).audience, /^department=\d+&location=Oslo$/);
  assert.deepEqual(problems(page, allowed), []);
});

test('Reviews tab: the record lists the cycles and opens a form', { timeout: 180000 }, async () => {
  await signOutIn(employee);
  await page.navigate(server.url + '/people/20/reviews');
  await page.wait('document.querySelector("#employee-review-5")', 'the list of cycles');
  await see(page, '2027 goals check-in');
  await see(page, 'H1 2026');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('A manager form that waits for the self reviews says so, and a submitted form labels its summary', { timeout: 180000 }, async () => {
  const cookie = await sessionCookie(server.url, manager.email, manager.password);
  const waiting = (await api(server.url, cookie, 'GET', '/api/reviews/mine')).body.toWrite.find(f => f.cycleStatus === 'self');
  assert.ok(waiting, 'a form in the self review phase');
  await signOutIn(manager);
  await page.navigate(server.url + '/reviews');
  await page.click('main [role=tab]:nth-of-type(2)');
  await see(page, 'can be written when the self reviews are done');
  await page.navigate(server.url + `/reviews/forms/${waiting.id}`);
  await see(page, 'You can write this when the self reviews are done.');
  assert.ok(!(await page.evaluate('!!document.querySelector("#review-readonly")')), 'no form of dashes');
  assert.deepEqual(await checkPage(page), []);
  const own = (await api(server.url, await sessionCookie(server.url, employee.email, employee.password), 'GET', '/api/reviews/mine')).body.mine.find(f => f.status === 'submitted');
  await signOutIn(employee);
  await page.navigate(server.url + `/reviews/forms/${own.id}`);
  await page.wait('document.querySelector("#review-readonly")', 'the submitted form');
  assert.ok((await page.evaluate('document.querySelector("#review-readonly").innerText')).includes('Summary'), 'the summary has its label');
  assert.deepEqual(problems(page, allowed), []);
});
