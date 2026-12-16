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
//   3. a problem that was already shown stays shown and in place during a later press.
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
import Klar.Locale as Locale


type alias Fields =
    { name : Form.Field String
    , email : Form.Field String
    }


type alias Values =
    { name : String
    , email : String
    }


form : Form.Form () Fields Values
form =
    Spec.define "order" Fields Values
        |> Spec.with (Spec.text "Name" |> Spec.required)
        |> Spec.with (Spec.text "Email" |> Spec.required)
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
            , Button.view [ Button.onClick Next, Button.id "fixture-next" ] "Next"
            , FormLayout.actions [ Button.view [ Button.primary, Button.submit, Button.id "fixture-save" ] "Save" ]
            ]
        , Html.p [ Attr.id "fixture-nexts" ] [ Html.text (String.fromInt model.nexts) ]
        , Html.p [ Attr.id "fixture-saves" ] [ Html.text (String.fromInt model.saves) ]
        ]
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
});
