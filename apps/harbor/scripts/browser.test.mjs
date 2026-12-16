import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { appDir, startHarbor, users, fillSignIn, harborSignIn, see, gone, problems, apiLogin, getApi } from './lib-harbor.mjs';

// The common cases C1, C2, C3, C10, C13 and the four journeys of today (J13-J16). The first
// fifteen share one server; J16 changes a role and starts its own.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

async function withPage(run, options = {}) {
  const page = await browser({ waitMs: 20000, ...options });
  try { await run(page); } finally { await page.close(); }
}

const luminance = async page => page.evaluate(`(() => { const [r, g, b] = getComputedStyle(document.body).backgroundColor.match(/\\d+/g).map(Number); return (r * 299 + g * 587 + b * 114) / 1000; })()`);

test('C1 Sign in: a wrong password shows the message and keeps the email; the right one opens My work', { timeout: 60000 }, () => withPage(async page => {
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-in")?.getAttribute("aria-busy") === null');
  assert.match(await page.evaluate('document.title'), /^Sign in - Harbor$/);
  await fillSignIn(page, users.morgan.email, 'not-the-password');
  await see(page, 'email address or the password is not correct');
  assert.equal(await page.evaluate('document.querySelector("#login-email").value'), users.morgan.email);
  assert.equal(await page.evaluate('location.hash'), '');
  await page.text('#login-password', users.morgan.password);
  await page.click('#sign-in');
  await see(page, 'Good work starts here, Morgan');
  assert.equal(await page.evaluate('document.title'), 'My work - Harbor');
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

test('C2 Deep link and sign out: the address survives sign-in; Back after sign-out shows no data', { timeout: 60000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/customers/harbor-customer-beacon');
  await page.wait('location.hash === "#/harbor/customers/harbor-customer-beacon" && document.querySelector("h1")?.textContent === "Beacon Offices"');
  assert.equal(await page.evaluate('document.title'), 'Beacon Offices - Harbor');
  await page.click('a', 'Customers');
  await page.wait('location.hash === "#/harbor/customers"');
  await page.click('button', 'Sign out');
  await page.wait('document.querySelector("#sign-in")');
  await page.evaluate('setTimeout(() => history.back(), 0)');
  await page.wait('location.hash === "#/harbor/customers/harbor-customer-beacon"');
  await page.wait('document.querySelector("#sign-in")');
  assert.equal(await page.evaluate('document.body.innerText.includes("Beacon Offices")'), false);
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

test('C3 Route sweep: every navigation entry of the administrator draws its heading and data; edges show Not found and No access', { timeout: 120000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.drew);
  const hrefs = await page.evaluate('Array.from(document.querySelectorAll("nav a[href^=\\"#/\\"]")).map(a => a.getAttribute("href"))');
  assert.ok(hrefs.length >= 8, `navigation entries: ${hrefs.length}`);
  for (const href of hrefs) {
    await page.evaluate(`location.hash = ${JSON.stringify(href)}`);
    await page.wait(`location.hash === ${JSON.stringify(href)} && document.querySelector("h1")?.textContent.trim() !== "" && !document.querySelector("[aria-busy=true]")`, href);
    const text = await page.evaluate('document.body.innerText');
    assert.ok(!/No access|Page not found|Something went wrong/.test(text), `${href} shows an error page`);
  }
  assert.deepEqual(problems(page, /status of (401|403|422)/), []);
  // The administrator has no audit permission? The role table gives it audit.read, so the address is not No access.
  await page.evaluate('location.hash = "#/harbor/nowhere/at-all"');
  await page.wait('document.querySelector("h1")?.textContent === "Page not found"');
  assert.equal(await page.evaluate('document.title'), 'Not found - Harbor');
}));

test('C3b Edges as Morgan: an unknown address is Not found, #/harbor/audit is No access, both inside the shell', { timeout: 60000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/audit');
  await page.wait('document.querySelector("h1")?.textContent === "No access"');
  assert.equal(await page.evaluate('document.title'), 'No access - Harbor');
  assert.match(await page.evaluate('document.body.innerText'), /audit\.read/);
  assert.ok(await page.evaluate('!!document.querySelector("nav")'));
  await page.evaluate('location.hash = "#/harbor/unknown-screen"');
  await page.wait('document.querySelector("h1")?.textContent === "Page not found"');
  assert.equal(await page.evaluate('document.title'), 'Not found - Harbor');
  await page.evaluate('location.hash = "#/harbor/orders"');
  await page.wait('document.title === "Orders - Harbor"');
  assert.deepEqual(problems(page, /status of (401|403|404|422)/), []);
}));

test('Switch demo user: choosing Noor keeps the address', { timeout: 60000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/quotations');
  await page.wait('document.title === "Quotations - Harbor"');
  await page.click('button[aria-label="Account menu"]');
  await page.click('[role="menuitem"]', 'Switch demo user');
  await page.click('[role="menuitemcheckbox"]', 'Noor · commercial');
  await page.wait('document.body.innerText.includes("Noor · commercial")');
  assert.equal(await page.evaluate('location.hash'), '#/harbor/quotations');
  assert.equal(await page.evaluate('document.title'), 'Quotations - Harbor');
  // A role without the permission goes home instead: Ellis cannot open memberships.
  await page.evaluate('location.hash = "#/harbor/memberships"');
  await page.wait('document.querySelector("h1")?.textContent === "No access"');
  assert.deepEqual(problems(page, /status of (401|403|422)/), []);
}));

test('C10 Dark and compact: both persist through the settings page and a reload; five routes stay clean', { timeout: 90000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/settings');
  await page.wait('document.title === "Settings - Harbor"');
  const light = await luminance(page);
  await page.click('#mode-dark');
  await page.click('#density-compact');
  await page.wait('document.querySelector("#mode-dark")?.getAttribute("aria-pressed") === "true"');
  assert.ok((await luminance(page)) < light && (await luminance(page)) < 100, 'the page background is dark');
  await page.navigate(server.url + '/#/harbor/settings', { exact: false });
  await page.evaluate('location.reload()');
  await page.wait('document.readyState === "complete"');
  await page.wait('document.querySelector("#sign-in") || document.querySelector("h1")');
  assert.ok((await luminance(page)) < 100, 'dark before and after sign-in');
  const session = await apiLogin(server.url, users.morgan);
  const saved = await getApi(server.url, session, 'preferences');
  assert.equal(saved.body.mode, 'dark');
  assert.equal(saved.body.density, 'compact');
  for (const route of ['work', 'customers', 'orders', 'quotations', 'settings']) {
    await page.evaluate(`location.hash = "#/harbor/${route}"`);
    await page.wait(`location.hash === "#/harbor/${route}" && document.querySelector("h1")?.textContent.trim() !== "" && !document.querySelector("[aria-busy=true]")`, route);
  }
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

test('C13 Session ended: after the cookie is cleared the sign-in page shows; the same page and the open draft come back', { timeout: 90000 }, () => withPage(async page => {
  await harborSignIn(page, server.url, users.morgan, '/#/harbor/customers/harbor-customer-beacon');
  await page.wait('document.querySelector("#action-edit-site")');
  await page.click('#action-edit-site');
  await page.wait('document.querySelector("#field-contact")');
  await page.text('#field-contact', 'Kept through sign-in');
  await page.send('Network.enable');
  await page.send('Network.clearBrowserCookies');
  await page.wait('document.querySelector("#sign-in")', 'the sign-in page after the next poll');
  await fillSignIn(page, users.morgan.email, users.morgan.password);
  await page.wait('document.querySelector("#field-contact")');
  assert.equal(await page.evaluate('document.querySelector("#field-contact").value'), 'Kept through sign-in');
  assert.equal(await page.evaluate('location.hash'), '#/harbor/customers/harbor-customer-beacon');
  assert.deepEqual(problems(page, /status of (401|422)/), []);
}));

test('J13 Harbor: real sign-in, keyboard validation, drafts, persistence and responsive portals', { timeout: 120000 }, () => withPage(async page => {
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-in")?.getAttribute("aria-busy") === null');
  await fillSignIn(page, 'morgan@harborsupply.example', 'not-the-password');
  await page.wait('document.body.innerText.includes("email address or the password is not correct")');
  assert.equal(await page.evaluate('document.querySelector("#login-email").value'), 'morgan@harborsupply.example');
  assert.equal(await page.evaluate('document.querySelector("#login-password").value'), '');
  await page.text('#login-password', 'harbor-sales-1');
  await page.click('#sign-in');
  await page.wait('document.body.innerText.includes("Good work starts here, Morgan")');
  await page.click('a', 'Open customer request');
  await page.wait('document.querySelector("#action-quote")');
  await page.click('#action-quote');
  await page.wait('document.querySelector("#field-discount")');
  await page.text('#field-discount', 'invalid raw input');
  await page.click('button', 'Review and submit');
  await page.wait('document.body.innerText.includes("Enter a whole number")');
  assert.equal(await page.evaluate('document.querySelector("#field-discount").value'), 'invalid raw input');
  await page.text('#field-discount', '500');
  await page.click('button', 'Save draft');
  await page.wait('document.body.innerText.includes("Draft saved. The business action has not been submitted.")');
  await page.click('button', 'Cancel editing');
  await page.wait('!document.querySelector("#field-discount")');
  await page.click('#action-quote');
  await page.wait('Array.from(document.querySelectorAll("button")).some(b=>b.textContent.includes("Recover saved draft"))');
  await page.click('button', 'Recover saved draft');
  await page.wait('!Array.from(document.querySelectorAll("button")).some(b=>b.textContent.includes("Recover saved draft"))');
  assert.equal(await page.evaluate('document.querySelector("#field-discount").value'), '500');
  await page.click('button', 'Review and submit');
  await page.wait('document.body.innerText.includes("NOK 228000.00") && document.querySelector("#action-submit")');
  await page.click('#action-submit');
  await page.click('button', 'Review and submit');
  await page.wait('document.body.innerText.includes("Add a site contact")');
  assert.match(await page.evaluate('document.body.innerText'), /location|Location/);
  await page.click('button', 'Cancel editing');
  await page.wait('!document.querySelector("#action-heading")');

  // Keyboard navigation and tab focus remain real browser input.
  await page.click('#action-edit-line');
  await page.key('Tab');
  const focused = await page.evaluate('document.activeElement.tagName');
  assert.notEqual(focused, 'BODY');
  await page.text('#field-quantity', '9');
  await page.click('a', 'Customers');
  await page.wait('document.querySelector("[role=dialog]")');
  await page.key('Escape');
  await page.wait('!document.querySelector("[role=dialog]")');
  assert.equal(await page.evaluate('document.querySelector("#field-quantity").value'), '9');
  await page.click('button', 'Save draft');
  await page.wait('document.body.innerText.includes("Draft saved.")');
  await page.click('button', 'Cancel editing');
  await page.wait('!document.querySelector("#action-heading")');
  await page.click('a', 'Customers');
  await page.wait('location.hash === "#/harbor/customers" && document.querySelector("#records")?.innerText.includes("Beacon Offices")');
  await page.evaluate('new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))');
  await page.click('a[href="#/harbor/customers/harbor-customer-beacon"]');
  await page.wait('document.querySelector("#action-edit-site")');
  await page.click('#action-edit-site');
  await page.click('#field-site');
  await page.key('ArrowDown');
  await page.key('Escape');
  await page.text('#field-contact', 'A new contact draft');
  await page.click('button', 'Norsk');
  assert.equal(await page.evaluate('document.querySelector("#field-contact").value'), 'A new contact draft');
  await page.click('button', 'English');

  fs.mkdirSync(path.join(appDir, 'screenshots'), { recursive: true });
  const screenshot = await page.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: false });
  fs.writeFileSync(path.join(appDir, 'screenshots', 'customer-editor-1024.png'), Buffer.from(screenshot.data, 'base64'));
  await page.click('button', 'Save draft');
  await page.wait('document.body.innerText.includes("Draft saved.")');
  await page.click('button', 'Cancel editing');
  await page.wait('!document.querySelector("#action-heading")');
  await page.click('button', 'Sign out');
  await page.wait('document.querySelector("#sign-in")');
  await fillSignIn(page, 'riley@beaconoffices.example', 'harbor-customer-1');
  await page.wait('document.body.innerText.includes("Riley") && !document.querySelector("#sign-in")');
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
  await page.navigate(server.url + '/#/harbor/orders');
  await page.wait('document.body.innerText.includes("No matching records")');
  assert.equal(await page.evaluate('document.documentElement.scrollWidth <= 390'), true);
  assert.equal(await page.evaluate('Array.from(document.querySelectorAll("nav a")).some(a=>a.textContent.includes("Inventory"))'), false);
  const mobile = await page.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: false });
  fs.writeFileSync(path.join(appDir, 'screenshots', 'customer-portal-390.png'), Buffer.from(mobile.data, 'base64'));
  const unexpected = page.errors.filter(error => !(error.source === 'network' && /status of (401|422)/.test(error.text)));
  assert.equal(unexpected.length, 0, JSON.stringify(unexpected));
}, { waitMs: 12000 }));

test('J14 Harbor: lost acknowledgement reconciliation and retained-focus refresh failure', { timeout: 120000 }, () => withPage(async page => {
  await page.navigate(server.url + '/#/harbor/customers');
  await page.wait('document.querySelector("#sign-in")?.getAttribute("aria-busy") === null');
  await fillSignIn(page, 'morgan@harborsupply.example', 'harbor-sales-1');
  await page.wait('document.querySelector("#records")?.innerText.includes("Beacon Offices")');
  await page.click('button', 'New customer');
  await page.wait('document.querySelector("#field-title")');
  await page.text('#field-title', 'One persisted customer');
  await page.text('#field-email', 'one@example.invalid');
  await page.send('Network.enable');
  await page.send('Network.setExtraHTTPHeaders', { headers: { 'X-Harbor-Fault': 'F03' } });
  await page.click('button', 'Review and submit');
  await page.wait('document.body.innerText.includes("Outcome unknown")');
  assert.equal(await page.evaluate('document.querySelector("#field-title").value'), 'One persisted customer');
  await page.send('Network.setExtraHTTPHeaders', { headers: {} });
  await page.click('button', 'Check command outcome');
  await page.wait('document.querySelector("#action-edit-site") && document.querySelector("h1")?.textContent === "One persisted customer"');
  await page.click('#action-edit-site');
  await page.wait('document.querySelector("#field-contact")');
  await page.text('#field-contact', 'Unsubmitted contact');
  await page.send('Network.emulateNetworkConditions', { offline: true, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });
  await page.wait('document.body.innerText.includes("Old data") || document.body.innerText.includes("Could not update") || document.body.innerText.includes("connection was interrupted")');
  assert.equal(await page.evaluate('document.querySelector("#field-contact").value'), 'Unsubmitted contact');
  assert.equal(await page.evaluate('document.activeElement.id'), 'field-contact');
  await page.send('Network.emulateNetworkConditions', { offline: false, latency: 0, downloadThroughput: -1, uploadThroughput: -1 });
  await page.wait('!document.body.innerText.includes("Old data") && !document.body.innerText.includes("connection was interrupted")');
  assert.equal(await page.evaluate('document.activeElement.id'), 'field-contact');
  assert.equal(await page.evaluate('document.querySelector("#field-contact").value'), 'Unsubmitted contact');
  const missingReferences = await page.evaluate(`Array.from(document.querySelectorAll('[aria-labelledby],[aria-describedby]')).flatMap(element => ['aria-labelledby','aria-describedby'].flatMap(name => (element.getAttribute(name)||'').split(/\\s+/).filter(id=>id&&!document.getElementById(id))))`);
  assert.deepEqual(missingReferences, []);
  assert.equal(await page.evaluate('document.querySelectorAll("h1").length'), 1);
  const session = await apiLogin(server.url, users.morgan);
  const list = await getApi(server.url, session, 'customers?q=One%20persisted%20customer');
  assert.equal(list.body.total, 1);
  const unexpected = page.errors.filter(error => !(error.source === 'network' && /401|ERR_EMPTY_RESPONSE|ERR_INTERNET_DISCONNECTED|ERR_NETWORK_CHANGED|ERR_CONNECTION_CLOSED|ERR_FAILED/.test(error.text)));
  assert.deepEqual(unexpected, []);
}, { waitMs: 12000 }));

test('J15 Harbor: workflow draft uses the public visual builder', { timeout: 60000 }, () => withPage(async page => {
  await page.navigate(server.url + '/#/harbor/workflow-definitions/harbor-W01');
  await page.wait('document.querySelector("#sign-in")?.getAttribute("aria-busy") === null');
  await page.click('#demo-alex-harborsupply\\.example');
  assert.equal(await page.evaluate('document.querySelector("#login-email").value'), 'alex@harborsupply.example');
  await fillSignIn(page, 'alex@harborsupply.example', 'harbor-planner-1');
  await page.wait('document.querySelector("#action-edit")');
  await page.click('#action-edit');
  await page.wait('document.querySelector("#process-builder")');
  assert.equal(await page.evaluate('!!document.querySelector("textarea#field-nodes")'), false);
  assert.match(await page.evaluate('document.querySelector("#process-builder").innerText'), /Input|input/);
  fs.mkdirSync(path.join(appDir, 'screenshots'), { recursive: true });
  const screenshot = await page.send('Page.captureScreenshot', { format: 'png', captureBeyondViewport: false });
  fs.writeFileSync(path.join(appDir, 'screenshots', 'workflow-builder-1024.png'), Buffer.from(screenshot.data, 'base64'));
  const unexpected = page.errors.filter(error => !(error.source === 'network' && /401/.test(error.text)));
  assert.deepEqual(unexpected, []);
}, { waitMs: 12000 }));

test('J16 Harbor: changed permissions remove open content and do not restore an unauthorized editor', { timeout: 90000 }, async () => {
  const own = await startHarbor();
  const page = await browser({ waitMs: 12000 });
  try {
    await page.navigate(own.url + '/#/harbor/customers/harbor-customer-beacon');
    await page.wait('document.querySelector("#sign-in")?.getAttribute("aria-busy") === null');
    await fillSignIn(page, 'morgan@harborsupply.example', 'harbor-sales-1');
    await page.wait('document.querySelector("#action-edit-site")');
    await page.click('#action-edit-site');
    await page.wait('document.querySelector("#field-contact")');
    await page.text('#field-contact', 'Private contact draft');
    const session = await fetch(own.url + '/api/v1/session', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Harbor-Request': '1' }, body: JSON.stringify({ email: 'drew@harborsupply.example', password: 'harbor-admin-1', org: 'harbor' }) });
    const cookie = session.headers.get('set-cookie').split(';')[0];
    const membership = await (await fetch(own.url + '/api/v1/memberships/harbor-membership-morgan', { headers: { cookie } })).json();
    const changed = await fetch(own.url + '/api/v1/memberships/harbor-membership-morgan/commands', {
      method: 'POST', headers: { cookie, 'Content-Type': 'application/json', 'X-Harbor-Request': '1', 'Idempotency-Key': 'browser-narrow-permission' },
      body: JSON.stringify({ id: 'browser-narrow-permission', action: 'change-role', revision: membership.record.revision, fields: { role: 'supplier', scope: 'harbor-supplier-north', reason: 'Change to a scoped external membership' } })
    });
    assert.equal(changed.status, 200, await changed.text());
    await page.wait('document.querySelector("#sign-in")');
    assert.equal(await page.evaluate('document.body.innerText.includes("Beacon Offices")'), false);
    assert.equal(await page.evaluate('!!document.querySelector("#field-contact")'), false);
    await fillSignIn(page, 'morgan@harborsupply.example', 'harbor-sales-1');
    // Deviation from today's text "This record is unavailable": a supplier lacks sales.read, so the
    // address is now No access (H7: a typed address the role may not open shows the permission).
    await page.wait('!document.querySelector("#sign-in") && (document.body.innerText.includes("This record is unavailable") || document.body.innerText.includes("No access"))');
    assert.equal(await page.evaluate('!!document.querySelector("#field-contact")'), false);
    assert.equal(await page.evaluate('document.body.innerText.includes("Beacon Offices")'), false);
    const unexpected = page.errors.filter(error => !(error.source === 'network' && /401|403|404/.test(error.text)));
    assert.deepEqual(unexpected, []);
  } finally { await page.close(); await own.close(); }
});
