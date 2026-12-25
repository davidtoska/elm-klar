import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// Approval steps, revisions and lost reasons (H14): J1 up to "sent" with the API as the judge,
// C7 on "Request review", the panel with the names of the people who can decide, and the
// disabled Approve with its reason.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

const taylor = { email: 'taylor@harborsupply.example', password: 'harbor-manager-1', name: 'Taylor' };
const ok = r => { assert.equal(r.status, 200, JSON.stringify(r.body)); return r.body; };
const quotation = async (session, id) => (await getApi(server.url, session, `quotations/${id}`)).body;

async function createQuotation(session, customer) {
  const key = `browser-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
  const response = await fetch(`${server.url}/api/v1/scope/${session.org}/${session.actor}/quotations`, {
    method: 'POST',
    headers: { cookie: session.cookie, 'Content-Type': 'application/json', 'X-Harbor-Request': '1', 'Idempotency-Key': key },
    body: JSON.stringify({ id: key, action: 'create', revision: 0, fields: { customer } }),
  });
  return ok({ status: response.status, body: await response.json() }).record;
}

// Presses "Review and submit" of the open action form and waits for the form to close.
async function submitForm(page) {
  await page.click('button', 'Review and submit');
  await page.wait('!document.querySelector("#command-form")', 'the form closed');
}

test('J1 Quote to sent: Morgan requests review (two fast presses send one), Taylor cannot approve, Noor approves, Morgan sends; the API holds each state', { timeout: 150000 }, async () => {
  const morgan = await apiLogin(server.url, users.morgan);
  const noor = await apiLogin(server.url, users.noor);
  ok(await command(server.url, morgan, 'customers', 'harbor-customer-beacon', 'edit-site', { site: 'site-12', contact: 'Ada, facilities', access: 'Weekdays 09:00–16:00' }));
  const id = ok(await command(server.url, morgan, 'requests', 'harbor-request-beacon', 'quote', { discount: '500' })).record;
  const draft = await quotation(morgan, id);

  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, `/#/harbor/quotations/${id}`);
    await page.wait('!!document.querySelector("#quotation-approval")', 'the approval panel');
    const panel = () => page.evaluate('document.querySelector("#quotation-approval").innerText');
    assert.match(await panel(), /Noor/);
    assert.doesNotMatch(await panel(), /Taylor/, '5 % discount: no manager step');
    // C7 on "Request review": two fast presses send one submit.
    await page.click('#action-submit');
    await page.wait('!!document.querySelector("#command-form")', 'the submit form');
    await page.evaluate('(() => { const b = [...document.querySelectorAll("button")].find(x => x.textContent.includes("Review and submit")); b.click(); b.click(); })()');
    await page.wait('!document.querySelector("#command-form")', 'the form closed');
    await page.wait('document.body.innerText.includes("in review")', 'in review');
    await new Promise(r => setTimeout(r, 500));
    const reviewed = await quotation(morgan, id);
    assert.equal(reviewed.record.status, 'in review');
    assert.equal(reviewed.record.revision, draft.record.revision + 1, 'one submit');
    assert.equal(reviewed.view.approval.steps.length, 1);
    assert.deepEqual(reviewed.view.approval.steps[0].seats.map(s => s.name), ['Noor']);
    assert.deepEqual(problems(page, /status of (401|422)/), []);
  });

  // Taylor holds the approve action but is no seat of the current step: disabled, with the reason.
  await withPage(async page => {
    await harborSignIn(page, server.url, taylor, `/#/harbor/quotations/${id}`);
    await page.wait('!!document.querySelector("#action-approve")', 'the approve button');
    assert.equal(await page.evaluate('document.querySelector("#action-approve").getAttribute("aria-disabled")'), 'true');
    assert.match(await page.evaluate('document.getElementById(document.querySelector("#action-approve").getAttribute("aria-describedby")).textContent'), /Only Noor can decide/);
  });

  await withPage(async page => {
    await harborSignIn(page, server.url, users.noor, `/#/harbor/quotations/${id}`);
    await page.wait('!!document.querySelector("#action-approve")', 'the approve button');
    assert.notEqual(await page.evaluate('document.querySelector("#action-approve").getAttribute("aria-disabled")'), 'true');
    await page.click('#action-approve');
    await page.text('#field-reason', 'Reviewed all twelve sites and exact price.');
    await submitForm(page);
    const approved = await untilStatus(noor, id, 'approved');
    assert.equal(approved.record.data.approvedBy, 'noor');
    assert.equal(approved.view.approval.state, 'approved');
    assert.deepEqual(problems(page, /status of (401|422)/), []);
  });

  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, `/#/harbor/quotations/${id}`);
    await page.wait('!!document.querySelector("#action-send")', 'the send button');
    await page.click('#action-send');
    await submitForm(page);
    const sent = await untilStatus(morgan, id, 'sent');
    assert.equal(sent.record.status, 'sent');
    // The Revisions tab lists who wrote each stored revision and shows the fields that changed.
    await page.click('[role=tab]', 'Revisions');
    await page.wait('document.querySelectorAll("[id^=revision-]").length >= 3', 'the stored revisions');
    await see(page, 'Changes from revision');
    const list = ok(await getApi(server.url, morgan, `quotations/${id}/revisions`));
    assert.ok(list.items.length >= 3);
    assert.equal(list.items[list.items.length - 1].status, 'sent');
    assert.match(await page.evaluate('document.body.innerText'), /sent/);
    assert.deepEqual(problems(page, /status of (401|422)/), []);
  });
});

async function untilStatus(session, id, status) {
  let last;
  for (let i = 0; i < 40; i++) {
    last = await quotation(session, id);
    if (last.record.status === status) return last;
    await new Promise(r => setTimeout(r, 250));
  }
  return last;
}

test('A 20 % discount quotation shows two steps with the names of the people who can decide', { timeout: 120000 }, async () => {
  const morgan = await apiLogin(server.url, users.morgan);
  const id = await createQuotation(morgan, 'harbor-customer-beacon');
  ok(await command(server.url, morgan, 'quotations', id, 'set-lines', { lines: JSON.stringify([{ id: 'new-1', product: 'harbor-product-dock', site: 'site-01', quantity: 10, discount: 2000 }]) }));
  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, `/#/harbor/quotations/${id}`);
    await page.wait('!!document.querySelector("#quotation-approval")', 'the approval panel');
    await page.wait('/Noor/.test(document.querySelector("#quotation-approval").innerText) && /Taylor/.test(document.querySelector("#quotation-approval").innerText)', 'both names');
    const view = (await quotation(morgan, id)).view.approval;
    assert.equal(view.state, 'preview');
    assert.deepEqual(view.steps.map(s => s.role), ['commercial', 'manager']);
    assert.deepEqual(problems(page, /status of (401|422)/), []);
  });
});

// harbor-1-4.
test('A returned quotation says who sent it back and why, and Morgan is told', { timeout: 120000 }, async () => {
  const morgan = await apiLogin(server.url, users.morgan), noor = await apiLogin(server.url, users.noor);
  const id = await createQuotation(morgan, 'harbor-customer-beacon');
  ok(await command(server.url, morgan, 'quotations', id, 'set-lines', { lines: JSON.stringify([{ id: 'new-1', product: 'harbor-product-dock', site: 'site-01', quantity: 10, discount: 500 }]) }));
  ok(await command(server.url, morgan, 'quotations', id, 'submit', { reason: 'Please look.' }));
  ok(await command(server.url, noor, 'quotations', id, 'reject', { reasonCode: 'price', reason: 'The dock is under last year\'s price.' }));
  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, `/#/harbor/quotations/${id}`);
    await page.wait('/Noor[^]*under last year/.test(document.querySelector("#returned")?.innerText || "")', 'who and why');
    assert.doesNotMatch(await page.evaluate('document.querySelector("#quotation-approval")?.innerText || ""'), /In progress|Pending/, 'nothing waits for Noor');
    await page.evaluate('location.hash = "#/harbor/notifications"');
    await see(page, 'under last year');
    assert.deepEqual(problems(page, /status of (401|422)/), []);
  });
});
