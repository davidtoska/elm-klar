// Browser cases for the targeting editor of Console (S14): J6 "Flag rule" (the count on screen equals
// the API's, one count request per change, a production save needs a comment and moves the version),
// undo and redo of two edits, J8 "Sticky percentage" (raising the default rollout only adds tenants and
// the save bar's numbers are the API's), and a stale save that shows the conflict and keeps the draft.
// One server and one browser for the file; the cases run in order on the anchor flag.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, byRole, checkPage, focusSeen, click, fill, frames, see, sessionCookie, signIn, startApp } from './server.mjs';

const MARTE = { email: 'marte@fjordbase.example', password: 'console-engineer-1' };
const ASTRID = { email: 'astrid@fjordbase.example', password: 'console-admin-1' };
const FLAG = '/api/flags/new-export-pipeline/environments/production';

let app;
let page;
let cookie;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  await page.send('Network.clearBrowserCookies');
  await page.send('Page.navigate', { url: app.url + '/' });
  await page.wait(`!!document.querySelector('#sign-in')`, 'the sign-in card');
  await signIn(page, app.url, MARTE);
  await page.wait(`document.body.innerText.includes('Marte Nilsen') && !document.querySelector('#sign-in')`, 'the shell');
  cookie = await sessionCookie(app.url, MARTE);
});

after(async () => {
  await page?.close();
  await app?.close();
});

async function openFlag() {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + '/flags/new-export-pipeline' });
  await page.wait(`!window.__old && document.readyState === 'complete'`, 'the flag page');
  await page.wait(`document.querySelector('h1') && document.querySelector('h1').textContent.trim() === 'New export pipeline'`, 'the heading');
  await page.wait(`!!document.getElementById('flag-production-switch') || !!document.querySelector('#flag-production-switch, [id^="flag-production-switch"]')`, 'the editor');
  await frames(page);
  // the page's own network log: every match-count request the page sends from here on
  await page.evaluate(`(() => { window.__counts = 0; const open = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function (method, url) { if (String(url).includes('/api/flags/match-count')) window.__counts++; return open.apply(this, arguments); }; })()`);
}

async function press(expr, what) {
  await page.wait(`!!(${expr})`, what);
  const position = await page.evaluate(`(() => { const e = ${expr}; e.scrollIntoView({block: 'center'});
    const r = e.getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
  await page.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
  await page.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
  await frames(page);
}

async function key(name, code, keyCode, times = 1) {
  for (let i = 0; i < times; i++) {
    await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: name, code, windowsVirtualKeyCode: keyCode });
    await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: name, code, windowsVirtualKeyCode: keyCode });
  }
  await frames(page);
}

async function focusSlider() {
  const slider = `document.querySelector('input#flag-production-fallthrough-on, #flag-production-fallthrough-on input[type=range], #flag-production-fallthrough-on [role=slider]')`;
  await page.wait(`!!(${slider})`, 'the share slider');
  await page.evaluate(`(() => { const e = ${slider}; e.scrollIntoView({block: 'center'}); e.focus(); })()`);
  await frames(page);
}

const counts = () => page.evaluate('window.__counts');
const valueControl = `document.querySelector('[id^="flag-production-rule-1-n"][id$="-v0"]')`;
const serveSegment = name => `Array.from(document.querySelectorAll('input[type=radio][name="flag-production-rule-1-serve"]')).find(e => Array.from(e.labels || []).some(l => l.textContent.trim() === ${JSON.stringify(name)}))`;
const checkedServe = `(() => { const e = Array.from(document.querySelectorAll('input[type=radio][name="flag-production-rule-1-serve"]')).find(x => x.checked); return e ? Array.from(e.labels || []).map(l => l.textContent.trim()).join('') : ''; })()`;

test('J6 a rule "plan is Scale": the count is the API\'s, one request per change, undo and redo, a comment in production', { timeout: 300000 }, async () => {
  await openFlag();
  assert.deepEqual(await checkPage(page), [], 'the editor passes the page checks');
  const before = (await api(app.url, cookie, 'GET', FLAG)).body;
  await click(page, 'button', 'Add rule');
  await see(page, 'Rule 1');
  await press(`document.getElementById('flag-production-rule-1-n0-add-rule')`, 'Add condition');
  await page.wait(`!!${valueControl}`, 'the value control of the new condition');
  const asked = await counts();
  // the condition starts on "Plan is"; choose Scale
  await press(valueControl, 'the value picker');
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(e => e.textContent.trim() === 'Scale')`, 'the option Scale');
  await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).find(e => e.textContent.trim() === 'Scale').click()`);
  await frames(page);
  const rule = { type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field: 'plan', operator: 'is', values: ['scale'] }] };
  const expected = (await api(app.url, cookie, 'POST', '/api/flags/match-count', { rule })).body;
  await page.wait(`document.getElementById('flag-production-rule-1-card').innerText.replace(/\\s+/g, ' ').includes('${expected.count} of ')`, 'the count of the rule');
  assert.equal(await counts(), asked + 1, 'one match-count request for one change');
  // a second edit: the rule serves Off; undo restores the first state, redo the second
  await press(`(${serveSegment('Off')})?.labels[0]`, 'the Off segment');
  await page.wait(`${checkedServe} === 'Off'`, 'Off is chosen');
  await press(`Array.from(document.querySelectorAll('button')).find(b => /^Undo/.test(b.getAttribute('aria-label') || b.textContent.trim()))`, 'Undo');
  await page.wait(`${checkedServe} === 'On'`, 'undo serves On again');
  assert.ok(await page.evaluate(`document.getElementById('flag-production-rule-1-card').innerText.replace(/\\s+/g, ' ').includes('${expected.count} of ')`), 'the rule is still plan is Scale');
  await press(`Array.from(document.querySelectorAll('button')).find(b => /^Redo/.test(b.getAttribute('aria-label') || b.textContent.trim()))`, 'Redo');
  await page.wait(`${checkedServe} === 'Off'`, 'redo serves Off');
  await press(`(${serveSegment('On')})?.labels[0]`, 'the On segment');
  // production refuses a save without a comment, on the page, without a request
  await click(page, 'button', 'Save');
  await see(page, 'Production needs a comment of at least 5 characters.');
  assert.equal((await api(app.url, cookie, 'GET', FLAG)).body.version, before.version, 'nothing was saved');
  await fill(page, 'Comment', 'Scale customers get the new pipeline');
  await click(page, 'button', 'Save');
  await see(page, `Saved as version ${before.version + 1}`);
  const saved = (await api(app.url, cookie, 'GET', FLAG)).body;
  assert.equal(saved.version, before.version + 1, 'the version rose');
  assert.equal(saved.rules.length, 1);
  assert.equal(saved.rules[0].matchCount, expected.count, 'the saved rule matches what the page counted');
  assert.equal(saved.last.comment, 'Scale customers get the new pipeline');
});

test('J8 raising the default rollout from 10 to 25 % only adds tenants, as the API says', { timeout: 300000 }, async () => {
  await openFlag();
  const env = (await api(app.url, cookie, 'GET', FLAG)).body;
  assert.equal(env.fallthrough.rollout[0].weight, 10, 'the anchor starts at 10 %');
  const draft = { enabled: env.enabled, offVariation: env.offVariation, rules: env.rules.map(r => ({ id: r.id, name: r.name, rule: r.rule, serve: r.serve })),
    fallthrough: { rollout: [{ variation: 'on', weight: 25 }, { variation: 'off', weight: 75 }] } };
  const diff = (await api(app.url, cookie, 'POST', FLAG + '/exposure-diff', draft)).body;
  assert.equal(diff.removed, 0, 'raising a rollout removes nobody');
  await focusSlider();
  await key('ArrowRight', 'ArrowRight', 39, 15);
  await page.wait(`document.body.innerText.includes(${JSON.stringify(`${diff.before} → ${diff.after} tenants: adds ${diff.added}, removes 0`)})`, 'the save bar diff');
  await fill(page, 'Comment', 'Raise the rollout to 25 %');
  await click(page, 'button', 'Save');
  await see(page, `Saved as version ${env.version + 1}`);
  const exposure = (await api(app.url, cookie, 'GET', FLAG + '/exposure')).body;
  assert.equal(exposure.variations.find(v => v.variation === 'on').count, diff.after, 'the exposure after saving is the diff\'s "after"');
});

test('a save against a stale version shows the conflict with the other comment and keeps the draft', { timeout: 300000 }, async () => {
  await openFlag();
  await focusSlider();
  await key('ArrowRight', 'ArrowRight', 39, 5);
  await page.wait(`!!document.getElementById('flag-production-save-bar')`, 'the save bar');
  // Astrid saves meanwhile
  const astrid = await sessionCookie(app.url, ASTRID);
  const env = (await api(app.url, astrid, 'GET', FLAG)).body;
  const theirs = await api(app.url, astrid, 'PUT', FLAG, { version: env.version, enabled: env.enabled, offVariation: env.offVariation, comment: 'Astrid trims it to 20 %',
    rules: env.rules.map(r => ({ id: r.id, name: r.name, rule: r.rule, serve: r.serve })), fallthrough: { rollout: [{ variation: 'on', weight: 20 }, { variation: 'off', weight: 80 }] } });
  assert.equal(theirs.status, 200);
  await fill(page, 'Comment', 'Raise the rollout to 30 %');
  await click(page, 'button', 'Save');
  await see(page, 'Someone else saved while you edited');
  await focusSeen(page, 'flag-production-conflict'); // console-f1-3: far above the button that was pressed
  await see(page, 'Astrid Lund saved version');
  await see(page, 'Astrid trims it to 20 %');
  assert.ok(await page.evaluate(`!!document.getElementById('flag-production-save-bar')`), 'the draft is kept');
  assert.equal((await api(app.url, cookie, 'GET', FLAG)).body.fallthrough.rollout[0].weight, 20, 'the page wrote nothing');
  assert.deepEqual(await checkPage(page), [], 'the conflict view passes the page checks');
  await click(page, 'button', 'Keep my draft');
  await focusSeen(page, 'flag-production-save');
  await click(page, 'button', 'Save');
  await see(page, `Saved as version ${env.version + 2}`);
  assert.equal((await api(app.url, cookie, 'GET', FLAG)).body.fallthrough.rollout[0].weight, 30, 'the kept draft was saved over theirs');
  // console-g1-2: the save bar goes when a draft is saved or discarded, and the focus goes to the switch
  await focusSeen(page, 'flag-production-switch');
  await focusSlider();
  await key('ArrowRight', 'ArrowRight', 39, 1);
  await page.wait(`!!document.getElementById('flag-production-discard')`, 'the save bar');
  await click(page, 'button', 'Discard');
  await focusSeen(page, 'flag-production-switch');
});
