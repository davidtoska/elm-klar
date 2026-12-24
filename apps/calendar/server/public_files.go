package main

import (
	"crypto/sha256"
	"encoding/hex"
	"net/http"
	"path/filepath"

	public "klar-calendar"
)

// publicTags are the ETags of the embedded files: they have no time of change, and without a tag a
// browser would read main.js again at every visit.
var publicTags = func() map[string]string {
	tags := map[string]string{}
	for _, name := range staticFiles {
		if raw, err := public.Files.ReadFile(name); err == nil {
			sum := sha256.Sum256(raw)
			tags[name] = `"` + hex.EncodeToString(sum[:12]) + `"`
		}
	}
	return tags
}()

// serveFile answers with a file of --assets when it was given, otherwise with the embedded one.
func (a *application) serveFile(w http.ResponseWriter, r *http.Request, name string) {
	w.Header().Set("Cache-Control", "no-cache")
	if a.assets != "" {
		http.ServeFile(w, r, filepath.Join(a.assets, name))
		return
	}
	if tag := publicTags[name]; tag != "" {
		w.Header().Set("ETag", tag)
	}
	http.ServeFileFS(w, r, public.Files, name)
}
