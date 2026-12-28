// The browser test tools themselves (scripts/lib/browser.mjs): that `click` presses what it was
// asked to press and says when it cannot, that `rows` counts data rows only, and what
// `checkPage` reports. Small pages of plain HTML with Klar's class names, and the website's
// own table and tree pages for the real markup.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { after, before, test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser, checkPage } from './lib/browser.mjs';

const site = fileURLToPath(new URL('../website/', import.meta.url));
let b;
let server;
let base;

before(async () => {
  server = http.createServer((request, response) => {
    const name = decodeURIComponent(new URL(request.url, 'http://localhost').pathname);
    const file = path.join(site, name === '/' ? 'index.html' : name);
    if (!file.startsWith(site) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) { response.writeHead(404); response.end(); return; }
    response.writeHead(200, { 'Content-Type': file.endsWith('.js') ? 'text/javascript' : 'text/html; charset=utf-8' });
    response.end(fs.readFileSync(file));
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  base = `http://127.0.0.1:${server.address().port}`;
  b = await browser({ waitMs: 30000 });
});
after(async () => {
  await b?.close();
  await new Promise(resolve => server.close(resolve));
});

// Draws `html` on an empty page, where every click is kept in `window.hits` as the id it landed on.
async function show(html, script = '') {
  await b.evaluate(`(() => {
    document.body.innerHTML = ${JSON.stringify('<style>body{margin:0}</style>' + html)};
    window.hits = [];
    document.body.onclick = e => { window.hits.push(e.target.id); };
    ${script}
  })()`);
}
const hits = () => b.evaluate('window.hits');

test('click finds the target again when the scroll makes the page draw itself anew', async () => {
  // A virtual list: rows of guessed height are drawn on the frame after a scroll, and the rows
  // above turn out taller, so everything below them moves.
  await show('<div id="list" style="height:300px;overflow:auto"></div>', `
    const list = document.getElementById('list');
    const draw = tall => { list.innerHTML = Array.from({ length: 200 }, (_, i) => '<div class="row" id="r' + i + '" style="height:' + (tall && i < 95 ? 24 : 20) + 'px">Row ' + i + '</div>').join(''); };
    draw(false);
    list.onscroll = () => { list.onscroll = null; requestAnimationFrame(() => { const top = list.scrollTop; draw(true); list.scrollTop = top; }); };
  `);
  await b.click('.row', 'Row 100');
  assert.deepEqual(await hits(), ['r100']);
});

test('click waits for a target that is sliding in', async () => {
  await show('<button id="go" style="position:absolute;top:20px;left:600px;width:60px">Go</button>', `
    const go = document.getElementById('go'); let left = 600;
    const step = () => { left -= 100; go.style.left = left + 'px'; if (left > 100) requestAnimationFrame(step); };
    requestAnimationFrame(step);
  `);
  await b.click('#go');
  assert.deepEqual(await hits(), ['go']);
});

test('click does not take a page that has drawn nothing for one that stands still', async () => {
  // A busy machine: frames come so late that two measurements fall between them.
  await show('<button id="go" style="position:absolute;top:20px;left:600px;width:60px">Go</button>', `
    window.frame = window.requestAnimationFrame;
    window.requestAnimationFrame = f => setTimeout(() => window.frame.call(window, f), 200);
    const go = document.getElementById('go');
    go.onclick = () => { window.hits.push(go.style.left); };
    setTimeout(() => { go.style.left = '100px'; }, 600);
  `);
  try {
    await b.click('#go');
    assert.deepEqual(await hits(), ['100px', 'go']);
  } finally {
    await b.evaluate('window.requestAnimationFrame = window.frame; true');
  }
});

test('click waits for a cover that goes away, and names one that stays', async () => {
  const page = '<button id="save" style="position:absolute;top:20px;left:20px">Save</button><div id="toast-1" class="klar-toast" style="position:fixed;inset:0;background:#fff">Order saved</div>';
  await show(page, `setTimeout(() => document.getElementById('toast-1').remove(), 500);`);
  await b.click('#save');
  assert.deepEqual(await hits(), ['save']);

  await show(page);
  await assert.rejects(b.click('#save'), /#save is covered.*<div id="toast-1" class="klar-toast"> "Order saved"/);
  assert.deepEqual(await hits(), []);
  await b.click('#save', undefined, { force: true });
  assert.deepEqual(await hits(), ['toast-1']);
});

test('click means the button of the topmost dialog, not its namesakes behind', async () => {
  const cover = 'position:fixed;inset:0;background:#fff';
  await show(`<div inert><button id="page-cancel">Cancel</button></div>
    <div role="dialog" aria-modal="true" style="${cover}"><button id="form-cancel">Cancel</button></div>
    <div role="alertdialog" aria-modal="true" style="${cover}"><button id="question-cancel" style="margin:100px">Cancel</button></div>
    <button id="undo" style="position:fixed;bottom:0;right:0">Undo</button>`);
  await b.click('button', 'Cancel');
  await b.click('button');
  await b.click('button', 'Undo');
  assert.deepEqual(await hits(), ['question-cancel', 'question-cancel', 'undo']);
  await assert.rejects(b.click('#form-cancel'), /#form-cancel is covered/);
});

test('click accepts labels, inputs drawn over with opacity 0, and targets that let presses through', async () => {
  await show(`
    <label id="label" style="position:relative;display:block;width:200px"><input id="radio" type="radio" style="position:absolute;inset:0;width:100%;height:100%;opacity:0;margin:0"><span id="word">Week</span></label>
    <label for="check" id="for">Late</label><input id="check" type="checkbox">
    <div style="position:relative;width:200px"><span id="choose">Choose file</span><input id="file" type="text" style="position:absolute;inset:0;opacity:0"></div>
    <div id="around"><button id="off" disabled style="pointer-events:none">Off</button></div>`);
  await b.click('#word');
  assert.equal(await b.evaluate('document.getElementById("radio").checked'), true);
  await b.click('#label');
  await b.click('#radio');
  await b.click('#for');
  assert.equal(await b.evaluate('document.getElementById("check").checked'), true);
  await b.click('#choose');
  assert.equal(await b.evaluate('document.activeElement.id'), 'file');
  await b.click('#off');
  assert.equal((await hits()).at(-1), 'around');
});

test('click on an element that stands still takes no more than a few frames', async () => {
  await show('<button id="go">Go</button>');
  const times = [];
  for (let i = 0; i < 9; i++) { const from = performance.now(); await b.click('#go'); times.push(performance.now() - from); }
  // four frames, two before and two after the press; the rest is room for a busy machine
  assert.ok(times.sort((x, y) => x - y)[4] < 250, `median ${times[4]} ms`);
});

const klarTable = (rows, busy = '') => `<table id="t" class="klar-table__table" ${busy}><tbody class="klar-table__body">${rows}</tbody></table>`;

test('rows waits for the data and counts nothing else', async () => {
  const data = `<tr class="klar-table__row klar-table__group-row"><td>Oslo</td></tr>
    <tr class="klar-table__row"><td>Order 1</td><td>100</td></tr>
    <tr class="klar-table__detail-row"><td>More</td></tr>
    <tr class="klar-table__row klar-table__row--alt"><td>Order 2</td><td>200</td></tr>
    <tr class="klar-table__row klar-table__subtotal-row"><td>Sum</td></tr>`;
  const skeleton = '<tr class="klar-table__row klar-table__row--skeleton" aria-hidden="true"><td>-</td></tr>'.repeat(5);
  await show(`<div id="box">${klarTable(skeleton, 'aria-busy="true"')}</div>`, `setTimeout(() => { document.getElementById('box').innerHTML = ${JSON.stringify(klarTable(data))}; }, 300);`);
  assert.deepEqual(await b.rows('#box'), ['Order 1 100', 'Order 2 200']);
  assert.deepEqual(await b.rows('#t', { atLeast: 2 }), ['Order 1 100', 'Order 2 200']);
  await show(klarTable('<tr class="klar-table__state-row"><td>No orders</td></tr>'));
  assert.deepEqual(await b.rows('table', { atLeast: 0 }), []);
});

test('rows returns the rows it waited for, also when the table refreshes right after', async () => {
  await show(klarTable('<tr class="klar-table__row"><td>Order 1</td></tr>'), `
    const table = document.getElementById('t');
    const all = table.querySelectorAll.bind(table);
    table.querySelectorAll = selector => { setTimeout(() => table.setAttribute('aria-busy', 'true')); return all(selector); };`);
  assert.deepEqual(await b.rows(), ['Order 1']);
  assert.equal(await b.evaluate('new Promise(done => setTimeout(() => done(document.getElementById("t").getAttribute("aria-busy")), 20))'), 'true');
});

test('rows leaves out a block that could not be loaded', async () => {
  const failed = '<tr class="klar-table__row klar-table__row--failed"><td>Could not load these rows</td></tr>';
  await show(klarTable('<tr class="klar-table__row"><td>Order 1</td></tr>' + failed));
  assert.deepEqual(await b.rows(), ['Order 1']);
  await show(klarTable(failed));
  assert.deepEqual(await b.rows('table', { atLeast: 0 }), []);
});

test('rows reads the tables of the website', async () => {
  await b.navigate(`${base}/#/components/table`);
  const all = await b.rows();
  assert.ok(all.length > 1 && all.every(text => text.length > 0), JSON.stringify(all));
  const plain = await b.evaluate('document.querySelector("table").tBodies[0].rows.length');
  assert.ok(all.length <= plain);
});

const sound = body => `<main><h1>Orders</h1>${body}</main>`;

test('key sends the menu key and Shift+F10 as a person does: a contextmenu event', async () => {
  await show('<button id="row">Row</button>', `document.addEventListener('contextmenu', e => { e.preventDefault(); window.hits.push(e.target.id); }); document.getElementById('row').focus();`);
  await b.key('F10', 8);
  assert.deepEqual(await hits(), ['row']);
  await b.key('ContextMenu');
  assert.deepEqual(await hits(), ['row', 'row']);
});

test('checkPage takes no id="" for an id used twice', async () => {
  await b.navigate('about:blank');
  await show(sound('<p id="">One</p><p id="">Two</p>'));
  await checkPage(b, 'empty ids');
  await show(sound('<p id="a">One</p><p id="a">Two</p>'));
  await assert.rejects(checkPage(b, 'the same id'), /a/);
});

test('checkPage skips what is hidden from assistive technology and keeps the placeholder rule', async () => {
  await b.navigate('about:blank');
  await show(sound('<div role="treeitem"><button aria-hidden="true" tabindex="-1">  </button>Oslo</div>'));
  await checkPage(b, 'a tree');
  await show(sound('<input id="q" placeholder="Search">'));
  await assert.rejects(checkPage(b, 'a search'), /1 problem\(s\):\n- unnamed input#q/);
});

test('checkPage reports cut amounts and segments, and lets other cut text be', async () => {
  const cut = 'width:40px;overflow:hidden;text-overflow:ellipsis;white-space:nowrap';
  const body = `
    <div class="klar-segmented"><div class="klar-segmented__content" style="width:30px;white-space:nowrap"><span class="klar-segmented__label">Every quarter</span></div></div>
    <table class="klar-table__table"><tbody class="klar-table__body">
      <tr class="klar-table__row klar-table__group-row"><td class="klar-table__td"><div class="klar-table__cell klar-table__group-aggregate" style="${cut}">NOK 7 000 000</div></td></tr>
      <tr class="klar-table__row"><td class="klar-table__td"><div class="klar-table__cell" style="${cut}">A long customer name</div></td>
        <td class="klar-table__td klar-table__td--right"><div class="klar-table__cell" style="${cut}">NOK 1 234 567</div></td></tr>
    </tbody><tfoot class="klar-table__foot"><tr><td class="klar-table__td"><div class="klar-table__cell" style="${cut}">NOK 9 999 999</div></td></tr></tfoot></table>`;
  await show(sound(body));
  await assert.rejects(checkPage(b), error => {
    assert.match(error.message, /found 4 problem/);
    assert.match(error.message, /text cut in a segment: "Every quarter"/);
    assert.match(error.message, /text cut in a right-aligned cell: "NOK 1 234 567"/);
    assert.match(error.message, /text cut in a table footer: "NOK 9 999 999"/);
    assert.match(error.message, /text cut in a group sum: "NOK 7 000 000"/);
    return true;
  });
  await show(sound(body.replaceAll('width:40px', 'width:400px').replaceAll('width:30px', 'width:300px')));
  await checkPage(b);
});

test('checkPage reports a group sum cut below its second line in a virtual table', async () => {
  // Klar's own stylesheet, from its sources
  const css = fs.readdirSync(new URL('../css/', import.meta.url)).map(name => fs.readFileSync(new URL('../css/' + name, import.meta.url), 'utf8')).join('\n');
  const row = kind => `<tr class="klar-table__row klar-table__${kind}-row"><td class="klar-table__td klar-table__td--right">
    <div class="klar-table__cell klar-table__group-aggregate"><span class="klar-table__aggregate">NOK 123 456 789 000,00</span></div></td></tr>`;
  const page = (kind, width) => sound(`<style>${css}</style><div class="klar-table klar-table--virtual" style="--_row-h:36px;--_cell-px:12px;width:${width}px">
    <table class="klar-table__table"><tbody class="klar-table__body">${row(kind)}</tbody></table></div>`);
  for (const kind of ['subtotal', 'group']) {
    await show(page(kind, 70));
    assert.equal(await b.evaluate('getComputedStyle(document.querySelector(".klar-table__aggregate")).webkitLineClamp'), '2');
    await assert.rejects(checkPage(b), /1 problem\(s\):\n- text cut in a group sum: "NOK 123 456 789 000,00"/);
    // one line, and two lines: nothing is cut
    for (const width of [400, 130]) {
      await show(page(kind, width));
      await checkPage(b, `${kind} ${width}`);
    }
  }
});

test('checkPage passes the tree page of the website', async () => {
  await b.navigate(`${base}/#/components/tree`);
  await b.wait('document.querySelectorAll("[role=treeitem] button[aria-hidden=true], [role=treeitem] [aria-hidden=true]").length > 0');
  const message = await checkPage(b).then(() => '', error => error.message);
  assert.doesNotMatch(message, /unnamed button/);
});
