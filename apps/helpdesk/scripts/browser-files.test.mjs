import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, cleanBuild, api, sessionCookie, checkPage, problems } from './server.mjs';

// S41: files on replies and new tickets. J18 sends a text file and a picture with a reply and
// reads the same bytes back; the rest is refusals, the new-ticket form and the reader's side.
let server;
let page;
let dir;
const file = {};

// A real 2 x 2 PNG.
const PNG = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAIAAAACCAIAAAD91JpzAAAAEklEQVR4nGP4z8DwHwyBNBgAAEnoB/mPDLZlAAAAAElFTkSuQmCC', 'base64');

before(async () => {
  dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-helpdesk-files-'));
  const write = (name, bytes) => { file[name] = path.join(dir, name); fs.writeFileSync(file[name], bytes); };
  write('gateway log.txt', '09:14 ERROR signature mismatch\n09:15 æøå\n');
  write('picture.png', PNG);
  write('fake.png', 'this is no picture <html>');
  write('extra.csv', 'a,b\n1,2\n');
  write('huge.txt', 'x'.repeat(2_100_000));
  write('web.txt', '<!DOCTYPE html><html><body>page</body></html>');
  server = await startApp();
  page = await browser({ waitMs: 30000 });
});

after(async () => {
  await page?.close();
  await server?.close();
  cleanBuild();
  fs.rmSync(dir, { recursive: true, force: true, maxRetries: 5, retryDelay: 100 });
});

async function openAs(role, route) {
  const cookie = await sessionCookie(server.url, `${role}@helpdesk.test`, `helpdesk-${role}-1`);
  const [name, value] = cookie.split('=');
  await page.send('Network.clearBrowserCookies');
  await page.send('Network.setCookie', { name, value, url: server.url });
  await page.send('Page.navigate', { url: server.url + route });
  await page.send('Page.bringToFront');
  await page.wait(`location.origin === ${JSON.stringify(new URL(server.url).origin)} && document.readyState === "complete" && !!document.querySelector("h1")`, 'the page');
  return cookie;
}

const text = selector => page.evaluate(`document.querySelector(${JSON.stringify(selector)})?.innerText || ''`);
const has = (selector, words) => page.wait(`(document.querySelector(${JSON.stringify(selector)})?.innerText || '').includes(${JSON.stringify(words)})`, `${words} in ${selector}`);
const PICK = '#composer input[type=file]';
const button = (scope, words) => `Array.from(document.querySelectorAll('${scope} button')).find(b => b.innerText.trim().startsWith(${JSON.stringify(words)}))`;

async function makeTicket(cookie, subject) {
  const made = await api(server.url, cookie, 'POST', '/api/tickets', { subject, body: 'Something is wrong.', priority: 'normal', channel: 'email', customerId: 2, queueId: 1, tags: [] });
  assert.equal(made.status, 201, JSON.stringify(made.body));
  return made.body.ticket.id;
}

async function write(words) {
  await page.click('#reply-body');
  await page.send('Input.insertText', { text: words });
}

test('J18: a text file and a picture go with a reply, survive a reload before it, and come back with the same bytes', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  await page.setViewport(1280, 1000, { mobile: false });
  const cookie = await sessionCookie(server.url, 'agent@helpdesk.test', 'helpdesk-agent-1');
  const id = await makeTicket(cookie, 'J18 files');
  await openAs('agent', `/tickets/${id}`);
  await page.wait('!!document.querySelector("#attach-files")', 'the button');
  await page.click('#attach-files');
  await page.wait('document.activeElement?.id === "reply-files-choose"', 'focus on the file chooser');
  await page.setFileInputFiles(PICK, [file['gateway log.txt'], file['picture.png'], file['extra.csv']]);
  await page.wait('document.querySelectorAll("#composer button[id^=reply-files-][id$=-remove]").length === 3 && !/uploading/i.test(document.querySelector("#reply-files").innerText)', 'three rows');
  const unsent = async () => (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.unsent.map(f => f.name);
  await page.wait('/completed|uploaded|complete/i.test(document.querySelector("#reply-files").innerText)', 'the state of the rows');
  assert.deepEqual((await unsent()).sort(), ['extra.csv', 'gateway log.txt', 'picture.png']);

  // Removing one deletes it on the server and moves focus to a neighbour, not to the page.
  await page.evaluate(`Array.from(document.querySelectorAll('#composer li, #composer [role=listitem], #composer tr')).find(r => r.innerText.includes('extra.csv')).querySelector('button[id$=-remove]').click()`);
  await page.wait('!document.querySelector("#composer").innerText.includes("extra.csv")', 'the row to go');
  await page.wait('document.activeElement !== document.body && !!document.activeElement.closest("#composer")', 'focus stays in the reply box');
  for (let i = 0; i < 40 && (await unsent()).length !== 2; i++) await new Promise(r => setTimeout(r, 100));
  assert.deepEqual((await unsent()).sort(), ['gateway log.txt', 'picture.png']);

  await page.send('Page.reload');
  await has('#composer', 'gateway log.txt');
  await has('#composer', 'picture.png');
  await write('Here are the log and a picture.');
  await page.click('#send-reply-main');
  await has('#conversation', 'Here are the log and a picture.');
  await page.wait('!!document.querySelector("#attach-files")', 'the file list is closed again');
  const sent = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body;
  const files = sent.messages.at(-1).attachments;
  assert.deepEqual(files.map(f => [f.name, f.mime]).sort(), [['gateway log.txt', 'text/plain'], ['picture.png', 'image/png']]);
  assert.deepEqual(sent.unsent, []);

  const log = files.find(f => f.name === 'gateway log.txt');
  await page.wait(`!!document.querySelector('a#attachment-${log.id}[download]')`, 'the download link');
  const back = await page.evaluate(`fetch(document.querySelector('#attachment-${log.id}').href).then(r => r.text())`);
  assert.equal(back, fs.readFileSync(file['gateway log.txt'], 'utf8'), 'the same bytes');
  await page.evaluate('document.querySelector("#conversation img").scrollIntoView()');
  await page.wait('document.querySelector("#conversation img")?.naturalWidth === 2', 'the picture is drawn');
  assert.equal(await page.evaluate('document.querySelector("#conversation img").alt'), 'picture.png');
  assert.equal(await page.evaluate('document.querySelector("#conversation img").width'), 2, 'a small picture keeps its size');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page), []);
});

test('Refusals: too large and of a wrong kind say why, and the reply waits until the file is removed', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, 'agent@helpdesk.test', 'helpdesk-agent-1');
  const id = await makeTicket(cookie, 'S41 refusals');
  await openAs('agent', `/tickets/${id}`);
  await page.wait('!!document.querySelector("#attach-files")', 'the button');
  await page.click('#attach-files');
  await page.setFileInputFiles(PICK, [file['huge.txt']]);
  await has('#composer', 'huge.txt');
  await has('#reply-files', 'File is too large');
  assert.deepEqual((await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.unsent, [], 'nothing was sent');
  await page.evaluate(`${button('#reply-files', 'Clear')}.click()`);
  await page.wait('!document.querySelector("#composer").innerText.includes("huge.txt")', 'the selection to be cleared');

  // The browser believes the name; the server reads the first bytes.
  await page.setFileInputFiles(PICK, [file['web.txt']]);
  await has('#composer', 'Attach an image (PNG, JPEG, GIF, WebP), a PDF or a text file.');
  await write('A reply');
  await page.click('#send-reply-main');
  await has('#composer', 'A file was not uploaded. Try again or remove it.');
  assert.equal((await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.messages.length, 1, 'the reply waits');
  await page.click('#composer button[id^=reply-files-][id$=-remove]');
  await page.wait('!document.querySelector("#composer").innerText.includes("web.txt")', 'the row to go');
  await page.click('#send-reply-main');
  await has('#conversation', 'A reply');
  assert.deepEqual(problems(page, /status of 422/), []);
});

test('Offline: an upload that fails keeps its row, and Retry sends it', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, 'agent@helpdesk.test', 'helpdesk-agent-1');
  const id = await makeTicket(cookie, 'S41 offline');
  await openAs('agent', `/tickets/${id}`);
  await page.wait('!!document.querySelector("#attach-files")', 'the button');
  await page.click('#attach-files');
  await page.setOffline(true);
  await page.setFileInputFiles(PICK, [file['extra.csv']]);
  await page.wait('!!document.querySelector("#composer button[id^=reply-files-][id$=-retry]")', 'Retry');
  await page.setOffline(false);
  await page.click('#composer button[id^=reply-files-][id$=-retry]');
  await page.wait('!document.querySelector("#composer button[id^=reply-files-][id$=-retry]") && /1 completed|completed/i.test(document.querySelector("#reply-files").innerText)', 'the file to arrive');
  const unsent = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body.unsent;
  assert.deepEqual(unsent.map(f => f.name), ['extra.csv'], 'once');
  assert.deepEqual(problems(page, /INTERNET_DISCONNECTED|Failed to load/), []);
});

test('New ticket: a file goes with the customer\'s message, in Norwegian on a phone', { timeout: 120000 }, async () => {
  page.errors.length = 0;
  await page.setViewport(390, 844, { mobile: true });
  const cookie = await openAs('lead', '/tickets/new');
  await api(server.url, cookie, 'PUT', '/api/preferences', { locale: 'nb', mode: 'light', density: 'comfortable' });
  await openAs('lead', '/tickets/new');
  await page.setFileInputFiles('#new-ticket-form input[type=file]', [file['extra.csv']]);
  await page.wait('!!document.querySelector("button[id^=new-ticket-files-][id$=-remove]")', 'the row');
  assert.ok(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), 'no sideways scroll');
  const label = words => `(() => { const l = Array.from(document.querySelectorAll('label')).find(x => x.textContent.trim().startsWith(${JSON.stringify(words)})); return l.control || document.getElementById(l.htmlFor); })()`;
  const typeIn = async (words, value) => { await page.evaluate(`${label(words)}.focus()`); await page.send('Input.insertText', { text: value }); };
  const choose = async (words, option) => {
    await page.evaluate(`${label(words)}.click()`);
    const found = `Array.from(document.querySelectorAll('[role=option]')).find(o => o.innerText.trim().startsWith(${JSON.stringify(option)}))`;
    await page.wait(`!!${found}`, option);
    await page.evaluate(`${found}.click()`);
  };
  await typeIn('Emne', 'Sak med vedlegg');
  await page.evaluate(`${label('Kunde')}.click()`);
  await page.wait('!!document.querySelector("[role=option]")', 'the customers');
  await page.evaluate('document.querySelector("[role=option]").click()');
  await choose('Kanal', 'E-post');
  await choose('Prioritet', 'Normal');
  await choose('Kø', 'Billing');
  await typeIn('Beskrivelse', 'Se vedlagt fil.');
  await page.click('#new-ticket-submit');
  await page.wait('/^\\/tickets\\/\\d+$/.test(location.pathname)', 'the new ticket');
  const id = await page.evaluate('location.pathname.split("/").pop()');
  await page.wait('!!document.querySelector("#conversation a[id^=attachment-]")', 'the file in the conversation');
  const made = (await api(server.url, cookie, 'GET', `/api/tickets/${id}`)).body;
  assert.deepEqual([made.messages[0].authorKind, made.messages[0].attachments.map(f => f.name)], ['customer', ['extra.csv']]);
  assert.ok(await page.evaluate('document.documentElement.scrollWidth <= innerWidth'), 'no sideways scroll on the ticket');
  assert.deepEqual(await checkPage(page), []);
  assert.deepEqual(problems(page), []);
  await api(server.url, cookie, 'PUT', '/api/preferences', { locale: 'en', mode: 'light', density: 'comfortable' });
  await page.setViewport(1280, 1000, { mobile: false });
});

test('Observer: reads the files of a ticket and has no way to attach one', { timeout: 60000 }, async () => {
  page.errors.length = 0;
  const cookie = await sessionCookie(server.url, 'lead@helpdesk.test', 'helpdesk-lead-1');
  const list = (await api(server.url, cookie, 'GET', '/api/tickets?q=Charged+twice+for+the+November')).body.items;
  let found;
  for (const t of list) {
    const d = (await api(server.url, cookie, 'GET', `/api/tickets/${t.id}`)).body;
    if (d.messages.some(m => m.attachments.length)) { found = d; break; }
  }
  assert.ok(found, 'the fixture has a file');
  await openAs('observer', `/tickets/${found.ticket.id}`);
  const first = found.messages.flatMap(m => m.attachments)[0];
  await page.wait(`!!document.querySelector('#attachment-${first.id}')`, 'the link');
  const status = await page.evaluate(`fetch(document.querySelector('#attachment-${first.id}').href).then(r => r.status)`);
  assert.equal(status, 200);
  assert.ok(!(await page.evaluate('!!document.querySelector("#attach-files")')), 'no button');
  assert.ok(!(await text('#composer')).includes('Attach files'));
  assert.deepEqual(problems(page), []);
});
