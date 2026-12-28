// Klar.Menu.link in a real browser with real key events (CDP), on the "More actions" kebab menu
// of the gallery page "Basics" (website/src/Page/Gallery/Basics.elm): "Open" 0 (a link to the
// Tables page), "Archive" 1 (an action), a separator 2, "Download summary" 3 (a download link)
// and "Elm guide" 4 (a link to another site).
//   1. the keys that move the highlight onto a link move document.activeElement onto that <a>;
//      onto an action, focus goes back to the menu ([role=menu]);
//   2. Enter on a focused link follows it (the browser's click on the <a>), closes the menu and
//      gives focus back to the button; Enter on the "Open" link changes the page;
//   3. Escape from a focused link closes the menu and gives focus back to the button; Tab
//      closes it and moves focus on, out of the menu;
//   4. the pointer highlights a link without taking focus to it; Enter then moves focus to the
//      link, and a second Enter follows it.
// And on a small fixture page, compiled here, whose items change while the menu is open:
//   5. focus stays on the highlighted link wherever it moves to, so Enter follows that one, also
//      before focus has moved and in a menu just opened with the keyboard.
// KLAR_WEBSITE_MAIN (a path) serves another main.js than website/main.js.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from './lib/browser.mjs';
import { elmBinary } from './lib/elm-compiler.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));
const site = path.join(root, 'website') + path.sep;
const types = { '.html': 'text/html; charset=utf-8', '.js': 'text/javascript; charset=utf-8', '.css': 'text/css; charset=utf-8', '.json': 'application/json', '.svg': 'image/svg+xml' };
const menu = 'basics-menu-kebab';
const trigger = `${menu}-trigger`;
const item = i => `${menu}-item-${i}`;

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

// Two animation frames and a short pause: Elm draws in requestAnimationFrame, and the menu moves
// focus in one more frame (Browser.Dom.focus).
async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 60))))'); }
async function press(b, key, modifiers = 0) { await b.key(key, modifiers); await frames(b); await frames(b); }

const active = b => b.evaluate(`(() => { const a = document.activeElement; return { id: a.id, tag: a.tagName, role: a.getAttribute('role') }; })()`);
const isOpen = b => b.evaluate(`!!document.getElementById(${JSON.stringify(menu + '-popup')})`);

async function openPage(b, base) {
  await b.navigate('about:blank');
  await b.navigate(`${base}/#/components/basics`);
  await b.wait(`!!document.getElementById(${JSON.stringify(trigger)})`, 'the kebab menu');
  await frames(b);
  // Every click on a link is recorded before the browser acts on it: what Enter followed.
  await b.evaluate(`(() => { window.__followed = []; document.addEventListener('click', e => { const a = e.target.closest && e.target.closest('a[href]'); if (a) window.__followed.push(a.id); }, true); })()`);
}

async function openMenu(b) {
  await b.evaluate(`(() => { const e = document.getElementById(${JSON.stringify(trigger)}); e.scrollIntoView({ block: 'center' }); e.focus(); })()`);
  await frames(b);
  await press(b, 'ArrowDown');
  await b.wait(`!!document.getElementById(${JSON.stringify(menu + '-popup')})`, 'the menu is open');
  await frames(b);
}

test('Menu.link on the gallery kebab menu', { timeout: 180000 }, async t => {
  const server = await serve();
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser({ waitMs: 30000, commandMs: 30000 });
  t.after(() => b.close());
  // A followed download link saves nothing.
  await b.send('Browser.setDownloadBehavior', { behavior: 'deny' }).catch(() => {});

  await t.test('1. focus follows the keyboard highlight onto a link, and back to the menu on an action', async () => {
    await openPage(b, base);
    await openMenu(b);
    assert.deepEqual(await active(b), { id: item(0), tag: 'A', role: 'menuitem' }, 'opened at the first item, the Open link has focus');
    await press(b, 'End');
    assert.deepEqual(await active(b), { id: item(4), tag: 'A', role: 'menuitem' }, 'End: the last link has focus');
    assert.deepEqual(await b.evaluate(`(() => { const s = getComputedStyle(document.activeElement); return { outline: s.outlineStyle, underline: s.textDecorationLine, highlighted: document.activeElement.classList.contains('klar-menu__item--highlighted') }; })()`),
      { outline: 'none', underline: 'none', highlighted: true }, 'the focused link looks like a highlighted item: no focus ring, no underline');
    await press(b, 'ArrowUp');
    assert.equal((await active(b)).id, item(3), 'ArrowUp: the download link has focus');
    await press(b, 'ArrowUp');
    const onAction = await active(b);
    assert.equal(onAction.role, 'menu', `ArrowUp onto Archive: focus is back on the menu (${JSON.stringify(onAction)})`);
    assert.equal(await b.evaluate(`document.activeElement.getAttribute('aria-activedescendant')`), item(1), 'the menu names Archive');
    await press(b, 'ArrowDown');
    assert.equal((await active(b)).id, item(3), 'ArrowDown past the separator: the download link has focus');
  });

  await t.test('2. Enter on a focused link follows it, closes the menu and gives focus back to the button', async () => {
    await press(b, 'Enter');
    assert.deepEqual(await b.evaluate('window.__followed'), [item(3)], 'the browser clicked the download link');
    assert.equal(await isOpen(b), false, 'the menu closed');
    assert.equal((await active(b)).id, trigger, 'focus is back on the button');
  });

  await t.test('3. Escape and Tab from a focused link', async () => {
    await openMenu(b);
    await press(b, 'End');
    assert.equal((await active(b)).id, item(4), 'the last link has focus');
    await press(b, 'Escape');
    assert.equal(await isOpen(b), false, 'Escape closed the menu');
    assert.equal((await active(b)).id, trigger, 'Escape gave focus back to the button');
    await openMenu(b);
    await press(b, 'End');
    assert.equal((await active(b)).id, item(4), 'the last link has focus again');
    await press(b, 'Tab');
    assert.equal(await isOpen(b), false, 'Tab closed the menu');
    const after = await active(b);
    assert.ok(!after.id.startsWith(menu + '-item-') && after.id !== menu + '-popup', `Tab moved focus out of the menu: ${JSON.stringify(after)}`);
    assert.deepEqual(await b.evaluate('window.__followed'), [item(3)], 'nothing else was followed');
  });

  await t.test('4. the pointer highlights a link without focusing it; Enter focuses it, a second Enter follows it', async () => {
    await openMenu(b);
    await press(b, 'ArrowDown');
    assert.equal((await active(b)).role, 'menu', 'Archive highlighted: focus on the menu');
    const box = await b.evaluate(`(() => { const r = document.getElementById(${JSON.stringify(item(0))}).getBoundingClientRect(); return { x: r.x + r.width / 2, y: r.y + r.height / 2 }; })()`);
    await b.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: box.x, y: box.y });
    await frames(b); await frames(b);
    assert.equal(await b.evaluate(`document.getElementById(${JSON.stringify(menu + '-popup')}).getAttribute('aria-activedescendant')`), item(0), 'the pointer highlighted Open');
    assert.equal((await active(b)).role, 'menu', 'the pointer did not move focus to the link');
    await press(b, 'Enter');
    assert.equal(await isOpen(b), true, 'the first Enter keeps the menu open');
    assert.equal((await active(b)).id, item(0), 'the first Enter moved focus to the link');
    await press(b, 'Enter');
    await b.wait(`location.hash === '#/components/tables'`, 'the Open link went to the Tables page');
    assert.deepEqual(await b.evaluate('window.__followed'), [item(3), item(0)], 'the browser clicked the Open link');
  });

  assert.deepEqual(b.errors.filter(e => !String(e.url || '').includes('/__playground/') && !/download/i.test(JSON.stringify(e))), [], 'no console errors');
});

// The items of the fixture's menu are the words of a port message: "Orders" is a link to
// #orders, "!Archive" an action.
const main = String.raw`port module Main exposing (main)

import Browser
import Html
import Klar
import Klar.Link as Link
import Klar.Menu as Menu


port arrive : (List String -> msg) -> Sub msg


type Msg
    = MenuMsg Menu.Msg
    | Arrived (List String)
    | Picked String


type alias Model =
    { menu : Menu.State, names : List String, picked : String }


toItem : String -> Menu.Item Msg
toItem name =
    if String.startsWith "!" name then
        Menu.item (String.dropLeft 1 name) (Picked name)

    else
        Menu.link name (Link.internal ("#" ++ String.toLower name))


main : Program () Model Msg
main =
    Browser.element
        { init = \_ -> ( { menu = Menu.init "m", names = [], picked = "" }, Cmd.none )
        , update =
            \msg model ->
                case msg of
                    MenuMsg m ->
                        let
                            ( menu, cmd ) =
                                Menu.update m model.menu
                        in
                        ( { model | menu = menu }, Cmd.map MenuMsg cmd )

                    Arrived names ->
                        ( { model | names = names }, Cmd.none )

                    Picked name ->
                        ( { model | picked = name }, Cmd.none )
        , subscriptions = \_ -> arrive Arrived
        , view =
            \model ->
                Html.div []
                    [ Klar.stylesheet
                    , Menu.view MenuMsg [ Menu.label "Go to", Menu.items (List.map toItem model.names) ] model.menu
                    , Html.p [] [ Html.text model.picked ]
                    ]
        }
`;

const page = '<!DOCTYPE html><html><head><meta charset="utf-8"><title>Late menu items</title></head>'
  + '<body><div id="app"></div><script src="main.js"></script>'
  + '<script>window.app = Elm.Main.init({ node: document.getElementById("app") });</script></body></html>';

// Compiles the fixture in a temporary directory whose elm.json reads the library from src/.
function build() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-menu-late-'));
  const website = JSON.parse(fs.readFileSync(path.join(root, 'website', 'elm.json'), 'utf8'));
  const elmJson = { ...website, 'source-directories': ['src', path.join(root, 'src')], 'test-dependencies': { direct: {}, indirect: {} } };
  fs.mkdirSync(path.join(dir, 'src'));
  fs.writeFileSync(path.join(dir, 'elm.json'), JSON.stringify(elmJson, null, 4));
  fs.writeFileSync(path.join(dir, 'src', 'Main.elm'), main);
  fs.writeFileSync(path.join(dir, 'index.html'), page);
  const result = spawnSync(elmBinary(), ['make', 'src/Main.elm', '--output=main.js'], { cwd: dir, encoding: 'utf8', windowsHide: true });
  if (result.status !== 0) throw new Error(`The fixture did not compile:\n${result.stdout}\n${result.stderr}`);
  return dir;
}

test('5. Menu.link when the items change while the menu is open', { timeout: 180000 }, async t => {
  const dir = build();
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const server = http.createServer((request, response) => {
    const file = new URL(request.url, 'http://localhost').pathname === '/main.js' ? 'main.js' : 'index.html';
    response.writeHead(200, { 'Content-Type': types[path.extname(file)], 'Cache-Control': 'no-store' });
    response.end(fs.readFileSync(path.join(dir, file)));
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}/`;
  const b = await browser({ waitMs: 30000, commandMs: 30000 });
  t.after(() => b.close());

  const send = names => `window.app.ports.arrive.send(${JSON.stringify(names)})`;
  const state = () => b.evaluate(`(() => { const a = document.activeElement, h = document.querySelector('.klar-menu__item--highlighted'); return { focus: a.classList.contains('klar-menu__item') ? a.textContent : a.id, highlighted: h && h.textContent }; })()`);
  const settle = async () => { for (let i = 0; i < 4; i++) await frames(b); };
  async function open(names, keys) {
    await b.navigate('about:blank');
    await b.navigate(base);
    await b.wait(`!!document.getElementById('m-trigger')`, 'the menu');
    await b.evaluate(send(names));
    await frames(b);
    await b.evaluate(`document.getElementById('m-trigger').focus()`);
    for (const key of ['Enter', ...keys]) await press(b, key);
  }
  const followed = async () => { await press(b, 'Enter'); return b.evaluate('location.hash'); };
  const cases = [
    { name: 'a link arrives on top', from: ['Orders', 'Customers', 'Reports'], keys: ['ArrowDown'], to: ['Admin', 'Orders', 'Customers', 'Reports'], on: 'Customers' },
    { name: 'a link arrives on top of a menu just opened', from: ['Orders', 'Customers'], keys: [], to: ['Admin', 'Orders', 'Customers'], on: 'Orders' },
    { name: 'two links arrive on top and the order changes', from: ['Orders', 'Customers', 'Reports'], keys: ['End'], to: ['Admin', 'Reports', 'Users', 'Customers', 'Orders'], on: 'Reports' },
    { name: 'an action takes the place of the focused link', from: ['Orders', 'Customers'], keys: [], to: ['!Archive', 'Orders', 'Customers'], on: 'Orders' },
    { name: 'the link moves up past the end of a shorter list', from: ['Orders', 'Customers', 'Reports'], keys: ['End'], to: ['Reports'], on: 'Reports' },
  ];
  for (const c of cases) {
    await t.test(c.name, async () => {
      await open(c.from, c.keys);
      assert.deepEqual(await state(), { focus: c.on, highlighted: c.on }, 'before');
      await b.evaluate(send(c.to));
      await settle();
      assert.deepEqual(await state(), { focus: c.on, highlighted: c.on }, 'after the items changed');
      assert.equal(await followed(), '#' + c.on.toLowerCase(), 'Enter follows the highlighted link');
    });
  }

  await t.test('the highlighted link goes away: focus is on the menu, and the keys work', async () => {
    await open(['Orders', 'Customers', 'Reports'], ['End']);
    await b.evaluate(send(['Orders', 'Customers']));
    await settle();
    assert.deepEqual(await state(), { focus: 'm-popup', highlighted: null });
    await press(b, 'ArrowDown');
    assert.deepEqual(await state(), { focus: 'Orders', highlighted: 'Orders' });
  });

  await t.test('Enter in the moment before focus has moved follows no other link', async () => {
    await open(['Orders', 'Customers'], []);
    // The new items are drawn, and Enter comes in the same frame.
    const prevented = await b.evaluate(`new Promise(done => {
      ${send(['Admin', 'Orders', 'Customers'])};
      requestAnimationFrame(() => requestAnimationFrame(() => {
        const e = new KeyboardEvent('keydown', { key: 'Enter', bubbles: true, cancelable: true });
        const on = document.activeElement.textContent;
        document.activeElement.dispatchEvent(e);
        done({ on, prevented: e.defaultPrevented });
      }));
    })`);
    assert.deepEqual(prevented, { on: 'Admin', prevented: true });
    await settle();
    assert.deepEqual(await state(), { focus: 'Orders', highlighted: 'Orders' });
    assert.equal(await followed(), '#orders');
  });

  await t.test('an action in a menu just opened stays the one Enter runs', async () => {
    await open(['!Copy', '!Delete'], []);
    await b.evaluate(send(['!Invite', '!Copy', '!Delete']));
    await settle();
    await press(b, 'Enter');
    assert.equal(await b.evaluate(`document.querySelector('p').textContent`), '!Copy');
  });

  assert.deepEqual(b.errors, [], 'no console errors');
});
