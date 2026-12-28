import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, problems } from './server.mjs';

// S27: the notification centre. Its own server, no ticker: the only news is what a case makes.
let server;
let page;

before(async () => {
  server = await startApp({});
  page = await browser({ waitMs: 45000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const LEAD = { email: 'lead@helpdesk.test', password: 'helpdesk-lead-1' };

async function asLead(route) {
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait('document.querySelector("#sign-in-submit") || document.querySelector("h1")', 'the sign-in page or a page');
  if (await page.evaluate('!!document.querySelector("#sign-in-submit")')) {
    await fill(page, 'Email', LEAD.email);
    await fill(page, 'Password', LEAD.password);
    await page.click('#sign-in-submit');
  }
  await page.wait('document.querySelector("h1") && document.body.innerText.includes("Leon Berg")', 'the lead signed in');
}

const unread = () => page.evaluate('parseInt((document.getElementById("bell-unread")?.textContent.match(/\\d+/) || ["0"])[0], 10)');

// Press the button named `label` inside the list item that mentions `subject`.
async function pressIn(subject, label) {
  const done = await page.evaluate(`(() => {
    const li = Array.from(document.querySelectorAll('#notification-page li')).find(x => x.textContent.includes(${JSON.stringify(subject)}));
    const b = li && Array.from(li.querySelectorAll('button')).find(x => x.textContent.trim() === ${JSON.stringify(label)});
    if (b) b.click();
    return !!b;
  })()`);
  assert.ok(done, `${label} on ${subject}`);
}

async function customerReplyOn(cookie, me, subject) {
  const created = await api(server.url, cookie, 'POST', '/api/tickets', { subject, body: 'The export fails.', priority: 'normal', channel: 'email', customerId: 5, queueId: 1, assigneeId: me.id });
  assert.equal(created.status, 201);
  assert.equal((await api(server.url, cookie, 'POST', '/api/demo/customer-reply', { ticketId: created.body.ticket.id })).status, 200);
  return created.body.ticket.id;
}

test('N1 Centre: a customer reply appears, marking it read lowers the bell and stays read after a reload, dismiss removes it', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const me = (await api(server.url, cookie, 'GET', '/api/session')).body.user;
  await asLead('/notifications');
  await page.wait('!!document.getElementById("notification-page")', 'the centre');
  assert.ok(await page.evaluate('document.getElementById("notification-page").closest("main, #helpdesk-shell-content").innerText.includes("Notifications")'));
  const subject = `N1 reply ${Date.now()}`;
  await customerReplyOn(cookie, me, subject);
  await page.wait(`document.getElementById("notification-page").innerText.includes(${JSON.stringify(subject)})`, 'the reply in the centre');
  assert.ok(await page.evaluate('document.getElementById("notification-page").innerText.includes("The customer replied")'));
  const before = await unread();
  assert.ok(before >= 1, 'the bell counts it');
  await pressIn(subject, 'Mark as read');
  await page.wait(`document.getElementById("bell-unread") && parseInt(document.getElementById("bell-unread").textContent.match(/\\d+/)?.[0] ?? "0", 10) < ${before}`, 'the bell count to fall');
  await asLead('/notifications');
  await page.wait(`document.getElementById("notification-page")?.innerText.includes(${JSON.stringify(subject)})`, 'the centre after the reload');
  const stillUnread = await page.evaluate(`Array.from(document.querySelectorAll('#notification-page li')).find(x => x.textContent.includes(${JSON.stringify(subject)})).textContent.includes('Unread')`);
  assert.equal(stillUnread, false, 'it stays read after a reload');
  await pressIn(subject, 'Dismiss');
  await page.wait(`!document.getElementById("notification-page").innerText.includes(${JSON.stringify(subject)})`, 'the item gone');
  await asLead('/notifications');
  await page.wait('!!document.getElementById("notification-page")', 'the centre');
  assert.ok(!(await page.evaluate('document.getElementById("notification-page").innerText')).includes(subject), 'dismissed stays dismissed');
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('N2 Bell and settings: the bell opens the same centre, a switched-off kind makes no notification', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const me = (await api(server.url, cookie, 'GET', '/api/session')).body.user;
  await asLead('/settings');
  await page.wait('document.querySelector("[role=tab]")', 'the tabs');
  await page.evaluate('Array.from(document.querySelectorAll("[role=tab]")).find(x => x.textContent.trim() === "Notifications").click()');
  await page.wait('!!document.getElementById("notify-customerReply")', 'the switches');
  assert.equal(await page.evaluate('document.getElementById("notify-customerReply").checked'), true);
  await page.click('#notify-customerReply');
  await page.wait('document.getElementById("notify-customerReply").checked === false', 'the switch off');
  const subject = `N2 silent ${Date.now()}`;
  await customerReplyOn(cookie, me, subject);
  const feed = (await api(server.url, cookie, 'GET', '/api/notifications?limit=100')).body.items;
  assert.ok(!feed.some(n => n.title === subject), 'no notification for a kind switched off');
  const profile = (await api(server.url, cookie, 'GET', '/api/session')).body.profile;
  assert.deepEqual(profile.notificationsOff, ['customerReply']);
  await page.click('#notify-customerReply');
  await page.wait('document.getElementById("notify-customerReply").checked === true', 'the switch on');
  const loud = `N2 loud ${Date.now()}`;
  const id = await customerReplyOn(cookie, me, loud);
  await asLead('/');
  await page.click('#bell-trigger');
  await page.wait('!!document.getElementById("bell-center")', 'the bell centre');
  await page.wait(`document.getElementById("bell-center").innerText.includes(${JSON.stringify(loud)})`, 'the reply in the bell');
  await page.evaluate(`Array.from(document.querySelectorAll('#bell-center .klar-workbench__title-button')).find(b => b.closest('li').textContent.includes(${JSON.stringify(loud)})).click()`);
  await page.wait(`location.pathname === "/tickets/${id}"`, 'the ticket to open');
  assert.deepEqual(problems(page, /status of 401/), []);
});

test('a notification whose dismissal was lost is back, and the page says that it is not certain', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const me = (await api(server.url, cookie, 'GET', '/api/session')).body.user;
  await asLead('/notifications');
  await page.wait('!!document.getElementById("notification-page")', 'the centre');
  const subject = `Not dismissed ${Date.now()}`;
  await customerReplyOn(cookie, me, subject);
  const shown = `document.getElementById("notification-page").innerText.includes(${JSON.stringify(subject)})`;
  await page.wait(shown, 'the reply in the centre');
  const before = await unread();
  // the line is down for everything about the notifications, so the page cannot ask how it is either
  await page.send('Network.enable');
  await page.send('Network.setBlockedURLs', { urls: ['*/api/notifications*'] });
  try {
    await pressIn(subject, 'Dismiss');
    await page.wait('document.body.innerText.includes("It is not certain that the notifications were changed")', 'the words of the failure');
    assert.ok(await page.evaluate(shown), 'it is still there');
    assert.equal(await unread(), before, 'and still counted');
  } finally {
    await page.send('Network.setBlockedURLs', { urls: [] });
  }
  await pressIn(subject, 'Dismiss');
  await page.wait(`!${shown}`, 'the item gone');
  assert.deepEqual(problems(page, /status of 401|ERR_BLOCKED_BY_CLIENT/), []);
});
