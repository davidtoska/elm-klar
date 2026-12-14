package main

import (
	"io/fs"
	"net/http"
	"os"
	"path"
	"strings"

	"klar-console/public"
)

// staticFiles serves the client: the embedded files, or the directory --public names (so the
// Elm build can be reloaded without rebuilding Go). A path that is no file answers index.html
// and Elm routes it; a path under /api/ or /v1/ that no route took stays a JSON 404.
func staticFiles(dir string) http.HandlerFunc {
	var files fs.FS = public.Files
	if dir != "" {
		files = os.DirFS(dir)
	}
	return func(w http.ResponseWriter, r *http.Request) {
		if strings.HasPrefix(r.URL.Path, "/api/") || strings.HasPrefix(r.URL.Path, "/v1/") ||
			(r.Method != http.MethodGet && r.Method != http.MethodHead) {
			writeProblem(w, fail(404, "notFound", "Not found."))
			return
		}
		name := strings.TrimPrefix(path.Clean("/"+r.URL.Path), "/")
		if info, err := fs.Stat(files, name); name == "" || err != nil || info.IsDir() {
			name = "index.html"
		}
		switch path.Ext(name) {
		case ".js":
			w.Header().Set("Content-Type", "text/javascript; charset=utf-8")
		case ".css":
			w.Header().Set("Content-Type", "text/css; charset=utf-8")
		case ".html":
			w.Header().Set("Content-Type", "text/html; charset=utf-8")
		}
		http.ServeFileFS(w, r, files, name)
	}
}
