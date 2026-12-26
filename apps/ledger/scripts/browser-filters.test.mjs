// What a filter says, the page shows (ledger-g1-1, ledger-g1-2): the rows and the totals of the account
// ledger follow every filter without a reload, a period typed one day at a time is kept, and a view
// chosen on a page stands in its address, survives a reload and is left again with Back.
import assert from 'node:assert/strict';
import { after, before, test } from 'node:test';
import { browser } from '../../../scripts/lib/browser.mjs';
import { api, frames, problems, sessionCookie, shoot, signIn, startApp } from './server.mjs';

const VERA = { email: 'vera.auditor@ledger.example', password: 'ledger-auditor-1' };

let app;
let page;
let cookie;

before(async () => {
  app = await startApp({ name: 'ledger' });
  cookie = await sessionCookie(app.url, VERA);
  page = await browser({ waitMs: 20000, commandMs: 40000 });
  await page.setViewport(1280, 900);
  await signIn(page, app.url, VERA, 'Dashboard');
});

after(async () => {
  await page?.close();
  await app?.close();
});

const get = async path => {
  const answer = await api(app.url, cookie, 'GET', path);
  assert.equal(answer.status, 200, `${path}: ${answer.text}`);
  return answer.body;
};
const settled = async () => {
  await page.wait(`document.readyState === 'complete' && !!document.querySelector('h1') && !document.querySelector('[aria-busy="true"]')`, 'the page settled');
  await frames(page);
};
const visit = async path => {
  await page.navigate(app.url + path);
  await settled();
};
const reload = async () => {
  await page.evaluate('window.__before = true');
  await page.send('Page.reload');
  await page.wait('!window.__before', 'a new document');
  await settled();
};
const query = () => page.evaluate('location.search');
const has = part => page.wait(`location.search.includes(${JSON.stringify(part)})`, `${part} in the address`);
const lacks = part => page.wait(`!location.search.includes(${JSON.stringify(part)})`, `${part} out of the address`);

// A day typed as a person does: the old one marked, then key by key, since a page may answer the first
// key (ledger-g2-1); `page.text` puts the text in as one piece.
const keys = async (field, day) => {
  await page.click(field);
  await page.key('a', 2);
  for (const key of day) {
    await page.send('Input.dispatchKeyEvent', { type: 'keyDown', key, text: key });
    await page.send('Input.dispatchKeyEvent', { type: 'keyUp', key });
    await new Promise(done => setTimeout(done, 25));
  }
};
// One of the two days, then Tab.
const type = async (id, side, day) => {
  await keys(`#${id}-${side}`, day);
  await page.key('Tab');
};
// The periods every address written from now on asks for, in order and each once.
const watchPeriods = () => page.evaluate(`(() => {
  window.__periods = [];
  for (const method of ['pushState', 'replaceState']) {
    const own = History.prototype[method];
    history[method] = function (...args) {
      const query = new URL(args[2], location.href).searchParams;
      const period = [query.get('from'), query.get('to')].join(' ');
      if (window.__periods.at(-1) !== period) window.__periods.push(period);
      return own.apply(this, args);
    };
  }
})()`);
const periods = () => page.evaluate('window.__periods');
const days = id => page.evaluate(`['from', 'to'].map(side => document.getElementById('${id}-' + side).value)`);
// The days stay: read when the answers have come, not only at once.
const daysAre = async (id, wanted, what) => {
  await settled();
  await new Promise(done => setTimeout(done, 400));
  assert.deepEqual(await days(id), wanted, what);
};

// The choice of a segmented control with that place, counted from 0, pressed on its label.
const pick = (id, index) => page.click(`#${id}-option-${index}`);
const picked = (id, index) => page.wait(`document.querySelector('#${id}-option-${index} input')?.checked === true`, `${id} shows choice ${index}`);

const digits = text => text.replace(/[^\d]/g, '').replace(/^0+/, '');

// The ledger on the screen is what the server says for these filters: the totals, the rows and the CSV link.
async function agrees(account, filters, what) {
  const answer = await get(`/api/accounts/${account}/lines?pageSize=25${filters ? '&' + filters : ''}`);
  const wanted = JSON.stringify(['opening', 'debit', 'credit', 'closing'].map(name => digits((Math.abs(answer[name]) / 100).toFixed(2))));
  const tiles = `JSON.stringify(['opening', 'debit', 'credit', 'closing'].map(n => (document.getElementById('ledger-' + n)?.querySelector('.klar-stat__value') || document.getElementById('ledger-' + n))?.innerText.replace(/[^\\d]/g, '').replace(/^0+/, '')))`;
  await page.wait(`${tiles} === ${JSON.stringify(wanted)}`, `${what}: the totals ${wanted}`)
    .catch(async error => { throw Error(`${error.message}\nshown ${await page.evaluate(tiles)}`); });
  const numbers = JSON.stringify(answer.items.map(line => line.number));
  await page.wait(`JSON.stringify([...document.querySelectorAll('main tbody a[href^="/journal/"]')].map(a => a.textContent.trim())) === ${JSON.stringify(numbers)}`, `${what}: the rows`);
  const link = new URL(await page.evaluate(`document.getElementById('ledger-export').getAttribute('href')`), app.url).searchParams;
  assert.deepEqual([...link].sort(), [...new URLSearchParams(filters)].sort(), `${what}: the CSV file has the same filters`);
  return answer;
}

// The receivables account and a customer with fewer lines there than a page holds.
async function receivables() {
  const account = (await get('/api/accounts?q=1500&pageSize=5')).items.find(a => a.code === '1500').id;
  for (const customer of (await get('/api/customers?pageSize=100')).items) {
    const own = await get(`/api/accounts/${account}/lines?pageSize=1&customer=${customer.id}`);
    if (own.total > 2 && own.total < 25) return { account, customer };
  }
  throw Error('no customer with a few lines');
}

test('ledger-g1-1 the account ledger: rows, totals and the CSV link follow every filter at once', { timeout: 240000 }, async () => {
  const { account, customer } = await receivables();
  await visit(`/accounts/${account}`);
  const all = await agrees(account, '', 'no filter');

  // A counterparty, chosen in the list.
  await page.click('#ledger-customer');
  await page.send('Input.insertText', { text: customer.number });
  await page.wait(`[...document.querySelectorAll('[role=option]')].filter(o => o.textContent.includes(${JSON.stringify(customer.number)})).length === 1`, 'the customer in the list');
  await page.click('[role=option]');
  await has(`customer=${customer.id}`);
  const own = await agrees(account, `customer=${customer.id}`, 'a counterparty');
  assert.ok(own.total < all.total);
  await shoot(page, 'filters-counterparty');

  // The order, on top of it.
  await pick('ledger-order', 1);
  await agrees(account, `customer=${customer.id}&dir=desc`, 'newest first');

  // Back takes one filter away at a time, and the page follows.
  await page.evaluate('history.back()');
  await agrees(account, `customer=${customer.id}`, 'Back');

  await page.click('#ledger-clear');
  await agrees(account, '', 'Clear filters');
  assert.equal(await page.evaluate(`document.getElementById('ledger-clear') === null`), true);

  // The same order alone, and a reload says the same.
  await pick('ledger-order', 1);
  await agrees(account, 'dir=desc', 'newest first alone');
  await reload();
  await agrees(account, 'dir=desc', 'after a reload');
  assert.deepEqual(problems(page, /Failed to load resource/), []);
});

test('ledger-g1-1 the account ledger: a period typed one day at a time is kept, and so is one of the presets', { timeout: 240000 }, async () => {
  const { account } = await receivables();
  await visit(`/accounts/${account}`);
  await type('ledger-range', 'from', '2026-11-01');
  await has('from=2026-11-01');
  await daysAre('ledger-range', ['2026-11-01', ''], 'the first day alone');
  await agrees(account, 'from=2026-11-01', 'from a day');
  await type('ledger-range', 'to', '2026-11-30');
  await has('to=2026-11-30');
  await daysAre('ledger-range', ['2026-11-01', '2026-11-30'], 'both days');
  const november = await agrees(account, 'from=2026-11-01&to=2026-11-30', 'a typed period');
  assert.ok(november.total > 0);
  await shoot(page, 'filters-period');

  // One day alone survives a reload as well.
  await visit(`/accounts/${account}?to=2026-10-31`);
  await daysAre('ledger-range', ['', '2026-10-31'], 'the last day alone, from the address');
  await agrees(account, 'to=2026-10-31', 'to a day');

  // A period that ends before it starts is said at the field, and the figures stay those of the filter.
  await type('ledger-range', 'from', '2026-12-01');
  await page.wait(`document.getElementById('ledger-range-from').getAttribute('aria-invalid') === 'true'`, 'the message at the field');
  await daysAre('ledger-range', ['2026-12-01', '2026-10-31'], 'what was typed');
  assert.doesNotMatch(await query(), /from=/);
  await agrees(account, 'to=2026-10-31', 'a period turned around');

  await page.click('#ledger-clear');
  await lacks('to=');
  await daysAre('ledger-range', ['', ''], 'Clear filters empties the fields');
  await agrees(account, '', 'cleared');

  // The calendar's quick choice.
  await page.click('#ledger-range-button');
  await page.click('button', 'Last month');
  await has('from=2026-11-01');
  await agrees(account, 'from=2026-11-01&to=2026-11-30', 'Last month');
  await daysAre('ledger-range', ['2026-11-01', '2026-11-30'], 'the days of the choice');
  assert.deepEqual(problems(page, /Failed to load resource/), []);
});

// The same period field elsewhere. The two reports always have both days (the server fills them), so a
// first day after the last one is not asked for until the last day is typed too.
test('ledger-g1-1 the other lists and reports keep a period typed one day at a time', { timeout: 300000 }, async () => {
  const typed = async (path, id) => {
    await visit(path);
    await type(id, 'from', '2026-11-01');
    await has('from=2026-11-01');
    await daysAre(id, ['2026-11-01', ''], `${path}: the first day alone`);
    await type(id, 'to', '2026-11-30');
    await has('to=2026-11-30');
    await daysAre(id, ['2026-11-01', '2026-11-30'], `${path}: both days`);
    await reload();
    await daysAre(id, ['2026-11-01', '2026-11-30'], `${path}: after a reload`);
  };
  await typed('/invoices', 'invoice-range');
  const wanted = (await get('/api/invoices?pageSize=1&from=2026-11-01&to=2026-11-30')).total;
  await page.wait(`document.querySelector('main').innerText.includes(' of ${wanted}')`, `${wanted} invoices`);
  await typed('/audit', 'audit-range');

  for (const [path, id] of [['/reports/trial-balance', 'trial-range'], ['/reports/profit-loss', 'pl-range']]) {
    await visit(`${path}?from=2026-01-01&to=2026-06-30`);
    await type(id, 'from', '2026-10-01');
    await daysAre(id, ['2026-10-01', '2026-06-30'], `${path}: a first day after the last`);
    assert.match(await query(), /from=2026-01-01/, 'nothing is asked for it');
    await type(id, 'to', '2026-11-30');
    await has('from=2026-10-01');
    await has('to=2026-11-30');
    await daysAre(id, ['2026-10-01', '2026-11-30'], `${path}: both days`);
  }
  assert.deepEqual(problems(page, /Failed to load resource/), []);
});

test('ledger-g2-1 a report without a period in the address: the first key and the first click count', { timeout: 300000 }, async () => {
  for (const [path, id] of [['/reports/trial-balance', 'trial-range'], ['/reports/profit-loss', 'pl-range']]) {
    await visit(path);
    const whole = await days(id);
    assert.equal(whole.every(Boolean), true, `${path}: the server's period`);
    await type(id, 'from', '2026-10-01');
    await has('from=2026-10-01');
    await daysAre(id, ['2026-10-01', whole[1]], `${path}: From typed first`);
    await type(id, 'to', '2026-10-31');
    await has('to=2026-10-31');
    await daysAre(id, ['2026-10-01', '2026-10-31'], `${path}: then To`);

    await visit(path);
    await type(id, 'to', '2026-06-30');
    await has('to=2026-06-30');
    await daysAre(id, [whole[0], '2026-06-30'], `${path}: To typed first`);

    await visit(path);
    await page.click(`#${id}-button`);
    await settled();
    await new Promise(done => setTimeout(done, 400));
    assert.equal(await page.evaluate(`[...document.querySelectorAll('[role=dialog]')].some(e => e.getClientRects().length > 0)`), true, `${path}: the calendar after one click`);
    assert.equal(await query(), '', `${path}: opening it asks for nothing`);
  }
  assert.deepEqual(problems(page, /Failed to load resource/), []);
});

test('ledger-g2-2 a period moved to a later and to an earlier one is never asked for turned around', { timeout: 300000 }, async () => {
  const { account, customer } = await receivables();
  const february = 'from=2026-02-01&to=2026-02-28';
  const refused = page.errors.length;
  for (const [path, id] of [
    [`/reports/trial-balance?${february}`, 'trial-range'], [`/reports/profit-loss?${february}`, 'pl-range'],
    [`/accounts/${account}?${february}`, 'ledger-range'], [`/invoices?${february}`, 'invoice-range'],
    [`/audit?${february}`, 'audit-range'], [`/customers/${customer.id}?tab=statement&${february}`, 'customer-statement-range'],
  ]) {
    await visit(path);
    await watchPeriods();
    await type(id, 'from', '2026-10-01');
    await daysAre(id, ['2026-10-01', '2026-02-28'], `${path}: a first day after the last`);
    await type(id, 'to', '2026-10-31');
    await has('to=2026-10-31');
    await daysAre(id, ['2026-10-01', '2026-10-31'], `${path}: the later period`);
    await type(id, 'to', '2025-03-31');
    await daysAre(id, ['2026-10-01', '2025-03-31'], `${path}: a last day before the first`);
    await type(id, 'from', '2025-03-01');
    await has('from=2025-03-01');
    await daysAre(id, ['2025-03-01', '2025-03-31'], `${path}: the earlier period`);
    assert.deepEqual(await periods(), ['2026-10-01 2026-10-31', '2025-03-01 2025-03-31'], `${path}: what the address asked for`);
  }
  assert.deepEqual(page.errors.slice(refused), [], 'the server refused nothing');
});

// The answer for the address that is left behind comes last: it changes neither the figures nor the field.
test('ledger-g2-1 a day typed before the first answer is kept, and so is its report', { timeout: 240000 }, async () => {
  for (const [name, field, day, part] of [
    ['balance-sheet', '#bs-date', '2026-06-30', 'at=2026-06-30'], ['aged', '#aged-date', '2026-06-30', 'at=2026-06-30'],
  ]) {
    await visit('/');
    // In this document the first question of the report leaves two seconds late.
    await page.evaluate(`(() => {
      const { open, send } = XMLHttpRequest.prototype;
      let held = false;
      XMLHttpRequest.prototype.open = function (method, url, ...rest) { this.__url = url; return open.call(this, method, url, ...rest); };
      XMLHttpRequest.prototype.send = function (body) {
        if (held || !this.__url.includes('/api/reports/${name}')) return send.call(this, body);
        held = true;
        setTimeout(() => { send.call(this, body); this.addEventListener('loadend', () => { window.__late = true; }); }, 2000);
      };
    })()`);
    await page.click(`nav a[href="/reports/${name}"]`);
    await page.wait(`!!document.querySelector('${field}')`, `the field of ${name}`);
    await keys(field, day);
    await has(part);
    await page.wait('window.__late === true', 'the late answer');
    await settled();
    assert.equal(await page.evaluate(`document.querySelector('${field}').value`), day, `${name}: the typed day`);
    assert.match(await query(), new RegExp(part));
  }
  assert.deepEqual(problems(page, /Failed to load resource/), []);
});

test('ledger-g1-1 the statement of a customer: one day is enough, and the period is in the address', { timeout: 180000 }, async () => {
  const { customer } = await receivables();
  const at = `/customers/${customer.id}?tab=statement`;
  const shows = async (filters, what) => {
    const { items } = await get(`/api/customers/${customer.id}/statement?${filters}`);
    await page.wait(`JSON.stringify([...document.querySelectorAll('#customer-statement-card tbody a[href^="/invoices/"]')].map(a => a.textContent.trim())) === ${JSON.stringify(JSON.stringify(items.map(i => i.number)))}`, `${what}: ${items.length} documents`);
    const link = new URL(await page.evaluate(`document.getElementById('customer-statement-print').getAttribute('href')`), app.url);
    assert.equal(link.search.slice(1), filters, `${what}: the letter has the same period`);
  };
  await visit(at);
  await shows('', 'no period');
  await type('customer-statement-range', 'from', '2026-12-01');
  await has('from=2026-12-01');
  await shows('from=2026-12-01', 'from a day');
  await daysAre('customer-statement-range', ['2026-12-01', ''], 'the first day alone');
  await type('customer-statement-range', 'to', '2026-12-31');
  await has('to=2026-12-31');
  await reload();
  await shows('from=2026-12-01&to=2026-12-31', 'after a reload');
  await daysAre('customer-statement-range', ['2026-12-01', '2026-12-31'], 'the days after a reload');
  assert.deepEqual(problems(page, /Failed to load resource/), []);
});

test('ledger-g1-2 the view chosen on a page is in its address: the workbench, the periods and the rates', { timeout: 240000 }, async () => {
  const view = async (path, id, name, [first, firstPlace], [second, secondPlace], shown) => {
    await visit(path);
    await picked(id, firstPlace);
    await pick(id, secondPlace);
    await has(`${name}=${second}`);
    await picked(id, secondPlace);
    await shown(second);
    await reload();
    await picked(id, secondPlace);
    await shown(second);
    await page.evaluate('history.back()');
    await picked(id, firstPlace);
    await shown(first);
  };
  await view('/bank/reconcile/1', 'reconcile-status', 'status', ['open', 0], ['matched', 1], async status => {
    const { items } = await get(`/api/bank/transactions?account=1&status=${status}&sort=date&dir=asc&page=1&pageSize=50`);
    await page.wait(`JSON.stringify([...document.querySelectorAll('[id^="reconcile-line-"]')].map(e => e.id.slice(15)).filter(id => /^\\d+$/.test(id)).map(Number)) === ${JSON.stringify(JSON.stringify(items.map(i => i.id)))}`, `the ${status} lines`);
  });
  await visit('/bank/reconcile/1?status=nonsense');
  await picked('reconcile-status', 0);
  await view('/periods', 'periods-status', 'status', ['', 0], ['closed', 3], async status => {
    const { items } = await get(`/api/periods?pageSize=200&sort=label&dir=desc${status ? `&status=${status}` : ''}`);
    const shown = JSON.stringify(items.map(p => `/periods/${p.id}`).slice(0, 25)); // a page of the table
    await page.wait(`JSON.stringify([...document.querySelectorAll('main tbody a[href^="/periods/"]')].map(a => a.getAttribute('href')).filter((href, i, all) => all.indexOf(href) === i)) === ${JSON.stringify(shown)}`, `the periods "${status}"`);
  });
  await view('/admin/rates', 'rates-currency', 'currency', ['EUR', 0], ['USD', 1], async currency => {
    await page.wait(`document.getElementById('rates-chart-card').innerText.includes(${JSON.stringify(currency)})`, `the rates of ${currency}`);
  });
  assert.deepEqual(problems(page, /Failed to load resource/), []);
});
