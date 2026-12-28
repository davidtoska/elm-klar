// Pulse browser file, slice S22: the pass over the core. C9 (Norwegian), C10 (dark and compact) and C14
// (narrow) over every core route in one array, and the Norwegian incident page with a known local time.
// One server and one browser for the file (COMMON 4.2). The administrator is signed in through the API
// (the sign-in form has its own cases in browser.test.mjs).
import test, { after, before, beforeEach } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';

let app;
let page;

before(async () => {
  app = await startPulse();
  page = await browser({ waitMs: 20000 });
  await open('/sign-in');
  const status = await page.evaluate(`fetch('/api/session', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'pass-in' }, body: JSON.stringify({ email: 'ingrid.solberg@brygga.example', password: 'pulse-admin-1' }) }).then(r => r.status)`);
  assert.equal(status, 200);
});

beforeEach(() => { page.errors.length = 0; });

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.send('Page.bringToFront');
  await page.wait('!window.__old && document.readyState === "complete"', `the page at ${path} to load`);
}

const text = () => page.evaluate('(document.body ? document.body.innerText : "")');
const getJson = (path) => page.evaluate(`fetch(${JSON.stringify(path)}).then(r => r.json())`);
const setPreferences = (prefs) => page.evaluate(`(async () => {
  const body = ${JSON.stringify(JSON.stringify(prefs))};
  localStorage.setItem('pulse.preferences', body);
  const r = await fetch('/api/preferences', { method: 'PUT', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'prefs-' + Math.random() }, body });
  return r.status;
})()`);

// Every core route (the 24 of plan section 4 that S2-S21 built), with the heading in Bokmål where it is fixed text.
// The first element says whether the route has the shell (dark is judged on the page background).
async function coreRoutes() {
  const rules = await getJson('/api/alert-rules?pageSize=1');
  const schedules = await getJson('/api/schedules');
  const rule = rules.items[0].id;
  const schedule = (schedules.items || schedules)[0].id;
  const person = (await getJson('/api/users?pageSize=1')).items[0].id;
  return [
    ['/', 'Oversikt'],
    ['/services', 'Tjenester'],
    ['/services/orders-db'],
    ['/services/orders-db?tab=alerts'],
    ['/services/orders-db?tab=dependencies'],
    ['/services/orders-db?tab=deploys'],
    ['/services/orders-db?tab=history'],
    ['/services/new', 'Ny tjeneste'],
    ['/services/orders-db/edit'],
    ['/logs', 'Loggutforsker'],
    ['/logs/live', 'Direktevisning'],
    ['/alert-rules', 'Varselregler'],
    [`/alert-rules/${rule}`],
    [`/alert-rules/${rule}/edit`, 'Endre varselregel'],
    ['/alert-rules/new', 'Ny varselregel'],
    ['/silences', 'Dempinger'],
    ['/incidents', 'Hendelser'],
    ['/incidents/1000'],
    ['/incidents/new', 'Erklær hendelse'],
    ['/oncall', 'På vakt nå'],
    [`/oncall/schedules/${schedule}`],
    [`/oncall/schedules/${schedule}/edit`, 'Endre vaktplan'],
    ['/oncall/schedules/new', 'Ny vaktplan'],
    ['/oncall/policies/1/edit', 'Endre eskaleringsregel'],
    ['/oncall/policies/new', 'Ny eskaleringsregel'],
    ['/dashboards', 'Dashbord'],
    ['/dashboards/1', 'Platform overview'],
    ['/dashboards/1/edit', 'Rediger Platform overview'],
    ['/errors', 'Feil'],
    ['/errors/1'],
    ['/explore', 'Måleutforsker'],
    ['/simulator', 'Simulator'],
    ['/postmortems', 'Etteranalyser'],
    ['/postmortems/1'],
    ['/action-items', 'Tiltak'],
    ['/audit', 'Revisjonslogg'],
    ['/admin/users', 'Brukere'],
    ['/admin/users/new', 'Ny bruker'],
    [`/admin/users/${person}/edit`],
    ['/admin/teams', 'Team'],
    ['/admin/roles', 'Roller og tillatelser'],
    ['/reports/reliability', 'Pålitelighetsrapport'],
    ['/reports/alerts', 'Varselstøy'],
    ['/status-page', 'Statusside'],
    ['/alerts', 'Varselinnboks'],
    ['/settings', 'Innstillinger'],
    ['/print/incident/1000'],
    ['/print/postmortem/1'],
    ['/status', 'Brygga Commerce status'],
    ['/no/such/page', 'Finnes ikke'],
  ];
}

// Badges whose word does not fit: a status that ends in "..." cannot be read.
const cutBadges = () => page.evaluate(`Array.from(document.querySelectorAll('main .klar-badge, main .klar-badge__label')).filter(e => e.getClientRects().length > 0 && e.scrollWidth > e.clientWidth + 1).map(e => e.innerText.trim() + ' ' + e.scrollWidth + ' of ' + e.clientWidth)`);

const bare = (path) => path === '/status' || path.startsWith('/print');

async function arrive(path, title) {
  await open(path);
  await page.wait(`(document.querySelector("h1")?.innerText ?? "") !== ""${title ? ` && document.querySelector("h1").innerText === ${JSON.stringify(title)}` : ''}`, `a heading on ${path}`);
  await page.wait('!/Laster|Loading/.test(document.body.innerText)', `${path} loaded`);
  await page.wait('document.querySelectorAll("[aria-busy=true]").length === 0', `${path} not busy`);
  await new Promise((r) => setTimeout(r, 400));
}

// Interface words that must never stand alone on a line in Bokmål. Data (names, titles, notes) is English and is not judged.
const english = /^(Save|Cancel|Loading|Try again|Edit|Delete|Close|Settings|Services|Incidents|Alerts|On call|Silences|Next|Back|Add|Rows per page|Required|Dependencies|Deploys|History|Timeline|Responders|Acknowledge|Resolve|Escalate|Sign out|Demo users|Mitigated|Resolved|Acknowledged|Triggered|Open incidents|Overview)$/;
const oldNorwegian = /^(Stanser|Dempet)$/;

const darkPage = 'Array.from(document.querySelectorAll("body, #main, main, [data-klar-root]")).some(e => { const c = getComputedStyle(e).backgroundColor.match(/\\d+/g); return c && c.length >= 3 && (c[0] * 299 + c[1] * 587 + c[2] * 114) / 1000 < 90 && (c.length < 4 || +c[3] !== 0); })';

test('C9 C10 Norwegian and dark: every core route is clean, Bokmål, dark and compact', { timeout: 280000 }, async () => {
  assert.equal(await setPreferences({ locale: 'nb', mode: 'dark', density: 'compact' }), 200);
  try {
    for (const [path, title] of await coreRoutes()) {
      await arrive(path, title);
      // a postmortem's own text is English in the seed, headings and all; the interface around it is judged
      if (/^\/(print\/)?postmortems?\//.test(path)) await page.evaluate(`document.querySelectorAll('[id^="postmortem-"]:is(h2,h3), [id^="md-"]:is(h2,h3), nav[aria-label="Innhold"]').forEach(e => { e.textContent = ''; })`);
      const body = await text();
      assert.ok(!/Prøv igjen|went wrong|Try again/.test(body), `${path} shows a failure`);
      assert.equal(await page.evaluate('document.querySelectorAll("h1").length'), 1, `${path} has one h1`);
      for (const line of body.split('\n').map((l) => l.trim())) {
        assert.ok(!english.test(line), `${path}: English interface text "${line}"`);
        assert.ok(!oldNorwegian.test(line), `${path}: "${line}" collides with the vocabulary`);
      }
      assert.ok(!/\b\d\.\d\d %/.test(body), `${path}: a decimal point in Bokmål`);
      assert.ok(!/\b(Jan|Feb|Mar|Apr|May|Jun|Jul|Aug|Sep|Oct|Nov|Dec) \d/.test(body), `${path}: an English date`);
      if (!bare(path)) await page.wait(darkPage, `a dark page on ${path}`);
    }
    const prefs = (await getJson('/api/session')).preferences;
    assert.equal(prefs.locale, 'nb');
    assert.equal(prefs.mode, 'dark');
    assert.equal(prefs.density, 'compact');
  } finally {
    await setPreferences({ locale: 'en', mode: 'light', density: 'compact' });
  }
  assert.deepEqual(page.errors.filter((e) => !/favicon|api\/session/.test(JSON.stringify(e))), []);
});

test('C14 narrow: at 390 px in Bokmål and dark no core route scrolls sideways', { timeout: 280000 }, async () => {
  assert.equal(await setPreferences({ locale: 'nb', mode: 'dark', density: 'compact' }), 200);
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
  try {
    for (const [path, title] of await coreRoutes()) {
      await arrive(path, title);
      const wide = await page.evaluate('document.documentElement.scrollWidth - document.documentElement.clientWidth');
      assert.ok(wide <= 1, `${path} scrolls sideways by ${wide}px`);
      assert.deepEqual(await cutBadges(), [], `${path} cuts a badge`);
    }
  } finally {
    await page.send('Emulation.clearDeviceMetricsOverride');
    await setPreferences({ locale: 'en', mode: 'light', density: 'compact' });
  }
  assert.deepEqual(page.errors.filter((e) => !/favicon|api\/session/.test(JSON.stringify(e))), []);
});

test('W1 tables: at 1280 px no table hides a column behind a sideways scroll, and a hidden column can be shown', { timeout: 280000 }, async () => {
  await page.setViewport(1280, 900);
  try {
    for (const locale of ['en', 'nb']) {
      assert.equal(await setPreferences({ locale, mode: 'light', density: 'normal' }), 200);
      for (const path of ['/services', '/deploys', '/errors?rule=', '/alert-rules', '/silences', '/incidents', '/postmortems', '/action-items', '/slos', '/audit', '/admin/users']) {
        await arrive(path);
        await page.wait('document.querySelectorAll("main table tbody tr").length > 0', `rows on ${path}`);
        const wide = await page.evaluate(`Array.from(document.querySelectorAll('main table')).map(t => t.parentElement).filter(e => e.scrollWidth > e.clientWidth + 1).map(e => e.scrollWidth + ' of ' + e.clientWidth)`);
        assert.deepEqual(wide, [], `${path} in ${locale} scrolls sideways`);
        assert.deepEqual(await cutBadges(), [], `${path} in ${locale} cuts a badge`);
      }
    }
    // what is hidden to make room is one press away
    assert.equal(await setPreferences({ locale: 'en', mode: 'light', density: 'normal' }), 200);
    await arrive('/alert-rules');
    const heads = () => page.evaluate('Array.from(document.querySelectorAll("main thead th")).map(h => h.innerText.trim())');
    assert.ok((await heads()).includes('State') && !(await heads()).includes('Team'), 'state shown, team hidden: ' + await heads());
    await page.click('button', 'Columns');
    await page.click('label', 'Team');
    await page.wait('Array.from(document.querySelectorAll("main thead th")).some(h => h.innerText.trim() === "Team")', 'the Team column');
  } finally {
    await page.resetViewport();
    await setPreferences({ locale: 'en', mode: 'light', density: 'compact' });
  }
  assert.deepEqual(page.errors.filter((e) => !/favicon|api\/session/.test(JSON.stringify(e))), []);
});

test('QA f1-3: the mark of unsaved changes is Norwegian in every form', { timeout: 200000 }, async () => {
  assert.equal(await setPreferences({ locale: 'nb', mode: 'light', density: 'normal' }), 200);
  try {
    const rule = (await getJson('/api/alert-rules?pageSize=1')).items[0].id;
    const schedule = (await getJson('/api/schedules')).items[0].id;
    const policy = (await getJson('/api/policies')).items[0].id;
    const postmortem = (await getJson('/api/postmortems?pageSize=50')).items.find((p) => p.status === 'draft').id;
    for (const path of ['/admin/users/new', `/oncall/schedules/${schedule}/edit`, `/oncall/policies/${policy}/edit`, '/services/payments/edit', `/postmortems/${postmortem}/edit`, `/alert-rules/${rule}/edit`]) {
      await arrive(path);
      await page.wait(`(() => { const e = Array.from(document.querySelectorAll('main form input, main form textarea')).find(e => e.getClientRects().length > 0 && !e.readOnly && !e.disabled && ['text', 'textarea'].includes(e.type) && e.getAttribute('role') !== 'combobox'); e?.setAttribute('data-unsaved', '1'); return !!e; })()`, `a text field on ${path}`);
      await page.click('[data-unsaved="1"]');
      await page.send('Input.insertText', { text: 'x' });
      await page.wait('/Ulagrede endringer/.test(document.body.innerText)', `the mark on ${path}`);
      assert.ok(!/Unsaved changes/.test(await text()), `${path} in English`);
    }
  } finally {
    await setPreferences({ locale: 'en', mode: 'light', density: 'compact' });
  }
});

test('S22 incident in Bokmål: the system events are Norwegian and INC-1001 opened at a known local time', { timeout: 90000 }, async () => {
  assert.equal(await setPreferences({ locale: 'nb', mode: 'light', density: 'compact' }), 200);
  try {
    // known event: INC-1001 opened 22 Nov 2026 09:00 UTC, which is 10:00 in Oslo (winter time)
    const incident = await getJson('/api/incidents/1001');
    assert.equal(new Date(incident.openedAt).toISOString(), '2026-11-22T09:00:00.000Z');
    await arrive('/incidents/1001');
    const body = await text();
    assert.ok(body.includes('22.11.2026 10:00'), 'the opening time in the person\'s zone: ' + body.slice(0, 300));
    for (const sentence of ['acknowledged the incident', 'Paged ', 'Opened from an alert', 'is above its threshold']) {
      assert.ok(!body.includes(sentence), `"${sentence}" is English in the timeline`);
    }
    assert.ok(/bekreftet hendelsen/.test(body) && /Varslet /.test(body), 'the timeline says it in Bokmål');
    // the API answers in the language the person chose, whatever the browser asks for (klar-go keeps it with the preferences)
    const events = (browserLanguage) => page.evaluate(`fetch('/api/incidents/1001/events', { headers: { 'Accept-Language': '${browserLanguage}' } }).then(r => r.json())`);
    assert.ok((await events('en')).items.some((e) => /bekreftet hendelsen/.test(e.body)), 'Bokmål, the chosen one');
    assert.equal(await setPreferences({ locale: 'en', mode: 'light', density: 'compact' }), 200);
    assert.ok((await events('nb')).items.some((e) => /acknowledged the incident/.test(e.body)), 'English, the chosen one');
  } finally {
    await setPreferences({ locale: 'en', mode: 'light', density: 'compact' });
  }
  assert.deepEqual(page.errors.filter((e) => !/favicon|api\/session/.test(JSON.stringify(e))), []);
});

// Last in the file: cookies do not tell ports apart, so signing in to the second server ends the first one's session.
test('W2 time axis: at a crooked time of day the newest label of a wide chart does not make the page scroll sideways', { timeout: 120000 }, async () => {
  // at 12:00 sharp the last tick is far from the edge; at 12:31 it stands under the newest bar
  const crooked = await startPulse({ fixedClock: '2026-12-13T12:31:00Z' });
  try {
    await page.setViewport(1600, 900);
    await page.send('Page.navigate', { url: crooked.url + '/sign-in' });
    await page.wait(`location.href.startsWith(${JSON.stringify(crooked.url)}) && document.readyState === "complete"`, 'the second server');
    assert.equal(await page.evaluate(`fetch('/api/session', { method: 'POST', headers: { 'Content-Type': 'application/json' }, body: JSON.stringify({ email: 'aisha.rahman@brygga.example', password: 'pulse-engineer-1' }) }).then(r => r.status)`), 200);
    for (const [path, chart] of [['/logs?range=1h', '#log-histogram'], ['/explore?range=15m', 'main'], ['/explore?range=6h', 'main']]) {
      await page.evaluate('window.__old = true');
      await page.send('Page.navigate', { url: crooked.url + path });
      await page.wait(`!window.__old && !!document.querySelector('${chart} .klar-chart__xlabel')`, `the time axis on ${path}`);
      const over = await page.evaluate('(() => { const e = document.getElementById("pulse-shell-content"); return e.scrollWidth - e.clientWidth; })()');
      assert.ok(over <= 1, `${path} scrolls sideways by ${over}px`);
    }
  } finally {
    await page.resetViewport();
    await crooked.close();
  }
});
