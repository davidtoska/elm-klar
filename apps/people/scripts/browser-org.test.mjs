import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, fill, frames, type, see, gone, api, sessionCookie, signIn, checkPage, problems } from './server.mjs';

// The organisation (J8). One server and one browser for the file: the small seed and the fixed clock.
let server;
let page;
const hr = { email: 'hr@people.example', password: 'people-hr-1' };
// The signed-out probe of /api/me and the wrong sign-in are 401s the cases cause.
const signedOut = /status of 401/;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  // The app starts in the browser's language (flags from boot.js); the cases read English.
  await page.navigate(server.url + '/');
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
});

async function signOutAndIn(user) {
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-out") || document.querySelector("#sign-in")', 'the shell or the sign-in page');
  if (await page.evaluate('!!document.querySelector("#sign-out")')) {
    await page.click('#sign-out');
    await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  }
  await signIn(page, server.url, user, 'Home');
}

const afterS8 = /status of (401|409|422)|[/]api[/](departments|org|employees)/;

test('J8 Organisation: the tree opens to a person by keys, a department moves, closing one with people is refused, "As of" lists the planned moves', { timeout: 180000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const empty = await api(server.url, cookie, 'POST', '/api/departments', { name: 'J8 Pod', parentId: 2, hrPartnerId: 23 });
  assert.equal(empty.status, 201, JSON.stringify(empty.body));
  await signOutAndIn(hr);
  // By department, by keys alone: focus the tree, move down, select with Space.
  await page.navigate(`${server.url}/org`);
  await page.wait('document.querySelectorAll("[role=treeitem]").length > 2', 'the department tree');
  await page.evaluate('document.querySelector("[role=treeitem]").focus()');
  await page.key('ArrowDown');
  await page.key(' ');
  await page.wait('!!document.querySelector("#org-edit")', 'the department card with its actions');
  assert.deepEqual(await checkPage(page), []);
  // By reporting line: the same, down to a person's card.
  await page.evaluate('Array.from(document.querySelectorAll("label, button, [role=radio]")).find(e => e.textContent.trim() === "By reporting line").click()');
  // The department tree stays until the switch has rendered: wait for its last department to be gone.
  await page.wait('!Array.from(document.querySelectorAll("[role=treeitem]")).some(i => i.textContent.startsWith("Engineering"))', 'the department tree to go');
  await page.wait('document.querySelectorAll("[role=treeitem]").length > 1', 'the first reports');
  await page.evaluate('document.querySelector("[role=treeitem]").focus()');
  await page.key('ArrowDown');
  await page.key(' ');
  await see(page, 'Open the record');
  // The department with people cannot be closed: the server's reason is on the page.
  await page.navigate(`${server.url}/org/2`);
  await page.wait('!!document.querySelector("#org-close")', 'the close button');
  // The card counts the people as the tree does.
  const counted = (await api(server.url, cookie, 'GET', '/api/departments/tree')).body.items.find(d => d.id === 2);
  assert.ok(counted.people > counted.direct && counted.direct > 0, JSON.stringify(counted));
  await see(page, `${counted.people} (${counted.direct} direct)`);
  await page.click('#org-close');
  await page.wait('Array.from(document.querySelectorAll("button")).some(b => b.textContent.includes("Close department"))', 'the confirm button');
  await page.evaluate('Array.from(document.querySelectorAll("button")).find(b => b.textContent.includes("Close department")).click()');
  await page.wait('document.querySelector("#org-notice") && /still has/.test(document.querySelector("#org-notice").innerText)', 'the reason of the server');
  assert.equal((await api(server.url, cookie, 'GET', '/api/departments/2')).status, 200, 'the department is still there');
  // Move the empty pod under another department: the tree and the API agree.
  await page.navigate(`${server.url}/org/${empty.body.id}`);
  await page.wait('!!document.querySelector("#org-move")', 'the move button');
  await page.click('#org-move');
  await page.wait('!!document.querySelector("#move-save")', 'the move dialog');
  await page.click('#org-move-parent');
  await page.wait('document.querySelectorAll("[role=listbox] [role=treeitem], [role=dialog] [role=tree] [role=treeitem]").length > 1', 'the parent options');
  const target = await page.evaluate('(() => { const t = Array.from(document.querySelectorAll("[role=dialog] [role=treeitem]")).find(i => !/Engineering|J8 Pod/.test(i.textContent)); const label = t.textContent; t.click(); return label; })()');
  await frames(page);
  await page.click('#move-save');
  await page.wait('document.querySelector("#org-notice") && document.querySelector("#org-notice").innerText.includes("Moved")', 'the move to be saved');
  const moved = (await api(server.url, cookie, 'GET', `/api/departments/${empty.body.id}`)).body.department;
  assert.notEqual(moved.parentId, 2, 'the pod left its first parent: ' + target);
  const afterTree = (await api(server.url, cookie, 'GET', '/api/departments/tree')).body.items;
  assert.equal(afterTree.find(d => d.id === empty.body.id).parentId, moved.parentId, 'the tree and the department agree');
  assert.ok(target.includes(afterTree.find(d => d.id === moved.parentId).name), 'the chosen parent is the new one: ' + target);
  // As of next month: the banner names 10010, and the tree counts are the API's.
  const today = '2026-06-10';
  const next = '2026-07-02';
  const planned = (await api(server.url, cookie, 'GET', `/api/org/planned?asOf=${next}`)).body.items;
  assert.ok(planned.some(p => p.number === '10010'), 'the API plans 10010: ' + today);
  const tree = (await api(server.url, cookie, 'GET', `/api/departments/tree?asOf=${next}`)).body;
  await page.navigate(`${server.url}/org`);
  await page.wait('document.querySelectorAll("[role=treeitem]").length > 2', 'the tree');
  await fill(page, 'As of', next);
  await page.wait('document.querySelector("#org-banner") && document.querySelector("#org-banner").innerText.includes("10010")', 'the banner with 10010');
  const root = tree.items.find(d => d.parentId === 0);
  await page.wait(`document.querySelector("[role=treeitem]").innerText.includes(${JSON.stringify(String(root.people))})`, 'the tree counts of the day');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, afterS8), []);
});

test('J8b Organisation by reporting line: each person counts everyone below, and a starting or leaving person has a badge', { timeout: 120000 }, async () => {
  const cookie = await sessionCookie(server.url, hr.email, hr.password);
  const tree = (await api(server.url, cookie, 'GET', '/api/departments/tree')).body;
  const reports = (await api(server.url, cookie, 'GET', `/api/employees/${tree.rootId}/reports`)).body.items;
  const withBelow = reports.filter(r => r.belowCount > 0);
  assert.ok(withBelow.length > 0, 'the top person has reports with people below them');
  await signOutAndIn(hr);
  await page.navigate(`${server.url}/org`);
  await page.wait('document.querySelectorAll("[role=treeitem]").length > 2', 'the tree');
  await page.evaluate('Array.from(document.querySelectorAll("label, button, [role=radio]")).find(e => e.textContent.trim() === "By reporting line").click()');
  await page.wait('document.querySelectorAll("[role=treeitem]").length > 1', 'the first reports');
  for (const r of withBelow.slice(0, 3)) {
    await page.wait(`Array.from(document.querySelectorAll("[role=treeitem]")).some(i => i.innerText.includes(${JSON.stringify(r.name)}) && i.innerText.includes(${JSON.stringify(String(r.belowCount))}))`, `${r.name} counts ${r.belowCount} below`);
  }
  for (const r of reports.filter(x => x.status === 'starting' || x.status === 'leaving')) {
    await page.wait(`Array.from(document.querySelectorAll("[role=treeitem]")).some(i => i.innerText.includes(${JSON.stringify(r.name)}) && /Starting|Leaving|No successor/.test(i.innerText))`, `${r.name} has a badge`);
  }
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page, afterS8), []);
});

test('J8c Organisation at 390 px: the tree and the details stack and nothing scrolls sideways', { timeout: 120000 }, async () => {
  await page.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 844, deviceScaleFactor: 1, mobile: false });
  try {
    await page.navigate(`${server.url}/org/2`);
    await page.wait('!!document.querySelector("#org-edit")', 'the department card');
    const layout = await page.evaluate(`(() => {
      const tree = document.querySelector("[role=tree]").getBoundingClientRect();
      const edit = document.querySelector("#org-edit").getBoundingClientRect();
      const doc = document.documentElement;
      return { treeBottom: tree.bottom + window.scrollY, editTop: edit.top + window.scrollY, treeRight: tree.right, wide: doc.scrollWidth - doc.clientWidth };
    })()`);
    assert.ok(layout.editTop >= layout.treeBottom - 1, 'the details sit under the tree: ' + JSON.stringify(layout));
    assert.ok(layout.wide <= 1, 'no sideways scroll: ' + JSON.stringify(layout));
    assert.deepEqual(await checkPage(page), []);
  } finally {
    await page.send('Emulation.setDeviceMetricsOverride', { width: 1024, height: 768, deviceScaleFactor: 1, mobile: false });
  }
});
