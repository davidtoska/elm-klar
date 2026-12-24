// Pulse browser file, slice X4: postmortems. J11, the part that starts, reviews and publishes: Aisha starts one
// from a resolved incident, Marcus sends it back with a reason and later approves it, Emma's open comment stops
// the publishing until it is resolved, and Thomas only reads.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';

let app;
let page;

before(async () => {
  app = await startPulse();
  page = await browser({ waitMs: 20000 });
});

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

const see = (words) => page.wait(`(document.body ? document.body.innerText : "").includes(${JSON.stringify(words)})`, `text "${words}"`);
const has = (selector) => page.evaluate(`!!document.querySelector(${JSON.stringify(selector)})`);

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.send('Page.bringToFront');
  await page.wait('!window.__old && document.readyState === "complete"', `the page at ${path} to load`);
}

const call = (method, path, body) => page.evaluate(`fetch(${JSON.stringify('/api' + path)}, { method: ${JSON.stringify(method)}, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'x4-' + Math.random() }, body: ${body === undefined ? 'undefined' : JSON.stringify(JSON.stringify(body))} }).then(async r => ({ status: r.status, body: await r.json().catch(() => ({})) }))`);

async function signInAs(email, password) {
  await open('/sign-in');
  assert.equal((await call('POST', '/session', { email, password })).status, 200);
}

const aisha = () => signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');
const marcus = () => signInAs('marcus.lindqvist@brygga.example', 'pulse-lead-1');
const emma = () => signInAs('emma.nygard@brygga.example', 'pulse-comms-1');
const thomas = () => signInAs('thomas.berg@brygga.example', 'pulse-viewer-1');

// Presses a button by its visible text, with the real mouse.
async function press(text, within = 'body') {
  await page.wait(`Array.from(document.querySelectorAll(${JSON.stringify(within + ' button')})).some(b => b.innerText.trim() === ${JSON.stringify(text)} && !b.disabled)`, `the button ${text}`);
  await page.evaluate(`(() => { document.querySelectorAll('[data-x4]').forEach(e => e.removeAttribute('data-x4')); Array.from(document.querySelectorAll(${JSON.stringify(within + ' button')})).find(b => b.innerText.trim() === ${JSON.stringify(text)}).setAttribute('data-x4', '1'); })()`);
  await page.click('[data-x4="1"]');
}

async function chooseReviewer(name) {
  await page.wait('!!document.getElementById("postmortem-reviewers")', 'the reviewers field');
  await page.click('#postmortem-reviewers');
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(o => o.innerText.includes(${JSON.stringify(name)}))`, `the option ${name}`);
  await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).find(o => o.innerText.includes(${JSON.stringify(name)})).setAttribute('data-x4-option', '1')`);
  await page.click('[data-x4-option="1"]');
  await page.key('Escape');
  await page.wait(`!document.querySelector('[role=option]')`, 'the list to close');
}

let id;

test('J11 a postmortem is started from a resolved incident, sent back with a reason, approved and published', { timeout: 240000 }, async () => {
  await aisha();
  const made = await call('POST', '/incidents', { title: 'J11 refunds stuck in the queue', severity: 'sev2', serviceKey: 'payments' });
  assert.equal(made.status, 201);
  const number = made.body.number;
  await open(`/incidents/${number}`);
  await see('J11 refunds stuck');
  assert.equal(await has('#start-postmortem'), false, 'an open incident offers no postmortem');
  assert.equal((await call('POST', `/incidents/${number}/resolve`, {})).status, 200);
  await open(`/incidents/${number}`);
  await page.wait('!!document.getElementById("start-postmortem")', 'the start card');
  await page.click('#start-postmortem');
  await page.wait('/^\\/postmortems\\/\\d+$/.test(location.pathname)', 'the draft page');
  await page.wait('!!document.getElementById("postmortem-document")', 'the document');
  id = Number((await page.evaluate('location.pathname')).split('/')[2]);
  const text = await page.evaluate('document.getElementById("postmortem-document").innerText');
  for (const part of ['Summary', 'Impact', 'Timeline', 'Duration', 'Root cause']) assert.ok(text.includes(part), part);
  await see('Draft');

  // Contents: a heading takes the focus.
  await press('Root cause', 'nav[aria-label="Contents"]');
  await page.wait('document.activeElement.id === "postmortem-root-cause"', 'the focus on the heading');

  // Sending without a reviewer is refused on the field; with Marcus it goes.
  await page.click('#request-review');
  await page.wait('!!document.getElementById("postmortem-send")', 'the dialog');
  await page.click('#postmortem-send');
  await see('Choose at least one person.');
  await chooseReviewer('Marcus Lindqvist');
  await page.click('#postmortem-send');
  await see('Review requested.');
  await see('In review');
  assert.equal(await has('#publish'), false, 'an engineer cannot publish');
  assert.equal(await has('#request-review'), false);

  // Marcus: the notification opens it; he asks for changes with a reason.
  await marcus();
  await open('/');
  await see('Waits for your review');
  await page.click('button[aria-label*="otification"]');
  await see(`Review requested: INC-${number}`);
  await page.evaluate(`Array.from(document.querySelectorAll('#notifications button, #notifications a')).find(e => e.innerText.includes('INC-${number}')).setAttribute('data-x4-note', '1')`);
  await page.click('[data-x4-note="1"]');
  await page.wait(`location.pathname === "/postmortems/${id}"`, 'the postmortem from the notification');
  await page.wait('!!document.getElementById("publish")', 'the publish button');
  assert.equal(await page.evaluate('document.getElementById("publish").disabled'), true, 'nobody has approved it');
  await see('It can be published when every reviewer has approved it.');
  await press('Return for changes', '#postmortem-approval');
  await page.wait('!!document.getElementById("reject-reason")', 'the reason field');
  await page.click('#postmortem-send');
  await see('Say what should change.');
  await page.text('#reject-reason', 'Name the trigger, please.');
  await page.click('#postmortem-send');
  await see('It is a draft again.');
  await page.wait('document.getElementById("postmortem-comments").innerText.includes("Name the trigger, please.")', 'the reason as a comment');
  await see('Draft');

  // Aisha answers and asks again; Emma comments; Marcus approves, but an open comment stops the publishing.
  await aisha();
  await open(`/postmortems/${id}`);
  await page.wait('!!document.getElementById("request-review")', 'the button to ask again');
  await page.click('#request-review');
  await chooseReviewer('Marcus Lindqvist');
  await page.click('#postmortem-send');
  await see('Review requested.');
  await emma();
  await open(`/postmortems/${id}`);
  await page.wait('!!document.getElementById("postmortem-comments-draft")', 'the comment field');
  await page.text('#postmortem-comments-draft', 'How many customers waited?');
  await press('Post comment', '#postmortem-comments');
  await page.wait('document.getElementById("postmortem-comments-draft").value === ""', 'the draft to clear');
  assert.equal(await has('#publish'), false, 'support cannot publish');
  await marcus();
  await open(`/postmortems/${id}`);
  await press('Approve', '#postmortem-approval');
  await see('You approved it.');
  await see('Resolve the 2 open comments before it is published.');
  assert.equal(await page.evaluate('document.getElementById("publish").disabled'), true);
  for (const left of [1, 0]) {
    await press('Resolve', '#postmortem-comments');
    await page.wait(left ? 'document.body.innerText.includes("Resolve the open comment before it is published.")' : '!document.getElementById("publish-blocked")', `${left} open comments`);
  }
  await page.click('#publish');
  await see('Published.');
  await page.wait('!document.getElementById("publish")', 'the button to go');
  assert.equal(await has('#postmortem-comments-draft'), false, 'a published one takes no comments');
  assert.equal((await call('PUT', `/postmortems/${id}`, { body: 'x', rootCause: 'config', actionItems: [], version: 99 })).body.code, 'notDraft');
});

test('X4 the list filters by address, a viewer only reads, the print route has the title, and Norwegian has its own words', { timeout: 180000 }, async () => {
  await thomas();
  await open('/postmortems');
  await page.wait('document.querySelectorAll("tbody tr").length > 5', 'the rows');
  assert.ok(await page.evaluate('Array.from(document.querySelectorAll("nav a")).some(a => a.getAttribute("href") === "/postmortems")'), 'the navigation entry');
  const rule = encodeURIComponent(JSON.stringify({ type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field: 'status', operator: 'is', values: ['draft'] }] }));
  await open(`/postmortems?rule=${rule}`);
  await page.wait('document.querySelectorAll("tbody tr").length > 0 && Array.from(document.querySelectorAll("tbody tr")).every(r => r.innerText.includes("Draft"))', 'only drafts');
  await page.click('tbody tr a[href^="/postmortems/"]');
  await page.wait('!!document.getElementById("postmortem-document")', 'the draft');
  assert.equal(await has('#request-review'), false, 'a viewer cannot ask for a review');
  assert.equal(await has('#postmortem-comments-draft'), false, 'nor comment');
  const review = (await call('GET', '/postmortems?q=INC')).body.items.find((p) => p.status === 'in_review' && p.openItems > 0);
  await open(`/postmortems/${review.id}`);
  await page.wait('!!document.getElementById("postmortem-approval")', 'the approval');
  assert.equal(await page.evaluate('document.querySelectorAll("#postmortem-approval button").length'), 0, 'a viewer cannot decide');
  assert.equal((await call('POST', `/postmortems/${review.id}/review`, { decision: 'approve' })).status, 403);

  await page.click('#print-postmortem');
  await page.wait(`location.pathname === "/print/postmortem/${review.id}"`, 'the print route');
  await page.wait(`(document.querySelector("h1")?.innerText ?? "").includes(${JSON.stringify(review.title)})`, 'the title');
  assert.ok(await page.evaluate('document.querySelectorAll("#print-items tbody tr").length > 0'), 'its action items');
  assert.equal(await has('nav'), false, 'no shell');

  await aisha();
  assert.equal((await call('PUT', '/preferences', { locale: 'nb', mode: 'dark', density: 'compact' })).status, 200);
  await page.evaluate(`localStorage.setItem('pulse.preferences', JSON.stringify({ locale: 'nb', mode: 'dark', density: 'compact' }))`);
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
  try {
    for (const path of ['/postmortems', `/postmortems/${review.id}`, `/print/postmortem/${review.id}`]) {
      await open(path);
      await page.wait('/Etteranalyse|gjennomgang/i.test(document.body.innerText) && !/Laster/.test(document.body.innerText)', `${path} in Norwegian`);
      await new Promise((r) => setTimeout(r, 400));
      assert.ok(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), `${path} fits 390 px`);
      const words = await page.evaluate('document.body.innerText');
      assert.doesNotMatch(words, /Action items|Open action|Published|Request review|Contents|Root cause:/, path);
    }
  } finally {
    await call('PUT', '/preferences', { locale: 'en', mode: 'light', density: 'compact' });
    await page.evaluate(`localStorage.setItem('pulse.preferences', JSON.stringify({ locale: 'en', mode: 'light', density: 'compact' }))`);
    await page.send('Emulation.clearDeviceMetricsOverride');
  }
  assert.deepEqual(page.errors.filter((e) => !/favicon|40[1-9]|422/.test(JSON.stringify(e))), []);
});
