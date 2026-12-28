// Browser cases for the invitations of Console (COMMON 4.3), slice S6: J1 invite and accept, the
// four refusal pages of the accept link, Undo of a revoke and Copy link after a Resend. One
// server and one browser for the file, on port 0.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, fill, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const KARI = { email: 'kari@nordlys.example', password: 'console-owner-1' };

let app;
let page;
let cookie;
let tenantId;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  cookie = await sessionCookie(app.url, KARI);
  tenantId = (await api(app.url, cookie, 'GET', '/api/session')).body.tenantId;
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function settled(heading) {
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim() === ${JSON.stringify(heading)}`, `heading ${heading}`);
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loading to end');
  await frames(page);
}

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.wait(`!window.__old && document.readyState === 'complete'`, `the page at ${path} to load`);
}

async function press(text) {
  const target = `Array.from(document.querySelectorAll('button,a,[role=radio],[role=menuitem],label')).find(e => e.getBoundingClientRect().width > 0 && e.textContent.includes(${JSON.stringify(text)}))`;
  await page.wait(`!!${target}`, `button with ${text}`);
  const position = await page.evaluate(`(() => { const e = ${target}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

async function signedInAsKari() {
  await page.send('Network.clearBrowserCookies');
  await open('/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, KARI);
  await page.wait(`document.body.innerText.includes('Kari Nordmann') && !document.querySelector('#sign-in')`, 'the shell with the name');
}

// Types into the n-th email field of the invite form (rows have the same label).
async function typeEmail(n, text) {
  const target = `document.querySelectorAll('#invite-form input[type=text], #invite-form input[type=email]')[${n}]`;
  await page.wait(`!!${target}`, `email field ${n}`);
  await page.evaluate(`(() => { const e = ${target}; e.focus(); e.select && e.select(); })()`);
  await page.send('Input.insertText', { text });
  await frames(page);
}

const list = async (query = '') => (await api(app.url, cookie, 'GET', `/api/tenants/${tenantId}/invitations?pageSize=100${query}`)).body;

test('J1 invite and accept: an error on its row, the fix, links, and the new member signs in', { timeout: 240000 }, async () => {
  await signedInAsKari();
  const before = (await list()).total;
  await open(`/tenants/${tenantId}/invitations/new`);
  await settled('Invite members');
  assert.deepEqual(await checkPage(page), [], 'the invite page passes the page checks');
  await see(page, 'seats');
  await typeEmail(0, 'j1.en@nordlys.example');
  await press('Add a person');
  await typeEmail(1, 'emma@nordlys.example');
  await press('Add a person');
  await typeEmail(2, 'j1.tre@nordlys.example');
  await press('Send invitations');
  await see(page, 'already has an account');
  assert.equal((await list()).total, before, 'nothing was created while a row is wrong');
  await typeEmail(1, 'j1.to@nordlys.example');
  await press('Send invitations');
  await see(page, 'The invitations were created');
  assert.equal((await list()).total, before + 3, 'the API total rose by three');
  const links = await page.evaluate(`Array.from(document.querySelectorAll('input[id^=invite-link-]')).map(e => e.value)`);
  assert.equal(links.length, 3);
  assert.match(links[0], /\/invite\/[0-9a-f]{64}$/);
  // The list shows them pending.
  await open(`/tenants/${tenantId}/invitations`);
  await settled('Invitations');
  await see(page, 'j1.tre@nordlys.example');
  // Signed out, the link opens the accept page.
  await page.send('Network.clearBrowserCookies');
  await open(new URL(links[0]).pathname);
  await page.wait(`!!document.querySelector('#accept-card')`, 'the accept card');
  await see(page, 'Nordlys Energi AS');
  assert.deepEqual(await checkPage(page), [], 'the accept page passes the page checks');
  await fill(page, 'Name', 'Jens Engen');
  await fill(page, 'Password', 'a-long-password-1');
  await fill(page, 'Repeat the password', 'another-password-1');
  await press('Create account and sign in');
  await see(page, 'The passwords do not match');
  await fill(page, 'Repeat the password', 'a-long-password-1');
  await press('Create account and sign in');
  await page.wait(`document.body.innerText.includes('Jens Engen') && !document.querySelector('#accept-card')`, 'the shell as the new member');
  const mine = (await list('&status=accepted&q=j1.en')).items;
  assert.equal(mine.length, 1, 'the API shows the invitation accepted');
  // The same link a second time says it is used.
  await page.send('Network.clearBrowserCookies');
  await open(new URL(links[0]).pathname);
  await page.wait(`!!document.querySelector('#accept-refused')`, 'the refusal page');
  await see(page, 'already been used');
  assert.deepEqual(problems(page, /401|409|Failed to load resource/), []);
});

test('the refusal pages: unknown and revoked each say their own thing (used is in J1, expired in Go)', { timeout: 240000 }, async () => {
  await page.send('Network.clearBrowserCookies');
  await open('/invite/' + 'f'.repeat(64));
  await page.wait(`!!document.querySelector('#accept-refused')`, 'the unknown page');
  await see(page, 'This link is not valid');
  const text = await page.evaluate('document.body.innerText');
  assert.ok(!/Ask .* for a new invitation/.test(text), 'unknown names nobody');
  // A revoked one.
  const made = await api(app.url, cookie, 'POST', `/api/tenants/${tenantId}/invitations`, { invitations: [{ email: 'revoked.one@nordlys.example', roleId: 5 }, { email: 'lapsed.one@nordlys.example', roleId: 5 }] });
  assert.equal(made.status, 201, made.text);
  const [revoked, lapsed] = made.body.items;
  assert.equal((await api(app.url, cookie, 'DELETE', `/api/tenants/${tenantId}/invitations/${revoked.id}`)).status, 200);
  await open(revoked.acceptLink);
  await page.wait(`!!document.querySelector('#accept-refused')`, 'the revoked page');
  await see(page, 'withdrawn');
  await see(page, 'Ask Kari Nordmann for a new invitation');
  // Expired is covered by the Go test (the browser's server clock is fixed); used is in J1.
  assert.ok(lapsed.acceptLink.startsWith('/invite/'));
});

test('Revoke shows Undo and Undo restores the invitation; Resend opens the link dialog', { timeout: 240000 }, async () => {
  await signedInAsKari();
  const made = await api(app.url, cookie, 'POST', `/api/tenants/${tenantId}/invitations`, { invitations: [{ email: 'undo.me@nordlys.example', roleId: 5 }] });
  const id = made.body.items[0].id;
  await open(`/tenants/${tenantId}/invitations?q=undo.me`);
  await settled('Invitations');
  await see(page, 'undo.me@nordlys.example');
  await openRowMenu();
  await press('Revoke');
  await see(page, 'was revoked');
  assert.equal((await list('&q=undo.me')).items[0].status, 'revoked');
  await press('Undo');
  await see(page, 'The invitation was restored');
  // the toast can come before the list is read again: until then the row is revoked, with no menu, and the first menu is another row's
  await page.wait(`!!Array.from(document.querySelectorAll('table tbody tr')).find(r => r.textContent.includes('undo.me'))?.querySelector('button[aria-haspopup]')`, 'the row to have its menu again');
  assert.equal((await list('&q=undo.me')).items[0].status, 'pending');
  await openRowMenu();
  await press('Resend');
  await page.wait(`!!document.querySelector('#invitation-link')`, 'the link dialog');
  assert.match(await page.evaluate(`document.querySelector('#invitation-link').value`), /\/invite\/[0-9a-f]{64}$/);
  assert.ok(id > 0);
  // Closing the dialog gives focus back to the actions button of the row, also from "Copy link".
  const onRowButton = `document.activeElement === document.querySelector('table tbody tr button[aria-haspopup]')`;
  await page.key('Escape');
  await page.wait(onRowButton, 'focus on the actions of the row after Resend');
  await openRowMenu();
  await press('Copy link');
  await page.wait(`!!document.querySelector('#invitation-link')`, 'the link dialog again');
  await page.key('Escape');
  await page.wait(onRowButton, 'focus on the actions of the row after Copy link');
});

async function openRowMenu() {
  const target = `document.querySelector('table tbody tr button[aria-haspopup]')`;
  await page.wait(`!!${target}`, 'the row menu button');
  await page.evaluate(`${target}.click()`);
  await frames(page);
}

test('console-f2-5: an error under the email leaves the role beside it where it is', { timeout: 240000 }, async () => {
  await signedInAsKari();
  await open(`/tenants/${tenantId}/invitations/new`);
  await settled('Invite members');
  await typeEmail(0, 'feil');
  await press('Send invitations');
  await see(page, 'Invalid email address');
  const tops = await page.evaluate(`[document.querySelector('input[id^=invite-invitations-][id$=-email]').closest('.klar-input'), document.querySelector('button[id^=invite-invitations-][id$=-role]')].map(e => Math.round(e.getBoundingClientRect().top))`);
  assert.ok(Math.abs(tops[0] - tops[1]) <= 2, `the two fields are level: ${tops}`);
});

// The server has done it, and the page hears that the network failed: the link is in no other answer.
test('a lost answer with a link: pressed again it says that the invitation went out and how to get a new link', { timeout: 240000 }, async () => {
  const lose = () => page.evaluate(`(() => { const Real = window.XMLHttpRequest; let left = 1;
    window.XMLHttpRequest = class extends Real {
      constructor() { super(); this.addEventListener('load', (event) => {
        if (left > 0 && this.verb === 'POST' && this.address.includes('/invitations')) { left--; window.__lost = true; event.stopImmediatePropagation(); this.dispatchEvent(new ProgressEvent('error')); } }); }
      open(method, address, ...rest) { this.verb = method; this.address = address; super.open(method, address, ...rest); }
    }; })()`);
  const lost = async () => { await page.wait('window.__lost === true', 'the lost answer'); await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'the page to be ready again'); };
  await signedInAsKari();
  await open(`/tenants/${tenantId}/invitations/new`);
  await settled('Invite members');
  await typeEmail(0, 'lost.link@nordlys.example');
  await lose();
  await press('Send invitations');
  await lost();
  const made = (await list('&q=lost.link')).items;
  assert.equal(made.length, 1, 'the server had done it');
  await press('Send invitations');
  await see(page, 'The invitations were sent, but the answer with their links never arrived');
  assert.equal((await list('&q=lost.link')).items.length, 1, 'and did it once');

  await open(`/tenants/${tenantId}/invitations?q=lost.link`);
  await settled('Invitations');
  await see(page, 'lost.link@nordlys.example');
  await lose();
  await openRowMenu();
  await press('Resend');
  await lost();
  await openRowMenu();
  await press('Resend');
  await see(page, 'The invitation was sent again, but the answer with its link never arrived');
  await openRowMenu();
  await press('Resend');
  await page.wait(`!!document.querySelector('#invitation-link')`, 'the new link');
  await page.key('Escape');
});
