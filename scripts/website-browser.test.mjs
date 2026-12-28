import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import { once } from 'node:events';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from './lib/browser.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));

test('website serves docs, navigates components, searches and shuts down cleanly', { timeout: 180000 }, async t => {
  const child = spawn(process.execPath, ['scripts/serve-website.mjs', '0', '--no-build'], {
    cwd: root,
    windowsHide: true,
    stdio: ['ignore', 'pipe', 'pipe', 'ipc'],
  });
  let output = '';
  child.stdout.on('data', data => { output += data; });
  child.stderr.on('data', data => { output += data; });
  t.after(async () => {
    if (child.exitCode === null) {
      const exited = once(child, 'exit');
      child.send({ type: 'shutdown' });
      await exited;
    }
  });
  const ready = await new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(Error('Website startup timed out: ' + output)), 60000);
    child.once('error', error => { clearTimeout(timer); reject(error); });
    child.once('exit', code => { clearTimeout(timer); reject(Error(`Website exited (${code}): ${output}`)); });
    child.on('message', message => { if (message?.type === 'ready') { clearTimeout(timer); resolve(message); } });
  });
  const base = ready.url.replace(/\/$/, '');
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
  await b.key('k', 2);
  await b.wait('document.activeElement.id === "website-search-input"');
  await b.key('Escape');
  for (const slug of ['button', 'table', 'calendar', 'workflow-builder', 'workflow-run', 'print', 'examples']) {
    await b.navigate(base + '/#/components/' + slug);
    await b.wait('document.body.innerText.includes(' + JSON.stringify(slug === 'examples' ? 'Real applications' : 'API reference:') + ')');
    assert.equal(await b.evaluate('document.querySelectorAll("h1").length'), 1, slug);
  }
  for (const app of ['calendar', 'kitchen-sink', 'realworld']) {
    const href = `https://github.com/davidtoska/elm-klar-apps/tree/main/apps/${app}`;
    assert.equal(
      await b.evaluate(`Array.from(document.querySelectorAll('a')).some(a => a.getAttribute('href') === ${JSON.stringify(href)})`),
      true,
      href,
    );
  }
  await b.navigate(base + '/#/orders');
  await b.wait('document.body.innerText.includes("Page not found")');
  assert.deepEqual(b.errors, []);
});
