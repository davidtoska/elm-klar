// A press on a button below a Klar.Form field that has focus must not be lost to the field's
// own problem. Leaving an empty required field shows "Required" under it on the mouse down
// (the blur); had that line taken its room at once, everything below the field would move down
// before the mouse up, the up would land on another element and no click would fire. The
// stylesheet keeps a problem that appears during a press out of the flow until the press ends
// (`klar-field-error-hold` in Klar.Internal.Css.Core).
// Real mouse events (CDP) on a small fixture page, compiled here (the Elm source is below)
// against src/. The press and the release are frames apart, as a person's are.
//   1. "Next" below two empty required fields: one press with the name field focused runs
//      Next; during the press the problem is drawn but hidden and Next has not moved; after the
//      release it shows and takes its room;
//   2. the submit button ("Save", Button.submit in FormLayout.actions) does the same;
//   3. a problem that was already shown stays shown and in place during a later press;
//   4. a masked field's "Required" goes on the keystroke that completes the number, not on the
//      blur, so a press on Save right after typing lands (Harbor H10).
//   5. at 390 px nothing of a form is squeezed: a segmented control with six options cuts no
//      text (in every size and with fullWidth), a failed save has the whole row in
//      FormLayout.actions with the buttons below it, and the bullet of a long line in the
//      summary stands at its first line;
//   6. at 390 px a segmented control in a bar that scrolls (Toolbar.scroll), alone or in a group,
//      keeps its one line and the next button stands beside it; a bar that wraps holds it too;
//   7. one word wider than the whole control breaks inside its segment.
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
import Klar.Form as Form
import Klar.Form.Layout as FormLayout
import Klar.Form.Spec as Spec
import Klar.Form.Submission as Submission
import Klar.Locale as Locale
import Klar.MaskedInput as MaskedInput
import Klar.Remote as Remote
import Klar.SegmentedControl as SegmentedControl
import Klar.Theme as Theme
import Klar.Toolbar as Toolbar


type alias Fields =
    { name : Form.Field String
    , email : Form.Field String
    , orgNumber : Form.Field (Maybe String)
    }


type alias Values =
    { name : String
    , email : String
    , orgNumber : String
    }


form : Form.Form () Fields Values
form =
    Spec.define "order" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.required)
        |> Spec.with (Spec.text "Email" |> Spec.required)
        |> Spec.with (Spec.masked MaskedInput.norwegianOrganisationNumber "Organisation number" |> Spec.required)
        |> Spec.build


fields : Fields
fields =
    Form.fields form


type alias Model =
    { form : Form.State ()
    , nexts : Int
    , saves : Int
    }


type Msg
    = FormMsg Form.Msg
    | Next
    | Save


main : Program () Model Msg
main =
    Browser.element
        { init = \_ -> ( { form = Form.init form, nexts = 0, saves = 0 }, Cmd.none )
        , update = update
        , view = view
        , subscriptions = \_ -> Sub.none
        }


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        FormMsg inner ->
            Form.update form inner model.form |> Tuple.mapBoth (\s -> { model | form = s }) (Cmd.map FormMsg)

        Next ->
            ( { model | nexts = model.nexts + 1 }, Cmd.none )

        Save ->
            ( { model | saves = model.saves + 1 }, Cmd.none )


view : Model -> Html Msg
view model =
    let
        v =
            Form.bind Locale.en FormMsg form model.form
    in
    Html.div [ Attr.style "width" "420px", Attr.style "padding" "16px" ]
        [ Klar.stylesheet
        , FormLayout.view [ FormLayout.id "order", FormLayout.onSubmit Save ]
            [ Form.textInput v fields.name []
            , Form.textInput v fields.email []
            , Form.maskedInput v fields.orgNumber []
            , Button.view [ Button.onClick Next, Button.id "fixture-next" ] "Next"
            , FormLayout.actions [ Button.view [ Button.primary, Button.submit, Button.id "fixture-save" ] "Save" ]
            ]
        , Html.p [ Attr.id "fixture-nexts" ] [ Html.text (String.fromInt model.nexts) ]
        , Html.p [ Attr.id "fixture-saves" ] [ Html.text (String.fromInt model.saves) ]
        , Html.div [ Attr.style "max-width" "calc(100vw - 32px)" ]
            [ segmented "small" [ SegmentedControl.size Theme.Small ]
            , segmented "medium" []
            , segmented "large" [ SegmentedControl.size Theme.Large ]
            , segmented "full" [ SegmentedControl.fullWidth ]
            , FormLayout.errorSummary [ FormLayout.id "narrow", FormLayout.onFocusField (\_ -> Next) ]
                [ { field = "x", message = "The number is not a valid organisation number: the last digit does not match the other eight digits." } ]
            , Html.div [ Attr.id "fixture-actions" ]
                [ FormLayout.actions
                    [ Submission.view [ FormLayout.onRetry Next ] failedSave
                    , Button.view [] "Cancel"
                    , Button.view [ Button.primary ] "Save invoice"
                    ]
                ]
            , Html.div [ Attr.id "fixture-bar-scroll" ] [ Toolbar.view [ Toolbar.scroll ] (barItems "scroll") ]
            , Html.div [ Attr.id "fixture-bar-group" ]
                [ Toolbar.view [ Toolbar.scroll ] [ Toolbar.group (List.take 3 (barItems "group")), Button.view [] "New order" ] ]
            , Html.div [ Attr.id "fixture-bar-wrap" ] [ Toolbar.view [] (barItems "wrap") ]
            , Html.div [ Attr.id "fixture-word", Attr.style "width" "160px" ]
                [ choices "word" [ "Leverandørfakturagodkjenning", "Nei" ] []
                , choices "word-full" [ "Leverandørfakturagodkjenning", "Nei" ] [ SegmentedControl.fullWidth ]
                ]
            ]
        ]


segmented : String -> List (SegmentedControl.Attribute String Msg) -> Html Msg
segmented name extra =
    SegmentedControl.view
        ([ SegmentedControl.id ("fixture-" ++ name)
         , SegmentedControl.label name
         , SegmentedControl.options
            (List.map (\text -> SegmentedControl.option text text)
                [ "Not started", "In progress", "Waiting for supplier", "Delivered", "Invoiced", "Cancelled" ]
            )
         , SegmentedControl.selected "Delivered"
         , SegmentedControl.onChange (\_ -> Next)
         ]
            ++ extra
        )


barItems : String -> List (Html Msg)
barItems name =
    [ Button.view [] "Print the list"
    , Button.view [] "Export to spreadsheet"
    , choices name [ "Not started", "In progress", "Done" ] [ SegmentedControl.labelHidden ]
    , Button.view [] "New order"
    ]


choices : String -> List String -> List (SegmentedControl.Attribute String Msg) -> Html Msg
choices name texts extra =
    SegmentedControl.view
        ([ SegmentedControl.id ("fixture-" ++ name)
         , SegmentedControl.label name
         , SegmentedControl.options (List.map (\text -> SegmentedControl.option text text) texts)
         , SegmentedControl.onChange (\_ -> Next)
         ]
            ++ extra
        )


failedSave : Submission.State
failedSave =
    let
        attempt =
            Submission.begin (Ok ()) (Submission.init "narrow-save")
    in
    case attempt.request of
        Just request ->
            Submission.finish request.ticket (Err (Submission.Failed (Remote.problem Remote.network))) attempt.state |> Tuple.first

        Nothing ->
            attempt.state
`;

const page = '<!DOCTYPE html><html><head><meta charset="utf-8"><title>Form blur and click</title></head>'
  + '<body><div id="app"></div><script src="main.js"></script>'
  + '<script>Elm.Main.init({ node: document.getElementById("app") });</script></body></html>';

// Compiles the fixture in a temporary directory whose elm.json reads the library from src/.
function build() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-form-blur-click-'));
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

const rect = (b, selector) => b.evaluate(`(() => {
  const r = document.querySelector(${JSON.stringify(selector)}).getBoundingClientRect();
  return { x: r.x + r.width / 2, y: r.y + r.height / 2, top: r.top, bottom: r.bottom };
})()`);

const count = (b, id) => b.evaluate(`Number(document.getElementById(${JSON.stringify(id)}).textContent)`);

// The field's problem: its text and whether it is drawn in the flow and visible.
const problem = (b, id) => b.evaluate(`(() => {
  const e = document.getElementById(${JSON.stringify(id + '-error')});
  if (!e) return { text: '', shown: false };
  const style = getComputedStyle(e);
  return { text: e.textContent, shown: style.visibility === 'visible' && style.position === 'static' };
})()`);

// A person's click: press, hold for `holdMs` (Elm draws the blur's problem in the first frames),
// call `during` while the button is still down, release; all at the point where the button
// was before the press.
async function slowClickAt(b, { x, y }, { holdMs = 0, during = async () => {} } = {}) {
  await b.send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y });
  await b.send('Input.dispatchMouseEvent', { type: 'mousePressed', x, y, button: 'left', clickCount: 1 });
  await frames(b); await frames(b);
  if (holdMs > 0) await new Promise(r => setTimeout(r, holdMs));
  await during();
  await b.send('Input.dispatchMouseEvent', { type: 'mouseReleased', x, y, button: 'left', clickCount: 1 });
  await frames(b); await frames(b);
}

async function focusField(b, id) {
  await b.evaluate(`document.getElementById(${JSON.stringify(id)}).focus()`);
  await frames(b);
  assert.equal(await b.evaluate('document.activeElement.id'), id, `${id} has focus`);
}

test('Form: a press below a focused empty required field is not lost to its problem', { timeout: 300000 }, async t => {
  const dir = build();
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const server = await serve(dir);
  t.after(() => new Promise(resolve => server.close(resolve)));
  const b = await browser({ waitMs: 20000, commandMs: 30000 });
  t.after(() => b.close());
  await b.navigate(`http://127.0.0.1:${server.address().port}/`);
  await b.wait(`!!document.getElementById('order-name')`, 'the form');
  await frames(b);

  await t.test('1. one press on Next runs it; the problem waits for the release, then shows', async () => {
    await focusField(b, 'order-name');
    assert.equal((await problem(b, 'order-name')).text, '', 'no problem before leaving the field');
    const before = await rect(b, '#fixture-next');
    await slowClickAt(b, before, {
      holdMs: 300,
      during: async () => {
        const held = await problem(b, 'order-name');
        assert.match(held.text, /Required/, 'the problem is drawn on the mouse down');
        assert.equal(held.shown, false, 'but kept out of the flow while the button is down');
        assert.equal((await rect(b, '#fixture-next')).top, before.top, 'Next has not moved under the pointer');
      },
    });
    assert.equal(await count(b, 'fixture-nexts'), 1, 'Next ran once');
    assert.deepEqual(await problem(b, 'order-name'), { text: 'Required', shown: true }, 'the problem shows after the release');
    assert.ok((await rect(b, '#fixture-next')).top > before.top, 'and takes its room then');
    assert.deepEqual(b.errors, []);
  });

  await t.test('2. one press on the submit button runs it', async () => {
    await focusField(b, 'order-email');
    await slowClickAt(b, await rect(b, '#fixture-save'));
    assert.equal(await count(b, 'fixture-saves'), 1, 'Save ran once');
    assert.deepEqual(await problem(b, 'order-email'), { text: 'Required', shown: true }, 'the email field shows its problem');
    assert.deepEqual(b.errors, []);
  });

  await t.test('3. a problem already shown stays in place during a later press', async () => {
    const before = await rect(b, '#fixture-next');
    await slowClickAt(b, before, {
      holdMs: 100,
      during: async () => {
        assert.deepEqual(await problem(b, 'order-name'), { text: 'Required', shown: true }, 'the shown problem stays shown');
        assert.equal((await rect(b, '#fixture-next')).top, before.top, 'nothing moved');
      },
    });
    assert.equal(await count(b, 'fixture-nexts'), 2, 'Next ran again');
    assert.deepEqual(b.errors, []);
  });

  // Harbor H10: "Required" under a masked field (an organisation number), then the number is
  // typed and Save pressed at once. The message follows the keystrokes (no blur needed): it
  // goes on the last digit, while the field still has focus, so Save is already in its new
  // place before the press, and the blur of the press changes nothing. (Elm draws on the next
  // animation frame: a script that measures Save in the same frame as the keystroke sees the
  // old place, which a person cannot do; wait a frame after typing before measuring.)
  await t.test('4. a masked field typed right after its "Required": the message goes while typing; one press on Save runs it', async () => {
    const id = await b.evaluate(`[...document.querySelectorAll('label')].find(l => l.textContent.trim().startsWith('Organisation number')).htmlFor`);
    await focusField(b, id);
    await focusField(b, 'order-name');
    assert.deepEqual(await problem(b, id), { text: 'Required', shown: true }, 'the empty number shows Required');
    const withMessage = await rect(b, '#fixture-save');
    await focusField(b, id);
    await b.send('Input.insertText', { text: '97476067' });
    await frames(b);
    assert.deepEqual(await problem(b, id), { text: 'Too short: 8 of 9 digits', shown: true }, 'an unfinished number says so while typing');
    await b.send('Input.insertText', { text: '3' });
    await frames(b);
    assert.equal(await b.evaluate('document.activeElement.id'), id, 'still typing in the field');
    assert.equal((await problem(b, id)).text, '', 'the complete number clears the message on input, before any blur');
    const before = await rect(b, '#fixture-save');
    assert.ok(before.top < withMessage.top, 'Save took the freed room while the person was typing');
    const saves = await count(b, 'fixture-saves');
    await slowClickAt(b, before, {
      holdMs: 100,
      during: async () => {
        assert.equal((await rect(b, '#fixture-save')).top, before.top, 'the blur of the press moves nothing');
      },
    });
    assert.equal(await count(b, 'fixture-saves'), saves + 1, 'Save ran on the first press');
    assert.equal((await problem(b, id)).text, '', 'no message after leaving the field');
    assert.deepEqual(b.errors, []);
  });

  await t.test('5. at 390 px no text of a segmented control is cut and a failed save has its own row', async () => {
    await b.setViewport(390, 900);
    await frames(b);
    const found = await b.evaluate(`(() => {
      const box = e => { const r = e.getBoundingClientRect(); return { left: r.left, right: r.right, top: r.top, bottom: r.bottom, width: r.width }; };
      const groups = [...document.querySelectorAll('.klar-segmented')].slice(0, 4).map(group => {
        const within = box(group);
        const labels = [...group.querySelectorAll('.klar-segmented__label')];
        const lines = l => { const range = document.createRange(); range.selectNodeContents(l); return range.getClientRects().length; };
        return {
          labels: labels.length,
          cut: labels.filter(l => l.scrollWidth > l.clientWidth + 1 || lines(l) > 1 || box(l).right > within.right || box(l).left < within.left).map(l => l.textContent),
          rows: new Set([...group.querySelectorAll('.klar-segmented__item')].map(i => Math.round(box(i).top))).size
        };
      });
      const row = document.querySelector('#fixture-actions .klar-form-actions');
      const [cancel, save] = [...row.children].filter(e => e.matches('button')).map(box);
      const link = document.querySelector('.klar-form-summary__link');
      const probe = document.createElement('span');
      link.parentElement.prepend(probe);
      const baseline = probe.getBoundingClientRect().bottom;
      probe.remove();
      return { groups, row: box(row), region: box(row.querySelector('.klar-form-statusregion')), cancel, save, link: box(link), baseline };
    })()`);
    assert.equal(found.groups.length, 4);
    for (const group of found.groups) {
      assert.equal(group.labels, 6);
      assert.deepEqual(group.cut, [], 'every text is whole, on one line');
      assert.ok(group.rows > 1, 'the segments that do not fit are on a next line');
    }
    assert.ok(Math.abs(found.region.width - found.row.width) < 1, `the failure has the whole row: ${JSON.stringify(found)}`);
    assert.ok(found.cancel.top >= found.region.bottom, 'the buttons are below it');
    assert.equal(found.cancel.top, found.save.top, 'and beside each other');
    assert.ok(found.link.bottom - found.link.top > 40, 'the line of the summary wraps');
    assert.ok(found.baseline < found.link.top + 24, `the bullet's baseline is on the first line: ${JSON.stringify(found)}`);
    assert.deepEqual(b.errors, []);
  });

  // The segmented controls below `selector`: the labels that stick out of their control, the
  // most lines a label has, the rows of segments, and whether the control lies on the next element.
  const segmentedIn = selector => b.evaluate(`(() => {
    const box = e => e.getBoundingClientRect();
    return [...document.querySelectorAll(${JSON.stringify(selector + ' .klar-segmented')})].map(control => {
      const within = box(control);
      const text = l => { const range = document.createRange(); range.selectNodeContents(l); return [...range.getClientRects()]; };
      const labels = [...control.querySelectorAll('.klar-segmented__label')];
      const next = [...document.querySelectorAll(${JSON.stringify(selector + ' button')})].at(-1);
      const n = next && box(next);
      return {
        outside: labels.filter(l => text(l).some(r => r.left < within.left || r.right > within.right || r.top < within.top - 1 || r.bottom > within.bottom + 1)).map(l => l.textContent),
        lines: Math.max(...labels.map(l => text(l).length)),
        rows: new Set([...control.querySelectorAll('.klar-segmented__item')].map(i => Math.round(box(i).top))).size,
        width: within.width,
        overlapped: !!n && n.left < within.right && n.right > within.left && n.top < within.bottom && n.bottom > within.top
      };
    });
  })()`);

  await t.test('6. a segmented control in a toolbar at 390 px holds its labels and nothing lies on it', async () => {
    await b.setViewport(390, 900);
    await frames(b);
    for (const name of ['scroll', 'group', 'wrap']) {
      const [found] = await segmentedIn('#fixture-bar-' + name);
      const seen = name + ': ' + JSON.stringify(found);
      assert.deepEqual(found.outside, [], seen);
      assert.equal(found.lines, 1, seen);
      assert.equal(found.rows, 1, seen);
      assert.equal(found.overlapped, false, seen);
    }
    assert.ok(await b.evaluate(`(() => { const bar = document.querySelector('#fixture-bar-scroll .klar-toolbar'); return bar.scrollWidth > bar.clientWidth; })()`), 'the bar scrolls sideways');
    assert.deepEqual(b.errors, []);
  });

  await t.test('7. one word wider than the control breaks inside its segment', async () => {
    const found = await segmentedIn('#fixture-word');
    assert.equal(found.length, 2);
    for (const control of found) {
      const seen = JSON.stringify(control);
      assert.deepEqual(control.outside, [], seen);
      assert.ok(control.lines > 1, seen);
      assert.equal(control.rows, 2, 'the short one goes below it: ' + seen);
      assert.ok(control.width <= 160, seen);
    }
    assert.deepEqual(b.errors, []);
  });
});
