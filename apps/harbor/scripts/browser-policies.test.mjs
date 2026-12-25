import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// The approval policies and the outbox (H32): J22 from the editor to the two decisions, the
// refusals and the order of the steps, the page for a reader, and the limits of the matching.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

const taylor = { email: 'taylor@harborsupply.example', password: 'harbor-manager-1', name: 'Taylor' };
const lin = { email: 'lin@harborsupply.example', password: 'harbor-procurement-1', name: 'Lin' };
const allowed = /status of (401|409|422)/;
const ok = r => { assert.equal(r.status, 200, JSON.stringify(r.body)); return r.body; };
const rules = async session => (await getApi(server.url, session, 'policies/rules')).body.items;
const quotation = async (session, id) => (await getApi(server.url, session, `quotations/${id}`)).body;

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

async function choose(page, id, text) {
  await page.click(id);
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.innerText.includes(${JSON.stringify(text)}))`, `the choice ${text}`);
  await page.evaluate(`[...document.querySelectorAll('[role=option]')].find(o => o.innerText.includes(${JSON.stringify(text)})).id = 'choice-under-test'`);
  await page.click('#choice-under-test');
}

async function fill(page, id, text) {
  await page.click(id);
  await page.evaluate(`document.querySelector(${JSON.stringify(id)}).select()`);
  await page.send('Input.insertText', { text });
  await page.key('Tab');
}

async function until(read, good, what) {
  let last;
  for (let i = 0; i < 60; i++) {
    last = await read();
    if (good(last)) return last;
    await new Promise(r => setTimeout(r, 250));
  }
  assert.fail(`${what}: ${JSON.stringify(last).slice(0, 600)}`);
}

async function decide(page, reason) {
  await page.wait('!!document.querySelector("#action-approve")', 'the approve button');
  await page.click('#action-approve');
  await page.text('#field-reason', reason);
  await page.click('button', 'Review and submit');
  await page.wait('!document.querySelector("#command-form")', 'the form closed');
}

test('J22 Drew writes "discount over 20 % needs the manager" and sees the count; a 25 % quotation gets two steps; Noor leaves it in review, Taylor approves it', { timeout: 240000 }, async () => {
  const drew = await apiLogin(server.url, users.drew);
  const morgan = await apiLogin(server.url, users.morgan);
  await withPage(async page => {
    await harborSignIn(page, server.url, users.drew, '/#/harbor/policies');
    // The seeded manager step is turned off, so the new policy is what adds the second step.
    await page.click('#policy-on-harbor-policy-quotation-manager');
    await until(() => rules(drew), all => all.find(p => p.id === 'harbor-policy-quotation-manager').enabled === false, 'turned off');
    // The policy that gives every quotation a step stays on: the server says why, and the switch goes back.
    await page.click('#policy-on-harbor-policy-quotation-commercial');
    await see(page, 'The policy was not changed');
    await page.wait('document.querySelector("#policy-on-harbor-policy-quotation-commercial").checked || document.querySelector("#policy-on-harbor-policy-quotation-commercial").getAttribute("aria-checked") === "true"', 'still on');

    await page.click('#policy-new');
    await page.wait('!!document.querySelector("#policy-title")', 'the dialog');
    // Saving at once names what is missing.
    await page.click('#policy-rule-n0-add-rule');
    await page.wait('!!document.querySelector("#policy-rule-n1-field")', 'a condition');
    await page.click('#policy-save');
    await see(page, 'Give the policy a name.');
    await see(page, 'Choose a role.');
    await see(page, 'Complete the marked conditions.');
    await page.text('#policy-title', 'Discount over 20 %: manager');
    await choose(page, '#policy-role', 'Operations manager');
    await choose(page, '#policy-rule-n1-field', 'Highest line discount');
    // Only operators the server knows are offered.
    await page.click('#policy-rule-n1-op');
    await page.wait('document.querySelectorAll("[role=option]").length > 0', 'the operators');
    assert.equal(await page.evaluate('document.querySelectorAll("[role=option]").length'), 8);
    await page.key('Escape');
    await choose(page, '#policy-rule-n1-op', '>');
    await fill(page, '#policy-rule-n1-v0', '20');
    const count = ok(await getApi(server.url, drew, 'policies/count?target=quotation&rule=' + encodeURIComponent('{"type":"group","combinator":"all","not":false,"children":[{"type":"condition","field":"discount","operator":"gt","values":["20"]}]}')));
    await page.wait(`document.querySelector('[role=dialog]').innerText.replace(/\\s+/g, ' ').includes('${count.matched} of ${count.total} matches')`, `the count ${count.matched} of ${count.total}`);
    await page.click('#policy-save');
    await page.wait('!document.querySelector("#policy-title")', 'the dialog closed');
    await see(page, 'Highest line discount in % > 20');
    assert.deepEqual(problems(page, allowed), []);
  });
  const added = (await rules(drew)).find(p => p.title === 'Discount over 20 %: manager');
  assert.equal(added.role, 'manager');
  assert.equal(added.enabled, true);

  ok(await command(server.url, morgan, 'customers', 'harbor-customer-beacon', 'edit-site', { site: 'site-12', contact: 'Ada, facilities', access: 'Weekdays 09:00–16:00' }));
  const id = ok(await command(server.url, morgan, 'requests', 'harbor-request-beacon', 'quote', { discount: '2500' })).record;
  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, `/#/harbor/quotations/${id}`);
    await page.wait('/Discount over 20 %: manager/.test(document.querySelector("#quotation-approval")?.innerText || "")', 'the new step');
    const view = (await quotation(morgan, id)).view.approval;
    assert.deepEqual(view.steps.map(s => s.role), ['commercial', 'manager']);
    await page.click('#action-submit');
    await page.wait('!!document.querySelector("#command-form")', 'the submit form');
    await page.click('button', 'Review and submit');
    await page.wait('!document.querySelector("#command-form")', 'the form closed');
  });
  await withPage(async page => {
    await harborSignIn(page, server.url, users.noor, `/#/harbor/quotations/${id}`);
    await decide(page, 'Price and sites are checked.');
    const after = await until(() => quotation(morgan, id), q => q.view.approval.steps[0].state === 'approved' || q.record.status !== 'in review', 'the first step');
    assert.equal(after.record.status, 'in review');
  });
  await withPage(async page => {
    await harborSignIn(page, server.url, taylor, `/#/harbor/quotations/${id}`);
    await decide(page, 'The discount is worth it.');
    await until(() => quotation(morgan, id), q => q.record.status === 'approved', 'approved');
    assert.deepEqual(problems(page, allowed), []);
  });
});

test('The order of the steps is moved with a button; Taylor reads the policies without a control; Morgan has no such page', { timeout: 150000 }, async () => {
  const drew = await apiLogin(server.url, users.drew);
  const purchases = async () => (await rules(drew)).filter(p => p.target === 'purchase').map(p => p.id);
  const first = await purchases();
  await withPage(async page => {
    await harborSignIn(page, server.url, users.drew, '/#/harbor/policies');
    await page.wait(`!!document.querySelector('#policy-edit-${first[1]}')`, 'the second policy');
    await page.evaluate(`(() => { let row = document.querySelector('#policy-edit-${first[1]}'); while (!row.querySelector('button[aria-label*="up" i]')) row = row.parentElement; row.querySelector('button[aria-label*="up" i]').dataset.test = 'up'; })()`);
    await page.click('[data-test=up]');
    await until(purchases, ids => ids[0] === first[1] && ids[1] === first[0], 'moved');
    await see(page, 'The policy is saved.');
    assert.match(await page.evaluate('document.activeElement.getAttribute("aria-label") ?? ""'), / up$/, 'harbor-r-6: the focus stays on the button');
    assert.deepEqual(problems(page, allowed), []);
  });
  await withPage(async page => {
    await harborSignIn(page, server.url, taylor, '/#/harbor/policies');
    await see(page, 'Which documents need whose approval');
    await see(page, 'Purchase total over NOK 250 000: finance');
    assert.equal(await page.evaluate('document.querySelectorAll("#policy-new, [id^=policy-edit-], [id^=policy-on-]").length'), 0);
    await page.click('button', 'Norsk');
    await see(page, 'Godkjenningsregler');
    await see(page, 'Nettosum i NOK');
    assert.deepEqual(problems(page, allowed), []);
  });
  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, '/#/harbor/policies');
    await page.wait('!!document.querySelector("h1, h2")', 'a page');
    assert.equal(await page.evaluate('document.querySelectorAll("[id^=policy-]").length'), 0);
    assert.equal(await page.evaluate('document.body.innerText.includes("Approval policies")'), false);
  });
});

test('A placed purchase is a message in the outbox with its content; the limits are checked, saved and refused when old', { timeout: 200000 }, async () => {
  const drew = await apiLogin(server.url, users.drew);
  const buyer = await apiLogin(server.url, lin);
  const manager = await apiLogin(server.url, taylor);
  const priya = await apiLogin(server.url, { email: 'priya@harborsupply.example', password: 'harbor-finance-1', name: 'Priya' });
  const waiting = ok(await getApi(server.url, manager, 'purchases?pageSize=100')).items.filter(p => ['draft', 'awaiting approval', 'approved'].includes(p.status));
  let placed;
  for (const p of waiting) {
    await command(server.url, buyer, 'purchases', p.id, 'submit');
    // The case above put the finance step first, so the order of the two is tried both ways.
    for (const who of [priya, manager, priya]) await command(server.url, who, 'purchases', p.id, 'approve', { reason: 'Within the plan and the budget.' });
    if ((await command(server.url, buyer, 'purchases', p.id, 'place')).status === 200) { placed = p; break; }
  }
  assert.ok(placed, `one of ${waiting.length} purchases was placed`);
  await withPage(async page => {
    await harborSignIn(page, server.url, users.drew, '/#/harbor/outbox');
    await page.wait('document.querySelectorAll("tbody tr td:nth-child(1)").length === 1', 'the message');
    await page.click('label', 'Failed');
    await see(page, 'No messages here');
    await page.click('#outbox-clear');
    await page.wait('document.querySelectorAll("tbody tr td:nth-child(1)").length === 1 && !document.querySelector("main [aria-busy=true]")', 'the message again');
    await page.click('tbody tr td:nth-child(1)');
    await page.wait('!!document.querySelector("#outbox-content")', 'the content');
    const message = await page.evaluate('document.querySelector("[role=dialog]").innerText');
    assert.match(message, /Queued[\s\S]*Purchase\s+PO-\d+ · [\s\S]*Total\s+[A-Z]{3} [\d,]+\.\d\d/, 'named fields, with the amount in money');
    assert.doesNotMatch(message, /[{}"]|purchases_|harbor-/, 'no ids and no JSON');
    await page.key('Escape');
    await page.wait('!document.querySelector("#outbox-content")', 'the drawer closed');

    // Outside the bounds: marked at the field, and nothing is sent.
    await fill(page, '#limit-amount', '20000');
    await page.click('#limits-save');
    await page.wait('document.querySelector("#limit-amount").getAttribute("aria-invalid") === "true"', 'the error at the amount');
    await new Promise(r => setTimeout(r, 400));
    assert.equal(ok(await getApi(server.url, drew, 'settings/matching')).amountMinor, 50000);
    await fill(page, '#limit-percent', '3.5');
    await fill(page, '#limit-amount', '750');
    await page.click('#limits-save');
    const saved = await until(async () => (await getApi(server.url, drew, 'settings/matching')).body, s => s.amountMinor === 75000, 'saved');
    assert.equal(saved.pricePercentBp, 350);
    await see(page, 'The limits are saved.');

    // Another session changes them: the old revision is refused, and the next try goes through.
    const put = await fetch(`${server.url}/api/v1/scope/${drew.org}/${drew.actor}/settings/matching`, {
      method: 'PUT',
      headers: { cookie: drew.cookie, 'Content-Type': 'application/json', 'X-Harbor-Request': '1', 'Idempotency-Key': 'limits-under-test-1' },
      body: JSON.stringify({ pricePercentBp: 200, amountMinor: 60000, freightMinor: 150000, revision: saved.revision }),
    });
    assert.equal(put.status, 200, await put.text());
    await fill(page, '#limit-amount', '800');
    await page.click('#limits-save');
    await see(page, 'Someone else changed the limits.');
    assert.equal(ok(await getApi(server.url, drew, 'settings/matching')).amountMinor, 60000);
    await page.click('#limits-save');
    await until(async () => (await getApi(server.url, drew, 'settings/matching')).body, s => s.amountMinor === 80000, 'saved after the second try');
    assert.deepEqual(problems(page, allowed), []);
  });
});
