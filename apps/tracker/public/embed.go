// Package public holds the static files that the server embeds.
package public

import "embed"

// The pattern *.js always matches boot.js, so the server compiles before the client is built.
//
//go:embed *.html *.js *.css
var Files embed.FS
