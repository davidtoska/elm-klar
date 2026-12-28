// The long lists of Klar.Select, Klar.MultiSelect, Klar.TreeSelect and Klar.Autocomplete, and
// Klar.VirtualList.list itself, draw only the rows in view (Klar.VirtualList). Real mouse events (CDP) on a small fixture page,
// compiled here against src/. The page's requestAnimationFrame can be held, so that Elm's
// redraw falls where the test puts it.
//   1. scroll, press, redraw, release: the option that was pressed is chosen, however far the
//      list scrolled, down and up, with and without group headings; the row that was pressed
//      is the same element before and after the redraw;
//      The same for a VirtualList.list with onSelect (a click on a row) and one without (a
//      click on a button in a row), whose markup is checked too: the rows stand in groups
//      with no role of their own inside the list box or the list;
//   2. focus stays in the search box, and aria-activedescendant never names a missing element;
//   3. `open` from code brings a control that was scrolled away into view with its popup, with
//      focus in the popup; a control in view scrolls nothing. Every picker with an `open`:
//      Select, MultiSelect, TreeSelect, Cascader and the date and time pickers.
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

import Array
import Browser
import Html exposing (Html)
import Html.Attributes as Attr
import Html.Events as Events
import Klar
import Klar.Autocomplete as Autocomplete
import Klar.Cascader as Cascader
import Klar.DatePicker as DatePicker
import Klar.DateRangePicker as DateRangePicker
import Klar.DateTimePicker as DateTimePicker
import Klar.Ids as Ids
import Klar.MultiSelect as MultiSelect
import Klar.Picking as Picking
import Klar.Select as Select
import Klar.TimePicker as TimePicker
import Klar.TreeSelect as TreeSelect
import Klar.VirtualList as VirtualList


type alias Model =
    { picking : VirtualList.State
    , reading : VirtualList.State
    , picked : String
    , flat : Select.State String
    , grouped : Select.State String
    , multi : MultiSelect.State String
    , tree : TreeSelect.State TreeSelect.Single String
    , text : Autocomplete.State String
    , far : Select.State String
    , farMulti : MultiSelect.State String
    , farTree : TreeSelect.State TreeSelect.Single String
    , farTrees : TreeSelect.State TreeSelect.Multiple String
    , farCascader : Cascader.State String
    , farDate : DatePicker.State
    , farRange : DateRangePicker.State
    , farDateTime : DateTimePicker.State
    , farTime : TimePicker.State
    }


type Msg
    = Picking VirtualList.Msg
    | Reading VirtualList.Msg
    | Picked String
    | Flat (Select.Msg String)
    | Grouped (Select.Msg String)
    | Multi (MultiSelect.Msg String)
    | Tree (TreeSelect.Msg String)
    | Text (Autocomplete.Msg String)
    | Far (Select.Msg String)
    | FarMulti (MultiSelect.Msg String)
    | FarTree (TreeSelect.Msg String)
    | FarTrees (TreeSelect.Msg String)
    | FarCascader (Cascader.Msg String)
    | FarDate DatePicker.Msg
    | FarRange DateRangePicker.Msg
    | FarDateTime DateTimePicker.Msg
    | FarTime TimePicker.Msg
    | OpenFar
    | OpenFarMulti
    | OpenFarTree
    | OpenFarTrees
    | OpenFarCascader
    | OpenFarDate
    | OpenFarRange
    | OpenFarDateTime
    | OpenFarTime


main : Program () Model Msg
main =
    Browser.element
        { init =
            \_ ->
                ( { picking = VirtualList.init "picking"
                  , reading = VirtualList.init "reading"
                  , picked = ""
                  , flat = Select.init "flat"
                  , grouped = Select.init "grouped"
                  , multi = MultiSelect.init "multi"
                  , tree = TreeSelect.init "tree" TreeSelect.single
                  , text = Autocomplete.init "text"
                  , far = Select.init "far" |> Select.setValue (Just "Product 250")
                  , farMulti = MultiSelect.init "far-multi"
                  , farTree = TreeSelect.init "far-tree" TreeSelect.single
                  , farTrees = TreeSelect.init "far-trees" TreeSelect.multiple
                  , farCascader = Cascader.init "far-cascader"
                  , farDate = DatePicker.init "far-date"
                  , farRange = DateRangePicker.init "far-range"
                  , farDateTime = DateTimePicker.init "far-date-time"
                  , farTime = TimePicker.init "far-time"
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
        Picking inner ->
            VirtualList.update inner model.picking |> Tuple.mapBoth (\s -> { model | picking = s }) (Cmd.map Picking)

        Reading inner ->
            VirtualList.update inner model.reading |> Tuple.mapBoth (\s -> { model | reading = s }) (Cmd.map Reading)

        Picked name ->
            ( { model | picked = name }, Cmd.none )

        Flat inner ->
            Select.update inner model.flat |> Tuple.mapBoth (\s -> { model | flat = s }) (Cmd.map Flat)

        Grouped inner ->
            Select.update inner model.grouped |> Tuple.mapBoth (\s -> { model | grouped = s }) (Cmd.map Grouped)

        Multi inner ->
            MultiSelect.update inner model.multi |> Tuple.mapBoth (\s -> { model | multi = s }) (Cmd.map Multi)

        Tree inner ->
            TreeSelect.update inner model.tree |> Tuple.mapBoth (\s -> { model | tree = s }) (Cmd.map Tree)

        Text inner ->
            Autocomplete.update inner model.text |> Tuple.mapBoth (\s -> { model | text = s }) (Cmd.map Text)

        Far inner ->
            Select.update inner model.far |> Tuple.mapBoth (\s -> { model | far = s }) (Cmd.map Far)

        FarMulti inner ->
            MultiSelect.update inner model.farMulti |> Tuple.mapBoth (\s -> { model | farMulti = s }) (Cmd.map FarMulti)

        OpenFar ->
            Select.open model.far |> Tuple.mapBoth (\s -> { model | far = s }) (Cmd.map Far)

        OpenFarMulti ->
            MultiSelect.open model.farMulti |> Tuple.mapBoth (\s -> { model | farMulti = s }) (Cmd.map FarMulti)

        FarTree inner ->
            TreeSelect.update inner model.farTree |> Tuple.mapBoth (\s -> { model | farTree = s }) (Cmd.map FarTree)

        OpenFarTree ->
            TreeSelect.open model.farTree |> Tuple.mapBoth (\s -> { model | farTree = s }) (Cmd.map FarTree)

        FarTrees inner ->
            TreeSelect.update inner model.farTrees |> Tuple.mapBoth (\s -> { model | farTrees = s }) (Cmd.map FarTrees)

        OpenFarTrees ->
            TreeSelect.open model.farTrees |> Tuple.mapBoth (\s -> { model | farTrees = s }) (Cmd.map FarTrees)

        FarCascader inner ->
            Cascader.update inner model.farCascader |> Tuple.mapBoth (\s -> { model | farCascader = s }) (Cmd.map FarCascader)

        OpenFarCascader ->
            Cascader.open model.farCascader |> Tuple.mapBoth (\s -> { model | farCascader = s }) (Cmd.map FarCascader)

        FarDate inner ->
            DatePicker.update inner model.farDate |> Tuple.mapBoth (\s -> { model | farDate = s }) (Cmd.map FarDate)

        OpenFarDate ->
            DatePicker.open [] model.farDate |> Tuple.mapBoth (\s -> { model | farDate = s }) (Cmd.map FarDate)

        FarRange inner ->
            DateRangePicker.update inner model.farRange |> Tuple.mapBoth (\s -> { model | farRange = s }) (Cmd.map FarRange)

        OpenFarRange ->
            DateRangePicker.open [] model.farRange |> Tuple.mapBoth (\s -> { model | farRange = s }) (Cmd.map FarRange)

        FarDateTime inner ->
            DateTimePicker.update inner model.farDateTime |> Tuple.mapBoth (\s -> { model | farDateTime = s }) (Cmd.map FarDateTime)

        OpenFarDateTime ->
            DateTimePicker.open [] model.farDateTime |> Tuple.mapBoth (\s -> { model | farDateTime = s }) (Cmd.map FarDateTime)

        FarTime inner ->
            TimePicker.update inner model.farTime |> Tuple.mapBoth (\s -> { model | farTime = s }) (Cmd.map FarTime)

        OpenFarTime ->
            TimePicker.open [] model.farTime |> Tuple.mapBoth (\s -> { model | farTime = s }) (Cmd.map FarTime)


names : List String
names =
    List.map (\n -> "Product " ++ String.fromInt n) (List.range 1 500)


products : List (Select.Option String)
products =
    List.map (\name -> Select.option name name) names


nodes : List (Picking.Node String)
nodes =
    List.map (\name -> Picking.leaf Ids.string name name) names


groupedProducts : List (Select.Option String)
groupedProducts =
    List.indexedMap (\i name -> Select.option name name |> Select.withGroup ("Shelf " ++ String.fromInt (i // 7))) names


view : Model -> Html Msg
view model =
    Html.div []
        [ Klar.stylesheet
        , Html.div [ Attr.style "width" "320px", Attr.style "padding" "16px" ]
            [ Html.button [ Attr.id "open-far", Events.onClick OpenFar ] [ Html.text "Open far" ]
            , Html.button [ Attr.id "open-far-multi", Events.onClick OpenFarMulti ] [ Html.text "Open far multi" ]
            , Html.button [ Attr.id "open-far-tree", Events.onClick OpenFarTree ] [ Html.text "Tree" ]
            , Html.button [ Attr.id "open-far-trees", Events.onClick OpenFarTrees ] [ Html.text "Trees" ]
            , Html.button [ Attr.id "open-far-cascader", Events.onClick OpenFarCascader ] [ Html.text "Cascader" ]
            , Html.button [ Attr.id "open-far-date", Events.onClick OpenFarDate ] [ Html.text "Date" ]
            , Html.button [ Attr.id "open-far-range", Events.onClick OpenFarRange ] [ Html.text "Range" ]
            , Html.button [ Attr.id "open-far-date-time", Events.onClick OpenFarDateTime ] [ Html.text "Date and time" ]
            , Html.button [ Attr.id "open-far-time", Events.onClick OpenFarTime ] [ Html.text "Time" ]
            , Select.view Flat [ Select.label "Flat", Select.options products ] model.flat
            , Select.view Grouped [ Select.label "Grouped", Select.options groupedProducts ] model.grouped
            , MultiSelect.view Multi [ MultiSelect.label "Multi", MultiSelect.options products ] model.multi
            , TreeSelect.view Tree [ TreeSelect.label "Tree", TreeSelect.nodes nodes ] model.tree
            , Autocomplete.view Text [ Autocomplete.label "Text", Autocomplete.minChars 0, Autocomplete.options products ] model.text
            ]
        , Html.div [ Attr.id "box", Attr.style "height" "300px", Attr.style "overflow" "auto", Attr.style "border" "1px solid" ]
            [ Html.div [ Attr.style "height" "1200px" ] [ Html.text "Tall" ]
            , Html.div [ Attr.style "width" "320px" ]
                [ Select.view Far [ Select.label "Far", Select.options products ] model.far
                , MultiSelect.view FarMulti [ MultiSelect.label "Far multi", MultiSelect.options products ] model.farMulti
                , TreeSelect.view FarTree [ TreeSelect.label "Far tree", TreeSelect.nodes nodes ] model.farTree
                , TreeSelect.view FarTrees [ TreeSelect.label "Far trees", TreeSelect.nodes nodes ] model.farTrees
                , Cascader.view FarCascader [ Cascader.label "Far cascader", Cascader.nodes nodes ] model.farCascader
                , DatePicker.view FarDate [ DatePicker.label "Far date" ] model.farDate
                , DateRangePicker.view FarRange [ DateRangePicker.label "Far range" ] model.farRange
                , DateTimePicker.view FarDateTime [ DateTimePicker.label "Far date and time" ] model.farDateTime
                , TimePicker.view FarTime [ TimePicker.label "Far time" ] model.farTime
                ]
            , Html.div [ Attr.style "height" "1200px" ] [ Html.text "Tall" ]
            ]
        , Html.output [ Attr.id "picked" ] [ Html.text model.picked ]
        , Html.div [ Attr.style "width" "320px" ]
            [ VirtualList.list Picking
                [ VirtualList.onSelect (\index -> Picked ("Product " ++ String.fromInt (index + 1))) ]
                { label = "Picking", items = Array.fromList names, viewRow = Html.text }
                model.picking
            , VirtualList.list Reading
                []
                { label = "Reading", items = Array.fromList names, viewRow = \name -> Html.button [ Events.onClick (Picked name) ] [ Html.text name ] }
                model.reading
            ]
        ]
`;

// Elm takes requestAnimationFrame when main.js loads, so it is replaced before that.
const page = '<!DOCTYPE html><html><head><meta charset="utf-8"><title>Long lists</title></head>'
  + '<body><div id="app"></div><script>'
  + 'const real = window.requestAnimationFrame.bind(window); let held = null;'
  + 'window.requestAnimationFrame = f => held ? held.push(f) : real(f);'
  + 'window.holdDraw = () => { held = held || []; };'
  + 'window.draw = () => new Promise(done => { const all = held || []; held = null; real(t => { all.forEach(f => f(t)); real(() => real(done)); }); });'
  + 'window.realFrames = () => new Promise(done => real(() => real(done)));'
  + '</script><script src="main.js"></script>'
  + '<script>Elm.Main.init({ node: document.getElementById("app") });</script></body></html>';

function build() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-select-window-'));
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

const mouse = (b, type, at) => b.send('Input.dispatchMouseEvent', { type, ...at, ...(type === 'mouseMoved' ? {} : { button: 'left', clickCount: 1 }) });
async function settle(b) { await b.evaluate('realFrames()'); await b.evaluate('realFrames()'); }

// A fresh page: every press starts with nothing chosen and the list closed.
async function open(b, url) {
  await b.navigate(url);
  await b.wait(`!!document.getElementById('flat')`, 'the page');
  await settle(b);
}

async function clickAt(b, at) {
  await mouse(b, 'mousePressed', at);
  await mouse(b, 'mouseReleased', at);
  await settle(b);
}

const center = (b, selector) => b.evaluate(`(() => {
  const r = document.querySelector(${JSON.stringify(selector)}).getBoundingClientRect();
  return { x: r.x + r.width / 2, y: r.y + r.height / 2 };
})()`);

const lists = [
  { id: 'flat', list: 'flat-listbox', row: '[role=option]' },
  { id: 'grouped', list: 'grouped-listbox', row: '[role=option]' },
  { id: 'multi', list: 'multi-listbox', row: '[role=option]', chosen: true },
  { id: 'tree', list: 'tree-tree', row: '[role=treeitem]' },
  { id: 'text', list: 'text-listbox', row: '[role=option]' },
];

test('long lists: a redraw between press and release loses no click, and open comes into view', { timeout: 600000 }, async t => {
  const dir = build();
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const server = await serve(dir);
  t.after(() => new Promise(resolve => server.close(resolve)));
  const b = await browser({ waitMs: 20000, commandMs: 30000 });
  t.after(() => b.close());
  const url = `http://127.0.0.1:${server.address().port}/`;

  for (const { id, row, chosen } of lists) {
    await t.test(`${id}: scroll, press, redraw, release chooses the row that was pressed`, async () => {
      const failures = [];
      let tries = 0;
      // the list starts at 100 rows (3200 px); each step scrolls by some rows, down or up
      for (const rows of [1, 3, 6, -1, -3, -6]) {
        for (const start of [3200, 3488]) {
          tries += 1;
          await open(b, url);
          await clickAt(b, await center(b, `#${id}`));
          if (id === 'text') await b.key('ArrowDown'); // Autocomplete opens on the key
          await b.wait(`!!document.querySelector('.klar-vlist')`, `the list of ${id}`);
          await b.evaluate(`document.querySelector('.klar-vlist').scrollTop = ${start}`);
          await settle(b);
          await b.evaluate(`holdDraw(); document.querySelector('.klar-vlist').scrollTop += ${rows * 32}; realFrames()`);
          const target = await b.evaluate(`(() => {
            const box = document.querySelector('.klar-vlist').getBoundingClientRect();
            const x = box.x + box.width / 2;
            for (const share of [0.5, 0.62, 0.38]) {
              const y = box.y + box.height * share;
              const row = document.elementFromPoint(x, y)?.closest('${row}');
              if (row) { window.pressed = row; return { x, y, name: row.textContent.match(/Product \\d+/)[0] }; }
            }
            return null;
          })()`);
          assert.ok(target, `${id}: a row is under the pointer after ${rows} rows`);
          await mouse(b, 'mousePressed', target);
          await b.evaluate('draw()');
          const same = await b.evaluate(`window.pressed.isConnected && window.pressed.textContent.includes(${JSON.stringify(target.name)})`);
          const focus = await b.evaluate('document.activeElement.id');
          const dangling = await b.evaluate(`(() => { const a = document.activeElement.getAttribute('aria-activedescendant'); return !!a && !document.getElementById(a); })()`);
          await mouse(b, 'mouseReleased', target);
          await settle(b);
          const value = await b.evaluate(chosen
            ? `[...document.querySelectorAll('${row}[aria-selected=true]')].map(e => e.textContent.match(/Product \\d+/)[0]).join()`
            : `((e => e.value || e.textContent)(document.getElementById('${id}')).match(/Product \\d+/) || [''])[0]`);
          if (value !== target.name || !same || dangling || !focus.startsWith(id)) {
            failures.push(`${start}${rows > 0 ? '+' : ''}${rows}: pressed ${target.name}, got "${value}", same row ${same}, focus ${focus}, dangling ${dangling}`);
          }
        }
      }
      assert.deepEqual(failures, [], `${failures.length} of ${tries} presses went wrong`);
    });
  }

  for (const { id, row } of [{ id: 'picking', row: 'li' }, { id: 'reading', row: 'button' }]) {
    await t.test(`VirtualList.list "${id}": scroll, press, redraw, release reaches the row that was pressed`, async () => {
      const failures = [];
      let tries = 0;
      await open(b, url);
      await b.evaluate(`document.getElementById('${id}').scrollIntoView({ block: 'center' })`);
      // the list starts at 100 rows (44 px each), at the top, and at its end
      for (const rows of [1, 3, 6, 15, 40, -1, -3, -6, -15, -40]) {
        for (const start of [4400, 4730, 0, 21680]) {
          const to = Math.min(21680, Math.max(0, start + rows * 44));
          if (to === start) continue;
          tries += 1;
          await b.evaluate(`document.getElementById('${id}').scrollTop = ${start}`);
          await settle(b);
          await b.evaluate(`holdDraw(); document.getElementById('${id}').scrollTop = ${to}; realFrames()`);
          const target = await b.evaluate(`(() => {
            const box = document.getElementById('${id}').getBoundingClientRect();
            for (const share of [0.5, 0.62, 0.38, 0.1, 0.9]) {
              const at = { x: box.x + 40, y: box.y + box.height * share };
              const row = document.elementFromPoint(at.x, at.y)?.closest('#${id} ${row}');
              if (row && /Product/.test(row.textContent)) { window.pressed = row; return { ...at, name: row.textContent }; }
            }
            return null;
          })()`);
          // a scroll past every drawn row leaves nothing to press before the redraw
          if (!target) { tries -= 1; await b.evaluate('draw()'); continue; }
          await mouse(b, 'mousePressed', target);
          await b.evaluate('draw()');
          const same = await b.evaluate(`window.pressed.isConnected && window.pressed.textContent === ${JSON.stringify(target.name)}`);
          await mouse(b, 'mouseReleased', target);
          await settle(b);
          const after = await b.evaluate(`(() => {
            const list = document.getElementById('${id}');
            const role = e => e.getAttribute('role');
            const rows = [...list.querySelectorAll('li')];
            const active = list.getAttribute('aria-activedescendant');
            return { picked: document.getElementById('picked').textContent, top: list.scrollTop, height: list.scrollHeight,
              dangling: !!active && !document.getElementById(active),
              role: role(list), markup: rows.every(e => e.parentElement.tagName === 'UL' && role(e.parentElement) === 'presentation' && e.parentElement.parentElement === list
                && role(e) === (role(list) === 'listbox' ? 'option' : 'listitem') && e.id === '${id}-row-' + (e.getAttribute('aria-posinset') - 1) && e.getAttribute('aria-setsize') === '500' && e.offsetHeight === 44)
                && [...list.children].every(e => role(e) === 'presentation'),
              gapless: rows.every((e, i) => i === 0 || Math.abs(e.getBoundingClientRect().top - rows[i - 1].getBoundingClientRect().bottom) < 0.5),
              placed: rows.every(e => Math.abs(e.getBoundingClientRect().top - list.getBoundingClientRect().top - list.clientTop + list.scrollTop - 44 * (e.getAttribute('aria-posinset') - 1)) < 0.5) };
          })()`);
          const expected = { picked: target.name, top: to, height: 22000, dangling: false, role: id === 'picking' ? 'listbox' : 'list', markup: true, gapless: true, placed: true };
          if (!same || JSON.stringify(after) !== JSON.stringify(expected)) failures.push(`${start} to ${to}: pressed ${target.name}, same row ${same}, ${JSON.stringify(after)}`);
        }
      }
      assert.deepEqual(failures, [], `${failures.length} of ${tries} presses went wrong`);
      assert.ok(tries >= 15, `${tries} presses`);
    });
  }

  await open(b, url);
  // the field that takes focus first, the popup, and a row or a day of it
  const option = '[role=option], [role=treeitem]';
  const day = '.klar-calendar [role=gridcell]';
  const pickers = [
    { id: 'far', row: option },
    { id: 'far-multi', row: option },
    { id: 'far-tree', row: option },
    { id: 'far-trees', row: option },
    { id: 'far-cascader', row: option },
    { id: 'far-date', row: day },
    { id: 'far-range', field: 'far-range-from', row: day },
    { id: 'far-date-time', field: 'far-date-time-date', popup: 'far-date-time-date-popup', row: day },
    { id: 'far-time', row: option, inField: true },
  ];
  for (const { id, field = id, popup = `${id}-popup`, row, inField } of pickers) {
    await t.test(`${id}: open from code brings the control and its popup into view`, async () => {
      const opened = async () => {
        await clickAt(b, await center(b, `#open-${id}`));
        await b.wait(`!!document.getElementById('${popup}')`, 'the popup');
        await b.wait(inField ? `document.activeElement.id === '${field}'` : `document.getElementById('${popup}').contains(document.activeElement)`, 'focus in the popup');
        await settle(b);
      };
      const scrolled = () => b.evaluate(`document.getElementById('box').scrollTop`);
      await b.evaluate(`document.getElementById('box').scrollTop = 0`);
      await settle(b);
      await opened();
      const seen = await b.evaluate(`(() => {
        const box = document.getElementById('box').getBoundingClientRect();
        const field = document.getElementById('${field}').getBoundingClientRect();
        const popup = document.getElementById('${popup}');
        const list = popup.getBoundingClientRect();
        const hit = [...popup.querySelectorAll('${row}')].some(e => {
          const r = e.getBoundingClientRect();
          return !!document.elementFromPoint(r.x + r.width / 2, r.y + r.height / 2)?.closest('${row}');
        });
        return { field: field.top >= box.top - 1 && field.bottom <= box.bottom + 1, list: list.top >= 0 && list.bottom <= innerHeight,
          beside: Math.min(Math.abs(list.top - field.bottom), Math.abs(field.top - list.bottom)) < 12, hit,
          where: [box.top, box.bottom, field.top, field.bottom, list.top, list.bottom] };
      })()`);
      assert.deepEqual({ ...seen, where: 0 }, { field: true, list: true, beside: true, hit: true, where: 0 }, JSON.stringify(seen));
      if (id === 'far') assert.match(await b.evaluate(`document.getElementById('far-search').getAttribute('aria-activedescendant') || ''`), /far-opt-249/, 'the chosen option is highlighted');
      // in view now: opening again scrolls nothing
      await b.key('Escape');
      await b.wait(`!document.getElementById('${popup}')`, 'the popup closed');
      await settle(b);
      const before = await scrolled();
      await opened();
      assert.equal(await scrolled(), before, 'a control in view scrolls nothing');
      await b.key('Escape');
      await settle(b);
    });
  }

  assert.deepEqual(b.errors, [], 'no console errors');
});
