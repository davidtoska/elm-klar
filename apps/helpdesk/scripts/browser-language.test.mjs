import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, api, sessionCookie, problems, checkPage } from './server.mjs';

// S42: every route at once. C14b: 390 x 844, Norwegian, dark and compact, no page wider than
// the screen, no duplicate ids or console errors, no codes of the server on the page. N2: the
// labels, column headings, tabs and buttons differ from the English ones. N1b: the demo walk
// in Norwegian and dark.
let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const ADMIN = ['admin@helpdesk.test', 'helpdesk-admin-1'];
const ADA = ['agent@helpdesk.test', 'helpdesk-agent-1'];

async function signIn([email, password], preferences) {
  const cookie = await sessionCookie(server.url, email, password);
  assert.equal((await api(server.url, cookie, 'PUT', '/api/preferences', preferences)).status, 200);
  const [name, value] = cookie.split(';')[0].split('=');
  await page.send('Network.setCookie', { name, value, url: server.url });
  await page.send('Page.navigate', { url: server.url + '/' });
  await page.wait('document.readyState === "complete" && !!document.querySelector("h1")', 'signed in');
  await page.evaluate('localStorage.clear()');
  return cookie;
}

async function open(route) {
  page.errors.length = 0;
  await page.send('Page.navigate', { url: server.url + route });
  await page.wait('document.readyState === "complete" && !!document.querySelector("h1, #print-now") && !document.querySelector("[aria-busy=true]") && !/Loading|Laster/.test(document.body.innerText)', route);
}

async function routes(cookie) {
  const first = async path => (await api(server.url, cookie, 'GET', path)).body.items[0].id;
  const t = await first('/api/tickets?q=Charged+twice+for+the+Nov');
  const problem = await first('/api/tickets?q=Webhook+deliveries+delayed');
  const kb = await first('/api/kb/articles');
  const rule = await first('/api/automations');
  return ['/', '/inbox', '/inbox/unassigned', '/inbox/breaching', '/tickets', '/tickets/new', `/tickets/${t}`, `/tickets/${problem}`,
    `/tickets/${t}/merge`, '/views', '/customers', '/customers/new', '/customers/import', '/shifts', '/customers/1', '/customers/1/edit', '/organisations', '/organisations/new',
    '/organisations/1', '/organisations/1/edit', '/kb', '/kb/new', `/kb/${kb}`, `/kb/${kb}/edit`, `/kb/${kb}/history`, '/macros',
    '/macros/new', '/macros/1', '/sla', '/sla/plan/1', '/sla/calendar/1', '/automations', '/automations/runs', '/automations/new',
    `/automations/${rule}`, '/reports/sla', '/reports/volume', '/reports/csat', '/reports/agents', '/admin/users', '/admin/users/3',
    '/admin/roles', '/admin/queues', '/admin/tags', '/admin/reasons', '/audit', '/notifications', '/search?q=refund', '/settings', `/print/ticket/${t}`, '/nonsense'];
}

// The words of the interface itself: field labels, column headings, tabs and buttons.
const WORDS = `Array.from(new Set(Array.from((document.querySelector('main') || document.body).querySelectorAll('label, legend, th, [role=columnheader], [role=tab], button'))
  .map(e => e.innerText.trim().replace(/\\s+/g, ' ').replace(/ ?,? ?\\d+$/, '')).filter(t => /[a-z]{2}/i.test(t))))`;
// Codes the server sends: audit actions, permissions, events (server/permissions.go, klar_audit).
const CODES = `((document.querySelector('main') || document.body).innerText.replace(/\\{\\{[^}]*\\}\\}/g, '').match(/\\b(ticket|user|auth|automation|macro|sla|csat|message|audit|customer|queue|tag|view|kb|assist|demo)\\.[a-z][a-zA-Z]+\\b/g) || [])`;
// The same word in both languages, or a row of a list (`#113 ...`).
const SAME = /^(Status|SLA|MRR|Agent|Demo|Problem|Type|English|Norsk|Normal|Chat|Mine|Send|Administrator|CSAT.*|System|Kapital|Standard|[#\d].*)$/;

const seen = {};

test('C14b Narrow: every route at 390 px, Norwegian, dark and compact: nothing wider than the screen, no codes, no errors', { timeout: 220000 }, async () => {
  const cookie = await signIn(ADMIN, { locale: 'nb', mode: 'dark', density: 'compact' });
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
  const bad = [];
  try {
    for (const route of await routes(cookie)) {
      await open(route);
      const wide = await page.evaluate(`Math.max(document.documentElement.scrollWidth - document.documentElement.clientWidth, (m => m ? m.scrollWidth - m.clientWidth : 0)(document.querySelector('main')))`);
      if (wide > 1) bad.push(`${route}: ${wide}px too wide`);
      const codes = await page.evaluate(CODES);
      if (codes.length) bad.push(`${route}: codes ${[...new Set(codes)].slice(0, 4).join(', ')}`);
      const found = await checkPage(page);
      if (found.length) bad.push(`${route}: ${JSON.stringify(found)}`);
      seen[route] = await page.evaluate(WORDS);
    }
  } finally {
    await page.send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 900, deviceScaleFactor: 1, mobile: false });
  }
  assert.deepEqual(bad, []);
});

test('N2 Two languages: labels, column headings, tabs and buttons of every route differ between Norwegian and English', { timeout: 220000 }, async () => {
  const cookie = await signIn(ADMIN, { locale: 'en', mode: 'light', density: 'normal' });
  assert.ok(Object.keys(seen).length > 40, 'the Norwegian words from the case before');
  const data = new Set();
  for (const path of ['/api/users?pageSize=100', '/api/organisations?pageSize=100', '/api/queues', '/api/calendars', '/api/tags']) {
    for (const item of (await api(server.url, cookie, 'GET', path)).body.items) data.add(item.name);
  }
  const bad = [];
  for (const route of Object.keys(seen)) {
    await open(route);
    const found = await checkPage(page);
    if (found.length) bad.push(`${route}: ${JSON.stringify(found)}`);
    const english = new Set(await page.evaluate(WORDS));
    const same = seen[route].filter(word => english.has(word) && !SAME.test(word) && !data.has(word));
    if (same.length) bad.push(`${route}: the same in both languages: ${same.slice(0, 8).join(' | ')}`);
  }
  assert.deepEqual(bad, []);
  await api(server.url, cookie, 'PUT', '/api/preferences', { locale: 'en', mode: 'light', density: 'normal' });
});

test('N1b The demo walk in Norwegian and dark: dashboard, inbox by keys, a system view, a report, the audit log and the light print', { timeout: 150000 }, async () => {
  await signIn(ADA, { locale: 'nb', mode: 'dark', density: 'normal' });
  await open('/');
  await page.wait('document.querySelector("h1")?.textContent.includes("Oversikt")', 'the dashboard');
  const key = async ch => {
    await page.evaluate('document.activeElement && document.activeElement.blur()');
    await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: ch, text: ch, windowsVirtualKeyCode: ch.toUpperCase().charCodeAt(0) });
    await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: ch, windowsVirtualKeyCode: ch.toUpperCase().charCodeAt(0) });
    await new Promise(resolve => setTimeout(resolve, 60));
  };
  await key('g');
  await key('i');
  await page.wait('location.pathname === "/inbox" && document.querySelector("h1")?.textContent.includes("Innboks")', 'g i opens the inbox');
  await page.wait('document.body.innerText.includes("Trenger svar")', 'the tabs');

  // A link to a system view made by a colleague who reads English opens the Norwegian one.
  await open('/tickets?view=Unassigned');
  await page.wait('/Uten ansvarlig/.test(document.querySelector("main").innerText)', 'the system view by its Norwegian name');
  assert.ok(await page.evaluate('/assignee|ansvarlig/i.test(location.search + document.querySelector("main").innerText)'));

  await signIn(['lead@helpdesk.test', 'helpdesk-lead-1'], { locale: 'nb', mode: 'dark', density: 'normal' });
  await open('/reports/sla');
  await page.wait('document.querySelector("h1")?.textContent.includes("SLA-overholdelse")', 'the report');
  await open('/audit');
  await page.wait('document.querySelectorAll("tbody tr").length > 1', 'audit rows');
  assert.ok(await page.evaluate('/Sak endret|Svar sendt|Sak opprettet|SLA brutt/.test(document.querySelector("tbody").innerText)'), 'the actions in words');
  await page.click('tbody tr td');
  // The newest entry is the change of the preferences by signIn: its fields and values in words.
  await page.wait('/Objekt[^]*Tetthet[^]*Språk[^]*Norsk[^]*Utseende/.test(document.querySelector("[role=dialog]")?.innerText || "")', 'the drawer of an entry');
  assert.ok(!/[a-z]\.[a-z]+[A-Z]?[a-z]+\b/.test(await page.evaluate('document.querySelector("[role=dialog] h2")?.innerText || ""')), 'the drawer has no code as its title');
  await open('/print/ticket/1');
  await page.wait('!!document.querySelector("#print-now")', 'the print page');
  assert.ok(await page.evaluate('/Haster|Høy|Normal|Lav/.test(document.querySelector("#print-document").innerText)'), 'the priority in words');
  assert.ok(await page.evaluate(`(() => { let e = document.querySelector('#print-document'); while (e) { const c = getComputedStyle(e).backgroundColor.match(/[\\d.]+/g).map(Number); if ((c[3] ?? 1) > 0) return c[0] > 200; e = e.parentElement; } return true; })()`), 'the print is light');
  assert.deepEqual(problems(page), []);
});
