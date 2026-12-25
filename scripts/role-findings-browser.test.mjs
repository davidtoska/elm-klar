// What the role test of the ten example applications found, in a real browser: one small page
// for each, compiled here against src/ (the Elm source is below; the address chooses the page).
//   comment   a toast in a low window leaves the button of the comment being written free, and the
//             field with it; one press on its Undo or its close button is enough (form: the same)
//   grid      the all-day row and the label of now stay while a TimeGrid scrolls, the focus goes
//             clear of them, and focusEvent for an event that is gone leaves the scroll alone
//   rows      a new form row focuses its first field that is drawn
//   upload    a refused file does not hold back the good files chosen with it
//   escape    Escape closes a drawer again soon after a button in it was disabled by its press
//   words     a long word breaks on a phone, and g and p are whole in small boxes
//   tables    the names of a budget and a permission matrix can be read on a phone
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
import File
import Html exposing (Html)
import Html.Attributes as Attr
import Klar
import Klar.AppShell as AppShell
import Klar.Budget as Budget
import Klar.Button as Button
import Klar.Card as Card
import Klar.CommentThread as CommentThread
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.Drawer as Drawer
import Klar.FilterBar as FilterBar
import Klar.Form as Form
import Klar.Form.Spec as Spec
import Klar.Ids as Ids
import Klar.Layout as Layout
import Klar.Locale as Locale
import Klar.Money as Money
import Klar.Overlay as Overlay
import Klar.PermissionMatrix as PermissionMatrix
import Klar.Remote as Remote
import Klar.Rule as Rule
import Klar.Settings as Settings exposing (Settings)
import Klar.Text as Text
import Klar.TextInput as TextInput
import Klar.Theme as Theme
import Klar.TimeGrid as TimeGrid
import Klar.Toast as Toast
import Klar.UploadQueue as UploadQueue
import Time


type alias Model =
    { page : String
    , thread : CommentThread.State
    , toasts : Toast.State Msg
    , grid : TimeGrid.State
    , confirm : ConfirmDialog.State
    , drawer : Drawer.State
    , form : Form.State ()
    , picker : UploadQueue.State
    , added : List String
    , access : PermissionMatrix.State
    , filters : FilterBar.State
    , budget : Budget.State
    , read : Bool
    , undone : Int
    }


type Msg
    = ThreadMsg CommentThread.Msg
    | ToastMsg Toast.Msg
    | GridMsg TimeGrid.Msg
    | ConfirmMsg ConfirmDialog.Msg
    | DrawerMsg Drawer.Msg
    | FormMsg Form.Msg
    | PickerMsg UploadQueue.Msg
    | AccessMsg PermissionMatrix.Msg
    | FilterMsg FilterBar.Msg
    | BudgetMsg Budget.Msg
    | Added (List File.File)
    | PushToast
    | Undo
    | Ask
    | OpenDrawer
    | Read
    | FocusEvent String
    | Moved
    | NoOp


type alias Site =
    { id : Form.Field String, street : Form.Field String }


type alias Fields =
    { sites : Form.Field (Form.Rows Site) }


sites : Form.Form () Fields (List ( Maybe String, String ))
sites =
    Spec.define "customer" Fields identity
        |> Spec.with
            (Spec.rows { label = "Sites", item = \_ -> "Site" }
                (Spec.define "site" Site Tuple.pair
                    |> Spec.with (Spec.text "Id")
                    |> Spec.with (Spec.text "Street" |> Spec.required)
                    |> Spec.build
                )
            )
        |> Spec.build


monday : Date.Date
monday =
    Date.fromParts 2027 3 1 |> Maybe.withDefault (Date.fromEpochDay 0)


settings : Settings
settings =
    Settings.default
        |> Settings.withNow (Time.millisToPosix 1803897000000)
        |> Settings.withDensity Theme.Compact
        |> Settings.withMode Theme.System


main : Program String Model Msg
main =
    Browser.element
        { init =
            \query ->
                ( { page = query
                  , thread = CommentThread.init "notes"
                  , toasts = Toast.init "toasts"
                  , grid = TimeGrid.init "grid" |> TimeGrid.showDate monday
                  , confirm = ConfirmDialog.init "question"
                  , drawer = Drawer.init "drawer"
                  , form = Form.init sites
                  , picker = UploadQueue.init "files"
                  , added = []
                  , access = PermissionMatrix.init "matrix"
                  , filters = FilterBar.init "filters" |> FilterBar.setRule (Rule.is "queue" "Aging jobs")
                  , budget =
                        Budget.init "budget" Money.nok
                            |> Budget.setColumns
                                (Budget.textColumn "account" "Account"
                                    :: List.map (\q -> Budget.numberColumn q (String.toUpper q)) [ "q1", "q2", "q3", "q4" ]
                                )
                            |> Budget.setRows [ Budget.row [ ( "account", "Travel and training" ), ( "q1", "1" ), ( "q4", "4" ) ] ]
                  , read = False
                  , undone = 0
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
        ThreadMsg inner ->
            CommentThread.update inner model.thread |> Tuple.mapBoth (\s -> { model | thread = s }) (Cmd.map ThreadMsg)

        ToastMsg inner ->
            Toast.update inner model.toasts |> Tuple.mapBoth (\s -> { model | toasts = s }) (Cmd.map ToastMsg)

        GridMsg inner ->
            TimeGrid.update inner model.grid |> Tuple.mapBoth (\s -> { model | grid = s }) (Cmd.map GridMsg)

        ConfirmMsg inner ->
            ConfirmDialog.update inner model.confirm |> Tuple.mapBoth (\s -> { model | confirm = s }) (Cmd.map ConfirmMsg)

        DrawerMsg inner ->
            Drawer.update inner model.drawer |> Tuple.mapBoth (\s -> { model | drawer = s }) (Cmd.map DrawerMsg)

        FormMsg inner ->
            Form.update sites inner model.form |> Tuple.mapBoth (\s -> { model | form = s }) (Cmd.map FormMsg)

        PickerMsg inner ->
            UploadQueue.update inner model.picker |> Tuple.mapBoth (\s -> { model | picker = s }) (Cmd.map PickerMsg)

        AccessMsg inner ->
            PermissionMatrix.update inner model.access |> Tuple.mapBoth (\s -> { model | access = s }) (Cmd.map AccessMsg)

        FilterMsg inner ->
            FilterBar.update inner model.filters |> Tuple.mapBoth (\s -> { model | filters = s }) (Cmd.map FilterMsg)

        BudgetMsg inner ->
            Budget.update inner model.budget |> Tuple.mapBoth (\s -> { model | budget = s }) (Cmd.map BudgetMsg)

        Added files ->
            ( { model | added = model.added ++ List.map File.name files, picker = UploadQueue.clear model.picker }, Cmd.none )

        PushToast ->
            Toast.push
                ([ Toast.sticky, Toast.title "Note posted", Toast.message "Your team can read it now." ]
                    ++ (if String.contains "undo" model.page then [ Toast.action "Undo" Undo ] else [])
                )
                model.toasts
                |> Tuple.mapBoth (\s -> { model | toasts = s }) (Cmd.map ToastMsg)

        Undo ->
            ( { model | undone = model.undone + 1 }, Cmd.none )

        Ask ->
            ConfirmDialog.open (if String.contains "trail" model.page then "" else "ask") model.confirm |> Tuple.mapBoth (\s -> { model | confirm = s }) (Cmd.map ConfirmMsg)

        OpenDrawer ->
            Drawer.open "open" model.drawer |> Tuple.mapBoth (\s -> { model | drawer = s }) (Cmd.map DrawerMsg)

        Read ->
            ( { model | read = True }, Cmd.none )

        FocusEvent id ->
            ( model, Cmd.map GridMsg (TimeGrid.focusEvent Ids.string id model.grid) )

        Moved ->
            ConfirmDialog.close model.confirm
                |> Tuple.mapBoth (\s -> { model | confirm = s })
                    (\cmd -> Cmd.batch [ Cmd.map ConfirmMsg cmd, Cmd.map GridMsg (TimeGrid.focusEvent Ids.string "gone" model.grid) ])

        NoOp ->
            ( model, Cmd.none )


view : Model -> Html Msg
view model =
    Html.div []
        [ Klar.stylesheetFor settings
        , if String.contains "words" model.page then
            AppShell.view
                [ AppShell.settings settings
                , AppShell.brand (Html.strong [] [ Html.text "Shell" ])
                , AppShell.userName "Ingrid Solberg"
                , AppShell.userRole "Agent, group"
                ]
                (page model)

          else
            Overlay.host
                { attributes = []
                , page = page model
                , overlays =
                    [ ConfirmDialog.view ConfirmMsg [ ConfirmDialog.confirmLabel "Move", ConfirmDialog.onConfirm Moved ] model.confirm "Move the event?"
                    , Drawer.view DrawerMsg [] model.drawer "Notifications" [ Button.view [ Button.id "read", Button.disabled model.read, Button.onClick Read ] "Mark as read" ]
                    , Toast.view ToastMsg [] model.toasts
                    ]
                }
        ]


page : Model -> List (Html Msg)
page model =
    if String.contains "comment" model.page then
        [ Button.view [ Button.id "push", Button.onClick PushToast ] "Toast"
        , Html.div [ Attr.style "height" "900px" ] []
        , CommentThread.view ThreadMsg [ CommentThread.onSubmit (\_ -> NoOp) ] { label = "Notes", ids = Ids.string, comments = Remote.Loaded [] } model.thread
        , if String.contains "tail" model.page then
            Html.div [ Attr.style "height" "600px" ] []

          else
            Html.text ""
        , Html.output [ Attr.id "undone" ] [ Html.text (String.fromInt model.undone) ]
        ]

    else if String.contains "form" model.page then
        [ Button.view [ Button.id "push", Button.onClick PushToast ] "Toast"
        , Html.div [ Attr.style "height" "900px" ] []
        , Html.form (if String.contains "narrow" model.page then [ Attr.style "width" "320px" ] else [])
            [ TextInput.view [ TextInput.id "name", TextInput.label "Name", TextInput.onInput (\_ -> NoOp) ]
            , Button.view [ Button.id "send", Button.submit, Button.primary, Button.block ] "Send"
            ]
        , Html.output [ Attr.id "undone" ] [ Html.text (String.fromInt model.undone) ]
        ]

    else if String.contains "grid" model.page then
        [ Button.view [ Button.id "ask", Button.onClick Ask ] "Move"
        , Button.view [ Button.id "holiday", Button.onClick (FocusEvent "holiday") ] "Holiday"
        , Button.view [ Button.id "gone", Button.onClick (FocusEvent "gone") ] "Gone"
        , TimeGrid.view GridMsg
            [ TimeGrid.settings settings
            , TimeGrid.ariaLabel "Rooms"
            , TimeGrid.maxHeight 420
            , TimeGrid.resources Ids.string [ { id = "a", label = "Aspen" }, { id = "b", label = "Birch" }, { id = "c", label = "Cedar" } ]
            , TimeGrid.remote Ids.string
                (TimeGrid.visibleRange model.grid)
                (Remote.Loaded
                    (TimeGrid.event "early" { title = "Early", when = TimeGrid.Timed { start = Time.millisToPosix 1803889800000, end = Time.millisToPosix 1803891600000 } } [ TimeGrid.resource Ids.string "a" ]
                        :: List.map (\id -> TimeGrid.event id { title = "All day " ++ id, when = TimeGrid.AllDay { from = monday, to = monday } } [ TimeGrid.resource Ids.string "a" ])
                            ("holiday" :: (if String.contains "many" model.page then List.map String.fromInt (List.range 1 14) else []))
                    )
                )
            ]
            model.grid
        ]

    else if String.contains "rows" model.page then
        let
            fields =
                Form.fields sites

            v =
                Form.bind Locale.en FormMsg sites model.form
        in
        List.map (\row -> Form.textInput v row.street []) (Form.rowFields fields.sites model.form)
            ++ [ Form.addRow v fields.sites [] "Add site" ]

    else if String.contains "upload" model.page then
        [ UploadQueue.view PickerMsg
            (UploadQueue.accept [ "image/*" ] :: (if String.contains "now" model.page then [ UploadQueue.addImmediately ] else []))
            { label = "Photos", ids = Ids.string, uploads = [], onAdd = Added }
            model.picker
        , Html.output [ Attr.id "added" ] [ Html.text (String.join "," model.added) ]
        ]

    else if String.contains "escape" model.page then
        [ Button.view [ Button.id "open", Button.onClick OpenDrawer ] "Open" ]

    else if String.contains "words" model.page then
        [ Layout.stack []
            [ Card.view [ Card.title "Note" ] [ Text.paragraph (String.repeat 60 "w"), Text.muted (String.repeat 60 "m") ]
            , Layout.row [] [ Text.secondary (String.repeat 60 "s") ]
            , Layout.grid [ Layout.columns 1 ] [ Text.lead (String.repeat 60 "l") ]
            ]
        , FilterBar.view FilterMsg [ FilterBar.fields [ Rule.textField "queue" "Queue" identity ] ] model.filters
        ]

    else
        [ Budget.view BudgetMsg [ Budget.title "Budget" ] model.budget
        , PermissionMatrix.view AccessMsg
            []
            model.access
            (PermissionMatrix.matrix
                { roles = List.map (\name -> PermissionMatrix.role name name) [ "Employee", "Manager", "People partner", "Payroll", "Administrator", "Auditor", "Contractor", "Guest" ]
                , roleKey = identity
                , permissions =
                    [ PermissionMatrix.permission "phone" "See the team's private phone numbers and addresses"
                    , PermissionMatrix.permission "leave" "Approve leave"
                    ]
                , permissionKey = identity
                , cell = \_ _ -> PermissionMatrix.cell { own = Just PermissionMatrix.granted, inherited = Nothing }
                }
            )
        ]
`;

const page = `<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Findings</title></head><body><div id="app"></div>
<script src="main.js"></script><script>Elm.Main.init({ node: document.getElementById('app'), flags: location.search });</script></body></html>`;

// Compiles the fixture in a temporary directory whose elm.json reads the library from src/.
function build() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-findings-'));
  const website = JSON.parse(fs.readFileSync(path.join(root, 'website', 'elm.json'), 'utf8'));
  const elmJson = { ...website, 'source-directories': ['src', path.join(root, 'src')], 'test-dependencies': { direct: {}, indirect: {} } };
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

test('what the role test found', { timeout: 400000 }, async t => {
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
  const shot = async name => {
    if (!process.env.KLAR_SHOTS) return;
    for (const scheme of ['light', 'dark']) {
      await b.send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: scheme }] });
      await wait(400);
      const { data } = await b.send('Page.captureScreenshot', { format: 'png' });
      fs.writeFileSync(path.join(process.env.KLAR_SHOTS, `rf-${name}-${scheme}.png`), Buffer.from(data, 'base64'));
    }
    await b.send('Emulation.setEmulatedMedia', { features: [] });
  };
  // Is the middle of the element on top, and is it in the window?
  const onTop = selector => b.evaluate(`(() => { const e = document.querySelector(${JSON.stringify(selector)}), r = e.getBoundingClientRect();
    const hit = document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2); return !!hit && (e.contains(hit) || hit.contains(e)); })()`);

  await t.test('a toast leaves the button of the comment being written free', async () => {
    for (const [query, width, height] of [['comment', 764, 485], ['comment-tail', 764, 485], ['comment', 390, 844], ['comment', 1280, 720]]) {
      const name = `${query} at ${width}x${height}`;
      await go(query, width, height);
      await b.evaluate(`document.getElementById('push').click()`);
      await b.wait(`!!document.querySelector('.klar-toast')`, 'the toast');
      await b.evaluate(`document.getElementById('notes-draft').focus()`);
      await b.send('Input.insertText', { text: 'A note' });
      for (const block of ['end', 'center', 'start']) {
        await b.evaluate(`document.querySelector('.klar-comment-thread__footer').scrollIntoView({ block: ${JSON.stringify(block)} })`);
        await wait(250);
        const seen = await b.evaluate(`(() => { const r = document.querySelector('.klar-toast').getBoundingClientRect(), f = document.querySelector('.klar-comment-thread__footer').getBoundingClientRect();
          return { inView: r.top >= 0 && r.bottom <= innerHeight && r.left >= 0 && r.right <= innerWidth, clear: r.bottom <= f.top || r.top >= f.bottom, toast: [r.top, r.bottom], row: [f.top, f.bottom] }; })()`);
        assert.ok(seen.inView && seen.clear, `${name}, the row at the ${block}: ${JSON.stringify(seen)}`);
        assert.ok(await onTop('.klar-comment-thread__footer .klar-button--primary'), `${name}, ${block}: Post comment is on top`);
      }
      await b.evaluate(`document.querySelector('.klar-comment-thread__footer').scrollIntoView({ block: 'end' })`);
      await wait(200);
      await shot(`${query}-${width}`);
    }
  });

  const box = selector => b.evaluate(`(() => { const e = document.querySelector(${JSON.stringify(selector)}); if (!e) return null; const r = e.getBoundingClientRect(); return { top: r.top, bottom: r.bottom, left: r.left, right: r.right }; })()`);
  const mouse = (type, { left, right, top, bottom }) => b.send('Input.dispatchMouseEvent', { type, x: (left + right) / 2, y: (top + bottom) / 2, button: type === 'mouseMoved' ? 'none' : 'left', buttons: type === 'mousePressed' ? 1 : 0, clickCount: type === 'mouseMoved' ? 0 : 1 });
  const apart = (one, other) => one.bottom <= other.top || one.top >= other.bottom || one.right <= other.left || one.left >= other.right;
  const written = { comment: '#notes-draft', form: '#name' };
  const withToast = async (query, width, height, focus) => {
    await go(query, width, height);
    await b.evaluate(`document.getElementById('push').click()`);
    await b.wait(`!!document.querySelector('.klar-toast')`, 'the toast');
    await b.evaluate(`document.querySelector('${focus}').focus()`);
    await b.evaluate('scrollTo(0, 99999)');
    await wait(300);
  };

  await t.test('one press on a button of a toast is enough while something is being written', async () => {
    const failed = [];
    for (const [query, width, height] of [['comment-undo', 390, 844], ['comment-undo', 764, 485], ['comment-undo', 1280, 720], ['form-undo', 390, 844], ['form-undo', 1280, 720]]) {
      for (const focus of [written[query.split('-')[0]], ...(query === 'form-undo' ? ['#send'] : [])]) for (const button of ['#toasts-1-action', '#toasts-1-close']) {
        await withToast(query, width, height, focus);
        const before = await box(button);
        await mouse('mouseMoved', before);
        await wait(60);
        await mouse('mousePressed', before);
        await wait(90);
        const during = await box(button);
        await mouse('mouseReleased', before);
        await wait(250);
        const after = { gone: !(await box('.klar-toast')), undone: await b.evaluate(`document.getElementById('undone').textContent`), focus: await b.evaluate(`document.activeElement.matches('${focus}')`) };
        if (Math.abs(during.top - before.top) > 1 || !after.gone || !after.focus || after.undone !== (button.endsWith('action') ? '1' : '0')) failed.push(`${query} at ${width}x${height}, focus in ${focus}, ${button}: from ${before.top} to ${during.top} while pressed, ${JSON.stringify(after)}`);
      }
    }
    assert.deepEqual(failed, []);
  });

  await t.test('a toast lies neither on the field being written in nor on the button that sends it', async () => {
    const failed = [];
    for (const [query, width, height] of [['comment-undo', 390, 844], ['comment-undo', 764, 485], ['comment-undo', 1280, 720], ['form-undo', 390, 844], ['form-undo', 764, 485], ['form-undo', 1280, 720], ['form-undo-narrow', 1280, 720]]) {
      const kind = query.split('-')[0];
      await withToast(query, width, height, written[kind]);
      for (const up of [0, 150, 300]) {
        await b.evaluate(`scrollTo(0, document.documentElement.scrollHeight - innerHeight - ${up})`);
        await wait(250);
        const [toast, field, send] = [await box('.klar-toast'), await box(written[kind]), await box(kind === 'form' ? '#send' : '.klar-comment-thread__footer')];
        const inView = toast.top >= 0 && toast.bottom <= height && toast.left >= 0 && toast.right <= width;
        if (!inView || !apart(toast, field) || !apart(toast, send)) failed.push(`${query} at ${width}x${height}, ${up}px up: ${JSON.stringify({ toast, field, send })}`);
        if (query === 'form-undo-narrow' && toast.bottom < height - 40) failed.push(`${query}: there is room beside the form, so the toast stays in the corner: ${JSON.stringify(toast)}`);
      }
      await b.evaluate('scrollTo(0, 99999)');
      await wait(200);
      await shot(`writing-${query}-${width}`);
    }
    assert.deepEqual(failed, []);
  });

  const gridParts = () => b.evaluate(`(() => { const r = s => { const e = document.querySelector(s); if (!e) return null; const x = e.getBoundingClientRect(); return { top: x.top, bottom: x.bottom, left: x.left, right: x.right }; };
    const body = document.getElementById('grid-body');
    return { scrollTop: body.scrollTop, scrollLeft: body.scrollLeft, body: r('#grid-body'), head: r('#grid-head'), row: r('.klar-time-grid__row--all-day'), holiday: r('#grid-event-holiday'), label: r('.klar-time-grid__now-label'), hours: r('#grid-time-600 [role=rowheader]'), focus: document.activeElement.id }; })()`);
  const scrollGrid = async (left, top) => { await b.evaluate(`document.getElementById('grid-body').scrollTo(${left}, ${top})`); await wait(200); };

  await t.test('the all-day row and the label of now stay while the grid scrolls', async () => {
    for (const width of [1280, 390]) {
      await go('grid', width, 844);
      await scrollGrid(30, 360);
      const seen = await gridParts();
      assert.ok(seen.scrollTop > 300 && seen.scrollLeft > 20, 'scrolled: ' + JSON.stringify(seen));
      assert.ok(Math.abs(seen.row.top - seen.head.bottom) < 1.5, 'the row stands under the header: ' + JSON.stringify(seen));
      assert.ok(seen.holiday.top >= seen.row.top - 1 && seen.holiday.bottom <= seen.row.bottom + 1, 'with its events in it: ' + JSON.stringify(seen));
      assert.ok(Math.abs(seen.label.left - seen.hours.left) < 1.5 && Math.abs(seen.label.right - seen.hours.right) < 1.5, 'the label of now stands over the hours: ' + JSON.stringify(seen));
      await shot(`grid-${width}`);
      // right under the row the pointer meets a slot, not the row
      const under = await b.evaluate(`document.elementFromPoint(${seen.hours.right} + 40, ${seen.row.bottom} + 6).closest('[role=gridcell], .klar-time-grid__event, .klar-time-grid__column')?.className`);
      assert.ok(under && !/all-day/.test(under), 'under the row: ' + under);
      // up with the arrows: the slot is never under the row
      await b.evaluate(`document.querySelector('#grid-grid [role=gridcell][data-column="0"][data-minute="600"]').focus()`);
      await b.wait(`document.activeElement.tabIndex === 0`, 'the slot to be the Tab stop, which takes the keys');
      for (let minute = 570; minute >= 360; minute -= 30) {
        await b.key('ArrowUp');
        await b.wait(`document.activeElement.id.endsWith('-${minute}')`, `the focus on minute ${minute}`);
      }
      await b.wait(`document.activeElement.getBoundingClientRect().top >= document.querySelector('.klar-time-grid__row--all-day').getBoundingClientRect().bottom - 1`, 'the focused slot clear of the row');
      const up = await b.evaluate(`(() => { const c = document.activeElement.getBoundingClientRect(), r = document.querySelector('.klar-time-grid__row--all-day').getBoundingClientRect(); return { id: document.activeElement.id, cell: c.top, row: r.bottom }; })()`);
      assert.ok(/-360$/.test(up.id) && up.cell >= up.row - 1, 'the focused slot is clear of the row: ' + JSON.stringify(up));
      // the focus on an all-day event does not scroll the hours
      await wait(300);
      await scrollGrid(0, 400);
      await b.evaluate(`document.getElementById('holiday').click()`);
      await b.wait(`document.activeElement.id === 'grid-event-holiday'`, 'the focus on the holiday');
      await wait(200);
      assert.ok(Math.abs((await gridParts()).scrollTop - 400) < 2, 'the hours stay');
    }
  });

  await t.test('all lanes of the all-day row shown: the row scrolls with the hours, and can be read to its end', async () => {
    await go('grid-many', 1280, 844);
    const closed = await gridParts();
    assert.ok(closed.row.bottom - closed.row.top < 160, 'closed it is low');
    await b.click('.klar-time-grid__all-day-toggle');
    await scrollGrid(0, 500);
    const open = await gridParts();
    assert.ok(open.row.bottom - open.row.top > 250 && open.row.top < open.head.bottom - 100, 'open it scrolls away: ' + JSON.stringify(open));
    await shot('grid-many');
  });

  await t.test('focusEvent for an event that is gone leaves the hours where they are', async () => {
    await go('grid', 1280, 844);
    await scrollGrid(0, 362);
    await b.evaluate(`document.getElementById('gone').click()`);
    await b.wait(`document.activeElement.id === 'grid'`, 'the focus on the grid');
    await wait(300);
    assert.ok(Math.abs((await gridParts()).scrollTop - 362) < 2, 'without a dialog');
    await b.click('#ask');
    await b.wait(`document.getElementById('question')?.contains(document.activeElement)`, 'the question');
    await b.click('#question-confirm');
    await b.wait(`document.activeElement.id === 'grid'`, 'the focus on the grid');
    await wait(400);
    assert.ok(Math.abs((await gridParts()).scrollTop - 362) < 2, 'in the update that closes a question: ' + JSON.stringify(await gridParts()));
    // the question came up over a slot at 00:00 that has scrolled out of sight (a drag)
    await go('grid-trail', 1280, 844);
    await b.evaluate(`document.querySelector('#grid-grid [role=gridcell][data-column="0"][data-minute="0"]').focus()`);
    await wait(200);
    await scrollGrid(0, 362);
    await b.evaluate(`document.getElementById('ask').click()`);
    await b.wait(`document.getElementById('question')?.contains(document.activeElement)`, 'the question');
    await b.click('#question-confirm');
    await b.wait(`!document.getElementById('question')`, 'the question closed');
    await wait(600);
    const after = await gridParts();
    assert.ok(Math.abs(after.scrollTop - 362) < 2 && after.focus === 'grid', 'over a slot out of sight: ' + JSON.stringify(after));
  });

  await t.test('a new form row focuses its first field that is drawn', async () => {
    await go('rows', 800, 600);
    await b.click('#customer-sites');
    await b.wait(`document.activeElement.tagName === 'INPUT'`, 'the focus in the new row');
    assert.match(await b.evaluate('document.activeElement.id'), /street$/);
  });

  await t.test('a refused file does not hold back the good ones', async () => {
    const files = [['photo.png', 'x'], ['other.png', 'y'], ['notes.exe', 'z']].map(([name, text]) => { const file = path.join(dir, name); fs.writeFileSync(file, text); return file; });
    for (const query of ['upload', 'upload-now']) {
      await go(query, 800, 700);
      await b.setFileInputFiles('input[type=file]', files);
      await wait(400);
      if (query === 'upload') await b.click('button', 'Add files to queue');
      await b.wait(`document.getElementById('added').textContent === 'photo.png,other.png'`, `${query}: the two photos are added once`);
      await wait(300);
      assert.equal(await b.evaluate(`document.getElementById('added').textContent`), 'photo.png,other.png');
      if (query === 'upload-now') assert.match(await b.evaluate('document.body.innerText'), /notes\.exe/, 'and the refused one is shown');
      await shot(query);
    }
  });

  await t.test('Escape reaches a drawer again soon after its focused button was disabled', async () => {
    const times = [];
    for (let i = 0; i < 5; i++) {
      await go('escape', 1024, 700);
      await b.click('#open');
      await b.wait(`document.getElementById('drawer')?.contains(document.activeElement)`, 'the drawer');
      await wait(300);
      times.push(await b.evaluate(`new Promise(done => { const e = document.getElementById('read'); e.focus(); e.click(); const from = performance.now();
        let lost = false; const look = () => { const inside = document.getElementById('drawer').contains(document.activeElement); if (!inside) lost = true; if (lost && inside) done(performance.now() - from); else if (performance.now() - from > 3000) done(3000); else requestAnimationFrame(look); }; look(); })`));
      await b.key('Escape');
      await b.wait(`!document.getElementById('drawer')?.contains(document.activeElement)`, 'Escape closed it');
    }
    times.sort((x, y) => x - y);
    console.log('# back in the drawer after ms: ' + times.map(Math.round).join(', '));
    assert.ok(times[0] < 100, 'the focus came back within a tenth of a second: ' + times.map(Math.round));
  });

  await t.test('a long word breaks on a phone, and small boxes cut no letters', async () => {
    await go('words', 390, 844);
    const wide = await b.evaluate(`({ page: document.scrollingElement.scrollWidth, window: innerWidth, content: [...document.querySelectorAll('main, .klar-app-shell__content')].map(e => e.scrollWidth - e.clientWidth), out: [...document.querySelectorAll('p, span')].filter(e => e.textContent.length === 60 && e.getBoundingClientRect().right > innerWidth + 1).map(e => e.className) })`);
    assert.deepEqual({ ...wide, content: Math.max(0, ...wide.content) }, { page: wide.window, window: wide.window, content: 0, out: [] });
    await shot('words-390');
    await go('words', 1280, 800);
    const cut = await b.evaluate(`['.klar-app-shell__user-name', '.klar-app-shell__user-role', '.klar-filterbar__chip-value'].map(s => { const e = document.querySelector(s); return [s, e.scrollHeight - e.clientHeight]; })`);
    assert.deepEqual(cut.filter(([, over]) => over > 0), []);
    await shot('words-1280');
  });

  await t.test('the line of a budget under the pointer is tinted from its name to its result', async () => {
    try {
      for (const scheme of ['light', 'dark']) {
        await b.send('Emulation.setEmulatedMedia', { features: [{ name: 'prefers-color-scheme', value: scheme }] });
        await go('tables', 1280, 844);
        const colors = () => b.evaluate(`[...document.querySelectorAll('.klar-budget__line:first-child > .klar-budget__cell')].slice(0, 2).map(e => getComputedStyle(e).backgroundColor)`);
        const [plain] = await colors();
        await mouse('mouseMoved', await box('.klar-budget__line:first-child > .klar-budget__cell:nth-child(2)'));
        await wait(200);
        const [name, amount] = await colors();
        assert.equal(name, amount, scheme);
        assert.notEqual(name, plain, scheme);
      }
    } finally {
      await b.send('Emulation.setEmulatedMedia', { features: [] });
    }
  });

  await t.test('the names of a budget and of a permission matrix can be read', async () => {
    for (const width of [390, 1280]) {
      await go('tables', width, 844);
      const budget = await b.evaluate(`(() => { const s = document.querySelector('.klar-budget__scroll'); s.scrollLeft = 250; const v = s.getBoundingClientRect(), n = s.querySelector('.klar-budget__line .klar-budget__cell').getBoundingClientRect(), a = s.querySelector('.klar-budget__line .klar-budget__result').getBoundingClientRect(); return { start: n.left - v.left, room: Math.min(a.left, v.right) - n.right }; })()`);
      assert.ok(budget.start > -2, `at ${width} the name stays: ${JSON.stringify(budget)}`);
      assert.ok(budget.room > 100, `at ${width} with room for a column beside it: ${JSON.stringify(budget)}`);
      const names = await b.evaluate(`[...document.querySelectorAll('.klar-permissions__th--permission .klar-permissions__name')].map(e => [e.textContent, e.scrollWidth - e.clientWidth, e.parentElement.scrollHeight - e.parentElement.clientHeight])`);
      assert.equal(names.length, 2);
      assert.deepEqual(names.filter(([, x, y]) => x > 0 || y > 0), [], `at ${width}`);
      await shot(`tables-${width}`);
    }
  });
});
