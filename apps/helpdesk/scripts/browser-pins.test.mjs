import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, api, sessionCookie, checkPage, problems } from './server.mjs';

// S40: a saved view pinned to the inbox is a tab and a navigation entry with the count of
// the ticket list, and is worked with the inbox keys. The pin is the owner's own.
let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 30000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

async function openAs(role, route) {
  const cookie = await sessionCookie(server.url, `${role}@helpdesk.test`, `helpdesk-${role}-1`);
  const [name, value] = cookie.split('=');
  await page.send('Network.clearBrowserCookies');
  await page.send('Network.setCookie', { name, value, url: server.url });
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait(`location.origin === ${JSON.stringify(new URL(server.url).origin)} && document.readyState === "complete" && !!document.querySelector("h1, [role=tab]")`, 'the page');
  return cookie;
}

const digits = text => Number(String(text).replace(/\D/g, ''));
const tab = name => `Array.from(document.querySelectorAll('[role=tab]')).find(t => t.innerText.includes(${JSON.stringify(name)}))`;
const entry = key => `document.querySelector('nav a[href="/inbox/${key}"]')`;
const rows = '#inbox-queue [role=option], #inbox-queue li';

async function press(key) {
  await page.evaluate('document.activeElement && document.activeElement.blur()');
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key, text: key, windowsVirtualKeyCode: key.toUpperCase().charCodeAt(0) });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key, windowsVirtualKeyCode: key.toUpperCase().charCodeAt(0) });
}

test('S40 Pin: Leon pins a view, its tab and menu entry show the count of the list, and j works through it', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const cookie = await openAs('lead', '/views');
  const view = (await api(server.url, cookie, 'GET', '/api/views')).body.items.find(v => v.name === 'Urgent and high');
  const total = (await api(server.url, cookie, 'GET', `/api/tickets?${view.params}`)).body.total;
  assert.ok(total > 1, 'the view has tickets');
  await page.wait(`!!document.querySelector('#view-pin-${view.key}')`, 'the switch');
  assert.ok(!(await page.evaluate(`!!${entry(view.key)}`)), 'no entry before the pin');
  await page.click(`#view-pin-${view.key}`);
  await page.wait(`!!${entry(view.key)}`, 'the entry in the menu');
  await page.wait(`${entry(view.key)}.innerText.includes("${total}")`, 'its count');
  const pinned = (await api(server.url, cookie, 'GET', '/api/views')).body.items.find(v => v.key === view.key);
  assert.deepEqual([pinned.pinned, pinned.params, pinned.json, pinned.shared], [true, view.params, view.json, view.shared], 'only the pin changed');

  await page.click(`nav a[href="/inbox/${view.key}"]`);
  await page.wait(`location.pathname === "/inbox/${view.key}" && ${tab('Urgent and high')}?.getAttribute("aria-selected") === "true"`, 'the tab');
  assert.equal(digits((await page.evaluate(`${tab('Urgent and high')}.innerText`)).replace(/^\D+/, '')), total, 'the count of the tab');
  await page.wait(`document.querySelectorAll('${rows}').length > 1`, 'the tickets');
  assert.equal(await page.evaluate(`${entry(view.key)}.getAttribute("aria-current")`), 'page', 'the entry is the current one');
  await press('j');
  await page.wait('/^\\?t=\\d+$/.test(location.search)', 'the first ticket');
  const first = await page.evaluate('location.search');
  await press('j');
  await page.wait(`location.search !== ${JSON.stringify(first)}`, 'the next ticket');
  assert.equal(await page.evaluate('location.pathname'), `/inbox/${view.key}`, 'still in the view');
  assert.deepEqual(await checkPage(page), []);

  // Solving a ticket takes it out of the view, and the count follows the server.
  const ids = (await api(server.url, cookie, 'GET', `/api/inbox?view=${view.key}&pageSize=100`)).body.items;
  const chosen = ids.find(t => t.topicId && t.status === 'open') || ids.find(t => t.status === 'open');
  const detail = (await api(server.url, cookie, 'GET', `/api/tickets/${chosen.id}`)).body.ticket;
  await openAs('lead', `/inbox/${view.key}?t=${chosen.id}`);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(detail.subject)}) && ${tab('Urgent and high')}?.innerText.includes("${total}")`, 'the ticket');
  await page.wait(`document.querySelectorAll('${rows}').length > 1`, 'the tickets again');
  await press('s');
  await page.wait('Array.from(document.querySelectorAll("button")).some(b => b.textContent.trim() === "Undo") || /contact reason/i.test(document.body.innerText)', 'the answer');
  const left = (await api(server.url, cookie, 'GET', `/api/tickets?${view.params}`)).body.total;
  await page.wait(`${tab('Urgent and high')}.innerText.includes("${left}")`, 'the count after');
  if (left < total) await page.wait(`location.search !== "?t=${chosen.id}" && !document.querySelector("#inbox-queue-item-${chosen.id}") && !!document.activeElement?.closest("#inbox-queue")`, 'the next ticket of the view');
  assert.deepEqual(problems(page, /status of 422/), []);
});

test('S40 Pin rules: a sixth pin is refused on its switch, a colleague opens a shared view without a pin, unpin removes the entry', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const cookie = await openAs('lead', '/views');
  const mine = () => api(server.url, cookie, 'GET', '/api/views').then(r => r.body.items.filter(v => v.mine));
  for (let i = (await mine()).filter(v => v.pinned).length; i < 5; i++) {
    const made = await api(server.url, cookie, 'POST', '/api/views', { name: `Extra ${i}`, json: '', params: 'status=open', shared: false, pinned: true, version: 0 });
    assert.equal(made.status, 201);
  }
  await openAs('lead', '/views');
  const free = (await mine()).find(v => !v.pinned);
  await page.click(`#view-pin-${free.key}`);
  await page.wait('document.body.innerText.includes("At most 5 views can be pinned.")', 'the refusal');
  assert.ok(!(await page.evaluate(`document.querySelector('#view-pin-${free.key}').checked`)), 'the switch is still off');
  const gone = (await mine()).find(v => v.name.startsWith('Extra'));
  await page.wait(`!!${entry(gone.key)}`, 'the entry of a pin');
  await page.click(`#view-pin-${gone.key}`);
  await page.wait(`!${entry(gone.key)}`, 'the entry is gone');
  await page.setViewport(390, 844, { mobile: true });
  await openAs('lead', `/inbox/${free.key}`);
  await page.wait(`!!(${tab(free.name)})`, 'a tab for the open view that is not pinned');
  const held = (await api(server.url, cookie, 'GET', `/api/inbox?view=${free.key}`)).body.total;
  await page.wait(`/\\b${held}\\b/.test(${tab(free.name)}.innerText)`, 'its count');
  assert.ok(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), 'no sideways scroll at 390 px');
  assert.deepEqual(await checkPage(page), []);
  await page.setViewport(1280, 900, { mobile: false });

  // Leon's shared view, as an agent: no pin switch, but the address works.
  await openAs('agent', '/views');
  await page.wait('!!document.querySelector("#view-open-seed-1")', 'the shared view');
  assert.ok(!(await page.evaluate('!!document.querySelector("#view-pin-seed-1")')), 'no switch on another person\'s view');
  assert.ok(await page.evaluate('!!document.querySelector("#view-pin-seed-4")'), 'a switch on her own');
  await openAs('agent', '/inbox/seed-1');
  await page.wait(`${tab('Breached SLA')}?.getAttribute("aria-selected") === "true"`, 'the shared view as a tab');
  await openAs('agent', '/inbox/nonsense');
  await page.wait('/not found/i.test(document.body.innerText)', 'an unknown address');
  assert.deepEqual(problems(page, /status of 422/), []);
});
