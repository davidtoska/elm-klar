import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, problems, checkPage } from './server.mjs';

// S20: the palette, the search page, the shortcut help and the single-key switch.
// C11 (keys only: Mod+K, type, Enter navigates; ? opens the help; Escape closes it and focus
// returns) and K1 (the whole of J1's navigation by keys, and with single keys off only Mod works).
let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const ADA = { email: 'agent@helpdesk.test', password: 'helpdesk-agent-1', name: 'Ada Lindqvist' };
const KNOWN = /duplicate id: ticket-(edit|props)-/;
const PROBE_401 = /status of 401/;
const ALLOWED = new RegExp(KNOWN.source + "|" + PROBE_401.source);
const CTRL = 2;

async function open(route) {
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait('location.origin === ' + JSON.stringify(new URL(server.url).origin) + ' && document.readyState === "complete"', 'the page to load');
}

async function asAda(route) {
  await open(route);
  await page.wait('document.querySelector("#sign-in-submit") || document.querySelector("h1")', 'the sign-in page or a page');
  if (await page.evaluate('!!document.querySelector("#sign-in-submit")')) {
    await fill(page, 'Email', ADA.email);
    await fill(page, 'Password', ADA.password);
    await page.click('#sign-in-submit');
  }
  await page.wait(`!document.querySelector("#sign-in-submit") && document.body.innerText.includes(${JSON.stringify(ADA.name)})`, 'Ada signed in');
}

// One key as a person types it.
async function type(ch, modifiers = 0) {
  const code = ch.length === 1 ? ch.toUpperCase().charCodeAt(0) : 0;
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: ch, text: modifiers || ch.length !== 1 ? undefined : ch, windowsVirtualKeyCode: code, modifiers });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: ch, windowsVirtualKeyCode: code, modifiers });
  await new Promise(resolve => setTimeout(resolve, 80));
}

const path = () => page.evaluate('location.pathname');
const dialogOpen = () => page.evaluate('!!document.querySelector("[role=dialog]")');
const inContent = () => page.evaluate('!!document.activeElement && document.activeElement.tagName !== "BODY" && !document.activeElement.closest("[role=dialog]")');

async function until(read, ok, what) {
  let value;
  for (let i = 0; i < 100; i++) {
    value = await read();
    if (ok(value)) return value;
    await new Promise(resolve => setTimeout(resolve, 100));
  }
  assert.fail(`${what}: ${JSON.stringify(value)}`);
}

test('C11 Keys only: Mod+K and #id opens a ticket, ? opens the help and Escape closes it, a text search lists hits by kind', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, ADA.email, ADA.password);
  const first = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=1')).body.items[0];
  await asAda('/tickets');
  await page.wait('document.querySelector("h1")?.textContent.includes("Tickets")', 'the ticket list');

  // The palette opens by Mod+K, finds the ticket by number and Enter opens it.
  await type('k', CTRL);
  await page.wait('!!document.querySelector("[role=dialog] [role=combobox], [role=dialog] input")', 'the palette');
  await page.send('Input.insertText', { text: '#' + first.id });
  await page.wait(`Array.from(document.querySelectorAll("[role=option]")).some(o => o.textContent.includes(${JSON.stringify(first.subject)}))`, 'the ticket among the hits');
  await page.key('Enter');
  await page.wait(`location.pathname === "/tickets/${first.id}"`, 'the ticket opened by its number');
  await until(dialogOpen, open => !open, 'the palette closed');
  assert.ok(await inContent(), 'focus is in the page after the palette navigated');

  // The same palette runs a command with an argument and a navigation command.
  await type('k', CTRL);
  await page.wait('!!document.querySelector("[role=dialog] input")', 'the palette again');
  await page.send('Input.insertText', { text: 'ticket ' + first.id });
  await page.wait(`Array.from(document.querySelectorAll("[role=option]")).some(o => o.textContent.includes("Open ticket #${first.id}"))`, 'the command with its argument');
  await page.key('Escape');
  await until(dialogOpen, open => !open, 'Escape closed the palette');

  // ? opens the shortcut help, Escape closes it.
  await type('?');
  await page.wait('document.querySelector("[role=dialog]")?.textContent.includes("Keyboard shortcuts")', 'the shortcut help');
  assert.ok(await page.evaluate('document.querySelector("[role=dialog]").textContent.includes("Open the command palette")'), 'the help lists the palette key');
  await page.key('Escape');
  await until(dialogOpen, open => !open, 'Escape closed the help');

  // The search page: three kinds with marks in the hits.
  await open('/search?q=refund');
  await page.wait('document.querySelector("h1")?.textContent.includes("Search")', 'the search page');
  await page.wait('document.querySelectorAll("#search-ticket, #search-message, #search-customer, #search-organisation").length === 4 && !document.querySelector("[aria-busy=true]")', 'the four sections');
  const api_ = (await api(server.url, cookie, 'GET', '/api/search?q=refund&kind=message')).body;
  assert.ok(api_.total > 0, 'the seed has messages with refund');
  assert.ok(await page.evaluate('document.querySelectorAll("#search-message mark").length > 0'), 'the matching words are marked');
  const badge = await page.evaluate('document.querySelector("#search-message")?.textContent');
  assert.ok(badge.includes(String(api_.total)), 'the section shows the API total ' + api_.total);
  await checkPage(page, KNOWN).then(found => assert.deepEqual(found, []));
  assert.deepEqual(problems(page, ALLOWED), []);
});

test('K1 Keys: g sequences move between pages with focus in the content, and with single keys off only Mod+K works', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, ADA.email, ADA.password);
  await asAda('/tickets');
  await page.wait('document.querySelector("h1")?.textContent.includes("Tickets")', 'the ticket list');
  for (const [second, expected] of [['i', '/inbox'], ['c', '/customers'], ['o', '/organisations'], ['d', '/'], ['s', '/search'], ['t', '/tickets']]) {
    await type('g');
    await type(second);
    await until(path, p => p === expected, `g ${second} goes to ${expected}`);
    assert.ok(await inContent(), `focus is in the page after g ${second}`);
  }
  // c opens the new ticket form while single keys are on.
  await type('c');
  await until(path, p => p === '/tickets/new', 'c opens the new ticket form');

  // Off in the profile: the switch in settings and the API agree; single keys do nothing.
  await open('/settings');
  await page.wait('!!document.querySelector("[role=tab]")', 'the settings tabs');
  await page.evaluate('Array.from(document.querySelectorAll("[role=tab]")).find(t => t.textContent.trim().startsWith("Appearance")).click()');
  await page.wait('!!document.querySelector("#setting-single-keys")', 'the switch');
  assert.equal(await page.evaluate('document.querySelector("#setting-single-keys").checked'), true);
  await page.click('#setting-single-keys');
  await until(async () => (await api(server.url, cookie, 'GET', '/api/session')).body.profile.singleKeyShortcuts, v => v === false, 'the profile says single keys are off');
  await open('/tickets');
  await page.wait('document.querySelector("h1")?.textContent.includes("Tickets")', 'the ticket list again');
  await type('c');
  await type('g');
  await type('i');
  await new Promise(resolve => setTimeout(resolve, 400));
  assert.equal(await path(), '/tickets', 'single keys and sequences do nothing');
  await type('?');
  assert.equal(await dialogOpen(), false, 'the question mark does nothing');
  await type('k', CTRL);
  await page.wait('!!document.querySelector("[role=dialog] input")', 'the palette still opens');
  await page.send('Input.insertText', { text: 'customers' });
  await page.wait('Array.from(document.querySelectorAll("[role=option]")).some(o => o.textContent.includes("Customers"))', 'the Customers command');
  await page.key('Enter');
  await until(path, p => p === '/customers', 'the palette navigates');
  // The help says so, reached from the user menu.
  await page.click('button[aria-label="User menu"]');
  await page.click('[role=menuitem]', 'Keyboard shortcuts');
  await page.wait('document.querySelector("[role=dialog]")?.textContent.includes("single-key shortcuts are off")', 'the help says single keys are off');
  await page.key('Escape');

  // Back on, for whoever runs next.
  await api(server.url, cookie, 'PUT', '/api/me', { singleKeyShortcuts: true });
  assert.deepEqual(problems(page, ALLOWED), []);
});
