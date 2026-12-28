// Klar.Menu.open (from the application's own code: a keyboard shortcut) on a menu whose button
// is off-screen. Real key and mouse events (CDP) on a small fixture page, compiled here (the Elm
// source is below) against src/, in a 1024 x 768 window:
//   "near"  a menu whose button is at the top of the page (F4 opens it);
//   "far"   a menu whose button is 1000 px further down the page, below the window (F2);
//   "inner" a menu whose button is at the bottom of a 200 px scrolling box, out of the box's
//           view (F3).
// For each:
//   1. the shortcut opens the menu with focus in it (the keyboard works);
//   2. the button and the whole menu are inside the window, the menu beside the button, and
//      the point in the middle of the first item is that item (a mouse user sees the menu);
//   3. a click on the first item picks it; Escape gives focus back to the button;
//   4. a button already in view does not scroll the page.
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

const main = String.raw`module Main exposing (main)

import Browser
import Browser.Events
import Html exposing (Html)
import Html.Attributes as Attr
import Json.Decode as Decode
import Klar
import Klar.Menu as Menu


type alias Model =
    { near : Menu.State
    , far : Menu.State
    , inner : Menu.State
    , picked : String
    }


type Which
    = Near
    | Far
    | Inner


type Msg
    = MenuMsg Which Menu.Msg
    | OpenFrom Which
    | Picked String


get : Which -> Model -> Menu.State
get which model =
    case which of
        Near ->
            model.near

        Far ->
            model.far

        Inner ->
            model.inner


set : Which -> Menu.State -> Model -> Model
set which state model =
    case which of
        Near ->
            { model | near = state }

        Far ->
            { model | far = state }

        Inner ->
            { model | inner = state }


main : Program () Model Msg
main =
    Browser.element
        { init = \_ -> ( { near = Menu.init "near", far = Menu.init "far", inner = Menu.init "inner", picked = "" }, Cmd.none )
        , update = update
        , view = view
        , subscriptions =
            \_ ->
                Browser.Events.onKeyDown
                    (Decode.field "key" Decode.string
                        |> Decode.andThen
                            (\key ->
                                case key of
                                    "F2" ->
                                        Decode.succeed (OpenFrom Far)

                                    "F3" ->
                                        Decode.succeed (OpenFrom Inner)

                                    "F4" ->
                                        Decode.succeed (OpenFrom Near)

                                    _ ->
                                        Decode.fail "not a shortcut"
                            )
                    )
        }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        MenuMsg which inner ->
            Menu.update inner (get which model) |> Tuple.mapBoth (\m -> set which m model) (Cmd.map (MenuMsg which))

        OpenFrom which ->
            Menu.open (get which model) |> Tuple.mapBoth (\m -> set which m model) (Cmd.map (MenuMsg which))

        Picked name ->
            ( { model | picked = name }, Cmd.none )


menu : Which -> String -> Model -> Html Msg
menu which name model =
    Menu.view (MenuMsg which)
        [ Menu.label name
        , Menu.items
            [ Menu.item "Edit" (Picked (name ++ " edit"))
            , Menu.item "Duplicate" (Picked (name ++ " duplicate"))
            , Menu.item "Archive" (Picked (name ++ " archive"))
            ]
        ]
        (get which model)


view : Model -> Html Msg
view model =
    Html.div [ Attr.style "padding" "16px" ]
        [ Klar.stylesheet
        , Html.p [ Attr.id "picked" ] [ Html.text model.picked ]
        , menu Near "Near" model
        , Html.div [ Attr.id "box", Attr.style "height" "200px", Attr.style "overflow" "auto", Attr.style "border" "1px solid gray", Attr.style "margin" "16px 0" ]
            [ Html.div [ Attr.style "height" "600px" ] [ Html.text "Box content" ]
            , menu Inner "Inner" model
            ]
        , Html.div [ Attr.style "height" "700px" ] [ Html.text "Page content" ]
        , menu Far "Far" model
        , Html.div [ Attr.style "height" "900px" ] []
        ]
`;

const page = '<!DOCTYPE html><html><head><meta charset="utf-8"><title>Menu.open off-screen</title></head>'
  + '<body style="margin:0"><div id="app"></div><script src="main.js"></script>'
  + '<script>Elm.Main.init({ node: document.getElementById("app") });</script></body></html>';

// Compiles the fixture in a temporary directory whose elm.json reads the library from src/.
function build() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-menu-offscreen-'));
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

function serve(dir) {
  const server = http.createServer((request, response) => {
    const name = new URL(request.url, 'http://localhost').pathname;
    const file = name === '/main.js' ? 'main.js' : 'index.html';
    response.writeHead(200, { 'Content-Type': `text/${file.endsWith('.js') ? 'javascript' : 'html'}; charset=utf-8`, 'Cache-Control': 'no-store' });
    response.end(fs.readFileSync(path.join(dir, file)));
  });
  return new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(server)));
}

async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 60))))'); }
async function press(b, key) {
  // F2-F4 are not in the helper's table of key codes: sent here with theirs.
  const codes = { F2: 113, F3: 114, F4: 115 };
  if (codes[key]) {
    await b.send('Input.dispatchKeyEvent', { type: 'keyDown', key, code: key, windowsVirtualKeyCode: codes[key] });
    await b.send('Input.dispatchKeyEvent', { type: 'keyUp', key, code: key, windowsVirtualKeyCode: codes[key] });
  } else {
    await b.key(key);
  }
  await frames(b); await frames(b);
}

// Where the button, the menu and its first item are in the window, and what is under the
// middle of that item.
const layout = (b, id) => b.evaluate(`(() => {
  const rect = e => { const r = e.getBoundingClientRect(); return { top: r.top, bottom: r.bottom, left: r.left, right: r.right }; };
  const trigger = document.getElementById(${JSON.stringify(id + '-trigger')});
  const popup = document.getElementById(${JSON.stringify(id + '-popup')});
  const first = document.getElementById(${JSON.stringify(id + '-item-0')});
  const f = first && first.getBoundingClientRect();
  const hit = f && document.elementFromPoint(f.left + f.width / 2, f.top + f.height / 2);
  return { trigger: rect(trigger), popup: popup && rect(popup), first: f && rect(first),
    hitIsFirst: !!(hit && first.contains(hit)), active: document.activeElement.id,
    height: innerHeight, width: innerWidth, scrollY, boxTop: document.getElementById('box').scrollTop };
})()`);

function assertInView(l, label) {
  assert.ok(l.popup, `${label}: the menu is open`);
  for (const [name, r] of [['button', l.trigger], ['menu', l.popup]]) {
    assert.ok(r.top >= 0 && r.bottom <= l.height && r.left >= 0 && r.right <= l.width,
      `${label}: the ${name} is inside the window (${JSON.stringify(r)}, window ${l.width} x ${l.height})`);
  }
  const gap = Math.min(Math.abs(l.popup.top - l.trigger.bottom), Math.abs(l.trigger.top - l.popup.bottom));
  assert.ok(gap <= 12, `${label}: the menu is beside its button (gap ${gap} px; ${JSON.stringify(l)})`);
  assert.ok(l.hitIsFirst, `${label}: the middle of the first item is that item (nothing covers it)`);
  assert.equal(l.active, `${label}-popup`, `${label}: focus is in the menu`);
}

async function clickFirst(b, l) {
  const x = (l.first.left + l.first.right) / 2;
  const y = (l.first.top + l.first.bottom) / 2;
  await b.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y });
  await b.send('Input.dispatchMouseEvent', { type: 'mousePressed', x, y, button: 'left', clickCount: 1 });
  await b.send('Input.dispatchMouseEvent', { type: 'mouseReleased', x, y, button: 'left', clickCount: 1 });
  await frames(b); await frames(b);
}

test('Menu.open brings an off-screen button and its menu into view', { timeout: 180000 }, async t => {
  const dir = build();
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const server = await serve(dir);
  t.after(() => new Promise(resolve => server.close(resolve)));
  const b = await browser({ waitMs: 20000, commandMs: 30000 });
  t.after(() => b.close());
  await b.navigate(`http://127.0.0.1:${server.address().port}/`);
  await b.wait(`!!document.getElementById('far-trigger')`, 'the page');
  await frames(b);
  // The page starts on a neutral element (nothing focused).
  await b.evaluate('document.activeElement && document.activeElement.blur()');

  await t.test('a button in view: the page does not scroll', async () => {
    const before = await layout(b, 'near');
    assert.equal(before.scrollY, 0);
    await press(b, 'F4');
    const l = await layout(b, 'near');
    assertInView(l, 'near');
    assert.equal(l.scrollY, 0, 'the page did not scroll');
    assert.equal(l.boxTop, 0, 'the box did not scroll');
    await press(b, 'Escape');
    assert.equal((await layout(b, 'near')).active, 'near-trigger', 'Escape: focus back on the button');
  });

  await t.test('a button below the window: the page scrolls it into view', async () => {
    const before = await layout(b, 'far');
    assert.ok(before.trigger.top > before.height, `the button starts below the window (${before.trigger.top})`);
    await press(b, 'F2');
    const l = await layout(b, 'far');
    assertInView(l, 'far');
    await clickFirst(b, l);
    assert.equal(await b.evaluate(`document.getElementById('picked').textContent`), 'Far edit', 'a click on the first item picked it');
    assert.equal(await b.evaluate(`!!document.getElementById('far-popup')`), false, 'the menu closed');
  });

  await t.test('a button out of view in a scrolling box: the box scrolls it into view', async () => {
    await b.evaluate('window.scrollTo(0, 0)');
    await frames(b);
    const before = await layout(b, 'inner');
    assert.equal(before.boxTop, 0);
    await press(b, 'F3');
    const l = await layout(b, 'inner');
    assert.ok(l.boxTop > 0, 'the box scrolled');
    const box = await b.evaluate(`(() => { const r = document.getElementById('box').getBoundingClientRect(); return { top: r.top, bottom: r.bottom }; })()`);
    assert.ok(l.trigger.top >= box.top && l.trigger.bottom <= box.bottom, `the button is inside the box's view (${JSON.stringify(l.trigger)}, box ${JSON.stringify(box)})`);
    assertInView(l, 'inner');
    await press(b, 'Escape');
    assert.equal((await layout(b, 'inner')).active, 'inner-trigger', 'Escape: focus back on the button');
  });

  assert.deepEqual(b.errors, [], 'no console errors');
});
