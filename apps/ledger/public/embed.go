// Package public holds the static files of the client, embedded so that one binary serves them.
package public

import "embed"

// Files is index.html, boot.js, main.js (the Elm build, git-ignored: run `npm run build` before
// `go build`) and print.css.
//
//go:embed *.html *.js *.css
var Files embed.FS
