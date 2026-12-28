// Fleet browser case of the bell (F20): Dana sees the unread count on the bell, opens the drawer,
// opens a notification, lands on its record, and the count goes down by one (an unread one is opened).
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, api, apiSignIn, see, goto, signIn, switchTo, checkPage, problems } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/api/health').catch(() => {});
  page = await browser({ waitMs: 30000 });
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const unread = () => page.evaluate(`(() => { const e = document.getElementById('notices-unread'); const n = e ? parseInt(e.innerText, 10) : 0; return Number.isNaN(n) ? 0 : n; })()`);

test('F20 the bell counts unread notifications; opening one goes to its record and marks it read', { timeout: 180000 }, async () => {
  await signIn(page, server.url, people.dana, '/');
  await see(page, 'Orders due today');
  await page.wait(`!!document.getElementById('notices-bell')`, 'the bell');
  await page.wait(`(() => { const e = document.getElementById('notices-unread'); return !!e && parseInt(e.innerText, 10) >= 3; })()`, 'three or more unread');
  const before = await unread();
  await page.click('#notices-bell');
  await page.wait(`!!document.querySelector('[role=dialog]') && document.querySelector('[role=dialog]').innerText.includes('EX-')`, 'the drawer with exceptions');
  await page.evaluate(`(() => { const dialog = document.querySelector('[role=dialog]'); const all = Array.from(dialog.querySelectorAll('button')); const open = all[all.findIndex(b => /^Mark as read/.test(b.textContent.trim())) - 1]; open.setAttribute('data-probe', '1'); })()`);
  await page.click('[data-probe="1"]');
  await page.wait(`/^\\/(routes|exceptions)\\/\\d+/.test(location.pathname)`, 'the record of the notification');
  await page.wait(`(() => { const e = document.getElementById('notices-unread'); return !!e && parseInt(e.innerText, 10) === ${before - 1}; })()`, 'one unread less');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('the bell keeps its notices when a mark fails, and says that they were not changed', { timeout: 180000 }, async () => {
  await switchTo(page, server.url, people.dana, '/');
  await page.wait(`(parseInt(document.getElementById('notices-unread')?.innerText, 10) || 0) > 1`, 'unread notices');
  const before = await unread();
  await page.evaluate(`(() => { window.__broken = true; const open = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { return open.call(this, method, window.__broken && String(url).endsWith('/api/notifications/read') ? '/api/nowhere' : url, ...rest); }; })()`);
  await page.click('#notices-bell');
  const dialog = `document.querySelector('[role=dialog]')`;
  await page.wait(`!!${dialog} && ${dialog}.innerText.includes('EX-')`, 'the drawer with exceptions');
  const buttons = `Array.from(${dialog}.querySelectorAll('button')).filter(b => /^Mark as read/.test(b.textContent.trim()))`;
  const shown = await page.evaluate(`${buttons}.length`);
  await page.evaluate(`${buttons}[0].click()`);
  await see(page, 'The notifications were not changed');
  assert.equal(await page.evaluate(`${buttons}.length`), shown, 'the notices are as they were');
  assert.equal(await unread(), before);
  await page.evaluate('window.__broken = false');
  await page.evaluate(`${buttons}[0].click()`);
  await page.wait(`${buttons}.length === ${shown - 1}`, 'one of them is read');
  assert.ok(!(await page.evaluate(`${dialog}.innerText`)).includes('were not changed'));
  await page.key('Escape');
});

// The server has done it, and the page hears that the network failed: the second press is asked anew, finds none left and says so.
test('"Acknowledge all shown" after a lost answer says that none were left, and writes no second row in the log', { timeout: 180000 }, async () => {
  await page.key('Escape');
  await switchTo(page, server.url, people.dana, '/exceptions');
  await page.wait(`!!document.querySelector('#exceptions-ack-all')`, 'the queue');
  const dana = await apiSignIn(server.url, people.dana);
  const ada = await apiSignIn(server.url, people.ada);
  const waiting = async () => (await api(server.url, dana, 'GET', '/api/exceptions?status=open&depot=mine&pageSize=100')).body.items.filter(e => e.severity !== 'high').length;
  const newest = async () => (await api(server.url, ada, 'GET', '/api/audit?pageSize=1')).body.items[0].id;
  assert.ok(await waiting() > 0, 'some can be acknowledged together');
  await page.evaluate(`(() => { const Real = window.XMLHttpRequest; let left = 1;
    window.XMLHttpRequest = class extends Real {
      constructor() { super(); this.addEventListener('load', event => {
        if (left > 0 && this.address === '/api/exceptions/acknowledge') { left--; window.__lost = true; event.stopImmediatePropagation(); this.dispatchEvent(new ProgressEvent('error')); }
        // the poll would show that they are gone, and there would be nothing to press for
        else if (/^\\/api\\/(changes|exceptions\\?)/.test(this.address)) event.stopImmediatePropagation(); }); }
      open(method, address, ...rest) { this.address = address; super.open(method, address, ...rest); }
    }; })()`);
  const press = () => page.evaluate(`document.querySelector('#exceptions-ack-all').click()`);
  await press();
  await page.wait('window.__lost === true', 'the lost answer');
  assert.equal(await waiting(), 0, 'the server had done it');
  const log = await newest();
  await page.wait(`!document.querySelector('#exceptions-ack-all').matches('[aria-busy=true], [aria-disabled=true]')`, 'the button to be ready again');
  await press();
  await see(page, 'None acknowledged: the exceptions were no longer open.');
  assert.equal(await newest(), log, 'nothing more in the log');
});
