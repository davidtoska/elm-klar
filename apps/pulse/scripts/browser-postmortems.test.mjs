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
  await page.wait(`Array.from(document.querySelectorAll(${JSON.stringify(within + ' button')})).some(b => b.innerText.trim() === ${JSON.stringify(text)} && !b.disabled && b.getAttribute('aria-disabled') !== 'true')`, `the button ${text}`);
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
      assert.doesNotMatch(await page.evaluate('document.getElementById("print-items")?.innerText ?? ""'), /\d{4}-\d\d-\d\d/, 'due dates are written as in Norwegian');
      assert.doesNotMatch(words, /Action items|Open action|Published|Request review|Contents|Root cause:/, path);
    }
  } finally {
    await call('PUT', '/preferences', { locale: 'en', mode: 'light', density: 'compact' });
    await page.evaluate(`localStorage.setItem('pulse.preferences', JSON.stringify({ locale: 'en', mode: 'light', density: 'compact' }))`);
    await page.send('Emulation.clearDeviceMetricsOverride');
  }
  assert.deepEqual(page.errors.filter((e) => !/favicon|40[1-9]|422/.test(JSON.stringify(e))), []);
});

// Picks an option of a select by its visible text.
async function choose(selector, name) {
  await page.click(selector);
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(o => o.innerText.includes(${JSON.stringify(name)}))`, `the option ${name}`);
  await page.evaluate(`(() => { document.querySelectorAll('[data-x7-option]').forEach(e => e.removeAttribute('data-x7-option')); Array.from(document.querySelectorAll('[role=option]')).find(o => o.innerText.includes(${JSON.stringify(name)})).setAttribute('data-x7-option', '1'); })()`);
  await page.click('[data-x7-option="1"]');
}

// The control whose label starts with the text, marked so that the mouse can press it. The name of a form row
// ("Action item 1, ") is hidden text in the label.
async function field(label, mark) {
  await page.wait(`Array.from(document.querySelectorAll('label')).some(e => e.textContent.trim().startsWith(${JSON.stringify(label)}))`, `the field ${label}`);
  await page.evaluate(`(() => { const all = Array.from(document.querySelectorAll('label')).filter(e => e.textContent.trim().startsWith(${JSON.stringify(label)})); const l = all[all.length - 1]; document.getElementById(l.htmlFor).setAttribute('data-x7', ${JSON.stringify(mark)}); })()`);
  return `[data-x7="${mark}"]`;
}

// Presses an item of a row's menu.
async function rowMenu(row, item) {
  await page.wait(`!!document.getElementById('action-items-rowmenu-${row}-trigger')`, `the row ${row}`);
  await page.click(`#action-items-rowmenu-${row}-trigger`);
  await page.wait(`Array.from(document.querySelectorAll('[role=menuitem]')).some(o => o.innerText.trim() === ${JSON.stringify(item)})`, `the item ${item}`);
  await page.evaluate(`(() => { document.querySelectorAll('[data-x7-item]').forEach(e => e.removeAttribute('data-x7-item')); Array.from(document.querySelectorAll('[role=menuitem]')).find(o => o.innerText.trim() === ${JSON.stringify(item)}).setAttribute('data-x7-item', '1'); })()`);
  await page.click('[data-x7-item="1"]');
}

test('J11 the editor inserts the timeline and saves an action item, warns before a dirty draft is left, and the document is published', { timeout: 240000 }, async () => {
  await aisha();
  const made = await call('POST', '/incidents', { title: 'J11 edited in full', severity: 'sev2', serviceKey: 'payments' });
  const number = made.body.number;
  assert.equal((await call('POST', `/incidents/${number}/resolve`, {})).status, 200);
  const started = await call('POST', `/incidents/${number}/postmortem`, {});
  assert.equal(started.status, 201);
  const own = started.body.id;
  await open(`/postmortems/${own}`);
  await page.click('#edit-postmortem');
  await page.wait(`location.pathname === "/postmortems/${own}/edit"`, 'the editor');
  await page.wait('!!document.querySelector("#postmortem-form textarea")', 'the document field');
  assert.equal(await page.evaluate('Array.from(document.querySelectorAll("#postmortem-form button")).some(b => b.type === "submit")'), true);

  const before = await page.evaluate('document.querySelector("#postmortem-form textarea").value');
  await page.evaluate('document.querySelector(\'#postmortem-form button[aria-label="Insert timeline"], #postmortem-form button[title="Insert timeline"]\').setAttribute("data-x7", "timeline")');
  await page.click('[data-x7="timeline"]');
  await page.wait(`document.querySelector("#postmortem-form textarea").value.length > ${before.length}`, 'the timeline in the text');
  const after = await page.evaluate('document.querySelector("#postmortem-form textarea").value');
  assert.ok(after.split('|').length > before.split('|').length + 5, 'a Markdown table went in');

  // Leaving asks first.
  await page.click(`a[href="/postmortems/${own}"]`);
  await page.wait('!!document.querySelector("dialog[open], [role=alertdialog], [role=dialog]")', 'the question about unsaved changes');
  assert.equal(await page.evaluate('location.pathname'), `/postmortems/${own}/edit`);
  await page.key('Escape');
  await page.wait('!document.querySelector("dialog[open]")', 'the question to go');

  // A row without its values is refused on the fields; filled in, it is saved.
  await press('Add action item', '#postmortem-form');
  // The focus goes to the first field of the new row, and after a removal to a row or the add button (QA 1-13).
  await page.wait('/^Action item 1, *What should be done/.test(document.activeElement?.labels?.[0]?.textContent.trim() ?? "")', 'the focus in the new row');
  await press('Add action item', '#postmortem-form');
  await page.wait('/^Action item 2, /.test(document.activeElement?.labels?.[0]?.textContent.trim() ?? "")', 'the focus in the second row');
  await page.click('#postmortem-form button[aria-label="Remove action item 2"]');
  await page.wait('document.activeElement !== document.body && !!document.activeElement.closest("#postmortem-form")', 'the focus still in the form');
  await page.click('#postmortem-save');
  await page.wait('document.querySelectorAll("#postmortem-form [aria-invalid=true]").length > 0', 'the fields to be refused');
  assert.equal(await page.evaluate('location.pathname'), `/postmortems/${own}/edit`);
  await page.text(await field('Action item 1, What should be done', 'title'), 'Alert when a refund waits');
  await choose(await field('Action item 1, Owner', 'owner'), 'Aisha Rahman');
  await page.text(await field('Action item 1, Due', 'due'), '2027-01-15');
  await page.key('Tab');
  await choose(await field('Root cause', 'cause'), 'Configuration');
  await page.click('#postmortem-save');
  await see('Postmortem saved.');
  await page.wait(`location.pathname === "/postmortems/${own}"`, 'the document');
  const saved = (await call('GET', `/postmortems/${own}`)).body;
  assert.equal(saved.rootCause, 'config');
  const added = saved.actionItems.find((i) => i.title === 'Alert when a refund waits');
  assert.ok(added && added.status === 'open' && /^2027-/.test(added.due) && added.owner.name === 'Aisha Rahman', JSON.stringify(added));

  // Marcus saves while Aisha writes: her save gets the conflict, and his version can be taken.
  await open(`/postmortems/${own}/edit`);
  await page.wait('!!document.querySelector("#postmortem-form textarea")', 'the editor again');
  assert.equal((await call('PUT', `/postmortems/${own}`, { body: 'Saved from the other window.', rootCause: 'config', actionItems: saved.actionItems.map((i) => ({ id: i.id, title: i.title, ownerId: i.owner.id, due: i.due, priority: i.priority })), version: saved.version })).status, 200);
  await page.click('#postmortem-save');
  await page.wait('!!document.getElementById("postmortem-use-theirs")', 'the conflict');
  await page.wait('document.activeElement?.id === "postmortem-conflict" && document.activeElement.getBoundingClientRect().top >= 0 && document.activeElement.getBoundingClientRect().bottom <= innerHeight', 'the focus on the conflict, in view (pulse-g1-2)');
  await page.click('#postmortem-use-theirs');
  await page.wait('!!document.activeElement?.closest("#postmortem-form")', 'the focus in the form when the choice is gone');
  await page.wait('document.querySelector("#postmortem-form textarea").value === "Saved from the other window."', 'their text');
  await page.click('#postmortem-save');
  await see('Postmortem saved.');

  await page.wait('!!document.getElementById("request-review")', 'the review button');
  await page.click('#request-review');
  await chooseReviewer('Marcus Lindqvist');
  await page.click('#postmortem-send');
  await see('Review requested.');
  await open(`/postmortems/${own}/edit`);
  await page.wait('!!document.getElementById("postmortem-not-draft")', 'the notice that it is no draft');
  await marcus();
  await open(`/postmortems/${own}`);
  await press('Approve', '#postmortem-approval');
  await see('You approved it.');
  await page.wait('document.getElementById("publish")?.disabled === false', 'the publish button');
  await page.click('#publish');
  await see('Published.');
  await open(`/print/postmortem/${own}`);
  await page.wait('(document.querySelector("h1")?.innerText ?? "").includes("J11 edited in full")', 'the title on paper');
  await see('Alert when a refund waits');
});

test('X7 the tiles filter the action items, a reason is demanded, and marking done can be undone', { timeout: 240000 }, async () => {
  await aisha();
  const sum = (await call('GET', '/action-items/summary')).body;
  await open('/action-items');
  for (const [tile, n, words] of [['tile-open', sum.open, 'status'], ['tile-overdue', sum.overdue, 'due'], ['tile-closed', sum.closedLast30, 'closed']]) {
    await page.wait(`(document.getElementById("${tile}")?.innerText ?? "").includes("${n}")`, `${tile} to say ${n}`);
    await page.evaluate(`(document.querySelector('#${tile} a') ?? document.getElementById('${tile}')).setAttribute('data-x7-tile', '${tile}')`);
    await page.click(`[data-x7-tile="${tile}"]`);
    await page.wait(`decodeURIComponent(location.search).includes('"field":"${words}"')`, `the filter of ${tile} in the address`);
    await page.wait(`document.querySelectorAll('tbody tr').length === ${Math.min(n, 25)} || document.querySelectorAll('tbody tr').length === ${n}`, `${n} rows`);
  }
  const rule = encodeURIComponent(JSON.stringify({ type: 'group', combinator: 'all', not: false, children: [{ type: 'condition', field: 'status', operator: 'is', values: ['open'] }] }));
  const over = (await call('GET', '/action-items?rule=' + rule)).body.items[0];
  const now = async () => (await call('GET', '/action-items?pageSize=200&q=' + encodeURIComponent(over.title))).body.items.find((i) => i.id === over.id);
  await open('/action-items?rule=' + rule);
  assert.equal(over.overdue, true);
  await page.wait('/\\d+ days? overdue/.test(document.querySelector("tbody")?.innerText ?? "")', 'the overdue words');

  await rowMenu(over.id, "Won't fix");
  await page.wait('!!document.getElementById("item-reason")', 'the reason field');
  await page.click('#item-apply');
  await page.wait('document.getElementById("item-reason").getAttribute("aria-invalid") === "true"', 'the refusal on the field');
  await page.key('Escape');
  await page.wait('!document.getElementById("item-reason")', 'the dialog to close');
  await page.wait(`document.activeElement.id === 'action-items-rowmenu-${over.id}-trigger'`, 'the focus back on the row');
  assert.equal((await now()).status, 'open');

  await rowMenu(over.id, 'Mark done');
  await see('Marked 1 action item done.');
  assert.equal((await now()).status, 'done');
  await press('Undo');
  await see('Undone.');
  const back = await now();
  for (const key of ['status', 'due', 'priority', 'doneAt', 'reason', 'overdue']) assert.deepEqual(back[key], over[key], key);
  assert.equal(back.owner.id, over.owner.id);

  // Many at once: reassign needs a person, and the chosen one gets them.
  await page.wait('document.querySelectorAll("tbody input[type=checkbox]").length > 0', 'the row boxes');
  await page.wait(`document.querySelector('tbody tr [id^="action-items-rowmenu-"]')?.id === 'action-items-rowmenu-${over.id}-trigger'`, 'the item first again');
  await page.click('tbody tr input[type=checkbox]');
  await page.click('#items-assign');
  await page.wait('!!document.getElementById("item-apply")', 'the person dialog');
  await page.click('#item-apply');
  await see('Choose a person.');
  // KLAR GAP: in a window of 764 x 485 the notice of the undo can lie over the dialog's first field (the library
  // promises it never does; FINDINGS, "Improved library"), so it is closed as a person closes it.
  await page.evaluate(`document.querySelectorAll('.klar-toast').forEach(t => t.querySelector('button:last-of-type')?.setAttribute('data-x7-toast', '1'))`);
  if (await page.evaluate(`!!document.querySelector('[data-x7-toast]')`)) await page.click('[data-x7-toast]');
  await page.wait(`!document.querySelector('.klar-toast')`, 'the notice closed');
  await choose('#item-owner', 'Marcus Lindqvist');
  await page.click('#item-apply');
  await see('Gave 1 action item to a new owner.');
  assert.equal((await now()).owner.name, 'Marcus Lindqvist');

  // Thomas and Emma read: no menu, no boxes, no editor; Thomas has no export either.
  for (const [who, name] of [[thomas, 'viewer'], [emma, 'comms']]) {
    await who();
    await open('/action-items');
    await page.wait('document.querySelectorAll("tbody tr").length > 0', 'the rows');
    assert.equal(await page.evaluate('document.querySelectorAll("tbody input[type=checkbox], tbody button[aria-haspopup]").length'), 0, name);
    await open(`/postmortems/${over.postmortemId}/edit`);
    await page.wait('!!document.querySelector("h1") || document.body.innerText.length > 50', 'the refusal page');
    assert.equal(await has('#postmortem-form'), false, name + ' has no editor');
  }
  assert.deepEqual(page.errors.filter((e) => !/favicon|40[1-9]|422/.test(JSON.stringify(e))), []);
});

test('pulse-f3-4: after a comment, an approval and the publishing the focus is on something, and the person is told', { timeout: 120000 }, async () => {
  const draft = (await (async () => { await aisha(); return call('GET', '/postmortems?status=draft&pageSize=100'); })()).body.items.find((p) => p.status === 'draft');
  await open(`/postmortems/${draft.id}`);
  await page.click('#request-review');
  await chooseReviewer('Marcus Lindqvist');
  await page.click('#postmortem-send');
  await see('Review requested.');
  await page.wait('!document.querySelector("[role=dialog]") && document.activeElement?.id === "postmortem-approval"', 'the focus on the review (pulse-g1-3)');
  await marcus();
  await open(`/postmortems/${draft.id}`);
  await page.wait('!!document.getElementById("postmortem-comments-draft")', 'the comment field');
  await page.text('#postmortem-comments-draft', 'Who tells the customers?');
  await press('Post comment', '#postmortem-comments');
  await see('Comment posted.');
  await page.wait('document.activeElement?.id === "postmortem-comments-draft" && document.activeElement.value === ""', 'the focus in the empty comment field');
  while (await page.evaluate('Array.from(document.querySelectorAll("#postmortem-comments button")).some(b => b.innerText.trim() === "Resolve")')) {
    const open = await page.evaluate('Array.from(document.querySelectorAll("#postmortem-comments button")).filter(b => b.innerText.trim() === "Resolve").length');
    await press('Resolve', '#postmortem-comments');
    await page.wait(`Array.from(document.querySelectorAll("#postmortem-comments button")).filter(b => b.innerText.trim() === "Resolve").length < ${open}`, 'the comment resolved');
  }
  await press('Approve', '#postmortem-approval');
  await see('You approved it.');
  await page.wait('document.activeElement?.id === "postmortem-approval"', 'the focus on the review');
  await page.click('#publish');
  await see('Published.');
  await page.wait('document.activeElement?.id === "print-postmortem"', 'the focus on Print');
});
