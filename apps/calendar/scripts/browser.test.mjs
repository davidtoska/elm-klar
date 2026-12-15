// Northstar browser cases. N0 holds C1 (sign in), the sweep of the four existing pages
// (the shape of C3) and J1 in its current form (create an event). The server is built once,
// started on a free port with a temporary database and a fixed clock, and mounted under
// /calendar-app so that a request URL with a leading slash would fail here.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp } from './server.mjs';

let app;
let page;

before(async () => {
  app = await startApp({ prefix: '/calendar-app' });
  page = await browser({ waitMs: 20000 });
});

after(async () => {
  await page?.close();
  await app?.close();
});

// The failed requests a case caused on purpose (a 401 from the session check or a wrong
// password), then everything else that reached the console.
const problems = (allow = /\/auth\/(me|login)\b/) => page.errors.filter(error => !(allow.test(error.url || '') && /401/.test(error.text || '')));

// The checks of COMMON 2.8 that the existing pages can pass: ARIA references resolve, ids are
// unique, every button, link and field has an accessible name.
async function checkPage() {
  return page.evaluate(`(() => {
    const found = [];
    const ids = [...document.querySelectorAll('[id]')].map(e => e.id);
    for (const id of new Set(ids.filter((id, i) => ids.indexOf(id) !== i))) found.push('duplicate id ' + id);
    for (const e of document.querySelectorAll('[aria-labelledby],[aria-describedby],[aria-controls]')) {
      for (const attribute of ['aria-labelledby', 'aria-describedby', 'aria-controls']) {
        for (const id of (e.getAttribute(attribute) || '').split(/\\s+/).filter(Boolean)) {
          if (!document.getElementById(id)) found.push(attribute + ' points at missing id ' + id);
        }
      }
    }
    for (const e of document.querySelectorAll('button,a[href],input,select,textarea')) {
      if (e.type === 'hidden' || e.closest('[hidden],[aria-hidden="true"]') || e.getClientRects().length === 0) continue;
      const name = e.getAttribute('aria-label') || e.labels?.[0]?.textContent || e.textContent || e.getAttribute('title') ||
        (e.getAttribute('aria-labelledby') || '').split(/\\s+/).map(id => document.getElementById(id)?.textContent || '').join('') || e.getAttribute('placeholder');
      if (!(name || '').trim()) found.push('no accessible name: ' + e.outerHTML.slice(0, 120));
    }
    return found;
  })()`);
}

const signedInSelector = '!!document.querySelector("#create-event")';

// page.navigate waits for an exact address, which the app may rewrite (a fragment added on
// start): load the page and wait for the new document instead.
async function open(url) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url });
  await page.wait('!window.__old && document.readyState === "complete"', `the page at ${url} to load`);
}

test('C1 sign in: a wrong password keeps the email and shows a message; a demo button signs in', { timeout: 300000 }, async () => {
  await open(`${app.url}/`);
  await page.wait('!!document.querySelector("#auth-email")', 'the sign-in form');
  await page.text('#auth-email', 'ada@example.com');
  await page.click('input[type="password"]');
  await page.send('Input.insertText', { text: 'not the password' });
  await page.click('button[type="submit"]');
  await page.wait('document.body.innerText.includes("The email address or the password is wrong.")', 'the wrong-password message');
  assert.equal(await page.evaluate('document.querySelector("#auth-email").value'), 'ada@example.com', 'the email stays');
  assert.equal(await page.evaluate('!!document.querySelector("#create-event")'), false, 'still signed out');
  assert.deepEqual(await checkPage(), []);

  await page.click('button', 'Ada Lovelace (ada@example.com)');
  await page.wait(signedInSelector, 'the calendar after demo sign-in');
  const me = await page.evaluate(`fetch('auth/me').then(r => r.json())`);
  assert.equal(me.email, 'ada@example.com');
  assert.deepEqual(problems(), []);
});

test('C3 sweep of the four existing pages: each draws its content and passes the checks', { timeout: 120000 }, async () => {
  const pages = [
    ['#/', signedInSelector],
    // The workplace opens on its Overview tab; the task table is drawn on the Tasks tab.
    ['#/workplace', 'document.querySelectorAll("#work-data [role=tab]").length > 0 && document.body.innerText.includes("Work items")'],
    ['#/invitations', 'document.body.innerText.includes("Invitations")'],
    ['#/import', 'document.body.innerText.includes("Connections and import")'],
  ];
  for (const [hash, ready] of pages) {
    await page.evaluate(`location.hash = ${JSON.stringify(hash)}`);
    await page.wait(`location.hash === ${JSON.stringify(hash)} && (${ready})`, `the page ${hash}`);
    assert.equal(await page.evaluate('!!document.querySelector(\'a[href="#/workplace"]\')'), true, `${hash}: the link to the workplace`);
    assert.deepEqual(await checkPage(), [], `${hash}: page checks`);
    assert.equal(await page.evaluate('/could not be loaded|Something went wrong/i.test(document.body.innerText)'), false, `${hash}: no error state`);
  }
  assert.deepEqual(problems(), []);
});

test('J1 create an event: the editor opens with focus in the title and Save stores it', { timeout: 120000 }, async () => {
  await page.evaluate('location.hash = "#/"');
  await page.wait(signedInSelector, 'the calendar');
  await page.click('#create-event');
  await page.wait('document.activeElement.id === "event-title"', 'focus in the title');
  await page.text('#event-title', 'J1 Supplier review');
  await page.click('[role="dialog"] button', 'Save');
  await page.wait('!document.querySelector("#event-title")', 'the editor closes');
  const found = await page.evaluate(`fetch('calendar/v3/calendars/primary/events?q=J1%20Supplier').then(r => r.json())`);
  assert.equal(found.items.length, 1, 'the server holds the event');
  assert.equal(found.items[0].summary, 'J1 Supplier review');
  await page.click('#create-event');
  await page.wait('document.activeElement.id === "event-title"');
  await page.key('Escape');
  await page.wait('!document.querySelector("#event-title")');
  assert.equal(await page.evaluate('document.activeElement.id'), 'create-event', 'focus returns to the opener');
  assert.deepEqual(problems(), []);
});

test('the new endpoints answer under the mount prefix', { timeout: 60000 }, async () => {
  const health = await (await fetch(`${app.url}/api/health`)).json();
  assert.equal(health.status, 'ok');
  assert.equal(health.app, 'northstar');
  const oslo = await (await fetch(`${app.url}/api/zones/Europe/Oslo`)).json();
  assert.ok(oslo.eras.length > 40);
});

// First parts of C9 and C10: the language and the mode chosen in the user menu are kept on
// the server and in localStorage, so a reload and a new sign-in have them.
async function chooseFromUserMenu(name) {
  await page.click('button[aria-label="Account menu"]');
  await page.wait('!!document.querySelector("[role=menuitemradio]")', 'the user menu');
  await page.click('[role=menuitemradio]', name);
  await page.wait('!document.querySelector("[role=menuitemradio]")', 'the menu closes');
}

async function checkedInUserMenu() {
  await page.click('button[aria-label="Account menu"]');
  await page.wait('!!document.querySelector("[role=menuitemradio]")', 'the user menu');
  const checked = await page.evaluate(`[...document.querySelectorAll('[role=menuitemradio][aria-checked="true"]')].map(e => e.textContent.trim())`);
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=menuitemradio]")', 'the menu closes');
  return checked;
}

test('C9 and C10 first parts: Norwegian and dark survive a reload and a new sign-in', { timeout: 180000 }, async () => {
  await open(`${app.url}/`);
  await page.wait(signedInSelector, 'the calendar');
  await chooseFromUserMenu('Norsk bokmål');
  await page.wait('(localStorage.getItem("northstar.preferences") || "").includes("nb")', 'the language kept');
  await chooseFromUserMenu('Dark');
  await page.wait('(localStorage.getItem("northstar.preferences") || "").includes("dark")', 'the mode kept');
  const kept = await page.evaluate('JSON.parse(localStorage.getItem("northstar.preferences"))');
  assert.equal(kept.locale, 'nb');
  assert.equal(kept.mode, 'dark');
  // The save to the server is a request of its own: wait until it has landed before reloading.
  await page.wait("(window.__seen = fetch('api/session').then(r => r.json()).then(s => { window.__mode = s.preferences.mode; window.__locale = s.preferences.locale; }), true) && window.__mode === 'dark' && window.__locale === 'nb'", 'the preferences saved on the server');
  const session = await page.evaluate(`fetch('api/session').then(r => r.json())`);
  assert.equal(session.preferences.locale, 'nb');
  assert.equal(session.preferences.mode, 'dark');
  assert.ok(session.permissions.includes('calendar.read'));

  await open(`${app.url}/`);
  await page.wait(signedInSelector, 'the calendar after a reload');
  await expectChoices();

  // A new sign-in on a browser that kept nothing locally: the server's choices apply.
  await page.evaluate('localStorage.removeItem("northstar.preferences")');
  await page.click('button', 'Sign out');
  await page.wait('!!document.querySelector("#auth-email")', 'the sign-in form');
  await page.click('button', 'Ada Lovelace (ada@example.com)');
  await page.wait(signedInSelector, 'the calendar after a new sign-in');
  await page.wait(`document.querySelector('button[aria-label="Account menu"]') !== null`);
  await expectChoices();
  // Signing out while the page still loads leaves requests in flight whose 401 is not an error of the page; any other error fails.
  assert.deepEqual(problems(/./), []);
});

// The session answer is applied a moment after the page shows: look again until the menu
// holds the kept choices.
async function expectChoices() {
  let seen = [];
  for (let attempt = 0; attempt < 10; attempt++) {
    seen = (await checkedInUserMenu()).filter(t => t !== 'Normal');
    if (seen.join() === 'Norsk bokmål,Dark') return;
    await new Promise(resolve => setTimeout(resolve, 500));
  }
  assert.deepEqual(seen, ['Norsk bokmål', 'Dark']);
}
