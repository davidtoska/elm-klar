// Browser cases for the plan editor (screen 45, slice E5), JE5: add a price version to Starter, the
// upcoming invoice of an existing Starter subscriber is unchanged, a new tenant is estimated at the
// new price; the page says how many subscriptions stay on an older version; moving them (typed
// confirmation) puts the next invoice on the new price. One server and one browser for the file.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, CLOCK, checkPage, frames, see, sessionCookie, signIn, startApp } from './server.mjs';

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
  await page.text('#planedit-effective', TODAY);
  await page.text('#planedit-price-NOK-monthly', String((monthlyBefore + 5000) / 100));
  await page.click('#planedit-add-version');
  await see(page, 'The price version is added.');
  await see(page, 'stay on version');
  assert.deepEqual(await upcoming(), before, 'the upcoming invoice of a subscriber on an old version is unchanged');
  assert.ok((await estimate()) > estimateBefore, 'a new tenant is estimated at the new price');

  // an old date is refused with the server text
  await page.text('#planedit-effective', TODAY);
  await page.click('#planedit-add-version');
  await page.wait(`!!document.querySelector('#planedit-problem')`, 'the problem alert');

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
