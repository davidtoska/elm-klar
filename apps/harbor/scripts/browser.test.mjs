import test from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { appDir, startHarbor } from './server.mjs';

// Types the address and password into the sign-in form and presses the button.
async function signIn(page, email, password) {
  await page.text('#login-email', email);
  await page.text('#login-password', password);
  await page.click('#sign-in');
}

test('Harbor: real sign-in, keyboard validation, drafts, persistence and responsive portals', { timeout: 120000 }, async () => {
  const server = await startHarbor();
  const page = await browser();
  try {
    await page.navigate(server.url + '/');
    await page.wait('document.querySelector("#sign-in")?.getAttribute("aria-busy") === null');
    // A wrong password shows the message and keeps the address.
    await signIn(page, 'morgan@harborsupply.example', 'not-the-password');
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
    await signIn(page, 'riley@beaconoffices.example', 'harbor-customer-1');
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
  } finally { await page.close(); await server.close(); }
});

test('Harbor: lost acknowledgement reconciliation and retained-focus refresh failure', { timeout: 120000 }, async () => {
  const server = await startHarbor();
  const page = await browser();
  try {
    await page.navigate(server.url + '/#/harbor/customers');
    await page.wait('document.querySelector("#sign-in")?.getAttribute("aria-busy") === null');
    await signIn(page, 'morgan@harborsupply.example', 'harbor-sales-1');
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
    const actual = await (await fetch(server.url + '/api/v1/session', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Harbor-Request':'1' }, body: JSON.stringify({ email:'morgan@harborsupply.example',password:'harbor-sales-1',org:'harbor' }) })).headers.get('set-cookie');
    const list = await (await fetch(server.url + '/api/v1/customers?search=One%20persisted%20customer', { headers: { cookie:actual.split(';')[0] } })).json();
    assert.equal(list.total, 1);
    const unexpected = page.errors.filter(error => !(error.source === 'network' && /401|ERR_EMPTY_RESPONSE|ERR_INTERNET_DISCONNECTED|ERR_NETWORK_CHANGED|ERR_CONNECTION_CLOSED|ERR_FAILED/.test(error.text)));
    assert.deepEqual(unexpected, []);
  } finally { await page.close(); await server.close(); }
});

test('Harbor: workflow draft uses the public visual builder', { timeout: 60000 }, async () => {
  const server = await startHarbor();
  const page = await browser();
  try {
    await page.navigate(server.url + '/#/harbor/workflow-definitions/harbor-W01');
    await page.wait('document.querySelector("#sign-in")?.getAttribute("aria-busy") === null');
    await page.click('#demo-alex-harborsupply\\.example');
    assert.equal(await page.evaluate('document.querySelector("#login-email").value'), 'alex@harborsupply.example');
    await signIn(page, 'alex@harborsupply.example', 'harbor-planner-1');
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
  } finally { await page.close(); await server.close(); }
});

test('Harbor: changed permissions remove open content and do not restore an unauthorized editor', { timeout: 60000 }, async () => {
  const server = await startHarbor();
  const page = await browser();
  try {
    await page.navigate(server.url + '/#/harbor/customers/harbor-customer-beacon');
    await page.wait('document.querySelector("#sign-in")?.getAttribute("aria-busy") === null');
    await signIn(page, 'morgan@harborsupply.example', 'harbor-sales-1');
    await page.wait('document.querySelector("#action-edit-site")');
    await page.click('#action-edit-site');
    await page.wait('document.querySelector("#field-contact")');
    await page.text('#field-contact', 'Private contact draft');
    const session = await fetch(server.url + '/api/v1/session', { method: 'POST', headers: { 'Content-Type': 'application/json', 'X-Harbor-Request': '1' }, body: JSON.stringify({ email: 'drew@harborsupply.example', password: 'harbor-admin-1', org: 'harbor' }) });
    const cookie = session.headers.get('set-cookie').split(';')[0];
    const membership = await (await fetch(server.url + '/api/v1/memberships/harbor-membership-morgan', { headers: { cookie } })).json();
    const changed = await fetch(server.url + '/api/v1/memberships/harbor-membership-morgan/commands', {
      method: 'POST', headers: { cookie, 'Content-Type': 'application/json', 'X-Harbor-Request': '1' },
      body: JSON.stringify({ id: 'browser-narrow-permission', action: 'change-role', revision: membership.record.revision, fields: { role: 'supplier', scope: 'harbor-supplier-north', reason: 'Change to a scoped external membership' } })
    });
    assert.equal(changed.status, 200, await changed.text());
    await page.wait('document.querySelector("#sign-in")');
    assert.equal(await page.evaluate('document.body.innerText.includes("Beacon Offices")'), false);
    assert.equal(await page.evaluate('!!document.querySelector("#field-contact")'), false);
    await signIn(page, 'morgan@harborsupply.example', 'harbor-sales-1');
    await page.wait('!document.querySelector("#sign-in") && document.body.innerText.includes("This record is unavailable")');
    assert.equal(await page.evaluate('!!document.querySelector("#field-contact")'), false);
    assert.equal(await page.evaluate('document.body.innerText.includes("Beacon Offices")'), false);
    const unexpected = page.errors.filter(error => !(error.source === 'network' && /401|403|404/.test(error.text)));
    assert.deepEqual(unexpected, []);
  } finally { await page.close(); await server.close(); }
});
