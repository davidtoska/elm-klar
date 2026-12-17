// What a Klar page puts on paper (HANDOFF B29 Harbor H19), in a real browser with the print media
// type emulated, on a small fixture compiled here against src/: an AppShell (top bar, sidebar,
// banner) around a page with a PageHeader (title, actions) and a 120-row Table limited to 300 px
// (`Table.maxHeight`), plus an open dialog box and a toast stack drawn as Klar draws their roots.
// On paper:
//   1. the PageHeader's actions are gone and its title stays; the shell's top bar, sidebar,
//      banner and skip link are gone, and the shell is no longer a box of window height: the
//      content is not cut off;
//   2. the table prints all of its rows (no height limit, no inner scroll), and the print runs to
//      more than one page;
//   3. the dialog and the toasts are not printed, and the dialog's scroll lock does not cut the page.
// The print CSS is in css/Base.css (dialogs, toasts, tables) and css/Navigation.css (the shell,
// the page header).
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
import Klar.Ids as Ids
import Klar.PageHeader as PageHeader
import Klar.Remote as Remote
import Klar.Settings as Settings
import Klar.Table as Table


type alias Row =
    { id : Int, name : String }


rows : List Row
rows =
    List.range 1 120 |> List.map (\i -> { id = i, name = "Order " ++ String.fromInt i })


main : Program () (Table.State Int) Table.Msg
main =
    Browser.document
        { init = \_ -> ( Table.init "orders", Cmd.none )
        , update = \msg state -> Table.update msg state
        , view = view
        , subscriptions = \_ -> Sub.none
        }


view : Table.State Int -> Browser.Document Table.Msg
view state =
    { title = "Print"
    , body =
        [ Klar.stylesheetFor Settings.default
        , AppShell.view
            [ AppShell.brand (Html.text "Warehouse")
            , AppShell.sidebar (Html.text "Side navigation")
            , AppShell.banner (Html.text "Demo data")
            ]
            [ PageHeader.view
                [ PageHeader.title "Pick list"
                , PageHeader.sticky
                , PageHeader.actions [ Html.span [ Attr.id "hint" ] [ Html.text "To print, press Ctrl P" ] ]
                ]
            , Table.view identity
                [ Table.columns [ Table.text (Table.columnId "name") "Order" .name [] ]
                , Table.remote (Remote.Loaded rows)
                , Table.rowId Ids.int .id
                , Table.ariaLabel "Orders"
                , Table.unpaged
                , Table.maxHeight 300
                ]
                state
            ]
        , Html.div [ Attr.class "klar-modal" ]
            [ Html.div [ Attr.class "klar-modal-lock" ] []
            , Html.div [ Attr.class "klar-modal__dialog" ] [ Html.text "An open dialog" ]
            ]
        , Html.div [ Attr.class "klar-toasts" ] [ Html.text "Saved" ]
        ]
    }
`;

const page = '<!DOCTYPE html><html><head><meta charset="utf-8"><title>Print</title></head>'
  + '<body><script src="main.js"></script><script>Elm.Main.init();</script></body></html>';

function build() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-print-'));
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

test('a Klar page on paper: no shell chrome, no dialogs or toasts, every table row', { timeout: 180000 }, async t => {
  const dir = build();
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const server = await serve(dir);
  t.after(() => new Promise(resolve => server.close(resolve)));
  const b = await browser({ waitMs: 20000, commandMs: 30000 });
  t.after(() => b.close());
  await b.navigate(`http://127.0.0.1:${server.address().port}/`);
  await b.wait(`document.querySelectorAll('.klar-table__scroll tbody tr').length === 120`, 'the table with its 120 rows');

  const screen = await b.evaluate(`(() => { const s = document.querySelector('.klar-table__scroll'); return s.scrollHeight > s.clientHeight + 1; })()`);
  assert.ok(screen, 'on screen the table scrolls inside its 300 px (the fixture is what it should be)');

  await b.send('Emulation.setEmulatedMedia', { media: 'print' });
  const paper = await b.evaluate(`(() => {
    const shown = sel => [...document.querySelectorAll(sel)].some(e => getComputedStyle(e).display !== 'none');
    const cut = e => e.scrollHeight > e.clientHeight + 1;
    const content = document.querySelector('.klar-app-shell__content');
    const scroll = document.querySelector('.klar-table__scroll');
    const last = [...scroll.querySelectorAll('tbody tr')].pop();
    return {
      bar: shown('.klar-app-shell__bar'), sidebar: shown('.klar-app-shell__sidebar'),
      banner: shown('.klar-app-shell__banner'), skip: shown('.klar-app-shell__skip'), actions: shown('.klar-page-header__actions'), title: shown('.klar-page-header__title'),
      dialog: shown('.klar-modal'), toasts: shown('.klar-toasts'),
      bodyOverflow: getComputedStyle(document.body).overflow,
      contentCut: cut(content), tableCut: cut(scroll),
      lastRowInside: last.getBoundingClientRect().bottom <= scroll.getBoundingClientRect().bottom + 1,
      shellHeight: document.querySelector('.klar-app-shell').getBoundingClientRect().height,
      windowHeight: innerHeight };
  })()`);
  await b.send('Emulation.setEmulatedMedia', { media: '' });
  console.log('print media:', JSON.stringify(paper));

  assert.equal(paper.actions, false, 'the PageHeader actions (the print hint) are not printed');
  assert.equal(paper.title, true, 'the PageHeader title is printed');
  for (const part of ['bar', 'sidebar', 'banner', 'skip']) assert.equal(paper[part], false, `the shell's ${part} is not printed`);
  assert.equal(paper.dialog, false, 'an open dialog is not printed');
  assert.equal(paper.toasts, false, 'toasts are not printed');
  assert.notEqual(paper.bodyOverflow, 'hidden', "the dialog's scroll lock is lifted on paper");
  assert.equal(paper.contentCut, false, 'the shell content is not cut off');
  assert.ok(paper.shellHeight > paper.windowHeight, `the shell grows with its page (${paper.shellHeight} px, window ${paper.windowHeight} px)`);
  assert.equal(paper.tableCut, false, 'the table has no inner scroll on paper');
  assert.ok(paper.lastRowInside, 'the last row is inside the table on paper');

  const { data } = await b.send('Page.printToPDF', { printBackground: true });
  const pages = (Buffer.from(data, 'base64').toString('latin1').match(/\/Type\s*\/Page[^s]/g) || []).length;
  console.log('PDF pages:', pages);
  assert.ok(pages >= 3, `120 rows print on several pages, got ${pages}`);
});
