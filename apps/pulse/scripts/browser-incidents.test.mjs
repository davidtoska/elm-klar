// Pulse browser file, slice S18: the incidents list and the incident page.
// J5 (a bad deploy opens an incident, Aisha acknowledges with `a`, a second acknowledge answers with the server's sentence),
// the timeline that loads more, saved views that survive sign-out, bulk acknowledge, the window links and the print document.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';
import { steps } from './steps.mjs';

let app;
let page;
let s;

before(async () => {
  app = await startPulse();
  page = await browser({ waitMs: 20000 });
  s = steps(app, page);
  // wide enough for the state machine; under 1200 px the incident page has plain buttons (see the Z2 case in browser-paging)
  await page.setViewport(1280, 900);
});

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

const see = (words) => page.wait(`(document.body ? document.body.innerText : "").includes(${JSON.stringify(words)})`, `text "${words}"`);
const where = () => page.evaluate('location.pathname + location.search');
const noise = () => page.errors.filter(e => !/favicon|api\/session|status of 409/.test(JSON.stringify(e)));

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.send('Page.bringToFront');
  await page.wait('!window.__old && document.readyState === "complete"', `the page at ${path} to load`);
}

const call = (method, path, body) => page.evaluate(`fetch(${JSON.stringify('/api' + path)}, { method: ${JSON.stringify(method)}, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 's18-' + Math.random() }, body: ${body === undefined ? 'undefined' : JSON.stringify(JSON.stringify(body))} }).then(async r => ({ status: r.status, body: await r.json().catch(() => ({})) }))`);

async function signInAs(email, password) {
  await open('/sign-in');
  assert.equal((await call('POST', '/session', { email, password })).status, 200);
}

const aisha = () => signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');

// Another person's session from node, so a second acknowledge can come from someone else.
async function otherSession(email, password) {
  const login = await fetch(app.url + '/api/session', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 's18-' + Math.random() }, body: JSON.stringify({ email, password }) });
  const cookie = login.headers.get('set-cookie').split(';')[0];
  return async (method, path, body) => {
    const r = await fetch(app.url + '/api' + path, { method, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 's18-' + Math.random(), cookie }, body: body === undefined ? undefined : JSON.stringify(body) });
    return { status: r.status, body: await r.json().catch(() => ({})) };
  };
}

const step = async (n) => { for (let i = 0; i < n; i++) assert.equal((await call('POST', '/simulator/step', { steps: 1, seconds: 60 })).status, 200); };

let injected;

// A person declares an incident (the API of S16): it starts triggered and pages level 1.
async function declare(title, serviceKey) {
  const made = await call('POST', '/incidents', { title, severity: 'sev3', serviceKey });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  assert.equal(made.body.status, 'triggered');
  return made.body;
}

test('J5 incident: a bad deploy opens an incident; `a` acknowledges it and the timeline names the deploy', { timeout: 150000 }, async () => {
  await aisha();
  assert.equal((await call('POST', '/simulator/scenarios', { scenario: 'badDeploy', service: 'payments' })).status, 201);
  await step(2);
  await open('/incidents');
  await see('Payments error rate on Payments');
  const list = (await call('GET', '/incidents?pageSize=1&sort=number&dir=desc')).body.items[0];
  injected = list.number;
  assert.equal(list.status, 'triggered');
  await page.click(`a[href="/incidents/${injected}"]`);
  await see('Suspect deploy');
  assert.equal(await where(), `/incidents/${injected}`);
  await see('Opened by alert');
  await page.key('a');
  await see(`INC-${injected} acknowledged.`);
  await page.wait('document.body.innerText.includes("Current state: Acknowledged")', 'the machine in Acknowledged');
  // the timeline is a request of its own and may come after the state
  await page.wait('document.getElementById("incident-timeline").innerText.includes("Acknowledged")', 'the acknowledgement in the timeline');
  const text = await page.evaluate('document.getElementById("incident-timeline") ? document.getElementById("incident-timeline").innerText : document.body.innerText');
  const order = ['Opened', 'Alert', 'Paged', 'Acknowledged'].map(w => text.lastIndexOf(w));
  assert.ok(order.every(i => i >= 0) && order.every((v, i) => i === 0 || v < order[i - 1]), `opened, alert, page, ack from the bottom up: ${JSON.stringify(order)}`);
  assert.match(text, /Deployed v[\d.]+ to Payments/, 'the timeline names the deploy');
  await step(3);
  const events = (await call('GET', `/incidents/${injected}/events`)).body.items;
  assert.ok(!events.some(e => e.kind === 'escalate'), 'no escalation row after an acknowledge');
  assert.equal(noise().length, 0, JSON.stringify(noise()));
});

test('S18 refused event: a second acknowledge shows the server sentence with the first person\'s name', { timeout: 150000 }, async () => {
  await aisha();
  const target = await declare('S18 refused event, search is slow', 'search');
  await open(`/incidents/${target.number}`);
  await see('Acknowledge → Acknowledged');
  const marcus = await otherSession('marcus.lindqvist@brygga.example', 'pulse-lead-1');
  assert.equal((await marcus('POST', `/incidents/${target.number}/ack`, {})).status, 200);
  const again = await call('POST', `/incidents/${target.number}/ack`, {});
  assert.equal(again.status, 409);
  assert.equal(again.body.message, 'Already acknowledged by Marcus Lindqvist.');
  // the page still believes it is triggered: pressing `a` shows the same sentence, not a generic error
  await page.key('a');
  await see('Already acknowledged by Marcus Lindqvist.');
  await page.wait('document.body.innerText.includes("Current state: Acknowledged")', 'the page shows the incident as it is now');
});

test('S18 timeline: INC-1000 loads more on demand', { timeout: 90000 }, async () => {
  await aisha();
  await open('/incidents/1000');
  await see('Timeline');
  await page.wait('!!document.querySelector("#incident-timeline")', 'the timeline');
  const count = () => page.evaluate('document.querySelectorAll("#incident-timeline li").length');
  const first = await count();
  assert.ok(first >= 20 && first <= 60, `the first page is partial: ${first}`);
  await see('Load more');
  await page.click('#incident-timeline ~ * button, #incident-timeline button');
  await page.wait(`document.querySelectorAll("#incident-timeline li").length > ${first}`, 'more events');
  assert.ok((await count()) > first);
  assert.equal(noise().length, 0, JSON.stringify(noise()));
});

test('S18 views: a saved view survives sign-out and the shared ones cannot be deleted', { timeout: 90000 }, async () => {
  await aisha();
  await open('/incidents');
  await see('INC-1011');
  const before = (await call('GET', '/saved-views/incidents')).body;
  assert.deepEqual(before.filter(v => v.locked).map(v => v.name), ['Open incidents', 'Severe (SEV1-2)']);
  // apply the shared view, then save the current filter under a name of our own
  await page.click('#incidents-views-trigger');
  await page.click('#incidents-views-item-0');
  await page.wait('location.search.includes("view=Open")', 'the view in the address');
  await page.wait('!Array.from(document.querySelectorAll("tbody tr")).some(r => r.innerText.includes("Resolved"))', 'only open incidents');
  await page.click('#incidents-views-trigger');
  await page.click('#incidents-views-save');
  await page.text('#incidents-views-name', 'S18 ui view');
  await page.evaluate('Array.from(document.querySelectorAll("button")).find(b => b.innerText.trim() === "Save").click()');
  await page.wait(`fetch('/api/saved-views/incidents').then(r => r.json()).then(v => { window.__views = v.map(x => x.name); }) && (window.__views || []).includes('S18 ui view')`, 'the view on the server');
  await page.click('#sign-out');
  await page.wait('location.pathname === "/sign-in"', 'sign-in');
  await aisha();
  await open('/incidents');
  await see('Views');
  const after = (await call('GET', '/saved-views/incidents')).body.map(v => v.name);
  assert.deepEqual(after, ['Open incidents', 'Severe (SEV1-2)', 'S18 ui view']);
  // deleting the locked ones: the server keeps them
  assert.equal((await call('PUT', '/saved-views/incidents', [])).status, 200);
  assert.deepEqual((await call('GET', '/saved-views/incidents')).body.map(v => v.name), ['Open incidents', 'Severe (SEV1-2)']);
  // the menu offers them on the page
  await page.click('#incidents-views-trigger');
  await see('Open incidents');
  await see('Severe (SEV1-2)');
  // and a view that comes with the app has no Rename and no Delete (2-8)
  assert.deepEqual(await page.evaluate('Array.from(document.querySelectorAll("[aria-label^=Rename], [aria-label^=Delete]")).map(b => b.getAttribute("aria-label")).filter(l => /Open incidents|Severe/.test(l))'), []);
  await page.wait('document.body.innerText.includes("Locked") || !!document.querySelector("[title^=Locked], [aria-label*=Locked]")', 'the lock');
});

test('S18 bulk: acknowledging a picked incident says how many were done', { timeout: 120000 }, async () => {
  await aisha();
  const pick = await declare('S18 bulk pick, orders are slow', 'orders');
  await open(`/incidents?search=${encodeURIComponent('INC-' + pick.number)}`);
  await see(`INC-${pick.number}`);
  await page.click('tbody tr input[type="checkbox"]');
  await page.click('#bulk-ack');
  await see('1 acknowledged');
  assert.equal((await call('GET', `/incidents/${pick.number}`)).body.status, 'acknowledged');
});

test('S18 bulk: resolving everything the filter matches asks first, with the count and the filter in words', { timeout: 120000 }, async () => {
  await aisha();
  for (const n of ['one', 'two', 'three']) await declare(`S18 many ${n} items`, 'orders');
  await open('/incidents?search=S18%20many&size=2');
  await see('S18 many');
  await page.click('thead input[type="checkbox"]');
  await page.evaluate('Array.from(document.querySelectorAll("button")).find(b => /Select all \\d+ matching/.test(b.innerText)).click()');
  await page.click('#bulk-resolve');
  await see('This will resolve 3 incidents that match');
  await see('searching for "S18 many"');
  assert.equal((await call('GET', '/incidents?q=S18%20many&pageSize=10')).body.items.filter(i => i.status === 'resolved').length, 0, 'nothing is resolved before the answer');
  await page.evaluate('Array.from(document.querySelectorAll("[role=alertdialog] button, [role=dialog] button")).find(b => /^Resolve 3/.test(b.innerText)).click()');
  await see('3 resolved');
  assert.equal((await call('GET', '/incidents?q=S18%20many&pageSize=10')).body.items.filter(i => i.status === 'resolved').length, 3);
});

test('S18 window links: Logs in this window opens /logs with since and until', { timeout: 90000 }, async () => {
  await aisha();
  await open('/incidents/1010');
  await see('Logs in this window');
  const href = await page.evaluate('document.getElementById("window-logs").getAttribute("href")');
  assert.match(href, /^\/logs\?since=\d+&until=\d+$/);
  await page.click('#window-logs');
  await page.wait('location.pathname === "/logs"', 'the log explorer');
  const query = new URLSearchParams(await page.evaluate('location.search'));
  assert.ok(Number(query.get('since')) > 0 && Number(query.get('until')) > Number(query.get('since')), await where());
});

test('C15 print: /print/incident/1000 under print media has no navigation, the number and the title', { timeout: 90000 }, async () => {
  await aisha();
  await open('/print/incident/1000');
  await see('Card payments failing with acquirer timeouts');
  const total = (await call('GET', '/incidents/1000/events?limit=1')).body.total;
  assert.ok(total >= 200, String(total));
  await page.wait(`document.querySelectorAll("#print-timeline tbody tr").length >= ${total}`, 'the whole timeline');
  await page.send('Emulation.setEmulatedMedia', { media: 'print' });
  try {
    const shown = await page.evaluate(`(() => {
      const visible = el => !!el && getComputedStyle(el).display !== 'none' && el.getClientRects().length > 0;
      return {
        h1: document.querySelector('h1').textContent,
        nav: Array.from(document.querySelectorAll('nav, [role="navigation"], header')).filter(visible).length,
        button: visible(document.getElementById('print-now')),
        rows: document.querySelectorAll('#print-timeline tbody tr').length,
        signOut: document.body.innerText.includes('Sign out'),
      };
    })()`);
    assert.match(shown.h1, /^INC-1000 Card payments failing with acquirer timeouts$/);
    assert.equal(shown.nav, 0);
    assert.equal(shown.button, false, 'the print button is hidden when printing');
    assert.equal(shown.signOut, false);
    assert.equal(shown.rows, total, `the whole timeline is in: ${shown.rows} rows`);
  } finally {
    await page.send('Emulation.setEmulatedMedia', { media: '' });
  }
});

test('S18 list: the table, the filter, the CSV link and a viewer reading', { timeout: 90000 }, async () => {
  await signInAs('thomas.berg@brygga.example', 'pulse-viewer-1');
  await open('/incidents');
  await see('INC-1011');
  assert.ok(!(await page.evaluate('!!document.getElementById("bulk-ack")')), 'a viewer has no bulk buttons');
  assert.equal(await page.evaluate('document.querySelectorAll("tbody tr").length > 5 && document.querySelectorAll("main input[type=checkbox]").length'), 0, 'and nothing to tick');
  const csv = await page.evaluate('document.getElementById("incidents-csv").getAttribute("href")');
  assert.match(csv, /^\/api\/incidents\/export\.csv/);
  const file = await page.evaluate(`fetch(${JSON.stringify(csv)}).then(async r => ({ status: r.status, type: r.headers.get('content-type'), text: await r.text() }))`);
  assert.equal(file.status, 200);
  assert.match(file.text, /INC-1000/);
  await open('/incidents/1000');
  await see('Card payments failing with acquirer timeouts');
  assert.ok(!(await page.evaluate('!!document.getElementById("note-add")')), 'a viewer cannot write a note');
});

const marcus = () => signInAs('marcus.lindqvist@brygga.example', 'pulse-lead-1');
const fieldOf = async (label) => '#' + await page.evaluate(`CSS.escape(Array.from(document.querySelectorAll('label')).find(l => l.innerText.trim().startsWith(${JSON.stringify(label)})).htmlFor)`);

test('S19 title: the title is edited in place and the server and the header have it', { timeout: 90000 }, async () => {
  await aisha();
  const made = await declare('S19 title before the edit', 'orders');
  await open(`/incidents/${made.number}`);
  await page.click('#incident-title-display');
  await page.text('#incident-title', 'S19 title after the edit');
  await page.key('Enter');
  await page.wait('document.querySelector("h1").innerText.includes("S19 title after the edit")', 'the new title in the header');
  assert.equal((await call('GET', `/incidents/${made.number}`)).body.title, 'S19 title after the edit');
  // a too short title is refused in the field and nothing is sent
  await page.click('#incident-title-display');
  await page.text('#incident-title', 'abc');
  await page.key('Enter');
  await see('Use 5 to 140 characters.');
  assert.equal((await call('GET', `/incidents/${made.number}`)).body.title, 'S19 title after the edit');
});

test('S19 bulk assign: a lead assigns a commander to picked incidents; an engineer has no such button', { timeout: 120000 }, async () => {
  await aisha();
  await open('/incidents');
  await see('INC-1011');
  await page.click('tbody tr input[type="checkbox"]');
  await page.wait('!!document.getElementById("bulk-ack")', 'the bulk buttons');
  assert.ok(!(await page.evaluate('!!document.getElementById("bulk-assign")')), 'an engineer has no assign button');
  await marcus();
  const one = await declare('S19 assign one thing', 'orders');
  const two = await declare('S19 assign two things', 'orders');
  await open(`/incidents?search=${encodeURIComponent('S19 assign')}`);
  await see(`INC-${two.number}`);
  await page.click('thead input[type="checkbox"]');
  await page.click('#bulk-assign');
  await see('Assign commander');
  await page.text(await fieldOf('Commander'), 'Aish');
  await page.wait('Array.from(document.querySelectorAll("[role=option]")).some(o => o.innerText.includes("Aisha"))', 'the person hits');
  await page.evaluate('Array.from(document.querySelectorAll("[role=option]")).find(o => o.innerText.includes("Aisha")).click()');
  await page.click('#assign-apply');
  await see('2 assigned');
  for (const n of [one.number, two.number]) {
    assert.equal((await call('GET', `/incidents/${n}`)).body.commander.name, 'Aisha Rahman');
  }
});

test('S19 narrow: at 390 px the timeline comes first and the side cards sit in an accordion', { timeout: 90000 }, async () => {
  await aisha();
  await open('/incidents/1011');
  await see('Suspect deploy');
  assert.ok(!(await page.evaluate('!!document.getElementById("incident-side-header-people")')), 'no accordion on a wide screen');
  await page.setViewport(390, 844, { mobile: true });
  try {
    await page.wait('!!document.getElementById("incident-side-header-people")', 'the accordion');
    const order = await page.evaluate('(() => { const t = document.getElementById("incident-timeline").getBoundingClientRect().top; const a = document.getElementById("incident-side-header-people").getBoundingClientRect().top; return t < a; })()');
    assert.ok(order, 'the timeline is above the accordion');
    await page.evaluate('document.getElementById("incident-side-header-people").click()');
    await page.wait('document.getElementById("incident-side-header-people").getAttribute("aria-expanded") === "true"', 'the first group open');
    await see('Linked alerts');
  } finally {
    await page.setViewport(1280, 900);
  }
});

test('QA 1-1, 2-1: the list of services counts the open incidents as the page of a service does', { timeout: 90000 }, async () => {
  await aisha();
  await open('/services?search=shipping');
  await page.wait('Array.from(document.querySelectorAll("tbody tr")).some(r => r.innerText.includes("Shipping"))', 'Shipping in the list');
  const column = await page.evaluate('Array.from(document.querySelectorAll("thead th")).findIndex(h => h.innerText.trim().startsWith("Open incidents"))');
  assert.ok(column > 0, 'the column');
  assert.equal(await page.evaluate(`Array.from(document.querySelectorAll("tbody tr")).find(r => r.innerText.includes("Shipping")).children[${column}].innerText.trim()`), '1');
});

test('QA 1-2, 2-5: a note that is being written is not lost: leaving asks, and Stay keeps the text', { timeout: 120000 }, async () => {
  await aisha();
  await open('/incidents/1011');
  await see('Add a note');
  await page.text('#incident-note', 'Half a thought about the labels');
  await s.press('link', 'Services');
  await see('Leave without saving?');
  assert.equal(await where(), '/incidents/1011');
  await s.press('button', 'Stay');
  await s.gone('Leave without saving?');
  assert.equal(await page.evaluate('document.getElementById("incident-note").value'), 'Half a thought about the labels');
  await s.press('link', 'Services');
  await s.press('button', 'Leave');
  await page.wait('location.pathname === "/services"', 'the services');
  // nothing written: nothing asked
  await open('/incidents/1011');
  await see('Add a note');
  await s.press('link', 'Services');
  await page.wait('location.pathname === "/services"', 'the services at once');
});

test('QA 1-3, 2-7: a note in Markdown is read as Markdown in the timeline', { timeout: 120000 }, async () => {
  await aisha();
  const made = await declare('QA markdown in the timeline', 'orders');
  await open(`/incidents/${made.number}`);
  await see('Add a note');
  await page.text('#incident-note', 'We **found** it: see [the log](https://example.com/log)');
  await page.click('#note-add');
  await page.wait('document.getElementById("incident-timeline").innerText.includes("We found it: see the log")', 'the note without its marks');
  assert.ok(!(await page.evaluate('document.getElementById("incident-timeline").innerText.includes("**")')), 'no raw marks');
  await page.wait('Array.from(document.querySelectorAll("#incident-timeline strong")).some(e => e.textContent === "found") && !!document.querySelector("#incident-timeline a[href=\\"https://example.com/log\\"]")', 'the formatted note');
});

test('QA 1-3, 1-4, 1-5: a public update needs a text and, the first time, an impact; the public reads the formatting', { timeout: 150000 }, async () => {
  await s.signIn('comms');
  const { number } = (await call('POST', '/incidents', { title: 'QA payments are slow', severity: 'sev3', serviceKey: 'payments' })).body;
  await open(`/incidents/${number}`);
  await s.press('radio', 'Public update');
  await see('Nothing is written yet.');
  await page.click('#public-post');
  await see('Write what the public should read.');
  await see('Choose what customers notice: it is shown on the status page.');
  assert.equal((await call('GET', '/status-posts?pageSize=50')).body.items.filter(p => p.incidentNumber === number).length, 0, 'nothing is published');
  await page.text('#public-body', 'Labels are **delayed**. See [the page](https://example.com/help).');
  await s.choose('Impact on customers', 'Degraded performance');
  await page.wait('Array.from(document.querySelectorAll("strong")).some(e => e.textContent === "delayed")', 'the preview');
  await page.click('#public-post');
  await page.wait('document.getElementById("incident-timeline").innerText.includes("Labels are delayed. See the page.")', 'the update in the timeline');
  await open('/status');
  await see('Labels are delayed. See the page.');
  assert.ok(await page.evaluate('Array.from(document.querySelectorAll("strong")).some(e => e.textContent === "delayed") && !!document.querySelector("a[href=\\"https://example.com/help\\"]")'), 'bold and the link');
});

test('QA 1-14, 2-2: bulk Resolve asks first, says why each was skipped, can resolve anyway, and a lead reopens', { timeout: 180000 }, async () => {
  await marcus();
  await open('/incidents?search=INC-1011');
  await see('INC-1011');
  await page.click('tbody tr input[type="checkbox"]');
  await page.click('#bulk-resolve');
  await see('Resolve the chosen incident?');
  assert.notEqual((await call('GET', '/incidents/1011')).body.status, 'resolved', 'nothing is done before the answer');
  await page.click(await s.mark('Array.from(document.querySelectorAll("[role=alertdialog] button")).find(b => /^Resolve/.test(b.innerText.trim()))', 'Resolve in the question'));
  await see('0 resolved, 1 skipped');
  await page.wait('document.getElementById("resolve-anyway") && document.getElementById("bulk-result").innerText.includes("INC-1011")', 'the skipped incident and the way on');
  assert.match(await page.evaluate('document.getElementById("bulk-result").innerText'), /firing/);
  await page.click('#resolve-anyway');
  await page.wait('fetch("/api/incidents/1011").then(r => r.json()).then(i => i.status === "resolved")', 'INC-1011 resolved');
  await open('/incidents/1011');
  await page.click('#incident-menu-trigger');
  await s.press('menuitem', 'Reopen ...');
  await page.click(await s.mark('Array.from(document.querySelectorAll("[role=alertdialog] button")).find(b => b.innerText.trim() === "Reopen")', 'Reopen in the question'));
  await page.wait('fetch("/api/incidents/1011").then(r => r.json()).then(i => i.status !== "resolved")', 'INC-1011 open again');
});

test('QA 1-10: a viewer reads why the states cannot be changed and meets no link to a page of others', { timeout: 90000 }, async () => {
  await s.signIn('viewer');
  await open('/incidents/1010');
  await see('Needs permission incident.respond');
  await see('Linked alerts');
  assert.deepEqual(await page.evaluate('Array.from(document.querySelectorAll("main a[href]")).map(a => a.getAttribute("href")).filter(h => /^\\/(logs|alert-rules|alerts|errors)/.test(h))'), []);
  await open('/slos/7');
  await page.wait('!!document.getElementById("slo-budget")', 'the SLO');
  assert.ok(!(await page.evaluate('!!document.getElementById("slo-alert")')), 'no burn-rate alert for a viewer');
});

test('pulse-f3-4, elsewhere: the state card, the bulk bar and a menu that go away with the action keep the focus on the page', { timeout: 120000 }, async () => {
  await aisha();
  const mine = await declare('f3-4 state card', 'payments');
  await open(`/incidents/${mine.number}`);
  const go = async (words) => page.click(await s.mark(`Array.from(document.querySelectorAll("#incident-machine button")).find(b => (b.getAttribute("aria-label") || b.innerText).trim().startsWith(${JSON.stringify(words)}) && b.getAttribute("aria-disabled") !== "true")`, words));
  for (const [words, state] of [['Acknowledge', 'acknowledged'], ['Mark mitigated', 'mitigated'], ['Resolve', 'resolved']]) {
    await go(words);
    if (state === 'resolved') await page.click(await s.mark('Array.from(document.querySelectorAll("[role=alertdialog] button")).find(b => /^Resolve/.test(b.innerText.trim()))', 'Resolve in the question'));
    await page.wait(`fetch("/api/incidents/${mine.number}").then(r => r.json()).then(i => i.status === "${state}")`, state);
    await page.wait('document.activeElement?.id === "incident-machine"', `the focus on the state card, ${state}`);
  }
  // the key leaves the focus where it was
  const other = await declare('f3-4 by key', 'payments');
  await open(`/incidents/${other.number}`);
  await see('f3-4 by key');
  await page.wait('!!document.getElementById("incident-machine")', 'the state card');
  await go('Resolve'); // asked and taken back: the next key is still only a key
  await page.wait('!!document.querySelector("[role=alertdialog]")', 'the question');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=alertdialog]") && document.activeElement?.tagName === "BUTTON"', 'the focus back on Resolve');
  await page.evaluate('document.activeElement.blur()');
  const before = await page.evaluate('document.activeElement.id');
  await page.key('a');
  await page.wait(`fetch("/api/incidents/${other.number}").then(r => r.json()).then(i => i.status === "acknowledged")`, 'acknowledged by the key');
  await see('acknowledged.');
  assert.equal(await page.evaluate('document.activeElement.id'), before);
  // the bulk bar goes with the selection
  await open('/errors');
  await page.click('tbody tr:nth-child(1) input[type=checkbox]');
  await s.press('button', 'Resolve');
  await see('1 error resolved.');
  await page.wait('document.activeElement?.id === "errors-scroll"', 'the focus on the errors');
  await open('/action-items');
  await page.click(await s.mark('document.querySelector("tbody tr button[aria-haspopup]")', 'the menu of the first row'));
  await s.press('menuitem', 'Mark done');
  await see('Marked 1 action item done.');
  await page.wait('document.activeElement?.id === "action-items-scroll"', 'the focus on the action items');
  // Ignore is a choice in a menu that goes when the error is ignored
  const error = (await call('GET', '/errors?pageSize=50')).body.items.find((e) => e.status === 'unresolved');
  await open(`/errors/${error.id}`);
  await s.press('button', 'More options for Resolve');
  await s.press('menuitem', 'Ignore');
  await see('1 error ignored.');
  await page.wait('document.activeElement?.id === "error-decide-main"', 'the focus on Reopen');
  assert.deepEqual(noise(), []);
});
