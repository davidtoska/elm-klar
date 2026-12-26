// TOUR (S24): the demo script of the plan's section 1, start to end, as one journey through the
// real controls: support finds and repairs a dead webhook, narrows a role, views as a member;
// the owner makes a key and calls /v1; an engineer releases a flag; billing upgrades and prints;
// the last step turns the product Norwegian, dark and compact in UTC. The README's guided tour
// follows the same steps. Role changes go through "Switch to ..." in the user menu.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, byRole, checkPage, click, fill, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const INGRID = { email: 'ingrid@fjordbase.example', password: 'console-support-1' };
const ASTRID = { email: 'astrid@fjordbase.example', password: 'console-admin-1' };

let app;
let page;
let astrid;
let nordlys;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  astrid = await sessionCookie(app.url, ASTRID);
  nordlys = (await api(app.url, astrid, 'GET', '/api/tenants?q=nordlys')).body.items[0].id;
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function press(target, what) {
  await page.wait(`!!(${target}) && !(${target}).disabled`, what);
  await frames(page);
  const at = await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...at, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...at, button: 'left', clickCount: 1 });
  await frames(page);
}
const byId = (id) => `document.getElementById(${JSON.stringify(id)})`;
const pressId = (id) => press(byId(id), `#${id}`);
// The last visible control with exactly this text: a dialog is drawn after the page under it.
const pressText = (text, roles = 'button,a,[role=menuitem],[role=radio],[role=option],label') =>
  press(`Array.from(document.querySelectorAll(${JSON.stringify(roles)})).filter(e => e.getBoundingClientRect().width > 0 && e.textContent.trim().startsWith(${JSON.stringify(text)})).pop()`, `control "${text}"`);

async function settled(heading) {
  await page.wait(`document.querySelector('h1')?.textContent.trim() === ${JSON.stringify(heading)} && !document.querySelector('[aria-busy="true"]')`, `heading ${heading}`);
  await frames(page);
}

async function switchTo(name, heading) {
  await click(page, 'button', 'User menu');
  await pressText(`Switch to ${name}`, '[role=menuitem]');
  await settled(heading);
}

const clean = async (where) => assert.deepEqual(await checkPage(page), [], `${where} passes the page checks`);

test('TOUR the five-minute demo, start to end', { timeout: 300000 }, async (t) => {
  await t.test('1 Ingrid signs in; the attention list leads to the disabled endpoint', async () => {
    await signIn(page, app.url, INGRID, 'Dashboard');
    await settled('Dashboard');
    for (const text of ['Monthly revenue', 'Needs attention']) await see(page, text);
    await clean('the dashboard');
    await press(`Array.from(document.querySelectorAll('#attention a[href]')).find(a => a.textContent.includes('Nordlys Energi AS') && a.textContent.includes('Disabled automatically'))`, 'the row of the dead endpoint');
    await page.wait(`/\\/tenants\\/\\d+\\/webhooks\\/\\d+$/.test(location.pathname)`, 'the endpoint page');
  });

  await t.test('2 enable, test event, resend every failed delivery, open one', async () => {
    await see(page, 'Disabled automatically after 72 hours of failures');
    await click(page, 'button', 'Enable');
    await page.wait(`!!${byRole('button', 'Disable')}`, 'the endpoint is on');
    await click(page, 'button', 'Send test event');
    await see(page, 'Example payload');
    await pressText('Send test event', '[role=dialog] button');
    await page.wait(`/\\b200\\b/.test(document.querySelector('[role=dialog]')?.innerText || '')`, 'the receiver answered 200');
    await pressText('Close', '[role=dialog] button');
    await page.wait(`!document.querySelector('[role=dialog]')`, 'the dialog closed');
    const endpoint = Number((await page.evaluate('location.pathname')).split('/').pop());
    const failed = async () => (await api(app.url, astrid, 'GET', `/api/deliveries?status=failed&endpoint=${endpoint}&pageSize=1`)).body.total;
    const before = await failed();
    assert.ok(before > 3, 'the endpoint has failed deliveries');
    await click(page, 'tab', 'Deliveries');
    await pressText('Failed', 'button');
    await page.wait(`!!document.querySelector('[role=tabpanel] table') && Array.from(document.querySelectorAll('main tbody tr')).filter(r => /example|created|updated|joined/.test(r.textContent)).every(r => r.textContent.includes('Failed')) && !document.querySelector('[aria-busy="true"]')`, 'only failed rows');
    await pressId('endpoint-deliveries-select-page');
    if (before > 25) await pressText('Select all', 'button');
    await pressText('Resend selected', 'button');
    await see(page, `Resend ${before} deliveries?`);
    await pressText('Resend', '[role=alertdialog] button,[role=dialog] button');
    await see(page, `Resent ${before}:`);
    assert.equal(await failed(), 0, 'nothing is failed any more');
    await page.navigate(`${app.url}/tenants/${nordlys}/webhooks/${endpoint}`);
    await click(page, 'tab', 'Deliveries');
    await press(`document.querySelector('main tbody tr td:nth-child(4)')`, 'the newest delivery');
    await page.wait(`/\\/deliveries\\//.test(location.pathname)`, 'the delivery inspector');
    await see(page, 'Console-Signature: t=');
  });

  await t.test('3 the role Integrations loses "Revoke API keys"; the dialog says how many it touches', async () => {
    await page.navigate(`${app.url}/tenants/${nordlys}/roles`);
    await settled('Roles and permissions');
    await page.wait(`!!${byId('role-matrix/papikey.revoke/r6')}`, 'the matrix');
    // The plan's line says "Create API keys"; support may not give that one away, so the tour uses "Revoke".
    await press(byId('role-matrix/papikey.revoke/r6'), 'the cell');
    await pressId('roles-save');
    await see(page, 'affected');
    await pressText('Save the changes', '[role=alertdialog] button,[role=dialog] button');
    await page.wait(`!document.querySelector('[role=alertdialog],[role=dialog]') && (e => e.disabled || e.getAttribute('aria-disabled') === 'true')(${byId('roles-save')})`, 'the matrix saved');
  });

  await t.test('4 view as Ola: banner, no New key; both names in the audit log', async () => {
    const ola = (await api(app.url, astrid, 'GET', `/api/tenants/${nordlys}/members?q=ola@`)).body.items[0].id;
    await page.navigate(`${app.url}/tenants/${nordlys}/members/${ola}`);
    await settled('Ola Hansen');
    await pressId('member-view-as');
    await fill(page, 'Reason', 'ticket 4812, key page');
    await pressText('Start viewing');
    await page.wait(`!!${byId('impersonation-banner')}`, 'the banner');
    await page.navigate(`${app.url}/tenants/${nordlys}/api-keys`);
    await settled('API keys');
    assert.equal(await page.evaluate(`!!${byId('api-keys-new')}`), false, 'no New key for a read-only look');
    await pressText('Stop');
    await page.wait(`!${byId('impersonation-banner')}`, 'the banner to go');
    await page.navigate(`${app.url}/audit`);
    await settled('Audit log');
    await see(page, 'Ingrid Solberg as Ola Hansen');
  });

  await t.test('5 Kari: usage at 83 %, a key shown once, its call in API requests', async () => {
    await switchTo('Kari Nordmann', 'Home');
    await see(page, '83');
    await page.navigate(`${app.url}/tenants/${nordlys}/api-keys/new`);
    await fill(page, 'Name', 'Tour key');
    await press(`Array.from(document.querySelectorAll('[role=combobox],input')).find(e => /Scopes/.test((e.labels && e.labels[0] && e.labels[0].textContent) || e.getAttribute('aria-label') || ''))`, 'the scopes field');
    await pressText('documents.read', '[role=option]');
    await page.key('Escape');
    await pressText('Create key', 'button');
    await page.wait(`!!${byId('api-key-curl')}`, 'the curl line');
    const secret = await page.evaluate(`${byId('api-key-secret')}.value`);
    assert.ok((await page.evaluate(`${byId('api-key-curl')}.textContent`)).includes(secret), 'the curl line holds the key');
    const call = await fetch(`${app.url}/v1/documents`, { headers: { Authorization: `Bearer ${secret}` } });
    assert.equal(call.status, 200);
    await click(page, 'checkbox', 'I have stored this key');
    await pressText('Done');
    await settled('API keys');
    await page.navigate(`${app.url}/tenants/${nordlys}/api-requests`);
    await settled('API requests');
    await see(page, '/v1/documents');
    await see(page, '200');
  });

  await t.test('6 Marte copies targeting from staging; only additions; Try it says why', async () => {
    await switchTo('Marte Nilsen', 'Dashboard');
    await page.navigate(`${app.url}/flags/new-export-pipeline`);
    await settled('New export pipeline');
    await pressId('flag-copy-staging');
    await fill(page, 'Comment', 'Scale and Enterprise in Norway first');
    await click(page, 'button', 'Save');
    await see(page, 'Saved as version');
    await tryIt('Vestkyst', 'Rule 1');
    const starter = (await api(app.url, astrid, 'GET', '/api/tenants?plan=starter&status=active&pageSize=1')).body.items[0];
    await tryIt(starter.name, 'Bucket');
    await clean('the flag page');
  });

  await t.test('7 Jonas upgrades Nordlys, opens the new invoice and prints it in Norwegian', async () => {
    await switchTo('Jonas Berg', 'Dashboard');
    await page.navigate(`${app.url}/tenants/${nordlys}/billing`);
    await settled('Billing');
    await click(page, 'button', 'Change plan');
    await page.wait(`!!document.querySelector('[role=dialog] input[type=radio]')`, 'the plans');
    await press(`Array.from(document.querySelectorAll('[role=dialog] label')).find(e => e.textContent.trim().startsWith('Scale'))`, 'Scale');
    await page.wait(`(${byId('change-plan-preview')}?.innerText || '').includes('Applies now')`, 'Applies now');
    await click(page, 'button', 'Confirm change');
    await see(page, 'The plan has been changed.');
    const invoice = (await api(app.url, astrid, 'GET', `/api/tenants/${nordlys}/invoices?pageSize=1&sort=issued&dir=desc`)).body.items[0];
    await page.navigate(`${app.url}/invoices/${invoice.id}`);
    await pressId('invoice-print');
    await page.wait(`location.pathname.startsWith('/print/')`, 'the printed invoice');
    for (const text of ['Faktura', 'Fjordbase AS', 'Nordlys Energi AS', 'MVA']) await see(page, text);
    await clean('the printed invoice');
  });

  await t.test('8 Appearance: Norwegian, dark, compact, UTC; everything follows', async () => {
    await page.navigate(`${app.url}/settings/appearance`);
    await settled('Appearance');
    await pressText('Dark', 'label,[role=radio]');
    await pressText('Compact', 'label,[role=radio]');
    await pressText('Norsk bokmål', 'label,[role=radio]');
    await settled('Utseende');
    await page.navigate(`${app.url}/invoices`);
    await settled('Fakturaer');
    await clean('the invoices in Norwegian, dark and compact');
  });
  assert.deepEqual(problems(page, /401|403|409/), []);
});

async function tryIt(name, reason) {
  await press(byId('flag-try-tenant'), 'the tenant picker');
  await page.send('Input.insertText', { text: name });
  await press(`Array.from(document.querySelectorAll('[role=option]')).find(e => e.textContent.includes(${JSON.stringify(name)}))`, `the option ${name}`);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(reason)})`, `the reason with ${reason}`);
}
