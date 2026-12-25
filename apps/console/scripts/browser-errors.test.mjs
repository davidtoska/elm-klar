// S24: what every role meets on every address, and the error sweep. Three servers would be wasteful,
// so the refused, missing and offline cases share one server and only the 500 case starts its own
// with --fault. The access table is the plan's section 2 seen from the browser: "ok" draws the page
// without a single refused request, "no" says No access and names the permission, "404" says Not found.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, byRole, checkPage, click, frames, problems, see, sessionCookie, startApp } from './server.mjs';

const PEOPLE = {
  astrid: ['astrid@fjordbase.example', 'console-admin-1'], ingrid: ['ingrid@fjordbase.example', 'console-support-1'],
  jonas: ['jonas@fjordbase.example', 'console-billing-1'], marte: ['marte@fjordbase.example', 'console-engineer-1'],
  sindre: ['sindre@fjordbase.example', 'console-viewer-1'], kari: ['kari@nordlys.example', 'console-owner-1'],
  ola: ['ola@nordlys.example', 'console-integrations-1'], emma: ['emma@nordlys.example', 'console-member-1'],
};
const NAMES = Object.keys(PEOPLE);
const STAFF = '404 404 404';
const ALL = 'ok ok ok ok ok ok ok ok';

let app;
let page;
let nordlys;
let invoice;
let delivery;
let endpoint;

before(async () => {
  app = await startApp({ name: 'console' });
  page = await browser({ waitMs: 40000 });
  await page.send('Emulation.setLocaleOverride', { locale: 'en-US' });
  await page.send('Emulation.setUserAgentOverride', { userAgent: await page.evaluate('navigator.userAgent'), acceptLanguage: 'en-US,en' });
  const astrid = await cookieOf(app, 'astrid');
  nordlys = (await api(app.url, astrid, 'GET', '/api/tenants?q=nordlys')).body.items[0].id;
  invoice = (await api(app.url, astrid, 'GET', `/api/tenants/${nordlys}/invoices?pageSize=1`)).body.items[0].id;
  delivery = (await api(app.url, astrid, 'GET', `/api/tenants/${nordlys}/deliveries?pageSize=1`)).body.items[0].id;
  endpoint = (await api(app.url, astrid, 'GET', `/api/tenants/${nordlys}/webhooks`)).body.items.find(e => e.status === 'disabled').id;
});

after(async () => {
  await page?.close();
  await app?.close();
});

const cookieOf = (server, who) => sessionCookie(server.url, { email: PEOPLE[who][0], password: PEOPLE[who][1] });

async function become(server, who) {
  const cookie = await cookieOf(server, who);
  const [name, value] = [cookie.slice(0, cookie.indexOf('=')), cookie.slice(cookie.indexOf('=') + 1)];
  await page.send('Network.clearBrowserCookies');
  await page.send('Network.setCookie', { name, value, url: server.url });
  return cookie;
}

// "Console" is the heading while the session is asked for.
const IDLE = `document.querySelector('h1') && document.querySelector('h1').textContent.trim() !== 'Console' && !document.querySelector('[aria-busy="true"]') && !/^Loading$/m.test(document.body.innerText)`;

async function open(server, path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: server.url + path });
  await page.wait(`!window.__old && ${IDLE}`, `the page at ${path}`);
  await frames(page);
}

// The same address reached inside the running app, as Back and Forward do: no page load, so 43 addresses
// for eight people stay under the file's four minutes.
async function visit(path) {
  await page.evaluate(`history.pushState(null, '', ${JSON.stringify(path)}); dispatchEvent(new PopStateEvent('popstate'))`);
  await frames(page);
  await page.wait(IDLE, `the page at ${path}`);
  await frames(page);
}

const main = () => page.evaluate(`(document.querySelector('main') || document.body).innerText`);
const h1 = () => page.evaluate(`document.querySelector('h1').textContent.trim()`);

const offline = (on) => page.send('Network.emulateNetworkConditions', { offline: on, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });

function access() {
  const T = `/tenants/${nordlys}`;
  //                    astrid ingrid jonas marte sindre kari ola emma
  return {
    '/': ALL,
    '/tenants': `ok ok ok ok ok ${STAFF}`,
    '/tenants/new': `ok no no no no ${STAFF}`,
    [T]: ALL,
    [`${T}/edit`]: 'ok ok no no no ok no no',
    [`${T}/members`]: ALL,
    [`${T}/invitations`]: ALL,
    [`${T}/invitations/new`]: 'ok ok no no no ok no no',
    [`${T}/roles`]: ALL,
    [`${T}/support-access`]: ALL,
    [`${T}/security`]: ALL,
    [`${T}/sso`]: ALL,
    [`${T}/audit`]: 'ok ok no no no ok no no',
    [`${T}/api-keys`]: ALL,
    [`${T}/api-keys/new`]: 'ok no no no no ok ok no',
    [`${T}/api-requests`]: ALL,
    [`${T}/webhooks`]: ALL,
    [`${T}/webhooks/${endpoint}`]: ALL,
    [`${T}/deliveries/${delivery}`]: ALL,
    [`${T}/features`]: ALL,
    [`${T}/usage`]: ALL,
    [`${T}/billing`]: ALL,
    [`${T}/invoices/${invoice}`]: 'ok ok ok no no ok no no',
    [`/print${T}/invoices/${invoice}`]: 'ok ok ok no no ok no no',
    [`${T}/outbox`]: 'ok ok no no no ok no no',
    [`${T}/notes`]: `ok ok ok ok ok ${STAFF}`,
    '/flags': `ok ok ok ok ok ${STAFF}`,
    '/flags/new-export-pipeline': `ok ok ok ok ok ${STAFF}`,
    '/rollouts': `ok ok ok ok ok ${STAFF}`,
    '/deliveries': 'ok ok ok ok ok no no no',
    '/events': 'ok ok ok ok ok no no no',
    '/plans': ALL,
    '/plans/3/edit': `ok no ok no no ${STAFF}`,
    '/invoices': `ok ok ok ok ok ${STAFF}`,
    [`/invoices/${invoice}`]: `ok ok ok ok ok ${STAFF}`,
    '/impersonations': `ok ok ok ok ok ${STAFF}`,
    '/audit': `ok ok ok ok ok ${STAFF}`,
    '/reports/revenue': 'ok ok ok ok ok no no no',
    '/reports/usage': 'ok ok ok ok ok no no no',
    '/outbox': `ok ok ok ok ok ${STAFF}`,
    '/staff': `ok ok ok ok ok ${STAFF}`,
    '/settings/platform': `ok no no no no ${STAFF}`,
    '/search?q=nord': ALL,
    '/settings/profile': ALL,
    '/settings/appearance': ALL,
  };
}

NAMES.forEach((who, column) => test(`every address as ${who}: the page, No access or Not found, and no refused request`, { timeout: 120000 }, async () => {
  await become(app, who);
  await open(app, '/settings/appearance');
  for (const [path, row] of Object.entries(access())) {
    const seen = page.errors.length;
    await visit(path);
    const heading = await h1();
    const got = heading === 'No access' ? 'no' : heading === 'Not found' ? '404' : 'ok';
    assert.equal(got, row.split(/\s+/)[column], `${who} at ${path} (heading ${heading})`);
    if (got === 'no') assert.match(await main(), /It needs the permission "(?![a-z]+\.[a-zA-Z]+")[^"]+"/, 'No access names the permission in words');
    assert.doesNotMatch(await main(), /Try again/, `nothing failed at ${path}`);
    assert.deepEqual(await checkPage(page), [], `${who} at ${path} passes the page checks`);
    assert.deepEqual(page.errors.slice(seen).map(e => JSON.stringify(e)), [], `${who} at ${path}: no console error and no refused request`);
  }
}));

test('controls follow the role: an engineer enables an endpoint, a viewer finds the button disabled', { timeout: 120000 }, async () => {
  const path = `/tenants/${nordlys}/webhooks/${endpoint}`;
  await become(app, 'sindre');
  await open(app, path);
  assert.equal(await page.evaluate(`(e => !e || e.disabled)(document.getElementById('endpoint-toggle'))`), true, 'a viewer cannot press Enable');
  await become(app, 'marte');
  await open(app, path);
  await click(page, 'button', 'Enable');
  await page.wait(`!!${byRole('button', 'Disable')}`, 'the endpoint is on');
  const now = (await api(app.url, await cookieOf(app, 'sindre'), 'GET', `/api/tenants/${nordlys}/webhooks/${endpoint}`)).body;
  assert.equal((now.endpoint || now).status, 'enabled');
  // from the list too: its row menu sends the same request
  await open(app, `/tenants/${nordlys}/webhooks`);
  await page.evaluate(`Array.from(document.querySelectorAll('main tbody tr')).find(r => r.textContent.includes('old.nordlys')).querySelector('button[aria-haspopup]').click()`);
  await click(page, 'menuitem', 'Disable');
  await page.wait(`Array.from(document.querySelectorAll('main tbody tr')).find(r => r.textContent.includes('old.nordlys')).textContent.includes('Disabled')`, 'the row says Disabled');
  assert.deepEqual(problems(page, /404|403/), []);
});

test('404: a record that does not exist says so, offers no control on it, and the way back works', { timeout: 180000 }, async () => {
  await become(app, 'astrid');
  for (const path of ['/tenants/999999', `/tenants/${nordlys}/members/999999`, `/tenants/${nordlys}/webhooks/999999`, '/flags/no-such-flag', '/invoices/999999', '/deliveries/dlv_none', '/plans/999/edit']) {
    await open(app, path);
    await page.wait(`/couldn.t find that|Not found/.test((document.querySelector('main') || document.body).innerText)`, `not found at ${path}`);
    assert.deepEqual(await checkPage(page), [], `${path} passes the page checks`);
  }
  await open(app, '/tenants/999999');
  assert.equal(await page.evaluate(`!!document.getElementById('tenant-edit-link')`), false, 'nothing to edit');
  await click(page, 'link', 'Tenants');
  await page.wait(`location.pathname === '/tenants' && !!document.querySelector('main tbody tr strong')`, 'the list');
});

test('offline: five pages say what happened and keep a retry that works', { timeout: 240000 }, async () => {
  await become(app, 'astrid');
  await open(app, '/');
  await page.send('Network.enable');
  for (const [link, path] of [['Flags', '/flags'], ['Invoices', '/invoices'], ['Audit log', '/audit'], ['Usage report', '/reports/usage'], ['Staff', '/staff']]) {
    await offline(true);
    try {
      await click(page, 'link', link);
      await page.wait(`location.pathname === ${JSON.stringify(path)}`, path);
      await page.wait(`/Try again|Retry/.test(document.querySelector('main').innerText)`, `the failure on ${path}`);
      assert.equal(await h1(), link, 'the page keeps its heading');
    } finally {
      await offline(false);
    }
    await retryAll();
    await page.wait(`${IDLE} && !!document.querySelector('main tbody tr')`, `the rows of ${path}`);
  }
});

// Presses every retry button on the page, one after the other, until none is left.
async function retryAll() {
  const button = `Array.from(document.querySelectorAll('main button')).find(b => b.getBoundingClientRect().width > 0 && /^(Try again|Retry)$/.test(b.textContent.trim()))`;
  for (let i = 0; i < 8; i += 1) {
    if (!(await page.evaluate(`!!${button}`))) return;
    await click(page, 'button', await page.evaluate(`${button}.textContent.trim()`));
    await page.wait(`!document.querySelector('[aria-busy="true"]')`, 'the retry to answer');
    await frames(page);
  }
  assert.fail('a retry button is still there after eight presses');
}

test('500: five pages keep the shell and their heading, say it, and ask again on retry', { timeout: 240000 }, async () => {
  const broken = await startApp({ name: 'console', args: ['--fault', `/api/flags,/api/invoices,/api/audit,/api/plans,/api/tenants/${nordlys}`] });
  try {
    await become(broken, 'astrid');
    for (const [path, heading, request] of [['/flags', 'Flags', '/api/flags'], ['/invoices', 'Invoices', '/api/invoices'], ['/audit', 'Audit log', '/api/audit'], ['/plans', 'Plans', '/api/plans'], [`/tenants/${nordlys}`, 'Overview', `/api/tenants/${nordlys}`]]) {
      await open(broken, path);
      assert.equal(await h1(), heading, path);
      await page.wait(`/Try again|Retry/.test(document.querySelector('main').innerText)`, `the failure on ${path}`);
      assert.match(await main(), /server/i, `${path} says it was the server`);
      assert.deepEqual(await checkPage(page), [], `${path} passes the page checks`);
      const calls = `performance.getEntriesByType('resource').filter(e => new URL(e.name).pathname === ${JSON.stringify(request)}).length`;
      const first = await page.evaluate(calls);
      await click(page, 'button', 'Try again');
      await page.wait(`${calls} > ${first}`, `another request for ${request}`);
    }
    await click(page, 'link', 'Rollouts');
    await see(page, '25 %');
  } finally {
    await broken.close();
  }
});
