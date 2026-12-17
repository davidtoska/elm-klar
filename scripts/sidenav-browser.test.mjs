// Klar.SideNav in the collapsed icon rail of the website's own AppShell, in a real browser
// (commits "Show SideNav rail labels as Klar tooltips on focus", "Open SideNav rail flyouts
// only when expanded and close them with Escape", "Leave Escape to the AppShell drawer and
// close rail groups when focus leaves"):
//   1. rail: Tab to a group button shows no flyout while aria-expanded="false"; Enter opens
//      it (aria-expanded="true", flyout visible); Escape hides it and keeps focus on the button;
//   2. rail: a top-level link focused by keyboard shows its tooltip (data-tip ::after);
//   3. rail: Tab out of an open group closes it (with a mouse, hover: hover; on a hover: none
//      device, such as headless Chrome on a Linux runner, the flyout stays shown by design, so
//      only aria-expanded = shown is checked there);
//   4. narrow AppShell (drawer) with the collapsed flag still on: Escape on a link inside an
//      open group closes the drawer;
//   5. rail: a closed group focused by keyboard shows its label as a tooltip (no native
//      title), an open one has none (its flyout's title names it);
//   6. rail: a group opened with the mouse closes when the mouse leaves it while focus is
//      elsewhere (Safari does not focus a clicked button, or focus left while the mouse
//      hovered), so aria-expanded is not "true" over a hidden flyout; with focus on its
//      button it stays open and shown.
// KLAR_WEBSITE_MAIN (a path) serves another main.js than website/main.js.
import assert from 'node:assert/strict';
import fs from 'node:fs';
import http from 'node:http';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from './lib/browser.mjs';

const site = fileURLToPath(new URL('../website/', import.meta.url));
const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json', '.svg': 'image/svg+xml' };
const nav = '#klar-website-nav';
const group = `${nav}-group-foundations`;
const group2 = `${nav}-group-basics`;
const shell = '#klar-website';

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

// Two animation frames and a short pause: Elm draws in requestAnimationFrame.
async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 80))))'); }
async function press(b, key) { await b.key(key); await frames(b); }
const q = s => JSON.stringify(s);
// State of the group whose button has this selector.
const state = (b, button) => b.evaluate(`(() => {
  const g = document.querySelector(${q(button)});
  const li = g.closest('li');
  const kids = li.querySelector('.klar-side-nav__children');
  const a = document.activeElement;
  return { expanded: g.getAttribute('aria-expanded'), flyout: !!kids && kids.offsetHeight > 0 && getComputedStyle(kids).display !== 'none',
           focus: a && a.id, focusIsButton: a === g, focusInsideItem: li.contains(a) };
})()`);

async function open(b, base, width, collapse) {
  await b.send('Emulation.setDeviceMetricsOverride', { width, height: 900, deviceScaleFactor: 1, mobile: false });
  await b.navigate('about:blank');
  await b.navigate(`${base}/#/`);
  await b.wait(`!!document.querySelector(${q(group)})`, 'the website menu');
  await frames(b);
  if (collapse) {
    // The button at the top left of the wide shell ("Hide the sidebar").
    await b.click(`${shell} .klar-app-shell__toggle:not(.klar-app-shell__toggle--narrow)`);
    await frames(b);
    await b.wait(`!!document.querySelector(${q(nav + '.klar-side-nav--collapsed, ' + nav + ' .klar-side-nav--collapsed')}) || document.querySelector(${q(nav)}).classList.contains('klar-side-nav--collapsed')`, 'a collapsed rail');
  }
}

test('SideNav icon rail and drawer keyboard behaviour', { timeout: 300000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser({ waitMs: 60000, commandMs: 60000 });
  t.after(() => b.close());

  await t.test('1. a closed group shows no flyout on focus; Enter opens it; Escape closes it and keeps focus', async () => {
    await open(b, base, 1500, true);
    // The link before the first group, then a real Tab.
    await b.evaluate(`document.querySelector(${q(nav + ' a.klar-side-nav__link')}).focus()`);
    const links = await b.evaluate(`document.querySelectorAll(${q(nav + ' a.klar-side-nav__link--root')}).length`);
    for (let i = 0; i < links; i++) {
      await press(b, 'Tab');
      if ((await state(b, group)).focusIsButton) break;
    }
    let s = await state(b, group);
    assert.ok(s.focusIsButton, `Tab reaches the group button: ${JSON.stringify(s)}`);
    assert.equal(s.expanded, 'false');
    assert.equal(s.flyout, false, `no flyout while aria-expanded="false": ${JSON.stringify(s)}`);
    await press(b, 'Enter');
    s = await state(b, group);
    assert.equal(s.expanded, 'true', `Enter expands: ${JSON.stringify(s)}`);
    assert.equal(s.flyout, true, `the flyout shows: ${JSON.stringify(s)}`);
    await press(b, 'Escape');
    s = await state(b, group);
    assert.equal(s.expanded, 'false', `Escape collapses: ${JSON.stringify(s)}`);
    assert.equal(s.flyout, false, `the flyout is hidden: ${JSON.stringify(s)}`);
    assert.ok(s.focusIsButton, `focus is on the group button: ${JSON.stringify(s)}`);
  });

  await t.test('2. a top-level link focused by keyboard shows its tooltip', async () => {
    await open(b, base, 1500, true);
    await b.evaluate(`document.activeElement.blur()`);
    // Tab into the rail from the skip link until a root link has focus.
    await b.evaluate(`document.querySelector(${q(shell + ' .klar-app-shell__toggle:not(.klar-app-shell__toggle--narrow)')}).focus()`);
    let tip;
    for (let i = 0; i < 12 && !tip; i++) {
      await press(b, 'Tab');
      tip = await b.evaluate(`(() => {
        const a = document.activeElement;
        if (!a || !a.matches(${q(nav + ' a.klar-side-nav__link[data-tip]')})) return null;
        const c = getComputedStyle(a, '::after');
        return { tip: a.getAttribute('data-tip'), content: c.content, display: c.display, visibility: c.visibility, opacity: c.opacity, label: a.textContent.trim() };
      })()`);
    }
    assert.ok(tip, 'Tab reaches a rail link with a data-tip');
    assert.ok(tip.tip.length > 0, JSON.stringify(tip));
    // The tip fades in: wait for the animation to end.
    await b.wait('(() => { const a = document.activeElement; return a && Number(getComputedStyle(a, "::after").opacity) > 0.9; })()', 'the tooltip to fade in').catch(() => {});
    tip = await b.evaluate('(() => { const a = document.activeElement, c = getComputedStyle(a, "::after"); return { tip: a.getAttribute("data-tip"), content: c.content, display: c.display, visibility: c.visibility, opacity: c.opacity }; })()');
    // The tip fades in: wait for the animation to end, then read it again.
    await b.wait('(() => { const a = document.activeElement; return !!a && Number(getComputedStyle(a, "::after").opacity) > 0.9; })()', 'the tooltip to fade in');
    tip = await b.evaluate(`(() => { const a = document.activeElement, c = getComputedStyle(a, '::after'); return { tip: a.getAttribute('data-tip'), content: c.content, display: c.display, visibility: c.visibility, opacity: c.opacity }; })()`);
    assert.ok(tip.content && tip.content !== 'none' && tip.content !== 'normal' && tip.content.includes(tip.tip), `the ::after shows the label: ${JSON.stringify(tip)}`);
    assert.notEqual(tip.display, 'none', JSON.stringify(tip));
    assert.notEqual(tip.visibility, 'hidden', JSON.stringify(tip));
    assert.ok(Number(tip.opacity) > 0, JSON.stringify(tip));
  });

  await t.test('3. Tab out of an open group closes it', async () => {
    await open(b, base, 1500, true);
    await b.evaluate(`document.querySelector(${q(group)}).focus()`);
    await press(b, 'Enter');
    let s = await state(b, group);
    assert.equal(s.expanded, 'true', JSON.stringify(s));
    assert.equal(s.flyout, true, JSON.stringify(s));
    // Tab through the flyout until focus is outside the group.
    for (let i = 0; i < 40 && (await state(b, group)).focusInsideItem; i++) await press(b, 'Tab');
    s = await state(b, group);
    assert.equal(s.focusInsideItem, false, `focus left the group: ${JSON.stringify(s)}`);
    // On every device aria-expanded says what is shown.
    assert.equal(s.expanded, String(s.flyout), `aria-expanded matches the flyout: ${JSON.stringify(s)}`);
    // With a mouse (hover: hover) focus alone shows the flyout, so it closes; on a touch
    // screen (hover: none) an open flyout stays until it is tapped again, by design. Headless
    // Chrome on a Linux runner without a mouse (GitHub CI) reports hover: none.
    if (await b.evaluate('matchMedia("(hover: hover)").matches')) {
      assert.equal(s.expanded, 'false', `the group closed: ${JSON.stringify(s)}`);
      assert.equal(s.flyout, false, JSON.stringify(s));
    }
    // And the next group is not opened by the move.
    assert.equal((await state(b, group2)).expanded, 'false');
  });

  await t.test('4. narrow drawer with the collapsed flag: Escape in an open group closes the drawer', async () => {
    await open(b, base, 1500, true);
    await b.send('Emulation.setDeviceMetricsOverride', { width: 700, height: 900, deviceScaleFactor: 1, mobile: false });
    await frames(b);
    const drawer = `document.querySelector(${q(shell)}).classList.contains('klar-app-shell--drawer-open')`;
    assert.equal(await b.evaluate(drawer), false, 'the drawer starts closed');
    await b.click(`#klar-website-menu`);
    await frames(b);
    assert.equal(await b.evaluate(drawer), true, 'the menu button opens the drawer');
    assert.equal(await b.evaluate(`document.querySelector(${q(nav)}).classList.contains('klar-side-nav--collapsed')`), true, 'the collapsed flag is still on');
    await b.click(group);
    await frames(b);
    let s = await state(b, group);
    assert.equal(s.expanded, 'true', `the group opens in place: ${JSON.stringify(s)}`);
    await b.evaluate(`document.querySelector(${q(group)}).closest('li').querySelector('.klar-side-nav__children a').focus()`);
    await frames(b);
    s = await state(b, group);
    assert.ok(s.focusInsideItem && !s.focusIsButton, `focus is on a link in the group: ${JSON.stringify(s)}`);
    await press(b, 'Escape');
    assert.equal(await b.evaluate(drawer), false, 'Escape closed the drawer');
  });

  await t.test('5. a closed group focused by keyboard shows its tooltip; an open one has none', async () => {
    await open(b, base, 1500, true);
    // A real Tab from the link before the group, so that :focus-visible matches.
    await b.evaluate(`document.querySelector(${q(nav + ' a.klar-side-nav__link')}).focus()`);
    for (let i = 0; i < 12 && !(await state(b, group)).focusIsButton; i++) await press(b, 'Tab');
    const s = await state(b, group);
    assert.ok(s.focusIsButton, `Tab reaches the group button: ${JSON.stringify(s)}`);
    assert.equal(s.expanded, 'false', JSON.stringify(s));
    const read = `(() => { const g = document.querySelector(${q(group)}), c = getComputedStyle(g, '::after');
      return { tip: g.getAttribute('data-tip'), title: g.getAttribute('title'), label: g.querySelector('.klar-side-nav__label').textContent.trim(),
               content: c.content, display: c.display, opacity: c.opacity }; })()`;
    await b.wait(`(() => { const g = document.querySelector(${q(group)}); return Number(getComputedStyle(g, '::after').opacity) > 0.9; })()`, 'the group tooltip to fade in');
    let tip = await b.evaluate(read);
    assert.equal(tip.tip, tip.label, `the tip is the group's label: ${JSON.stringify(tip)}`);
    assert.ok(!tip.title, `no native title beside it: ${JSON.stringify(tip)}`);
    assert.ok(tip.content.includes(tip.label), `the ::after shows the label: ${JSON.stringify(tip)}`);
    assert.notEqual(tip.display, 'none', JSON.stringify(tip));
    await press(b, 'Enter');
    tip = await b.evaluate(read);
    assert.equal(tip.tip, null, `an open group has no tip: ${JSON.stringify(tip)}`);
    assert.ok(!tip.content.includes(tip.label), `no ::after with the label: ${JSON.stringify(tip)}`);
    assert.equal((await state(b, group)).flyout, true);
  });

  await t.test('6. a group opened with the mouse closes when the mouse leaves it without the focus', async () => {
    const centre = () => b.evaluate(`(() => { const r = document.querySelector(${q(group)}).getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
    const move = async position => { await b.send('Input.dispatchMouseEvent', { type: 'mouseMoved', ...position }); await frames(b); };
    const away = { x: 1450, y: 850 };
    const clickAt = async position => {
      await b.send('Input.dispatchMouseEvent', { type: 'mousePressed', ...position, button: 'left', clickCount: 1 });
      await b.send('Input.dispatchMouseEvent', { type: 'mouseReleased', ...position, button: 'left', clickCount: 1 });
      await frames(b);
    };

    // Focus on the button: the group stays open after the mouse leaves (focus shows it).
    await open(b, base, 1500, true);
    let at = await centre();
    await move(at);
    await clickAt(at);
    await b.evaluate(`document.querySelector(${q(group)}).focus()`);
    await frames(b);
    let s = await state(b, group);
    assert.equal(s.expanded, 'true', `the click opens the group: ${JSON.stringify(s)}`);
    await move(away);
    s = await state(b, group);
    assert.equal(s.expanded, 'true', `focus keeps it open: ${JSON.stringify(s)}`);
    assert.equal(s.flyout, true, `and shown: ${JSON.stringify(s)}`);

    // No focus in the group (a click in Safari, or focus that left while the mouse
    // hovered): the mouse leaving hides the flyout, and the group closes with it.
    await open(b, base, 1500, true);
    at = await centre();
    await move(at);
    await clickAt(at);
    await b.evaluate('document.activeElement && document.activeElement.blur()');
    await frames(b);
    s = await state(b, group);
    assert.equal(s.expanded, 'true', `the hover keeps it open while focus is gone: ${JSON.stringify(s)}`);
    assert.equal(s.flyout, true, `the hover shows it: ${JSON.stringify(s)}`);
    await move(away);
    s = await state(b, group);
    assert.equal(s.flyout, false, `the flyout is hidden: ${JSON.stringify(s)}`);
    assert.equal(s.expanded, 'false', `and the group closed with it: ${JSON.stringify(s)}`);
  });
});
