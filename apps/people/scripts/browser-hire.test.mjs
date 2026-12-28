import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, see, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// The new hire wizard and the employment confirmation (S18a): J10 the wizard start to end with
// a duplicate email that returns to step 1, and C15 the print page. One server, small seed.
let server;
let page;
const hr = { email: 'hr@people.example', password: 'people-hr-1' };
const allowed = /status of (401|409|422)|[/]api[/](employees|locations)/;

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

// The control of a label, for the text fields.
const controlOf = label => `(() => { const l = Array.from(document.querySelectorAll('label')).find(x => x.textContent.trim().startsWith(${JSON.stringify(label)})); return l ? (l.control || document.getElementById(l.htmlFor)) : null; })()`;

// A select by its id: open it and pick the first option with that text.
async function choose(id, optionText) {
  await page.wait('document.querySelector("#' + id + '")', 'the select ' + id);
  await page.click('#' + id);
  await page.wait(`document.querySelector('[id^="${id}-opt-"]')`, `the options of ${id}`);
  await page.click(`[id^="${id}-opt-"]`, optionText);
}

async function next() {
  await page.click('#hire-next');
}

async function stepOne(email) {
  await fill(page, 'First name', 'Nora');
  await fill(page, 'Last name', 'Hansen');
  await fill(page, 'Email', email);
}

test('J10 New hire: a duplicate email returns to step 1, then the wizard creates a Starting person with a grant', { timeout: 180000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const people = (await api(server.url, cookie, 'GET', '/api/employees?pageSize=1')).body;
  const existing = (await api(server.url, cookie, 'GET', '/api/employees/1')).body.email;
  await signIn(page, server.url, hr, 'Home');
  await page.click('nav a[href="/people"]');
  await page.wait('location.pathname === "/people" && document.querySelector("#new-hire")', 'the New hire button');
  await page.click('#new-hire');
  await page.wait('location.pathname === "/people/new" && document.querySelector("h1")', 'the wizard');

  // Step 1 with an email that is taken; the other steps are completed, the server refuses at the end.
  await stepOne(existing);
  await next();
  await page.wait(`!!${controlOf('Start date')}`, 'step 2');
  await fill(page, 'Start date', '2026-07-01');
  await choose('newhire-department', 'Customer Support');
  await fill(page, 'Job title', 'Support engineer');
  await choose('newhire-job-family', 'Support');
  await choose('newhire-location', 'Oslo');
  await next();
  await page.wait(`!!${controlOf('Annual salary')}`, 'step 3');
  await fill(page, 'Annual salary', '700000');
  await next();
  await page.wait('document.querySelector("#hire-save")', 'the review step');
  await see(page, 'Nora Hansen');
  await page.wait('/NOK\\s700,000[.]00/.test(document.body.innerText)', 'the salary written as an amount');
  await page.click('#hire-save');
  await page.wait(`!!${controlOf('First name')}`, 'back on step 1 with the message');
  await see(page, 'Another employee already uses this email address.');
  assert.equal(await page.evaluate('location.pathname'), '/people/new');

  // A free email: two fast presses make one person.
  const email = 'nora.hansen@people.example';
  await fill(page, 'Email', email);
  await next();
  await page.wait('document.querySelector("#hire-next")', 'step 2');
  await next();
  await page.wait(`!!${controlOf('Annual salary')}`, 'step 3');
  await next();
  await page.wait('document.querySelector("#hire-save")', 'the review step again');
  await page.evaluate('(() => { const b = document.querySelector("#hire-save"); b.click(); b.click(); })()');
  await page.wait('/^\\/people\\/\\d+$/.test(location.pathname)', 'the record of the new person');
  await see(page, 'Nora Hansen');
  const found = (await api(server.url, cookie, 'GET', '/api/employees?search=nora.hansen')).body;
  assert.equal(found.items.filter(e => e.email === email).length, 1, 'one person for two presses');
  const created = found.items.find(e => e.email === email);
  assert.equal(created.state, 'starting');
  assert.ok(people.total >= 1);
  const grants = (await api(server.url, cookie, 'GET', `/api/employees/${created.id}/leave-balances`)).body;
  assert.ok(JSON.stringify(grants).includes('vacation'), 'the vacation balance exists');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, allowed), []);
});

test('C15 Print: the confirmation has no navigation and is light in dark mode', { timeout: 90000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const target = (await api(server.url, cookie, 'GET', '/api/employees?pageSize=1')).body.items[0];
  assert.equal((await api(server.url, cookie, 'PUT', '/api/preferences', { locale: 'en', mode: 'dark', density: 'normal' })).status, 200);
  await page.navigate(server.url + `/print/confirmation/${target.id}`);
  await page.wait('document.querySelector("#print-page")', 'the print page');
  await see(page, 'Employment confirmation');
  await see(page, target.lastName);
  await see(page, 'Issued 2026-06-10');
  assert.equal(await page.evaluate('document.querySelectorAll("nav, aside, header").length'), 0, 'no navigation');
  assert.ok(await page.evaluate('document.querySelector("#print-page").closest(".print-hide") !== null'), 'the button is not printed');
  const background = await page.evaluate('getComputedStyle(document.body).backgroundColor');
  const [r, g, b] = background.match(/\d+/g).map(Number);
  assert.ok(r + g + b > 600, `a light background in dark mode: ${background}`);
  assert.equal((await api(server.url, cookie, 'PUT', '/api/preferences', { locale: 'en', mode: 'light', density: 'normal' })).status, 200);
});

test('A hire that is ahead is Starting on the record, cannot be cancelled there and has no confirmation yet', { timeout: 120000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  await page.navigate(server.url + '/people/27');
  await page.wait('document.querySelector("h1")?.textContent.includes("Sofie Dahl")', 'the record of the new hire');
  await see(page, '(Hire)');
  assert.ok((await page.evaluate('document.querySelector("main").innerText')).includes('Starting'), 'the status of the Directory');
  assert.equal(await page.evaluate('document.querySelectorAll("[id^=cancel-scheduled-]").length'), 0, 'no way to cancel the hire');
  assert.equal(await page.evaluate('!!document.querySelector("#print-confirmation-link")'), false, 'no confirmation before the first day');
  for (const kind of ['job', 'pay']) {
    const records = (await api(server.url, cookie, 'GET', '/api/employees/27/records')).body;
    const refused = await api(server.url, cookie, 'DELETE', `/api/employees/27/changes/${records[kind][0].id}?kind=${kind}`, {});
    assert.equal(refused.status, 409, kind);
  }
  await page.navigate(server.url + '/print/confirmation/27');
  await see(page, 'The confirmation can be printed from that day.');
  assert.ok(!(await page.evaluate('document.body.innerText')).includes('We confirm'));
});
