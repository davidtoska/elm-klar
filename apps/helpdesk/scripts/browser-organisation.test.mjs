import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, problems, checkPage } from './server.mjs';

// S37: the organisation page and its form. J21: change an organisation to enterprise, and its
// active tickets show the Enterprise plan. A 409 is resolved field by field.
let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 30000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const LEAD = { email: 'lead@helpdesk.test', password: 'helpdesk-lead-1', name: 'Leon Berg' };
const AGENT = { email: 'agent@helpdesk.test', password: 'helpdesk-agent-1', name: 'Ada Lindqvist' };

async function open(route) {
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait('location.origin === ' + JSON.stringify(new URL(server.url).origin) + ' && document.readyState === "complete"', 'the page to load');
}

async function as(who, route) {
  await page.send('Network.clearBrowserCookies');
  await open(route);
  await page.wait('!!document.querySelector("#sign-in-submit")', 'the sign-in page');
  await fill(page, 'Email', who.email);
  await fill(page, 'Password', who.password);
  await page.click('#sign-in-submit');
  await page.wait(`!document.querySelector("#sign-in-submit") && !!document.querySelector("h1") && document.body.innerText.includes(${JSON.stringify(who.name)})`, `${who.name} signed in`);
}

// A standard organisation with active tickets, as the API sees it.
async function busy(cookie, plan) {
  const list = (await api(server.url, cookie, 'GET', `/api/organisations?pageSize=100&plan=${plan}`)).body.items;
  return list.sort((a, b) => b.open - a.open)[0];
}

async function choose(field, option) {
  await page.wait(`!!document.querySelector(${JSON.stringify(field)})`, field);
  await page.click(field);
  await page.wait(`Array.from(document.querySelectorAll("[role=option]")).some(o => o.innerText.trim().startsWith(${JSON.stringify(option)}))`, `the option ${option}`);
  await page.evaluate(`Array.from(document.querySelectorAll("[role=option]")).find(o => o.innerText.trim().startsWith(${JSON.stringify(option)})).click()`);
  await page.wait(`document.querySelector(${JSON.stringify(field)}).innerText.includes(${JSON.stringify(option)}) || document.querySelector(${JSON.stringify(field)}).value === ${JSON.stringify(option)}`, `${option} chosen`);
}

test('J21 Organisation plan: to enterprise, and its active tickets show the Enterprise plan', { timeout: 150000 }, async () => {
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const org = await busy(cookie, 'standard');
  assert.ok(org.open > 0, 'an organisation with open tickets');
  const expected = (await api(server.url, cookie, 'GET', `/api/organisations/${org.id}/plan-changes?plan=enterprise`)).body.slaPlanChanges;
  await as(LEAD, `/organisations/${org.id}`);
  await page.wait('!!document.querySelector("#organisation-edit") && document.querySelectorAll("#organisation-open tbody tr").length > 0', 'the page with its open tickets');
  assert.deepEqual(await checkPage(page), [], 'the organisation page passes the page checks');
  await page.click('#organisation-edit');
  await choose('#organisation-plan', 'Enterprise');
  await page.wait(`document.querySelector("#organisation-plan-change")?.innerText.includes(${JSON.stringify(String(expected))})`, 'how many tickets get another plan');
  assert.deepEqual(await checkPage(page), [], 'the form passes the page checks');
  // The guard asks before the choice is lost.
  await page.evaluate('Array.from(document.querySelectorAll("nav a")).find(a => a.textContent.trim() === "Customers").click()');
  await page.wait('!!document.querySelector("#leave-dialog, [role=alertdialog], dialog[open]")', 'the leave dialog');
  await page.evaluate('Array.from(document.querySelectorAll("button")).find(b => /stay|keep/i.test(b.textContent)).click()');
  await page.wait('location.pathname.endsWith("/edit")', 'still on the form');
  await page.click('#organisation-submit');
  await page.wait(`location.pathname === "/organisations/${org.id}" && document.querySelectorAll("#organisation-open tbody tr").length > 0`, 'the organisation again');
  await page.wait('Array.from(document.querySelectorAll("#organisation-open tbody tr")).every(r => r.innerText.includes("Enterprise"))', 'every open ticket on the Enterprise plan');
  const saved = (await api(server.url, cookie, 'GET', `/api/organisations/${org.id}`)).body;
  assert.equal(saved.plan, 'enterprise');
  const ticket = saved.openTickets[0];
  await open(`/tickets/${ticket.id}`);
  await page.wait('Array.from(document.querySelectorAll("[role=tab]")).some(t => t.textContent.trim() === "SLA")', 'the ticket');
  await page.evaluate('Array.from(document.querySelectorAll("[role=tab]")).find(t => t.textContent.trim() === "SLA").click()');
  await page.wait('document.querySelector("[role=tabpanel]")?.innerText.includes("Enterprise")', 'the plan on the ticket');
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('A save on an old version is resolved field by field, and a refused amount lands on its field', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const org = await busy(cookie, 'business');
  const before = (await api(server.url, cookie, 'GET', `/api/organisations/${org.id}`)).body;
  await open(`/organisations/${org.id}/edit`);
  await page.wait('!!document.querySelector("#organisation-mrr") && document.querySelector("#organisation-mrr").value !== ""', 'the filled form');
  await fill(page, 'MRR (monthly revenue)', '');
  await page.click('#organisation-submit');
  await page.wait('document.querySelector("#organisation-mrr").getAttribute("aria-invalid") === "true"', 'the empty amount is refused');
  await fill(page, 'MRR (monthly revenue)', '15000');
  const other = await api(server.url, cookie, 'PUT', `/api/organisations/${org.id}`, { plan: before.plan, mrrMinor: before.mrrMinor, accountManagerId: before.accountManagerId, notes: 'Asked for a review call.', version: before.version });
  assert.equal(other.status, 200);
  await page.click('#organisation-submit');
  await page.wait('document.body.innerText.includes("Someone else saved this organisation")', 'the conflict');
  await page.wait('Array.from(document.querySelectorAll("button")).some(b => /apply/i.test(b.textContent) && !b.disabled)', 'the merge can be applied: the two edits touch different fields');
  await page.evaluate('Array.from(document.querySelectorAll("button")).find(b => /apply/i.test(b.textContent)).click()');
  await page.wait(`location.pathname === "/organisations/${org.id}"`, 'the saved organisation');
  const after = (await api(server.url, cookie, 'GET', `/api/organisations/${org.id}`)).body;
  assert.equal(after.mrrMinor, 1500000);
  assert.equal(after.notes, 'Asked for a review call.', 'the other person\'s note is kept');
  assert.deepEqual(problems(page, /status of (401|409)/), []);
});

test('An agent reads the organisation without Edit, and the form address says no access', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  await as(AGENT, '/organisations/1');
  await page.wait('!!document.querySelector("#organisation-year")', 'the page');
  assert.equal(await page.evaluate('!!document.querySelector("#organisation-edit")'), false, 'no Edit for an agent');
  await open('/organisations/1/edit');
  await page.wait('/access|permission/i.test(document.querySelector("main")?.innerText || document.body.innerText) && !document.querySelector("#organisation-form")', 'the no access page');
  await page.setViewport(390, 844, { mobile: true });
  try {
    await open('/organisations/1');
    await page.wait('!!document.querySelector("#organisation-year")', 'the narrow page');
    const wide = await page.evaluate('document.documentElement.scrollWidth - document.documentElement.clientWidth');
    assert.ok(wide <= 1, `the page scrolls sideways by ${wide}px`);
  } finally {
    await page.resetViewport();
  }
  assert.deepEqual(problems(page, /status of 401/), []);
});
