// What one person did does not reach the next one on the same page, and a press after a lost answer is the
// same command: the saved views, a late 401, a late answer to a sign-out, and a comment that is there once. An answer about one
// record is not heard on another.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { apiLogin, command, fillSignIn, getApi, harborSignIn, problems, see, signOut, startHarbor, users } from './lib-harbor.mjs';

let server;
before(async () => { server = await startHarbor(); });
after(async () => { if (server) await server.close(); });

async function withPage(run) {
  const page = await browser({ waitMs: 20000 });
  try { await run(page); } finally { await page.close(); }
}

const until = async (what, holds) => {
  for (let i = 0; i < 80; i++) { if (await holds()) return; await new Promise(done => setTimeout(done, 250)); }
  assert.fail(what);
};

async function send(session, method, path, body) {
  const key = `persons-${Date.now()}-${Math.random().toString(36).slice(2, 8)}`;
  const response = await fetch(`${server.url}/api/v1/scope/${session.org}/${session.actor}/${path}`, {
    method,
    headers: { cookie: session.cookie, 'Content-Type': 'application/json', 'X-Harbor-Request': '1', 'Idempotency-Key': key },
    body: JSON.stringify(body(key)),
  });
  assert.equal(response.status, 200, await response.text());
}

// The page hears the first answer to this only when the test lets it, or hears that the network failed.
const catchFirst = (page, method, path, heard) => page.evaluate(`(() => {
    window.__held = [];
    const open = XMLHttpRequest.prototype.open, listen = XMLHttpRequest.prototype.addEventListener;
    XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.asked = [method, url]; return open.call(this, method, url, ...rest); };
    let first = null;
    XMLHttpRequest.prototype.addEventListener = function (type, heard, ...rest) {
      if (type === 'error') this.lost = heard;
      return listen.call(this, type, type !== 'load' ? heard : event => {
        const [method, url] = this.asked ?? ['', ''];
        if (method === ${JSON.stringify(method)} && url.includes(${JSON.stringify(path)}) && (first ??= this) === this) ${heard};
        else heard.call(this, event);
      }, ...rest);
    };
  })()`);
const holdFirst = (page, method, path) => catchFirst(page, method, path, 'window.__held.push(() => heard.call(this, event))');
const loseFirst = (page, method, path) => catchFirst(page, method, path, '(window.__held.push(null), this.lost.call(this, event))');
const held = page => page.wait('window.__held.length === 1', 'the answer that is held');
const letGo = async page => {
  await page.evaluate('window.__held.forEach(hear => hear())');
  await page.evaluate('new Promise(done => requestAnimationFrame(() => requestAnimationFrame(done)))');
};

const LIST = 'views/stock-levels';
const viewsOf = async session => (await getApi(server.url, session, LIST)).body.views.map(v => v.name);

async function saveView(page, name) {
  await page.click('main button', 'Views');
  await page.click('[role=dialog] button', 'Save current view ...');
  const field = '[role=dialog] input[type=text], [role=dialog] input:not([type])';
  await page.wait(`document.querySelector(${JSON.stringify(field)})`, 'the name field');
  await page.text(field, name);
  await page.key('Enter');
  await page.wait('!document.querySelector("[role=dialog]")', 'the view is taken');
}

async function stock(page) {
  await page.evaluate('location.hash = "#/harbor/stock"');
  await page.wait('!!document.querySelector("main table") && !document.querySelector("main [aria-busy=true]")', 'the stock list');
}

const listed = async page => {
  await page.click('main button', 'Views');
  await page.wait('(document.querySelector("[role=dialog]")?.innerText ?? "").includes("On quality hold")', 'the views');
  const text = await page.evaluate('document.querySelector("[role=dialog]").innerText');
  await page.key('Escape');
  return text;
};

// One view each for Morgan and Noor, made in the page so that it has the form the client writes.
async function oneViewEach() {
  const sessions = [];
  for (const [user, name] of [[users.morgan, 'Morgans view'], [users.noor, 'Noors view']]) {
    const session = await apiLogin(server.url, user);
    await send(session, 'PUT', LIST, () => ({ views: [], default: '' }));
    await withPage(async page => {
      await harborSignIn(page, server.url, user, '/#/harbor/stock');
      await stock(page);
      await saveView(page, name);
      await until(name, async () => (await viewsOf(session)).length === 1);
    });
    assert.deepEqual(await viewsOf(session), [name]);
    sessions.push(session);
  }
  return sessions;
}

async function noorsViewsAreHerOwn(page, [morgan, noor], added) {
  const text = await listed(page);
  assert.ok(text.includes('Noors view') && !text.includes('Morgans view'), text);
  await saveView(page, added);
  await until(added, async () => (await viewsOf(noor)).length === 2);
  assert.deepEqual(await viewsOf(noor), ['Noors view', added]);
  assert.deepEqual(await viewsOf(morgan), ['Morgans view']);
}

async function sessionEnds(page) {
  await page.send('Network.enable');
  await page.send('Network.clearBrowserCookies');
}

const signedIn = async (page, user) => {
  await fillSignIn(page, user.email, user.password);
  await page.wait(`!document.querySelector("#sign-in") && document.body.innerText.includes(${JSON.stringify(user.name)})`, `${user.name} signed in`);
};

test('another person who signs in after a session that ended gets their own saved views, and saves only those', { timeout: 240000 }, async () => {
  const sessions = await oneViewEach();
  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, '/#/harbor/stock');
    await stock(page);
    assert.match(await listed(page), /Morgans view/);
    await sessionEnds(page);
    await page.wait('!!document.querySelector("#sign-in")', 'the sign-in page');
    await signedIn(page, users.noor);
    await stock(page);
    await noorsViewsAreHerOwn(page, sessions, 'After the end');
    assert.deepEqual(problems(page, /status of 401/), []);
  });
});

test('an answer that was asked for before the sign-out does not reach the next person', { timeout: 240000 }, async () => {
  const sessions = await oneViewEach();
  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan);
    await holdFirst(page, 'GET', LIST);
    await stock(page);
    await held(page);
    await signOut(page);
    await page.wait('!!document.querySelector("#sign-in")', 'the sign-in page');
    await signedIn(page, users.noor);
    await stock(page);
    assert.match(await listed(page), /Noors view/);
    await letGo(page);
    await noorsViewsAreHerOwn(page, sessions, 'After the sign-out');
  });
});

test('a 401 of a session that ended does not end the next one of the same person', { timeout: 240000 }, async () => {
  await oneViewEach();
  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan);
    await holdFirst(page, 'GET', LIST);
    await sessionEnds(page);
    await page.evaluate('location.hash = "#/harbor/stock"');
    await held(page);
    await page.wait('!!document.querySelector("#sign-in")', 'the sign-in page');
    await signedIn(page, users.morgan);
    await letGo(page);
    await stock(page);
    assert.equal(await page.evaluate('!!document.querySelector("#sign-in")'), false, 'the new session goes on');
    assert.match(await listed(page), /Morgans view/);
  });
});

test('the late answer to a sign-out does not throw out the one who has signed in since', { timeout: 240000 }, async () => {
  for (const next of [users.morgan, users.noor]) {
    await withPage(async page => {
      await harborSignIn(page, server.url, users.morgan);
      await holdFirst(page, 'DELETE', 'session');
      await signOut(page);
      await held(page);
      // The page hears from another request first that nobody is signed in.
      await page.evaluate('location.hash = "#/harbor/stock"');
      await page.wait('!!document.querySelector("#sign-in")', 'the sign-in page');
      await signedIn(page, next);
      await letGo(page);
      await stock(page);
      assert.equal(await page.evaluate('!!document.querySelector("#sign-in")'), false, `${next.name} is still signed in`);
    });
  }
});

test('the refusal of a step on one shipment is not said of the next one, and the page asks before it is left', { timeout: 240000 }, async () => {
  const sam = { email: 'sam@harborsupply.example', password: 'harbor-warehouse-1', name: 'Sam' };
  const session = await apiLogin(server.url, sam);
  // Sam starts the deliveries of the warehouses Sam works in; which come first depends on the day.
  const startable = [];
  for (const item of (await getApi(server.url, session, 'shipments?status=planned&pageSize=25')).body.items) {
    if ((await getApi(server.url, session, 'shipments/' + item.id)).body.actions.some(a => a.id === 'start-pick')) startable.push(item);
  }
  const [first, second] = startable;
  assert.ok(second, 'two deliveries Sam can start');
  await withPage(async page => {
    await harborSignIn(page, server.url, sam, `/#/harbor/shipments/${first.id}`);
    await page.wait('!!document.querySelector("#shipment-start")', 'the first shipment');
    // Somebody else changes the shipment, so the step is refused.
    assert.equal((await command(server.url, session, 'shipments', first.id, 'start-pick')).status, 200);
    await holdFirst(page, 'POST', '/commands');
    await page.click('#shipment-start');
    await held(page);
    await page.evaluate(`location.hash = "#/harbor/shipments/${second.id}"`);
    await page.click('[role=dialog] button, [role=alertdialog] button', 'Leave');
    await page.wait(`location.hash.includes("${second.id}") && !!document.querySelector("#shipment-start")`, 'the second shipment');
    await letGo(page);
    assert.equal(await page.evaluate('document.querySelector("#shipment-problem")?.innerText ?? ""'), '');
    await page.click('#shipment-start');
    await page.wait('!!document.querySelector("#shipment-pack")', 'the second one can be started');
    assert.deepEqual(problems(page, /status of (401|409)/), []);
  });
});

test('a person with a long name comments on a quotation', { timeout: 180000 }, async () => {
  const drew = await apiLogin(server.url, users.drew), morgan = await apiLogin(server.url, users.morgan);
  const long = { email: 'marie@harborsupply.example', password: 'harbor-persons-1', name: 'Marie-Antoinette-Elisabeth Dahl' };
  assert.equal((await command(server.url, drew, 'memberships', '', 'create', { ...long, role: 'sales' })).status, 200);
  const quote = (await command(server.url, morgan, 'quotations', '', 'create', { customer: 'harbor-customer-beacon' })).body.record;
  await withPage(async page => {
    await harborSignIn(page, server.url, long, `/#/harbor/quotations/${quote}`);
    await page.wait('[...document.querySelectorAll("[role=tab]")].some(e => e.innerText.includes("Discussion"))', 'the tab');
    await page.evaluate('[...document.querySelectorAll("[role=tab]")].find(e => e.innerText.includes("Discussion")).click()');
    await page.wait('!!document.querySelector("#discussion-internal-card textarea")', 'the thread');
    await page.evaluate('document.querySelector("#discussion-internal-card textarea").focus()');
    await page.send('Input.insertText', { text: 'Signed in full' });
    await page.click('#discussion-internal-card button', 'Post comment');
    await until('the comment is posted', async () => (await getApi(server.url, morgan, `quotations/${quote}/comments`)).body.items.some(c => c.body === 'Signed in full'));
  });
});

test('a comment whose answer was lost is there once when it is posted again, also after somebody else wrote', { timeout: 180000 }, async () => {
  const noor = await apiLogin(server.url, users.noor);
  const order = (await getApi(server.url, noor, 'orders?pageSize=25')).body.items[0];
  const comments = async () => (await getApi(server.url, noor, `orders/${order.id}/comments`)).body.items.map(c => c.body);
  const card = '#discussion-internal-card';
  await withPage(async page => {
    await harborSignIn(page, server.url, users.morgan, `/#/harbor/orders/${order.id}`);
    await page.wait('[...document.querySelectorAll("[role=tab]")].some(e => e.innerText.includes("Discussion"))', 'the tab');
    await page.evaluate('[...document.querySelectorAll("[role=tab]")].find(e => e.innerText.includes("Discussion")).click()');
    await page.wait(`!!document.querySelector("${card} textarea")`, 'the thread');
    await loseFirst(page, 'POST', '/comments');
    await page.evaluate(`document.querySelector("${card} textarea").focus()`);
    await page.send('Input.insertText', { text: 'Written once' });
    await page.click(`${card} button`, 'Post comment');
    await held(page);
    await see(page, 'may already have committed');
    await send(noor, 'POST', `orders/${order.id}/comments`, id => ({ id, body: 'Noor was here', visibility: 'internal', parent: 0 }));
    // The list is read again when the page comes back to the discussion or the poll has seen the comment.
    await page.wait(`document.querySelector("${card}").innerText.includes("Noor was here")`, 'the other comment', 40000);
    await page.click(`${card} button`, 'Post comment');
    await page.wait(`document.querySelector("${card} textarea").value === ""`, 'the comment is posted');
  });
  assert.deepEqual((await comments()).filter(body => body === 'Written once'), ['Written once']);
});
