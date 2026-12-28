// Klar.RuleBuilder in a narrow column (Pulse's alert rule form: about 400 px), on the website
// gallery page "Rules", in a real browser with real mouse and key events (CDP). A 400 px form on a
// wide screen leaves the builder about 190 px; its four buttons per condition took 104 px of that.
//   1. the empty builder ("rules-empty") squeezed to 190 px gets a condition; its first field is
//      Customer, a text field, and its value input is at least 100 px wide (it was squeezed to
//      0 px, so a click landed on the builder and typing was lost);
//   2. a click on the value input focuses it and typed text arrives in it;
//   3. the field and operator pickers keep a usable width too.
//   4. at 320, 400, 480 and 640 px the value is at least 160 px and nothing sticks out of the line;
//   5. at 800 px the move / copy / remove buttons stay on the condition's line (beside the editor).
// It runs against website/main.js: rebuild the website after `npm run gen:css` (the layout is in
// css/Rules.css), or try the css before that with KLAR_EXTRA_CSS=css/Rules.css.
// KLAR_WEBSITE_MAIN (a path) serves another main.js than website/main.js.
// KLAR_EXTRA_CSS (a path) adds a stylesheet after Klar's own (to try css/*.css before gen:css).
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from './lib/browser.mjs';

const site = fileURLToPath(new URL('../website/', import.meta.url));
const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json', '.svg': 'image/svg+xml' };
const q = s => JSON.stringify(s);
const id = 'rules-empty';

function serve() {
  const server = http.createServer((request, response) => {
    const name = decodeURIComponent(new URL(request.url, 'http://localhost').pathname);
    const file = name === '/main.js' && process.env.KLAR_WEBSITE_MAIN
      ? path.resolve(process.env.KLAR_WEBSITE_MAIN)
      : path.join(site, name === '/' ? 'index.html' : name);
    if (!fs.existsSync(file) || fs.statSync(file).isDirectory() || (!file.startsWith(site) && file !== path.resolve(process.env.KLAR_WEBSITE_MAIN || '-'))) { response.writeHead(404); response.end(); return; }
    response.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'application/octet-stream', 'Cache-Control': 'no-store' });
    response.end(fs.readFileSync(file));
  });
  return new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(server)));
}

async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 80))))'); }

test('a text value keeps a usable width in a 190 px rule builder and takes typing', { timeout: 90000 }, async () => {
  const server = await serve();
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser();
  try {
    await b.send('Emulation.setDeviceMetricsOverride', { width: 1280, height: 900, deviceScaleFactor: 1, mobile: false });
    await b.navigate(`${base}/#/components/rules`, { until: `!!document.getElementById(${q(id)})` });
    if (process.env.KLAR_EXTRA_CSS) {
      const css = fs.readFileSync(process.env.KLAR_EXTRA_CSS, 'utf8');
      await b.evaluate(`(() => { const s = document.createElement('style'); s.textContent = ${q(css)}; document.head.appendChild(s); })()`);
    }
    // a form 400 px wide on a wide screen gives its fields column (minmax(0, 2fr) beside the
    // section title's minmax(180px, 1fr)) about 190 px: the builder of Pulse's alert rule form
    await b.evaluate(`(() => { const e = document.getElementById(${q(id)}); e.style.width = '190px'; e.style.maxWidth = '190px'; })()`);
    await b.click(`#${id}-n0-add-rule`);
    await frames(b);
    await b.wait(`!!document.querySelector('#${id} input[id$="-v0"]')`, 'the value input of the new condition');
    const sizes = await b.evaluate(`(() => {
      const builder = document.getElementById(${q(id)});
      const input = builder.querySelector('input[id$="-v0"]');
      const node = input.id.replace(/-v0$/, '');
      const width = sel => { const e = document.getElementById(sel); return e ? Math.round(e.getBoundingClientRect().width) : -1; };
      return { builder: Math.round(builder.getBoundingClientRect().width), input: input.id,
        value: Math.round(input.getBoundingClientRect().width), field: width(node + '-field'), op: width(node + '-op') };
    })()`);
    assert.ok(sizes.builder <= 190, `the builder is ${sizes.builder} px wide`);
    assert.ok(sizes.value >= 100, `the text value input is ${sizes.value} px wide: ${JSON.stringify(sizes)}`);
    assert.ok(sizes.field >= 80 && sizes.op >= 80, `the pickers are too narrow: ${JSON.stringify(sizes)}`);

    await b.click(`#${sizes.input}`);
    assert.equal(await b.evaluate('document.activeElement && document.activeElement.id'), sizes.input, 'a click on the value focuses it');
    await b.send('Input.insertText', { text: 'Acme' });
    await frames(b);
    assert.equal(await b.evaluate(`document.getElementById(${q(sizes.input)}).value`), 'Acme', 'typing arrives in the value');

    for (const width of [320, 400, 480, 640]) {
      await b.evaluate(`(() => { const e = document.getElementById(${q(id)}); e.style.width = '${width}px'; e.style.maxWidth = '${width}px'; })()`);
      await frames(b);
      const at = await b.evaluate(`(() => {
        const condition = document.getElementById(${q(sizes.input)}).closest('.klar-rules__condition');
        const end = condition.getBoundingClientRect().right;
        return { value: Math.round(document.getElementById(${q(sizes.input)}).getBoundingClientRect().width),
          out: [...condition.querySelectorAll('input, button')].filter(e => e.getBoundingClientRect().right > end + 1).length };
      })()`);
      assert.ok(at.value >= 160 && at.out === 0, `at ${width} px: ${JSON.stringify(at)}`);
    }

    // a wide builder keeps the buttons on the line of the condition, right of the editor
    await b.evaluate(`(() => { const e = document.getElementById(${q(id)}); e.style.width = '800px'; e.style.maxWidth = '800px'; })()`);
    await frames(b);
    const wide = await b.evaluate(`(() => {
      const condition = document.getElementById(${q(sizes.input)}).closest('.klar-rules__condition');
      const box = sel => condition.querySelector(sel).getBoundingClientRect();
      const editor = box('.klar-rules__editor'), actions = box('.klar-rules__actions');
      return { editorTop: Math.round(editor.top), actionsTop: Math.round(actions.top), editorRight: Math.round(editor.right), actionsLeft: Math.round(actions.left) };
    })()`);
    assert.equal(wide.actionsTop, wide.editorTop, `at 800 px the buttons are on the condition's line: ${JSON.stringify(wide)}`);
    assert.ok(wide.actionsLeft >= wide.editorRight, `at 800 px the buttons are right of the editor: ${JSON.stringify(wide)}`);
    assert.deepEqual(b.errors, [], 'no console errors');
  } finally {
    await b.close();
    server.close();
  }
});
