// Fleet browser cases of F31: C9 (Norwegian from the switch, still so after reload and a new
// sign-in, with messages of the client and the server), C10 (dark and compact persist), a sweep of
// every navigation entry in Norwegian, dark and compact, and the person's own password.
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, api, apiSignIn, see, goto, signIn, signOut, press, checkPage, problems, switchTo, dayAt } from './server.mjs';

let server;
let page;

before(async () => {
  server = await startApp();
  page = await browser({ waitMs: 30000 });
}, { timeout: 560000 });

after(async () => {
  const within = (job, ms) => Promise.race([job, new Promise(resolve => setTimeout(resolve, ms))]);
  await within(page?.close(), 40000);
  await within(server?.close(), 40000);
}, { timeout: 120000 });

const refusals = /status of 40[1-9]|status of 422/;
const heading = text => page.wait(`Array.from(document.querySelectorAll('h1')).some(h => h.textContent.trim() === ${JSON.stringify(text)})`, `the heading ${text}`);
// the saved choice, read back from the server: a reload right after the click may come before it
const saved = async (person, wanted) => {
  const cookie = await apiSignIn(server.url, person);
  for (let i = 0; ; i++) {
    const now = (await api(server.url, cookie, 'GET', '/api/session')).body.preferences;
    if (Object.entries(wanted).every(([key, value]) => now[key] === value)) return cookie;
    assert.ok(i < 60, `the preferences are saved: ${JSON.stringify(now)}`);
    await new Promise(resolve => setTimeout(resolve, 100));
  }
};
const field = async (id, text) => { await page.click('#' + id); await page.key('a', process.platform === 'darwin' ? 4 : 2); await page.send('Input.insertText', { text }); };

test('C9 Norwegian: navigation, headings, both kinds of message, dates and amounts, kept over reload and sign-in', { timeout: 240000 }, async () => {
  await signIn(page, server.url, people.dana, '/settings');
  await heading('Settings');
  await press(page, 'main button', /^Norsk$/);
  await heading('Innstillinger');
  await press(page, 'nav a', /^Ordrer/);
  await heading('Ordrer');
  const dana = await saved(people.dana, { locale: 'nb' });
  await goto(page, server.url + '/orders/new');
  await heading('Ny ordre');
  assert.equal(await page.evaluate('document.documentElement.lang'), 'nb');
  await press(page, 'main button', /^Opprett/);
  await page.wait('/Må fylles ut|Påkrevd|Velg /.test(document.querySelector("main").innerText)', 'a message of the client');
  // a message of the server: the browser asks in English, the saved language wins
  await goto(page, server.url + '/settings');
  await heading('Innstillinger');
  await field('own-password-current', 'wrong-password');
  await field('own-password-new', 'another-long-one');
  await field('own-password-repeat', 'another-long-one');
  await page.click('#password-change');
  await see(page, 'Det nåværende passordet er feil.');
  const order = (await api(server.url, dana, 'GET', '/api/orders?status=delivered&window=all&pageSize=1')).body.items[0];
  await goto(page, `${server.url}/orders/${order.id}`);
  await page.wait(`/\\d\\d\\.\\d\\d\\.20\\d\\d/.test(document.querySelector('main').innerText)`, 'a Norwegian date');
  await page.wait(`/\\d,\\d\\d\\s*(kr|NOK)|(kr|NOK)\\s*\\d+,\\d\\d/.test(document.querySelector('main').innerText)`, 'a Norwegian amount');
  const csv = await fetch(server.url + '/api/orders/export.csv?status=new', { headers: { cookie: dana, 'Accept-Language': 'en-GB' } });
  assert.match(await csv.text(), /Leveringsdato/);
  await signOut(page);
  await signIn(page, server.url, people.dana, '/customers');
  await heading('Kunder');
  assert.deepEqual(problems(page, refusals), []);
});

test('C10 dark and compact persist, and every navigation entry is right in Norwegian, dark and compact', { timeout: 300000 }, async () => {
  await signOut(page);
  await signIn(page, server.url, people.ada, '/settings');
  await heading('Settings'); // the language of the browser, until this person chooses: not that of the one before
  await press(page, 'main button', /^Norsk$/);
  await press(page, 'main button', /^Mørk$/);
  await press(page, 'main button', /^Kompakt$/);
  await saved(people.ada, { locale: 'nb', mode: 'dark', density: 'compact' });
  await goto(page, server.url + '/settings');
  await heading('Innstillinger');
  const brightness = await page.evaluate(`getComputedStyle(document.body).backgroundColor.match(/\\d+/g).slice(0, 3).reduce((a, b) => a + Number(b), 0)`);
  assert.ok(brightness < 200, `a dark page background (${brightness})`);
  const entries = await page.evaluate(`Array.from(document.querySelectorAll('nav a')).map(a => [a.getAttribute('href'), a.textContent.trim()])`);
  assert.ok(entries.length >= 17, `the navigation of an administrator has ${entries.length} entries`);
  const english = /\b(the|and|of|with|created|orders|routes|vehicles|drivers|customers|published|delivered|failed|cancelled|signed|due|late|yes|no|all|new|search|rows)\b/i;
  const found = [];
  for (const [href, label] of entries) {
    await goto(page, server.url + href);
    await page.wait('!document.querySelector("main [aria-busy=true]") && document.querySelectorAll("h1").length === 1', `${href} to load`);
    if (/Siden finnes ikke|ikke tilgjengelig/.test(await page.evaluate('document.querySelector("main").innerText'))) found.push(`${href} (${label}) leads nowhere`);
    for (const issue of await checkPage(page)) found.push(`${href}: ${issue}`);
    const lines = await page.evaluate(`document.querySelector('main').innerText.split(/[\\n\\t]+/).map(s => s.trim())`);
    for (const line of lines.filter(l => english.test(l))) found.push(`${href}: English text "${line.slice(0, 80)}"`);
  }
  assert.deepEqual(found, []);
  assert.deepEqual(problems(page, refusals), []);
});

test('F31 the own password: two that differ, then a change that ends the other sessions', { timeout: 120000 }, async () => {
  const elsewhere = await apiSignIn(server.url, people.vera);
  await signOut(page);
  await signIn(page, server.url, people.vera, '/settings');
  await press(page, 'main button', /^English$/);
  await heading('Settings');
  await see(page, 'viewer@fleet.test');
  await field('own-password-current', people.vera.password);
  await field('own-password-new', 'vera-second-one');
  await field('own-password-repeat', 'vera-second-two');
  await page.click('#password-change');
  await see(page, 'The passwords are not the same.');
  await field('own-password-repeat', 'vera-second-one');
  await page.click('#password-change');
  await page.wait('!!document.querySelector("#password-changed")', 'the notice');
  assert.equal((await api(server.url, elsewhere, 'GET', '/api/session')).status, 401, 'the other session ended');
  await goto(page, server.url + '/orders');
  await heading('Orders');
  assert.equal((await api(server.url, '', 'POST', '/api/session', { email: people.vera.email, password: people.vera.password })).status, 401);
  assert.deepEqual(problems(page, refusals), []);
});

test('fleet-f1-3, f1-4, f1-8, f1-9 rows, roles, the publish question and report days are Norwegian too', { timeout: 240000 }, async () => {
  const ada = await apiSignIn(server.url, people.ada);
  const vera = (await api(server.url, ada, 'GET', '/api/users?q=viewer&pageSize=50')).body.items.find(u => u.email === people.vera.email);
  const made = await api(server.url, ada, 'PUT', '/api/users/' + vera.id, { email: vera.email, name: vera.name, role: 'mechanic', driverId: null, depotIds: [], version: vera.version });
  assert.equal(made.status, 200, JSON.stringify(made.body));
  const names = () => page.evaluate('Array.from(document.querySelectorAll("main *, [aria-live]")).map(e => (e.getAttribute("aria-label") ?? "") + " " + e.textContent.slice(0, 200)).join("|")');

  await switchTo(page, server.url, people.mats, '/customers/2/edit');
  if (await page.evaluate('document.documentElement.lang') !== 'nb') await page.click('#language-toggle');
  await page.wait('!!document.querySelector("#customer-addresses-1-postal-code")', 'the customer form');
  await page.text('#customer-addresses-1-postal-code', '9');
  await page.click('#form-save');
  await see(page, 'Adresse 1, Postnummer');
  assert.equal((await names()).match(/address \d/i), null);

  await goto(page, server.url + '/work-orders/new');
  await press(page, 'button', /^(Leave|Forlat)/).catch(() => {});
  await press(page, 'main button', /^Legg til linje/);
  await page.click('#form-save');
  await see(page, 'Linje 1, Beskrivelse');
  assert.equal((await names()).match(/\bline \d/i), null);

  await goto(page, server.url + '/reports/on-time');
  await see(page, 'Punktlighet etter gruppe');
  await page.wait('document.querySelectorAll("main table tbody tr").length > 3', 'the days');
  assert.doesNotMatch(await page.evaluate('document.querySelector("main").innerText'), /\d{4}-\d\d-\d\d/);

  await goto(page, server.url + '/plan/' + dayAt(1));
  await page.click('#plan-publish');
  await see(page, 'kontrolleres, og de gyldige publiseres');
  await page.click('#plan-publish-dialog-cancel').catch(() => page.key('Escape'));

  await goto(page, server.url + '/audit?entity=user');
  // the newest rows are Mats' own sign-in and language: the edit is found by its action
  const row = (await api(server.url, ada, 'GET', '/api/audit?entity=user&pageSize=50')).body.items.find(e => e.action === 'user.update');
  await page.click('#audit-open-' + row.id);
  await page.wait('/Leser[^]*Mekaniker/.test(document.querySelector("[role=dialog]")?.innerText ?? "")', 'the roles in words');
});
