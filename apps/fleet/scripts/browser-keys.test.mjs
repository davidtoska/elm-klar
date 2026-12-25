// Fleet browser cases of F32: every shortcut and its help, the command palette with the server's
// search, the search page, C11 (one journey with keys only), C13 in full (a draft kept over a
// session end, and not for another person) and C14 (390 px).
import test, { before, after } from 'node:test';
import assert from 'node:assert/strict';
import { browser } from '../../../scripts/lib/browser.mjs';
import { startApp, people, api, apiSignIn, see, goto, signIn, signOut, press, checkPage, problems, tagAt, dayAt, backAndStay, switchTo } from './server.mjs';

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
const at = path => page.wait(`location.pathname + location.search === ${JSON.stringify(path)}`, `the address ${path}`);
const heading = text => page.wait(`Array.from(document.querySelectorAll('h1')).some(h => h.textContent.includes(${JSON.stringify(text)}))`, `the heading ${text}`);
const focused = () => page.evaluate('document.activeElement.id');
const type = text => page.send('Input.insertText', { text });
const dialogOpen = () => page.evaluate(`!!document.querySelector('[role=dialog], dialog[open]')`);
// Tab until the focused element matches, as a person with a keyboard does.
const tabTo = async (matches, what, back = false) => {
  for (let i = 0; i < 120; i++) {
    if (await page.evaluate(`(e => ${matches})(document.activeElement)`)) return;
    await page.key('Tab', back ? 8 : 0);
  }
  assert.fail(`Tab never reached ${what}; focus is on ${await page.evaluate('document.activeElement.outerHTML.slice(0, 200)')}`);
};
const credentials = async person => {
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
  await page.text('#sign-in-email', person.email);
  await page.click('input[type=password]');
  await type(person.password);
  await page.click('#sign-in');
  await page.wait('!document.querySelector("#sign-in-email")', 'the sign-in form to go');
};

test('F32 every shortcut goes where the help says, and the help lists them', { timeout: 240000 }, async () => {
  await signIn(page, server.url, people.dana, '/settings');
  await heading('Settings');
  for (const [key, path, title] of [['o', '/orders', 'Orders'], ['p', `/plan/${dayAt(1)}`, 'Day plan'], ['d', `/dispatch/${dayAt(0)}`, 'Dispatch'], ['e', '/exceptions', 'Exceptions'], ['s', '/schedule', 'Shift schedule'], ['r', '/reports/on-time', 'On-time']]) {
    await page.key('g'); await page.key(key);
    await page.wait(`location.pathname === ${JSON.stringify(path)}`, `g ${key} to go to ${path}`);
    await heading(title);
    assert.notEqual(await page.evaluate('document.activeElement.tagName'), 'BODY', `focus is in the page after g ${key}`);
  }
  // the day keys
  await page.key('g'); await page.key('p');
  await page.wait(`location.pathname === "/plan/${dayAt(1)}"`, 'tomorrow');
  await page.key(']');
  await page.wait(`location.pathname === "/plan/${dayAt(2)}"`, 'the next day');
  await page.key('[');
  await page.wait(`location.pathname === "/plan/${dayAt(1)}"`, 'the previous day');
  await page.key('g'); await page.key('d');
  await page.key('[');
  await page.wait(`location.pathname === "/dispatch/${dayAt(-1)}"`, 'the day before on the board');
  // the search field of a list, where a letter is a letter
  await page.key('g'); await page.key('o');
  await heading('Orders');
  await page.wait('!!document.querySelector("#orders-search")', 'the list');
  await page.key('/');
  await page.wait('document.activeElement.id === "orders-search"', 'focus in the search field');
  await page.key('n');
  assert.equal(await page.evaluate('location.pathname'), '/orders', 'n in a field is only a letter');
  await page.key('Escape');
  await page.click('h1');
  await page.key('n');
  await at('/orders/new');
  await page.click('h1');
  // the help
  await page.key('?');
  await see(page, 'Keyboard shortcuts');
  const help = await page.evaluate(`document.querySelector('[role=dialog], dialog[open]').innerText`);
  for (const line of ['Orders', 'Day plan for tomorrow', 'Dispatch', 'Exceptions', 'Shift schedule', 'On-time', 'New order', 'Open the command palette', 'Show the keyboard shortcuts']) assert.ok(help.includes(line), `the help lists ${line}: ${help}`);
  await page.key('Escape');
  for (let i = 0; await dialogOpen(); i++) { assert.ok(i < 40, 'the help closes'); await new Promise(r => setTimeout(r, 50)); }
  assert.deepEqual(problems(page, refusals), []);
});

test('F32 the exception queue: a acknowledges, g r goes to the reports and resolves nothing', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const queue = async () => (await api(server.url, cookie, 'GET', '/api/exceptions?pageSize=100')).body;
  const before = await queue();
  const open = before.items.find(item => item.status === 'open');
  await goto(page, server.url + '/exceptions');
  await page.click(`#exception-queue-item-${open.id}`);
  await page.wait('!!document.querySelector("#exception-resolve")', 'the detail');
  await page.click(`#exception-queue-item-${open.id}`);
  await page.key('g'); await page.key('r');
  await page.wait('location.pathname === "/reports/on-time"', 'the reports');
  assert.equal((await queue()).total, before.total, 'nothing was resolved');
  await page.key('g'); await page.key('e');
  await page.click(`#exception-queue-item-${open.id}`);
  await page.wait('!!document.querySelector("#exception-resolve")', 'the detail');
  await page.key('a');
  for (let i = 0; (await queue()).items.find(item => item.id === open.id).status === 'open'; i++) { assert.ok(i < 60, 'a acknowledges the chosen exception'); await new Promise(r => setTimeout(r, 100)); }
  // QA 1-14: r leads to the choices, it carries nothing out
  await page.click(`#exception-queue-item-${open.id}`);
  await page.key('r');
  await page.wait('!!document.querySelector("#exception-resolution")?.closest("fieldset, [role=radiogroup], div")?.contains(document.activeElement) && document.activeElement !== document.body', 'the focus on the resolutions');
  await new Promise(r => setTimeout(r, 500));
  assert.notEqual((await queue()).items.find(item => item.id === open.id)?.status ?? 'gone', 'resolved');
  assert.ok((await queue()).items.some(item => item.id === open.id), 'the exception is still in the queue');
  assert.deepEqual(problems(page, refusals), []);
});

test('F32 the sequence editor: Ctrl+Z, Ctrl+Shift+Z and Ctrl+S', { timeout: 120000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const route = (await api(server.url, cookie, 'GET', `/api/routes?q=OSL-${tagAt(1)}-03`)).body.items.find(item => item.code === `OSL-${tagAt(1)}-03`);
  await goto(page, `${server.url}/routes/${route.id}`);
  await press(page, 'main a, main button', /^Edit sequence$/);
  await page.wait('document.querySelectorAll("[data-arrival]").length > 2', 'the stops');
  const order = () => page.evaluate('Array.from(document.querySelectorAll("[data-arrival]")).map(e => e.getAttribute("data-arrival")).join()');
  const until = async (wanted, what) => { for (let i = 0; (await order() === wanted.is) !== wanted.same; i++) { assert.ok(i < 80, what); await new Promise(r => setTimeout(r, 100)); } };
  const first = await order();
  await page.evaluate(`Array.from(document.querySelectorAll('button')).filter(b => (b.getAttribute('aria-label') || b.textContent).includes(${JSON.stringify(first.split(',')[0])})).find(b => /move|reorder/i.test(b.getAttribute('aria-label') || b.textContent)).focus()`);
  await page.key('Enter'); await page.key('ArrowDown'); await page.key('Enter');
  await until({ is: first, same: false }, 'the stop moved');
  const moved = await order();
  await page.click('h1');
  await page.key('z', 2);
  await until({ is: first, same: true }, 'Ctrl+Z puts it back');
  await page.key('Z', 10);
  await until({ is: moved, same: true }, 'Ctrl+Shift+Z moves it again');
  // QA 1-1: the browser's Back asks, and Stay keeps the reordering
  await backAndStay(page);
  assert.equal(await order(), moved, 'the order of the stops after Stay');
  await page.key('s', 2);
  await see(page, `Route OSL-${tagAt(1)}-03 is saved.`);
  const stored = (await api(server.url, cookie, 'GET', `/api/routes/${route.id}`)).body.stops.filter(s => s.status !== 'skipped').map(s => s.orderNumber).join();
  assert.equal(stored, moved);
  assert.deepEqual(problems(page, refusals), []);
});

test('F32 the palette finds orders on the server, creates, acts and remembers; the search page keeps its text', { timeout: 180000 }, async () => {
  await goto(page, server.url + '/orders');
  await heading('Orders');
  await page.key('k', 2);
  await page.wait('!!document.querySelector("[role=dialog] [role=combobox], dialog[open] [role=combobox]")', 'the palette');
  await type('NF-1');
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).filter(o => /NF-1\\d+/.test(o.textContent)).length === 8`, 'eight orders of the server');
  await page.key('a', 2); await type('NF-100003');
  await page.wait(`/NF-100003/.test(document.querySelector('[role=option]')?.textContent || '')`, 'the exact number first');
  await page.key('Enter');
  await heading('NF-100003');
  assert.equal(await dialogOpen(), false, 'the palette closed');
  await page.key('k', 2);
  await page.wait(`/Recent[\\s\\S]*NF-100003/i.test(document.querySelector('[role=dialog], dialog[open]')?.textContent || '')`, 'the recent order');
  await type('dark mode');
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(o => /Dark mode/.test(o.textContent))`, 'the action');
  await page.key('Enter');
  await page.wait(`getComputedStyle(document.body).backgroundColor.match(/\\d+/g).slice(0, 3).reduce((a, b) => a + Number(b), 0) < 200`, 'the dark page');
  // from the search field of the top bar to the search page
  await press(page, 'header button', /Search/);
  await page.wait('!!document.querySelector("[role=dialog] [role=combobox], dialog[open] [role=combobox]")', 'the palette from the top bar');
  await type('Oslo');
  await page.wait(`Array.from(document.querySelectorAll('[role=option]')).some(o => /Show everything found/.test(o.textContent))`, 'the way to all hits');
  await press(page, '[role=option]', /Show everything found/);
  await at('/search?q=Oslo');
  await see(page, 'at most 8 of each kind');
  assert.deepEqual(await checkPage(page), []);
  await page.text('#search-text', 'EL 1');
  await page.wait('/q=EL(%20|\\+)1$/.test(location.search)', 'the text in the address');
  await see(page, 'Vehicles');
  assert.equal(await focused(), 'search-text', 'the field keeps the focus while the address changes');
  await page.text('#search-text', 'zzqq');
  await see(page, 'Nothing matches the text');
  // what a mechanic may read
  await signOut(page);
  await signIn(page, server.url, people.mona, '/search?q=NF-1');
  await see(page, 'Nothing matches the text');
  await page.key('k', 2);
  await page.wait('!!document.querySelector("[role=dialog] [role=combobox], dialog[open] [role=combobox]")', 'the palette');
  const items = await page.evaluate(`Array.from(document.querySelectorAll('[role=option]')).map(o => o.textContent).join('|')`);
  assert.match(items, /Maintenance/); assert.match(items, /New work order/);
  assert.doesNotMatch(items, /New order|Audit log|Day plan/);
  await page.key('Escape');
  assert.deepEqual(problems(page, refusals), []);
});

test('C11 one journey with keys only: sign in, open a list and a record, edit, save, palette, help, Escape', { timeout: 240000 }, async () => {
  await signOut(page);
  await goto(page, server.url + '/');
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form');
  await tabTo('e.id === "sign-in-email"', 'the email field');
  await page.key('a', 2); await type(people.dana.email);
  await page.key('Tab');
  await tabTo('e.type === "password"', 'the password');
  await type(people.dana.password);
  await page.key('Enter');
  await page.wait('!document.querySelector("#sign-in-email")', 'the app');
  await page.key('g'); await page.key('o');
  await page.wait('location.pathname === "/orders" && !!document.querySelector("#orders-search")', 'the orders');
  const cookie = await apiSignIn(server.url, people.dana);
  const order = (await api(server.url, cookie, 'GET', '/api/orders?status=new&depot=1&pageSize=1&window=all')).body.items[0];
  await page.key('/');
  await page.wait('document.activeElement.id === "orders-search"', 'focus in the search');
  await type(order.number);
  await page.wait(`Array.from(document.querySelectorAll('main a')).some(a => a.textContent.trim() === ${JSON.stringify(order.number)})`, 'the order in the list');
  await tabTo(`e.tagName === 'A' && e.textContent.trim() === ${JSON.stringify(order.number)}`, 'the link of the order');
  await page.key('Enter');
  await heading(order.number);
  await tabTo(`/^\\s*Edit\\s*$/.test(e.textContent)`, 'the Edit button');
  await page.key('Enter');
  await at(`/orders/${order.id}/edit`);
  await page.wait('!!document.querySelector("textarea")', 'the form');
  await tabTo('e.tagName === "TEXTAREA"', 'the instructions');
  await type('Written with keys only. ');
  await tabTo(`e.type === 'submit' || /^\\s*Save/.test(e.textContent)`, 'Save');
  await page.key('Enter');
  await at(`/orders/${order.id}`);
  await see(page, 'Written with keys only.');
  // Escape gives the focus back to the opener
  await tabTo(`/^\\s*Edit\\s*$/.test(e.textContent)`, 'the Edit button');
  const opener = await focused();
  await page.key('?');
  await see(page, 'Keyboard shortcuts');
  await page.key('Escape');
  for (let i = 0; await dialogOpen(); i++) { assert.ok(i < 40, 'the help closes'); await new Promise(r => setTimeout(r, 50)); }
  // A dialog gives the focus back a moment after it has closed.
  for (let i = 0; opener && i < 40 && await focused() !== opener; i++) await new Promise(r => setTimeout(r, 50));
  if (opener) assert.equal(await focused(), opener, 'focus is back on the opener');
  await page.key('k', 2);
  await page.wait('!!document.querySelector("[role=dialog] [role=combobox], dialog[open] [role=combobox]")', 'the palette');
  await type('customers');
  await page.wait(`/Customers/.test(document.querySelector('[role=option][aria-selected=true]')?.textContent || '')`, 'Customers highlighted');
  await page.key('Enter');
  await page.wait('location.pathname === "/customers"', 'the customers');
  await page.wait('document.querySelector("main").contains(document.activeElement)', 'the focus in the new page');
  assert.deepEqual(problems(page, refusals), []);
});

test('C13 session ended: an open draft is still there for the same person, and gone for another', { timeout: 240000 }, async () => {
  const cookie = await apiSignIn(server.url, people.dana);
  const order = (await api(server.url, cookie, 'GET', '/api/orders?status=new&depot=1&pageSize=1&window=all')).body.items[0];
  await goto(page, `${server.url}/orders/${order.id}/edit`);
  await page.wait('!!document.querySelector("textarea")', 'the form');
  await page.click('textarea'); await type('Kept over the sign-in. ');
  await page.send('Network.deleteCookies', { name: 'fleet_session', url: server.url });
  await press(page, 'main button', /^\s*Save/);
  await page.wait('!!document.querySelector("#sign-in-email")', 'the sign-in form after the 401');
  await see(page, 'Your session has ended. Sign in again.');
  await credentials(people.dana);
  await page.wait('/Kept over the sign-in/.test(document.querySelector("textarea")?.value || "")', 'the draft');
  assert.equal(await page.evaluate('location.pathname'), `/orders/${order.id}/edit`);
  await press(page, 'main button', /^\s*Save/);
  await at(`/orders/${order.id}`);
  await see(page, 'Kept over the sign-in.');
  // another person does not get the draft
  await goto(page, `${server.url}/orders/${order.id}/edit`);
  await page.wait('!!document.querySelector("textarea")', 'the form');
  await page.click('textarea'); await type('Only for Dana. ');
  await page.send('Network.deleteCookies', { name: 'fleet_session', url: server.url });
  await press(page, 'main button', /^\s*Save/);
  await credentials(people.ada);
  await page.wait('!!document.querySelector("textarea")', 'the form of the other person');
  assert.doesNotMatch(await page.evaluate('document.querySelector("textarea").value'), /Only for Dana/);
  assert.deepEqual(problems(page, refusals), []);
});

test('C14 narrow: no sideways scroll at 390 px, the navigation opens from its button, a form is saved', { timeout: 240000 }, async () => {
  await goto(page, server.url + '/settings');
  await signOut(page);
  await page.setViewport(390, 844);
  await signIn(page, server.url, people.dana, '/');
  const sideways = () => page.evaluate('document.documentElement.scrollWidth - document.documentElement.clientWidth');
  for (const path of ['/', '/orders', '/customers', '/routes', '/exceptions', `/plan/${dayAt(1)}`, `/dispatch/${dayAt(0)}`, '/schedule', '/search?q=Oslo', '/settings']) {
    await goto(page, server.url + path);
    await page.wait('!document.querySelector("main [aria-busy=true]") && document.querySelectorAll("h1").length === 1', `${path} to load`);
    assert.ok(await sideways() <= 0, `${path} scrolls sideways by ${await sideways()} px`);
    assert.deepEqual(await checkPage(page), [], path);
    const wide = /^\/(plan|dispatch|schedule)/.test(path);
    assert.equal(await page.evaluate('!!document.querySelector("#narrow-notice")'), wide, `${path}: the notice about a wider window`);
  }
  // no control of the top bar lies outside the window or over another; the actions have a row of their own here
  const bar = await page.evaluate(`Array.from(document.querySelectorAll('header button, header a')).map(e => e.getBoundingClientRect()).filter(r => r.width > 0).map(r => [r.left, r.right, r.top, r.bottom])`);
  for (const [left, right] of bar) assert.ok(left >= 0 && right <= 391, `a control of the top bar from ${left} to ${right}`);
  const over = (a, b) => a[0] < b[1] - 1 && b[0] < a[1] - 1 && a[2] < b[3] - 1 && b[2] < a[3] - 1;
  bar.forEach((a, i) => bar.slice(i + 1).forEach(b => assert.ok(!over(a, b), `two controls of the top bar overlap: ${a} and ${b}`)));
  await press(page, 'header button', /menu|navigation/i);
  await page.wait(`Array.from(document.querySelectorAll('nav a')).some(a => /Customers/.test(a.textContent) && a.getBoundingClientRect().width > 0 && a.getBoundingClientRect().left >= 0)`, 'the navigation');
  await press(page, 'nav a', /^Customers/);
  await page.wait('location.pathname === "/customers"', 'the customers');
  const cookie = await apiSignIn(server.url, people.dana);
  const customer = (await api(server.url, cookie, 'GET', '/api/customers?pageSize=1')).body.items[0];
  await goto(page, `${server.url}/customers/${customer.id}/edit`);
  await page.wait('!!document.querySelector("textarea")', 'the customer form');
  await page.click('textarea'); await type('Saved at 390 px. ');
  await press(page, 'main button', /^\s*Save/);
  await at(`/customers/${customer.id}`);
  await see(page, 'Saved at 390 px.');
  await page.setViewport(1024, 768);
  assert.deepEqual(problems(page, refusals), []);
});
