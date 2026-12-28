# Klar website

The human-facing introduction, component demonstrations and public documentation
for the Klar Elm library. This is one Elm application, separate from the complete
consumers in [apps/](../apps/README.md). Component fixtures illustrate visual
states locally; there is no Elm application server or dummy API layer.

From the root, `npm run dev` (or `npm start`) builds the website and four of the applications (Northstar,
Kitchen Sink, Conduit and Harbor), starts their Go servers and serves the website on `http://localhost:8000`. Application
links appear on loopback hosts. Ctrl+C stops the child processes too.

`npm run build:website` builds only the static website, with no Go requirement.
Publish `index.html`, `main.js`, `showcase.css`, `playground.js`, `AI.md`,
`klar-index.json`, `ai/` and `reference/`. The repository's Pages workflow does
this. The static site links to app source/setup; local application links are hidden.
The typed-expression compiler is a local development tool; normal component demos
and their attribute controls remain available on static hosting.

The HTML fallback links to readable generated references and machine-readable
documentation without JavaScript. The [HTTP guide](HTTP.md) describes the real
Go consumer boundary. Run `npm run check` from the repository root to verify the
website and applications together.
