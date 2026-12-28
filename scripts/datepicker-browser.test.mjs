// The date and time pickers with real key presses on the website's "Date and time"
// gallery page: the calendar opens from the keyboard, arrows and PageDown move the
// focused day, Enter picks and Escape closes, and focus goes back to the field each
// time (never to BODY). Escape in a field with half-typed text undoes the typing and
// keeps focus in the field; the handled Escape never reaches the document, so an
// enclosing Klar.Modal stays open, and an Escape with nothing to undo still does.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from './lib/browser.mjs';

// KLAR_WEBSITE_DIR points at another build of the website (a scratch build of the
// current source); the default is the repository's website/ (npm run build:website).
const site = path.resolve(process.env.KLAR_WEBSITE_DIR || fileURLToPath(new URL('../website/', import.meta.url))) + path.sep;
const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json', '.svg': 'image/svg+xml' };

function serve(root) {
  const server = http.createServer((request, response) => {
    const name = decodeURIComponent(new URL(request.url, 'http://localhost').pathname);
    const file = path.join(root, name === '/' ? 'index.html' : name);
    if (!file.startsWith(root) || !fs.existsSync(file) || fs.statSync(file).isDirectory()) { response.writeHead(404); response.end(); return; }
    response.writeHead(200, { 'Content-Type': types[path.extname(file)] || 'application/octet-stream', 'Cache-Control': 'no-store' });
    response.end(fs.readFileSync(file));
  });
  return new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(server)));
}

const ALT = 1;
async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 150))))'); }
const focused = b => b.evaluate('document.activeElement.id || document.activeElement.tagName');
const value = (b, id) => b.evaluate(`document.getElementById(${JSON.stringify(id)}).value`);
const exists = (b, id) => b.evaluate(`!!document.getElementById(${JSON.stringify(id)})`);

// Records every Escape that bubbles up to the document, where an enclosing Modal
// would see it.
const escapesAtDocument = b => b.evaluate('window.__klarEscapes.length');

async function open(b, base) {
  await b.navigate('about:blank');
  await b.navigate(`${base}/#/components/date-and-time`);
  await b.wait('!!document.getElementById("date-value") && !!document.getElementById("time-value") && !!document.getElementById("range-value-from")');
  await b.evaluate('window.__klarEscapes = []; document.addEventListener("keydown", e => { if (e.key === "Escape") window.__klarEscapes.push(e.defaultPrevented); })');
  await frames(b);
}

// Focus a field without opening anything, select its text and type over it.
async function typeInto(b, id, text) {
  await b.text('#' + id, text);
  await frames(b);
  assert.equal(await value(b, id), text, `typed into ${id}`);
  assert.equal(await focused(b), id, `focus stays in ${id} while typing`);
}

test('date and time pickers with the keyboard', { timeout: 240000 }, async t => {
  const server = await serve(site);
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser();
  t.after(() => b.close());

  await t.test('DatePicker: ArrowDown opens, arrows and PageDown move, Enter picks, Escape closes', async () => {
    await open(b, base);
    const popup = 'date-value-popup';
    const day = iso => `date-value-popup-cal-d-${iso}`;
    const start = await value(b, 'date-value');
    assert.match(start, /^\d{4}-\d{2}-\d{2}$/);
    await b.click('#date-value');
    assert.equal(await exists(b, popup), false, 'a click in the field does not open the calendar');

    await b.key('ArrowDown');
    await b.wait(`document.activeElement.id === ${JSON.stringify(day(start))}`, 'focus on the chosen day in the open calendar');
    const dialog = await b.evaluate(`(() => { const d = document.getElementById(${JSON.stringify(popup)}); return { role: d.getAttribute('role'), label: d.getAttribute('aria-label'), modal: d.getAttribute('aria-modal') }; })()`);
    assert.equal(dialog.role, 'dialog');
    assert.ok(dialog.label && dialog.label.length > 0, 'the dialog is named');
    // Non-modal on purpose (Tab out closes it), so it does not claim aria-modal.
    assert.equal(dialog.modal, null);
    assert.equal(await b.evaluate(`document.getElementById("date-value-button").getAttribute("aria-expanded")`), 'true');

    const next = new Date(start + 'T12:00:00Z');
    next.setUTCDate(next.getUTCDate() + 1);
    const nextIso = next.toISOString().slice(0, 10);
    await b.key('ArrowRight');
    await b.wait(`document.activeElement.id === ${JSON.stringify(day(nextIso))}`, 'ArrowRight moves one day');

    await b.key('ArrowDown');
    const week = new Date(next); week.setUTCDate(week.getUTCDate() + 7);
    const weekIso = week.toISOString().slice(0, 10);
    await b.wait(`document.activeElement.id === ${JSON.stringify(day(weekIso))}`, 'ArrowDown moves one week');

    await b.send('Input.dispatchKeyEvent', { type: 'keyDown', key: 'PageDown', code: 'PageDown', windowsVirtualKeyCode: 34 });
    await b.send('Input.dispatchKeyEvent', { type: 'keyUp', key: 'PageDown', code: 'PageDown', windowsVirtualKeyCode: 34 });
    await frames(b);
    const [y, m, d] = weekIso.split('-').map(Number);
    const lastOfNext = new Date(Date.UTC(y, m + 1, 0)).getUTCDate();
    const monthIso = `${m === 12 ? y + 1 : y}-${String(m === 12 ? 1 : m + 1).padStart(2, '0')}-${String(Math.min(d, lastOfNext)).padStart(2, '0')}`;
    await b.wait(`document.activeElement.id === ${JSON.stringify(day(monthIso))}`, 'PageDown moves one month');

    await b.key('Enter');
    await b.wait(`!document.getElementById(${JSON.stringify(popup)})`, 'Enter closes the calendar');
    await frames(b);
    assert.equal(await value(b, 'date-value'), monthIso, 'Enter picks the focused day');
    assert.equal(await focused(b), 'date-value', 'focus is back in the field after Enter');

    await b.key('ArrowDown', ALT);
    await b.wait(`document.activeElement.id === ${JSON.stringify(day(monthIso))}`, 'Alt+ArrowDown opens on the picked day');
    await b.key('ArrowLeft');
    const escapes = await escapesAtDocument(b);
    await b.key('Escape');
    await b.wait(`!document.getElementById(${JSON.stringify(popup)})`, 'Escape closes the calendar');
    await frames(b);
    assert.equal(await focused(b), 'date-value', 'focus is back in the field after Escape');
    assert.equal(await value(b, 'date-value'), monthIso, 'Escape picks nothing');
    assert.equal(await escapesAtDocument(b), escapes, 'the Escape that closes the calendar does not reach an enclosing modal');
  });

  await t.test('DatePicker: Tab out of the open calendar closes it and moves on', async () => {
    await open(b, base);
    await b.click('#date-value');
    await b.key('ArrowDown');
    await b.wait('!!document.getElementById("date-value-popup") && document.activeElement.id.startsWith("date-value-popup")', 'the calendar has focus');
    for (let i = 0; i < 12 && await exists(b, 'date-value-popup'); i++) await b.key('Tab');
    assert.equal(await exists(b, 'date-value-popup'), false, 'tabbing out closes the calendar');
    const now = await focused(b);
    assert.notEqual(now, 'BODY', 'focus did not fall to BODY');
    assert.ok(!now.startsWith('date-value-popup'), `focus left the calendar (${now})`);
  });

  await t.test('DatePicker: Escape in the field undoes the typing and keeps focus there', async () => {
    await open(b, base);
    const before = await value(b, 'date-value');
    await typeInto(b, 'date-value', '2026-11');
    const escapes = await escapesAtDocument(b);
    await b.key('Escape');
    await frames(b);
    assert.equal(await value(b, 'date-value'), before, 'Escape restores the text from before the typing');
    assert.equal(await focused(b), 'date-value', 'focus stays in the field');
    assert.equal(await exists(b, 'date-value-popup'), false, 'the calendar did not open');
    assert.equal(await escapesAtDocument(b), escapes, 'the undoing Escape does not reach an enclosing modal');
    // Nothing left to undo: the next Escape is not taken, so a modal would close.
    await b.key('Escape');
    assert.equal(await escapesAtDocument(b), escapes + 1, 'an Escape with nothing to undo goes on to the page');
    assert.equal(await value(b, 'date-value'), before);
  });

  await t.test('DateRangePicker: Escape in either field undoes the typing of the period', async () => {
    await open(b, base);
    const from = await value(b, 'range-value-from');
    const to = await value(b, 'range-value-to');
    await typeInto(b, 'range-value-to', '2026-12');
    const escapes = await escapesAtDocument(b);
    await b.key('Escape');
    await frames(b);
    assert.equal(await value(b, 'range-value-from'), from);
    assert.equal(await value(b, 'range-value-to'), to, 'Escape restores the end date text');
    assert.equal(await focused(b), 'range-value-to', 'focus stays in the field');
    assert.equal(await escapesAtDocument(b), escapes, 'the undoing Escape does not reach an enclosing modal');
    await b.key('Escape');
    assert.equal(await escapesAtDocument(b), escapes + 1, 'an Escape with nothing to undo goes on to the page');
  });

  await t.test('TimePicker: Escape closes the list first, then undoes the typing', async () => {
    await open(b, base);
    const before = await value(b, 'time-value');
    await typeInto(b, 'time-value', '09:');
    const escapes = await escapesAtDocument(b);
    if (await exists(b, 'time-value-popup')) {
      await b.key('Escape');
      await b.wait('!document.getElementById("time-value-popup")', 'Escape closes the list');
      assert.equal(await value(b, 'time-value'), '09:', 'closing the list keeps the typed text');
      assert.equal(await focused(b), 'time-value');
    }
    await b.key('Escape');
    await frames(b);
    assert.equal(await value(b, 'time-value'), before, 'Escape restores the text from before the typing');
    assert.equal(await focused(b), 'time-value', 'focus stays in the field');
    assert.equal(await escapesAtDocument(b), escapes, 'neither Escape reaches an enclosing modal');
    await b.key('Escape');
    assert.equal(await escapesAtDocument(b), escapes + 1, 'an Escape with nothing to undo goes on to the page');
  });

  assert.deepEqual(b.errors, [], 'no errors in the console');
});
