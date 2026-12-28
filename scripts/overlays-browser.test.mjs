// What a dialog does to the page around it, in a fixture compiled here (the Elm source is
// below) against src/. The address says what the fixture does (`kind`, `to`, `order`, ...).
//   1. Focus after a close: back to the opener (or to klar-page-start when that is gone),
//      but never away from an element that the same update sent it to. Modal, Drawer,
//      ConfirmDialog, a ConfirmDialog over a Modal, and Popover; both orders of the batch.
//   2. Toasts never lie on the open dialog, in browsers with and without CSS anchor
//      positioning, whether they or the dialog came first; and the dialog does not move when
//      they go away.
//   3. The page does not move when a dialog opens: an AppShell and a page that scrolls.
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
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.ConfirmDialog as ConfirmDialog
import Klar.Date as Date
import Klar.Drawer as Drawer
import Klar.Form.Layout as FormLayout
import Klar.Ids as Ids
import Klar.Modal as Modal
import Klar.Overlay as Overlay
import Klar.Popover as Popover
import Klar.Remote as Remote
import Klar.TextInput as TextInput
import Klar.TimeGrid as TimeGrid
import Klar.Toast as Toast
import Time


type alias Model =
    { query : String
    , modal : Modal.State
    , drawer : Drawer.State
    , confirm : ConfirmDialog.State
    , popover : Popover.State
    , toasts : Toast.State Msg
    , grid : TimeGrid.State
    , finished : Bool
    , presses : Int
    }


type Msg
    = ModalMsg Modal.Msg
    | DrawerMsg Drawer.Msg
    | ConfirmMsg ConfirmDialog.Msg
    | PopoverMsg Popover.Msg
    | ToastMsg Toast.Msg
    | GridMsg TimeGrid.Msg
    | Open
    | Ask
    | Finish
    | PushToast
    | Pressed
    | NoOp


main : Program String Model Msg
main =
    Browser.element { init = init, update = update, view = view, subscriptions = \_ -> Sub.none }


init : String -> ( Model, Cmd Msg )
init query =
    ( { query = query
      , modal = Modal.init "fixture-dialog"
      , drawer = Drawer.init "fixture-drawer"
      , confirm =
            if String.contains "reason" query then
                ConfirmDialog.init "fixture-question" |> ConfirmDialog.setInitialFocus [ "reason" ]

            else
                ConfirmDialog.init "fixture-question"
      , popover = Popover.init "fixture-popover"
      , toasts = Toast.init "fixture-toasts"
      , grid = TimeGrid.init "fixture-grid" |> TimeGrid.setSpan TimeGrid.day |> TimeGrid.showDate day
      , finished = False
      , presses = 0
      }
    , Cmd.none
    )


day : Date.Date
day =
    Date.fromParts 2026 3 4 |> Maybe.withDefault (Date.fromPosix Time.utc (Time.millisToPosix 0))


is : String -> Model -> Bool
is part model =
    String.contains part model.query


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        ModalMsg inner ->
            Modal.update inner model.modal |> Tuple.mapBoth (\s -> { model | modal = s }) (Cmd.map ModalMsg)

        DrawerMsg inner ->
            Drawer.update inner model.drawer |> Tuple.mapBoth (\s -> { model | drawer = s }) (Cmd.map DrawerMsg)

        ConfirmMsg inner ->
            ConfirmDialog.update inner model.confirm |> Tuple.mapBoth (\s -> { model | confirm = s }) (Cmd.map ConfirmMsg)

        PopoverMsg inner ->
            Popover.update inner model.popover |> Tuple.mapBoth (\s -> { model | popover = s }) (Cmd.map PopoverMsg)

        ToastMsg inner ->
            Toast.update inner model.toasts |> Tuple.mapBoth (\s -> { model | toasts = s }) (Cmd.map ToastMsg)

        GridMsg inner ->
            TimeGrid.update inner model.grid |> Tuple.mapBoth (\s -> { model | grid = s }) (Cmd.map GridMsg)

        Open ->
            if is "kind=drawer" model then
                Drawer.open "opener" model.drawer |> Tuple.mapBoth (\s -> { model | drawer = s }) (Cmd.map DrawerMsg)

            else if is "kind=confirm" model then
                ConfirmDialog.open "opener" model.confirm |> Tuple.mapBoth (\s -> { model | confirm = s }) (Cmd.map ConfirmMsg)

            else
                Modal.open "opener" model.modal |> Tuple.mapBoth (\s -> { model | modal = s }) (Cmd.map ModalMsg)

        Ask ->
            ConfirmDialog.open "ask" model.confirm |> Tuple.mapBoth (\s -> { model | confirm = s }) (Cmd.map ConfirmMsg)

        Finish ->
            finish model

        PushToast ->
            Toast.push
                [ Toast.sticky
                , Toast.title "Order 1042 is saved"
                , Toast.message "The warehouse has been told about the change."
                ]
                model.toasts
                |> Tuple.mapBoth (\s -> { model | toasts = s }) (Cmd.map ToastMsg)

        Pressed ->
            ( { model | presses = model.presses + 1 }, Cmd.none )

        NoOp ->
            ( model, Cmd.none )


{-| Closes whatever is open and, in the same update, sends focus elsewhere.
-}
finish : Model -> ( Model, Cmd Msg )
finish model =
    let
        ( modal, modalCmd ) =
            Modal.close model.modal

        ( confirm, confirmCmd ) =
            ConfirmDialog.close model.confirm

        ( popover, popoverCmd ) =
            Popover.close model.popover

        ( drawer, drawerCmd ) =
            if is "kind=swap" model then
                Drawer.open "" model.drawer

            else
                Drawer.close model.drawer

        closing =
            [ Cmd.map ModalMsg modalCmd, Cmd.map ConfirmMsg confirmCmd, Cmd.map PopoverMsg popoverCmd, Cmd.map DrawerMsg drawerCmd ]

        elsewhere =
            if is "to=grid" model then
                Cmd.map GridMsg (TimeGrid.focusEvent Ids.string "stocktake" model.grid)

            else if is "to=target" model then
                Klar.focus "target" NoOp

            else
                Cmd.none
    in
    ( { model | modal = modal, confirm = confirm, popover = popover, drawer = drawer, finished = True }
    , Cmd.batch
        (if is "order=first" model then
            elsewhere :: closing

         else
            closing ++ [ elsewhere ]
        )
    )


view : Model -> Html Msg
view model =
    Html.div [ Attr.attribute "data-presses" (String.fromInt model.presses), Attr.id "root" ]
        [ Klar.stylesheet
        , if is "page=shell" model then
            AppShell.view
                [ AppShell.brand (Html.strong [] [ Html.text "Shell" ])
                , AppShell.actions [ Button.view [ Button.id "edge" ] "Edge" ]
                , AppShell.overlays (overlays model)
                ]
                (page model)

          else if is "page=framed" model then
            Html.div []
                [ AppShell.view [ AppShell.height 400, AppShell.overlays (overlays model) ] (page model)
                , Html.div [ Attr.style "height" "2000px" ] []
                ]

          else
            Overlay.host { attributes = [], page = page model, overlays = overlays model }
        ]


page : Model -> List (Html Msg)
page model =
    [ if model.finished && is "gone" model then
        Html.text ""

      else
        Button.view [ Button.id "opener", Button.onClick Open ] "Open"
    , Button.view [ Button.id "target" ] "Target"
    , Button.view [ Button.id "push", Button.onClick PushToast ] "Toast"
    , if model.finished && is "gone" model then
        Html.text ""

      else
        Popover.view PopoverMsg [] model.popover "Panel" [ Button.view [ Button.id "popover-finish", Button.onClick Finish ] "Apply" ]
    , Html.p [ Attr.style "text-align" "right" ] [ Html.span [ Attr.id "right" ] [ Html.text "right" ] ]
    , if is "to=grid" model then
        TimeGrid.view GridMsg
            [ TimeGrid.ariaLabel "Bookings"
            , TimeGrid.remote Ids.string
                (TimeGrid.visibleRange model.grid)
                (Remote.Loaded [ TimeGrid.event "stocktake" { title = "Stocktake", when = TimeGrid.AllDay { from = day, to = day } } [] ])
            ]
            model.grid

      else
        Html.text ""
    , if is "page=long" model then
        Html.div [ Attr.style "height" "2000px" ] []

      else
        Html.text ""
    ]


overlays : Model -> List (Overlay.Overlay Msg)
overlays model =
    [ Modal.view ModalMsg
        [ if is "size=sm" model then
            Modal.small

          else if is "size=lg" model then
            Modal.large

          else
            Modal.medium
        , Modal.footer
            (if is "actions=body" model then
                []

             else
                [ Button.view [ Button.id "ask", Button.onClick Ask ] "Ask"
                , Button.view [ Button.id "finish", Button.primary, Button.onClick Finish ] "Save"
                ]
            )
        ]
        model.modal
        "Edit order"
        (TextInput.view [ TextInput.id "first", TextInput.label "Customer", TextInput.onInput (\_ -> Pressed) ]
            :: List.map (\n -> Html.p [] [ Html.text ("Line " ++ String.fromInt n) ])
                (List.range 1
                    (if is "tall" model then
                        60

                     else if is "single" model then
                        0

                     else
                        1
                    )
                )
            ++ bodyActions model
        )
    , Drawer.view DrawerMsg
        [ Drawer.footer
            (if is "actions=body" model then
                []

             else
                [ Button.view [ Button.id "drawer-finish", Button.onClick Finish ] "Save" ]
            )
        ]
        model.drawer
        "Order"
        (if is "tall" model then
            List.map (\n -> Html.p [] [ Html.text ("Line " ++ String.fromInt n) ]) (List.range 1 60) ++ bodyActions model

         else
            Html.text "The order" :: bodyActions model
        )
    , ConfirmDialog.view ConfirmMsg
        [ ConfirmDialog.confirmLabel "Delete", ConfirmDialog.onConfirm Finish, ConfirmDialog.message "It cannot be undone.", ConfirmDialog.body [ TextInput.view [ TextInput.id "reason", TextInput.label "Reason", TextInput.onInput (\_ -> Pressed) ] ] ]
        model.confirm
        "Delete the order?"
    , Toast.view ToastMsg [] model.toasts
    ]


{-| The form's own row of actions at the end of the body, for a dialog with no footer.
-}
bodyActions : Model -> List (Html Msg)
bodyActions model =
    if is "actions=body" model then
        [ FormLayout.actions
            [ Button.view [ Button.id "body-cancel" ] "Cancel"
            , Button.view [ Button.id "body-save", Button.primary, Button.onClick Finish ] "Save"
            ]
        ]

    else
        []
`;

const page = `<!DOCTYPE html><html lang="en"><head><meta charset="utf-8"><title>Overlays</title></head><body><div id="app"></div>
<script>window.log = []; addEventListener('focusin', e => log.push(e.target.id || e.target.className || e.target.tagName));</script><script src="main.js"></script>
<script>Elm.Main.init({ node: document.getElementById('app'), flags: location.search });</script></body></html>`;

// Compiles the fixture in a temporary directory whose elm.json reads the library from src/.
function build() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-overlays-'));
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
    const file = new URL(request.url, 'http://localhost').pathname === '/main.js' ? 'main.js' : 'index.html';
    response.writeHead(200, { 'Content-Type': `text/${file.endsWith('.js') ? 'javascript' : 'html'}; charset=utf-8`, 'Cache-Control': 'no-store' });
    response.end(fs.readFileSync(path.join(dir, file)));
  });
  return new Promise(resolve => server.listen(0, '127.0.0.1', () => resolve(server)));
}

const wait = ms => new Promise(resolve => setTimeout(resolve, ms));

test('a dialog and the page around it', { timeout: 600000 }, async t => {
  const dir = build();
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const server = await serve(dir);
  t.after(() => new Promise(resolve => { server.close(resolve); server.closeAllConnections(); }));
  const b = await browser({ waitMs: 20000, commandMs: 30000 });
  t.after(() => b.close());

  const go = async query => {
    await b.navigate(`http://127.0.0.1:${server.address().port}/?${query}`);
    await b.wait(`!!document.getElementById('opener')`, 'the fixture');
    await wait(60);
  };
  const press = async (id, opens) => {
    await b.click('#' + id);
    if (opens) await b.wait(`!!document.getElementById(${JSON.stringify(opens)})?.contains(document.activeElement)`, `focus in ${opens}`);
  };
  // Focus after a close needs a few frames; it has settled when it has not moved for 200 ms.
  const settled = async () => {
    let before = -1;
    for (let i = 0; i < 20; i++) {
      await wait(200);
      const now = await b.evaluate('log.length');
      if (now === before) break;
      before = now;
    }
    return b.evaluate(`({ id: document.activeElement.id || document.activeElement.tagName, log })`);
  };

  const dialogs = {
    modal: { finish: 'finish', open: () => press('opener', 'fixture-dialog') },
    drawer: { finish: 'drawer-finish', open: () => press('opener', 'fixture-drawer') },
    confirm: { finish: 'fixture-question-confirm', open: () => press('opener', 'fixture-question') },
    nested: { finish: 'fixture-question-confirm', open: async () => { await press('opener', 'fixture-dialog'); await press('ask', 'fixture-question'); } },
    popover: { finish: 'popover-finish', open: () => press('fixture-popover-trigger', 'fixture-popover-popup') },
  };

  await t.test('focus goes back when a dialog closes, and stays where the same update sent it', async () => {
    for (const [kind, { finish, open }] of Object.entries(dialogs)) for (const gone of ['', 'gone']) {
      for (const [to, order] of [['', 'last'], ['target', 'first'], ['target', 'last'], ['grid', 'first'], ['grid', 'last']]) {
        const query = `kind=${kind}&to=${to}&order=${order}&${gone}`;
        await go(query);
        await open();
        await b.evaluate('log.length = 0');
        await b.click('#' + finish);
        const { id, log } = await settled();
        const back = gone ? 'klar-page-start' : kind === 'popover' ? 'fixture-popover-trigger' : 'opener';
        if (to === 'grid') assert.match(id, /^fixture-grid/, `${query}: ${log}`);
        else assert.equal(id, to || back, `${query}: ${log}`);
        if (to) assert.ok(!log.includes(back), `${query}: focus was not even for a moment at ${back}: ${log}`);
      }
    }
  });

  await t.test('focus goes to a dialog that the closing update opens, and back to the lower of two', async () => {
    await go('kind=swap');
    await press('opener', 'fixture-dialog');
    await b.click('#finish');
    await settled();
    assert.ok(await b.evaluate(`document.getElementById('fixture-drawer').contains(document.activeElement)`), 'in the drawer');
    await go('kind=modal');
    await dialogs.nested.open();
    await b.key('Escape');
    assert.equal((await settled()).id, 'ask', 'the upper one closed');
    await b.key('Escape');
    assert.equal((await settled()).id, 'opener', 'both closed');
  });

  await t.test('a question starts on Cancel, or on the element that setInitialFocus names', async () => {
    await go('kind=confirm');
    await dialogs.confirm.open();
    assert.equal((await settled()).id, 'fixture-question-cancel');
    await go('kind=confirm&reason');
    await dialogs.confirm.open();
    assert.equal((await settled()).id, 'reason');
  });

  // What is not free (or, for `seen`, not one whole toast in view) in each case, reported together.
  let failures = [];
  const free = () => { const all = failures; failures = []; assert.deepEqual(all, []); };
  const toasts = async (query, width, height, count, anchors, before) => {
    await b.setViewport(width, height);
    await go(query);
    if (!anchors) {
      // the stylesheet as a browser without anchor positioning reads it
      const left = await b.evaluate(`(() => { let n = 0; document.querySelectorAll('style').forEach(s => { s.textContent = s.textContent.replace(/\\(anchor-name: ?--klar-a\\)/g, () => { n++; return '(foo:bar)'; }); }); return n; })()`);
      assert.ok(left >= 2, 'the two @supports rules');
    }
    // a taller dialog opened and closed first: the browser remembers where the stack stood beside it
    if (before) {
      if (before.toast) await b.evaluate(`document.getElementById('push').click()`);
      await b.evaluate(`document.getElementById('opener').click()`);
      await b.wait(`!!document.querySelector('.klar-modal__dialog')?.contains(document.activeElement)`, 'the taller dialog');
      await b.evaluate(`document.querySelector('.klar-modal__body').style.minHeight = '${before.body}px'`);
      await wait(250);
      await b.key('Escape');
      await b.wait(`!document.querySelector('.klar-modal__dialog')`, 'the taller dialog closed');
    }
    for (let i = before?.toast ? 1 : 0; i < count; i++) await b.evaluate(`document.getElementById('push').click()`);
    await b.wait(`document.querySelectorAll('.klar-toast').length >= ${Math.min(count, 3)}`, 'the toasts');
    await b.evaluate(`document.getElementById('opener').click()`);
    await b.wait(`!!document.querySelector('.klar-modal__dialog')?.contains(document.activeElement)`, 'the dialog');
    await wait(350); // its entrance
    await b.evaluate(`document.querySelector('.klar-modal__body').scrollTop = 1e6`);
    const actions = await b.evaluate(`(() => { const save = document.getElementById('body-save'); if (!save) return true;
      const at = e => { const r = e.getBoundingClientRect(); return document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2); };
      return ['body-save', 'body-cancel'].every(id => document.getElementById(id).contains(at(document.getElementById(id)))); })()`);
    await b.evaluate(`document.querySelector('.klar-modal__body').scrollTop = 0`);
    const found = await b.evaluate(`(() => {
      const dialog = document.querySelector('.klar-modal');
      const free = selector => { const e = dialog.querySelector(selector); if (!e) return true; const r = e.getBoundingClientRect();
        return [0.02, 0.5, 0.98].every(x => { const p = document.elementFromPoint(r.x + r.width * x, r.y + r.height / 2); return p && dialog.contains(p) && (e.contains(p) || p.contains(e)); }); };
      const stack = document.querySelector('.klar-toasts').getBoundingClientRect();
      const whole = [...document.querySelectorAll('.klar-toast')].map(e => e.getBoundingClientRect()).filter(r => r.top >= stack.top - 1 && r.bottom <= stack.bottom + 1 && r.left >= 0 && r.right <= innerWidth && r.bottom <= innerHeight).length;
      const d = dialog.querySelector('.klar-modal__dialog').getBoundingClientRect();
      const beside = [...document.querySelectorAll('.klar-toast')].map(e => e.getBoundingClientRect()).every(r => Math.min(r.right, stack.right) <= d.left || r.left >= d.right || Math.min(r.bottom, stack.bottom) <= d.top || Math.max(r.top, stack.top) >= d.bottom);
      const inside = d.top >= 0 && d.left >= 0 && d.bottom <= innerHeight && d.right <= innerWidth;
      return { title: free('.klar-modal__header'), close: free('.klar-modal__close button'), field: free('#first'), footer: free('.klar-modal__footer'), dialog: beside, inside, seen: whole > 0 };
    })()`);
    if (process.env.KLAR_SHOTS) {
      const shot = await b.send('Page.captureScreenshot', { format: 'png' });
      fs.writeFileSync(path.join(process.env.KLAR_SHOTS, `${query.replace(/\W+/g, '-')}-${width}x${height}-${count}-${anchors}.png`), Buffer.from(shot.data, 'base64'));
    }
    const covered = Object.entries({ ...found, actions }).filter(([, good]) => !good).map(([name]) => name);
    if (covered.length > 0) failures.push(`${query}${before ? ` after a dialog with a body of ${before.body}px (${before.toast ? 'with' : 'without'} a toast)` : ''} at ${width}x${height}, ${count} toasts, ${anchors ? 'with' : 'without'} anchor positioning: ${covered}`);
  };

  await t.test('toasts keep the title, the close button, the first field and the footer free', async () => {
    try {
      for (const [width, height] of [[1280, 800], [1024, 768], [390, 844]]) {
        for (const query of ['kind=modal&size=sm', 'kind=modal&size=md&tall', 'kind=modal&size=lg&tall', 'kind=drawer', 'kind=confirm']) {
          for (const count of [1, 4]) await toasts(query, width, height, count, true);
        }
        for (const query of ['kind=modal&size=sm', 'kind=modal&size=lg&tall', 'kind=drawer']) await toasts(query, width, height, 4, false);
      }
      free();
    } finally {
      await b.setViewport(1024, 768);
    }
  });

  await t.test('toasts keep the actions of a form in the body free, in a dialog without a footer', async () => {
    try {
      for (const [width, height] of [[1280, 800], [1024, 768], [390, 844]]) {
        for (const query of ['kind=modal&size=md&actions=body', 'kind=modal&size=lg&tall&actions=body', 'kind=drawer&actions=body', 'kind=drawer&tall&actions=body']) {
          for (const count of [1, 4]) await toasts(query, width, height, count, true);
        }
      }
      free();
    } finally {
      await b.setViewport(1024, 768);
    }
  });

  await t.test('toasts keep the first field of a dialog free in a low window', async () => {
    try {
      for (const [width, height] of [[844, 390], [800, 400], [667, 375], [375, 553], [1280, 420]]) {
        for (const query of ['kind=modal&size=sm&single', 'kind=modal&size=md&single', 'kind=modal&size=md&single&actions=body', 'kind=modal&size=lg&single', 'kind=modal&size=md&tall', 'kind=modal&size=md&tall&actions=body', 'kind=drawer', 'kind=confirm']) {
          for (const count of [1, 4]) await toasts(query, width, height, count, true);
        }
      }
      free();
    } finally {
      await b.setViewport(1024, 768);
    }
  });

  await t.test('toasts keep the first field of a dialog free after a taller dialog was open', async () => {
    try {
      for (const [width, height] of [[764, 485], [1024, 768], [390, 844]]) {
        for (const query of ['kind=modal&size=sm&single', 'kind=modal&size=md&single', 'kind=modal&size=md&single&actions=body', 'kind=modal&size=lg&single', 'kind=confirm']) {
          for (const body of [160, 300, 2000]) for (const toast of [false, true]) await toasts(query, width, height, 1, true, { body, toast });
        }
      }
      free();
    } finally {
      await b.setViewport(1024, 768);
    }
  });

  await t.test('a toast that comes while a dialog is open makes room, and the dialog stays where it is when it goes', async () => {
    const box = () => b.evaluate(`(() => { const d = document.querySelector('.klar-modal__dialog').getBoundingClientRect(), toast = document.querySelector('.klar-toast')?.getBoundingClientRect(); return { top: d.top, bottom: d.bottom, left: d.left, right: d.right, toast: toast && { top: toast.top, bottom: toast.bottom, left: toast.left, right: toast.right } }; })()`);
    const failed = [];
    try {
      for (const reduced of [false, true]) {
        await b.send('Emulation.setEmulatedMedia', { features: reduced ? [{ name: 'prefers-reduced-motion', value: 'reduce' }] : [] });
        for (const [width, height] of [[1280, 900], [764, 485], [390, 844]]) {
          for (const query of ['kind=modal&size=sm', 'kind=modal&size=lg&tall', 'kind=modal&size=md&tall&actions=body', 'kind=drawer&tall', 'kind=confirm']) {
            await b.setViewport(width, height);
            await go(query);
            await b.evaluate(`document.getElementById('opener').click()`);
            await b.wait(`!!document.querySelector('.klar-modal__dialog')?.contains(document.activeElement)`, 'the dialog');
            await wait(300);
            const before = await box();
            await b.evaluate(`document.getElementById('push').click()`);
            await b.wait(`!!document.querySelector('.klar-toast')`, 'the toast');
            await wait(300);
            const during = await box();
            const { toast } = during;
            const clear = toast.right <= during.left || toast.left >= during.right || toast.bottom <= during.top || toast.top >= during.bottom;
            if (!clear || toast.top < 0 || toast.bottom > height || toast.left < 0 || toast.right > width) failed.push(`${query} at ${width}x${height}: ${JSON.stringify(during)}`);
            if (/tall/.test(query) && Math.abs(before.bottom - during.bottom) > 1) failed.push(`${query} at ${width}x${height}: the footer moved from ${before.bottom} to ${during.bottom}`);
            await b.evaluate(`document.querySelector('.klar-toast button[aria-label]').click()`);
            await b.wait(`!document.querySelector('.klar-toast')`, 'the toast went');
            await wait(150);
            const after = await box();
            if (Math.abs(after.top - during.top) > 1 || Math.abs(after.bottom - during.bottom) > 1) failed.push(`${query} at ${width}x${height}${reduced ? ', reduced motion' : ''}: the dialog moved from ${during.top} to ${after.top} when the toast went`);
          }
        }
      }
      assert.deepEqual(failed, []);
    } finally {
      await b.send('Emulation.setEmulatedMedia', { features: [] });
      await b.setViewport(1024, 768);
    }
  });

  await t.test('the page stands still while a dialog is open', async () => {
    await b.setViewport(1280, 800);
    for (const query of ['page=shell', 'page=long', 'page=framed']) for (const kind of ['modal', 'drawer']) {
      const right = () => b.evaluate(`document.getElementById('right').getBoundingClientRect().right`);
      await go(`${query}&kind=${kind}`);
      const before = await right();
      await dialogs[kind].open();
      assert.equal(await right(), before, `${query}, ${kind} open`);
      await b.key('Escape');
      await settled();
      assert.equal(await right(), before, `${query}, ${kind} closed`);
    }
  });
});
