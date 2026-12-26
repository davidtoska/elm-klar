// Browser cases for the plan editor (screen 45, slice E5), JE5: add a price version to Starter, the
// upcoming invoice of an existing Starter subscriber is unchanged, a new tenant is estimated at the
// new price; the page says how many subscriptions stay on an older version; moving them (typed
// confirmation) puts the next invoice on the new price. One server and one browser for the file.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, CLOCK, checkPage, focusSeen, frames, see, sessionCookie, signIn, startApp } from './server.mjs';

const ASTRID = { email: 'astrid@fjordbase.example', password: 'console-admin-1' };
const TODAY = CLOCK.slice(0, 10);

let app;
let page;
let cookie;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  cookie = await sessionCookie(app.url, ASTRID);
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.wait(`!window.__old && document.readyState === 'complete'`, `the page at ${path} to load`);
}

async function settled(heading) {
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loading to end');
  await frames(page);
}

// The id of the control a label names.
const field = (label) => page.evaluate(`(Array.from(document.querySelectorAll('label')).find((l) => l.textContent.replace('*', '').trim().startsWith(${JSON.stringify(label)})) || {}).htmlFor`);

test('JE5 a new price version leaves existing subscribers alone until they are moved', { timeout: 300000 }, async () => {
  const plans = (await api(app.url, cookie, 'GET', '/api/plans?pageSize=50')).body.items;
  const starter = plans.find((p) => p.key === 'starter');
  const tenants = (await api(app.url, cookie, 'GET', '/api/tenants?pageSize=100')).body.items;
  const mine = tenants.find((t) => t.planKey === 'starter' && t.status === 'active');
  assert.ok(mine, 'a Starter tenant is active in the seed');
  const upcoming = async () => (await api(app.url, cookie, 'GET', `/api/tenants/${mine.id}/billing/upcoming`)).body;
  const estimate = async () => (await api(app.url, cookie, 'POST', '/api/tenants/estimate', { planKey: 'starter', seats: 5, currency: 'NOK', country: 'NO' })).body.firstInvoice.netMinor;
  const before = await upcoming();
  const estimateBefore = await estimate();
  const monthlyBefore = starter.prices.find((p) => p.currency === 'NOK').monthlyMinor;

  await open('/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, ASTRID);
  await page.wait(`document.body.innerText.includes('Astrid Lund') && !document.querySelector('#sign-in')`, 'the shell');
  await open('/plans');
  await settled('Plans');
  await page.click('#plan-edit-starter');
  await settled('Starter');
  assert.deepEqual(await checkPage(page), [], 'the editor passes the page checks');

  await see(page, 'Every subscription is on the newest version.');
  const monthly = await field('Price 1, Per month');
  await page.text('#' + (await field('Effective from')), TODAY);
  await page.text('#' + monthly, String((monthlyBefore + 5000) / 100));
  // each row is in its own currency
  assert.deepEqual(await page.evaluate(`document.getElementById('planedit-version').innerText.match(/(?<=Per month\\*?\\s+)[A-Z]{3}/g)`), ['NOK', 'EUR', 'USD', 'SEK', 'DKK', 'GBP']);
  await page.click('#planedit-add-version');
  await see(page, 'The price version is added.');
  await see(page, 'stay on version');
  assert.deepEqual(await upcoming(), before, 'the upcoming invoice of a subscriber on an old version is unchanged');
  assert.ok((await estimate()) > estimateBefore, 'a new tenant is estimated at the new price');

  // an old date is refused with the server text
  await page.text('#' + (await field('Effective from')), TODAY);
  await page.click('#planedit-add-version');
  await see(page, 'The date must be later');
  await page.wait(`document.getElementById('${await field('Effective from')}').getAttribute('aria-invalid') === 'true'`, 'the server message on the date field');

  // move the subscribers: the dialog needs the plan key typed
  await page.click('#planedit-move');
  await page.wait(`!!document.querySelector('#planedit-move-dialog-phrase')`, 'the confirmation dialog');
  await page.text('#planedit-move-dialog-phrase', 'starter');
  await page.evaluate(`(() => { const dialog = document.querySelector('#planedit-move-dialog-phrase').closest('dialog,[role=dialog],[role=alertdialog]');
    const b = Array.from(dialog.querySelectorAll('button')).find((e) => e.textContent.includes('Move to the newest version')); b.id = 'planedit-confirm-move'; })()`);
  await page.click('#planedit-confirm-move');
  await see(page, 'subscriptions moved');
  assert.notDeepEqual(await upcoming(), before, 'after the move the next invoice is priced on the new version');
  assert.deepEqual(await checkPage(page), [], 'the editor passes the page checks after the move');
});

test('S23 an amount that is no amount is said at its field; leaving asks once, and only once', { timeout: 120000 }, async () => {
  await open('/plans');
  await settled('Plans');
  await page.click('#plan-edit-growth');
  await settled('Growth');
  await page.text('#' + (await field('Price 2, Per month')), 'many');
  await page.click('#planedit-add-version');
  await see(page, 'Must be an amount');
  assert.deepEqual(await checkPage(page), [], 'the editor passes the page checks with a problem showing');
  const go = async (path) => { await page.evaluate(`document.querySelector('nav a[href="${path}"]').click()`); await frames(page); };
  await go('/flags');
  await page.wait(`!!document.querySelector('#leave-dialog-stay')`, 'the leave dialog');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=alertdialog] button,[role=dialog] button')).find((b) => /^(Leave|Discard)/.test(b.textContent.trim())).click()`);
  await settled('Flags');
  await go('/plans');
  await settled('Plans');
  await go('/audit');
  await settled('Audit log');
});

test('console-f3-1 on a plan: details someone else changed are compared, and nothing that is written is lost', { timeout: 240000 }, async () => {
  await open('/plans');
  await settled('Plans');
  const cookie = await sessionCookie(app.url, ASTRID);
  const plan = (await api(app.url, cookie, 'GET', '/api/plans')).body.items.find((p) => p.key === 'growth');
  await open(`/plans/${plan.id}/edit`);
  await settled('Growth');
  const { version, name, limits, features } = plan;
  assert.equal((await api(app.url, cookie, 'PUT', `/api/plans/${plan.id}`, { version, name, description: 'Theirs', limits, features })).status, 200);
  await page.text('#planedit-description', 'Mine');
  await page.text('#planedit-limit-storage_gb', '1,250');
  await page.click('#planedit-save-details');
  await focusSeen(page, 'planedit-conflict');
  const press = (text) => page.evaluate(`Array.from(document.querySelectorAll('#planedit-conflict button')).find((b) => b.textContent.trim() === ${JSON.stringify(text)}).click()`);
  await press('Use all yours');
  await frames(page);
  await press('Apply resolved values');
  await focusSeen(page, 'planedit-save-details');
  await page.click('#planedit-save-details');
  await see(page, 'The plan is saved.');
  const saved = (await api(app.url, cookie, 'GET', `/api/plans/${plan.id}`)).body;
  assert.deepEqual([saved.description, saved.limits.find((l) => l.metric === 'storage_gb').included], ['Mine', 1250]);
});

test('console-g1-4: a limit or a name that is refused is marked at its field, and the focus goes there', { timeout: 240000 }, async () => {
  const cookie = await sessionCookie(app.url, ASTRID);
  const plan = (await api(app.url, cookie, 'GET', '/api/plans')).body.items.find((p) => p.key === 'growth');
  await open(`/plans/${plan.id}/edit`);
  await settled('Growth');
  const invalid = () => page.evaluate(`Array.from(document.querySelectorAll('main [aria-invalid=true]')).map((e) => e.id)`);
  await page.text('#planedit-limit-events_delivered', '-5');
  await page.text('#planedit-limit-storage_gb', '12.5');
  await page.click('#planedit-save-details');
  await focusSeen(page, 'planedit-limit-events_delivered');
  assert.deepEqual(await invalid(), ['planedit-limit-events_delivered', 'planedit-limit-storage_gb']);
  await see(page, 'Enter a whole number from 0');
  assert.deepEqual(await checkPage(page), []);
  await page.text('#planedit-limit-events_delivered', '5000');
  assert.deepEqual(await invalid(), ['planedit-limit-storage_gb'], 'the mark goes when the field is written in');
  await page.text('#planedit-limit-storage_gb', '1000');
  await page.text('#planedit-name', 'x');
  await page.click('#planedit-save-details');
  await focusSeen(page, 'planedit-name');
  assert.deepEqual(await invalid(), ['planedit-name']);
  await page.text('#planedit-name', 'Growth');
  await page.click('#planedit-save-details');
  await see(page, 'The plan is saved.');
});

test('console-f3-4, console-f3-8: a yearly price and a tier count in the comparison, and the numbers follow the language', { timeout: 240000 }, async () => {
  const cookie = await sessionCookie(app.url, ASTRID);
  const plan = (await api(app.url, cookie, 'GET', '/api/plans')).body.items.find((p) => p.key === 'growth');
  await open(`/plans/${plan.id}/edit`);
  await settled('Growth');
  const compared = () => page.evaluate(`document.getElementById('planedit-compare').innerText`);
  assert.match(await compared(), /0 of \d+ fields/);
  await page.text('#' + (await field('Price 1, Per year')), '15500');
  assert.equal(await page.evaluate(`document.getElementById('planedit-tier-upto-1').value`), '10,000,000');
  await page.text('#planedit-tier-unit-1', 'many');
  await page.click('#planedit-add-version');
  await focusSeen(page, 'planedit-tier-problem');
  await page.text('#planedit-tier-unit-1', '0.0005');
  await page.click('#planedit-add-version');
  await see(page, 'The price version is added.');
  await page.wait(`/2 of \\d+ fields/.test(document.getElementById('planedit-compare').innerText)`, 'two differences');
  assert.ok((await compared()).includes('up to 10,000,000: 0.0005'), await compared());
  assert.deepEqual(await checkPage(page), []);
});
