// The keys of Klar.Select and Klar.MultiSelect that come faster than the page is drawn. Real
// key events (CDP) on a small fixture page, compiled here against src/. The page's
// requestAnimationFrame is held, so the test decides how many frames pass between two keys.
//   1. `open` from a shortcut: keys reach the list from one frame after the key on, and the arrows
//      count from the chosen option, however few frames pass between them and Enter;
//   2. keys in an open list without a frame between them add up;
//   3. `serverSearch`: until the answer to a search comes, nothing is highlighted, so Enter at
//      once never chooses a hit of the search before; it sends the search without the pause,
//      also when the search before had no hits.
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
import Json.Decode as Decode
import Klar
import Klar.MultiSelect as MultiSelect
import Klar.Remote as Remote exposing (Remote)
import Klar.Select as Select
import Process
import Task


type alias Model =
    { priority : Select.State String
    , labels : MultiSelect.State String
    , customer : Select.State String
    , customers : Remote (List (Select.Option String))
    , people : MultiSelect.State String
    , plain : Select.State String
    , found : Remote (List (Select.Option String))
    }


type Msg
    = Priority (Select.Msg String)
    | Labels (MultiSelect.Msg String)
    | Customer (Select.Msg String)
    | Answer String
    | People (MultiSelect.Msg String)
    | Plain (Select.Msg String)
    | Found String
    | OpenPriority
    | OpenLabels


main : Program () Model Msg
main =
    Browser.element
        { init =
            \_ ->
                ( { priority = Select.init "priority" |> Select.setValue (Just "Two")
                  , labels = MultiSelect.init "labels"
                  , customer = Select.init "customer"
                  , customers = Remote.Loaded (search "")
                  , people = MultiSelect.init "people"
                  , plain = Select.init "plain"
                  , found = Remote.Loaded (search "")
                  }
                , Cmd.none
                )
        , update = update
        , view = view
        , subscriptions = \_ -> Sub.none
        }


search : String -> List (Select.Option String)
search text =
    [ "Alder Shipping", "Birch Foods", "Cedar Works" ]
        |> List.filter (\name -> String.contains (String.toLower text) (String.toLower name))
        |> List.map (\name -> Select.option name name)


later : Msg -> Cmd Msg
later msg =
    Process.sleep 400 |> Task.perform (\_ -> msg)


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        Priority inner ->
            Select.update inner model.priority |> Tuple.mapBoth (\s -> { model | priority = s }) (Cmd.map Priority)

        Labels inner ->
            MultiSelect.update inner model.labels |> Tuple.mapBoth (\s -> { model | labels = s }) (Cmd.map Labels)

        Customer inner ->
            let
                ( customer, cmd ) =
                    Select.update inner model.customer
            in
            if Select.query customer /= Select.query model.customer then
                ( { model | customer = customer, customers = Remote.refresh model.customers }
                , Cmd.batch [ Cmd.map Customer cmd, later (Answer (Select.query customer)) ]
                )

            else
                ( { model | customer = customer }, Cmd.map Customer cmd )

        Answer text ->
            ( if text == Select.query model.customer then
                { model | customers = Remote.Loaded (search text) }

              else
                model
            , Cmd.none
            )

        People inner ->
            let
                ( people, cmd ) =
                    MultiSelect.update inner model.people
            in
            if MultiSelect.query people /= MultiSelect.query model.people then
                ( { model | people = people, found = Remote.refresh model.found }
                , Cmd.batch [ Cmd.map People cmd, later (Found (MultiSelect.query people)) ]
                )

            else
                ( { model | people = people }, Cmd.map People cmd )

        Plain inner ->
            Select.update inner model.plain |> Tuple.mapBoth (\s -> { model | plain = s }) (Cmd.map Plain)

        Found text ->
            ( if text == MultiSelect.query model.people then
                { model | found = Remote.Loaded (search text) }

              else
                model
            , Cmd.none
            )

        OpenPriority ->
            Select.open model.priority |> Tuple.mapBoth (\s -> { model | priority = s }) (Cmd.map Priority)

        OpenLabels ->
            MultiSelect.open model.labels |> Tuple.mapBoth (\s -> { model | labels = s }) (Cmd.map Labels)


view : Model -> Html Msg
view model =
    Html.div
        [ Attr.id "page"
        , Attr.tabindex 0
        , Attr.style "width" "320px"
        , Events.on "keydown"
            (Decode.map2 Tuple.pair (Decode.at [ "target", "id" ] Decode.string) (Decode.field "key" Decode.string)
                |> Decode.andThen
                    (\pressed ->
                        case pressed of
                            ( "page", "p" ) ->
                                Decode.succeed OpenPriority

                            ( "page", "l" ) ->
                                Decode.succeed OpenLabels

                            _ ->
                                Decode.fail "not a shortcut"
                    )
            )
        ]
        [ Klar.stylesheet
        , Select.view Priority [ Select.label "Priority", Select.options (List.map (\n -> Select.option n n) numbers) ] model.priority
        , MultiSelect.view Labels [ MultiSelect.label "Labels", MultiSelect.options (List.map (\n -> Select.option n n) numbers) ] model.labels
        , Select.view Customer [ Select.label "Customer", Select.serverSearch, Select.creatable (\text -> "new " ++ text), Select.remote model.customers ] model.customer
        , MultiSelect.view People [ MultiSelect.label "People", MultiSelect.serverSearch, MultiSelect.remote model.found ] model.people
        , Html.output [ Attr.id "values" ]
            [ Html.text
                (String.join "|"
                    [ Maybe.withDefault "" (Select.value model.priority)
                    , String.join "," (MultiSelect.values model.labels)
                    , Maybe.withDefault "" (Select.value model.customer)
                    , String.join "," (MultiSelect.values model.people)
                    ]
                )
            ]
        , Html.output [ Attr.id "queries" ] [ Html.text (Select.query model.customer ++ "|" ++ MultiSelect.query model.people ++ "|" ++ Select.query model.plain) ]
        , Select.view Plain [ Select.label "Plain", Select.serverSearch, Select.remote (Remote.Loaded []) ] model.plain
        ]


numbers : List String
numbers =
    [ "One", "Two", "Three", "Four", "Five" ]
`;

// Elm takes requestAnimationFrame when main.js loads, so it is replaced before that.
const page = '<!DOCTYPE html><html><head><meta charset="utf-8"><title>Fast keys</title></head>'
  + '<body><div id="app"></div><script>'
  + 'const real = window.requestAnimationFrame.bind(window); let held = null;'
  + 'window.requestAnimationFrame = f => held ? held.push(f) : real(f);'
  + 'window.hold = () => { held = held || []; };'
  // one frame: what the page asked for up to now, and nothing it asks for during it
  + 'window.frame = () => { const all = held; held = []; all.forEach(f => f(performance.now())); };'
  + 'window.release = () => new Promise(done => { const all = held || []; held = null; real(t => { all.forEach(f => f(t)); real(() => real(done)); }); });'
  + '</script><script src="main.js"></script>'
  + '<script>Elm.Main.init({ node: document.getElementById("app") });</script></body></html>';

function build() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-select-keys-'));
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

test('select: keys faster than the page is drawn', { timeout: 300000 }, async t => {
  const dir = build();
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const server = await serve(dir);
  t.after(() => new Promise(resolve => server.close(resolve)));
  const b = await browser({ waitMs: 20000, commandMs: 30000 });
  t.after(() => b.close());
  const url = `http://127.0.0.1:${server.address().port}/`;

  const frames = async n => { for (let i = 0; i < n; i += 1) await b.evaluate('frame()'); };
  const values = async () => (await b.evaluate(`document.getElementById('values').textContent`)).split('|');
  const start = async () => {
    await b.navigate(url);
    await b.wait(`!!document.getElementById('priority')`, 'the page');
    await b.evaluate(`document.getElementById('page').focus()`);
    await b.evaluate('release()');
  };
  const type = text => b.send('Input.insertText', { text });
  const active = id => b.evaluate(`(document.getElementById('${id}-search')?.getAttribute('aria-activedescendant')) || ''`);

  for (const [key, id, place, once, twice] of [['p', 'priority', 0, 'Three', 'Four'], ['l', 'labels', 1, 'Two', 'Three']]) {
    await t.test(`${id}: the field or its search box has the focus one frame after the shortcut`, async () => {
      await start();
      await b.evaluate('hold()');
      await b.key(key);
      await frames(1);
      assert.ok(await b.evaluate(`document.getElementById('${id}-anchor').contains(document.activeElement)`));
    });
    // frames after the shortcut (the page is drawn once at least), and between the next keys
    for (const first of [1, 2, 3]) {
      for (const between of [0, 1, 2]) {
        await t.test(`${id}: ${key}, ${first} frame(s), arrow, ${between} frame(s), Enter`, async () => {
          for (const [arrows, expected] of [[1, once], [2, twice]]) {
            await start();
            await b.evaluate('hold()');
            await b.key(key);
            await frames(first);
            for (let i = 0; i < arrows; i += 1) { await b.key('ArrowDown'); await frames(between); }
            await b.key('Enter');
            await b.evaluate('release()');
            assert.equal((await values())[place], expected, `${arrows} arrow(s)`);
          }
        });
      }
    }
  }

  // the list as it is after a search for "s" with its answer: Alder Shipping, Birch Foods, Cedar Works
  const search = async (id, text) => {
    await start();
    await b.click(`#${id}`);
    await b.wait(`document.activeElement.id === '${id}-search'`, 'the search box');
    await type(text);
    await b.wait(`!!document.querySelector('#${id}-popup [aria-busy=true]')`, 'the refresh');
    await b.wait(`!document.querySelector('#${id}-popup [aria-busy=true]')`, 'the answer');
  };
  for (const [id, place] of [['customer', 2], ['people', 3]]) {
    await t.test(`${id}: Enter before the answer of a server search chooses nothing, and searches`, async () => {
      await search(id, 's');
      assert.match(await active(id), /opt-/, 'an answered search highlights its first hit');
      await type('hip');
      await b.key('Enter');
      assert.equal((await values())[place], '');
      assert.equal(await active(id), '', 'nothing is highlighted until the answer');
      await b.wait(`document.querySelectorAll('#${id}-popup [role=option]').length === ${id === 'customer' ? 2 : 1}`, 'the answer');
      await b.wait(`(document.getElementById('${id}-search').getAttribute('aria-activedescendant') || '') !== ''`, 'the highlight');
      await b.key('Enter');
      await b.evaluate('release()');
      assert.equal((await values())[place], 'Alder Shipping');
    });
    await t.test(`${id}: the arrows still reach the old hits before the answer`, async () => {
      await search(id, 's');
      await type('h');
      await b.key('ArrowDown');
      await b.key('ArrowDown');
      await b.key('Enter');
      await b.evaluate('release()');
      // the "Create" row is the first of the customer's list
      assert.equal((await values())[place], id === 'customer' ? 'Alder Shipping' : 'Birch Foods');
    });
  }
  for (const [id, place] of [['plain', 2], ['people', 1]]) {
    await t.test(`${id}: Enter sends the search at once when the search before had no hits`, async () => {
      if (id === 'people') await search(id, 'zz');
      else {
        await start();
        await b.click('#plain');
        await b.wait(`document.activeElement.id === 'plain-search'`, 'the search box');
      }
      assert.equal(await b.evaluate(`document.querySelectorAll('#${id}-popup [role=option]').length`), 0);
      // the pause never ends, so only Enter can send the search
      await b.evaluate(`window.realTimeout = window.realTimeout || setTimeout; window.setTimeout = (f, ms) => ms === 300 ? 0 : realTimeout(f, ms)`);
      await type('q');
      await b.key('Enter');
      await b.evaluate('release()');
      assert.equal((await b.evaluate(`document.getElementById('queries').textContent`)).split('|')[place], id === 'people' ? 'zzq' : 'q');
    });
  }
  await t.test('customer: a new name and Enter at once does not choose an earlier hit; Enter after the answer creates it', async () => {
    await search('customer', 's');
    await type(' Nobody Yet');
    await b.key('Enter');
    assert.equal((await values())[2], '');
    await b.wait(`document.querySelectorAll('#customer-popup [role=option]').length === 1`, 'the answer');
    await b.wait(`(document.getElementById('customer-search').getAttribute('aria-activedescendant') || '') !== ''`, 'the highlight');
    await b.key('Enter');
    await b.evaluate('release()');
    assert.equal((await values())[2], 'new s Nobody Yet');
  });

  assert.deepEqual(b.errors, [], 'no console errors');
});
