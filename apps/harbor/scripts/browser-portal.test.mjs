import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, users, harborSignIn, see, problems, apiLogin, getApi, command } from './lib-harbor.mjs';

// The customer portal (H15): J1 completed (Riley accepts at 390 px; one order, 80 reserved), C14 as
// Riley on the portal pages, "Ask for a change" back to Morgan, and the requests screens.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

const ok = r => { assert.equal(r.status, 200, JSON.stringify(r.body)); return r.body; };

async function submitForm(page) {
  await page.click('button', 'Review and submit');
  await page.wait('!document.querySelector("#command-form")', 'the form closed');
}

// A sent offer for Beacon Offices, made through the API: prepared, reviewed by Noor, sent by Morgan.
async function sentOffer(morgan, noor, fromRequest) {
  let id;
  if (fromRequest) {
    ok(await command(server.url, morgan, 'customers', 'harbor-customer-beacon', 'edit-site', { site: 'site-12', contact: 'Ada, facilities', access: 'Weekdays 09:00–16:00' }));
    id = ok(await command(server.url, morgan, 'requests', 'harbor-request-beacon', 'quote', { discount: '500' })).record;
  } else {
    const key = `browser-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
    const response = await fetch(`${server.url}/api/v1/scope/${morgan.org}/${morgan.actor}/quotations`, {
      method: 'POST',
      headers: { cookie: morgan.cookie, 'Content-Type': 'application/json', 'X-Harbor-Request': '1', 'Idempotency-Key': key },
      body: JSON.stringify({ id: key, action: 'create', revision: 0, fields: { customer: 'harbor-customer-beacon', title: 'Offer for the ask-change case' } }),
    });
    id = ok({ status: response.status, body: await response.json() }).record;
    ok(await command(server.url, morgan, 'quotations', id, 'set-lines', { lines: JSON.stringify([{ id: 'new-1', product: 'harbor-product-dock', site: 'site-01', quantity: 10, discount: 500 }]) }));
  }
  ok(await command(server.url, morgan, 'quotations', id, 'submit'));
  ok(await command(server.url, noor, 'quotations', id, 'approve', { reason: 'Reviewed all sites and the exact price.' }));
  ok(await command(server.url, morgan, 'quotations', id, 'send'));
  return id;
}

test('J1 completed: Riley accepts the exact revision at 390 px; the API holds one order with 80 reserved (C14 on the portal pages)', { timeout: 180000 }, async () => {
  const morgan = await apiLogin(server.url, users.morgan);
  const noor = await apiLogin(server.url, users.noor);
  const id = await sentOffer(morgan, noor, true);

  await withPage(async page => {
    await page.setViewport(390, 844, { mobile: true });
    await harborSignIn(page, server.url, users.riley, '/');
    // The customer's home is the portal: the offer waits for an answer.
    await page.wait('!!document.querySelector("a[href*=\'portal/offers/\']")', 'the offer card');
    assert.match(await page.evaluate('document.body.innerText'), /Offers for your answer/);
    await page.click('a[href*="portal/offers/"]');
    await page.wait('!!document.querySelector("#portal-lines")', 'the offer page');
    const text = await page.evaluate('document.body.innerText');
    assert.match(text, /228[\s  ,.]000[.,]00/, 'the net total of the flagship');
    assert.doesNotMatch(text, /\b(Cost|Margin|Approval|Supplier)\b/i, 'no internal word on the portal');
    assert.equal(await page.evaluate('document.documentElement.scrollWidth <= 390'), true, 'no horizontal scroll at 390 px');
    // C14: the offer's actions are reachable and labelled.
    await see(page, 'Ask for a change');
    await page.click('#portal-accept');
    await page.wait('!!document.querySelector("#command-form")', 'the accept form');
    await page.text('#field-reason', 'Accepted for all twelve locations.');
    await submitForm(page);
    await page.wait('!!document.querySelector("#portal-order")', 'the order page');
    await page.wait('[...document.querySelectorAll("[id^=portal-site-]")].filter(e => /^portal-site-site-\\d+$/.test(e.id)).length === 12', 'twelve delivery sites');
    assert.equal(await page.evaluate('document.documentElement.scrollWidth <= 390'), true, 'the order page fits 390 px');
    assert.deepEqual(problems(page, /status of (401|422)/), []);
  });

  const orders = ok(await getApi(server.url, morgan, `orders?parent=${id}`));
  assert.equal(orders.total, 1, 'one order from the accepted revision');
  const order = ok(await getApi(server.url, morgan, `orders/${orders.items[0].id}`));
  assert.equal(order.view.reserved, 80, '80 reserved, 40 short');
  assert.equal(ok(await getApi(server.url, morgan, `quotations/${id}`)).record.status, 'accepted');
});

test('Ask for a change returns the offer to draft with the text visible to Morgan; Riley no longer sees it', { timeout: 180000 }, async () => {
  const morgan = await apiLogin(server.url, users.morgan);
  const noor = await apiLogin(server.url, users.noor);
  const id = await sentOffer(morgan, noor, false);

  await withPage(async page => {
    await harborSignIn(page, server.url, users.riley, `/#/harbor/portal/offers/${id}`);
    await page.wait('!!document.querySelector("#portal-ask-change")', 'the ask-change button');
    await page.click('#portal-ask-change');
    await page.wait('!!document.querySelector("#command-form")', 'the form');
    await page.text('#field-message', 'Please split the delivery of site 01 into two dates.');
    await submitForm(page);
    await page.wait('!document.querySelector("a[href*=\'portal/offers/\']")', 'the offer left the portal home');
    assert.deepEqual(problems(page, /status of (401|404|422)/), []);
  });

  const asked = ok(await getApi(server.url, morgan, `quotations/${id}`));
  assert.equal(asked.record.status, 'draft');
  assert.match(asked.view.changeRequest.text, /split the delivery/);
  const riley = await apiLogin(server.url, users.riley);
  assert.equal((await getApi(server.url, riley, `portal-offer/${id}`)).status, 404, 'a draft is not in the portal');

  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, `/#/harbor/quotations/${id}`);
    await page.wait('!!document.querySelector("#quotation-change-request")', 'the change request on the quotation');
    assert.match(await page.evaluate('document.querySelector("#quotation-change-request").innerText'), /split the delivery of site 01/);
  });
});

test('Requests: the list opens the request page with the original text and Prepare quotation', { timeout: 120000 }, async () => {
  const morgan = await apiLogin(server.url, users.morgan);
  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, '/#/harbor/requests?search=REQ-1042');
    await page.wait('!!document.querySelector("a[href*=\'requests/harbor-request-beacon\']")', 'the Beacon request in the list');
    await page.click('a[href*="requests/harbor-request-beacon"]');
    await page.wait('!!document.querySelector("#request-original")', 'the request page');
    await see(page, 'Please supply 120 Dock Pro kits');
    await page.wait('!!document.querySelector("#action-quote") || !!document.querySelector("#request-quotation")', 'prepare quotation or the prepared one');
    assert.deepEqual(problems(page, /status of (401|422)/), []);
  });
  const detail = ok(await getApi(server.url, morgan, 'requests/harbor-request-beacon'));
  assert.match(detail.view.original, /120 Dock Pro/);
});
