import assert from 'node:assert/strict';
import fs from 'node:fs';
import os from 'node:os';
import path from 'node:path';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from './lib/browser.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));
test('website and independent Go consumers start, link correctly and shut down together', { timeout: 360000 }, async t => {
  const directory = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-website-test-'));
  const child = spawn(process.execPath, ['scripts/serve-website.mjs', '0', '--no-build'], {
    cwd: root, windowsHide: true, stdio: ['ignore', 'pipe', 'pipe', 'ipc'],
    env: { ...process.env, KLAR_CALENDAR_SHOWCASE_DB: path.join(directory, 'calendar.sqlite'), KLAR_CALENDAR_LEGACY_JSON: '', KLAR_KITCHEN_SINK_DB: path.join(directory, 'consumer.sqlite'), KLAR_REALWORLD_DB: path.join(directory, 'realworld.sqlite'), KLAR_HARBOR_DB: path.join(directory, 'harbor.sqlite') },
  });
  let output = '';
  child.stdout.on('data', data => { output += data; });
  child.stderr.on('data', data => { output += data; });
  let kitchenSinkUrl;
  let realWorldUrl;
  t.after(async () => {
    if (child.exitCode === null) { const exited = once(child, 'exit'); child.send({ type: 'shutdown' }); await exited; }
    if (kitchenSinkUrl) await assert.rejects(fetch(kitchenSinkUrl + '/api/health'));
    if (realWorldUrl) await assert.rejects(fetch(realWorldUrl + '/api/health'));
    assert.equal(path.dirname(directory), path.resolve(os.tmpdir()));
    assert.ok(path.basename(directory).startsWith('klar-website-test-'));
    fs.rmSync(directory, { recursive: true, force: true });
  });
  const ready = await new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(Error('Website startup timed out: ' + output)), 240000);
    child.once('error', error => { clearTimeout(timer); reject(error); });
    child.once('exit', code => { clearTimeout(timer); reject(Error(`Website exited (${code}): ${output}`)); });
    child.on('message', message => { if (message?.type === 'ready') { clearTimeout(timer); resolve(message); } });
  });
  kitchenSinkUrl = ready.kitchenSinkUrl;
  realWorldUrl = ready.realWorldUrl;
  const realWorldRedirect = await fetch(ready.url + 'realworld-app/', { redirect: 'manual' });
  assert.equal(realWorldRedirect.status, 302);
  assert.equal(realWorldRedirect.headers.get('location'), realWorldUrl + '/');
  // Only status is asserted: on klar-go the body is { status, app, schema }, before it { database, status }.
  const realWorldHealth = await fetch(realWorldUrl + '/api/health');
  assert.equal(realWorldHealth.status, 200);
  assert.equal((await realWorldHealth.json()).status, 'ok');
  const base = ready.url.replace(/\/$/, '');
  const redirect = await fetch(base + '/kitchen-sink-app/', { redirect: 'manual' });
  assert.equal(redirect.status, 302);
  assert.equal(redirect.headers.get('location'), kitchenSinkUrl + '/');
  const health = await fetch(kitchenSinkUrl + '/api/health');
  assert.equal(health.status, 200);
  assert.equal((await health.json()).status, 'ok');
  // On klar-go every API route needs a session (the page takes one from POST /api/bench/session).
  const orders = await fetch(kitchenSinkUrl + '/api/orders');
  assert.ok([200, 401].includes(orders.status), 'orders ' + orders.status);
  for (const file of ['/AI.md', '/klar-index.json', '/ai/modules/Klar.Table.md', '/reference/index.html']) {
    assert.equal((await fetch(base + file)).status, 200, file);
  }
  assert.equal((await fetch(base + '/%ZZ')).status, 400);
  const b = await browser();
  t.after(() => b.close());
  await b.navigate(base + '/');
  await b.wait('document.body.innerText.includes("Clear interfaces. Ready for real work.")');
  assert.equal(await b.evaluate('document.querySelectorAll("h1").length'), 1);
  assert.equal(await b.evaluate('!!document.querySelector(\'a[href="#/orders"]\')'), false);
  assert.equal(await b.evaluate('getComputedStyle(document.querySelector(".local-app-link")).display'), 'block');
  await b.key('k', 2);
  await b.wait('document.activeElement.id === "website-search-input"');
  await b.key('Escape');
  for (const slug of ['button', 'table', 'calendar', 'workflow-builder', 'workflow-run', 'examples']) {
    await b.navigate(base + '/#/components/' + slug);
    await b.wait('document.body.innerText.includes(' + JSON.stringify(slug === 'examples' ? 'Real applications' : 'API reference:') + ')');
    assert.equal(await b.evaluate('document.querySelectorAll("h1").length'), 1, slug);
  }
  for (const href of ['/calendar-app/', '/calendar-app/#/workplace', '/calendar-app/#/invitations', '/calendar-app/#/import', '/kitchen-sink-app/', '/realworld-app/']) {
    assert.equal(await b.evaluate(`Array.from(document.querySelectorAll('a')).some(a => a.getAttribute('href') === ${JSON.stringify(href)})`), true, href);
    assert.equal((await fetch(base + href)).status, 200, href);
  }
  await b.navigate(base + '/#/orders');
  await b.wait('document.body.innerText.includes("Page not found")');
  assert.deepEqual(b.errors, []);
});
