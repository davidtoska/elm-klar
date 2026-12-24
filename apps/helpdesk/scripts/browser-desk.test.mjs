import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, checkPage, problems } from './server.mjs';

// X4: a desk without demo data. The command makes the administrator; the rest is done with the
// real controls: a queue, an organisation, a colleague, a customer and the first ticket.
const KARI = { email: 'kari@desk.test', name: 'Kari Moe', password: 'kari-has-a-long-password' };
const PER = { email: 'per@desk.test', name: 'Per Agent', password: 'per-has-a-long-password' };
let server;
let page;

before(async () => {
  server = await startApp({ admin: KARI });
  page = await browser({ waitMs: 30000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const see = words => page.wait(`document.body.innerText.includes(${JSON.stringify(words)})`, words);
const at = path => page.wait(`location.pathname === ${JSON.stringify(path)}`, `the address ${path}`);

async function open(route) {
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait(`location.origin === ${JSON.stringify(new URL(server.url).origin)} && document.readyState === "complete" && !!document.querySelector("h1, #sign-in-submit")`, 'the page');
}

async function signIn(who, route = '/') {
  await page.send('Network.clearBrowserCookies');
  await open(route);
  await page.wait('!!document.querySelector("#sign-in-submit")', 'the sign-in page');
  await fill(page, 'Email', who.email);
  await fill(page, 'Password', who.password);
  await page.click('#sign-in-submit');
  await page.wait(`!document.querySelector("#sign-in-submit") && document.body.innerText.includes(${JSON.stringify(who.name)})`, `${who.name} signed in`);
}

async function choose(field, option) {
  await page.wait(`!!document.querySelector(${JSON.stringify(field)})`, field);
  await page.click(field);
  await page.wait(`Array.from(document.querySelectorAll("[role=option]")).some(o => o.innerText.trim().startsWith(${JSON.stringify(option)}))`, `the option ${option}`);
  await page.evaluate(`Array.from(document.querySelectorAll("[role=option]")).find(o => o.innerText.trim().startsWith(${JSON.stringify(option)})).click()`);
}

// Images for the person who builds the screen: SHOTS=<folder>.
async function shot(name) {
  if (!process.env.SHOTS) return;
  const fs = await import('node:fs');
  for (const [width, height, mobile] of [[1280, 900, false], [390, 844, true]]) {
    await page.setViewport(width, height, { mobile });
    await new Promise(r => setTimeout(r, 400));
    const { data } = await page.send('Page.captureScreenshot', { format: 'png' });
    fs.writeFileSync(`${process.env.SHOTS}/${name}-${width}.png`, Buffer.from(data, 'base64'));
  }
  await page.setViewport(1280, 900, { mobile: false });
}

test('X4 The first administrator signs in on an empty desk, and every page opens without data', { timeout: 150000 }, async () => {
  await page.setViewport(1280, 900, { mobile: false });
  await open('/');
  await page.wait('!!document.querySelector("#sign-in-submit")', 'the sign-in page');
  assert.ok(!(await page.evaluate('/Ada Lindqvist|Sign in as/.test(document.body.innerText)')), 'no demo people on a real desk');
  await signIn(KARI);
  assert.deepEqual(await checkPage(page), []);
  await shot('dashboard');
  for (const route of ['/inbox', '/tickets', '/customers', '/organisations', '/kb', '/macros', '/automations', '/shifts', '/reports/sla', '/reports/volume', '/reports/csat', '/reports/agents', '/admin/users', '/admin/tags', '/audit', '/sla']) {
    await open(route);
    await page.wait('!!document.querySelector("h1") && !document.querySelector("[aria-busy=true]")', `${route} loaded`);
    assert.deepEqual(await checkPage(page), [], route);
    assert.ok(!(await page.evaluate('/NaN|undefined|Could not/.test(document.body.innerText)')), `${route} reads well without data`);
    if (route === '/reports/sla' || route === '/shifts') await shot(route.replaceAll('/', '_'));
  }
  assert.deepEqual(problems(page, /status of 40[14]/), []);
});

test('X4 A queue, an organisation, a colleague and a customer made in the app lead to a ticket on the right plan', { timeout: 200000 }, async () => {
  page.errors.length = 0;
  await signIn(KARI, '/admin/queues');
  await see('Support');
  await page.click('#queue-new');
  await page.wait('!!document.querySelector("#queue-form")', 'the drawer');
  await page.click('#queue-save');
  await page.wait('document.querySelectorAll("#queue-form [aria-invalid=true]").length === 1', 'the name is asked for');
  // A name that is taken is refused on its field, and what was typed stays.
  await fill(page, 'Name', 'Support');
  await page.click('#queue-save');
  await see('A queue with this name exists.');
  await fill(page, 'Name', 'Invoices');
  await page.wait('!!document.querySelector("#queue-members-a-0")', 'the staff');
  await page.evaluate('document.querySelector("#queue-members-a-0").click()');
  await page.wait('(() => { const b = document.querySelector("button[aria-label^=\\"Move selected to “Members of the queue”\\"]"); return b && !b.disabled && b.getAttribute("aria-disabled") !== "true"; })()', 'the move button');
  await shot('queue-new');
  await page.evaluate('document.querySelector("button[aria-label^=\\"Move selected to “Members of the queue”\\"]").click()');
  await page.wait('!!document.querySelector("#queue-members-c-0")', 'Kari chosen');
  await page.click('#queue-save');
  await see('Invoices was saved.');
  await page.wait('document.querySelectorAll("tbody tr").length === 2', 'both queues');
  const cookie = await sessionCookie(server.url, KARI.email, KARI.password);
  const queue = (await api(server.url, cookie, 'GET', '/api/queues')).body.items.find(q => q.name === 'Invoices');
  assert.equal(queue.members.length, 1, 'the member was saved with the new queue');

  await open('/organisations');
  await page.click('#organisation-new');
  await at('/organisations/new');
  assert.deepEqual(await checkPage(page), []);
  await fill(page, 'Name', 'Fjord AS');
  await fill(page, 'Domain', 'not a domain');
  await choose('#organisation-plan', 'Business');
  await fill(page, 'MRR', '1200');
  await page.click('#organisation-submit');
  await see('Write the domain only, such as example.com.');
  await shot('organisation-new');
  await fill(page, 'Domain', 'fjord.example');
  await page.click('#organisation-submit');
  await page.wait('/^\\/organisations\\/\\d+$/.test(location.pathname) && document.querySelector("h1")?.innerText.includes("Fjord AS")', 'the new organisation');
  await shot('organisation');
  // The name can be corrected.
  await page.click('#organisation-edit');
  await page.wait('document.querySelector("#organisation-name")?.value === "Fjord AS"', 'the form with the name');
  await fill(page, 'Name', 'Fjord Drift AS');
  await page.click('#organisation-submit');
  await page.wait('document.querySelector("h1")?.innerText.includes("Fjord Drift AS")', 'the new name');

  await open('/admin/users');
  await page.click('#user-new');
  await page.wait('!!document.querySelector("#user-submit")', 'the dialog');
  await fill(page, 'Name', PER.name);
  await fill(page, 'Email', PER.email);
  await fill(page, 'Password', PER.password);
  await page.click('#user-submit');
  await page.wait(`!document.querySelector("#user-submit") && document.body.innerText.includes(${JSON.stringify(PER.email)})`, 'Per in the list');

  await open('/customers/new');
  await page.wait('!!document.querySelector("#customer-name")', 'the customer form');
  await fill(page, 'Name', 'Liv Dahl');
  await fill(page, 'Email', 'liv@fjord.example');
  await choose('#customer-organisation', 'Fjord Drift AS');
  await page.click('#customer-submit');
  await page.wait('/^\\/customers\\/\\d+$/.test(location.pathname)', 'the customer page');

  await open('/tickets/new');
  await page.wait('!!document.querySelector("#new-ticket-subject")', 'the ticket form');
  await fill(page, 'Subject', 'Wrong amount on the invoice');
  await choose('#new-ticket-customer', 'Liv Dahl');
  await choose('#new-ticket-channel', 'Email');
  await choose('#new-ticket-priority', 'High');
  await choose('#new-ticket-queue', 'Invoices');
  await page.evaluate('document.querySelector("#new-ticket-description").focus()');
  await page.send('Input.insertText', { text: 'We were charged twice.' });
  await page.click('#new-ticket-submit');
  await page.wait('/^\\/tickets\\/\\d+$/.test(location.pathname) && document.querySelector("h1")?.innerText.includes("Wrong amount")', 'the ticket');
  const ticket = (await api(server.url, cookie, 'GET', '/api/tickets')).body.items[0];
  assert.equal(ticket.sla.planName, 'Business');
  assert.deepEqual(problems(page, /status of 4(01|04|22)/), []);
});

test('X4 An agent sees neither New queue nor New organisation, and the server refuses both', { timeout: 120000 }, async () => {
  await signIn(PER, '/organisations');
  await see('Fjord Drift AS');
  assert.equal(await page.evaluate('!!document.querySelector("#organisation-new")'), false);
  await open('/organisations/new');
  await page.wait('!!document.querySelector("h1")', 'a page');
  assert.equal(await page.evaluate('!!document.querySelector("#organisation-form")'), false, 'no form for an agent');
  const cookie = await sessionCookie(server.url, PER.email, PER.password);
  assert.equal((await api(server.url, cookie, 'POST', '/api/organisations', { name: 'Mine', plan: 'standard', mrrMinor: 0 })).status, 403);
  assert.equal((await api(server.url, cookie, 'POST', '/api/queues', { name: 'Mine' })).status, 403);
});

test('X5 Per changes his password and stays signed in; the administrator gives him a new one and he is signed out', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  await signIn(PER, '/settings');
  await page.wait('Array.from(document.querySelectorAll("[role=tab]")).some(t => t.textContent.trim() === "Password")', 'the tabs');
  await page.evaluate('Array.from(document.querySelectorAll("[role=tab]")).find(t => t.textContent.trim() === "Password").click()');
  await page.wait('!!document.querySelector("#password-form")', 'the form');
  await fill(page, 'Current password', 'not-his-password');
  await fill(page, 'New password', 'pers-second-password');
  await page.click('#password-save');
  await see('This is not your current password.');
  assert.deepEqual(await checkPage(page), []);
  await shot('password');
  await fill(page, 'Current password', PER.password);
  await page.click('#password-save');
  await see('Password changed.');
  assert.equal(await page.evaluate('Array.from(document.querySelectorAll("#password-form input")).map(i => i.value).join("")'), '', 'nothing is left in the fields');
  assert.equal(await page.evaluate('document.querySelectorAll("#password-form [aria-invalid=true]").length'), 0, 'the emptied fields are not in error');
  await open('/tickets');
  await see('Wrong amount on the invoice');

  await signIn(KARI, '/admin/users');
  await page.wait(`Array.from(document.querySelectorAll("tbody a")).some(a => a.textContent.includes(${JSON.stringify(PER.name)}))`, 'Per in the list');
  await page.evaluate(`Array.from(document.querySelectorAll("tbody a")).find(a => a.textContent.includes(${JSON.stringify(PER.name)})).click()`);
  await page.wait('!!document.querySelector("#password-form")', 'the card on the user page');
  const cookie = await sessionCookie(server.url, PER.email, 'pers-second-password');
  assert.equal(await page.evaluate('document.querySelectorAll("#password-form input").length'), 1, 'the administrator is not asked for his old one');
  await fill(page, 'New password', 'short');
  await page.click('#password-save');
  await page.wait('document.querySelectorAll("#password-form [aria-invalid=true]").length === 1', 'too short');
  await fill(page, 'New password', 'given-by-an-administrator');
  await page.click('#password-save');
  await see('Password changed.');
  assert.equal(await page.evaluate('document.querySelectorAll("#password-form [aria-invalid=true]").length'), 0, 'the emptied field is not in error');
  await shot('user');
  assert.equal((await api(server.url, cookie, 'GET', '/api/tickets')).status, 401, 'his session has ended');
  await signIn({ ...PER, password: 'given-by-an-administrator' });
  assert.deepEqual(problems(page, /status of 4(01|04|22)/), []);
});
