// What the closing round over the ten example applications found, in a real browser: one small
// page for each, compiled here against src/ (the Elm source is below; the address chooses the page).
//   comment  Post comment keeps the focus while it sends and when the comment was sent
//   multi    a MultiSelect made read-only or disabled while its list is open keeps the focus in
//            the field, also in a dialog, and leaves focus alone that the page moved itself
//   guest    an address typed into a creatable MultiSelect and left with Tab is a value
//   grid     the message of a marked cell in the last column is whole, inside the window (1280
//            and 390 px)
//   queue    a focusSelected whose row went away does not take the focus from a newer one; a row
//            that was clicked, opened with Enter or asked for again keeps the focus when it moves
//   table    a row that new data moves keeps the focus, on its menu button and on the row itself;
//            focus that the page sends in the same update stays where it was sent; a table that
//            is hidden when its row moves does not keep a dialog from taking back lost focus
//   leave    a page drawn instead of a list with the focus in it gets no message of that list,
//            nor of an open Select, MultiSelect, TreeSelect or Cascader, whatever had the focus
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
import Klar
import Klar.Button as Button
import Klar.Cascader as Cascader
import Klar.CommentThread as Thread
import Klar.DataGrid as Grid
import Klar.Ids as Ids
import Klar.Menu as Menu
import Klar.Modal as Modal
import Klar.MultiSelect as MultiSelect
import Klar.Overlay as Overlay
import Klar.Picking as Picking
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TreeSelect as TreeSelect
import Klar.WorkQueue as WorkQueue
import Process
import Task


type alias Row =
    { id : String, name : String, low : String, note : String }


type alias Model =
    { page : String
    , thread : Thread.State
    , sending : Bool
    , tags : MultiSelect.State String
    , blocked : Bool
    , modal : Modal.State
    , grid : Grid.State String
    , queue : WorkQueue.State
    , order : List String
    , table : Table.State String
    , away : Bool
    , strays : Int
    , kind : Select.State String
    , site : TreeSelect.State TreeSelect.Single String
    , place : Cascader.State String
    , hidden : Bool
    , vanished : Bool
    }


type Msg
    = ThreadMsg Thread.Msg
    | Post (Thread.Submission String)
    | Posted (Thread.Submission String)
    | TagsMsg (MultiSelect.Msg String)
    | Saved
    | ModalMsg Modal.Msg
    | Ask
    | GridMsg Grid.Msg
    | QueueMsg WorkQueue.Msg
    | Decide
    | Gone
    | TableMsg Table.Msg
    | SortSoon Bool
    | Sort Bool (List String)
    | LeaveSoon
    | Leave
    | Stray ()
    | KindMsg (Select.Msg String)
    | SiteMsg (TreeSelect.Msg String)
    | PlaceMsg (Cascader.Msg String)
    | FocusAgain
    | Hide
    | Vanish
    | NoOp


rows : List Row
rows =
    List.map (\n -> { id = "r" ++ String.fromInt n, name = "Design " ++ String.fromInt n, low = "500", note = "None" }) (List.range 1 3)


note : Grid.ColumnId
note =
    Grid.columnId "note"


gridAttributes : List (Grid.Attribute String Row Msg)
gridAttributes =
    [ Grid.ariaLabel "Bands"
    , Grid.rowId Ids.string .id
    , Grid.remote (Remote.Loaded rows)
    , Grid.columns
        [ Grid.text (Grid.columnId "name") { header = "Level", get = .name, set = \v r -> { r | name = v } }
        , Grid.text (Grid.columnId "low") { header = "Minimum", get = .low, set = \v r -> { r | low = v } }
        , Grid.text note { header = "Note", get = .note, set = \v r -> { r | note = v } }
        ]
    ]


main : Program String Model Msg
main =
    Browser.element
        { init =
            \query ->
                ( { page = query
                  , thread = Thread.init "thread"
                  , sending = False
                  , tags = MultiSelect.init "tags"
                  , blocked = False
                  , modal = Modal.init "dialog"
                  , grid =
                        Grid.init "bands"
                            |> Grid.rejected gridAttributes
                                (List.map (\r -> { row = r, column = note, problem = "Changed by someone else. Note is now “Agreed with the board in the autumn”." }) rows)
                  , queue = WorkQueue.init "cases" |> WorkQueue.setSelected Ids.string (Just "a")
                  , order = [ "a", "b", "c", "d" ]
                  , table = Table.init "orders"
                  , away = False
                  , strays = 0
                  , kind = Select.init "kind"
                  , site = TreeSelect.init "site" TreeSelect.single
                  , place = Cascader.init "place"
                  , hidden = False
                  , vanished = False
                  }
                , Cmd.none
                )
        , update = update
        , view = view
        , subscriptions = \_ -> Sub.none
        }


later : Float -> Msg -> Cmd Msg
later ms msg =
    Process.sleep ms |> Task.perform (\_ -> msg)


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        ThreadMsg inner ->
            Thread.update inner model.thread |> Tuple.mapBoth (\s -> { model | thread = s }) (Cmd.map ThreadMsg)

        Post sent ->
            ( { model | sending = True }, later 400 (Posted sent) )

        Posted sent ->
            ( { model | sending = False, thread = Thread.acknowledge sent model.thread }, Cmd.none )

        TagsMsg inner ->
            let
                ( tags, cmd ) =
                    MultiSelect.update inner model.tags

                picked =
                    MultiSelect.isOpen tags && MultiSelect.values tags /= MultiSelect.values model.tags && not (String.contains "guest" model.page)
            in
            ( { model | tags = tags, blocked = model.blocked || picked }
            , Cmd.batch
                [ Cmd.map TagsMsg cmd
                , if picked then
                    later 700 Saved

                  else
                    Cmd.none
                , if picked && String.contains "elsewhere" model.page then
                    Klar.focus "other" NoOp

                  else
                    Cmd.none
                ]
            )

        Saved ->
            ( { model | blocked = False }, Cmd.none )

        ModalMsg inner ->
            Modal.update inner model.modal |> Tuple.mapBoth (\s -> { model | modal = s }) (Cmd.map ModalMsg)

        Ask ->
            Modal.open "ask" model.modal |> Tuple.mapBoth (\s -> { model | modal = s }) (Cmd.map ModalMsg)

        GridMsg inner ->
            Grid.update inner model.grid |> Tuple.mapBoth (\s -> { model | grid = s }) (Cmd.map GridMsg)

        QueueMsg inner ->
            WorkQueue.update inner model.queue |> Tuple.mapBoth (\s -> { model | queue = s }) (Cmd.map QueueMsg)

        Decide ->
            -- the focus goes to a record that an answer takes away before the next frame
            let
                queue =
                    WorkQueue.setSelected Ids.string (Just "b") model.queue
            in
            ( { model | queue = queue }
            , Cmd.batch [ Cmd.map QueueMsg (WorkQueue.focusSelected queue), Task.succeed () |> Task.andThen (\_ -> Task.succeed ()) |> Task.perform (\_ -> Gone) ]
            )

        Gone ->
            let
                queue =
                    WorkQueue.setSelected Ids.string (Just "c") model.queue
            in
            ( { model | queue = queue, order = [ "a", "c", "d" ] }, Cmd.map QueueMsg (WorkQueue.focusSelected queue) )

        TableMsg inner ->
            Table.update inner model.table |> Tuple.mapBoth (\s -> { model | table = s }) (Cmd.map TableMsg)

        SortSoon away ->
            ( model
            , Cmd.batch
                [ later 600 (Sort away [ "d", "a", "b", "c" ])
                , if String.contains "again" model.page then
                    later 400 FocusAgain

                  else if String.contains "hide" model.page then
                    later 400 Hide

                  else if String.contains "twice" model.page then
                    later 1200 (Sort away [ "b", "d", "c", "a" ])

                  else
                    Cmd.none
                ]
            )

        Sort away order ->
            ( { model | order = order }
            , if away then
                Klar.focus "soon" NoOp

              else
                Cmd.none
            )

        LeaveSoon ->
            ( model, later 600 Leave )

        Leave ->
            ( { model | away = True }, Cmd.none )

        KindMsg inner ->
            Select.update inner model.kind |> Tuple.mapBoth (\s -> { model | kind = s }) (Cmd.map KindMsg)

        SiteMsg inner ->
            TreeSelect.update inner model.site |> Tuple.mapBoth (\s -> { model | site = s }) (Cmd.map SiteMsg)

        PlaceMsg inner ->
            Cascader.update inner model.place |> Tuple.mapBoth (\s -> { model | place = s }) (Cmd.map PlaceMsg)

        FocusAgain ->
            ( model, Cmd.map QueueMsg (WorkQueue.focusSelected model.queue) )

        Hide ->
            ( { model | hidden = True }, Cmd.none )

        Vanish ->
            ( { model | vanished = True }, Cmd.none )

        Stray _ ->
            ( { model | strays = model.strays + 1 }, Cmd.none )

        NoOp ->
            ( model, Cmd.none )


view : Model -> Html Msg
view model =
    Html.div []
        [ Klar.stylesheetFor (Settings.withMode Theme.System Settings.default)
        , Overlay.host
            { attributes = []
            , page = page model
            , overlays = [ Modal.view ModalMsg [] model.modal "Tags of the order"
                    (if not (String.contains "hide" model.page) then
                        [ tagField model ]

                     else if model.vanished then
                        [ Html.text "Gone" ]

                     else
                        [ Button.view [ Button.id "vanish", Button.onClick Vanish ] "Vanish" ]
                    )
                ]
            }
        ]


tagField : Model -> Html Msg
tagField model =
    MultiSelect.view TagsMsg
        ([ MultiSelect.label "Tags"
         , MultiSelect.options (List.map (\n -> Select.option n n) [ "Alpha", "Beta", "Gamma" ])
         , if String.contains "disabled" model.page then
            MultiSelect.disabled model.blocked

           else
            MultiSelect.readOnly model.blocked
         ]
            ++ (if String.contains "guest" model.page then
                    [ MultiSelect.creatable identity ]

                else
                    []
               )
        )
        model.tags


page : Model -> List (Html Msg)
page model =
    let
        starts name =
            String.startsWith ("?" ++ name) model.page
    in
    if starts "comment" then
        [ Thread.view ThreadMsg
            [ Thread.onSubmit Post, Thread.sending model.sending ]
            { label = "Discussion", ids = Ids.string, comments = Remote.Loaded [] }
            model.thread
        ]

    else if starts "multi-dialog" then
        [ Button.view [ Button.id "ask", Button.onClick Ask ] "Tags" ]

    else if starts "multi" || starts "guest" then
        [ tagField model
        , Button.view [ Button.id "other", Button.onClick NoOp ] "Other"
        , Html.p [ Attr.id "values" ] [ Html.text (String.join "," (MultiSelect.values model.tags)) ]
        ]

    else if starts "leave" then
        [ Button.view [ Button.id "soon", Button.onClick LeaveSoon ] "Leave soon"
        , if model.away then
            Html.map Stray (Html.section [] [ Html.text "The next page" ])

          else if starts "leave-queue" then
            Html.map QueueMsg
                (WorkQueue.view identity
                    []
                    { label = "Cases", items = Remote.Loaded model.order, ids = Ids.string, id = identity, title = identity, summary = \_ -> "Waiting", detail = Text.paragraph }
                    model.queue
                )

          else if starts "leave-multi" then
            Html.map identity (tagField model)

          else if starts "leave-select" then
            Html.map identity <| Select.view KindMsg [ Select.label "Kind", Select.remote (Remote.Failed (Remote.problem Remote.network)), Select.onRetry NoOp ] model.kind

          else if starts "leave-tree" then
            Html.map SiteMsg <| TreeSelect.view identity [ TreeSelect.label "Site", TreeSelect.nodes [ Picking.leaf Ids.string "oslo" "Oslo" ] ] model.site

          else if starts "leave-cascader" then
            Html.map PlaceMsg <| Cascader.view identity [ Cascader.label "Place", Cascader.nodes [ Picking.leaf Ids.string "oslo" "Oslo" ] ] model.place

          else
            Html.map TableMsg
                (Table.view identity
                    [ Table.columns [ Table.text (Table.columnId "id") "Order" .id [] ]
                    , Table.remote (Remote.Loaded (List.map (\id -> { id = id }) model.order))
                    , Table.rowId Ids.string .id
                    , Table.selectable
                    , Table.ariaLabel "Orders"
                    ]
                    model.table
                )
        , Html.p [ Attr.id "strays" ] [ Html.text (String.fromInt model.strays) ]
        ]

    else if starts "grid" then
        [ Html.div [ Attr.style "padding" "16px" ] [ Grid.view GridMsg gridAttributes model.grid ] ]

    else if starts "queue" then
        [ Button.view [ Button.id "decide", Button.onClick Decide ] "Decide"
        , Button.view [ Button.id "soon", Button.onClick (SortSoon False) ] "Sort soon"
        , WorkQueue.view QueueMsg
            []
            { label = "Cases"
            , items = Remote.Loaded model.order
            , ids = Ids.string
            , id = identity
            , title = \id -> "Case " ++ id
            , summary = \_ -> "Waiting"
            , detail = \id -> Text.paragraph ("The whole of case " ++ id)
            }
            model.queue
        ]

    else
        [ Button.view [ Button.id "soon", Button.onClick (SortSoon (String.contains "away" model.page)) ] "Sort soon"
        , Button.view [ Button.id "ask", Button.onClick Ask ] "Ask"
        , Html.div
            [ Attr.style "display"
                (if model.hidden then
                    "none"

                 else
                    "block"
                )
            ]
            [ Table.view TableMsg
                [ Table.columns [ Table.text (Table.columnId "id") "Order" .id [] ]
                , Table.remote (Remote.Loaded (List.map (\id -> { id = id }) model.order))
                , Table.rowId Ids.string .id
                , Table.selectable
                , Table.ariaLabel "Orders"
                , Table.rowActions (\_ -> [ Menu.item "Open" NoOp ])
                ]
                model.table
            ]
        ]
`;

const page = `<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Closing round</title></head><body><div id="app"></div>
<script src="main.js"></script><script>Elm.Main.init({ node: document.getElementById('app'), flags: location.search });</script></body></html>`;

// Compiles the fixture in a temporary directory whose elm.json reads the library from src/
// (KLAR_SRC: another copy of it, to see that a case fails without its fix).
function build() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-closing-round-'));
  const website = JSON.parse(fs.readFileSync(path.join(root, 'website', 'elm.json'), 'utf8'));
  const elmJson = { ...website, 'source-directories': ['src', process.env.KLAR_SRC || path.join(root, 'src')], 'test-dependencies': { direct: {}, indirect: {} } };
  fs.mkdirSync(path.join(dir, 'src'));
  fs.writeFileSync(path.join(dir, 'elm.json'), JSON.stringify(elmJson, null, 4));
  fs.writeFileSync(path.join(dir, 'src', 'Main.elm'), main);
  fs.writeFileSync(path.join(dir, 'index.html'), page);
  const result = spawnSync(elmBinary(), ['make', 'src/Main.elm', '--output=main.js'], { cwd: dir, encoding: 'utf8', windowsHide: true });
  if (result.status !== 0) { fs.rmSync(dir, { recursive: true, force: true }); throw new Error(`The fixture did not compile:\n${result.stdout}\n${result.stderr}`); }
  return dir;
}

function serve(dir) {
  const server = http.createServer((request, response) => {
    const file = new URL(request.url, 'http://localhost').pathname === '/main.js' ? 'main.js' : 'index.html';
    response.writeHead(200, { 'Content-Type': `text/${file.endsWith('.js') ? 'javascript' : 'html'}; charset=utf-8`, 'Cache-Control': 'no-store' });
    response.end(fs.readFileSync(path.join(dir, file)));
  });
  return new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(server)));
}

const wait = ms => new Promise(resolve => setTimeout(resolve, ms));

test('what the closing round found', { timeout: 400000 }, async t => {
  const dir = build();
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const server = await serve(dir);
  t.after(() => new Promise(resolve => { server.close(resolve); server.closeAllConnections(); }));
  const b = await browser({ waitMs: 20000, commandMs: 30000 });
  t.after(() => b.close());

  const go = async (query, width = 1280, height = 800) => {
    await b.setViewport(width, height);
    await b.navigate(`http://127.0.0.1:${server.address().port}/?${query}`);
    await b.wait(`!!document.querySelector('style')`, 'the fixture');
    await wait(150);
  };
  const shot = async name => {
    if (!process.env.KLAR_SHOTS) return;
    for (const scheme of ['light', 'dark']) {
      await b.send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: scheme }] });
      await wait(400);
      fs.writeFileSync(path.join(process.env.KLAR_SHOTS, `cr-${name}-${scheme}.png`), Buffer.from((await b.send('Page.captureScreenshot', { format: 'png' })).data, 'base64'));
    }
    await b.send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: 'light' }] });
  };
  const focused = () => b.evaluate(`document.activeElement.id || (document.activeElement === document.body ? 'BODY' : document.activeElement.textContent.trim())`);

  await t.test('comment: Post comment keeps the focus while it sends and after', async () => {
    await go('comment');
    await b.text('#thread-draft', 'Hello');
    await b.click('.klar-comment-thread__footer button');
    await b.wait(`!!document.querySelector('.klar-button--loading')`, 'the send');
    await wait(100);
    assert.equal(await focused(), 'Post comment', 'while it sends');
    await b.wait(`document.querySelector('#thread-draft').value === ''`, 'the comment sent');
    await wait(150);
    assert.equal(await focused(), 'Post comment', 'when the comment was sent');
  });

  for (const kind of ['readonly', 'disabled']) {
    await t.test(`multi: ${kind} while the list is open`, async () => {
      await go(`multi-${kind}`);
      await b.click('#tags-anchor');
      await b.wait(`document.activeElement.id === 'tags-search'`, 'the list');
      await b.key('Enter');
      await b.wait(`!document.querySelector('#tags-search')`, 'the list gone');
      await b.wait(`document.activeElement.id === 'tags'`, 'the focus in the field');
      await wait(900);
      assert.equal(await focused(), 'tags', 'and still there when the field is let go');
      assert.equal(await b.evaluate(`!!document.querySelector('#tags-search')`), false, 'the list does not open by itself');
      await b.key('Enter');
      await b.wait(`document.activeElement.id === 'tags-search'`, 'the list opened from the field');
    });
  }

  await t.test('multi: in a dialog the field gets the focus, not the dialog', async () => {
    await go('multi-dialog');
    await b.click('#ask');
    await b.wait(`!!document.querySelector('#tags')`, 'the dialog');
    await wait(400);
    await b.click('#tags-anchor');
    await b.wait(`document.activeElement.id === 'tags-search'`, 'the list');
    await b.key('Enter');
    await b.wait(`!document.querySelector('#tags-search')`, 'the list gone');
    await wait(300);
    assert.equal(await focused(), 'tags');
  });

  await t.test('multi: focus that the page moved itself stays', async () => {
    await go('multi-elsewhere');
    await b.click('#tags-anchor');
    await b.wait(`document.activeElement.id === 'tags-search'`, 'the list');
    await b.key('Enter');
    await wait(400);
    assert.equal(await focused(), 'other');
  });

  await t.test('guest: an address typed and left with Tab is a value', async () => {
    await go('guest');
    await b.click('#tags-anchor');
    await b.wait(`document.activeElement.id === 'tags-search'`, 'the list');
    await b.send('Input.insertText', { text: 'sam@partner.example' });
    await wait(100);
    await b.key('Tab');
    await b.wait(`document.querySelector('#values').textContent === 'sam@partner.example'`, 'the address chosen');
    assert.equal(await b.evaluate(`!!document.querySelector('#tags-search')`), false);
  });

  for (const [width, height] of [[1280, 800], [390, 800]]) {
    await t.test(`grid: the message of the last column is whole at ${width} px`, async () => {
      await go('grid', width, height);
      for (const row of [1, 3]) {
        await b.evaluate(`document.querySelectorAll('.klar-data-grid__cell--invalid')[${row - 1}].scrollIntoView({ inline: 'end', block: 'nearest' })`);
        await b.click(`.klar-data-grid__row:nth-child(${row}) .klar-data-grid__cell--invalid`);
        await b.wait(`!!document.querySelector('.klar-data-grid__cell--invalid:focus-within')`, 'the cell');
        await wait(150);
        await shot(`grid-${width}-${row}`);
        const seen = await b.evaluate(`(() => {
          const bubble = document.querySelector('.klar-data-grid__cell--invalid:focus-within .klar-data-grid__problem');
          const cell = bubble.closest('.klar-data-grid__cell').getBoundingClientRect();
          const r = bubble.getBoundingClientRect();
          bubble.style.pointerEvents = 'auto';
          const at = (x, y) => bubble.contains(document.elementFromPoint(x, y));
          return { corners: [at(r.left + 3, r.top + 3), at(r.right - 3, r.top + 3), at(r.left + 3, r.bottom - 3), at(r.right - 3, r.bottom - 3)],
            whole: bubble.scrollWidth <= bubble.clientWidth + 1, near: Math.min(Math.abs(r.top - cell.bottom), Math.abs(r.bottom - cell.top)) < 8, inside: r.left >= 0 && r.right <= innerWidth };
        })()`);
        assert.deepEqual(seen, { corners: [true, true, true, true], whole: true, near: true, inside: true }, `row ${row}`);
      }
    });
  }

  await t.test('queue: the newer focusSelected wins', async () => {
    for (let round = 0; round < 6; round++) {
      await go('queue');
      await b.click('#decide');
      await b.wait(`!document.body.textContent.includes('Case b')`, 'the answer');
      await wait(200);
      assert.equal(await focused(), 'cases-item-c', `round ${round + 1}`);
    }
  });

  const first = text => b.wait(`document.querySelector('.klar-work-queue__list li').textContent.includes('Case ${text}')`, `case ${text} first`);
  const give = {
    'a click': async () => b.click('#cases-item-d'),
    Enter: async () => { await b.evaluate(`document.querySelector('#cases-item-d').focus()`); await b.key('Enter'); },
    'an arrow key': async () => { await b.click('#cases-item-c'); await b.key('ArrowDown'); },
  };
  for (const [query, how] of [['queue-twice', 'a click'], ['queue-twice', 'Enter'], ['queue-twice', 'an arrow key'], ['queue-again', 'an arrow key'], ['queue-again', 'a click']]) {
    await t.test(`${query}: the row that got the focus with ${how} keeps it when it moves`, async () => {
      await go(query);
      await b.click('#soon');
      await give[how]();
      await wait(100);
      assert.equal(await focused(), 'cases-item-d', 'before');
      await first('d');
      await wait(250);
      assert.equal(await focused(), 'cases-item-d', 'moved to the top');
      if (query === 'queue-twice') {
        await first('b');
        await wait(250);
        assert.equal(await focused(), 'cases-item-d', 'moved once more');
      }
    });
  }

  await t.test('queue: a narrow queue keeps the focus in the detail when the row moves', async () => {
    await go('queue-twice', 390);
    await b.click('#soon');
    await b.click('#cases-item-d');
    await first('b');
    await wait(250);
    assert.equal(await focused(), 'cases-detail');
  });

  const open = id => async () => {
    await b.click(`#${id}-anchor`);
    await b.wait(`document.activeElement.id === '${id}-search'`, 'the list');
  };
  const retry = async () => {
    await open('kind')();
    for (let i = 0; i < 4 && (await focused()) !== 'Try again'; i++) await b.key('Tab');
    assert.equal(await focused(), 'Try again');
  };
  const row = id => () => b.evaluate(`document.querySelector('${id}').focus()`);
  for (const [query, focus, what] of [
    ['leave', row('#orders-row-1'), 'a row'], ['leave-queue', row('#cases-item-b'), 'a row'],
    ['leave-multi', open('tags'), 'the search box'], ['leave-select', open('kind'), 'the search box'],
    ['leave-tree', open('site'), 'the search box'], ['leave-cascader', open('place'), 'the search box'],
    ['leave-select', retry, 'Try again'],
  ]) {
    await t.test(`${query}: the next page gets no message of the list with the focus on ${what}`, async () => {
      await go(query);
      await b.click('#soon');
      await focus();
      await b.wait(`document.body.textContent.includes('The next page')`, 'the next page');
      await wait(200);
      // Elm draws nothing for a message that comes while it draws: this click makes it draw
      await b.click('#soon');
      await wait(200);
      assert.equal(await b.evaluate(`document.querySelector('#strays').textContent`), '0');
    });
  }

  await t.test('table: a moved row keeps the focus', async () => {
    const menu = `[...document.querySelectorAll('.klar-table__row')].find(r => r.textContent.includes('d')).querySelector('.klar-table__td--menu button')`;
    await go('table');
    await b.click('#soon');
    await b.evaluate(`${menu}.focus()`);
    await b.wait(`document.querySelector('.klar-table__row').textContent.includes('d')`, 'the new order');
    await wait(250);
    assert.equal(await b.evaluate(`document.activeElement === ${menu}`), true, `its menu button, not ${await focused()}`);

    await go('table');
    await b.click('#soon');
    await b.evaluate(`document.querySelector('#orders-row-3').focus()`);
    await b.wait(`document.querySelector('.klar-table__row').textContent.includes('d')`, 'the new order');
    await wait(250);
    assert.equal(await b.evaluate(`document.activeElement === document.querySelector('#orders-row-0')`), true, `the row itself, not ${await focused()}`);

    // the checkbox has no id of its own: its row takes the focus
    await go('table');
    await b.click('#soon');
    await b.evaluate(`document.querySelector('#orders-row-3 input').focus()`);
    await b.wait(`document.querySelector('.klar-table__row').textContent.includes('d')`, 'the new order');
    await wait(250);
    assert.equal(await focused(), 'orders-row-0');

    await go('table-away');
    await b.click('#soon');
    await b.evaluate(`document.querySelector('#orders-row-3').focus()`);
    await b.wait(`document.querySelector('.klar-table__row').textContent.includes('d')`, 'the new order');
    await wait(250);
    assert.equal(await focused(), 'soon', 'focus the page sent in the same update');
  });

  await t.test('table: one that is hidden when its row moves does not hold up the dialogs', async () => {
    await go('table-hide');
    await b.click('#soon');
    await b.evaluate(`document.querySelector('#orders-row-3').focus()`);
    await b.wait(`document.querySelector('.klar-table__row').textContent.includes('d')`, 'the new order');
    await wait(250);
    await b.click('#ask');
    await b.wait(`!!document.querySelector('#vanish')`, 'the dialog');
    await wait(300);
    await b.click('#vanish');
    await b.wait(`document.querySelector('.klar-modal__dialog').contains(document.activeElement)`, 'the focus back in the dialog');
  });
});
