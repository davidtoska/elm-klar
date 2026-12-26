// What the last round over the ten example applications found, in a real browser: one small page
// for each, compiled here against src/ (the Elm source is below; the address chooses the page).
//   table    closing a row menu leaves a table that is scrolled sideways where it is
//   budget   a cell of a budget that gets the focus is not under a sticky column (1280 and 390 px)
//   select   the open list of a Select lies over a toast
//   queue    a toast lies neither on the decision of a WorkQueue nor in its way; a row that is
//            sorted to another place keeps the focus, and one that leaves the list does not take it;
//            focus that the page sends in the same update stays where it was sent
//   layout   Klar.focus reaches a layout that scrolls, by its id
//   held     a toast whose view went away while the pointer was in it goes by itself again
//   late     focus that the page moves after a dialog closed stays there
//   grid     two reveals end at the last one, the label of now covers the hour it
//            would lie on, and a refused move is withdrawn in words
//   shade    a dialog dims a page that is shorter than the window evenly, and the strip of its scrollbar
//   splitter gives way to other content without leaving id="" behind
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import http from 'node:http';
import os from 'node:os';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import zlib from 'node:zlib';
import { browser } from './lib/browser.mjs';
import { elmBinary } from './lib/elm-compiler.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));

const main = String.raw`module Main exposing (main)

import Browser
import Html exposing (Html)
import Html.Attributes as Attr
import Klar
import Klar.Budget as Budget
import Klar.Button as Button
import Klar.Date as Date
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Menu as Menu
import Klar.Modal as Modal
import Klar.Money as Money
import Klar.Overlay as Overlay
import Klar.Remote as Remote
import Klar.Select as Select
import Klar.Settings as Settings exposing (Settings)
import Klar.Shortcut as Shortcut
import Klar.Splitter as Splitter
import Klar.Table as Table
import Klar.Text as Text
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Klar.Toast as Toast
import Klar.WorkQueue as WorkQueue
import Process
import Task
import Time


type alias Model =
    { page : String
    , table : Table.State String
    , budget : Budget.State
    , select : Select.State String
    , queue : WorkQueue.State
    , order : List String
    , toasts : Toast.State Msg
    , toastsShown : Bool
    , modal : Modal.State
    , grid : TimeGrid.State
    , gridShown : Bool
    , now : Int
    , gone : Bool
    }


type Msg
    = TableMsg Table.Msg
    | BudgetMsg Budget.Msg
    | SelectMsg (Select.Msg String)
    | QueueMsg WorkQueue.Msg
    | ToastMsg Toast.Msg
    | ModalMsg Modal.Msg
    | GridMsg TimeGrid.Msg
    | Sort (List String)
    | Approve String
    | FocusArea
    | PushToast
    | ShowToasts Bool
    | Ask
    | Delete
    | LateFocus
    | ShowGrid
    | RevealSoon
    | At Int
    | Withdraw
    | Leave
    | NoOp


monday : Date.Date
monday =
    Date.fromParts 2027 3 1 |> Maybe.withDefault (Date.fromEpochDay 0)


settingsAt : Int -> Settings
settingsAt minutes =
    Settings.default
        |> Settings.withNow (Time.millisToPosix (1803859200000 + minutes * 60000))
        |> Settings.withMode Theme.System


main : Program String Model Msg
main =
    Browser.element
        { init =
            \query ->
                ( { page = query
                  , table = Table.init "orders"
                  , budget =
                        Budget.init "budget" Money.nok
                            |> Budget.setColumns
                                (Budget.textColumn "account" "Account"
                                    :: List.map (\q -> Budget.numberColumn q (String.toUpper q)) (List.map (\n -> "m" ++ String.fromInt n) (List.range 1 12))
                                )
                            |> Budget.setRows [ Budget.row [ ( "account", "Travel and training" ), ( "m1", "1" ) ] ]
                  , select = Select.init "tags"
                  , queue = WorkQueue.init "cases" |> WorkQueue.setSelected Ids.string (Just "b")
                  , order = [ "a", "b", "c", "d" ]
                  , toasts = Toast.init "toasts"
                  , toastsShown = True
                  , modal = Modal.init "dialog"
                  , grid = TimeGrid.init "grid" |> TimeGrid.showDate monday
                  , gridShown = not (String.contains "hidden" query)
                  , now = 10 * 60
                  , gone = False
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
        TableMsg inner ->
            Table.update inner model.table |> Tuple.mapBoth (\s -> { model | table = s }) (Cmd.map TableMsg)

        BudgetMsg inner ->
            Budget.update inner model.budget |> Tuple.mapBoth (\s -> { model | budget = s }) (Cmd.map BudgetMsg)

        SelectMsg inner ->
            Select.update inner model.select |> Tuple.mapBoth (\s -> { model | select = s }) (Cmd.map SelectMsg)

        QueueMsg inner ->
            WorkQueue.update inner model.queue |> Tuple.mapBoth (\s -> { model | queue = s }) (Cmd.map QueueMsg)

        ToastMsg inner ->
            Toast.update inner model.toasts |> Tuple.mapBoth (\s -> { model | toasts = s }) (Cmd.map ToastMsg)

        ModalMsg inner ->
            Modal.update inner model.modal |> Tuple.mapBoth (\s -> { model | modal = s }) (Cmd.map ModalMsg)

        GridMsg inner ->
            TimeGrid.update inner model.grid |> Tuple.mapBoth (\s -> { model | grid = s }) (Cmd.map GridMsg)

        Sort order ->
            ( { model | order = order }, Cmd.none )

        Approve id ->
            -- the handled record goes to the end of the list, and the page sends the focus on
            let
                queue =
                    WorkQueue.setSelected Ids.string (List.head (List.filter ((/=) id) (List.drop 1 model.order))) model.queue
            in
            ( { model | queue = queue, order = List.filter ((/=) id) model.order ++ [ id ] }
            , if String.contains "detail" model.page then
                Cmd.map QueueMsg (WorkQueue.focusDetail queue)

              else if String.contains "elsewhere" model.page then
                Klar.focus "sort" NoOp

              else
                Cmd.map QueueMsg (WorkQueue.focusSelected queue)
            )

        FocusArea ->
            ( model, Klar.focus "area" NoOp )

        PushToast ->
            Toast.push
                (if String.contains "held" model.page then
                    [ Toast.title "Saved", Toast.duration 1500 ]

                 else
                    [ Toast.sticky, Toast.title "Saved", Toast.message "The change is on the server.", Toast.action "Undo" NoOp ]
                )
                model.toasts
                |> Tuple.mapBoth (\s -> { model | toasts = s }) (Cmd.map ToastMsg)

        ShowToasts shown ->
            ( { model | toastsShown = shown }, Cmd.none )

        Ask ->
            Modal.open "" model.modal |> Tuple.mapBoth (\s -> { model | modal = s }) (Cmd.map ModalMsg)

        Delete ->
            -- the rows are gone at once, and the page sends the focus when the server has answered
            Modal.close model.modal
                |> Tuple.mapBoth (\s -> { model | modal = s, gone = True })
                    (\cmd -> Cmd.batch [ Cmd.map ModalMsg cmd, Process.sleep 90 |> Task.perform (\_ -> LateFocus) ])

        LateFocus ->
            ( model, Klar.focus "target" NoOp )

        ShowGrid ->
            ( { model | gridShown = True }, Cmd.map GridMsg (TimeGrid.reveal 420 model.grid) )

        RevealSoon ->
            ( model, Cmd.map GridMsg (TimeGrid.reveal 420 model.grid) )

        At minutes ->
            ( { model | now = minutes }, Cmd.none )

        Withdraw ->
            ( { model | grid = TimeGrid.withdraw model.grid }, Cmd.none )

        Leave ->
            ( { model | gone = True }, Cmd.none )

        NoOp ->
            ( model, Cmd.none )


view : Model -> Html Msg
view model =
    Html.div []
        [ Klar.stylesheetFor (settingsAt model.now)
        , Overlay.host
            { attributes = []
            , page = page model
            , overlays =
                Modal.view ModalMsg
                    [ Modal.footer [ Button.view [ Button.id "delete", Button.onClick Delete ] "Delete" ] ]
                    model.modal
                    "Delete the rows?"
                    [ Text.paragraph "They cannot be brought back." ]
                    :: (if model.toastsShown then
                            [ Toast.view ToastMsg [] model.toasts ]

                        else
                            []
                       )
            }
        ]


page : Model -> List (Html Msg)
page model =
    let
        starts name =
            String.startsWith ("?" ++ name) model.page
    in
    if starts "table" then
        [ Html.div [ Attr.style "width" "min(700px, 100%)" ]
            [ Table.view TableMsg
                [ Table.columns
                    (Table.text (Table.columnId "id") "Order" .id [ Table.width 120, Table.pinned ]
                        :: List.map (\n -> Table.text (Table.columnId ("c" ++ String.fromInt n)) ("Column " ++ String.fromInt n) .id [ Table.width 200 ]) (List.range 1 8)
                        ++ (if String.contains "end" model.page then
                                [ Table.text (Table.columnId "last") "Total" .id [ Table.width 110, Table.pinnedEnd ] ]

                            else
                                []
                           )
                    )
                , Table.remote (Remote.Loaded [ { id = "o1" }, { id = "o2" } ])
                , Table.rowId Ids.string .id
                , Table.selectable
                , Table.ariaLabel "Orders"
                , Table.rowActions (\_ -> [ Menu.item "Open" NoOp ])
                ]
                model.table
            ]
        ]

    else if starts "budget" then
        [ Budget.view BudgetMsg [ Budget.title "Budget" ] model.budget ]

    else if starts "select" then
        [ Html.div [ Attr.style "display" "flex", Attr.style "flex-direction" "column", Attr.style "align-items" "flex-end", Attr.style "padding-top" "46vh" ]
            [ Button.view [ Button.id "push", Button.onClick PushToast ] "Toast"
            , Html.div [ Attr.style "width" "300px" ]
                [ Select.view SelectMsg
                    [ Select.label "Tag", Select.options (List.map (\n -> Select.option (String.fromInt n) ("Tag number " ++ String.fromInt n)) (List.range 1 30)) ]
                    model.select
                ]
            ]
        ]

    else if starts "queue" then
        [ Button.view [ Button.id "push", Button.onClick PushToast ] "Toast"
        , Button.view [ Button.id "sort", Button.onClick (Sort [ "a", "c", "d", "b" ]) ] "Sort"
        , Button.view [ Button.id "drop", Button.onClick (Sort [ "a", "c", "d" ]) ] "Drop"
        , WorkQueue.view QueueMsg
            [ WorkQueue.onKey [ { keys = Shortcut.char 'a', label = "Approve", onPress = Approve } ] ]
            { label = "Cases"
            , items = Remote.Loaded model.order
            , ids = Ids.string
            , id = identity
            , title = \id -> "Case " ++ id
            , summary = \_ -> "Waiting"
            , detail =
                \id ->
                    Layout.stack []
                        [ Text.paragraph ("The whole of case " ++ id)
                        , Html.div [ Attr.style "height" (if String.contains "tall" model.page then "560px" else "260px") ] []
                        , if String.contains "wrap" model.page then
                            Layout.row [ Layout.wrap ]
                                [ Button.view [ Button.id "approve", Button.primary, Button.onClick NoOp ] "Approve the application"
                                , Button.view [ Button.id "reject", Button.onClick NoOp ] "Reject the application"
                                , Button.view [ Button.id "more", Button.onClick NoOp ] "Ask for more information"
                                ]

                          else
                            Layout.row []
                                [ Layout.spacer
                                , Button.view [ Button.id "reject", Button.onClick NoOp ] "Reject"
                                , Button.view [ Button.id "approve", Button.primary, Button.onClick NoOp ] "Approve"
                                ]
                        ]
            }
            model.queue
        ]

    else if starts "layout" then
        [ Button.view [ Button.id "go", Button.onClick FocusArea ] "Go"
        , Layout.stack [ Layout.id "area", Layout.maxHeight 120, Layout.ariaLabel "Log" ] (List.map (\n -> Text.paragraph (String.fromInt n)) (List.range 1 40))
        ]

    else if starts "held" then
        [ Button.view [ Button.id "push", Button.onClick PushToast ] "Toast"
        , Button.view [ Button.id "hide", Button.onClick (ShowToasts False) ] "Hide"
        , Button.view [ Button.id "show", Button.onClick (ShowToasts True) ] "Show"
        ]

    else if starts "late" then
        [ Button.view [ Button.id "target", Button.onClick NoOp ] "Rows"
        , Html.div []
            (if model.gone then
                []

             else
                List.map (\n -> Button.view [ Button.id ("row" ++ String.fromInt n), Button.onClick Ask ] ("Row " ++ String.fromInt n)) (List.range 1 8)
            )
        ]

    else if starts "grid" then
        [ Button.view [ Button.id "show", Button.onClick ShowGrid ] "Show"
        , Button.view [ Button.id "wait", Button.onClick RevealSoon ] "Wait"
        , Button.view [ Button.id "withdraw", Button.onClick Withdraw ] "Withdraw"
        , Html.div []
            (List.map (\n -> Button.view [ Button.id ("at" ++ String.fromInt n), Button.onClick (At n) ] (String.fromInt n)) [ 555, 602, 610, 630, 655, 660 ])
        , if model.gridShown then
            TimeGrid.view GridMsg
                [ TimeGrid.settings (settingsAt model.now)
                , TimeGrid.ariaLabel "Week"
                , TimeGrid.maxHeight 420
                , TimeGrid.slotMinutes
                    (if String.contains "quarter" model.page then
                        15

                     else
                        30
                    )
                , TimeGrid.remote Ids.string
                    (TimeGrid.visibleRange model.grid)
                    (Remote.Loaded [ TimeGrid.event "e" { title = "Review", when = TimeGrid.Timed { start = Time.millisToPosix (1803859200000 + 9 * 3600000), end = Time.millisToPosix (1803859200000 + 10 * 3600000) } } [] ])
                ]
                model.grid

          else
            Text.paragraph "no grid"
        ]

    else if starts "shade" then
        [ Html.div [ Attr.style "padding" "20px 40px", Attr.style "height" "240px" ] [ Text.paragraph "A short page.", Button.view [ Button.id "ask", Button.onClick Ask ] "Ask" ] ]

    else
        [ Button.view [ Button.id "leave", Button.onClick Leave ] "Leave"
        , if model.gone then
            Html.div [] [ Html.div [] [ Html.div [] [ Html.text "left" ], Html.div [] [ Html.text "middle" ], Html.div [] [ Html.text "right" ] ] ]

          else
            Splitter.view (\_ -> NoOp) [] (Splitter.init "split" [ Splitter.percent 50 ]) [ Splitter.pane "List" (Html.text "a"), Splitter.pane "Detail" (Html.text "b") ]
        ]
`;

const page = `<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Last round</title></head><body><div id="app"></div>
<script src="main.js"></script><script>Elm.Main.init({ node: document.getElementById('app'), flags: location.search });</script></body></html>`;

// Compiles the fixture in a temporary directory whose elm.json reads the library from src/
// (KLAR_SRC: another copy of it, to see that a case fails without its fix).
function build() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-last-round-'));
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

// The pixels of a PNG as Chrome writes it (8 bits, RGB or RGBA, no interlace).
function pixels(png) {
  const width = png.readUInt32BE(16), height = png.readUInt32BE(20), size = png[25] === 6 ? 4 : 3, data = [];
  for (let at = 8; at < png.length; at += 12 + png.readUInt32BE(at)) {
    if (png.toString('latin1', at + 4, at + 8) === 'IDAT') data.push(png.subarray(at + 8, at + 8 + png.readUInt32BE(at)));
  }
  const raw = zlib.inflateSync(Buffer.concat(data)), line = width * size, out = Buffer.alloc(line * height);
  for (let y = 0; y < height; y++) {
    const filter = raw[y * (line + 1)];
    for (let x = 0; x < line; x++) {
      const a = x >= size ? out[y * line + x - size] : 0, b = y ? out[(y - 1) * line + x] : 0, c = x >= size && y ? out[(y - 1) * line + x - size] : 0;
      const p = a + b - c, pa = Math.abs(p - a), pb = Math.abs(p - b), pc = Math.abs(p - c);
      out[y * line + x] = raw[y * (line + 1) + 1 + x] + [0, a, b, (a + b) >> 1, pa <= pb && pa <= pc ? a : pb <= pc ? b : c][filter];
    }
  }
  return (x, y) => [...out.subarray(y * line + x * size, y * line + x * size + 3)].join(',');
}

const wait = ms => new Promise(resolve => setTimeout(resolve, ms));

test('what the last round found', { timeout: 400000 }, async t => {
  const dir = build();
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const server = await serve(dir);
  t.after(() => new Promise(resolve => { server.close(resolve); server.closeAllConnections(); }));
  const b = await browser({ waitMs: 20000, commandMs: 30000 });
  t.after(() => b.close());

  const go = async (query, width, height) => {
    await b.setViewport(width, height);
    await b.navigate(`http://127.0.0.1:${server.address().port}/?${query}`);
    await b.wait(`!!document.querySelector('style')`, 'the fixture');
    await wait(150);
  };
  const picture = async () => Buffer.from((await b.send('Page.captureScreenshot', { format: 'png' })).data, 'base64');
  const shot = async name => {
    if (!process.env.KLAR_SHOTS) return;
    for (const scheme of ['light', 'dark']) {
      await b.send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: scheme }] });
      await wait(400);
      fs.writeFileSync(path.join(process.env.KLAR_SHOTS, `lr-${name}-${scheme}.png`), await picture());
    }
    await b.send('Emulation.setEmulatedMedia', { features: [] });
  };
  const box = selector => b.evaluate(`(() => { const e = document.querySelector(${JSON.stringify(selector)}); if (!e) return null; const r = e.getBoundingClientRect(); return { top: r.top, bottom: r.bottom, left: r.left, right: r.right }; })()`);
  const move = (x, y) => b.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y });
  const press = id => b.evaluate(`document.getElementById(${JSON.stringify(id)}).click()`);
  const focused = () => b.evaluate('document.activeElement.id || document.activeElement.tagName');
  const apart = (one, other) => one.bottom <= other.top || one.top >= other.bottom || one.right <= other.left || one.left >= other.right;

  await t.test('closing a row menu does not scroll a wide table sideways', async () => {
    const moved = [];
    for (const [query, width] of [['table', 1280], ['table-end', 1280], ['table', 390], ['table-end', 390]]) {
      for (const from of [0, 300]) {
        await go(query, width, 800);
        const scroller = `[...document.querySelectorAll('.klar-table *')].find(e => e.scrollWidth > e.clientWidth + 50 && getComputedStyle(e).overflowX !== 'visible')`;
        await b.evaluate(`(${scroller}).scrollLeft = ${from}`);
        await wait(100);
        const menu = await box('.klar-table__td--menu button');
        for (const type of ['mousePressed', 'mouseReleased']) await b.send('Input.dispatchMouseEvent', { type, x: (menu.left + menu.right) / 2, y: (menu.top + menu.bottom) / 2, button: 'left', clickCount: 1 });
        await b.wait(`!!document.querySelector('[role="menu"]')`, 'the menu');
        await wait(150);
        await b.key('Escape');
        await b.wait(`!document.querySelector('[role="menu"]')`, 'the menu closed');
        await wait(250);
        const at = await b.evaluate(`(${scroller}).scrollLeft`);
        if (Math.abs(at - from) > 1) moved.push(`${query} at ${width}: ${from} to ${at}`);
        assert.ok(await b.evaluate(`document.activeElement.closest('.klar-table__td--menu') !== null`), 'the focus is on the button of the menu');
      }
    }
    assert.deepEqual(moved, []);
  });

  await t.test('a cell of a budget that gets the focus is not under a sticky column', async () => {
    const covered = [];
    for (const [width, height] of [[390, 844], [1000, 800]]) {
      await go('budget', width, height);
      await b.evaluate(`document.querySelector('.klar-budget__table input').focus()`);
      for (const shift of [...Array(12).fill(0), ...Array(12).fill(8)]) {
        await b.key('Tab', shift);
        await wait(40);
        const hidden = await b.evaluate(`(() => { const e = document.activeElement, r = e.getBoundingClientRect(), y = r.y + r.height / 2;
          const free = x => e.contains(document.elementFromPoint(x, y)); return free(r.left + 3) && free(r.right - 3) ? null : e.getAttribute('aria-label') || e.id; })()`);
        if (hidden) covered.push(`${width}, ${shift ? 'back' : 'forward'}: ${hidden}`);
      }
      await shot(`budget-${width}`);
    }
    assert.deepEqual(covered, []);
  });

  await t.test('the open list of a Select lies over a toast', async () => {
    for (const [width, height] of [[1280, 800], [390, 844]]) {
      await go('select', width, height);
      await press('push');
      await b.wait(`!!document.querySelector('.klar-toast')`, 'the toast');
      await b.click('#tags');
      await b.wait(`!!document.querySelector('[role="listbox"]')`, 'the list');
      await wait(300);
      const seen = await b.evaluate(`(() => { const r = document.querySelector('[role="listbox"]').getBoundingClientRect(), t = document.querySelector('.klar-toast').getBoundingClientRect(), popup = document.querySelector('[role="listbox"]').parentElement;
        const bad = []; for (let y = r.top + 4; y < Math.min(r.bottom, innerHeight) - 2; y += 10) for (const x of [r.left + 10, (r.left + r.right) / 2, r.right - 24]) { const hit = document.elementFromPoint(x, y); if (hit && hit.closest('.klar-toasts')) bad.push([x, y]); }
        return { under: getComputedStyle(document.querySelector('.klar-toasts')).zIndex, bad: bad.length, meets: r.bottom > t.top && r.top < t.bottom && r.right > t.left && r.left < t.right }; })()`);
      assert.ok(seen.meets, `${width}: the list and the toast meet, or the case says nothing`);
      assert.equal(seen.bad, 0, `${width}: points of the list under the toast`);
      await shot(`select-${width}`);
    }
  });

  await t.test('a toast does not lie on the decision of a WorkQueue', async () => {
    const failed = [];
    for (const [query, width, height] of [['queue', 1280, 720], ['queue-tall', 1280, 720], ['queue-tall', 1280, 800], ['queue', 1024, 500], ['queue', 390, 844], ['queue-tall', 390, 844], ['queue-wrap', 390, 844], ['queue-wrap', 390, 600], ['queue-wrap', 320, 640], ['queue-wrap-tall', 320, 640], ['queue-wrap-tall', 390, 600]]) {
      await go(query, width, height);
      if (width < 768) { await b.evaluate(`document.querySelector('.klar-work-queue__list [id*="b"]')?.focus()`); await b.key(' '); await wait(300); }
      await press('push');
      await b.wait(`!!document.querySelector('.klar-toast')`, 'the toast');
      await b.evaluate(`document.getElementById('${query.includes('wrap') ? 'more' : 'approve'}').scrollIntoView({ block: 'nearest' })`);
      await wait(400);
      const toast = await box('.klar-toast'), name = `${query} at ${width}x${height}`;
      if (toast.top < 0 || toast.bottom > height || toast.right > width) failed.push(`${name}: the toast is out of the window ${JSON.stringify(toast)}`);
      for (const id of query.includes('wrap') ? ['approve', 'reject', 'more'] : ['approve', 'reject']) {
        const button = await box('#' + id);
        if (!apart(toast, button)) failed.push(`${name}: ${id} ${JSON.stringify(button)} under ${JSON.stringify(toast)}`);
      }
      await shot(`${query}-${width}x${height}`);
    }
    assert.deepEqual(failed, []);
  });

  await t.test('a row of a WorkQueue that is sorted to another place keeps the focus', async () => {
    const row = `[...document.querySelectorAll('.klar-work-queue__list *')].find(e => e.tabIndex === 0)`;
    for (const action of ['sort', 'drop']) {
      await go('queue', 1280, 800);
      await b.evaluate(`(${row}).focus()`);
      const id = await focused();
      await press(action);
      await wait(300);
      if (action === 'drop') assert.equal(await focused(), 'BODY', 'where it goes is for the page to say');
      else {
        assert.equal(await focused(), id, 'the row has the focus after the sorting');
        await b.key('ArrowDown');
        await wait(150);
        assert.notEqual(await focused(), 'BODY', 'and the arrows go on from it');
      }
    }
    // Focus the person put elsewhere is not taken.
    await go('queue', 1280, 800);
    await b.evaluate(`(${row}).focus()`);
    await b.evaluate(`document.getElementById('approve').focus()`);
    await press('sort');
    await wait(300);
    assert.equal(await focused(), 'approve');
  });

  await t.test('focus that the page sends when a decision moves the handled record stays there', async () => {
    for (const [query, expected] of [['queue', 'cases-item-c'], ['queue-detail', 'cases-detail'], ['queue-elsewhere', 'sort']]) {
      await go(query, 1280, 800);
      await b.evaluate(`document.getElementById('cases-item-b').focus()`);
      await b.key('a');
      await wait(400);
      assert.equal(await focused(), expected, query);
      if (query === 'queue') {
        const order = () => b.evaluate(`[...document.querySelectorAll('.klar-work-queue__item')].map(e => e.id.slice(-1)).join('')`);
        assert.equal(await order(), 'acdb');
        await b.key('a');
        await wait(400);
        assert.equal(await order(), 'adbc', 'the key works on the next record at once');
      }
    }
  });

  await t.test('Klar.focus reaches a layout that scrolls', async () => {
    await go('layout', 1280, 800);
    await press('go');
    await wait(200);
    assert.equal(await focused(), 'area');
  });

  await t.test('a toast that was drawn again after it was hovered goes by itself', async () => {
    await go('held', 1280, 800);
    await press('push');
    await b.wait(`!!document.querySelector('.klar-toast')`, 'the toast');
    await wait(350);
    const toast = await box('.klar-toast');
    await move((toast.left + toast.right) / 2, (toast.top + toast.bottom) / 2);
    await wait(2200);
    assert.ok(await box('.klar-toast'), 'it stays while the pointer is in it');
    await press('hide');
    await b.wait(`!document.querySelector('.klar-toast')`, 'its view is gone');
    await move(20, 400);
    await press('show');
    await b.wait(`!!document.querySelector('.klar-toast')`, 'it is drawn again');
    await b.wait(`!document.querySelector('.klar-toast')`, 'and goes when its time is up');
  });

  await t.test('focus that the page moves after a dialog has closed stays', async () => {
    const ends = [];
    for (let round = 0; round < 6; round++) {
      await go('late', 1280, 800);
      for (let n = 1; n <= 8; n++) { await b.evaluate(`document.getElementById('row${n}').focus()`); await wait(20); }
      await press('row8');
      await b.wait(`document.activeElement.closest('[role="dialog"]') !== null`, 'the dialog has the focus');
      await b.click('#delete');
      await wait(900);
      ends.push(await focused());
    }
    assert.deepEqual(ends, Array(6).fill('target'));
  });

  await t.test('two reveals end at the time they ask for', async () => {
    const ends = [];
    for (let round = 0; round < 8; round++) {
      await go('grid-hidden', 1280, 800);
      // one that waits for the grid to be drawn, and one of the update that draws it
      await press('wait');
      await wait(300 + round * 37);
      await press('show');
      await b.wait(`!!document.querySelector('.klar-time-grid')`, 'the grid');
      await wait(900);
      ends.push(await b.evaluate(`Math.max(...[...document.querySelectorAll('.klar-time-grid, .klar-time-grid *')].map(e => e.scrollTop)) > 100`));
    }
    assert.deepEqual(ends, Array(8).fill(true));
  });

  await t.test('the label of now and the label of an hour are never on top of each other', async () => {
    const failed = [];
    for (const [query, width] of [['grid', 1280], ['grid-quarter', 1280], ['grid', 390]]) {
      await go(query, width, 800);
      for (const minutes of [555, 602, 610, 630, 655, 660]) {
        await press(`at${minutes}`);
        await b.evaluate(`document.querySelector('.klar-time-grid__now-label').scrollIntoView({ block: 'center' })`);
        await wait(120);
        const seen = await b.evaluate(`(() => {
          const now = document.querySelector('.klar-time-grid__now-label').getBoundingClientRect();
          const bad = [], shown = [];
          const walk = document.createTreeWalker(document.querySelector('.klar-time-grid'), NodeFilter.SHOW_TEXT);
          for (let n = walk.nextNode(); n; n = walk.nextNode()) {
            if (!/^\\d\\d:\\d\\d/.test(n.data) || n.parentElement.closest('.klar-time-grid__now-label, .klar-sr-only')) continue;
            const range = document.createRange(); range.selectNodeContents(n); const r = range.getBoundingClientRect();
            if (r.right < now.left || r.left > now.right || r.bottom < 0 || r.top > innerHeight || !r.height) continue;
            const ink = { top: r.top + r.height * 0.22, bottom: r.bottom - r.height * 0.22 };
            const cover = [...document.querySelectorAll('.klar-time-grid__now-cover')].some(c => { const k = c.getBoundingClientRect(); return k.height > 1 && k.top <= ink.top + 1 && k.bottom >= ink.bottom - 1; });
            if (ink.top < now.bottom && ink.bottom > now.top && !cover) bad.push(n.data);
            if (!(ink.top < now.bottom + 1 && ink.bottom > now.top - 1) && cover) shown.push(n.data);
          }
          return { bad, hiddenForNothing: shown };
        })()`);
        if (seen.bad.length || seen.hiddenForNothing.length) failed.push(`${query} at ${width}, minute ${minutes}: ${JSON.stringify(seen)}`);
        if (minutes === 602 || minutes === 630) await shot(`${query}-${width}-${minutes}`);
      }
    }
    assert.deepEqual(failed, []);
  });

  await t.test('a refused move is taken back in the words of the grid', async () => {
    await go('grid', 1280, 800);
    const said = () => b.evaluate(`[...document.querySelectorAll('.klar-time-grid [aria-live], .klar-time-grid [role="status"], .klar-time-grid [role="alert"]')].map(e => e.textContent).join(' ')`);
    await b.evaluate(`[...document.querySelectorAll('.klar-time-grid *')].filter(e => e.tabIndex >= 0 && e.textContent.includes('Review')).at(-1).focus()`);
    for (const key of [' ', 'ArrowDown', 'ArrowDown', 'Enter']) { await b.key(key); await wait(120); }
    assert.match(await said(), /Moved to/);
    await press('withdraw');
    await wait(120);
    assert.match(await said(), /Move cancelled/);
    assert.doesNotMatch(await said(), /Moved to/);
  });

  await t.test('a dialog dims a short page evenly', async () => {
    for (const [width, height] of [[1280, 800], [390, 844]]) for (const scheme of ['light', 'dark']) {
      await b.send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: scheme }] });
      await go('shade', width, height);
      await press('ask');
      await b.wait(`!!document.querySelector('[role="dialog"]')`, 'the dialog');
      await wait(600);
      const png = await picture();
      if (process.env.KLAR_SHOTS) fs.writeFileSync(path.join(process.env.KLAR_SHOTS, `lr-shade-${width}-${scheme}.png`), png);
      // the left edge, but not beside the dialog, where its shadow is
      const at = pixels(png), colors = new Set(), dialog = await box('[role="dialog"]');
      for (let y = 2; y < height; y += 10) if (y < dialog.top - 90 || y > dialog.bottom + 90) colors.add(at(4, y));
      // and the strip kept free for the scrollbar, 10px at the right (a rounding of one apart is the same)
      const near = (one, other) => one.split(',').every((n, i) => Math.abs(n - other.split(',')[i]) <= 1);
      for (const y of [10, height - 10]) assert.ok(near(at(width - 4, y), at(4, y)), `${width}, ${scheme}: the strip at ${y} is ${at(width - 4, y)}, the page ${at(4, y)}`);
      assert.equal(colors.size, 1, `${width}, ${scheme}: the left edge has the colors ${[...colors].join(' | ')}`);
    }
    await b.send('Emulation.setEmulatedMedia', { features: [] });
  });

  await t.test('a Splitter leaves no empty id behind', async () => {
    await go('splitter', 1280, 800);
    await press('leave');
    await b.wait(`document.body.textContent.includes('middle')`, 'the other content');
    assert.equal(await b.evaluate(`document.querySelectorAll('[id=""]').length`), 0);
  });
});
