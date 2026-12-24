// Klar.DescriptionList.values in a real browser, on a small fixture page compiled here against src/:
//   1. a tag that is wider than the list is cut with an ellipsis: nothing runs out of the list,
//      at 390 px and in a 220 px box;
//   2. a value that draws nothing (Html.text "") takes no gap.
import assert from 'node:assert/strict';
import { spawnSync } from 'node:child_process';
import fs from 'node:fs';
import os from 'node:os';
import http from 'node:http';
import path from 'node:path';
import { test } from 'node:test';
import { fileURLToPath } from 'node:url';
import { browser } from './lib/browser.mjs';
import { elmBinary } from './lib/elm-compiler.mjs';

const root = fileURLToPath(new URL('../', import.meta.url));

const main = String.raw`module Main exposing (main)

import Html
import Html.Attributes as Attr
import Klar
import Klar.Badge as Badge
import Klar.DescriptionList as DescriptionList
import Klar.Tag as Tag


main : Html.Html msg
main =
    Html.div []
        [ Klar.stylesheet
        , Html.div [ Attr.id "wide" ] [ facts ]
        , Html.div [ Attr.id "narrow", Attr.style "width" "220px" ] [ facts ]
        ]


facts : Html.Html msg
facts =
    DescriptionList.view []
        [ DescriptionList.values "Scopes" [ Tag.view [] (String.repeat 5 "warehouse-orders"), Tag.view [] "Short" ]
        , DescriptionList.values "Tags" [ Html.text "", Badge.view [] "Two" ]
        ]
`;

const page = '<!DOCTYPE html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width"><title>Description list</title></head>'
  + '<body><div id="app"></div><script src="main.js"></script>'
  + '<script>Elm.Main.init({ node: document.getElementById("app") });</script></body></html>';

// Compiles the fixture in a temporary directory whose elm.json reads the library from src/.
function build() {
  const dir = fs.mkdtempSync(path.join(os.tmpdir(), 'klar-description-list-'));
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

test('DescriptionList.values keeps its values inside the list', { timeout: 120000 }, async t => {
  const dir = build();
  t.after(() => fs.rmSync(dir, { recursive: true, force: true }));
  const server = http.createServer((request, response) => {
    const file = new URL(request.url, 'http://localhost').pathname === '/main.js' ? 'main.js' : 'index.html';
    response.writeHead(200, { 'Content-Type': `text/${file.endsWith('.js') ? 'javascript' : 'html'}; charset=utf-8` });
    response.end(fs.readFileSync(path.join(dir, file)));
  });
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise(resolve => server.close(resolve)));
  const b = await browser();
  t.after(() => b.close());
  await b.send('Emulation.setDeviceMetricsOverride', { width: 390, height: 800, deviceScaleFactor: 1, mobile: false });
  await b.navigate(`http://127.0.0.1:${server.address().port}/`);
  await b.wait(`document.querySelectorAll('.klar-tag').length === 4`, 'the lists');
  if (process.env.KLAR_SHOT) fs.writeFileSync(process.env.KLAR_SHOT, Buffer.from((await b.send('Page.captureScreenshot')).data, 'base64'));

  assert.deepEqual(await b.evaluate('(() => { const e = document.documentElement; return e.scrollWidth - e.clientWidth; })()'), 0, 'the page does not scroll sideways');
  for (const id of ['wide', 'narrow']) {
    const m = await b.evaluate(`(() => {
      const box = document.getElementById('${id}'), r = e => e.getBoundingClientRect();
      const [long, short] = box.querySelectorAll('.klar-tag'), text = long.querySelector('.klar-tag__label');
      return { list: r(box).width, long: r(long).width, cut: text.scrollWidth > text.clientWidth, short: r(short).width, indent: r(box.querySelector('.klar-badge')).left - r(box).left };
    })()`);
    assert.ok(m.long <= m.list + 0.5, `${id}: the long tag stays inside the list: ${JSON.stringify(m)}`);
    assert.equal(m.cut, true, `${id}: the long tag is cut`);
    assert.ok(m.short < 100, `${id}: a short tag keeps its own width: ${JSON.stringify(m)}`);
    assert.ok(Math.abs(m.indent) < 0.5, `${id}: an empty value takes no gap: ${JSON.stringify(m)}`);
  }
});
