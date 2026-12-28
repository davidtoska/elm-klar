// Where the page stands after a scroll command, in a real browser (CDP) on a small fixture page,
// compiled here (the Elm source is below) against src/:
//   1. VirtualList.scrollTo with an offset past the end, on a list that already stands at its end:
//      nothing scrolls, so no scroll event says where the list stands. When rows are added after
//      that, the rows inside the viewport are still drawn.
//   2. Klar.focus on a Markdown heading that is behind a sticky PageHeader (with a subtitle, an
//      action and tabs) brings it clear of the header, at 1280 and 390 px, and in a low box that
//      scrolls on the same page it brings it into view of that box.
// KLAR_LIBRARY_SRC (a path) compiles the fixture against another src/ (an older version).
// KLAR_SHOTS (a folder) saves a screenshot of each heading after focus.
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

import Array exposing (Array)
import Browser
import Html exposing (Html)
import Html.Attributes as Attr
import Klar
import Klar.AppShell as AppShell
import Klar.Button as Button
import Klar.Link as Link
import Klar.Markdown as Markdown
import Klar.PageHeader as PageHeader
import Klar.Tabs as Tabs
import Klar.VirtualList as VirtualList


type alias Model =
    { page : String, rows : Array String, log : VirtualList.State }


type Msg
    = NoOp
    | GoTo String
    | LogMsg VirtualList.Msg
    | ToTheEnd
    | Append


main : Program String Model Msg
main =
    Browser.element
        { init = \page -> ( { page = page, rows = Array.initialize 1000 line, log = VirtualList.init "log" }, Cmd.none )
        , update = update
        , view = view
        , subscriptions = \_ -> Sub.none
        }


line : Int -> String
line n =
    "Line " ++ String.fromInt n


update : Msg -> Model -> ( Model, Cmd Msg )
update msg model =
    case msg of
        NoOp ->
            ( model, Cmd.none )

        GoTo id ->
            ( model, Klar.focus id NoOp )

        LogMsg inner ->
            VirtualList.update inner model.log
                |> Tuple.mapBoth (\log -> { model | log = log }) (Cmd.map LogMsg)

        ToTheEnd ->
            VirtualList.scrollTo (toFloat (Array.length model.rows * 56)) model.log
                |> Tuple.mapBoth (\log -> { model | log = log }) (Cmd.map LogMsg)

        Append ->
            ( { model | rows = Array.append model.rows (Array.initialize 500 (\n -> line (Array.length model.rows + n))) }, Cmd.none )


view : Model -> Html Msg
view model =
    if model.page == "log" then
        Html.div []
            [ Klar.stylesheet
            , Button.view [ Button.id "end", Button.onClick ToTheEnd ] "To the end"
            , Button.view [ Button.id "append", Button.onClick Append ] "Append"
            , VirtualList.list LogMsg
                [ VirtualList.height 400 ]
                { label = "Log", items = model.rows, viewRow = Html.text }
                model.log
            ]

    else
        AppShell.view [ AppShell.brand (Html.text "Klar") ]
            [ Klar.stylesheet
            , PageHeader.view
                [ PageHeader.title "Håndbok for lageret"
                , PageHeader.subtitle "Slik tar vi imot, plukker og sender varer hver dag"
                , PageHeader.actions [ Button.view [ Button.id "go", Button.onClick (GoTo "md-section-5") ] "Gå til del 5" ]
                , PageHeader.tabs
                    (Tabs.links
                        [ Tabs.ariaLabel "Håndbok"
                        , Tabs.tabs [ Tabs.tab "text" "Tekst", Tabs.tab "history" "Historikk" ]
                        ]
                        { current = "text", href = \key -> Link.internal ("/" ++ key) }
                    )
                , PageHeader.sticky
                ]
            , Html.div [ Attr.id "low", Attr.style "height" "160px", Attr.style "overflow" "auto" ]
                [ Markdown.view [ Markdown.idPrefix "low-" ] document ]
            , Button.view [ Button.id "go-low", Button.onClick (GoTo "low-section-5") ] "In the box"
            , Markdown.view [] document
            ]


document : String
document =
    List.range 1 14
        |> List.map (\n -> "## Section " ++ String.fromInt n ++ "\n\n" ++ String.join "\n\n" (List.repeat 6 "Some words about the orders of the week and the warehouse."))
        |> String.join "\n\n"
`;

const page = '<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Scroll position</title></head>'
  + '<body style="margin:0"><div id="app"></div><script src="/main.js"></script>'
  + '<script>Elm.Main.init({ node: document.getElementById("app"), flags: location.pathname.slice(1) });</script></body></html>';

// Compiles the fixture in a temporary directory whose elm.json reads the library from src/.
function build() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-scroll-position-'));
  const website = JSON.parse(fs.readFileSync(path.join(root, 'website', 'elm.json'), 'utf8'));
  const library = path.resolve(process.env.KLAR_LIBRARY_SRC || path.join(root, 'src'));
  const elmJson = { ...website, 'source-directories': ['src', library], 'test-dependencies': { direct: {}, indirect: {} } };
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

async function frames(b) { await b.evaluate('new Promise(r => requestAnimationFrame(() => requestAnimationFrame(() => setTimeout(r, 120))))'); }

test('scroll commands leave the page where it shows what was asked for', { timeout: 180000 }, async t => {
  const dir = build();
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const server = await serve(dir);
  t.after(() => new Promise(resolve => server.close(resolve)));
  const base = `http://127.0.0.1:${server.address().port}`;
  const b = await browser({ waitMs: 20000, commandMs: 30000 });
  t.after(() => b.close());

  await t.test('VirtualList.scrollTo past the end, twice, and then more rows', async () => {
    await b.navigate(`${base}/log`);
    await b.wait(`!!document.getElementById('log')`, 'the list');
    const drawn = () => b.evaluate(`(() => {
      const box = document.getElementById('log');
      const r = box.getBoundingClientRect();
      const at = y => { const e = document.elementFromPoint(r.left + 20, y); return e && e !== box ? (e.textContent.match(/^Line \\d+$/) || [''])[0] : ''; };
      return { top: box.scrollTop, end: box.scrollHeight - box.clientHeight, rows: [0.1, 0.5, 0.9].map(part => at(r.top + r.height * part)) };
    })()`);
    await b.click('#end');
    await frames(b);
    const first = await drawn();
    assert.ok(first.top > 0 && Math.abs(first.top - first.end) <= 1, `the list stands at its end: ${JSON.stringify(first)}`);
    await b.click('#end'); // nothing scrolls this time
    await frames(b);
    await b.click('#append');
    await frames(b);
    const after = await drawn();
    assert.ok(after.end > after.top + 1000, `rows were added below: ${JSON.stringify(after)}`);
    assert.equal(after.top, first.top, 'the list did not move');
    assert.ok(after.rows.every(row => row !== ''), `the rows in view are drawn: ${JSON.stringify(after)}`);
    assert.deepEqual(after.rows, first.rows, 'they are the rows that were there');
  });

  for (const [width, height] of [[1280, 800], [390, 844], [844, 390]]) {
    await t.test(`a focused Markdown heading is clear of a sticky header with tabs at ${width} x ${height}`, async () => {
      await b.setViewport(width, height);
      await b.navigate(`${base}/text`);
      await b.wait(`!!document.getElementById('md-section-5')`, 'the text');
      const place = () => b.evaluate(`(() => {
        const h = document.getElementById('md-section-5').getBoundingClientRect();
        return { header: document.querySelector('.klar-page-header--sticky').getBoundingClientRect().bottom, top: h.top, bottom: h.bottom, active: document.activeElement.id, height: innerHeight };
      })()`);
      // The heading stands this far under the lower edge of the header, as after reading on. The
      // button is clicked by script: a mouse click by the driver first scrolls the button into view.
      for (const under of [5, 20, 45, 90]) {
        await b.evaluate(`(() => {
          document.activeElement.blur();
          const box = document.querySelector('.klar-app-shell__content');
          const header = document.querySelector('.klar-page-header--sticky');
          const heading = document.getElementById('md-section-5');
          for (let i = 0; i < 3; i++) box.scrollTop += heading.getBoundingClientRect().top - (header.getBoundingClientRect().bottom - ${under});
        })()`);
        await frames(b);
        const before = await place();
        assert.ok(Math.abs(before.header - under - before.top) <= 2, `the heading starts behind the header: ${JSON.stringify(before)}`);
        await b.evaluate(`document.getElementById('go').click()`);
        await frames(b);
        const after = await place();
        if (process.env.KLAR_SHOTS) {
          const shot = await b.send('Page.captureScreenshot', { format: 'png' });
          fs.writeFileSync(path.join(process.env.KLAR_SHOTS, `heading-${width}-${under}.png`), Buffer.from(shot.data, 'base64'));
        }
        assert.equal(after.active, 'md-section-5');
        assert.ok(after.top >= after.header && after.bottom <= after.height, `${under} px under, the heading is in view below the header: ${JSON.stringify({ before, after })}`);
      }
    });
  }

  await t.test('a heading in a low box that scrolls, on a page with a sticky header', async () => {
    await b.setViewport(390, 844);
    await b.navigate(`${base}/text`);
    await b.click('#go-low');
    await frames(b);
    const l = await b.evaluate(`(() => {
      const h = document.getElementById('low-section-5').getBoundingClientRect(), r = document.getElementById('low').getBoundingClientRect();
      return { top: h.top, bottom: h.bottom, boxTop: r.top, boxBottom: r.bottom, active: document.activeElement.id };
    })()`);
    assert.equal(l.active, 'low-section-5');
    assert.ok(l.top >= l.boxTop && l.bottom <= l.boxBottom, `the heading is in view of the box: ${JSON.stringify(l)}`);
  });

  assert.deepEqual(b.errors, [], 'no console errors');
});
