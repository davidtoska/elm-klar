import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startSaas } from './server.mjs';

let app;
let page;

before(async () => {
  app = await startSaas();
  page = await browser({ waitMs: 20000 });
  const pollOnce = page.wait;
  page.wait = async (expression, description = expression) => {
    for (let attempt = 0; ; attempt++) {
      try {
        return await pollOnce(expression, description);
      } catch (error) {
        if (attempt >= 3 || !/^Timed out: |Execution context|Cannot find context|navigated|Target closed/.test(error.message || '')) throw error;
      }
    }
  };
});

after(async () => {
  await page?.close();
  await app?.close();
});

const unexpectedErrors = (allow = /\/(session|invoices\/\d+|approvals\/\d+\/approve)\b/) =>
  page.errors.filter(err => !(allow.test(err.url || '') && /\b(401|403|409|422)\b/.test(err.text || '')));

async function checkPage() {
  return page.evaluate(`(() => {
    const found = [];
    const ids = [...document.querySelectorAll('[id]')].map(e => e.id).filter(id => id !== '');
    for (const id of new Set(ids.filter((id, i) => ids.indexOf(id) !== i))) found.push('duplicate id ' + id);
    for (const e of document.querySelectorAll('[aria-labelledby],[aria-describedby],[aria-controls]')) {
      for (const attribute of ['aria-labelledby', 'aria-describedby', 'aria-controls']) {
        for (const id of (e.getAttribute(attribute) || '').split(/\\s+/).filter(Boolean)) {
          if (!document.getElementById(id)) found.push(attribute + ' points at missing id ' + id);
        }
      }
    }
    for (const e of document.querySelectorAll('button,a[href],input,select,textarea')) {
      if (e.type === 'hidden' || e.closest('[hidden],[aria-hidden="true"]') || e.getClientRects().length === 0) continue;
      const name = e.getAttribute('aria-label') || e.labels?.[0]?.textContent || e.textContent || e.getAttribute('title') ||
        (e.getAttribute('aria-labelledby') || '').split(/\\s+/).map(id => document.getElementById(id)?.textContent || '').join('') || e.getAttribute('placeholder');
      if (!(name || '').trim()) found.push('no accessible name: ' + e.outerHTML.slice(0, 120));
    }
    return found;
  })()`);
}

async function open(url) {
  await page.evaluate('window.__oldSaas = true').catch(() => {});
  await page.send('Page.navigate', { url });
  await page.wait('!window.__oldSaas && document.readyState === "complete"', `page ${url} to load`);
}

async function signInAsDemoUser(sanitizedId, expectedInvoice = 'INV-2026-0001') {
  await open(`${app.url}/`);
  await page.wait('!!document.querySelector("#user-signin-card")', 'user sign-in card');
  await page.wait(`!!document.querySelector(${JSON.stringify('#' + sanitizedId)})`, `demo user ${sanitizedId}`);
  await page.click(`#${sanitizedId}`);
  await page.wait(`!!document.querySelector("#invoices-card") && document.body.innerText.includes(${JSON.stringify(expectedInvoice)})`, 'invoices table loaded');
}

test('1. Workspace: Alice signs in, validates 422, creates invoice, sends via state machine + outbox, resolves 409 conflict', { timeout: 180000 }, async () => {
  await signInAsDemoUser('demo-user-alice-aurora-test');
  assert.deepEqual(await checkPage(), []);

  // Alice sees all 3 Aurora invoices (ScopeAll)
  await page.wait('document.body.innerText.includes("Nordic Freight AS") && document.body.innerText.includes("Vesterålen Timber")', 'Alice sees all 3 Aurora invoices');

  // Empty create submit triggers client/form validation error summary
  await page.click('#new-invoice-btn');
  await page.wait('!!document.querySelector("#save-new-invoice")', 'new invoice modal');
  await page.click('#save-new-invoice');
  await page.wait('document.body.innerText.includes("Customer") && /required|Fill in|Fyll ut/i.test(document.body.innerText)', 'validation message on empty submit');

  // Fill valid invoice and submit
  await page.text('#new-invoice-form-customer', 'Fjord Energy AS');
  await page.text('#new-invoice-form-notes', 'Offshore supply settlement');
  await page.click('#save-new-invoice');
  await page.wait('!document.querySelector("#save-new-invoice")', 'new invoice modal closed');
  await page.wait('document.body.innerText.includes("INV-2026-0004") && document.body.innerText.includes("Fjord Energy AS")', 'INV-2026-0004 created in table');

  // Open detail and trigger state machine draft -> sent (+ Outbox email)
  await page.click('a', 'INV-2026-0004');
  await page.wait('!!document.querySelector("#invoice-send-btn")', 'invoice detail Send button');
  assert.deepEqual(await checkPage(), []);
  await page.click('#invoice-send-btn');
  await page.wait('!document.querySelector("#invoice-send-btn") && !!document.querySelector("#invoice-pay-btn")', 'status transitioned to Sent (Mark paid shown)');

  // Go back to invoices list to verify Outbox holds the queued email
  await page.evaluate('location.hash = "#/invoices"');
  await page.wait('!!document.querySelector("#outbox-card") && document.querySelector("#outbox-card").innerText.includes("INV-2026-0004")', 'Outbox contains INV-2026-0004 email');

  // Re-open detail and simulate an out-of-band concurrent edit to trigger real 409 ConflictResolver
  await page.click('a', 'INV-2026-0004');
  await page.wait('document.querySelector("#edit-invoice-form-customer")?.value === "Fjord Energy AS"', 'edit invoice form hydrated');
  const bumped = await page.evaluate(`fetch('/apps/invoices/api/invoices/4', {
    method: 'PUT',
    headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'oob-conflict-${Date.now()}' },
    body: JSON.stringify({ version: 2, customer: 'Fjord Energy Group AS', notes: 'Updated externally', dueDate: '2027-01-31', total: { amount: 0, currency: 'NOK' } })
  }).then(r => r.status)`);
  assert.equal(bumped, 200, 'out-of-band PUT bumped version to 3');

  // Now submit stale version 2 from Elm form -> 409 triggers ConflictResolver!
  await page.text('#edit-invoice-form-customer', 'Fjord Energy Maritime AS');
  await page.click('#save-edit-invoice');
  await page.wait('!!document.querySelector("#invoice-conflict-card")', '409 ConflictResolver rendered');

  // Use yours / resolve all & apply
  await page.wait('!![...document.querySelectorAll("#invoice-conflict-card button")].find(b => /Use all yours|Use yours/i.test(b.textContent))', 'ConflictResolver resolution controls');
  await page.evaluate('[...document.querySelectorAll("#invoice-conflict-card button")].find(b => /Use all yours/i.test(b.textContent))?.click()');
  await page.wait('!![...document.querySelectorAll("#invoice-conflict-card button")].find(b => /Apply/i.test(b.textContent) && !b.disabled)', 'Apply resolved button enabled');
  await page.evaluate('[...document.querySelectorAll("#invoice-conflict-card button")].find(b => /Apply/i.test(b.textContent))?.click()');
  await page.wait('!document.querySelector("#invoice-conflict-card") && document.body.innerText.includes("Fjord Energy Maritime AS")', 'Conflict resolved and saved');

  // Archive -> Restore lifecycle on detail page
  await page.click('#invoice-archive-btn');
  await page.wait('!!document.querySelector("#invoice-restore-btn") && document.body.innerText.includes("Archived")', 'invoice archived');
  await page.click('#invoice-restore-btn');
  await page.wait('!!document.querySelector("#invoice-archive-btn") && !document.body.innerText.includes("Archived")', 'invoice restored');

  // Scoped CSV export works cleanly
  const csvRes = await page.evaluate(`fetch('/apps/invoices/api/invoices/export').then(async r => ({ status: r.status, type: r.headers.get('content-type') || '', body: await r.text() }))`);
  assert.equal(csvRes.status, 200, 'invoices CSV export returns 200');
  assert.match(csvRes.type, /text\/csv/, 'invoices CSV content type');
  assert.match(csvRes.body, /INV-2026-0001/, 'invoices CSV includes Aurora invoices');
  assert.deepEqual(unexpectedErrors(), []);
});

test('2. Multi-tenant switching & physical DB isolation between Aurora and Bergen', { timeout: 120000 }, async () => {
  await page.evaluate('location.hash = "#/invoices"');
  await page.wait('!!document.querySelector("#switch-tenant-bergen")', 'Bergen tenant switch button');
  await page.click('#switch-tenant-bergen');
  await page.wait('document.body.innerText.includes("Vestland Shipping AS") && !document.body.innerText.includes("Fjord Energy")', 'switched to Bergen DB with isolated invoices');
  await page.click('#switch-tenant-aurora');
  await page.wait('document.body.innerText.includes("Fjord Energy Maritime AS") && !document.body.innerText.includes("Vestland Shipping AS")', 'switched back to Aurora DB');
  assert.deepEqual(unexpectedErrors(), []);
});

test('3. Level-3 Scope isolation (ScopeOwn) and hidden Tenant Admin nav for Bob', { timeout: 120000 }, async () => {
  await page.click('#user-signout-btn');
  await page.wait('!!document.querySelector("#user-signin-card")', 'signed out to sign-in card');
  await signInAsDemoUser('demo-user-bob-aurora-test', 'INV-2026-0003');
  await page.wait('document.body.innerText.includes("Vesterålen Timber")', 'Bob sees his own invoice');
  assert.equal(await page.evaluate('document.body.innerText.includes("Nordic Freight AS")'), false, 'Bob must NOT see Alice invoice');
  assert.equal(await page.evaluate('!!document.querySelector(\'a[href="#/account/users"]\')'), false, 'Bob must NOT see Tenant Admin nav');
  assert.deepEqual(unexpectedErrors(), []);
});

test('4. My Account (/account-api/me/*) and Tenant Admin (/account-api/*) workflows for Alice', { timeout: 180000 }, async () => {
  await page.click('#user-signout-btn');
  await page.wait('!!document.querySelector("#user-signin-card")', 'signed out');
  await signInAsDemoUser('demo-user-alice-aurora-test');

  // My Account: TOTP setup card + create & revoke API key
  await page.evaluate('location.hash = "#/me"');
  await page.wait('!!document.querySelector("#me-api-keys-card") && !!document.querySelector("#me-sessions-card") && !!document.querySelector("#setup-user-totp-btn")', 'My Account page loaded');
  await page.click('#setup-user-totp-btn');
  await page.wait('!!document.querySelector("#confirm-me-totp-btn") && /TOTP secret/i.test(document.querySelector("#me-profile-card").innerText)', 'User TOTP secret revealed');
  assert.deepEqual(await checkPage(), []);
  await page.evaluate('[...document.querySelectorAll("#me-profile-card button")].find(b => b.textContent.trim() === "Cancel")?.click()');
  await page.wait('!!document.querySelector("#setup-user-totp-btn")', 'User TOTP setup cancelled cleanly');
  await page.click('#new-me-apikey-btn');
  await page.wait('!!document.querySelector("#apikey-name-input")', 'New API key modal');
  await page.text('#apikey-name-input', 'CI Deploy Key');
  await page.text('#apikey-scopes-input', 'invoice.read');
  await page.click('#save-apikey-btn');
  await page.wait('!!document.querySelector("#created-api-key-card") && document.querySelector("#me-api-keys-card").innerText.includes("CI Deploy Key")', 'API key created and secret displayed');
  await page.evaluate('[...document.querySelectorAll("#me-api-keys-card button")].find(b => b.textContent.trim() === "Revoke")?.click()');
  await page.wait('document.querySelector("#me-api-keys-card").innerText.includes("Revoked")', 'API key revoked');

  // Tenant Admin: Users & Invitations
  await page.evaluate('location.hash = "#/account/users"');
  await page.wait('!!document.querySelector("#tenant-users-card") && document.body.innerText.includes("bob@aurora.test")', 'Tenant Users page');
  assert.deepEqual(await checkPage(), []);
  await page.click('#invite-user-btn');
  await page.wait('!!document.querySelector("#invite-email-input")', 'Invite user modal');
  await page.text('#invite-email-input', 'newmember@aurora.test');
  await page.click('#send-invite-btn');
  await page.wait('!document.querySelector("#invite-email-input") && document.body.innerText.includes("newmember@aurora.test")', 'Invitation confirmation toast');

  // Tenant Admin: Security Policy & Plan
  await page.evaluate('location.hash = "#/account/security"');
  await page.wait('!!document.querySelector("#tenant-plan-card") && document.body.innerText.includes("Pro")', 'Plan & Security Policy page');
  assert.deepEqual(await checkPage(), []);
  await page.text('#policy-ttl-input', '240');
  await page.click('#save-policy-btn');
  await page.wait('document.body.innerText.includes("Security policy saved")', 'Security policy saved');

  // Tenant Admin: Support Consent -> Approve seeded pending request
  await page.evaluate('location.hash = "#/account/support"');
  await page.wait('!!document.querySelector("#approve-support-1")', 'Support Consent pending request');
  assert.deepEqual(await checkPage(), []);
  await page.click('#approve-support-1');
  await page.wait('!document.querySelector("#approve-support-1") && document.querySelector("#tenant-support-card").innerText.includes("Approved")', 'Support request approved');

  // Tenant Admin: Audit & Access Overview
  await page.evaluate('location.hash = "#/account/audit"');
  await page.wait('!!document.querySelector("#tenant-audit-card") && document.body.innerText.includes("tenant.security_policy_update")', 'Tenant audit log & access overview');
  assert.deepEqual(await checkPage(), []);
  assert.deepEqual(unexpectedErrors(), []);
});

test('5. Platform Owner Console: separate auth, TOTP 2FA, tenant create, DB export list, and two-person delete approval', { timeout: 240000 }, async () => {
  await page.evaluate('location.hash = "#/platform"');
  await page.wait('!!document.querySelector("#staff-signin-card")', 'Platform staff sign-in gate');
  assert.deepEqual(await checkPage(), []);

  // Sign in as owner@klar.platform + enter real TOTP in Klar.PinInput
  await page.click('#demo-staff-owner-klar-platform');
  await page.click('#staff-signin-btn');
  await page.wait('!!document.querySelector("#staff-totp-card") && !!document.querySelector("#staff-totp-pin")', 'Staff TOTP 2FA challenge');
  const demo1 = await page.evaluate(`fetch('/api/demo-info').then(r => r.json())`);
  const ownerCode = demo1.staff.find(s => s.email === 'owner@klar.platform').code;
  await page.click('#staff-totp-pin');
  await page.send('Input.insertText', { text: ownerCode });
  await page.wait('!document.querySelector("#confirm-staff-totp-btn").disabled', 'TOTP Confirm button enabled after 6 digits');
  await page.click('#confirm-staff-totp-btn');
  await page.wait('!!document.querySelector("#platform-overview-card") && document.body.innerText.includes("Active tenants")', 'Platform Overview KPIs loaded');
  assert.deepEqual(await checkPage(), []);

  // Create new tenant gamma-co
  await page.evaluate('location.hash = "#/platform/tenants"');
  await page.wait('!!document.querySelector("#new-tenant-btn")', 'Platform Tenants page');
  await page.click('#new-tenant-btn');
  await page.wait('!!document.querySelector("#tenant-slug-input")', 'Create Tenant modal');
  await page.text('#tenant-slug-input', 'gamma-co');
  await page.text('#tenant-name-input', 'Gamma Nordic AS');
  await page.click('#save-tenant-btn');
  await page.wait('!document.querySelector("#tenant-slug-input") && document.querySelector("#platform-tenants-card").innerText.includes("Gamma Nordic AS")', 'gamma-co created');

  // Check Per-Tenant Databases view
  await page.evaluate('location.hash = "#/platform/databases"');
  await page.wait('!!document.querySelector("#platform-databases-card") && document.body.innerText.includes("Export SQLite")', 'Per-tenant databases listed');
  assert.deepEqual(await checkPage(), []);

  // Support Tenant Inspect (as Ingrid Holm, matching the support request approved by Alice in Test 4)
  await page.evaluate('location.hash = "#/platform/staff"');
  await page.wait('!!document.querySelector("#inspect-support-1")', 'Inspect button rendered for Ingrid Holm-consented support request');
  await page.click('#inspect-support-1');
  await page.wait('!!document.querySelector("#support-inspect-card") && document.querySelector("#support-inspect-card").innerText.includes("Aurora Logistics AS")', 'Support inspect card displays consented tenant');

  // Close gamma-co first, then request deletion (two-person approval required)
  await page.evaluate('location.hash = "#/platform/tenants"');
  await page.wait('!!document.querySelector("#close-tenant-gamma-co")', 'Close button for gamma-co');
  await page.click('#close-tenant-gamma-co');
  await page.wait('!!document.querySelector("#delete-tenant-gamma-co")', 'Delete button for closed gamma-co');
  await page.click('#delete-tenant-gamma-co');
  await page.wait('!!document.querySelector("#delete-reason-input")', 'Delete tenant reason modal');
  await page.text('#delete-reason-input', 'Closing test tenant');
  await page.click('#confirm-delete-tenant-btn');
  await page.wait('!document.querySelector("#delete-reason-input")', 'Delete request submitted');

  // Attempt self-approval -> server refuses (403) and alert is shown!
  await page.evaluate('location.hash = "#/platform/approvals"');
  await page.wait('!!document.querySelector("[id^=approve-item-]")', 'Pending approval in Approvals list');
  await page.click('[id^="approve-item-"]');
  await page.wait('/second|self|own|forbidden|approve/i.test(document.querySelector("[role=alert]")?.textContent || "")', 'Self-approval rejected by server');

  // Sign out as Ingrid Holm and sign in as second owner Henrik Dal (ops@klar.platform) + TOTP
  await page.click('#staff-signout-btn');
  await page.wait('!!document.querySelector("#staff-signin-card")', 'Staff signed out');
  await page.click('#demo-staff-ops-klar-platform');
  await page.click('#staff-signin-btn');
  await page.wait('!!document.querySelector("#staff-totp-pin")', 'Second owner TOTP challenge');
  const demo2 = await page.evaluate(`fetch('/api/demo-info').then(r => r.json())`);
  const opsCode = demo2.staff.find(s => s.email === 'ops@klar.platform').code;
  await page.click('#staff-totp-pin');
  await page.send('Input.insertText', { text: opsCode });
  await page.wait('!document.querySelector("#confirm-staff-totp-btn").disabled', 'Second owner TOTP Confirm button enabled');
  await page.click('#confirm-staff-totp-btn');
  await page.wait('!!document.querySelector("#staff-signout-btn") && document.body.innerText.includes("Henrik Dal")', 'Second owner verified');

  // Approve deletion -> gamma-co becomes Deleted!
  await page.evaluate('location.hash = "#/platform/approvals"');
  await page.wait('!!document.querySelector("[id^=approve-item-]")', 'Pending approval visible to second owner');
  await page.click('[id^="approve-item-"]');
  await page.wait('!document.querySelector("[id^=approve-item-]") && /Approved|Executed/i.test(document.querySelector("#platform-approvals-card")?.innerText || "")', 'Two-person approval succeeded');

  await page.evaluate('location.hash = "#/platform/tenants"');
  await page.wait('!!document.querySelector("#platform-tenants-card")?.innerText?.includes("Deleted")', 'gamma-co transitioned to Deleted');

  await page.evaluate('location.hash = "#/platform/audit"');
  await page.wait('!!document.querySelector("#platform-audit-card") && document.body.innerText.includes("tenant.delete")', 'Platform audit log records executed dual-approved deletion');

  // Toggle feature flag and back on Plans & Flags page
  await page.evaluate('location.hash = "#/platform/plans"');
  await page.wait('!!document.querySelector("#toggle-flag-invoices-auto_reminders")', 'Feature flag toggle button rendered');
  const beforeFlagLabel = await page.evaluate('document.querySelector("#toggle-flag-invoices-auto_reminders").textContent.trim()');
  await page.click('#toggle-flag-invoices-auto_reminders');
  await page.wait(`document.querySelector("#toggle-flag-invoices-auto_reminders")?.textContent.trim() !== ${JSON.stringify(beforeFlagLabel)}`, 'Feature flag state toggled');
  await page.click('#toggle-flag-invoices-auto_reminders');
  await page.wait(`document.querySelector("#toggle-flag-invoices-auto_reminders")?.textContent.trim() === ${JSON.stringify(beforeFlagLabel)}`, 'Feature flag restored');
  assert.deepEqual(await checkPage(), []);
  assert.deepEqual(unexpectedErrors(), []);
});

test('6. Responsive layout at 1024px desktop and 390px phone with zero horizontal overflow', { timeout: 120000 }, async () => {
  try {
    for (const vp of [
      { width: 1024, height: 768, mobile: false },
      { width: 390, height: 844, mobile: true },
    ]) {
      await page.setViewport(vp.width, vp.height, { mobile: vp.mobile });

      await page.evaluate('location.hash = "#/invoices"');
      await page.wait('!!document.querySelector("#invoices-card")', `workspace loaded at ${vp.width}px`);
      const wsMetrics = await page.evaluate(`({
        docScroll: document.documentElement.scrollWidth,
        winInner: window.innerWidth,
        barScroll: document.querySelector('.klar-app-shell__bar')?.scrollWidth || 0,
        barClient: document.querySelector('.klar-app-shell__bar')?.clientWidth || 0
      })`);
      assert.ok(wsMetrics.docScroll <= wsMetrics.winInner, `workspace ${vp.width}px doc overflow: ${JSON.stringify(wsMetrics)}`);
      assert.ok(wsMetrics.barScroll <= wsMetrics.barClient + 2, `workspace ${vp.width}px bar overflow: ${JSON.stringify(wsMetrics)}`);
      assert.deepEqual(await checkPage(), []);

      await page.evaluate('location.hash = "#/platform/tenants"');
      await page.wait('!!document.querySelector("#platform-tenants-card")', `platform loaded at ${vp.width}px`);
      const plMetrics = await page.evaluate(`({
        docScroll: document.documentElement.scrollWidth,
        winInner: window.innerWidth,
        barScroll: document.querySelector('.klar-app-shell__bar')?.scrollWidth || 0,
        barClient: document.querySelector('.klar-app-shell__bar')?.clientWidth || 0
      })`);
      assert.ok(plMetrics.docScroll <= plMetrics.winInner, `platform ${vp.width}px doc overflow: ${JSON.stringify(plMetrics)}`);
      assert.ok(plMetrics.barScroll <= plMetrics.barClient + 2, `platform ${vp.width}px bar overflow: ${JSON.stringify(plMetrics)}`);
      assert.deepEqual(await checkPage(), []);
    }
    assert.deepEqual(unexpectedErrors(), []);
  } finally {
    await page.resetViewport().catch(() => {});
  }
});
