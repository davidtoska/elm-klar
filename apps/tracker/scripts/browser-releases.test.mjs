// Tracker browser cases for releases (E3): JE3, the notes with their draft, the print page and the roles.
// One server and one browser for the file.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, api, apiSignIn, people, see, goto, signIn, problems } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  await fetch(server.url + '/health').catch(() => {});
  page = await browser({ waitMs: 40000 });
}, { timeout: 560000 });

after(async () => {
  const within = (work, ms) => Promise.race([work, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const refusals = /status of 40[1349]|status of 422|Failed to load resource/;
const text = 'document.body.innerText';

async function as(person) {
  await page.send('Network.clearBrowserCookies');
  await signIn(page, server.url, person);
  return apiSignIn(server.url, person);
}

// Opens a Klar select by its id and takes the option with a text.
async function choose(id, option) {
  await page.click('#' + id);
  const found = `Array.from(document.querySelectorAll('[role=option]')).find(o => o.textContent.includes(${JSON.stringify(option)}))`;
  await page.wait(`!!(${found})`, `the option ${option}`);
  await page.evaluate(`(${found}).setAttribute('data-option', 'now')`);
  await page.click('[data-option="now"]');
  await page.wait('!document.querySelector("[role=option]")', 'the list to close');
}

const stat = (id, n) => page.wait(`(document.getElementById('${id}')?.innerText.match(/\\d+/) || [])[0] === '${n}'`, `${id} to be ${n}`);

test('JE3 release: a new release, issues in it, the notes drafted, and Mark released asks where the open issues go', { timeout: 400000 }, async () => {
  const cookie = await as(people.ivar);
  const web = (await api(server.url, cookie, 'GET', '/api/projects/WEB')).body;
  await goto(page, server.url + '/projects/WEB/releases');
  await page.wait('!!document.querySelector("#release-new")', 'New release');
  // An empty form names its problem; a taken name lands on its field.
  await page.click('#release-new');
  await page.wait('!!document.querySelector("#release-name")', 'the form');
  await page.click('#release-save');
  await see(page, 'The form has 1 error');
  const taken = (await api(server.url, cookie, 'GET', '/api/releases?project=WEB')).body.items[0];
  await page.text('#release-name', taken.name.toUpperCase());
  await page.click('#release-save');
  await see(page, 'The project has a release with this name.');
  await page.text('#release-name', 'web 9.0');
  await page.click('#release-save');
  await page.wait('/^\\/releases\\/\\d+$/.test(location.pathname)', 'the page of the new release');
  const id = Number(await page.evaluate('location.pathname.split("/")[2]'));
  await see(page, 'No issues in this release');

  // Two issues: one gets its release on its own page, one through the API; then one is closed.
  const make = async title => (await api(server.url, cookie, 'POST', '/api/issues', { projectId: web.id, type: 'story', title })).body;
  const open = await make('Release: still open');
  const closed = await make('Release: pay by *invoice*');
  await goto(page, `${server.url}/issues/${open.key}`);
  await page.wait('!!document.querySelector("#issue-release")', 'the release field');
  await choose('issue-release', 'web 9.0');
  const releaseOf = async key => (await api(server.url, cookie, 'GET', '/api/issue-keys/' + key)).body.releaseName;
  for (let i = 0; i < 40 && await releaseOf(open.key) !== 'web 9.0'; i++) await new Promise(r => setTimeout(r, 250));
  assert.equal(await releaseOf(open.key), 'web 9.0');
  const done = web.workflow.find(s => s.category === 'done').key;
  let current = (await api(server.url, cookie, 'PATCH', `/api/issues/${closed.id}`, { version: closed.version, set: { releaseId: id } })).body;
  const ways = [...new Set(['todo', 'in_progress', 'review', done])];
  for (const status of ways) {
    const moved = await api(server.url, cookie, 'PATCH', `/api/issues/${closed.id}`, { version: current.version, set: { status }, override: true, reason: 'test of a release' });
    if (moved.status === 200) current = moved.body;
  }
  assert.equal(current.statusCategory, 'done', 'the second issue is closed');

  // The notes: the draft lists the closed one, as text and not as Markdown.
  await goto(page, `${server.url}/releases/${id}`);
  await stat('release-open', 1);
  await stat('release-done', 1);
  await page.click('#release-edit');
  await page.wait('!!document.querySelector("#release-draft")', 'the draft button');
  await page.click('#release-draft');
  await page.wait(`Array.from(document.querySelectorAll('textarea')).some(t => t.value.includes('## New') && t.value.includes(${JSON.stringify(closed.key)}) && !t.value.includes(${JSON.stringify(open.key)}))`, 'the drafted notes');
  await page.click('#release-save');
  await page.wait('!document.querySelector("#release-draft") && !!document.querySelector("#release-notes-card li")', 'the saved notes on the page');
  assert.match(await page.evaluate('document.querySelector("#release-notes-card").innerText'), /pay by \*invoice\*/);

  // Mark released: refused in the dialog until the open issue has a place to go.
  await page.click('#release-mark');
  await see(page, '1 issue is still open. Choose where it goes.');
  await page.click('#release-mark-confirm');
  await see(page, 'Choose where the open issues go.');
  await choose('release-move-to', 'No release');
  await page.click('#release-mark-confirm');
  await see(page, 'This release is out. It can no longer change.');
  await stat('release-open', 0);
  assert.equal(await page.evaluate('!!document.querySelector("#release-edit") || !!document.querySelector("#release-mark")'), false, 'a release that is out has no edit');
  assert.equal(await releaseOf(open.key), '');

  // The list says so too, and the filter of All issues finds the issue that went out.
  await goto(page, server.url + '/projects/WEB/releases');
  await page.wait(`Array.from(document.querySelectorAll('[role=row], tr')).some(r => /web 9.0[\\s\\S]*Released[\\s\\S]*1 of 1/.test(r.innerText))`, 'the released row');
  const rule = { type: 'group', combinator: 'all', not: false, children: [['project', 'WEB'], ['release', String(id)]].map(([field, value]) => ({ type: 'condition', field, operator: 'is', values: [value] })) };
  await goto(page, server.url + '/issues?rule=' + encodeURIComponent(JSON.stringify(rule)));
  await page.wait(`${text}.includes(${JSON.stringify(closed.key)}) && !${text}.includes(${JSON.stringify(open.key)})`, 'the one issue of the release');
  await see(page, 'web 9.0');
  assert.deepEqual(problems(page, refusals), []);
});

test('E3 roles and print: a viewer and a lead of another project read, the notes print as a document', { timeout: 300000 }, async () => {
  const cookie = await as(people.vera);
  const list = (await api(server.url, cookie, 'GET', '/api/releases?project=WEB')).body.items;
  const planned = list.find(r => r.state === 'planned');
  await goto(page, server.url + '/projects/WEB/releases');
  await see(page, planned.name);
  assert.equal(await page.evaluate('!!document.querySelector("#release-new")'), false);
  await goto(page, `${server.url}/releases/${planned.id}`);
  await page.wait('!!document.querySelector("#release-print")', 'the release');
  assert.equal(await page.evaluate('!!document.querySelector("#release-edit") || !!document.querySelector("#release-mark")'), false);
  assert.equal((await api(server.url, cookie, 'POST', '/api/releases', { projectId: planned.projectId, name: 'no' })).status, 403);
  await page.click('#release-print');
  await page.wait(`location.pathname === '/print/release/${planned.id}' && !!document.querySelector('#print-release h1')`, 'the document');
  assert.equal(await page.evaluate('!!document.querySelector("#tracker-shell-content")'), false, 'no shell');
  await see(page, 'Finished issues');
  const guest = await apiSignIn(server.url, people.gus);
  assert.equal((await api(server.url, guest, 'GET', `/api/releases/${planned.id}`)).status, 403);
  assert.deepEqual(problems(page, refusals), []);
});

test('E3 the form: a new issue gets its release, the edit form shows it, and an issue of a release that is out still saves', { timeout: 300000 }, async () => {
  const cookie = await as(people.ada);
  const releases = (await api(server.url, cookie, 'GET', '/api/releases?project=WEB')).body.items;
  const planned = releases.find(r => r.state === 'planned');
  const out = releases.find(r => r.state === 'released');
  await goto(page, server.url + '/issues/new');
  await page.wait('!!document.querySelector("#issue-project")', 'the form');
  await choose('issue-project', 'WEB');
  await page.wait('!!document.querySelector("#issue-release")', 'the release field');
  await page.text('#issue-title', 'Release: chosen in the form');
  await page.click('#issue-type-group label', 'Story');
  await choose('issue-priority', 'High');
  await page.click('#issue-release');
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(o => o.textContent.includes(${JSON.stringify(planned.name)}))`, 'the planned release');
  assert.equal(await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).some(o => o.textContent.includes(${JSON.stringify(out.name)}))`), false, 'a release that is out is no choice');
  await page.key('Escape');
  await choose('issue-release', planned.name);
  await page.click('#issue-save');
  await page.wait('/^\\/issues\\/WEB-\\d+$/.test(location.pathname)', 'the page of the new issue');
  const key = (await page.evaluate('location.pathname')).split('/')[2];
  assert.equal((await api(server.url, cookie, 'GET', '/api/issue-keys/' + key)).body.releaseName, planned.name);

  // An issue that went out: the form shows its release and saves the title without a problem on it.
  const gone = (await api(server.url, cookie, 'GET', `/api/issues?project=WEB&release=${out.id}&pageSize=1`)).body.items[0];
  await goto(page, `${server.url}/issues/${gone.key}/edit`);
  await page.wait(`(document.querySelector('#issue-release')?.innerText || document.querySelector('#issue-release')?.value || '').includes(${JSON.stringify(out.name)})`, 'the release of the record');
  await page.text('#issue-title', 'Release: a new title afterwards');
  await page.click('#issue-save');
  await page.wait(`location.pathname === '/issues/${gone.key}'`, 'the saved issue');
  const after = (await api(server.url, cookie, 'GET', '/api/issue-keys/' + gone.key)).body;
  assert.deepEqual([after.title, after.releaseName], ['Release: a new title afterwards', out.name]);
  assert.deepEqual(problems(page, refusals), []);
});
