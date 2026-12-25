// Browser case JE6 for the event log of Console (E6): filter by one seeded event type, the count on
// screen equals the API's total, open the first row, the payload tree shows the type, follow a
// delivery link to its inspector and the "Event" link leads back. One server and one browser.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, checkPage, frames, problems, see, sessionCookie, signIn, startApp } from './server.mjs';

const ASTRID = { email: 'astrid@fjordbase.example', password: 'console-admin-1' };

let app;
let page;
let astridCookie;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  astridCookie = await sessionCookie(app.url, ASTRID);
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.wait(`!window.__old && document.readyState === 'complete'`, `the page at ${path}`);
  await page.wait(`document.querySelector('h1')`, 'a heading');
  await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'loading to end');
  await frames(page);
}

async function signedInAs(who, name) {
  await page.send('Network.clearBrowserCookies');
  await open('/');
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, who);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(name)}) && !document.querySelector('#sign-in')`, 'the shell with the name');
}

async function press(selector) {
  await page.wait(`!!document.querySelector(${JSON.stringify(selector)})`, selector);
  const position = await page.evaluate(`(() => { const e = document.querySelector(${JSON.stringify(selector)}); e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

const ruleFor = type => encodeURIComponent(JSON.stringify({ type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field: 'type', operator: 'is', values: [type] }] }));

test('JE6 event log: filter by a seeded type, the count equals the API total, the drawer shows the payload, a delivery link and Event lead back', { timeout: 240000 }, async () => {
  const all = (await api(app.url, astridCookie, 'GET', '/api/events?pageSize=200')).body;
  assert.ok(all.total > 10, `seeded events: ${all.total}`);
  const withDeliveries = all.items.find(e => e.deliveries > 0);
  assert.ok(withDeliveries, 'an event with deliveries');
  const type = withDeliveries.type;
  const total = (await api(app.url, astridCookie, 'GET', `/api/events?type=${type}&pageSize=1`)).body.total;
  await signedInAs(ASTRID, 'Astrid Lund');
  await open(`/events?rule=${ruleFor(type)}`);
  await see(page, 'Event log');
  await page.wait(`document.querySelectorAll('tbody tr').length > 0`, 'rows');
  await page.wait(`new RegExp('\\\\b${total}\\\\b').test(document.body.innerText)`, `the total ${total} on screen`);
  const rows = await page.evaluate(`Array.from(document.querySelectorAll('tbody tr')).map(r => r.innerText)`);
  assert.ok(rows.every(r => r.includes(type)), 'every row has the filtered type');
  assert.deepEqual(await checkPage(page), [], 'the log passes the checks');
  await press('tbody tr');
  await page.wait(`!!document.querySelector('[role=tree]')`, 'the payload tree');
  const detail = (await api(app.url, astridCookie, 'GET', `/api/events/${rows.length ? await page.evaluate(`document.body.innerText.match(/evt_[a-z0-9]+/)[0]`) : ''}`)).body;
  assert.equal(detail.event.type, type);
  // The payload can be searched: the box finds a key and says how many places hold it.
  await page.evaluate(`document.getElementById('event-payload-find').focus()`);
  await page.send('Input.insertText', { text: Object.keys(detail.payload)[0] });
  await page.wait(`/1 of \\d+/.test(document.querySelector('[role=dialog]').innerText)`, 'the count of matches');
  await see(page, type);
  const link = detail.deliveries[0].id;
  await press(`#event-delivery-${link}`);
  await see(page, 'Console-Signature');
  assert.ok((await page.evaluate('location.pathname')).endsWith(`/deliveries/${link}`), 'on the delivery inspector');
  await press('#delivery-event');
  await page.wait(`!!document.querySelector('[role=tree]') && location.pathname === '/events'`, 'the event drawer again');
  await see(page, type);
  assert.deepEqual(problems(page, /401|Failed to load resource/), []);
});
