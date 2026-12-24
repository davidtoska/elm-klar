// Browser cases for single sign-on (COMMON 4.3), slice E7, journey JE7: as Kari require single
// sign-on, sign out; Emma's password is refused with the offer, and the simulated identity provider
// signs her in. Then the certificate rules as staff, and what a read-only member sees.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, click, fill, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };
const ASTRID = { email: 'astrid@fjordbase.example', password: 'console-admin-1' };
const EMMA = { email: 'emma@nordlys.example', password: 'console-member-1' };

let app;
let page;
let astrid;
let nordlys;
let hafslund;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  astrid = await sessionCookie(app.url, ASTRID);
  nordlys = (await api(app.url, astrid, 'GET', '/api/tenants?q=Nordlys Energi')).body.items[0].id;
  hafslund = (await api(app.url, astrid, 'GET', '/api/tenants?q=Hafslund')).body.items[0].id;
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function clickId(id) {
  const target = `document.getElementById(${JSON.stringify(id)})`;
  await page.wait(`!!${target} && !${target}.disabled && ${target}.getAttribute('aria-disabled') !== 'true'`, `#${id} enabled`);
  await frames(page);
  const position = await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

async function heading(text) {
  await page.wait(`document.querySelector('h1')?.textContent.trim() === ${JSON.stringify(text)}`, `heading ${text}`);
  await frames(page);
}

async function as(person) {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, person);
  await page.wait(`!document.querySelector('#sign-in') && !!document.querySelector('nav')`, 'the shell');
}

const sso = async () => (await api(app.url, astrid, 'GET', `/api/tenants/${nordlys}/sso`)).body;

// The button inside the open dialog, by its text.
const confirmWith = text => clickFirst(`Array.from(document.querySelectorAll('[role=alertdialog] button,[role=dialog] button')).find(b => b.textContent.trim() === ${JSON.stringify(text)})`, `dialog button ${text}`);
// A row that is a button, by a part of its text.
const clickButton = text => clickFirst(`Array.from(document.querySelectorAll('button')).find(b => b.textContent.includes(${JSON.stringify(text)}))`, `button with ${text}`);

async function clickFirst(target, what) {
  await page.wait(`!!${target}`, what);
  await frames(page);
  const position = await page.evaluate(`(() => { const r = ${target}.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

test('JE7 require single sign-on: the password is refused, the simulated provider signs Emma in', { timeout: 240000 }, async () => {
  await as(KARI);
  await page.navigate(`${app.url}/tenants/${nordlys}/security`);
  await heading('Security');
  await click(page, 'link', 'Single sign-on');
  await heading('Single sign-on');
  await see(page, 'The test passed.');
  assert.deepEqual(await checkPage(page), []);
  await clickId('sso-enforce');
  await see(page, 'Require single sign-on?');
  await see(page, 'Owners keep their password');
  await confirmWith('Require single sign-on');
  await see(page, 'Single sign-on is now required.');
  assert.equal((await sso()).enforced, true);
  await page.wait(`!document.getElementById('sso-save')`, 'the form to give way while it is required');
  // Sign out with the user menu, then Emma's password.
  await click(page, 'button', 'User menu');
  await click(page, 'menuitem', 'Sign out');
  await page.wait(`!!document.querySelector('#sign-in-email')`, 'the sign-in page');
  await fill(page, 'Email', EMMA.email);
  await fill(page, 'Password', EMMA.password);
  await page.key('Enter');
  await see(page, 'Nordlys Energi AS requires single sign-on.');
  assert.deepEqual(await checkPage(page), []);
  await clickId('sign-in-sso-continue');
  await heading('Simulated identity provider');
  assert.equal(await page.evaluate('location.pathname'), '/sso/nordlys');
  await page.wait(`document.querySelectorAll('#sso-members li').length === 3`, 'three members');
  assert.deepEqual(await checkPage(page), []);
  await clickButton('emma@nordlys.example');
  await page.wait(`!!document.querySelector('nav') && document.body.innerText.includes('Emma Dahl')`, 'Emma in the product');
  assert.equal(await page.evaluate('location.pathname'), '/', 'the address is the start page');
  // Emma may look, not change.
  await page.navigate(`${app.url}/tenants/${nordlys}/sso`);
  await heading('Single sign-on');
  await see(page, 'Only an owner can change single sign-on.');
  assert.equal(await page.evaluate(`['sso-save','sso-test','sso-enforce','sso-relax','sso-deactivate'].filter(id => document.getElementById(id)).length`), 0);
  // The Owner's password still works, and she can end the requirement.
  await as(KARI);
  await page.navigate(`${app.url}/tenants/${nordlys}/sso`);
  await clickId('sso-relax');
  await confirmWith('Stop requiring');
  await see(page, 'Single sign-on is no longer required.');
  assert.equal((await sso()).enforced, false);
  assert.deepEqual(problems(page, /409|401/), []);
});

test('E7 an expired certificate fails the test; a new one is saved, tested and activated', { timeout: 240000 }, async () => {
  const good = (await sso()).certificatePem;
  await as(ASTRID);
  await page.navigate(`${app.url}/tenants/${hafslund}/sso`);
  await heading('Single sign-on');
  await see(page, 'Expired');
  await clickId('sso-test');
  await see(page, 'The test failed: the certificate has expired.');
  assert.equal(await page.evaluate(`(e => e.disabled || e.getAttribute('aria-disabled') === 'true')(document.getElementById('sso-activate'))`), true);
  // The server's own rule lands on its field.
  await fill(page, 'Certificate (PEM)', 'not a certificate');
  await clickId('sso-save');
  await see(page, 'Paste one certificate in PEM form');
  await fill(page, 'Certificate (PEM)', good);
  await clickId('sso-save');
  await see(page, 'The connection is saved.');
  await clickId('sso-test');
  await see(page, 'The test passed.');
  await clickId('sso-activate');
  await see(page, 'The connection is active.');
  await see(page, 'No verified domains.');
  assert.equal((await api(app.url, astrid, 'GET', `/api/tenants/${hafslund}/sso`)).body.status, 'active');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /422|409|401/), []);
});

test('E7 an address with no connection says so, in Norwegian too', { timeout: 120000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await page.navigate(`${app.url}/sso/nobody`);
  await page.wait(`/No single sign-on here|Ingen enkel pålogging her/.test(document.body.innerText)`, 'the refusal');
  assert.deepEqual(await checkPage(page), []);
});
