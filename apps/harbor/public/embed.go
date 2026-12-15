// Package public embeds the compiled client so one binary runs anywhere with a database beside it.
// main.js is a build output: run `npm run build` before `go build`. The pattern compiles without it.
package public

import "embed"

// Files holds index.html, boot.js, main.js and print.css.
//
//go:embed *.html *.js *.css
var Files embed.FS
