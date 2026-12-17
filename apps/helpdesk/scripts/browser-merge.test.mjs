import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, problems } from './server.mjs';

// S31: J10 Merge. The duplicate hint on the fixture pair, the merge screen with its typed
// confirmation, the merged ticket linking to its target and having no reply box.
let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 30000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

const LEAD = { email: 'lead@helpdesk.test', password: 'helpdesk-lead-1' };
const PROBE_401 = /status of 401/;

async function asLead(route) {
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait('location.origin === ' + JSON.stringify(new URL(server.url).origin) + ' && document.readyState === "complete"', 'the page to load');
  await page.wait('document.querySelector("#sign-in-submit") || document.querySelector("h1")', 'the sign-in page or a page');
  if (await page.evaluate('!!document.querySelector("#sign-in-submit")')) {
    await fill(page, 'Email', LEAD.email);
    await fill(page, 'Password', LEAD.password);
    await page.click('#sign-in-submit');
  }
}

test('J10 Merge: the hint on the fixture pair, merge with the typed id, source closed and linked, target has both messages', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, LEAD.email, LEAD.password);
  const found = (await api(server.url, cookie, 'GET', '/api/tickets?pageSize=10&q=' + encodeURIComponent('Cannot download the October export'))).body.items;
  const [older, newer] = found.filter(t => t.subject === 'Cannot download the October export').sort((a, b) => a.createdAt - b.createdAt);
  assert.ok(older && newer, 'the fixture pair exists');
  const before = (await api(server.url, cookie, 'GET', `/api/tickets/${older.id}`)).body;
  const sourceBefore = (await api(server.url, cookie, 'GET', `/api/tickets/${newer.id}`)).body;
  await asLead(`/tickets/${newer.id}`);
  await page.wait('!!document.querySelector("#duplicate-hint")', 'the duplicate hint');
  const hint = await page.evaluate('document.querySelector("#duplicate-hint").innerText');
  assert.ok(hint.includes(`Possible duplicate: #${older.id}, 25 min earlier`), hint);
  await page.click('#duplicate-merge-link');
  await page.wait(`location.pathname === "/tickets/${newer.id}/merge" && !!document.querySelector("#merge-compare-table")`, 'the merge screen with the comparison');
  assert.ok(await page.evaluate('document.body.innerText.includes("A merge cannot be undone.")'), 'the warning');
  await page.click('#merge-button');
  await page.wait('!!document.querySelector("[role=alertdialog] input, [role=dialog] input")', 'the typed confirmation');
  await page.text('[role=alertdialog] input, [role=dialog] input', String(older.id));
  await page.click('[role=alertdialog] button, [role=dialog] button', 'Merge');
  await page.wait(`location.pathname === "/tickets/${older.id}"`, 'the target page');
  const target = (await api(server.url, cookie, 'GET', `/api/tickets/${older.id}`)).body;
  assert.equal(target.messages.length + target.earlier, before.messages.length + before.earlier + sourceBefore.messages.length + sourceBefore.earlier + 1, 'the target holds both threads and its system message');
  const source = (await api(server.url, cookie, 'GET', `/api/tickets/${newer.id}`)).body;
  assert.equal(source.ticket.status, 'closed');
  assert.equal(source.ticket.mergedIntoId, older.id);
  await asLead(`/tickets/${newer.id}`);
  await page.wait('!!document.querySelector("#merged-alert")', 'the merged alert');
  assert.ok(await page.evaluate(`document.querySelector("#merged-alert").innerText.includes("merged into #${older.id}")`));
  assert.equal(await page.evaluate('document.querySelectorAll("textarea").length'), 0, 'a merged ticket has no reply box');
  assert.deepEqual(problems(page, PROBE_401), []);
});
