import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startHarbor, harborSignIn, see, gone, problems, users, apiLogin, getApi, command, signOut } from './lib-harbor.mjs';

// My work and the discussions (H26). J17: Noor works off the queue with the keyboard; what another
// session decided says so; a shared comment reaches the customer and an internal one never does.
let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

async function withPage(run) {
  const page = await browser({ waitMs: 40000 });
  try { await run(page); } finally { await page.close(); }
}

const press = async (page, key) => { await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key, text: key, unmodifiedText: key }); await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key }); };
const onRow = '(document.activeElement?.id || "").startsWith("work-queue-item-")';
const row = page => page.evaluate('document.activeElement.id.replace("work-queue-item-", "")');
const queue = async (session, why) => (await getApi(server.url, session, 'work')).body.items.filter(i => i.why === why);
const typeIn = async (page, card, text) => {
  await page.evaluate(`document.querySelector("#${card} textarea").focus()`);
  await page.send('Input.insertText', { text });
};
// An offer in review that Noor can approve.
async function offerInReview(title) {
  const morgan = await apiLogin(server.url, users.morgan);
  const made = await command(server.url, morgan, 'quotations', '', 'create', { customer: 'harbor-customer-beacon', title });
  const lines = JSON.stringify([{ id: 'new-1', product: 'harbor-product-dock', site: 'site-01', quantity: 10, discount: 0 }]);
  assert.equal((await command(server.url, morgan, 'quotations', made.body.record, 'set-lines', { lines })).status, 200);
  const sent = await command(server.url, morgan, 'quotations', made.body.record, 'submit', {});
  assert.equal(sent.status, 200, JSON.stringify(sent.body));
  return made.body.record;
}

async function acceptedOrder(riley) {
  const morgan = await apiLogin(server.url, users.morgan);
  const id = await offerInReview('Offer to talk about');
  assert.equal((await command(server.url, await apiLogin(server.url, users.noor), 'quotations', id, 'approve', { reason: 'Checked.' })).status, 200);
  assert.equal((await command(server.url, morgan, 'quotations', id, 'send')).status, 200);
  const accepted = await command(server.url, riley, 'quotations', id, 'accept', { reason: 'Accepted.' });
  assert.equal(accepted.status, 200, JSON.stringify(accepted.body));
  return (await getApi(server.url, morgan, `orders?parent=${id}`)).body.items[0].id;
}

test('J17 Noor opens My work with g w and approves two items with the A key; one decided elsewhere says who did it', { timeout: 180000 }, async () => {
  for (const title of ['Queue one', 'Queue two']) await offerInReview(title);
  const noor = await apiLogin(server.url, users.noor);
  const items = await queue(noor, 'approve');
  assert.ok(items.length >= 4, `${items.length} approvals`);
  await withPage(async page => {
    await harborSignIn(page, server.url, users.noor);
    await page.wait('!document.querySelector("main [aria-busy=true]")', 'the home page');
    await press(page, 'g');
    await press(page, 'w');
    await page.wait('location.hash === "#/harbor/work"', 'My work');
    await page.wait('!!document.querySelector("[id^=work-queue-item-]")', 'the queue');
    for (let i = 0; i < 60 && !await page.evaluate(onRow); i++) await page.key('Tab');
    const first = await row(page);
    assert.equal(first, items[0].id);
    await press(page, 'a');
    await see(page, `Approved ${items[0].number}.`);
    await page.wait(`${onRow} && document.activeElement.id === "work-queue-item-${items[1].id}"`, 'the focus on the next row');
    await press(page, 'a');
    await see(page, `Approved ${items[1].number}.`);
    await page.wait(`${onRow} && document.activeElement.id === "work-queue-item-${items[2].id}"`, 'the focus on the third row');
    for (const item of items.slice(0, 2)) assert.notEqual((await getApi(server.url, noor, `quotations/${item.id}`)).body.view.approval.current, 0);

    // The third is decided in another session while it is on screen.
    assert.equal((await command(server.url, noor, 'quotations', items[2].id, 'approve', { reason: 'Decided in another window' })).status, 200);
    await press(page, 'a');
    await page.wait('document.querySelector("#work-decided")?.innerText.includes("Already decided by Noor")', 'who decided it');
    assert.equal(await page.evaluate('!!document.querySelector("#work-approve")'), false, 'nothing left to approve');
    // Moving on takes it off the queue.
    await press(page, 'j');
    await page.wait(`!document.querySelector("#work-queue-item-${items[2].id}")`, 'the decided item is gone');
    // R opens the reason form; the offer goes back and the queue goes on.
    const back = await row(page);
    await press(page, 'r');
    await page.wait('!!document.querySelector("#command-form")', 'the reason form');
    await page.click('#field-reasonCode');
    await page.click('[role="option"]', 'Price');
    await page.text('#field-reason', 'Ask for the volume price first.');
    await page.click('#command-form button', 'Review and submit');
    await page.wait(`!document.querySelector("#work-queue-item-${back}")`, 'the returned offer is gone');
    assert.equal((await getApi(server.url, noor, `quotations/${back}`)).body.record.status, 'rejected');
    assert.deepEqual(problems(page, /40[19]/), []);
  });
});

test('Approve selected: Taylor picks two purchases, reads the total and approves them together', { timeout: 180000 }, async () => {
  const taylor = await apiLogin(server.url, { email: 'taylor@harborsupply.example', password: 'harbor-manager-1' });
  const wanted = (await queue(taylor, 'approve')).filter(i => i.kind === 'purchases').slice(0, 2);
  assert.ok(wanted.length >= 1);
  await withPage(async page => {
    await harborSignIn(page, server.url, { email: 'taylor@harborsupply.example', password: 'harbor-manager-1', name: 'Taylor' }, '/#/harbor/work');
    // Each row has a checkbox; ticking it does not open the item.
    for (const item of wanted) {
      await page.wait(`!!document.querySelector("#work-queue-item-${item.id}")`, item.number);
      await page.click(`#work-queue-check-${item.id}`);
      await page.wait(`document.querySelector("#work-queue-check-${item.id}").checked`, 'the tick');
    }
    await see(page, `${wanted.length} selected`);
    await page.click('#work-approve-marked');
    await page.wait('!!document.querySelector("[role=alertdialog], [role=dialog]")', 'the question');
    for (const item of wanted) await page.wait(`(document.querySelector("[role=alertdialog], [role=dialog]").innerText.includes("${item.number}"))`, item.number);
    await page.click('[role=alertdialog] button, [role=dialog] button', 'Approve selected');
    await see(page, `${wanted.length} approved, 0 refused`);
    await page.wait('document.activeElement?.closest("#work-queue") !== null && document.activeElement !== document.body', 'the focus in the queue');
    assert.equal(await page.evaluate('document.querySelectorAll("[id^=work-queue-check-]:checked").length'), 0, 'no tick is left');
    for (const item of wanted) assert.notEqual((await getApi(server.url, taylor, `purchases/${item.id}`)).body.view.approval.current, 0);
    assert.deepEqual(problems(page, /401/), []);
  });
});

test('Discussion: the first shared comment asks with the customer\'s name, Riley reads and answers it, never the internal one', { timeout: 180000 }, async () => {
  const riley = await apiLogin(server.url, users.riley);
  const order = { id: await acceptedOrder(riley) };
  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, `/#/harbor/orders/${order.id}`);
    await page.wait('[...document.querySelectorAll("[role=tab]")].some(e => e.innerText.includes("Discussion"))', 'the tab');
    await page.evaluate('[...document.querySelectorAll("[role=tab]")].find(e => e.innerText.includes("Discussion")).click()');
    await page.wait('!!document.querySelector("#discussion-internal-card textarea")', 'the two threads');
    await typeIn(page, 'discussion-internal-card', 'The margin is thin here');
    await page.click('#discussion-internal-card button', 'Post comment');
    await page.wait('document.querySelector("#discussion-internal-card textarea").value === "" && document.querySelector("#discussion-internal-card").innerText.includes("The margin is thin here")', 'the internal comment');
    await typeIn(page, 'discussion-shared-card', 'The first pallets leave on Monday');
    await page.click('#discussion-shared-card button', 'Post comment');
    await see(page, 'Share this with Beacon Offices');
    await page.click('[role=alertdialog] button, [role=dialog] button', 'Share comment');
    await page.wait('document.querySelector("#discussion-shared-card textarea").value === "" && document.querySelector("#discussion-shared-card").innerText.includes("The first pallets leave on Monday")', 'the shared comment');
    // The second one does not ask.
    await typeIn(page, 'discussion-shared-card', 'The rest follows on Thursday');
    await page.click('#discussion-shared-card button', 'Post comment');
    await page.wait('document.querySelector("#discussion-shared-card").innerText.includes("The rest follows on Thursday") && !document.querySelector("[role=alertdialog]")', 'posted at once');
    await signOut(page);
    await harborSignIn(page, server.url, users.riley, `/#/harbor/portal/orders/${order.id}`);
    await see(page, 'The first pallets leave on Monday');
    await gone(page, 'The margin is thin here');
    await typeIn(page, 'discussion', 'Thank you, Monday is fine');
    await page.click('#discussion button', 'Post comment');
    await page.wait('document.querySelector("#discussion textarea").value === "" && document.querySelector("#discussion").innerText.includes("Thank you, Monday is fine")', 'the answer');
    assert.deepEqual(problems(page, /401/), []);
  });
  const all = (await getApi(server.url, riley, `orders/${order.id}/comments`)).body.items;
  assert.ok(all.every(c => c.visibility === 'shared') && all.some(c => c.body.startsWith('Thank you, Monday')));
  const morgan = await apiLogin(server.url, users.morgan);
  assert.ok((await getApi(server.url, morgan, 'my-notifications')).body.items.some(n => n.title.includes('Riley wrote in')) || (await getApi(server.url, await apiLogin(server.url, users.noor), 'my-notifications')).body.items.some(n => n.title.includes('Riley wrote in')));
});

test('My work in Norwegian at 390 px has no sideways scroll, and an auditor has no such page in the menu', { timeout: 120000 }, async () => {
  await withPage(async page => {
    await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: true });
    await harborSignIn(page, server.url, users.noor, '/#/harbor/work');
    await page.wait('!!document.querySelector("[id^=work-queue-item-], #work-empty")', 'the queue');
    assert.ok(await page.evaluate('document.documentElement.scrollWidth <= window.innerWidth'));
  });
  // A narrow queue shows the list or the detail: R opens its form there, and Cancel gives the focus back.
  await withPage(async page => {
    await page.send('Emulation.setDeviceMetricsOverride', { width: 640, height: 844, deviceScaleFactor: 1, mobile: false });
    await offerInReview('Offer on a narrow screen');
    await harborSignIn(page, server.url, users.noor, '/#/harbor/work');
    await page.wait('!!document.querySelector("[id^=work-queue-item-]")', 'the queue');
    await page.evaluate('document.querySelector("[id^=work-queue-item-]").focus()');
    await press(page, 'r');
    await page.wait('document.activeElement?.id === "action-heading" && document.activeElement.offsetParent !== null', 'the form is shown with the focus');
    await page.click('button', 'Cancel editing');
    await page.wait('document.activeElement?.id === "work-reject"', 'the focus on the button of the form');
  });
  await withPage(async page => {
    await harborSignIn(page, server.url, users.ellis);
    assert.equal(await page.evaluate('[...document.querySelectorAll("nav a")].some(a => a.innerText.trim() === "My work")'), false);
  });
});
