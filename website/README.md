# Klar website

The human-facing introduction, component demonstrations and public documentation
for the Klar Elm library. Standalone consumer applications live in
[elm-klar-apps](https://github.com/davidtoska/elm-klar-apps), the HTTP client in
[elm-klar-api](https://github.com/davidtoska/elm-klar-api), and the Go server
library in [klar-go](https://github.com/davidtoska/klar-go).

From the repository root, `npm run dev` (or `npm start`) builds the website and
serves it on `http://localhost:8000` together with the local typed-expression
playground compiler.

`npm run build:website` builds the static website only: `index.html`, `main.js`,
`showcase.css`, `playground.js`, `AI.md`, `klar-index.json`, `ai/` and
`reference/`. The Pages workflow publishes those files on release tags.

Run `npm run check` from the repository root to verify the library and website.
