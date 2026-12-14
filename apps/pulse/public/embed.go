// Package public holds the files the server serves, so `go build ./server` gives one program.
package public

import "embed"

// Files is index.html, boot.js, print.css and the Elm build main.js.
//
//go:embed *.html *.js *.css
var Files embed.FS
