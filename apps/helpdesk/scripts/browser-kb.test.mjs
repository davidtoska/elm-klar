import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, api, sessionCookie, problems } from './server.mjs';

// S33: the knowledge base. The category tree with counts, the article list and its search,
// the article page with its contents list, and the palette finding an article.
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

const OBSERVER = { email: 'observer@helpdesk.test', password: 'helpdesk-observer-1' };

async function openAs(user, route) {
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait('location.origin === ' + JSON.stringify(new URL(server.url).origin) + ' && document.readyState === "complete"', 'the page to load');
  await page.wait('document.querySelector("#sign-in-submit") || document.querySelector("h1")', 'the sign-in page or a page');
  if (await page.evaluate('!!document.querySelector("#sign-in-submit")')) {
    await fill(page, 'Email', user.email);
    await fill(page, 'Password', user.password);
    await page.click('#sign-in-submit');
  }
}

test('KB1 Browse and read: the tree has counts, the list matches the API, search narrows it, the article has a contents list that scrolls', { timeout: 150000 }, async () => {
  page.errors.length = 0;
  await page.setViewport(1280, 900, { mobile: false }); // the tree stands open on a wide page only
  const cookie = await sessionCookie(server.url, OBSERVER.email, OBSERVER.password);
  const all = (await api(server.url, cookie, 'GET', '/api/kb/articles?pageSize=100')).body;
  assert.ok(all.items.every(a => a.status === 'published'), 'an observer reads published articles only');

  await openAs(OBSERVER, '/kb');
  await page.wait('document.querySelectorAll("[role=treeitem]").length >= 6 && document.querySelectorAll("li a[href^=\\"/kb/\\"]").length > 0', 'the tree and the article list');
  const rows = await page.evaluate('document.querySelectorAll("a[href^=\\"/kb/\\"]").length');
  assert.ok(rows > 0 && rows <= 20, `a page of articles is drawn (${rows})`);
  assert.ok(await page.evaluate('document.body.innerText.includes("Invoices and payments")'), 'the first area is in the tree');

  // Search: the server filters on title, keywords and text.
  await page.text('#kb-search input, input[type=search]', 'refund');
  await page.wait('document.body.innerText.includes("How to request a refund")', 'the refund article');
  const found = (await api(server.url, cookie, 'GET', '/api/kb/articles?q=refund&pageSize=100')).body;
  await page.wait(`document.querySelectorAll("a[href^=\\"/kb/\\"]").length === ${Math.min(found.total, 20)}`, 'the narrowed list');

  // Read one article: the contents list holds the headings and a click goes to one.
  const article = found.items.find(a => a.title === 'How to request a refund');
  await openAs(OBSERVER, `/kb/${article.id}`);
  await page.wait('!!document.querySelector("#article-contents") && !!document.querySelector("#md-steps")', 'the article and its contents');
  const entries = await page.evaluate('Array.from(document.querySelectorAll("#article-contents a")).map(a => a.textContent)');
  assert.deepEqual(entries, ['Steps', 'If it still does not work']);
  assert.ok(await page.evaluate('document.querySelectorAll("#article-body ol li").length >= 5'), 'the numbered steps are a list');
  await page.evaluate('document.querySelector("#article-contents a[href=\\"#md-if-it-still-does-not-work\\"]").click()');
  await page.wait('document.querySelector("#md-if-it-still-does-not-work").getBoundingClientRect().top < window.innerHeight', 'the heading in view');
  assert.ok(await page.evaluate('location.pathname === "/kb/' + article.id + '"'), 'the address is still the article');

  // A draft is not there for an observer.
  const editor = await sessionCookie(server.url, 'editor@helpdesk.test', 'helpdesk-editor-1');
  const draft = (await api(server.url, editor, 'GET', '/api/kb/articles?status=draft&pageSize=5')).body.items[0];
  assert.equal((await api(server.url, cookie, 'GET', `/api/kb/articles/${draft.id}`)).status, 404);
  assert.deepEqual(problems(page, /status of 40[14]/), []);
});
