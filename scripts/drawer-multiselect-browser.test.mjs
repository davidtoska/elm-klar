// Klar.MultiSelect closes its list when focus leaves it, not on a click-away layer: a press
// outside goes to what is under it. Real mouse and key events (CDP) on a small fixture page,
// compiled here (the Elm source is below) against src/.
// On the page (no dialog): "page-tags" and "retry-tags" (options that failed to load) with a
// bare paragraph beside them. In a drawer: "fixture-tags", two counters and a tall spacer in
// the body, an "Other" and a "Save" button in the footer.
//   page   1. a press on a bare part of the page closes the list;
//          2. the window losing focus (another tab in front) and coming back keeps the list
//             open with focus in its search box;
//          3. Tab and Shift+Tab out close the list; focus lands outside it, never on BODY;
//          4. the × of a chip removes it and the list stays open, focus in the search box;
//          5. Enter on Select all, Clear all and Try again keeps the list open and focus in it;
//   drawer 6. one click on Save closes the list and runs Save (nothing covers the button);
//          7. a click on another button closes the list and runs it;
//          8. a click on a bare part of the drawer (its title) closes the list;
//          9. a click on an option keeps the list open, on the field closes it; Escape too;
//         10. scrolling the drawer body hides the list with its field: it never floats over
//             the footer;
//         11. a press on the backdrop closes the list first, not the drawer.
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
import Klar.Drawer as Drawer
import Klar.MultiSelect as MultiSelect
import Klar.Overlay as Overlay
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select


type alias Model =
    { drawer : Drawer.State
    , tags : MultiSelect.State String
    , pageTags : MultiSelect.State String
    , retryTags : MultiSelect.State String
    , remote : Remote (List (Select.Option String))
    , saves : Int
    , others : Int
    , retries : Int
    }


type Msg
    = DrawerMsg Drawer.Msg
    | TagsMsg (MultiSelect.Msg String)
    | PageTagsMsg (MultiSelect.Msg String)
    | RetryTagsMsg (MultiSelect.Msg String)
    | Save
    | Other
    | Retry
    | OpenDrawer


main : Program () Model Msg
main =
    Browser.element
        { init =
            \_ ->
                ( { drawer = Drawer.init "fixture-drawer"
                  , tags = MultiSelect.init "fixture-tags"
                  , pageTags = MultiSelect.init "page-tags"
                  , retryTags = MultiSelect.init "retry-tags"
                  , remote = Remote.Failed (Remote.problem Remote.network)
                  , saves = 0
                  , others = 0
                  , retries = 0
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

        TagsMsg inner ->
            MultiSelect.update inner model.tags |> Tuple.mapBoth (\t -> { model | tags = t }) (Cmd.map TagsMsg)

        PageTagsMsg inner ->
            MultiSelect.update inner model.pageTags |> Tuple.mapBoth (\t -> { model | pageTags = t }) (Cmd.map PageTagsMsg)

        RetryTagsMsg inner ->
            MultiSelect.update inner model.retryTags |> Tuple.mapBoth (\t -> { model | retryTags = t }) (Cmd.map RetryTagsMsg)

        Save ->
            ( { model | saves = model.saves + 1 }, Cmd.none )

        Other ->
            ( { model | others = model.others + 1 }, Cmd.none )

        Retry ->
            ( { model | retries = model.retries + 1, remote = Remote.Loading }, Cmd.none )

        OpenDrawer ->
            Drawer.open "open-drawer" model.drawer |> Tuple.mapBoth (\d -> { model | drawer = d }) (Cmd.map DrawerMsg)


tagOptions : List (Select.Option String)
tagOptions =
    List.map (\name -> Select.option name name) [ "Urgent", "Wholesale", "Retail", "Export", "Returns", "Backorder" ]


view : Model -> Html Msg
view model =
    Html.div []
        [ Klar.stylesheet
        , Overlay.host
            { attributes = []
            , page =
                [ Html.div [ Attr.style "width" "320px", Attr.style "padding" "16px" ]
                    [ Html.button [ Attr.id "open-drawer", Attr.type_ "button", Events.onClick OpenDrawer ] [ Html.text "Open" ]
                    , MultiSelect.view PageTagsMsg [ MultiSelect.label "Page tags", MultiSelect.options tagOptions ] model.pageTags
                    , MultiSelect.view RetryTagsMsg [ MultiSelect.label "Remote tags", MultiSelect.remote model.remote, MultiSelect.onRetry Retry ] model.retryTags
                    , Html.p [ Attr.id "fixture-retries" ] [ Html.text (String.fromInt model.retries) ]
                    , Html.button [ Attr.id "page-after", Attr.type_ "button" ] [ Html.text "After" ]
                    ]
                , Html.p [ Attr.id "page-bare", Attr.style "position" "fixed", Attr.style "right" "16px", Attr.style "bottom" "16px", Attr.style "margin" "0" ] [ Html.text "Bare text" ]
                ]
            , overlays =
                [ Drawer.view DrawerMsg
                    [ Drawer.footer [ Button.view [ Button.primary, Button.onClick Save, Button.id "fixture-save" ] "Save" ]
                    , Drawer.footerStart [ Html.button [ Attr.id "fixture-other", Attr.type_ "button", Events.onClick Other ] [ Html.text "Other" ] ]
                    ]
                    model.drawer
                    "Edit order"
                    [ MultiSelect.view TagsMsg [ MultiSelect.label "Tags", MultiSelect.options tagOptions ] model.tags
                    , Html.p [ Attr.id "fixture-saves" ] [ Html.text (String.fromInt model.saves) ]
                    , Html.p [ Attr.id "fixture-others" ] [ Html.text (String.fromInt model.others) ]
                    , Html.div [ Attr.style "height" "2000px" ] []
                    ]
                ]
            }
        ]
`;

const page = '<!DOCTYPE html><html><head><meta charset="utf-8"><title>Drawer and MultiSelect</title></head>'
  + '<body><div id="app"></div><script src="main.js"></script>'
  + '<script>Elm.Main.init({ node: document.getElementById("app") });</script></body></html>';

// Compiles the fixture in a temporary directory whose elm.json reads the library from src/.
function build() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-drawer-multiselect-'));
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
const count = (b, id) => b.evaluate(`Number(document.getElementById(${JSON.stringify(id)}).textContent)`);
const active = b => b.evaluate(`(() => { const a = document.activeElement; return { id: a.id, tag: a.tagName, text: a.textContent.trim() }; })()`);
const activeId = b => b.evaluate('document.activeElement && document.activeElement.id');
const activeInside = (b, id) => b.evaluate(`!!document.activeElement.closest(${JSON.stringify('#' + id + '-anchor')})`);

async function openList(b, id) {
  if (await isOpen(b, id)) await press(b, 'Escape'); // left open by a failed step
  await clickAt(b, await center(b, '#' + id));
  await b.wait(`!!document.getElementById(${JSON.stringify(id + '-popup')})`, `the list of ${id} is open`);
  await b.wait(`document.activeElement && document.activeElement.id === ${JSON.stringify(id + '-search')}`, `focus in the search box of ${id}`);
}

// Tab until focus is on the button of the open list with this text (at most 6 presses).
async function tabTo(b, id, text) {
  for (let i = 0; i < 6; i++) {
    const a = await active(b);
    if (a.tag === 'BUTTON' && a.text === text) return;
    await press(b, 'Tab');
  }
  assert.fail(`Tab did not reach "${text}" in ${id}: ${JSON.stringify(await active(b))}`);
}

test('MultiSelect: one press outside the open list closes it and acts', { timeout: 300000 }, async t => {
  const dir = build();
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const server = await serve(dir);
  t.after(() => new Promise(resolve => server.close(resolve)));
  const b = await browser({ waitMs: 20000, commandMs: 30000 });
  t.after(() => b.close());
  const url = `http://127.0.0.1:${server.address().port}/`;
  await b.navigate(url);
  await b.wait(`!!document.getElementById('page-tags')`, 'the page');
  await frames(b);

  await t.test('1. a press on a bare part of the page closes the list', async () => {
    await openList(b, 'page-tags');
    await clickAt(b, await center(b, '#page-bare'));
    assert.equal(await isOpen(b, 'page-tags'), false, 'the list closed');
    assert.equal(await activeInside(b, 'page-tags'), false, 'focus did not go back to the field');
  });

  await t.test('2. the window losing focus keeps the list open, with focus in the search box', async () => {
    await openList(b, 'page-tags');
    // Headless Chrome no longer blurs the page when another target is activated, so the loss of
    // window focus is made the way the browser makes it: the focused element gets `blur` and a
    // `focusout` with no relatedTarget (focus went to nothing in this document) while
    // document.activeElement stays where it was; coming back is `focus` and `focusin`.
    const lost = await b.evaluate(`(() => {
      const el = document.activeElement;
      el.dispatchEvent(new FocusEvent('blur', { relatedTarget: null }));
      el.dispatchEvent(new FocusEvent('focusout', { bubbles: true, relatedTarget: null }));
      window.dispatchEvent(new Event('blur'));
      return el.id;
    })()`);
    assert.equal(lost, 'page-tags-search', 'the search box had focus when the window lost it');
    await frames(b); await frames(b);
    await b.evaluate(`(() => {
      const el = document.activeElement;
      window.dispatchEvent(new Event('focus'));
      el.dispatchEvent(new FocusEvent('focus', { relatedTarget: null }));
      el.dispatchEvent(new FocusEvent('focusin', { bubbles: true, relatedTarget: null }));
    })()`);
    await frames(b); await frames(b);
    assert.equal(await isOpen(b, 'page-tags'), true, 'the list is still open');
    assert.equal(await activeId(b), 'page-tags-search', 'focus is in the search box, not on BODY');
    await press(b, 'Escape');
  });

  await t.test('3. Tab and Shift+Tab out close the list; focus lands outside, never on BODY', async () => {
    await openList(b, 'page-tags');
    for (let i = 0; i < 6 && await activeInside(b, 'page-tags'); i++) await press(b, 'Tab');
    assert.equal(await isOpen(b, 'page-tags'), false, 'Tab out closed the list');
    const afterTab = await active(b);
    assert.notEqual(afterTab.tag, 'BODY', 'Tab: focus is on an element');
    await openList(b, 'page-tags');
    await press(b, 'Tab', 8);
    assert.equal(await isOpen(b, 'page-tags'), false, 'Shift+Tab closed the list');
    assert.notEqual((await active(b)).tag, 'BODY', 'Shift+Tab: focus is on an element');
  });

  await t.test('4. the × of a chip removes it; the list stays open with focus in the search box', async () => {
    await openList(b, 'page-tags');
    await clickAt(b, await center(b, '#page-tags-popup [role=option]'));
    const chips = () => b.evaluate(`document.querySelectorAll('#page-tags-anchor .klar-select__chips .klar-tag').length`);
    assert.equal(await chips(), 1, 'one chip');
    await clickAt(b, await center(b, '#page-tags-anchor .klar-tag__remove'));
    assert.equal(await chips(), 0, 'the × removed the chip');
    assert.equal(await isOpen(b, 'page-tags'), true, 'the list is still open');
    assert.equal(await activeId(b), 'page-tags-search', 'focus is in the search box');
    await press(b, 'Escape');
  });

  await t.test('5. Enter on Select all, Clear all and Try again keeps the list open and focus in it', async () => {
    await openList(b, 'page-tags');
    await tabTo(b, 'page-tags', 'Select all');
    await press(b, 'Enter');
    assert.equal(await isOpen(b, 'page-tags'), true, 'Select all: the list is still open');
    assert.equal(await activeInside(b, 'page-tags'), true, `Select all: focus is in the list (${JSON.stringify(await active(b))})`);
    await tabTo(b, 'page-tags', 'Clear all');
    await press(b, 'Enter');
    assert.equal(await isOpen(b, 'page-tags'), true, 'Clear all: the list is still open');
    assert.equal(await activeInside(b, 'page-tags'), true, `Clear all: focus is in the list (${JSON.stringify(await active(b))})`);
    await press(b, 'Escape');
    await openList(b, 'retry-tags');
    await tabTo(b, 'retry-tags', 'Try again');
    await press(b, 'Enter');
    assert.equal(await count(b, 'fixture-retries'), 1, 'Try again ran');
    assert.equal(await isOpen(b, 'retry-tags'), true, 'Try again: the list is still open');
    assert.equal(await activeInside(b, 'retry-tags'), true, `Try again: focus is in the list (${JSON.stringify(await active(b))})`);
    await press(b, 'Escape');
  });

  await clickAt(b, await center(b, '#open-drawer'));
  await b.wait(`!!document.getElementById('fixture-tags')`, 'the drawer is open');
  await frames(b);

  await t.test('6. one click on Save closes the list and runs Save', async () => {
    await openList(b, 'fixture-tags');
    const save = await center(b, '#fixture-save');
    assert.equal(await b.evaluate(`(() => { const e = document.elementFromPoint(${save.x}, ${save.y}); return !!e && !!e.closest('#fixture-save'); })()`),
      true, 'nothing covers the Save button while the list is open');
    await clickAt(b, save);
    assert.equal(await count(b, 'fixture-saves'), 1, 'the first click ran Save');
    assert.equal(await isOpen(b, 'fixture-tags'), false, 'the same click closed the list');
    assert.equal(await activeId(b), 'fixture-save', 'focus stays on Save, not back in the field');
  });

  await t.test('7. a click on another button closes the list and runs it', async () => {
    await openList(b, 'fixture-tags');
    const other = await center(b, '#fixture-other');
    assert.equal(await b.evaluate(`document.elementFromPoint(${other.x}, ${other.y}).id`), 'fixture-other', 'nothing covers Other');
    await clickAt(b, other);
    assert.equal(await count(b, 'fixture-others'), 1, 'the first click ran Other');
    assert.equal(await isOpen(b, 'fixture-tags'), false, 'the list closed');
  });

  await t.test('8. a click on a bare part of the drawer closes the list', async () => {
    await openList(b, 'fixture-tags');
    await clickAt(b, await center(b, '.klar-modal__title'));
    assert.equal(await isOpen(b, 'fixture-tags'), false, 'the list closed');
    assert.equal(await count(b, 'fixture-saves'), 1, 'Save did not run');
  });

  await t.test('9. option clicks keep the list open; the field and Escape close it', async () => {
    await openList(b, 'fixture-tags');
    await clickAt(b, await center(b, '#fixture-tags-popup [role=option]'));
    assert.equal(await isOpen(b, 'fixture-tags'), true, 'a chosen option keeps the list open');
    assert.equal(await activeId(b), 'fixture-tags-search', 'focus stays in the search box');
    await clickAt(b, await center(b, '#fixture-tags'));
    assert.equal(await isOpen(b, 'fixture-tags'), false, 'a click on the field closes the open list');
    assert.equal(await activeId(b), 'fixture-tags', 'focus is on the field');
    await openList(b, 'fixture-tags');
    await press(b, 'Escape');
    assert.equal(await isOpen(b, 'fixture-tags'), false, 'Escape closed the list');
    assert.equal(await b.evaluate(`!!document.getElementById('fixture-save')`), true, 'the drawer is still open');
    assert.equal(await count(b, 'fixture-saves'), 1, 'Save ran only once in all');
  });

  await t.test('10. scrolling the drawer body hides the list with its field', async () => {
    await openList(b, 'fixture-tags');
    const body = await b.evaluate(`(() => { const r = document.querySelector('.klar-modal__body').getBoundingClientRect(); return { x: r.x + 24, y: r.bottom - 24 }; })()`);
    await b.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x: body.x, y: body.y });
    await b.send('Input.dispatchMouseEvent', { type: 'mouseWheel', x: body.x, y: body.y, deltaX: 0, deltaY: 600 });
    await frames(b);
    // The wheel reaches the body now that no layer takes it; set the place as well, so the check
    // does not hang on how far one wheel step goes.
    await b.evaluate(`(() => { const e = document.querySelector('.klar-modal__body'); if (e.scrollTop < 400) e.scrollTop = 400; })()`);
    await b.wait(`document.querySelector('.klar-modal__body').scrollTop > 200`, 'the drawer body scrolled');
    await frames(b); await frames(b);
    const popup = await b.evaluate(`(() => { const p = document.getElementById('fixture-tags-popup'); if (!p) return { gone: true }; const r = p.getBoundingClientRect(); const e = document.elementFromPoint(r.x + r.width / 2, r.y + Math.min(20, r.height / 2)); return { gone: false, hit: !!e && !!e.closest('#fixture-tags-popup'), visibility: getComputedStyle(p).visibility }; })()`);
    t.diagnostic(`the list after the scroll: ${JSON.stringify(popup)}`);
    assert.ok(popup.gone || !popup.hit, `the list does not float over the drawer: ${JSON.stringify(popup)}`);
    const save = await center(b, '#fixture-save');
    assert.equal(await b.evaluate(`!!document.elementFromPoint(${save.x}, ${save.y}).closest('#fixture-save')`), true, 'Save is not covered');
    await b.evaluate(`document.querySelector('.klar-modal__body').scrollTop = 0`);
    await frames(b);
    if (await isOpen(b, 'fixture-tags')) await press(b, 'Escape');
  });

  await t.test('11. a press on the backdrop closes the list first, not the drawer', async () => {
    await openList(b, 'fixture-tags');
    assert.equal(await b.evaluate('document.elementFromPoint(40, 400).className'), 'klar-modal__backdrop', 'the press lands on the backdrop');
    await clickAt(b, { x: 40, y: 400 });
    assert.equal(await isOpen(b, 'fixture-tags'), false, 'the list closed');
    assert.equal(await b.evaluate(`!!document.getElementById('fixture-save')`), true, 'the drawer is still open');
    assert.notEqual((await active(b)).tag, 'BODY', 'focus is in the drawer');
  });

  assert.deepEqual(b.errors, [], 'no console errors');
});
