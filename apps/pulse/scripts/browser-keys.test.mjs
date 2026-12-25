// Pulse browser file, slice S23: keyboard, search and resilience.
// C11 keys only (sign in, palette to an incident, a note saved with Ctrl+Enter, the shortcut sheet, the log keys),
// C12 empty and failed (the search page offline keeps its rows; the overview keeps its numbers with the time of the
// last answer), C13 session ended (a draft note survives a lost cookie and a new sign-in).
import test, { after, before, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';

const aisha = ['aisha.rahman@brygga.example', 'pulse-engineer-1'];

let app;
let page;

before(async () => {
  app = await startPulse();
  page = await browser({ waitMs: 20000 });
});

beforeEach(() => { page.errors.length = 0; });

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

const text = () => page.evaluate('(document.body ? document.body.innerText : "")');
const see = (words) => page.wait(`(document.body ? document.body.innerText : "").includes(${JSON.stringify(words)})`, `text "${words}"`);
const gone = (words) => page.wait(`!(document.body ? document.body.innerText : "").includes(${JSON.stringify(words)})`, `no text "${words}"`);
const where = () => page.evaluate('location.pathname + location.search');
const active = () => page.evaluate('document.activeElement ? (document.activeElement.id || document.activeElement.tagName) : ""');
const type = async (words) => { await page.send('Input.insertText', { text: words }); await page.evaluate('new Promise(r => requestAnimationFrame(() => r(1)))'); };
// failures the cases provoke on purpose (offline, the ended session) are not page errors
const noise = () => page.errors.filter(e => !/favicon|api\/session|status of 401|ERR_INTERNET_DISCONNECTED|Failed to fetch|net::/.test(JSON.stringify(e)));

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.send('Page.bringToFront');
  await page.wait('!window.__old && document.readyState === "complete"', `the page at ${path} to load`);
}

const call = (method, path, body) => page.evaluate(`fetch(${JSON.stringify('/api' + path)}, { method: ${JSON.stringify(method)}, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 's23-' + Math.random() }, body: ${body === undefined ? 'undefined' : JSON.stringify(JSON.stringify(body))} }).then(async r => ({ status: r.status, body: await r.json().catch(() => ({})) }))`);

// Tab until the element `id` (or a password field) has the focus: the sign-in form by keys alone.
async function tabTo(test, label) {
  for (let i = 0; i < 25; i++) {
    if (await page.evaluate(test)) return;
    await page.key('Tab');
  }
  assert.fail(`Tab never reached ${label}`);
}

async function signInByKeys([email, password]) {
  await see('Demo users');
  await tabTo('document.activeElement && document.activeElement.id === "sign-in-email"', 'the email field');
  await type(email);
  await tabTo('document.activeElement && document.activeElement.type === "password"', 'the password field');
  await type(password);
  await page.key('Enter');
  await see('Sign out');
}

async function signOutIfIn() {
  await open('/sign-in');
  await page.wait('(document.body ? document.body.innerText : "").includes("Demo users") || (document.body ? document.body.innerText : "").includes("Sign out")');
  if ((await text()).includes('Sign out')) {
    await page.click('#sign-out');
    await see('Demo users');
  }
}

test('C11 keys only: sign in, Ctrl+K to an incident, n and Ctrl+Enter save a note, ? lists the keys, g l and / on the logs', { timeout: 120000 }, async () => {
  await signOutIfIn();
  await signInByKeys(aisha);
  const made = await call('POST', '/incidents', { title: 'Keys only checkout fault', severity: 'sev3', serviceKey: 'payments' });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const n = made.body.number;
  // the palette's remote section comes from /api/search
  await page.key('k', 2);
  await page.wait('!!document.querySelector("[role=dialog] input, [role=combobox]")', 'the palette');
  await type('Keys only checkout');
  await page.wait(`Array.from(document.querySelectorAll("[role=option]")).some(o => o.textContent.includes("Keys only checkout fault"))`, 'the incident in the palette');
  // no command matches the words, so the first option is the incident from the remote section
  await page.key('Enter');
  await page.wait(`location.pathname === "/incidents/${n}"`, 'the incident page');
  // the palette holds the same words: the page is there when its note field is. The palette gives the focus back and the
  // shell takes it to the page at about the same time, so wait until it stands still.
  await page.wait('!!document.getElementById("incident-note") && !document.querySelector("[role=dialog]")', 'the incident page');
  await page.wait('(() => { const e = document.activeElement; window.__rest = window.__at === e ? (window.__rest || 0) + 1 : 0; window.__at = e; return window.__rest >= 10; })()', 'the focus to stand still');
  await see('Keys only checkout fault');
  await page.key('n');
  await page.wait('document.activeElement && document.activeElement.tagName === "TEXTAREA"', 'the note field');
  await type('Written with keys alone.');
  await page.key('Enter', 2);
  await see('Note added.');
  await page.wait('document.activeElement && document.activeElement.tagName === "TEXTAREA" && document.activeElement.value === ""', 'the emptied composer');
  await page.key('Escape');
  await page.evaluate('document.activeElement && document.activeElement.blur && document.activeElement.blur()');
  // every action of screen 16 is in the sheet
  await page.key('?');
  await page.wait('!!document.querySelector("[role=dialog]")', 'the shortcut sheet');
  const sheet = await page.evaluate('document.querySelector("[role=dialog]").innerText');
  for (const words of ['Acknowledge', 'Write a note', 'Add the note', 'Escalate now', 'Add responder', 'Print the incident', 'Go to search']) {
    assert.ok(sheet.includes(words), `the sheet lists "${words}"`);
  }
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]")', 'the sheet closed');
  // the sheet gives the focus back to the note field a moment after it closed; leave it so the next keys reach the shell
  await page.wait('document.activeElement && document.activeElement.id === "incident-note"', 'the focus back in the note field');
  await page.evaluate('document.activeElement && document.activeElement.blur && document.activeElement.blur()');
  // screen 7's keys
  await page.key('g');
  await page.key('l');
  await page.wait('location.pathname === "/logs"', 'g l to the logs');
  await page.wait('!!document.querySelector("#logs-search")', 'the log query');
  await page.key('?');
  await page.wait('!!document.querySelector("[role=dialog]")', 'the shortcut sheet');
  const logSheet = await page.evaluate('document.querySelector("[role=dialog]").innerText');
  for (const words of ['Focus the query', 'Choose the time range', 'Pause or resume refresh', "Filter for the open line's service", "Exclude the open line's host", 'Show context']) {
    assert.ok(logSheet.includes(words), `the log sheet lists "${words}"`);
  }
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]")', 'the sheet closed');
  await page.wait('document.activeElement && document.activeElement !== document.body', 'the focus back on the page');
  await page.key('/');
  await page.wait('document.activeElement && document.activeElement.id === "logs-search"', '/ focuses the query');
  assert.deepEqual(noise(), []);
});

test('C12 search: role-aware hits, an empty search with its clear action, offline keeps the old rows and Try again recovers', { timeout: 120000 }, async () => {
  await open('/search?q=zzqqxx-nothing');
  await page.wait('(document.body ? document.body.innerText : "").includes("Demo users") || (document.body ? document.body.innerText : "").includes("Sign out")');
  if ((await text()).includes('Demo users')) {
    await signInByKeys(aisha);
  }
  await see('Nothing matches');
  await page.click('#search-clear');
  await page.wait('location.pathname === "/search" && location.search === ""', 'the cleared address');
  await page.text('#search-query', 'payments');
  await page.wait('document.body.innerText.includes("Alert rules\\nPayments error rate") && document.body.innerText.includes("Services\\nPayments")', 'services and rules for an engineer');
  await page.wait('location.search === "?q=payments"', 'the query in the address');
  await page.setOffline(true);
  try {
    await page.text('#search-query', 'payment');
    await see('Some data is out of date');
    assert.ok((await text()).includes('Payments error rate'), 'the old rows stay');
  } finally {
    await page.setOffline(false);
  }
  await page.click('button', 'Try again');
  await gone('Some data is out of date');
  assert.ok((await text()).includes('Payments error rate'));
  assert.deepEqual(noise(), []);
});

test('C12 overview offline: the old numbers stay with the time of the last answer, and Try again recovers', { timeout: 120000 }, async () => {
  await open('/?refresh=10s');
  await page.wait('document.querySelectorAll("#chart-requests button[data-tip]").length === 60', 'the 1 h chart drawn');
  await page.setOffline(true);
  try {
    await see('Some data is out of date');
    await see('Last answer from the server at');
    assert.equal(await page.evaluate('document.querySelectorAll("#chart-requests button[data-tip]").length'), 60, 'the old points stay');
  } finally {
    await page.setOffline(false);
  }
  await page.click('button', 'Try again');
  await gone('Some data is out of date');
  await gone('Last answer from the server at');
});

test('C13 session ended: the cookie goes, the next action shows sign-in with a message, and the draft note is back after signing in', { timeout: 120000 }, async () => {
  await open('/incidents');
  await page.wait('(document.body ? document.body.innerText : "").includes("Demo users") || (document.body ? document.body.innerText : "").includes("Sign out")');
  if ((await text()).includes('Demo users')) {
    await signInByKeys(aisha);
  }
  const made = await call('POST', '/incidents', { title: 'Draft survives sign-in', severity: 'sev4', serviceKey: 'payments' });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const n = made.body.number;
  await open(`/incidents/${n}`);
  await see('Draft survives sign-in');
  await page.key('n');
  await page.wait('document.activeElement && document.activeElement.tagName === "TEXTAREA"', 'the note field');
  await type('A draft that must not be lost.');
  await page.send('Network.clearBrowserCookies');
  await page.click('#note-add');
  await see('Your session has ended. Sign in again.');
  assert.equal(await where(), `/incidents/${n}`, 'the address stays');
  await signInByKeys(aisha);
  await see('Draft survives sign-in');
  await page.wait('Array.from(document.querySelectorAll("textarea")).some(t => t.value === "A draft that must not be lost.")', 'the draft back in the composer');
  assert.equal(await where(), `/incidents/${n}`);
  assert.deepEqual(noise(), []);
});
