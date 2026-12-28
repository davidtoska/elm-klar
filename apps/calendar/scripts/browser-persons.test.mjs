// What one person did does not reach the next one on the same page, and a press after a lost answer is the same
// write: a draft after an ended session, an answer asked for before a sign-out, a late 401, a late answer to a
// sign-out, one event after a lost answer, and saved views that could not be read or kept. Own file, own server.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp } from './server.mjs';

let app;
let page;
before(async () => { app = await startApp({ prefix: '/calendar-app' }); });
after(async () => { await app?.close(); });

const adasView = { v: 1, name: 'Adas view', rule: { type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field: 'hasRoom', operator: 'is', values: ['no'] }] }, note: null, default: false, shared: false, query: null, key: null, locked: false, layout: null, params: null };
const people = { ada: 'Ada Lovelace (ada@example.com)', bob: 'Bob Hansen (bob@example.com)' };

// Each case has a page of its own, since it puts itself between the page and its requests.
const alone = (name, run) => test(name, { timeout: 180000 }, async () => {
  page = await browser({ waitMs: 20000 });
  try {
    await page.send('Emulation.setTimezoneOverride', { timezoneId: 'Europe/Oslo' });
    await page.setViewport(1280, 900);
    await run();
  } finally { await page.close(); }
});

// The page hears the first answer to this only when the test lets it, or hears that the network failed.
const catchFirst = (method, path, heard) => page.evaluate(`(() => {
    window.__held = [];
    window.__asked ??= [];
    const open = XMLHttpRequest.prototype.open, listen = XMLHttpRequest.prototype.addEventListener;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.asked = [method, url]; window.__asked.push(method + ' ' + url); return open.call(this, method, url, ...rest); };
    let first = null;
    XMLHttpRequest.prototype.addEventListener = function (type, heard, ...rest) {
      if (type === 'error') this.lost = heard;
      return listen.call(this, type, type !== 'load' ? heard : event => {
        const [method, url] = this.asked ?? ['', ''];
        if (method === ${JSON.stringify(method)} && url.includes(${JSON.stringify(path)}) && (first ??= this) === this) ${heard};
        else heard.call(this, event);
      }, ...rest);
    };
  })()`);
const holdFirst = (method, path) => catchFirst(method, path, 'window.__held.push(() => heard.call(this, event))');
const loseFirst = (method, path) => catchFirst(method, path, '(window.__held.push(() => {}), this.lost.call(this, event))');
const held = () => page.wait('window.__held.length === 1', 'the answer that is held');
const frames = () => page.evaluate('new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done)))');
const letGo = async () => { await page.evaluate('window.__held.forEach(hear => hear())'); await frames(); };

const signInShown = () => page.wait('!!document.querySelector("#auth-email")', 'the sign-in form');
const signedIn = () => page.wait('!!document.querySelector("#app-shell-nav-link-calendar") && !document.querySelector("#auth-email")', 'signed in');
const signIn = async who => { await signInShown(); await page.click('button', people[who]); await signedIn(); };
async function start(who, hash) {
  await page.send('Page.navigate', { url: `${app.url}/#/${hash}` });
  await signIn(who);
}
const go = hash => page.evaluate(`location.hash = '#/${hash}'`);
const endSession = async () => assert.equal(await page.evaluate(`fetch('auth/logout', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: '{}' }).then(r => r.status)`), 200);
const me = () => page.evaluate(`fetch('auth/me').then(r => r.json()).then(u => u.email)`);
const text = () => page.evaluate('document.body.innerText');
const title = `[...document.querySelectorAll('#event-form input')].find(i => i.labels?.[0]?.textContent.trim().startsWith('Title'))`;
const editor = () => page.wait(`!!document.querySelector('#event-form') && !!${title}`, 'the editor');
async function draft(words) {
  await go('event/new');
  await editor();
  await page.click(`[id="${await page.evaluate(`${title}.id`)}"]`);
  await page.send('Input.insertText', { text: words });
  await page.wait(`${title}.value === ${JSON.stringify(words)}`, 'the title');
}
const save = () => page.click('#event-form button', 'Save');
const titled = words => page.evaluate(`fetch('api/events?pageSize=100&q=' + encodeURIComponent(${JSON.stringify(words)})).then(r => r.json()).then(a => a.items.filter(i => i.title === ${JSON.stringify(words)}).length)`);

alone('another person after an ended session finds an empty editor, not the draft that was left', async () => {
  await start('ada', 'event/new');
  await draft('Adas secret plan');
  await endSession();
  await save();
  await signInShown();
  await signIn('bob');
  await editor();
  assert.equal(await page.evaluate(`${title}.value`), '');
  // Nothing is unsaved for Bob: he leaves without a question.
  await go('events');
  await page.wait('location.hash.startsWith("#/events") && !document.querySelector("#event-form")', 'the events list');
  assert.ok(!(await text()).includes('Leave without saving'));
  assert.equal(await titled('Adas secret plan'), 0, 'and nothing was saved');
});

alone('an answer that the person before asked for is not shown to the next one', async () => {
  await start('ada', 'calendars');
  await page.wait(`!!document.querySelector('main h1')`, 'the calendars');
  assert.equal(await page.evaluate(`fetch('api/saved-views/events', { method: 'PUT', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'persons-views' }, body: JSON.stringify({ views: [${JSON.stringify(adasView)}] }) }).then(r => r.status)`), 200);
  await holdFirst('GET', 'api/saved-views/events');
  await go('events');
  await held();
  await page.click('button', 'Sign out');
  await signIn('bob');
  await go('events');
  await page.wait(`!!document.querySelector('main table tbody tr')`, 'the events of Bob');
  await letGo();
  await page.click('main button', 'Saved views');
  await page.wait(`(document.querySelector('[role=dialog]')?.innerText ?? '').length > 0`, 'the views');
  assert.ok(!(await page.evaluate(`document.querySelector('[role=dialog]').innerText`)).includes('Adas view'));
  assert.equal(await me(), 'bob@example.com');
});

alone('a late 401 does not end the session that began after it', async () => {
  await start('ada', 'calendars');
  await holdFirst('GET', 'api/session');
  await endSession();
  await go('settings');
  await held();
  await signInShown();
  await signIn('ada');
  await letGo();
  await page.wait(`!!document.querySelector('#settings-save')`, 'the settings');
  assert.equal(await page.evaluate('!!document.querySelector("#auth-email")'), false, 'still signed in');
  await page.wait(`!document.body.innerText.includes('Old data')`, 'what waited for the late answer is read again');
});

alone('a late answer to a sign-out does not sign the next person out', async () => {
  await start('ada', 'calendars');
  await holdFirst('POST', 'auth/logout');
  await page.click('button', 'Sign out');
  await held();
  await go('settings');
  await signIn('bob');
  await letGo();
  await go('events');
  await page.wait(`!!document.querySelector('main table tbody tr')`, 'the events of Bob');
  assert.equal(await page.evaluate('!!document.querySelector("#auth-email")'), false, 'still signed in');
});

alone('Save pressed again after a lost answer makes one event; the next one that reads the same is another', async () => {
  await start('ada', 'event/new');
  await draft('Budget round P5');
  await loseFirst('POST', 'api/events');
  await save();
  await held();
  await page.wait(`document.querySelector('#event-form').innerText.includes('Error')`, 'the lost answer is told');
  await save();
  await page.wait(`location.hash.startsWith('#/event/ada') && !document.querySelector('#event-form')`, 'saved');
  assert.equal(await titled('Budget round P5'), 1, 'one event');
  await draft('Budget round P5');
  await save();
  await page.wait(`location.hash.startsWith('#/event/ada') && !document.querySelector('#event-form')`, 'saved again');
  assert.equal(await titled('Budget round P5'), 2, 'two that read the same');
});

alone('the saved views are not written before they are read, and are read back when a save is refused', async () => {
  await start('ada', 'calendars');
  const kept = [adasView];
  assert.equal(await page.evaluate(`fetch('api/saved-views/events', { method: 'PUT', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'persons-views-2' }, body: JSON.stringify({ views: ${JSON.stringify(kept)} }) }).then(r => r.status)`), 200);
  const names = () => page.evaluate(`fetch('api/saved-views/events').then(r => r.json()).then(a => a.views.map(v => v.name))`);
  const views = async () => {
    await page.click('main button', 'Saved views');
    await page.wait(`(document.querySelector('[role=dialog]')?.innerText ?? '').length > 0`, 'the views');
  };
  await loseFirst('GET', 'api/saved-views/events');
  await go('events');
  await held();
  await page.wait(`!!document.querySelector('main table tbody tr')`, 'the events');
  await views();
  assert.equal(await page.evaluate(`window.__asked.some(a => a.startsWith('PUT') && a.includes('saved-views'))`), false, 'no save');
  await page.click('[role=dialog] button', 'Try again');
  await page.wait(`document.querySelector('[role=dialog]')?.innerText.includes('Adas view')`, 'the views are read again');
  // A save that is refused: the list shows what is kept.
  await page.evaluate(`(() => {
    const open = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { return open.call(this, method, method === 'PUT' && url.includes('saved-views') ? url + '-Bad' : url, ...rest); };
  })()`);
  await page.click('[role=dialog] button', 'Save current view ...');
  const field = '[role=dialog] input[type=text], [role=dialog] input:not([type])';
  await page.wait(`document.querySelector(${JSON.stringify(field)})`, 'the name field');
  await page.text(field, 'Refused view');
  await page.key('Enter');
  await page.wait(`window.__asked.filter(a => a.startsWith('GET') && a.includes('saved-views')).length >= 3`, 'read back');
  await frames();
  await page.wait(`!document.querySelector('[role=dialog]')`, 'the dialog is closed');
  await views();
  const shown = await page.evaluate(`document.querySelector('[role=dialog]').innerText`);
  assert.ok(shown.includes('Adas view') && !shown.includes('Refused view'), shown);
  assert.deepEqual(await names(), ['Adas view']);
});
