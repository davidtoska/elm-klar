// Klar.Select, Klar.TreeSelect and Klar.Cascader share the pass-through layer of
// Klar.MultiSelect (Klar.Internal.ChoicePopup.viewLayer): the open list closes when focus
// leaves the field, not on a click-away layer, so a press outside goes to what is under it.
// Real mouse and key events (CDP) on a small fixture page, compiled here (the Elm source is
// below) against src/. In a drawer: "fixture-kind" (Select), "fixture-site" (TreeSelect),
// "fixture-place" (Cascader), a counter, and a "Save" button in the footer.
// For each of the three:
//   1. one click on Save closes the list and runs Save (nothing covers the button), and
//      focus stays on Save;
//   2. a click on an option (Select, TreeSelect) chooses it: the popup still takes the pointer;
//   3. Escape closes the list, focus goes back to the field, the drawer stays open;
//   4. Tab and Shift+Tab out close the list; focus lands outside it, never on BODY;
//   5. a click on the field closes the open list;
//   6. a press on the backdrop closes the list first, not the drawer.
// On the page (no dialog): "page-retry" (options that failed to load), "pop" (a Popover
// with "pop-kind" in it) and a bare paragraph:
//   7. Tab to "Try again", then a press on a bare area closes the list (focus left a
//      button that is still there: not taken for a removed button);
//   8. a press outside the Popover while its Select list is open closes only the list;
//      the next press closes the Popover;
// and in the drawer:
//   9. the × of the Select while its list is open clears it, the list stays open and
//      focus is in its search box.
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
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Klar
import Klar.Button as Button
import Klar.Cascader as Cascader
import Klar.Drawer as Drawer
import Klar.Ids as Ids
import Klar.Overlay as Overlay
import Klar.Picking as Picking exposing (Node)
import Klar.Popover as Popover
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.TreeSelect as TreeSelect


type alias Model =
    { drawer : Drawer.State
    , kind : Select.State String
    , site : TreeSelect.State TreeSelect.Single String
    , place : Cascader.State String
    , saves : Int
    , retry : Select.State String
    , pop : Popover.State
    , popKind : Select.State String
    }


type Msg
    = DrawerMsg Drawer.Msg
    | KindMsg (Select.Msg String)
    | SiteMsg (TreeSelect.Msg String)
    | PlaceMsg (Cascader.Msg String)
    | Save
    | OpenDrawer
    | RetryMsg (Select.Msg String)
    | PopMsg Popover.Msg
    | PopKindMsg (Select.Msg String)
    | Retried


main : Program () Model Msg
main =
    Browser.element
        { init =
            \_ ->
                ( { drawer = Drawer.init "fixture-drawer"
                  , kind = Select.init "fixture-kind"
                  , site = TreeSelect.init "fixture-site" TreeSelect.single
                  , place = Cascader.init "fixture-place"
                  , saves = 0
                  , retry = Select.init "page-retry"
                  , pop = Popover.init "pop"
                  , popKind = Select.init "pop-kind"
                  }
                , Cmd.none
                )
        , update = update
        , view = view
        , subscriptions = \_ -> Sub.none
        }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        DrawerMsg inner ->
            Drawer.update inner model.drawer |> Tuple.mapBoth (\d -> { model | drawer = d }) (Cmd.map DrawerMsg)

        KindMsg inner ->
            Select.update inner model.kind |> Tuple.mapBoth (\s -> { model | kind = s }) (Cmd.map KindMsg)

        SiteMsg inner ->
            TreeSelect.update inner model.site |> Tuple.mapBoth (\s -> { model | site = s }) (Cmd.map SiteMsg)

        PlaceMsg inner ->
            Cascader.update inner model.place |> Tuple.mapBoth (\s -> { model | place = s }) (Cmd.map PlaceMsg)

        Save ->
            ( { model | saves = model.saves + 1 }, Cmd.none )

        RetryMsg inner ->
            Select.update inner model.retry |> Tuple.mapBoth (\s -> { model | retry = s }) (Cmd.map RetryMsg)

        PopMsg inner ->
            Popover.update inner model.pop |> Tuple.mapBoth (\s -> { model | pop = s }) (Cmd.map PopMsg)

        PopKindMsg inner ->
            Select.update inner model.popKind |> Tuple.mapBoth (\s -> { model | popKind = s }) (Cmd.map PopKindMsg)

        Retried ->
            ( model, Cmd.none )

        OpenDrawer ->
            Drawer.open "open-drawer" model.drawer |> Tuple.mapBoth (\d -> { model | drawer = d }) (Cmd.map DrawerMsg)


kinds : List (Select.Option String)
kinds =
    List.map (\name -> Select.option name name) [ "Order", "Quote", "Return", "Credit note" ]


cities : List (Node String)
cities =
    let
        ids =
            Ids.string
    in
    [ Picking.branch ids "europe" "Europe"
        [ Picking.branch ids "norway" "Norway" [ Picking.leaf ids "oslo" "Oslo", Picking.leaf ids "bergen" "Bergen" ]
        , Picking.branch ids "sweden" "Sweden" [ Picking.leaf ids "stockholm" "Stockholm" ]
        ]
    , Picking.leaf ids "africa" "Africa"
    ]


view : Model -> Html Msg
view model =
    Html.div []
        [ Klar.stylesheet
        , Overlay.host
            { attributes = []
            , page =
                [ Html.div [ Attr.style "width" "320px", Attr.style "padding" "16px" ]
                    [ Html.button [ Attr.id "open-drawer", Attr.type_ "button", Events.onClick OpenDrawer ] [ Html.text "Open" ]
                    , Select.view RetryMsg [ Select.label "Remote kind", Select.remote (Remote.Failed (Remote.problem Remote.network)), Select.onRetry Retried ] model.retry
                    , Popover.view PopMsg [ Popover.title "Filter" ] model.pop "Filter" [ Select.view PopKindMsg [ Select.label "Kind", Select.options kinds ] model.popKind ]
                    ]
                , Html.p [ Attr.id "page-bare", Attr.style "position" "fixed", Attr.style "right" "16px", Attr.style "bottom" "16px", Attr.style "margin" "0" ] [ Html.text "Bare text" ]
                ]
            , overlays =
                [ Drawer.view DrawerMsg
                    [ Drawer.footer [ Button.view [ Button.primary, Button.onClick Save, Button.id "fixture-save" ] "Save" ] ]
                    model.drawer
                    "Edit order"
                    [ Select.view KindMsg [ Select.label "Kind", Select.options kinds, Select.clearable ] model.kind
                    , TreeSelect.view SiteMsg [ TreeSelect.label "Site", TreeSelect.nodes cities ] model.site
                    , Cascader.view PlaceMsg [ Cascader.label "Place", Cascader.nodes cities ] model.place
                    , Html.p [ Attr.id "fixture-saves" ] [ Html.text (String.fromInt model.saves) ]
                    ]
                ]
            }
        ]
`;

const page = '<!DOCTYPE html><html><head><meta charset="utf-8"><title>Comboboxes in a drawer</title></head>'
  + '<body><div id="app"></div><script src="main.js"></script>'
  + '<script>Elm.Main.init({ node: document.getElementById("app") });</script></body></html>';

// Compiles the fixture in a temporary directory whose elm.json reads the library from src/.
function build() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-combobox-outside-'));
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

const center = (b, selector) => b.evaluate(`(() => {
  const r = document.querySelector(${JSON.stringify(selector)}).getBoundingClientRect();
  return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
})()`);

// A real click: press and release at one point, as fast as CDP sends them.
async function clickAt(b, { x, y }) {
  await b.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y });
  await b.send('Input.dispatchMouseEvent', { type: 'mousePressed', x, y, button: 'left', clickCount: 1 });
  await b.send('Input.dispatchMouseEvent', { type: 'mouseReleased', x, y, button: 'left', clickCount: 1 });
  await frames(b); await frames(b);
}

async function press(b, key, modifiers = 0) { await b.key(key, modifiers); await frames(b); await frames(b); }

const isOpen = (b, id) => b.evaluate(`!!document.getElementById(${JSON.stringify(id + '-popup')})`);
const saves = b => b.evaluate(`Number(document.getElementById('fixture-saves').textContent)`);
const active = b => b.evaluate(`(() => { const a = document.activeElement; return { id: a.id, tag: a.tagName, text: a.textContent.trim().slice(0, 40) }; })()`);
const activeId = b => b.evaluate('document.activeElement && document.activeElement.id');
const activeInside = (b, id) => b.evaluate(`!!document.activeElement.closest(${JSON.stringify('#' + id + '-anchor')})`);
const drawerOpen = b => b.evaluate(`!!document.getElementById('fixture-save')`);

async function openList(b, id) {
  if (await isOpen(b, id)) await press(b, 'Escape'); // left open by a failed step
  await clickAt(b, await center(b, '#' + id));
  await b.wait(`!!document.getElementById(${JSON.stringify(id + '-popup')})`, `the list of ${id} is open`);
  await b.wait(`document.activeElement && document.activeElement.id === ${JSON.stringify(id + '-search')}`, `focus in the search box of ${id}`);
}

const cases = [
  { name: 'Select', id: 'fixture-kind', role: 'option', chosen: 'Order' },
  { name: 'TreeSelect', id: 'fixture-site', role: 'treeitem', chosen: 'Africa' },
  { name: 'Cascader', id: 'fixture-place' },
];

test('Select, TreeSelect and Cascader: one press outside the open list closes it and acts', { timeout: 300000 }, async t => {
  const dir = build();
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const server = await serve(dir);
  t.after(() => new Promise(resolve => server.close(resolve)));
  const b = await browser({ waitMs: 20000, commandMs: 30000 });
  t.after(() => b.close());
  await b.navigate(`http://127.0.0.1:${server.address().port}/`);
  await b.wait(`!!document.getElementById('open-drawer')`, 'the page');
  await frames(b);

  await t.test('7. Tab to "Try again", then a press on a bare area closes the list', async () => {
    await openList(b, 'page-retry');
    for (let i = 0; i < 4 && (await active(b)).text !== 'Try again'; i++) await press(b, 'Tab');
    assert.equal((await active(b)).text, 'Try again', 'Tab reached Try again');
    await clickAt(b, await center(b, '#page-bare'));
    assert.equal(await isOpen(b, 'page-retry'), false, 'the list closed');
    assert.equal(await activeInside(b, 'page-retry'), false, 'focus was not pulled back into the list');
  });

  await t.test('8. a press outside a Popover with its Select list open closes only the list', async () => {
    await clickAt(b, await center(b, '#pop-trigger'));
    await b.wait(`!!document.getElementById('pop-popup')`, 'the popover is open');
    await openList(b, 'pop-kind');
    await clickAt(b, await center(b, '#page-bare'));
    assert.equal(await isOpen(b, 'pop-kind'), false, 'the list closed');
    assert.equal(await b.evaluate(`!!document.getElementById('pop-popup')`), true, 'the popover is still open');
    assert.notEqual((await active(b)).tag, 'BODY', `focus is in the popover (${JSON.stringify(await active(b))})`);
    await clickAt(b, await center(b, '#page-bare'));
    assert.equal(await b.evaluate(`!!document.getElementById('pop-popup')`), false, 'the next press closed the popover');
  });

  await clickAt(b, await center(b, '#open-drawer'));
  await b.wait(`!!document.getElementById('fixture-kind')`, 'the drawer is open');
  await frames(b);

  let expectedSaves = 0;
  for (const c of cases) {
    await t.test(`${c.name} 1. one click on Save closes the list and runs Save`, async () => {
      await openList(b, c.id);
      const save = await center(b, '#fixture-save');
      assert.equal(await b.evaluate(`(() => { const e = document.elementFromPoint(${save.x}, ${save.y}); return !!e && !!e.closest('#fixture-save'); })()`),
        true, 'nothing covers the Save button while the list is open');
      await clickAt(b, save);
      expectedSaves += 1;
      assert.equal(await saves(b), expectedSaves, 'the first click ran Save');
      assert.equal(await isOpen(b, c.id), false, 'the same click closed the list');
      assert.equal(await activeId(b), 'fixture-save', 'focus stays on Save, not back in the field');
    });

    if (c.role) {
      await t.test(`${c.name} 2. a click on an option chooses it`, async () => {
        await openList(b, c.id);
        const at = await b.evaluate(`(() => {
          const row = [...document.querySelectorAll(${JSON.stringify('#' + c.id + '-popup [role=' + c.role + ']')})]
            .find(e => e.textContent.includes(${JSON.stringify(c.chosen)}));
          const r = row.getBoundingClientRect();
          return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
        })()`);
        await clickAt(b, at);
        assert.equal(await isOpen(b, c.id), false, 'choosing closed the list');
        assert.match(await b.evaluate(`document.getElementById(${JSON.stringify(c.id)}).textContent`), new RegExp(c.chosen), 'the option was chosen');
        assert.equal(await activeId(b), c.id, 'focus is on the field');
      });
    }

    await t.test(`${c.name} 3. Escape closes the list and keeps the drawer open`, async () => {
      await openList(b, c.id);
      await press(b, 'Escape');
      assert.equal(await isOpen(b, c.id), false, 'Escape closed the list');
      assert.equal(await drawerOpen(b), true, 'the drawer is still open');
      assert.equal(await activeId(b), c.id, 'focus is back on the field');
    });

    await t.test(`${c.name} 4. Tab and Shift+Tab out close the list; focus lands outside, never on BODY`, async () => {
      await openList(b, c.id);
      for (let i = 0; i < 6 && await activeInside(b, c.id); i++) await press(b, 'Tab');
      assert.equal(await isOpen(b, c.id), false, 'Tab out closed the list');
      assert.notEqual((await active(b)).tag, 'BODY', `Tab: focus is on an element (${JSON.stringify(await active(b))})`);
      assert.equal(await activeInside(b, c.id), false, 'Tab: focus left the field');
      await openList(b, c.id);
      await press(b, 'Tab', 8);
      assert.equal(await isOpen(b, c.id), false, 'Shift+Tab closed the list');
      assert.notEqual((await active(b)).tag, 'BODY', `Shift+Tab: focus is on an element (${JSON.stringify(await active(b))})`);
      assert.equal(await drawerOpen(b), true, 'the drawer is still open');
    });

    await t.test(`${c.name} 5. a click on the field closes the open list`, async () => {
      await openList(b, c.id);
      await clickAt(b, await center(b, '#' + c.id));
      assert.equal(await isOpen(b, c.id), false, 'a click on the field closes the open list');
      assert.equal(await activeId(b), c.id, 'focus is on the field');
    });

    await t.test(`${c.name} 6. a press on the backdrop closes the list first, not the drawer`, async () => {
      await openList(b, c.id);
      assert.equal(await b.evaluate('document.elementFromPoint(40, 400).className'), 'klar-modal__backdrop', 'the press lands on the backdrop');
      await clickAt(b, { x: 40, y: 400 });
      assert.equal(await isOpen(b, c.id), false, 'the list closed');
      assert.equal(await drawerOpen(b), true, 'the drawer is still open');
      assert.notEqual((await active(b)).tag, 'BODY', 'focus is in the drawer');
    });
  }

  await t.test('9. the × of the Select while its list is open clears it and keeps focus in the search box', async () => {
    await openList(b, 'fixture-kind');
    assert.equal(await b.evaluate(`!!document.querySelector('#fixture-kind-anchor .klar-select__clear')`), true, 'the × is shown (a value is chosen)');
    await clickAt(b, await center(b, '#fixture-kind-anchor .klar-select__clear'));
    assert.equal(await b.evaluate(`!!document.querySelector('#fixture-kind-anchor .klar-select__clear')`), false, 'the value was cleared');
    assert.equal(await isOpen(b, 'fixture-kind'), true, 'the list is still open');
    assert.equal(await activeId(b), 'fixture-kind-search', 'focus is in the search box');
    await press(b, 'Escape');
  });

  assert.equal(await saves(b), cases.length, 'Save ran once per component, from the Save clicks only');
  assert.deepEqual(b.errors, [], 'no console errors');
});
