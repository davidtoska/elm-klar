// Pulse browser file, slice X9: the live tail (J15) and the patterns of the log explorer. The clock stands still
// and the test steps the simulator, so the lines that arrive are the test's own.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { browser, checkPage } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';
import { steps } from './steps.mjs';

let app;
let page;
let s;

before(async () => {
  app = await startPulse({ clock: 'frozen' });
  page = await browser({ waitMs: 20000 });
  s = steps(app, page);
});

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

const kept = async () => Number(((await page.evaluate('document.body.innerText')).match(/([\d,]+) lines on the page/) ?? ['', '0'])[1].replace(/\D/g, ''));
const services = () => page.evaluate(`Array.from(document.querySelectorAll('#live-lines li')).filter(e => e.innerText.trim()).map(e => (e.innerText.match(/ · ([a-z-]+) · /) || [])[1])`);
const asks = () => page.evaluate(`performance.getEntriesByType('resource').filter(e => e.name.includes('/logs/tail')).length`);
const pause = (ms) => new Promise((done) => setTimeout(done, ms));

test('J15 live lines follow the chip, pause counts them, and leaving stops the asking', { timeout: 180000 }, async () => {
  await s.signIn('admin');
  const step = async (n) => assert.equal((await s.call('POST', '/simulator/step', { steps: n, seconds: 60 })).status, 200);
  await s.open('/logs?range=1h');
  // the chip, from a value of the pane
  await page.wait('!!document.querySelector("#facet-service li, #facet-service [role=listitem]")', 'the values');
  await page.click(await s.mark(`(e => e && (e.querySelector('button') || e))(Array.from(document.querySelectorAll('#facet-service li, #facet-service [role=listitem]')).find(e => e.innerText.trim().startsWith('Payments')))`, 'Payments'));
  await page.wait('location.search.includes("rule=")', 'the chip');
  await page.click('#go-live');
  await page.wait('location.pathname === "/logs/live" && location.search.includes("payments")', 'the tail with the filter');
  assert.match(await page.evaluate('document.querySelector("#tail-filter").innerText'), /Service.*payments/i);
  await page.wait('/\\d+ lines on the page/.test(document.body.innerText)', 'the count');
  await pause(500);
  const first = await kept();
  await step(4);
  await page.wait(`Number((document.body.innerText.match(/(\\d+) lines on the page/) || ['', '0'])[1]) > ${first}`, 'new lines');
  { const seen = await services(); assert.ok(seen.length > 5); assert.deepEqual([...new Set(seen)], ['payments']); }
  // the newest is in view when following
  await page.wait('(e => e.scrollHeight - e.scrollTop - e.clientHeight < 60)(Array.from(document.querySelectorAll("#live-lines, #live-lines *")).find(e => e.scrollHeight > e.clientHeight + 20 && e.clientHeight > 300) || { scrollHeight: 0, scrollTop: 0, clientHeight: 0 })', 'the bottom of the list');
  await checkPage(page, 'the live tail');
  // pause by the key; the page says how many wait and shows none of them
  await page.evaluate('document.activeElement && document.activeElement.blur()');
  await page.key('p');
  await s.see('Resume');
  await pause(300);
  const still = await kept();
  await step(4);
  await page.wait('/lines? (are|is) waiting/.test(document.body.innerText)', 'the badge');
  assert.equal(await kept(), still);
  const waiting = Number((await page.evaluate('document.body.innerText')).match(/(\d+) lines? (?:are|is) waiting/)[1]);
  assert.ok(waiting > 0);
  await page.click('#tail-pause');
  await page.wait(`document.body.innerText.includes('${still + waiting} lines on the page')`, 'the waiting lines are on the page');
  // a level turned off is only hidden
  await s.press('button', 'info');
  await page.wait(`Array.from(document.querySelectorAll('#live-lines li')).every(e => !/\\binfo$/.test(e.innerText.trim()))`, 'no info lines');
  assert.equal(await kept(), still + waiting);
  await s.press('button', 'info');
  // a line opened pauses and shows the explorer's pane, without Values
  await page.click('#live-lines li:last-child');
  await page.wait('!!document.querySelector("#log-json")', 'the event');
  await s.see('Resume');
  assert.deepEqual(await page.evaluate('Array.from(document.querySelectorAll("[role=tab]")).map(e => e.innerText.trim())'), ['Event', 'Context', 'Correlated', 'Fields']);
  // back keeps the chip, and the asking ends
  await page.click('#back-to-explorer');
  await page.wait('location.pathname === "/logs" && location.search.includes("payments")', 'the explorer with the chip');
  await pause(500);
  const asked = await asks();
  assert.ok(asked >= 3, `${asked} requests while the page was open`);
  await pause(5000);
  assert.equal(await asks(), asked, 'no request after leaving');
  s.clean();
});

test('J15b patterns count the lines; a press filters to one and names its chip', { timeout: 120000 }, async () => {
  await s.signIn('engineer');
  await s.open('/logs?range=1h');
  await page.wait(`performance.getEntriesByType('resource').some(e => e.name.includes('/logs/facets'))`, 'the values asked for');
  const window = await page.evaluate(`performance.getEntriesByType('resource').map(e => e.name).filter(n => n.includes('/logs/facets')).pop()`);
  const server = (await s.call('GET', `/logs/patterns${new URL(window).search}`)).body.items;
  assert.ok(server.length > 5);
  await s.press('radio', 'Patterns');
  await page.wait('!!document.querySelector("#log-patterns tbody tr, [aria-label^=Patterns] tbody tr, table tbody tr")', 'the patterns');
  await s.see(server[0].text);
  await checkPage(page, 'the patterns');
  await page.click(await s.mark(`Array.from(document.querySelectorAll('tbody tr')).find(e => e.innerText.includes(${JSON.stringify(server[0].text)})).querySelectorAll('td')[1]`, 'the commonest pattern'));
  await page.wait(`new RegExp('(^|\\\\D)${server[0].count}\\\\s+match').test(document.body.innerText)`, `${server[0].count} matches`);
  assert.match(await page.evaluate('decodeURIComponent(location.search)'), /"pattern"/);
  // the chip has the text of the pattern, also when the address is opened anew
  await s.open(await s.where());
  await page.wait(`Array.from(document.querySelectorAll('button')).some(e => e.innerText.includes(${JSON.stringify(server[0].text.slice(0, 12))}))`, 'the name in the chip');
  s.clean();
});

test('J15c a query that is wrong stops the asking; 390 px; a viewer is refused', { timeout: 90000 }, async () => {
  await s.open('/logs/live?search=colour%3Ared');
  await page.wait('!!document.querySelector("#tail-problem")', 'what is wrong');
  const asked = await asks();
  await pause(4500);
  assert.equal(await asks(), asked);
  s.clean(/422/);
  await page.setViewport(390, 844, { mobile: true });
  try {
    await s.open('/logs/live');
    await page.wait('!!document.querySelector("#live-lines li")', 'the lines');
    await checkPage(page, 'the live tail at 390 px');
  } finally {
    await page.setViewport(1280, 900);
  }
  const viewer = await s.other('viewer');
  for (const path of ['/logs/tail', '/logs/patterns']) assert.equal((await viewer('GET', path)).status, 403, path);
  await s.signIn('viewer');
  await s.open('/logs/live');
  assert.equal(await page.evaluate('!!document.querySelector("#live-lines, #tail-pause")'), false);
});
