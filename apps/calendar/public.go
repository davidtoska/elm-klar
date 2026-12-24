// Package public holds the files the browser asks for, so that the server is one file (COMMON 1.16).
// They lie in the app's root, not in public/, because the launchers of the repository read them there.
package public

import "embed"

// Files has main.js when Elm was built before Go; without it the package still compiles.
//
//go:embed index.html print.css *.js
var Files embed.FS
