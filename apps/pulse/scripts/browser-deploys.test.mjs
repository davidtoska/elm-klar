// Pulse browser file, slice X11: the deploy feed with its impact drawer (J16) and the dependency tree.
import test, { after, before } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { removeBuild, startPulse } from './server.mjs';

let app;
let page;

before(async () => {
  app = await startPulse();
  page = await browser({ waitMs: 20000 });
});

after(async () => {
  await page?.close();
  await app?.close();
  removeBuild();
});

const see = (words) => page.wait(`(document.body ? document.body.innerText : "").includes(${JSON.stringify(words)})`, `text "${words}"`);

async function open(path) {
  await page.evaluate('window.__old = true').catch(() => {});
  await page.send('Page.navigate', { url: app.url + path });
  await page.send('Page.bringToFront');
  await page.wait('!window.__old && document.readyState === "complete"', `the page at ${path} to load`);
}

async function signInAs(email, password) {
  await open('/sign-in');
  const result = await page.evaluate(`fetch('/api/session', { method: 'POST', headers: { 'Content-Type': 'application/json', 'Idempotency-Key': 'x11-' + Math.random() }, body: ${JSON.stringify(JSON.stringify({ email, password }))} }).then(r => r.status)`);
  assert.equal(result, 200);
}

// Marks the first element of a query whose test function is true, and clicks it by the mark.
async function clickWhere(query, test) {
  const mark = await page.evaluate(`(() => { const el = Array.from(document.querySelectorAll(${JSON.stringify(query)})).find(${test}); if (!el) return false; el.setAttribute('data-x11', '1'); return true; })()`);
  assert.ok(mark, `no ${query} matching ${test}`);
  await page.click('[data-x11="1"]');
  await page.evaluate('document.querySelectorAll("[data-x11]").forEach(e => e.removeAttribute("data-x11"))');
}

const drawerRows = () => page.evaluate('Array.from(document.querySelectorAll("[role=dialog] table")).map(t => t.querySelectorAll("tbody tr").length).sort((a, b) => b - a)[0] || 0');

test('J16 deploy: the drawer shows two columns and only differences shows fewer rows; roll back marks the row', { timeout: 120000 }, async () => {
  const shipping = async () => {
    await open('/deploys');
    await see('Followed by fault');
    await clickWhere('tbody tr td:nth-child(3)', 'td => td.parentElement.textContent.includes("Followed by fault") && td.parentElement.textContent.includes("Shipping")');
    await page.wait('!!document.querySelector("#deploy-rollback")', 'the drawer with its button');
  };
  // Shipping belongs to Fulfilment: an engineer of another team reads that and cannot roll it back.
  await signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');
  await shipping();
  await see('Owned by team Fulfilment');
  assert.ok(await page.evaluate('(b => b.disabled || b.getAttribute("aria-disabled") === "true")(document.querySelector("#deploy-rollback"))'), 'the button is off');
  await signInAs('ingrid.solberg@brygga.example', 'pulse-admin-1');
  await shipping();
  await see('30 minutes before');
  await see('30 minutes after');
  await page.wait('document.querySelectorAll("[role=dialog] table tbody tr").length > 3', 'the compare rows');
  const all = await drawerRows();
  await clickWhere('[role=dialog] label, [role=dialog] [role=switch], [role=dialog] button', 'el => /difference/i.test(el.textContent)');
  await page.wait(`Array.from(document.querySelectorAll("[role=dialog] table")).every(t => t.querySelectorAll("tbody tr").length < ${all})`, 'fewer rows with only differences');
  assert.ok((await drawerRows()) < all);
  await page.click('#deploy-rollback');
  await see('The previous version is deployed again');
  const stored = () => page.evaluate('fetch("/api/deploys?q=Shipping&pageSize=100").then(r => r.json()).then(d => d.items.filter(i => i.status === "rolled_back").length)');
  const before = await stored();
  await page.click('[role=alertdialog] button', 'Roll back');
  await page.wait('!document.querySelector("[role=alertdialog]") && document.body.innerText.includes("Rolled back.")', 'the notice that it is rolled back');
  assert.equal(await stored(), before + 1, 'the row is rolled back on the server');
  assert.equal(page.errors.filter(e => !/favicon|api\/session/.test(JSON.stringify(e))).length, 0);
});

test('the dependency tree loads children lazily and the blast radius of orders-db lists checkout at hop 2', { timeout: 120000 }, async () => {
  await open('/dependencies');
  const requests = () => page.evaluate('performance.getEntriesByType("resource").filter(e => e.name.includes("/dependencies?direction=")).length');
  await page.wait('Array.from(document.querySelectorAll("[role=treeitem]")).some(e => e.textContent.startsWith("Orders"))', 'the roots');
  assert.equal(await requests(), 0, 'nothing below a root is asked for before it opens');
  await clickWhere('[role=treeitem]', 'e => e.textContent.startsWith("Orders")');
  await page.key('ArrowRight');
  await page.wait('Array.from(document.querySelectorAll("[role=treeitem]")).some(e => e.textContent.startsWith("Orders database"))', 'the children of orders');
  assert.equal(await requests(), 1, 'one level was fetched');
  await clickWhere('[role=treeitem]', 'e => e.textContent.startsWith("Orders database")');
  await page.wait('(document.querySelector("#dependency-fails") || {innerText: ""}).innerText.includes("Checkout")', 'checkout in the blast radius');
  const fails = await page.evaluate('document.querySelector("#dependency-fails").innerText');
  assert.match(fails, /Checkout[\s\S]*2 hops/, fails);
  // shipping depends on orders, but not critically: it stands in the other list
  const loses = await page.evaluate('document.querySelector("#dependency-loses").innerText');
  assert.ok(loses.includes('Shipping') && !fails.includes('Shipping'), `fails: ${fails}; loses: ${loses}`);
  await see('Fails with it (');
  await see('Loses something, keeps running (');
  // a service nothing depends on says so
  await clickWhere('[role=treeitem]', 'e => e.textContent.startsWith("API gateway")');
  await see('Nothing depends on this service.');
  // a failed answer can be asked for again
  await page.send('Network.enable');
  await page.send('Network.setBlockedURLs', { urls: ['*/impact'] });
  await clickWhere('[role=treeitem]', 'e => e.textContent.startsWith("Payments")');
  await see('Try again');
  await page.send('Network.setBlockedURLs', { urls: [] });
  await page.click('button', 'Try again');
  await page.wait('(document.querySelector("#dependency-fails") || {innerText: ""}).innerText.includes("Checkout")', 'the answer after Try again');
  page.errors.length = 0;
  // The other direction: the tree starts again from the roots.
  await page.click('label', 'Used by');
  await page.wait('!Array.from(document.querySelectorAll("[role=treeitem]")).some(e => e.textContent.startsWith("Orders database"))', 'the tree starts again');
  await clickWhere('[role=treeitem]', 'e => e.textContent.startsWith("Orders")');
  await page.key('ArrowRight');
  await page.wait('Array.from(document.querySelectorAll("[role=treeitem]")).some(e => e.getAttribute("aria-level") === "2")', 'the users of orders');
  assert.equal(page.errors.filter(e => !/favicon|api\/session/.test(JSON.stringify(e))).length, 0);
});

test('the deploys list has the seeded shared view Rolled back, and applying it keeps only rolled back rows', { timeout: 90000 }, async () => {
  await signInAs('aisha.rahman@brygga.example', 'pulse-engineer-1');
  await open('/deploys');
  await see('Views');
  await page.wait('!!document.getElementById("deploys-views-trigger")', 'the views button');
  await page.click('#deploys-views-trigger');
  await page.wait('Array.from(document.querySelectorAll("[id^=deploys-views-item-]")).some(e => e.textContent.includes("Rolled back"))', 'the shared view in the menu');
  await clickWhere('[id^=deploys-views-item-]', 'e => e.textContent.includes("Rolled back")');
  await page.wait('!!document.querySelector("tbody tr") && Array.from(document.querySelectorAll("tbody tr")).every(r => r.textContent.includes("Rolled back"))', 'only rolled back rows');
});

test('pulse-f3-3: a drawer that closes gives the focus back to its row, also the first time, on Deploys and in the audit log', { timeout: 120000 }, async () => {
  await signInAs('ingrid.solberg@brygga.example', 'pulse-admin-1');
  for (const [path, drawer] of [['/deploys', 'deploy-drawer'], ['/audit', 'audit-drawer']]) {
    await open(path);
    await page.click('tbody tr:nth-child(3) td:first-child');
    await page.wait(`document.activeElement?.id === "${drawer}"`, 'the focus in the drawer');
    await page.key('Escape');
    await page.wait('document.activeElement === document.querySelector("tbody tr:nth-child(3)")', `${path}: the focus on the third row`);
    await page.key('ArrowUp');
    await page.wait('document.activeElement === document.querySelector("tbody tr:nth-child(2)")', 'the focus on the second row');
    await open(path);
    await page.click('input[type=search], input[id$="-search"]');
    await page.wait('document.activeElement?.id.endsWith("-search")', 'the focus in the search field');
    for (let i = 0; i < 12 && !(await page.evaluate('document.activeElement?.tagName === "TR"')); i++) await page.key('Tab');
    const row = await page.evaluate('document.activeElement.id');
    await page.key('Enter');
    await page.wait(`document.activeElement?.id === "${drawer}"`, 'the drawer by the keyboard');
    await page.key('Escape');
    await page.wait(`document.activeElement?.id === ${JSON.stringify(row)}`, `${path}: the focus on ${row}`);
  }
});
