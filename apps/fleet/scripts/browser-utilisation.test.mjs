// Fleet browser cases of the utilisation and cost report (D5): the headline, the table footer and the
// API are one number in every grouping, in both languages, and the export follows the address.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, signIn, signOut, press, checkPage, problems } from './server.mjs';

const refusals = /status of 40[0-9]|status of 422|Failed to load resource/;
let server;
let page;
const size = (width, height) => page.send('Emulation.setDeviceMetricsOverride', { width, height, deviceScaleFactor: 1, mobile: width < 600 });

async function shot(name) {
  if (!process.env.FLEET_SHOTS) return;
  const { data } = await page.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: true });
  fs.writeFileSync(path.join(process.env.FLEET_SHOTS, name + '.png'), Buffer.from(data, 'base64'));
}

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  try { await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US' }); } catch { /* the cases then run in the browser's language */ }
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });
const money = (minor, lang = 'en') => new Intl.NumberFormat(lang === 'en' ? 'en-US' : 'nb-NO', { minimumFractionDigits: 2, maximumFractionDigits: 2 }).format(minor / 100).replace(/[\u00a0\u202f\u2009]/g, ' ');
const plain = selector => `Array.from(document.querySelectorAll(${JSON.stringify(selector)})).map(e => e.innerText).join(' | ').replace(/[\\u00a0\\u202f\\u2009]/g, ' ')`;
const holds = (selector, text, what) => page.wait(`${plain(selector)}.includes(${JSON.stringify(text)})`, what + ' ' + text);
const pick = name => page.evaluate(`Array.from(document.querySelectorAll('main [role=radio], main label, main button')).findLast(e => e.textContent.trim() === ${JSON.stringify(name)}).click()`);

test('D5 the cost, the cost per stop and the load are the same in the headline, the footer and the API, whatever the grouping', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.mats);
  const get = async group => (await api(server.url, cookie, 'GET', `/api/reports/utilisation?from=2026-06-01&to=2026-12-12&group=${group}`)).body;
  const total = (await get('kind')).summary;
  const load = `${(total.loadG / total.capacityG * 100).toFixed(1)}%`;
  await size(1280, 900);
  await signIn(page, server.url, people.mats, '/');
  await press(page, 'nav a', /^Utilisation and cost/);
  await see(page, 'How full the vehicles drive');
  await page.evaluate(`history.pushState({}, '', '/reports/utilisation?from=2026-06-01&to=2026-12-12&group=kind'); dispatchEvent(new PopStateEvent('popstate'))`);
  for (const [group, name] of [['kind', 'Vehicle kind'], ['vehicle', 'Vehicle'], ['driver', 'Driver'], ['depot', 'Depot']]) {
    if (group !== 'kind') await pick(name);
    await page.wait(`location.search.includes('group=${group}')`, 'the address by ' + group);
    const rows = (await get(group)).rows;
    await page.wait(`document.querySelectorAll('#report-utilisation-table tbody tr').length === ${Math.min(rows.length, 25)}`, `${rows.length} rows by ${group}`);
    await holds('#report-cost', money(total.costMinor), 'the headline');
    await holds('#report-per-stop', money(total.costPerStopMinor), 'the headline');
    await holds('#report-load', load, 'the headline');
    await holds('tfoot', money(total.costMinor), 'the footer');
    await holds('tfoot', money(total.costPerStopMinor), 'the footer');
    await holds('tfoot', load, 'the footer');
    assert.deepEqual(await checkPage(page), []);
    if (group === 'kind' || group === 'depot') {
      await page.evaluate('document.querySelector("#report-utilisation-table tfoot, tfoot").scrollIntoView({ block: "end" })');
      await shot(`d5-${group}-1280`);
    }
  }
  const link = await page.evaluate(`document.querySelector('a[href*="utilisation/export.csv"]').getAttribute('href')`);
  assert.match(link, /group=depot/);
  const csv = await fetch(server.url + link, { headers: { Cookie: cookie } });
  assert.match(csv.headers.get('content-type'), /text\/csv/);
  assert.equal((await csv.text()).trim().split('\n').length, (await get('depot')).rows.length + 1);

  await press(page, 'button', /^Norsk$/);
  await see(page, 'Utnyttelse og kostnad');
  await holds('#report-cost', money(total.costMinor, 'nb'), 'the Norwegian headline');
  await holds('tfoot', money(total.costMinor, 'nb'), 'the Norwegian footer');
  await size(390, 844);
  await new Promise(resolve => setTimeout(resolve, 500));
  assert.deepEqual(await checkPage(page), []);
  await shot('d5-nb-390');
  await size(1280, 900);
  await press(page, 'button', /^English$/);
  await signOut(page);
  assert.deepEqual(problems(page, refusals), []);
});

test('D5 a mechanic has no report, in the navigation or by its address', { timeout: 120000 }, async () => {
  await signIn(page, server.url, people.mona, '/reports/utilisation');
  await see(page, 'not available for your role');
  assert.ok(!(await page.evaluate(`document.querySelector('nav').innerText`)).includes('Utilisation'));
  await signOut(page);
  assert.deepEqual(problems(page, refusals), []);
});
