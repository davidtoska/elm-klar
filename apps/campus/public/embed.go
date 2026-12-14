// Package public holds the static files that the server embeds.
package public

import "embed"

//go:embed *.html *.js *.css
var Files embed.FS
