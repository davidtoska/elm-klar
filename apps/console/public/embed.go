// Package public holds the static files of the client, embedded so that one binary serves them.
package public

import "embed"

// Files is index.html, boot.js, main.js (the Elm build, git-ignored) and print.css.
//
//go:embed *.html *.js *.css
var Files embed.FS
