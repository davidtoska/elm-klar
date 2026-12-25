// Browser cases for the plan change and the tenant states of Console (S20): J11 an upgrade applies now
// and its preview equals the API's, J12 a downgrade is scheduled and can be cancelled, J16 a closed
// organisation shows its one page and Restore opens it again, J15 a suspended organisation refuses
// writes but still reads and bills, J17 the bulk Extend trial of the Tenants list skips what is not in trial. One server and one browser for the file; nothing leaves the machine.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, fill, frames, see, gone, sessionCookie, signIn, startApp } from './server.mjs';
import { driver } from './drive.mjs';

const JONAS = { email: 'jonas@fjordbase.example', password: 'console-billing-1' };
const ASTRID = { email: 'astrid@fjordbase.example', password: 'console-admin-1' };
const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };

let app;
let page;
let jonas;
let astrid;
let kari;
let nordlys;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  jonas = await sessionCookie(app.url, JONAS);
  astrid = await sessionCookie(app.url, ASTRID);
  kari = await sessionCookie(app.url, KARI);
  nordlys = (await api(app.url, jonas, 'GET', '/api/tenants?q=nordlys&pageSize=1')).body.items[0];
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.wait(`!window.__old && document.readyState === 'complete'`, `the page at ${path}`);
}

async function signedInAs(who, name) {
  await page.send('Network.clearBrowserCookies');
  await open('/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, who);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(name)}) && !document.querySelector('#sign-in')`, 'the shell with the name');
}

async function heading(text) {
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim().includes(${JSON.stringify(text)})`, `the heading ${text}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loading to end');
  await frames(page);
}

async function chooseInDialog(group, text) {
  await page.wait(`!!document.querySelector('#${group}')`, `the group ${group}`);
  await page.evaluate(`(() => {
    const input = Array.from(document.querySelectorAll('#${group} input[type=radio], [role=dialog] input[type=radio]')).find(e => Array.from(e.labels || []).some(l => l.textContent.trim().startsWith(${JSON.stringify(text)})));
    input.click();
  })()`);
  await frames(page);
}

const subscription = async () => (await api(app.url, jonas, 'GET', `/api/tenants/${nordlys.id}/subscription`)).body;
const invoiceCount = async () => (await api(app.url, jonas, 'GET', `/api/tenants/${nordlys.id}/invoices?pageSize=1`)).body.total;

test('J11 an upgrade applies now, its preview equals the API and the list shows the new plan', { timeout: 300000 }, async () => {
  const before = await subscription();
  assert.equal(before.planKey, 'growth');
  const asked = { planKey: 'scale', interval: before.interval, seats: before.seats };
  const preview = (await api(app.url, jonas, 'POST', `/api/tenants/${nordlys.id}/subscription/preview-change`, asked)).body;
  assert.equal(preview.effect, 'now');
  const invoices = await invoiceCount();

  await signedInAs(JONAS, 'Jonas Berg');
  await open(`/tenants/${nordlys.id}/billing`);
  await heading('Billing');
  await click(page, 'button', 'Change plan');
  await chooseInDialog('change-plan-plan', 'Scale');
  await page.wait(`!!document.querySelector('#change-plan-preview') && document.querySelector('#change-plan-preview').innerText.includes('Applies now')`, 'the preview that says Applies now');
  const paid = await page.evaluate(`document.querySelector('#change-plan-preview').innerText.match(/To pay now: ([^\\n]*)/)[1]`);
  assert.equal(paid.replace(/\D/g, ''), String(preview.totalMinor), 'the dialog total is the API preview');

  // Seats below the active members are refused on the Seats field.
  await fill(page, 'Seats', '1');
  await see(page, 'Seats cannot be fewer than');
  await fill(page, 'Seats', String(before.seats));
  await page.wait(`document.querySelector('#change-plan-preview') && document.querySelector('#change-plan-preview').innerText.includes('Applies now')`, 'the preview again');
  assert.deepEqual(await checkPage(page), [], 'the dialog passes the page checks');

  await click(page, 'button', 'Confirm change');
  await see(page, 'The plan has been changed.');
  await page.wait(`!document.querySelector('[role=dialog]')`, 'the dialog closed');
  assert.equal((await subscription()).planKey, 'scale');
  assert.equal(await invoiceCount(), invoices + 1, 'a proration invoice was booked');
  const row = (await api(app.url, jonas, 'GET', '/api/tenants?q=nordlys&pageSize=1')).body.items[0];
  assert.equal(row.planKey, 'scale', 'the tenants list shows the new plan');
  await see(page, 'Scale');
});

test('J12 a downgrade is scheduled, books no invoice and can be cancelled', { timeout: 300000 }, async () => {
  const current = await subscription();
  const invoices = await invoiceCount();
  await signedInAs(JONAS, 'Jonas Berg');
  await open(`/tenants/${nordlys.id}/billing`);
  await heading('Billing');
  await click(page, 'button', 'Change plan');
  await chooseInDialog('change-plan-plan', 'Starter');
  await page.wait(`!!document.querySelector('#change-plan-preview') && document.querySelector('#change-plan-preview').innerText.includes('Applies on')`, 'the preview that says Applies on');
  await click(page, 'button', 'Confirm change');
  await see(page, 'The change is scheduled for');
  await page.wait(`!!document.querySelector('#billing-pending')`, 'the scheduled-change alert');
  await see(page, 'Starter');
  assert.equal(await invoiceCount(), invoices, 'no invoice for a scheduled change');
  assert.equal((await subscription()).planKey, current.planKey, 'the plan stays until the period ends');
  await click(page, 'button', 'Cancel change');
  await page.wait(`!document.querySelector('#billing-pending')`, 'the alert gone');
  assert.equal((await subscription()).pending, null);
});

test('J16 a member of a closed organisation reaches one page, with downloads and Restore', { timeout: 300000 }, async () => {
  const closed = await api(app.url, astrid, 'POST', `/api/tenants/${nordlys.id}/transition`, { event: 'cancel', reason: 'Customer asked to close', confirm: 'nordlys' });
  assert.equal(closed.status, 200, closed.text);
  assert.equal((await api(app.url, kari, 'GET', `/api/tenants/${nordlys.id}/members`)).status, 409);
  await signedInAs(KARI, 'Kari Nordmann');
  await heading('Organisation closed');
  await see(page, 'Downloads');
  await see(page, 'Members (CSV)');
  assert.deepEqual(await checkPage(page), [], 'the closed page passes the page checks');
  const href = await page.evaluate(`document.querySelector('#closed-members').getAttribute('href')`);
  assert.match(href, /\/closure\/members\.csv$/);
  const [type, text] = await page.evaluate(`fetch(${JSON.stringify(href)}).then(async r => [r.headers.get('content-type'), await r.text()])`);
  assert.match(type, /^text\/csv/);
  assert.ok(text.split('\n').length > 2, 'the file has members');
  await see(page, 'the period that is already invoiced goes on until it ends');
  await click(page, 'button', 'Restore organisation');
  await page.wait(`!document.body.innerText.includes('Organisation closed') && !!document.querySelector('h1')`, 'the product again');
  const tenant = (await api(app.url, astrid, 'GET', `/api/tenants/${nordlys.id}`)).body;
  assert.equal(tenant.status, 'active');
});

test('J15 a suspended organisation refuses writes, still reads and bills, and the overview says why', { timeout: 300000 }, async () => {
  const suspended = await api(app.url, astrid, 'POST', `/api/tenants/${nordlys.id}/transition`, { event: 'suspend', reason: 'Chargeback on the last invoice' });
  assert.equal(suspended.status, 200, suspended.text);
  const write = await api(app.url, kari, 'POST', `/api/tenants/${nordlys.id}/webhooks`, { url: 'https://example.com/hook' });
  assert.equal(write.status, 409);
  assert.equal(write.body.code, 'tenantSuspended');
  assert.equal((await api(app.url, kari, 'GET', `/api/tenants/${nordlys.id}/subscription`)).status, 200, 'Billing still answers');
  await signedInAs(ASTRID, 'Astrid Lund');
  await open(`/tenants/${nordlys.id}`);
  await see(page, 'Chargeback on the last invoice');
  await see(page, 'Astrid Lund');
});

test('J17 the bulk Extend trial reports how many trials were extended and how many were skipped', { timeout: 300000 }, async () => {
  await signedInAs(ASTRID, 'Astrid Lund');
  await open('/tenants');
  await heading('Tenants');
  await page.wait(`document.querySelectorAll('table tbody tr').length > 1`, 'the rows');
  await page.evaluate(`Array.from(document.querySelectorAll('table thead input[type=checkbox]'))[0].click()`);
  await frames(page);
  await click(page, 'button', 'Extend trial…');
  await page.wait(`!!document.querySelector('#extend-trials-reason')`, 'the dialog');
  await fill(page, 'Reason', 'Autumn campaign: more time to try');
  assert.deepEqual(await checkPage(page), [], 'the dialog passes the page checks');
  await click(page, 'button', 'Extend');
  await page.wait(`/\\d+ trials extended, \\d+ skipped/.test(document.body.innerText)`, 'the toast with the counts');
  const [extended, skipped] = await page.evaluate(`document.body.innerText.match(/(\\d+) trials extended, (\\d+) skipped/).slice(1).map(Number)`);
  assert.ok(extended + skipped >= 25, 'every ticked row is counted');
  assert.ok(skipped > 0, 'tenants that are not in trial are skipped');
});

const go = driver(() => ({ page, app }));

test('console-1-4, 2-1, 2-7: the upcoming invoice follows a scheduled change, and the end of the subscription is asked about and leaves none', { timeout: 300000 }, async () => {
  const amount = async () => (await api(app.url, jonas, 'GET', `/api/tenants/${nordlys.id}/billing/upcoming`)).body;
  await go.as('kari');
  await go.open(`/tenants/${nordlys.id}/billing`);
  await go.id('billing-change-plan');
  await go.dialog();
  await chooseInDialog('change-plan-plan', 'Starter');
  await go.id('change-plan-confirm');
  await go.noDialog();
  await see(page, 'Changes to Starter');
  await page.wait(`/Plan Starter/.test(document.querySelector('main').innerText)`, 'the upcoming invoice on Starter');
  assert.doesNotMatch(await go.main(), /Plan (Growth|Scale|Enterprise),/, 'no line of the old plan');
  assert.match(JSON.stringify(await amount()), /Starter/);
  await go.id('billing-cancel-change');
  await page.wait(`!document.getElementById('billing-cancel-change')`, 'the scheduled change gone');
  await go.quiet();
  // The end is asked about; Escape changes nothing.
  await go.id('billing-cancel');
  assert.match(await go.dialog(), /The subscription ends on/);
  await page.key('Escape');
  await go.noDialog();
  assert.equal((await subscription()).cancelAtPeriodEnd, false);
  await go.id('billing-cancel');
  await go.dialog();
  await go.press('Cancel at period end');
  await page.wait(`!!document.getElementById('billing-no-upcoming')`, 'the text instead of an invoice');
  await go.noDialog();
  assert.doesNotMatch(await go.main(), /Amount due/);
  await go.open('/');
  assert.doesNotMatch(await page.evaluate(`document.getElementById('home-next-invoice').innerText`), /NOK/, 'Home names no amount');
  await go.open(`/tenants/${nordlys.id}/billing`);
  await go.id('billing-resume');
  await see(page, 'Amount due');
});

test('console-r-1: closing and restoring an organisation gives no free days: the invoiced period goes on', { timeout: 300000 }, async () => {
  const state = async () => { const s = await subscription(); return [s.periodStart, s.periodEnd, s.status, await invoiceCount()]; };
  // J15 leaves the organisation suspended.
  await api(app.url, astrid, 'POST', `/api/tenants/${nordlys.id}/transition`, { event: 'reactivate' });
  const before = await state();
  await go.as('astrid');
  await go.open(`/tenants/${nordlys.id}`);
  await go.id('tenant-lifecycle-action-trigger');
  await page.wait(`!!document.getElementById('tenant-lifecycle-action-popup')`, 'the menu');
  await page.key('ArrowDown');
  await page.key('Enter');
  await go.dialog();
  await go.id('transition-reason');
  await page.send('Input.insertText', { text: 'Customer asked to close' });
  await go.clickOn(`Array.from(document.querySelectorAll('[role=dialog] input,[role=alertdialog] input')).pop()`, 'the field for the name');
  await page.send('Input.insertText', { text: 'nordlys' });
  await go.press('Cancel tenant');
  await go.noDialog();
  await go.id('tenant-transition');
  assert.match(await go.dialog(), /already invoiced goes on until it ends/);
  await go.press('Restore');
  await go.noDialog();
  await page.wait(`!document.getElementById('tenant-transition')`, 'an active tenant');
  assert.deepEqual(await state(), before);
});

test('console-f1-6, f1-7: the dialog begins with the plan the subscription has, and a change of the interval is said everywhere', { timeout: 300000 }, async () => {
  const { interval, planKey } = await subscription();
  assert.equal(interval, 'month');
  await go.as('jonas');
  await go.open(`/tenants/${nordlys.id}/billing`);
  await go.id('billing-change-plan');
  await go.dialog();
  const checked = await page.evaluate(`Array.from(document.querySelectorAll('[role=dialog] input[type=radio]:checked')).map(e => Array.from(e.labels).map(l => l.textContent.trim()).join('').toLowerCase())`);
  assert.deepEqual(checked, [planKey, 'monthly']);
  assert.equal(await page.evaluate(`document.getElementById('change-plan-confirm').disabled`), true, 'nothing to confirm yet');
  await chooseInDialog('change-plan-interval', 'Yearly');
  await page.wait(`!!document.getElementById('change-plan-confirm') && !document.getElementById('change-plan-confirm').disabled`, 'the price');
  await chooseInDialog('change-plan-interval', 'Monthly');
  await page.wait(`document.getElementById('change-plan-confirm').disabled`, 'no price for no change');
  await chooseInDialog('change-plan-interval', 'Yearly');
  await page.wait(`!document.getElementById('change-plan-confirm').disabled`, 'the price');
  await go.id('change-plan-confirm');
  await go.noDialog();
  await see(page, 'Scheduled: Billing from monthly to yearly');
  await go.quiet();
  const text = await go.main();
  assert.equal(text.match(/Changes to yearly billing on \d{4}-\d\d-\d\d/g)?.length, 2, 'the alert and the subscription');
  await go.id('billing-cancel-change');
  await see(page, 'Scheduled change cancelled: Billing from monthly to yearly');
});

test('console-r-2, r-6: usage is priced with the plan it was used on, the dialog says what comes later, and the end drops the change', { timeout: 300000 }, async () => {
  const usage = async () => (await api(app.url, jonas, 'GET', `/api/tenants/${nordlys.id}/billing/upcoming`)).body.lines.filter(l => l.kind === 'usage');
  await go.as('jonas');
  await go.open(`/tenants/${nordlys.id}/billing`);
  const before = await usage();
  await go.id('billing-change-plan');
  await go.dialog();
  await chooseInDialog('change-plan-plan', 'Starter');
  await page.wait(`!!document.getElementById('change-plan-confirm') && !document.getElementById('change-plan-confirm').disabled`, 'the price');
  assert.match(await go.dialog(), /priced with what the larger of the two plans includes[^]*would cost up to NOK\s[\d,.]+ per month on Starter/);
  await go.id('change-plan-confirm');
  await go.noDialog();
  await see(page, 'Changes to Starter');
  assert.deepEqual(await usage(), before, 'the usage of the old plan costs what it did');
  await go.id('billing-cancel');
  assert.match(await go.dialog(), /The scheduled change to Starter is dropped/);
  await go.press('Cancel at period end');
  await go.noDialog();
  await page.wait(`!!document.getElementById('billing-resume')`, 'the end');
  await go.quiet();
  const text = await go.main();
  assert.doesNotMatch(text, /Changes to Starter/, 'the change that will not come is gone');
  assert.match(text, /Cancelled at the end of the period/);
  assert.match(text, /Scheduled change cancelled: Plan from \w+ to Starter/);
  await go.id('billing-resume');
  await page.wait(`!!document.getElementById('billing-cancel')`, 'resumed');
});
