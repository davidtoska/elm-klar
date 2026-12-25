import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, checkPage, problems } from './server.mjs';

// S34: writing articles. J14: an agent writes one and asks Eirin for a review, Eirin returns
// it, the agent fixes it, Eirin approves, and a reply links it. The history compares two
// versions and restores one. A conflict is resolved field by field. Categories have a dialog.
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

const AGENT = { email: 'agent@helpdesk.test', password: 'helpdesk-agent-1' };
const EDITOR = { email: 'editor@helpdesk.test', password: 'helpdesk-editor-1' };
const OBSERVER = { email: 'observer@helpdesk.test', password: 'helpdesk-observer-1' };
const TITLE = 'Change the bank account for refunds';
let articleId;

// Opens a page as this person; another person than the last one signs in through the form.
let current;
async function openAs(user, route) {
  if (current !== user) await page.send('Network.clearBrowserCookies');
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait('location.origin === ' + JSON.stringify(new URL(server.url).origin) + ' && document.readyState === "complete"', 'the page to load');
  await page.wait('document.querySelector("#sign-in-submit") || document.querySelector("h1")', 'the sign-in page or a page');
  if (await page.evaluate('!!document.querySelector("#sign-in-submit")')) {
    await fill(page, 'Email', user.email);
    await fill(page, 'Password', user.password);
    await page.click('#sign-in-submit');
  }
  current = user;
}

const has = (text, within = 'body') => page.wait(`!!document.querySelector(${JSON.stringify(within)}) && document.querySelector(${JSON.stringify(within)}).innerText.includes(${JSON.stringify(text)})`, `${JSON.stringify(text)} in ${within}`);
const there = selector => page.evaluate(`!!document.querySelector(${JSON.stringify(selector)})`);

const control = label => `(() => {
  const l = Array.from(document.querySelectorAll('label')).find(x => x.textContent.trim().startsWith(${JSON.stringify(label)}));
  return l && (l.control || document.getElementById(l.htmlFor));
})()`;

// Opens the select or tree select with this label and picks the option by its text.
async function choose(label, text, role = 'option') {
  await page.wait(`!!${control(label)}`, `the field ${label}`);
  await page.evaluate(`${control(label)}.click()`);
  const found = `Array.from(document.querySelectorAll('[role=${role}]')).find(e => e.innerText.trim().startsWith(${JSON.stringify(text)}))`;
  await page.wait(`!!${found}`, `${text} in ${label}`);
  await page.evaluate(`${found}.click()`);
}

async function press(key, code) {
  await page.evaluate('document.activeElement && document.activeElement.blur()');
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key, text: key, windowsVirtualKeyCode: code });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key, windowsVirtualKeyCode: code });
}

const PROBES = /status of 40[1349]|status of 422/;

test('J14 Article: an agent writes and submits, Eirin returns and approves, a reply links it and the ticket lists it', { timeout: 240000 }, async () => {
  page.errors.length = 0;
  const agent = await sessionCookie(server.url, AGENT.email, AGENT.password);
  const editor = await sessionCookie(server.url, EDITOR.email, EDITOR.password);

  // Write. An empty form says what is missing and sends nothing.
  await openAs(AGENT, '/kb');
  await page.wait('!!document.querySelector("#new-article")', 'the New article button');
  assert.ok(!(await there('#new-category')), 'an agent does not manage categories');
  await page.click('#new-article');
  await page.wait('location.pathname === "/kb/new" && !!document.querySelector("#article-form")', 'the form');
  await page.click('#article-submit');
  await page.wait('document.querySelectorAll("#article-form [aria-invalid=true]").length >= 2', 'the empty fields are marked');
  await fill(page, 'Title', TITLE);
  await choose('Category', 'Invoices', 'treeitem');
  await fill(page, 'Keywords', 'refund account');
  await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13 });
  await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'Enter', code: 'Enter', windowsVirtualKeyCode: 13 });
  await fill(page, 'Text', '## Before you start\n\nFind the invoice number.\n\n## Steps\n\n1. Open Billing.');
  await page.wait('Array.from(document.querySelectorAll("#article-form h2, #article-form h3, #article-form h4")).some(h => h.textContent.includes("Before you start"))', 'the live preview');
  assert.deepEqual(await checkPage(page), []);
  await page.click('#article-submit');
  await page.wait('/^\\/kb\\/\\d+$/.test(location.pathname) && document.querySelector("h1")?.textContent.includes(' + JSON.stringify(TITLE) + ')', 'the new article');
  articleId = Number(await page.evaluate('location.pathname.split("/").pop()'));
  const saved = (await api(server.url, agent, 'GET', `/api/kb/articles/${articleId}`)).body;
  assert.equal(saved.status, 'draft');
  assert.equal(saved.keywords, 'refund account');

  // Submit: a reviewer is required, and an agent has no way to publish.
  await has('Submit for review', '#article-submit-card');
  await page.click('#article-send-review');
  await has('Choose who reviews the article.', '#article-submit-card');
  await choose('Reviewer', 'Eirin');
  await page.click('#article-send-review');
  await has('Eirin', '#article-review');
  assert.equal(await page.evaluate('document.querySelectorAll("#article-flow button").length'), 0, 'an agent has no approve button');
  const review = (await api(server.url, agent, 'GET', `/api/kb/articles/${articleId}`)).body;
  assert.equal(review.status, 'review');
  assert.equal((await api(server.url, agent, 'POST', `/api/kb/articles/${articleId}/status`, { status: 'published', version: review.version })).status, 403);

  // Eirin has a notification that opens it, and the strip on the knowledge base.
  await openAs(EDITOR, '/kb');
  await has(TITLE, '#kb-waiting');
  await openAs(EDITOR, '/notifications');
  await has('An article waits for your review');
  await openAs(EDITOR, `/kb/${articleId}`);
  await page.wait('Array.from(document.querySelectorAll("#article-flow button")).some(b => b.textContent.includes("Return"))', 'the decision buttons');
  const decision = text => page.evaluate(`Array.from(document.querySelectorAll("#article-flow button")).find(b => b.textContent.includes(${JSON.stringify(text)})).click()`);
  await decision('Return');
  await has('Say what must change.', '#article-review');
  await fill(page, 'Comment', 'Say how long it takes.');
  await decision('Return');
  await has('Say how long it takes.');
  assert.equal((await api(server.url, editor, 'GET', `/api/kb/articles/${articleId}`)).body.status, 'draft');

  // The author reads the comment, edits, and submits again; Eirin approves.
  await openAs(AGENT, `/kb/${articleId}`);
  await has('Returned by Eirin');
  await page.click('#article-edit');
  await page.wait('document.querySelector("#article-form") && ' + control('Title') + '?.value === ' + JSON.stringify(TITLE), 'the filled form');
  await fill(page, 'Text', '## Before you start\n\nFind the invoice number.\n\n## Steps\n\n1. Open Billing.\n2. Wait two days.');
  await fill(page, 'What changed?', 'Say how long it takes');
  await page.click('#article-submit');
  await has('Wait two days.', '#article-body');
  // The form went away with the button that had the focus, so the shell moves the focus to
  // the page. A menu opened in that same instant would lose the focus and close.
  await page.wait('document.activeElement && document.activeElement !== document.body', 'the focus in the new page');
  await choose('Reviewer', 'Eirin');
  await page.click('#article-send-review');
  await has('Eirin', '#article-review');
  await openAs(EDITOR, `/kb/${articleId}`);
  await page.wait('Array.from(document.querySelectorAll("#article-flow button")).some(b => b.textContent.includes("Approve"))', 'the approve button');
  await decision('Approve');
  await page.wait('!!document.querySelector("#article-archive") && !document.querySelector("#article-review")', 'the published article');
  assert.equal((await api(server.url, agent, 'GET', `/api/kb/articles/${articleId}`)).body.status, 'published');

  // Insert it into a reply with the key i, and find it on the ticket's Related tab.
  let ticket;
  for (const t of (await api(server.url, agent, 'GET', '/api/tickets?status=open&pageSize=25')).body.items) {
    const detail = (await api(server.url, agent, 'GET', `/api/tickets/${t.id}`)).body;
    if (detail.allowed.reply.ok && detail.articles.length === 0) { ticket = t; break; }
  }
  assert.ok(ticket, 'an open ticket the agent may reply to');
  await openAs(AGENT, `/tickets/${ticket.id}`);
  await page.wait('!!document.querySelector("#article-picker-trigger") && !!document.querySelector("#reply-body")', 'the reply box with the article button');
  await press('i', 73);
  await page.wait('!!document.querySelector("#article-choice")', 'the picker');
  await page.evaluate('document.querySelector("#article-choice").click()');
  await page.wait('!!document.querySelector("[role=combobox]:focus, [role=listbox]")', 'the open list');
  await page.send('Input.insertText', { text: 'bank account' });
  const option = `Array.from(document.querySelectorAll('[role=option]')).find(e => e.innerText.trim().startsWith(${JSON.stringify(TITLE)}))`;
  await page.wait(`!!${option}`, 'the article among the hits');
  await page.evaluate(`${option}.click()`);
  await page.wait(`document.querySelector("#reply-body").value.includes("/help/")`, 'the link in the reply');
  await page.click('#composer button[id^="send-reply"]');
  await page.wait('document.querySelector("#reply-body").value === ""', 'the reply is sent');
  await page.evaluate('Array.from(document.querySelectorAll("[role=tab]")).find(t => t.textContent.trim().startsWith("Related")).click()');
  await has(TITLE, '#ticket-articles');
  const used = (await api(server.url, agent, 'GET', `/api/kb/articles/${articleId}`)).body;
  assert.equal(used.linkedTickets, 1);
  await openAs(AGENT, `/kb/${articleId}`);
  await has('Linked in 1 ticket', '#article-use');
  assert.deepEqual(problems(page, PROBES), []);
});

test('History: two versions show their difference, an agent cannot restore, an editor can', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  await openAs(AGENT, `/kb/${articleId}/history`);
  await page.wait('Array.from(document.querySelectorAll("tbody tr")).filter(r => r.innerText.includes("Ada Lindqvist")).length === 2', 'two versions');
  await has('Say how long it takes');
  await has('2. Wait two days.', '#article-compare');
  assert.equal(await page.evaluate('document.querySelectorAll("button[id^=restore-]").length'), 0, 'an agent has no restore button');
  await openAs(EDITOR, `/kb/${articleId}/history`);
  await page.wait('document.querySelectorAll("button[id^=restore-]").length === 1', 'the older version can be restored');
  assert.deepEqual(await checkPage(page), []);
  await page.click('button[id^=restore-]');
  await page.wait(`location.pathname === "/kb/${articleId}" && !!document.querySelector("#article-body") && !document.querySelector("#article-body").innerText.includes("Wait two days.")`, 'the restored text');
  const cookie = await sessionCookie(server.url, EDITOR.email, EDITOR.password);
  assert.equal((await api(server.url, cookie, 'GET', `/api/kb/articles/${articleId}/revisions`)).body.items.length, 3);
  assert.deepEqual(problems(page, PROBES), []);
});

test('Conflict: someone saved meanwhile; the resolver merges and saves', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, EDITOR.email, EDITOR.password);
  await openAs(EDITOR, `/kb/${articleId}/edit`);
  await page.wait('document.querySelector("#article-form") && ' + control('Title') + '?.value === ' + JSON.stringify(TITLE), 'the filled form');
  const now = (await api(server.url, cookie, 'GET', `/api/kb/articles/${articleId}`)).body;
  const put = await api(server.url, cookie, 'PUT', `/api/kb/articles/${articleId}`, { title: 'Theirs: refund account', categoryId: now.categoryId, topicId: now.topicId, locale: now.locale, keywords: ['refund account'], body: now.body, note: '', version: now.version });
  assert.equal(put.status, 200);
  await fill(page, 'Title', 'Mine: refund account');
  await page.click('#article-submit');
  await has('Someone else changed this article');
  await page.evaluate('Array.from(document.querySelectorAll("#article-conflict input[type=radio], #article-conflict [role=radio]")).find(r => (r.closest("label") || r).textContent.includes("Mine: refund account")).click()');
  const apply = 'Array.from(document.querySelectorAll("#article-conflict button")).find(b => b.textContent.includes("Apply resolved values"))';
  await page.wait(`${apply} && !${apply}.disabled && ${apply}.getAttribute("aria-disabled") !== "true"`, 'the apply button');
  await page.evaluate(`${apply}.click()`);
  await page.wait(`location.pathname === "/kb/${articleId}" && document.querySelector("h1")?.textContent.includes("Mine: refund account")`, 'the merged article');
  assert.equal((await api(server.url, cookie, 'GET', `/api/kb/articles/${articleId}`)).body.title, 'Mine: refund account');
  assert.deepEqual(problems(page, PROBES), []);
});

test('Leaving a dirty form asks, and an observer has no way in', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  await openAs(EDITOR, '/kb/new');
  await page.wait('!!document.querySelector("#article-form")', 'the form');
  await fill(page, 'Title', 'Half an idea');
  await page.evaluate('document.querySelector("nav a[href=\\"/customers\\"]").click()');
  await page.wait('!!document.querySelector("[role=dialog], [role=alertdialog]")', 'the leave question');
  assert.equal(await page.evaluate('location.pathname'), '/kb/new');
  // The browser asks before a dirty page unloads: leave through the dialog instead.
  await page.evaluate('Array.from(document.querySelectorAll("[role=dialog] button, [role=alertdialog] button")).find(b => /^(Leave|Discard)/.test(b.textContent.trim())).click()');
  await page.wait('location.pathname === "/customers"', 'the customers page');
  await openAs(OBSERVER, '/kb');
  await page.wait('document.querySelectorAll("li a[href^=\\"/kb/\\"]").length > 0', 'the articles');
  assert.ok(!(await there('#new-article')), 'no New article button');
  await openAs(OBSERVER, '/kb/new');
  await page.wait('!!document.querySelector("h1") && !document.querySelector("#article-form")', 'no form');
  assert.deepEqual(problems(page, PROBES), []);
});

test('Categories in Norwegian: an editor makes one; a taken name is a problem on its field', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, EDITOR.email, EDITOR.password);
  await openAs(EDITOR, '/kb');
  await page.wait('!!document.querySelector("#new-category")', 'the page');
  await openAs(EDITOR, '/settings');
  await page.wait('Array.from(document.querySelectorAll("[role=tab]")).some(t => t.textContent.trim() === "Appearance")', 'the tabs');
  await page.evaluate('Array.from(document.querySelectorAll("[role=tab]")).find(t => t.textContent.trim() === "Appearance").click()');
  await page.wait('Array.from(document.querySelectorAll("label")).some(l => l.textContent.trim().startsWith("Norsk"))', 'the language choice');
  await page.evaluate('Array.from(document.querySelectorAll("label")).find(l => l.textContent.trim().startsWith("Norsk")).click()');
  await page.wait('document.querySelector("h1")?.textContent.includes("Innstillinger")', 'Norwegian');
  await page.setViewport(1280, 900, { mobile: false }); // the tree stands open on a wide page only
  await openAs(EDITOR, '/kb');
  await page.wait('!!document.querySelector("#new-category") && document.querySelector("#new-category").textContent.includes("Ny kategori")', 'the page in Norwegian');
  await page.click('#new-category');
  await page.wait('!!document.querySelector("#category-form")', 'the dialog');
  const first = (await api(server.url, cookie, 'GET', '/api/kb/categories')).body.items.find(c => !c.parentId);
  await fill(page, 'Norsk navn', 'Bankkonto');
  await fill(page, 'Engelsk navn', first.name);
  await page.click('#category-submit');
  await has('En annen kategori her har dette navnet.', '#category-form');
  await fill(page, 'Engelsk navn', 'Bank accounts');
  await page.click('#category-submit');
  await page.wait('!document.querySelector("#category-form")', 'the dialog closes');
  await has('Kategorien er lagret.');
  await page.wait('Array.from(document.querySelectorAll("[role=treeitem]")).some(t => t.innerText.includes("Bankkonto"))', 'the category in the tree');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, PROBES), []);
});
