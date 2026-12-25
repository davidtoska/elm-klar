// Browser case for the security policy (COMMON 4.3), slice E2, journey JE2: as Kari flip "Require
// two-step sign-in" with no grace and see the impact line equal the API's number; sign in as Emma
// and land on the enrolment page; enter the demo code; she is in. One server, one browser.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, fill, focusSeen, frames, see, sessionCookie, signIn, startApp } from './server.mjs';
import { driver } from './drive.mjs';

const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };
const ASTRID = { email: 'astrid@fjordbase.example', password: 'console-admin-1' };
const EMMA = { email: 'emma@nordlys.example', password: 'console-member-1' };

let app;
let page;
let tenantId;
let kariCookie;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  kariCookie = await sessionCookie(app.url, KARI);
  tenantId = (await api(app.url, kariCookie, 'GET', '/api/session')).body.tenantId;
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function clickAt(position) {
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

async function clickId(id) {
  await page.wait(`!!document.getElementById(${JSON.stringify(id)})`, `#${id}`);
  await clickAt(await page.evaluate(`(() => { const e = document.getElementById(${JSON.stringify(id)}); e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`));
}

async function heading(text) {
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim() === ${JSON.stringify(text)}`, `heading ${text}`);
  await frames(page);
}

test('JE2 require two-step: the impact equals the API, Emma enrols with the demo code and is in', { timeout: 300000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, KARI);
  await page.wait(`document.body.innerText.includes('Kari Nordmann') && !document.querySelector('#sign-in')`, 'the shell');
  await page.navigate(`${app.url}/tenants/${tenantId}/security`);
  await heading('Security');
  await page.wait(`!!document.getElementById('security-impact')`, 'the impact line');
  const impact = (await api(app.url, kariCookie, 'GET', `/api/tenants/${tenantId}/security/impact`)).body;
  const line = await page.evaluate(`document.getElementById('security-impact').innerText`);
  assert.ok(line.includes(`${impact.withoutMfa} of ${impact.members} members`), `the impact line "${line}" equals the API ${JSON.stringify(impact)}`);
  assert.deepEqual(await checkPage(page), []);
  // Flip the switch, no grace, save the section.
  await clickId('security-require-mfa');
  await fill(page, 'Grace period in days', '0');
  // Kari has no second factor herself: the page says so before she saves (console-2-4).
  await see(page, 'This applies to you too.');
  await clickId('security-save-mfa');
  await page.wait(`!!document.getElementById('mfa-page')`, 'the set-up page at once, without a reload (console-2-4)');
  const saved = await api(app.url, await sessionCookie(app.url, ASTRID), 'GET', `/api/tenants/${tenantId}/security`);
  assert.equal(saved.body.requireMfa, true);
  assert.equal(saved.body.mfaGraceDays, 0);
  await heading('Set up two-step sign-in');
  // Emma signs in and lands on the enrolment page, whatever the address says.
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, EMMA);
  await heading('Set up two-step sign-in');
  await clickId('mfa-start');
  await page.wait(`!!document.getElementById('mfa-demo')`, 'the demo code');
  const code = (await page.evaluate(`document.getElementById('mfa-demo').innerText`)).match(/\d{6}/)[0];
  assert.match(await page.evaluate(`document.body.innerText`), /Demo/);
  await page.evaluate(`(() => { const e = document.querySelector('#mfa-page input[type=text],#mfa-page input[inputmode=numeric],#mfa-page input:not([type=hidden])'); e.focus(); })()`);
  await page.send('Input.insertText', { text: code });
  await page.wait(`!document.getElementById('mfa-page')`, 'the enrolment page to give way');
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim() !== 'Set up two-step sign-in'`, 'a page of the product');
  await page.wait(`document.body.innerText.includes('Emma Dahl') && !document.getElementById('mfa-page')`, 'Emma in the product');
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loading to end');
  assert.equal((await api(app.url, await sessionCookie(app.url, EMMA), 'GET', '/api/session')).body.secondFactor.state, 'code', 'a new sign-in asks for the code now');
  assert.deepEqual(await checkPage(page), []);
});

const go = driver(() => ({ page, app }));

const digits = async code => { for (const d of code) await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: d, text: d }).then(() => frames(page)); };

test('console-f3-2: after a wrong code the right one can be typed at once, at set-up and at sign-in', { timeout: 300000 }, async () => {
  const boxes = () => page.evaluate(`Array.from(document.querySelectorAll('input[id^=mfa-code]')).map(e => e.value || '_').join('')`);
  const astrid = await sessionCookie(app.url, ASTRID);
  const { version } = (await api(app.url, astrid, 'GET', `/api/tenants/${tenantId}/security`)).body;
  assert.equal((await api(app.url, astrid, 'PUT', `/api/tenants/${tenantId}/security`, { section: 'mfa', version, requireMfa: true, mfaGraceDays: 0 })).status, 200);
  const wrongThenRight = async code => {
    await page.wait(`!!document.getElementById('mfa-code')`, 'the code boxes');
    await page.evaluate(`document.getElementById('mfa-code').focus()`);
    await digits('000000');
    await page.wait(`document.activeElement?.id === 'mfa-code' && !Array.from(document.querySelectorAll('input[id^=mfa-code]')).some(e => e.value)`, 'empty boxes and the focus in the first');
    await digits(code.slice(0, 3));
    assert.match(await boxes(), /^\d{3}___$/);
    await digits(code.slice(3));
    await page.wait(`!document.getElementById('mfa-page')`, 'in');
  };
  const person = { email: 'ola@nordlys.example', password: 'console-integrations-1' };
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, person);
  await go.id('mfa-start');
  await page.wait(`!!document.getElementById('mfa-demo')`, 'the demo code');
  const code = /\d{6}/.exec(await page.evaluate(`document.getElementById('mfa-demo').innerText`))[0];
  await wrongThenRight(code);
  await page.send('Network.clearBrowserCookies');
  await signIn(page, app.url, person);
  await heading('Enter your code');
  await wrongThenRight(code);
});

test('console-f3-7: a refused security setting takes the person to its field, and what is written on the other cards stays', { timeout: 300000 }, async () => {
  await go.as('astrid');
  await go.open(`/tenants/${tenantId}/security`);
  await fill(page, 'Idle after minutes (5 to 720)', '45');
  await fill(page, 'Grace period in days', '99');
  await clickId('security-save-mfa');
  await focusSeen(page, 'security-grace');
  await fill(page, 'Minimum password length', '2');
  await clickId('security-save-password');
  await focusSeen(page, 'security-min-length');
  await fill(page, 'Minimum password length', '12');
  await clickId('security-save-password');
  await see(page, 'The security settings are saved.');
  assert.equal(await page.evaluate(`document.getElementById('security-idle').value`), '45');
  // someone else changes the same card in the meantime
  const astrid = await sessionCookie(app.url, ASTRID);
  const { version } = (await api(app.url, astrid, 'GET', `/api/tenants/${tenantId}/security`)).body;
  assert.equal((await api(app.url, astrid, 'PUT', `/api/tenants/${tenantId}/security`, { section: 'sessions', version, sessionHours: 10, idleMinutes: 90 })).status, 200);
  await clickId('security-save-sessions');
  await focusSeen(page, 'security-conflict');
  await go.press('Use all yours');
  await go.press('Apply resolved values');
  await focusSeen(page, 'security-save-mfa');
  await clickId('security-save-sessions');
  const saved = async () => (await api(app.url, astrid, 'GET', `/api/tenants/${tenantId}/security`)).body;
  for (let i = 0; i < 50 && (await saved()).idleMinutes !== 45; i++) await frames(page);
  assert.deepEqual([(await saved()).idleMinutes, (await saved()).sessionHours], [45, 10]);
});

test('console-2-6: removing a domain names it and asks first', { timeout: 300000 }, async () => {
  const astrid = await sessionCookie(app.url, ASTRID);
  const domains = async () => (await api(app.url, astrid, 'GET', `/api/tenants/${tenantId}/domains`)).body.items;
  const one = (await domains()).find((d) => d.name === 'nordlys.example') || (await domains())[0];
  await go.as('astrid');
  await go.open(`/tenants/${tenantId}/security`);
  await go.id(`domain-remove-${one.id}`);
  assert.ok((await go.dialog()).includes(`Remove ${one.name}?`));
  await page.key('Escape');
  await go.noDialog();
  assert.equal((await domains()).some((d) => d.id === one.id), true, 'Escape removes nothing');
  await go.id(`domain-remove-${one.id}`);
  await go.dialog();
  await go.press('Remove');
  await go.noDialog();
  await page.wait(`!document.getElementById('domain-remove-${one.id}')`, 'the row gone');
  assert.equal((await domains()).some((d) => d.id === one.id), false);
});
