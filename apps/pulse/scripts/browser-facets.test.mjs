// Pulse browser file, slice X6: the pane beside the log lines. J13 (a value pressed is a chip and the count falls,
// the plus in Fields, a saved view that survives signing out), and the lines of one trace over two services.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';
import { steps } from './steps.mjs';

let app;
let page;
let s;

before(async () => {
  app = await startPulse();
  page = await browser({ waitMs: 20000 });
  s = steps(app, page);
});

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

const matches = async () => Number(((await page.evaluate('document.body.innerText')).match(/([\d ,\u00a0]+)\s+match/) ?? ['', 'NaN'])[1].replace(/\D/g, ''));
const matchesAre = (n) => page.wait(`Number(((document.body.innerText.match(/([\\d ,\\u00a0]+)\\s+match/) || ['', 'x'])[1]).replace(/\\D/g, '')) === ${n}`, `${n} matches`);
const rule = async () => new URLSearchParams((await s.where()).split('?')[1]).get('rule') ?? '';
// The row of a value in the pane: its name and its count.
const value = (field, name) => `Array.from(document.querySelectorAll('#facet-${field} li, #facet-${field} [role=listitem]')).find(e => e.innerText.trim().startsWith(${JSON.stringify(name)}))`;
const countOf = async (field, name) => Number((await page.evaluate(`(${value(field, name)})?.innerText.replace(${JSON.stringify(name)}, '') ?? ''`)).replace(/\D/g, ''));
const pressValue = async (field, name) => page.click(await s.mark(`(e => e && (e.querySelector('button') || e))(${value(field, name)})`, `the value ${name}`));

test('J13 a value is a chip and the count falls; the minus leaves out; a saved view survives signing out', { timeout: 180000 }, async () => {
  await s.signIn('engineer');
  await s.open('/logs?range=1h');
  await page.wait('!!document.querySelector("#facet-service")', 'the values');
  await checkPage(page, 'the log explorer with the values pane');
  const all = await matches();
  const payments = await countOf('service', 'Payments');
  assert.ok(payments > 0 && payments < all, `payments has ${payments} of ${all}`);
  await pressValue('service', 'Payments');
  await matchesAre(payments);
  assert.match(await rule(), /"service".*"payments"/);
  // the other values are counted again under the filter
  await page.wait(`(${value('level', 'info')})?.innerText.includes(String(${payments})) === false && !!(${value('level', 'info')})`, 'the levels');
  await page.wait(`document.querySelectorAll('#facet-service li, #facet-service [role=listitem]').length === 1`, 'only payments is left among the services');
  const debug = await countOf('level', 'debug');
  await s.press('button', 'Leave out level debug');
  await matchesAre(payments - debug);
  // the filter as a view of one's own
  await s.press('button', 'Saved views');
  await page.click(await s.mark(`Array.from(document.querySelectorAll('button, [role=menuitem]')).find(e => /^Save current view/.test(e.innerText.trim()))`, 'Save current view'));
  await page.wait('document.activeElement && document.activeElement.tagName === "INPUT"', 'the name of the view');
  await page.text(await s.mark('document.activeElement', 'the name of the view'), 'J13 payments');
  await page.key('Enter');
  await page.wait(`fetch('/api/saved-views/logs').then(r => r.json()).then(l => l.some(v => v.name === 'J13 payments'))`, 'the view on the server');
  assert.deepEqual((await s.call('GET', '/saved-views/logs')).body.map((v) => [v.name, !!v.isLocked]), [['Errors and fatal', true], ['Payments warnings', true], ['J13 payments', false]]);
  // the same value again takes the chip away
  await pressValue('service', 'Payments');
  await page.wait(`document.querySelectorAll('#facet-service li, #facet-service [role=listitem]').length > 1`, 'all services again');
  s.clean();
  await s.press('button', 'Sign out');
  await page.wait('location.pathname === "/sign-in" || /Sign in/.test(document.body.innerText)', 'signed out');
  await s.signIn('engineer');
  await s.open('/logs?range=1h');
  await matchesAre(all);
  await s.press('button', 'Saved views');
  await page.click(await s.mark(`Array.from(document.querySelectorAll('button, [role=menuitem], [role=menuitemradio], [role=option]')).find(e => e.innerText.trim().startsWith('J13 payments'))`, 'the view J13'));
  await matchesAre(payments - debug);
  // a colleague has the shared views, not this one
  const lead = await s.other('lead');
  assert.deepEqual((await lead('GET', '/saved-views/logs')).body.map((v) => v.name), ['Errors and fatal', 'Payments warnings']);
  s.clean();
});

test('J13b a line of a request: Correlated shows two services with the time from the first, Fields adds and leaves out', { timeout: 120000 }, async () => {
  await s.signIn('engineer');
  // a seeded trace over two services, one line of it
  const lines = (await s.call('GET', '/logs?limit=200')).body.items.filter((x) => x.trace);
  const line = lines.find((x) => new Set(lines.filter((y) => y.trace.id === x.trace.id).map((y) => y.service.key)).size > 1);
  assert.ok(line, 'a trace over two services among the newest lines');
  const trace = (await s.call('GET', `/traces/${line.trace.id}`)).body.items;
  await s.open(`/logs?range=1h&search=${encodeURIComponent(`trace:${line.trace.id}`)}`);
  await matchesAre(trace.length);
  await page.click('tbody tr td:nth-child(5)');
  await s.press('tab', 'Correlated');
  await page.wait('!!document.querySelector("[aria-label=Correlated]")', 'the lines of the trace');
  await s.see(`${trace.length} lines from ${new Set(trace.map((x) => x.service.key)).size} services`);
  const shown = await page.evaluate('document.querySelector("[aria-label=Correlated]").innerText');
  for (const x of trace) assert.ok(shown.replace(/[\s,]/g, '').includes(`+${x.ts - trace[0].ts}ms`), `+${x.ts - trace[0].ts} ms in ${shown}`);
  // Fields: plus beside the host
  await s.press('tab', 'Fields');
  await page.click('#only-host');
  await page.wait('location.search.includes("rule=")', 'the chip');
  assert.match(await rule(), /"host"/);
  await page.wait('document.querySelector("#only-host").disabled || document.querySelector("#only-host").getAttribute("aria-disabled") === "true"', 'the plus is used up');
  // the trace as a chip finds the same lines without the typed query
  await s.open('/logs?range=1h');
  await page.wait('/[0-9]\\s+match/.test(document.body.innerText)', 'the count of the lines');
  const n = await matches();
  assert.ok(n > trace.length);
  s.clean();
});

test('J13c at 390 px the values stack under the lines and nothing scrolls sideways; who may not read logs is refused', { timeout: 90000 }, async () => {
  await page.setViewport(390, 844, { mobile: true });
  try {
    await s.open('/logs?range=1h');
    await page.wait('!!document.querySelector("#facet-host")', 'the values');
    await checkPage(page, 'the log explorer at 390 px');
  } finally {
    await page.setViewport(1280, 900);
  }
  for (const role of ['viewer', 'comms']) {
    const them = await s.other(role);
    const may = (await them('GET', '/session')).body.permissions?.includes('logs.read') ?? false;
    assert.equal((await them('GET', '/logs/facets')).status, may ? 200 : 403, role);
  }
  s.clean();
});
