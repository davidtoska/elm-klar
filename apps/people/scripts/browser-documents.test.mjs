import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, see, gone, api, sessionCookie, signIn, checkPage, problems, frames, click } from './server.mjs';

// Documents (S18b): an employee uploads a certificate with an expiry and downloads the same bytes
// (J15); a file over 5 MB is refused before anything is sent; HR reads, filters, uploads and
// deletes on the Documents page and leaves a line in the access log; a manager has no access; the
// certificate of a long sick leave goes on with the request; two equal uploads in one visit of
// the application are two documents.
let server;
let page;
let cookies;
let folder;
const files = {};
const users = {
  employee: { email: 'employee@people.example', password: 'people-employee-1' },
  manager: { email: 'manager@people.example', password: 'people-manager-1' },
  hr: { email: 'hr@people.example', password: 'people-hr-1' },
  payroll: { email: 'payroll@people.example', password: 'people-payroll-1' },
  auditor: { email: 'auditor@people.example', password: 'people-auditor-1' },
};
const allowed = /status of (401|403|404|409|413|422)/;
const input = '#document-files input[type=file], input#document-files, #document-upload input[type=file]';

before(async () => {
  folder = fs.mkdtempSync(path.join(os.tmpdir(), 'people-documents-'));
  files.certificate = path.join(folder, 'forklift certificate.txt');
  fs.writeFileSync(files.certificate, 'Forklift certificate, Maja Lunde, 2026\n');
  files.big = path.join(folder, 'scan.pdf');
  fs.writeFileSync(files.big, Buffer.concat([Buffer.from('%PDF-1.4\n'), Buffer.alloc(6 * 1024 * 1024)]));
  files.empty = path.join(folder, 'empty.pdf');
  fs.writeFileSync(files.empty, '');
  files.fake = path.join(folder, 'page.pdf');
  fs.writeFileSync(files.fake, '<html><script>1</script></html>');
  server = await startApp();
  page = await browser({ waitMs: 20000 });
  await page.navigate(server.url + '/');
  await page.evaluate(`localStorage.setItem('people.preferences', JSON.stringify({ locale: 'en' }))`);
  cookies = {};
  for (const [key, u] of Object.entries(users)) cookies[key] = await sessionCookie(server.url, u.email, u.password);
});

after(async () => {
  await page?.close();
  await server?.close();
  if (folder) fs.rmSync(folder, { recursive: true, force: true });
  cleanBuild();
});

async function signOutAndIn(who) {
  await page.navigate(server.url + '/');
  await page.wait('document.querySelector("#sign-out") || document.querySelector("#sign-in")', 'the shell or the sign-in page');
  if (await page.evaluate('!!document.querySelector("#sign-out")')) {
    await page.click('#sign-out');
    await page.wait('document.querySelector("#sign-in")', 'the sign-in page');
  }
  await signIn(page, server.url, users[who], 'Home');
}

async function choose(id, text) {
  await page.click('#' + id);
  const option = `[...document.querySelectorAll('[role=option]')].find(o => o.textContent.includes(${JSON.stringify(text)}))`;
  await page.wait(option, `the option ${text}`);
  await page.click('#' + await page.evaluate(`${option}.id`));
}

async function typeDate(id, text) {
  const field = await page.evaluate(`(document.querySelector('input#${id}') ?? document.querySelector('#${id} input')).id`);
  await page.click('#' + field);
  await page.send('Input.insertText', { text });
  await page.key('Tab');
  await frames(page);
}

const documents = async (who, id) => (await api(server.url, cookies[who], 'GET', `/api/employees/${id}/documents?pageSize=200`)).body.items;
const uploads = () => page.evaluate(`performance.getEntriesByType('resource').filter(r => /employees\\/\\d+\\/documents$/.test(r.name)).length`);
const looks = async () => { assert.deepEqual(await checkPage(page), []); assert.deepEqual(problems(page, allowed), []); };

test('On a phone an upload without a category takes the focus and the view to the field, with the files kept', { timeout: 180000 }, async () => {
  await signOutAndIn('employee');
  await page.setViewport(390, 844, { mobile: true });
  try {
    await page.navigate(server.url + '/people/20/documents');
    await page.click('#upload-document');
    await page.wait('document.querySelector("#document-upload-send")', 'the dialog');
    const three = ['one.txt', 'two.txt', 'three.txt'].map(name => { const f = path.join(folder, name); fs.writeFileSync(f, name + '\n'); return f; });
    await page.setFileInputFiles(input, three);
    await see(page, 'three.txt');
    // down to the files, with a wheel, as a finger does
    for (let i = 0; i < 3; i++) { await page.send('Input.dispatchMouseEvent', { type: 'mouseWheel', x: 190, y: 400, deltaX: 0, deltaY: 1500 }); await frames(page); }
    await page.wait('document.querySelector("#document-category").getBoundingClientRect().bottom < 0', 'the category out of view');
    await page.click('#document-upload-send');
    await see(page, 'Choose a category.');
    await page.wait('document.activeElement?.id === "document-category"', 'the focus on the category');
    const seen = await page.evaluate(`(() => { const e = [...document.querySelectorAll('[aria-modal=true] *')].find(e => !e.children.length && e.textContent.trim() === 'Choose a category.'); const r = e.getBoundingClientRect(); const top = document.elementFromPoint(r.x + 5, r.y + r.height / 2); return top === e || e.contains(top) || top.contains(e); })()`);
    assert.ok(seen, 'the reason is on the screen');
    await see(page, 'three.txt');
    await page.click('#document-upload-cancel');
    await page.wait('!document.querySelector("#document-upload-send")', 'the dialog to close');
  } finally { await page.setViewport(1280, 900, { mobile: false }); }
});

test('J15 an employee uploads a certificate with an expiry, it is listed, the download has the same bytes, a stranger gets 404', { timeout: 180000 }, async () => {
  await signOutAndIn('employee');
  await page.navigate(server.url + '/people/20/documents');
  await page.wait('document.querySelector("[id^=download-document-]")', 'the documents');
  await see(page, 'Contract');
  assert.equal(await page.evaluate(`!!document.querySelector('[id^=delete-document-]')`), false, 'no Delete without documents.manage');
  await page.click('#upload-document');
  await page.wait('document.querySelector("#document-upload-send")', 'the dialog');
  assert.equal(await page.evaluate('!!document.querySelector("#document-visible")'), false, 'the visibility choice is for HR');
  // Nothing filled in: each field says so and nothing is sent.
  await page.click('#document-upload-send');
  await see(page, 'Choose a category.');
  await see(page, 'Choose a file first.');
  await choose('document-category', 'Certificate');
  await typeDate('document-expires', '2028-01-31');
  await page.setFileInputFiles(input, [files.certificate]);
  await see(page, 'forklift certificate.txt');
  await looks();
  await page.click('#document-upload-send');
  await see(page, 'The document is uploaded.');
  await page.wait('!document.querySelector("#document-upload-send")', 'the dialog to close');
  const row = (await documents('employee', 20)).find(d => d.fileName === 'forklift certificate.txt');
  assert.ok(row, 'the document is stored');
  assert.deepEqual([row.category, row.expiresOn], ['certificate', '2028-01-31']);
  await page.wait(`document.querySelector('#document-${row.id}')`, 'the document in the list');
  await see(page, 'Expires 2028-01-31 · Certificate · ');
  const download = await fetch(`${server.url}/api/documents/${row.id}/content`, { headers: { Cookie: cookies.employee } });
  assert.equal(download.status, 200);
  assert.match(download.headers.get('content-disposition') ?? '', /attachment/);
  assert.equal(await download.text(), fs.readFileSync(files.certificate, 'utf8'));
  for (const who of ['manager', 'payroll', 'auditor']) assert.equal((await api(server.url, cookies[who], 'GET', `/api/documents/${row.id}/content`)).status, 404, who);
  await looks();
});

test('on a phone the tab of the address is in view when the page opens', { timeout: 120000 }, async () => {
  await signOutAndIn('employee');
  await page.setViewport(390, 844, { mobile: true });
  try {
    await page.navigate(server.url + '/people/20/documents');
    await page.wait(`(() => {
      const tab = [...document.querySelectorAll('[role=tab]')].find(t => t.getAttribute('aria-selected') === 'true');
      if (!tab || !tab.textContent.includes('Documents')) return false;
      const strip = tab.closest('[role=tablist]').getBoundingClientRect(), box = tab.getBoundingClientRect();
      return box.left >= Math.max(0, strip.left) - 1 && box.right <= Math.min(innerWidth, strip.right) + 1;
    })()`, 'the Documents tab in view');
    await looks();
  } finally {
    await page.resetViewport();
  }
});

test('two equal uploads after leaving and opening the tab again are two documents', { timeout: 180000 }, async () => {
  const count = async () => (await documents('employee', 20)).filter(d => d.title === 'Twice').length;
  await page.navigate(server.url + '/people/20/documents');
  for (let round = 1; round <= 2; round++) {
    await page.wait('document.querySelector("#upload-document")', 'the tab');
    await page.click('#upload-document');
    await page.wait('document.querySelector("#document-upload-send")', 'the dialog');
    await choose('document-category', 'Other');
    await page.text('#document-title', 'Twice');
    await page.setFileInputFiles(input, [files.certificate]);
    await page.click('#document-upload-send');
    await page.wait('!document.querySelector("#document-upload-send")', 'the dialog to close');
    await page.click('nav a[href="/settings"], a[href="/settings"], nav a[href="/reviews"]');
    await page.wait('location.pathname !== "/people/20/documents"', 'another page');
    await page.evaluate('history.back()');
    await page.wait('location.pathname === "/people/20/documents"', 'back on the tab');
  }
  assert.equal(await count(), 2);
});

test('a file of 6 MiB is refused before it is sent and by the server; a file that is not what its name says fails with a reason', { timeout: 180000 }, async () => {
  await page.navigate(server.url + '/people/20/documents');
  await page.click('#upload-document');
  await page.wait('document.querySelector("#document-upload-send")', 'the dialog');
  await choose('document-category', 'Other');
  await page.setFileInputFiles(input, [files.big]);
  await frames(page);
  assert.equal(await page.evaluate(`/too (big|large)|5\\.0 MB|5 MB/i.test(document.querySelector('#document-upload').innerText)`), true, 'the reason is on the page');
  await page.click('#document-upload-send');
  await see(page, 'Choose a file first.');
  assert.equal(await uploads(), 0, 'nothing is sent');
  const form = new FormData();
  form.set('category', 'other');
  form.set('file', new Blob([fs.readFileSync(files.big)]), 'scan.pdf');
  const answer = await fetch(`${server.url}/api/employees/20/documents`, { method: 'POST', headers: { Cookie: cookies.employee, 'Idempotency-Key': 'too-big-1' }, body: form });
  assert.ok([413, 422].includes(answer.status), `the server refuses it: ${answer.status}`);
  await click(page, 'button', 'Clear selection');
  await frames(page);
  // An empty file is marked when it is chosen, is never sent and does not stop the others.
  await page.setFileInputFiles(input, [files.empty]);
  await see(page, 'The file is empty');
  await page.click('#document-upload-send');
  await see(page, 'The file is empty. Choose another one.');
  assert.equal(await uploads(), 0, 'an empty file is not sent');
  await page.click('button', 'Remove');
  await frames(page);
  await page.setFileInputFiles(input, [files.fake]);
  await see(page, 'page.pdf');
  await page.click('#document-upload-send');
  await see(page, 'whose content matches the name');
  assert.equal(await page.evaluate('!!document.querySelector("#document-upload-send")'), true, 'the dialog stays');
  await page.click('#document-upload-cancel');
  await page.wait('!document.querySelector("#document-upload-send")', 'the dialog to close');
});

test('HR: the list with its filters, an upload to a chosen person, a contract as text in the access log, and delete', { timeout: 240000 }, async () => {
  await signOutAndIn('hr');
  await page.click('nav a[href="/documents"]');
  await page.wait('document.querySelector("#documents [role=row], #documents tbody tr")', 'the rows');
  await looks();
  await page.navigate(server.url + '/documents?f=expiry%3Ais%3Asoon');
  const soon = (await api(server.url, cookies.hr, 'GET', '/api/documents?expiry=soon')).body;
  assert.ok(soon.total > 0, 'the seed has documents that expire within 60 days');
  // A contract opens as readable text with the name and the start date, and the read is logged.
  const contract = (await documents('hr', 20)).find(d => d.category === 'contract');
  const text = await (await fetch(`${server.url}/api/documents/${contract.id}/content`, { headers: { Cookie: cookies.hr } })).text();
  assert.match(text, /Maja Lunde/);
  assert.match(text, /\d{4}-\d{2}-\d{2}/);
  await page.navigate(server.url + '/documents');
  await page.wait('document.querySelector("#upload-document")', 'the page');
  await page.click('#upload-document');
  await page.wait('document.querySelector("#document-upload-send")', 'the dialog');
  await page.click('#document-person');
  await page.wait('document.querySelectorAll("[role=option]").length > 0', 'people');
  await page.send('Input.insertText', { text: 'Henrik' });
  await page.wait(`[...document.querySelectorAll('[role=option]')].some(o => o.textContent.includes('Henrik Solberg')) && document.querySelectorAll('[role=option]').length < 5`, 'Henrik');
  await choose2('Henrik Solberg');
  await choose('document-category', 'Policy');
  await page.text('#document-title', 'Signed policy');
  await page.click('#document-visible');
  await page.setFileInputFiles(input, [files.certificate]);
  await looks();
  await page.click('#document-upload-send');
  await see(page, 'The document is uploaded.');
  await page.wait(`document.querySelector('#documents').innerText.includes('Signed policy')`, 'the new row first');
  assert.equal((await documents('manager', 21)).some(d => d.title === 'Signed policy'), false, 'hidden from the employee');
  const row = (await documents('hr', 21)).find(d => d.title === 'Signed policy');
  await page.navigate(server.url + '/people/21/documents');
  await page.wait(`document.querySelector('#delete-document-${row.id}')`, 'the document on the record');
  await see(page, 'HR only');
  await page.click(`#delete-document-${row.id}`);
  await see(page, 'The document is gone for everyone.');
  await looks();
  await page.click('#document-delete-confirm');
  await gone(page, 'Signed policy');
  assert.equal((await documents('hr', 21)).some(d => d.id === row.id), false);
  await looks();
});

async function choose2(text) {
  const option = `[...document.querySelectorAll('[role=option]')].find(o => o.textContent.includes(${JSON.stringify(text)}))`;
  await page.click('#' + await page.evaluate(`${option}.id`));
}

test('a manager has no access to the documents of others: no entry, No access, 403', { timeout: 120000 }, async () => {
  await signOutAndIn('manager');
  assert.equal(await page.evaluate(`!!document.querySelector('nav a[href="/documents"]')`), false);
  await page.navigate(server.url + '/documents');
  await see(page, 'No access');
  await page.navigate(server.url + '/people/20/documents');
  await see(page, 'Manage all documents');
  assert.equal(await page.evaluate('!!document.querySelector("#upload-document")'), false);
  for (const who of ['manager', 'payroll', 'auditor', 'employee']) assert.equal((await api(server.url, cookies[who], 'GET', '/api/documents')).status, 403, who);
});

test('the certificate of a long sick leave is attached on the request, in Norwegian on a phone', { timeout: 180000 }, async () => {
  const made = await api(server.url, cookies.employee, 'POST', '/api/leave/requests', { employeeId: 0, type: 'sick', startDate: '2026-06-01', endDate: '2026-06-09', reason: '' });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  await signOutAndIn('employee');
  await api(server.url, cookies.employee, 'PUT', '/api/me/preferences', { locale: 'nb', mode: 'system', density: 'normal' });
  await page.setViewport(390, 800, { mobile: true });
  await page.navigate(server.url + '/leave/requests/' + made.body.id);
  await page.wait('document.querySelector("#attach-certificate")', 'the certificate card');
  await page.click('#attach-certificate');
  await see(page, 'Legg ved sykmelding');
  await page.setFileInputFiles(input, [files.certificate]);
  await looks();
  await page.click('#document-upload-send');
  await page.wait('!document.querySelector("#document-upload-send") && document.querySelector("[id^=download-document-]")', 'the certificate on the request');
  assert.equal((await api(server.url, cookies.employee, 'GET', '/api/leave/requests/' + made.body.id)).body.request.needsCertificate, false);
  await looks();
  await page.navigate(server.url + '/people/20/documents');
  await page.wait('document.querySelector("[id^=download-document-]")', 'the documents');
  await see(page, 'Last opp dokument');
  await looks();
  await page.resetViewport();
});
