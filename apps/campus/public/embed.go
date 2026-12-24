// Package public holds the static files that the server embeds.
package public

import "embed"

//go:embed *.html *.js *.css *.csv
var Files embed.FS
