// Pulse browser file, slice S19: declaring, being paged and the incident's actions.
// J6 (the banner and the `(1) Paged` title while a page waits, escalation, Escalate now from the menu),
// J7 (Roll back on the Suspect deploy card), the declare wizard, the bell and the overview's "For you" row.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';

let app;
let page;

before(async () => {
  app = await startPulse();
  page = await browser({ waitMs: 20000 });
  // wide enough for the state machine; under 1200 px the incident page has plain buttons (see the Z2 case in browser-paging)
  await page.setViewport(1280, 900);
});

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

const see = (words) => page.wait(`(document.body ? document.body.innerText : "").includes(${JSON.stringify(words)})`, `text "${words}"`);
const noise = () => page.errors.filter(e => !/favicon|api\/session|status of 409/.test(JSON.stringify(e)));

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.send('Page.bringToFront');
  await page.wait('!window.__old && document.readyState === "complete"', `the page at ${path} to load`);
}

const call = (method, path, body) => page.evaluate(`fetch(${JSON.stringify('/api' + path)}, { method: ${JSON.stringify(method)}, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 's19-' + Math.random() }, body: ${body === undefined ? 'undefined' : JSON.stringify(JSON.stringify(body))} }).then(async r => ({ status: r.status, body: await r.json().catch(() => ({})) }))`);

async function signInAs(email, password) {
  await open('/sign-in');
  assert.equal((await call('POST', '/session', { email, password })).status, 200);
}

const aisha = () => signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');

async function otherSession(email, password) {
  const login = await fetch(app.url + '/api/session', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 's19-' + Math.random() }, body: JSON.stringify({ email, password }) });
  const cookie = login.headers.get('set-cookie').split(';')[0];
  return async (method, path, body) => {
    const r = await fetch(app.url + '/api' + path, { method, headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 's19-' + Math.random(), cookie }, body: body === undefined ? undefined : JSON.stringify(body) });
    return { status: r.status, body: await r.json().catch(() => ({})) };
  };
}

const fieldOf = async (label) => '#' + await page.evaluate(`CSS.escape(Array.from(document.querySelectorAll('label')).find(l => l.innerText.trim().startsWith(${JSON.stringify(label)})).htmlFor)`);

const step = async (n) => { for (let i = 0; i < n; i++) assert.equal((await call('POST', '/simulator/step', { steps: 1, seconds: 60 })).status, 200); };

let paged;

test('J6 banner and escalation: the banner and the (1) Paged title, a page for Marcus after the delay, Escalate now', { timeout: 240000 }, async () => {
  await aisha();
  assert.equal((await call('POST', '/simulator/scenarios', { scenario: 'badDeploy', service: 'payments' })).status, 201);
  await step(2);
  paged = (await call('GET', '/incidents?pageSize=1&sort=number&dir=desc')).body.items[0].number;
  await open('/');
  await page.wait('!!document.getElementById("paged-banner")', 'the paging banner');
  await page.wait('document.title.startsWith("(1) Paged")', 'the title prefix');
  await see(`INC-${paged}`);
  // after the delay the next level is paged: Marcus has a page of his own
  const marcus = await otherSession('marcus.lindqvist@brygga.example', 'pulse-lead-1');
  let marcusPaged = false;
  for (let i = 0; i < 30 && !marcusPaged; i++) {
    await step(1);
    marcusPaged = (await marcus('GET', '/overview/me')).body.pages.some(p => p.number === paged);
  }
  assert.ok(marcusPaged, 'Marcus is paged after the delay');
  // Escalate now from the menu adds an escalate row with Aisha as the actor
  await open(`/incidents/${paged}`);
  await see('Suspect deploy');
  const before = (await call('GET', `/incidents/${paged}/events?limit=200`)).body.items.filter(e => e.kind === 'escalate').length;
  await page.click('#incident-menu-trigger');
  await see('Escalate now');
  await page.evaluate('Array.from(document.querySelectorAll("[role=menuitem]")).find(b => b.innerText.includes("Escalate now")).click()');
  // the answer says who was paged, and at which level
  await page.wait('/Paged [^\\n]+ \\(level \\d\\)\\./.test(document.body.innerText)', 'who was paged');
  const newest = (await call('GET', `/incidents/${paged}`)).body.pages.at(-1);
  await see(`Paged ${newest.user.name} (level ${newest.level}).`);
  const escalations = (await call('GET', `/incidents/${paged}/events?limit=200`)).body.items.filter(e => e.kind === 'escalate');
  assert.equal(escalations.length, before + 1, 'one more escalate row');
  assert.match(JSON.stringify(escalations[0]), /Aisha Rahman/);
  assert.equal(noise().length, 0, JSON.stringify(noise()));
});

test('S19 banner acknowledge: the banner and the title prefix go without a reload', { timeout: 120000 }, async () => {
  await aisha();
  assert.ok(paged, 'J6 ran first');
  await open('/services');
  await page.wait('!!document.getElementById("banner-ack")', 'the banner button');
  await page.click('#banner-ack');
  await page.wait('!document.getElementById("paged-banner") && !document.title.startsWith("(")', 'the banner and the prefix gone');
  assert.equal((await call('GET', `/incidents/${paged}`)).body.status, 'acknowledged');
});

test('J7 rollback: Roll back on the Suspect deploy card, recovered, then resolve with r', { timeout: 180000 }, async () => {
  await signInAs('marcus.lindqvist@brygga.example', 'pulse-lead-1');
  await open(`/incidents/${paged}`);
  await page.wait('!!document.getElementById("rollback-deploy")', 'the Roll back button');
  await page.click('#rollback-deploy');
  await see('The previous version is deployed again.');
  await page.evaluate('Array.from(document.querySelectorAll("[role=alertdialog] button, [role=dialog] button")).find(b => b.innerText.trim() === "Roll back").click()');
  await see('Rolled back.');
  await page.wait('document.activeElement?.id === "suspect-deploy"', 'the focus on the suspect deploy, whose button is gone (pulse-g1-3)');
  await step(3);
  const events = (await call('GET', `/incidents/${paged}/events?limit=200`)).body.items;
  assert.ok(events.some(e => e.kind === 'rollback'), 'a rollback row');
  assert.ok(events.some(e => /recovered/i.test(e.body || '')), `a recovered row: ${events.slice(0, 6).map(e => e.kind + ':' + e.body).join(' | ')}`);
  const detail = (await call('GET', `/incidents/${paged}`)).body;
  // the linked alerts are the firing events; what reads ok is their rule and service, no longer in /alerts
  const stillFiring = async () => {
    const firing = (await call('GET', '/alerts?pageSize=100')).body.items;
    return detail.alerts.filter(a => firing.some(f => f.ruleId === a.ruleId && f.serviceKey === a.serviceKey)).map(a => a.serviceKey + ':' + a.ruleName);
  };
  for (let i = 0; i < 6 && (await stillFiring()).length > 0; i++) await step(1);
  assert.deepEqual(await stillFiring(), [], 'the linked alerts read ok');
  await open(`/incidents/${paged}`);
  await see('Rolled back');
  // the Linked alerts card shows the alert as it is now, not the firing event that opened the incident
  await page.wait('(() => { const t = document.body.innerText; const i = t.indexOf("Linked alerts"); return i < 0 ? "" : t.slice(i, i + 160); })().includes("Recovered")', 'the linked alerts read Recovered');
  assert.ok(!(await page.evaluate('(() => { const t = document.body.innerText; const i = t.indexOf("Linked alerts"); return i < 0 ? "" : t.slice(i, i + 160); })().includes("Firing")')), 'no linked alert still reads Firing');
  await page.key('r');
  await page.wait('!!document.querySelector("[role=alertdialog], [role=dialog]")', 'the resolve question');
  await page.evaluate('Array.from(document.querySelectorAll("[role=alertdialog] button, [role=dialog] button")).find(b => /^Resolve/.test(b.innerText.trim())).click()');
  await page.wait('document.body.innerText.includes("Current state: Resolved")', 'resolved');
});

test('S19 declare: the review lists who is paged and two fast presses declare one incident', { timeout: 150000 }, async () => {
  await aisha();
  const count = async () => (await call('GET', '/incidents?pageSize=1')).body.total;
  const before = await count();
  await open('/incidents');
  await page.click('#declare-incident');
  await page.wait('location.pathname === "/incidents/new"', 'the wizard');
  await page.text(await fieldOf('Title'), 'S19 checkout is down for everyone');
  await page.evaluate('Array.from(document.querySelectorAll("input[type=radio]")).find(r => r.value === "sev2" || (r.closest("label") && r.closest("label").innerText.includes("SEV2"))).click()');
  await page.text(await fieldOf('Service'), 'payments');
  await page.wait('Array.from(document.querySelectorAll("[role=option]")).some(o => o.innerText.includes("payments"))', 'the service hits');
  // the service of that name comes before those that only hold it, so Enter takes the right one (QA 2-4)
  await page.wait('document.querySelector("[role=option]").innerText.includes("(payments)") && Array.from(document.querySelectorAll("[role=option]")).some(o => o.innerText.includes("(card-acquirer)"))', 'Payments first');
  await page.key('Enter');
  await page.wait('document.getElementById("declare-service").innerText.includes("(payments)")', 'Payments chosen');
  await page.click('#declare-next');
  await see('Customers are affected');
  await page.click('#declare-next');
  await see('Level 1:');
  // the review repeats what is declared
  for (const words of ['S19 checkout is down for everyone', 'SEV2', 'Payments']) await see(words);
  await page.evaluate('const b = document.getElementById("declare-next"); b.click(); b.click();');
  await page.wait('/^\\/incidents\\/\\d+$/.test(location.pathname)', 'the new incident');
  assert.equal(await count(), before + 1, 'one incident');
  assert.equal(noise().length, 0, JSON.stringify(noise()));
});

test('S19 bell: the count equals the API, describes the button, a click opens the incident and lowers it', { timeout: 120000 }, async () => {
  await aisha();
  await open('/services');
  const unread = (await call('GET', '/notifications')).body.unread;
  assert.ok(unread > 0, 'Aisha has unread notifications');
  await page.wait(`((document.getElementById("bell-unread") || {}).textContent || "").match(/\\d+/)?.[0] === ${JSON.stringify(String(unread))}`, 'the bell count');
  assert.equal(await page.evaluate('document.getElementById("bell-trigger").getAttribute("aria-describedby")'), 'bell-unread');
  await page.click('#bell-trigger');
  await page.wait('!!document.getElementById("notifications")', 'the inbox');
  const first = (await call('GET', '/notifications')).body.items.find(n => n.unread && n.entity === 'incident');
  await page.evaluate(`Array.from(document.querySelectorAll("#notifications button, #notifications a")).find(b => b.innerText.includes(${JSON.stringify(first.params.title ?? first.params.incident)})).click()`);
  await page.wait(`location.pathname === "/incidents/${first.entityId}"`, 'the incident of the notification');
  await page.wait(`fetch('/api/notifications').then(r => r.json()).then(v => { window.__unread = v.unread; }) && window.__unread === ${unread - 1}`, 'one fewer unread');
});

test('S19 overview: the For you row; a viewer has no on-call line', { timeout: 90000 }, async () => {
  await aisha();
  await open('/');
  await page.wait('!!document.getElementById("for-you-oncall")', 'the on-call line');
  await see('Open incidents');
  await see('On call now');
  await page.wait('!!document.getElementById("for-you-next-shift")', 'the next shift line');
  await see('Next shift: Payments primary');
  await signInAs('thomas.berg@brygga.example', 'pulse-viewer-1');
  await open('/');
  await see('For you');
  assert.ok(!(await page.evaluate('!!document.getElementById("for-you-oncall")')), 'no on-call line for a viewer');
  assert.ok(!(await page.evaluate('!!document.getElementById("for-you-next-shift")')), 'no next shift for a viewer');
});

test('Z2 the overview keeps up: an incident declared meanwhile is listed at the next refresh, without a reload', { timeout: 90000 }, async () => {
  await aisha();
  await open('/?refresh=10s');
  await see('Open incidents');
  await page.evaluate('window.__same = true');
  const title = 'Receipts are sent twice';
  assert.ok(!(await page.evaluate('document.body.innerText')).includes(title));
  const made = await call('POST', '/incidents', { title, severity: 'sev4', serviceKey: 'search', summary: '', customerImpact: false });
  assert.equal(made.status, 201);
  await see(title);
  assert.equal(await page.evaluate('window.__same'), true, 'the page was not loaded again');

  // the buttons of the state machine stay inside their state's box, in a smaller window too
  await open(`/incidents/${made.body.number}`);
  await page.wait('!!document.querySelector("#incident-machine button")', 'the state machine');
  const outside = () => page.evaluate(`Array.from(document.querySelectorAll('#incident-machine button')).filter(b => { const box = b.closest('li') ?? b.parentElement.parentElement; return b.getBoundingClientRect().right > box.getBoundingClientRect().right + 1; }).map(b => b.innerText)`);
  assert.deepEqual(await outside(), []);
  for (const width of [1024, 390]) {
    await page.setViewport(width, 768);
    await page.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(r)))');
    assert.deepEqual(await outside(), [], `at ${width} px`);
  }
  await page.setViewport(1024, 768);
  await page.click(`#${await page.evaluate(`Array.from(document.querySelectorAll('#incident-machine button')).find(b => b.innerText.startsWith('Acknowledge')).id`)}`);
  await see('Mark mitigated');
});

test('QA 1-15: an acknowledgement on the incident page takes the banner away at once', { timeout: 180000 }, async () => {
  await aisha();
  assert.equal((await call('POST', '/simulator/scenarios', { scenario: 'badDeploy', service: 'card-acquirer' })).status, 201);
  let mine;
  for (let i = 0; i < 20 && !mine; i++) {
    await step(1);
    mine = (await call('GET', '/overview/me')).body.pages[0]?.number;
  }
  assert.ok(mine, 'Aisha is paged');
  await open(`/incidents/${mine}`);
  await page.wait('!!document.getElementById("paged-banner")', 'the banner');
  await see('Add a note');
  await page.evaluate('document.activeElement?.blur()');
  await page.key('a');
  await page.wait(`fetch('/api/incidents/${mine}').then(r => r.json()).then(i => i.status === 'acknowledged')`, 'the acknowledgement');
  const acknowledged = Date.now();
  await page.wait('!document.getElementById("paged-banner") && !document.title.startsWith("(")', 'the banner gone');
  assert.ok(Date.now() - acknowledged < 5000, 'without waiting for the next poll');
});

test('a person is paged once when the answer to Escalate now or to Add responder is lost and it is pressed again', { timeout: 180000 }, async () => {
  await page.setViewport(1280, 900);
  await aisha();
  const made = await call('POST', '/incidents', { title: 'Paged once and no more', severity: 'sev2', serviceKey: 'payments', summary: '', customerImpact: false });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  const at = `/incidents/${made.body.number}`;
  const now = async () => (await call('GET', at)).body;
  const pages = async () => (await now()).pages.length;
  await open(at);
  await see('Add a note');
  // the server carries out the first of each, and the page is told that the network failed; `__read` counts what it reads after
  await page.evaluate(`(() => {
    const open = XMLHttpRequest.prototype.open, listen = XMLHttpRequest.prototype.addEventListener, first = {};
    window.__lost = 0;
    window.__read = 0;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.asked = method + ' ' + new URL(url, location.href).pathname; return open.call(this, method, url, ...rest); };
    XMLHttpRequest.prototype.addEventListener = function (type, heard, ...rest) {
      if (type === 'error') this.fail = heard;
      return listen.call(this, type, event => {
        const what = ['/escalate', '/responders'].find(path => this.asked.endsWith(path));
        if (type === 'load' && what && (first[what] ??= this) === this) { window.__lost++; window.__read = 0; this.fail.call(this, event); return; }
        heard.call(this, event);
        if (type === 'load' && this.asked === 'GET /api${at}') window.__read++;
      }, ...rest);
    };
  })()`);
  const lost = async (n) => {
    await page.wait(`window.__lost === ${n}`, 'the lost answer');
    await page.wait('window.__read > 0', 'the incident read again, as the first press left it');
  };
  const paged = (text) => page.wait(`document.body.innerText.includes(${JSON.stringify(text)})`, text);

  let before = await pages();
  await page.evaluate('document.activeElement?.blur()');
  await page.key('e');
  await lost(1);
  assert.equal(await pages(), before + 1, 'the server had escalated');
  await page.key('e');
  const { user, level } = (await now()).pages.at(-1);
  await paged(`Paged ${user.name} (level ${level}).`);
  assert.equal(await pages(), before + 1, 'the next level was not paged');

  before = await pages();
  await page.click('#incident-menu-trigger');
  await see('Add responder');
  await page.evaluate('Array.from(document.querySelectorAll("[role=menuitem]")).find(b => b.innerText.includes("Add responder")).click()');
  await page.wait('!!document.getElementById("action-person")', 'the dialog');
  await page.text('#action-person', 'Marcus');
  await page.wait('Array.from(document.querySelectorAll("[role=option]")).some(o => o.innerText.includes("Marcus Lindqvist"))', 'Marcus');
  await page.key('Enter');
  await page.click('#action-apply');
  await lost(2);
  assert.equal(await pages(), before + 1, 'Marcus was paged');
  await page.wait('!document.querySelector("#action-apply[aria-busy=true], #action-apply:disabled")', 'the button free again');
  await page.click('#action-apply');
  await page.wait('!document.getElementById("action-apply")', 'the dialog closed');
  await paged('Paged Marcus Lindqvist');
  assert.equal(await pages(), before + 1, 'and not once more');
});

test('the bell keeps its notices when a mark fails, and says that they were not changed', { timeout: 120000 }, async () => {
  await signInAs('marcus.lindqvist@brygga.example', 'pulse-lead-1');
  await open('/services');
  const unread = async () => (await call('GET', '/notifications')).body.unread;
  const before = await unread();
  assert.ok(before > 0, 'Marcus has unread notifications');
  await page.evaluate(`(() => { window.__broken = true; const open = XMLHttpRequest.prototype.open;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { return open.call(this, method, window.__broken && String(url).endsWith('/api/notifications/read') ? '/api/nowhere' : url, ...rest); }; })()`);
  await page.click('#bell-trigger');
  await page.wait('!!document.querySelector("#notifications li, #notifications article")', 'the inbox');
  const rows = 'document.querySelectorAll("#notifications li, #notifications article").length';
  const shown = await page.evaluate(rows);
  const mark = () => page.evaluate('Array.from(document.querySelectorAll("#notifications button")).find(b => b.textContent.trim() === "Mark loaded as read").click()');
  await mark();
  await see('The notifications were not changed.');
  assert.equal(await page.evaluate(rows), shown, 'the inbox is as it was');
  assert.doesNotMatch(await page.evaluate('document.getElementById("notifications").innerText'), /Old data|Try again/, 'and no read failed');
  assert.equal(await unread(), before);
  await page.evaluate('window.__broken = false');
  await mark();
  await page.wait('Array.from(document.querySelectorAll("#notifications button")).find(b => b.textContent.trim() === "Mark loaded as read")?.getAttribute("aria-disabled") === "true"', 'nothing unread among the loaded');
  assert.ok(await unread() < before);
  await page.key('Escape');
});
