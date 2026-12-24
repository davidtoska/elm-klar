package main

import (
	"io"
	"net/http"
	"os"
	"path/filepath"
	"testing"

	public "klar-calendar"
)

func TestEmbeddedFilesAndAssetsDirectory(t *testing.T) {
	for _, prefix := range []string{"", "/calendar-app"} {
		h := host(t, filepath.Join(t.TempDir(), "f.sqlite"), prefix, false, "")
		read := func(path, tag string) (int, string, http.Header) {
			request, _ := http.NewRequest("GET", h.server.URL+prefix+path, nil)
			if tag != "" {
				request.Header.Set("If-None-Match", tag)
			}
			answer, err := http.DefaultClient.Do(request)
			if err != nil {
				t.Fatal(err)
			}
			defer answer.Body.Close()
			raw, _ := io.ReadAll(answer.Body)
			return answer.StatusCode, string(raw), answer.Header
		}
		given := h.app.assets
		h.app.assets = ""
		for path, name := range map[string]string{"/": "index.html", "/boot.js": "boot.js", "/print.css": "print.css"} {
			want, err := public.Files.ReadFile(name)
			if err != nil {
				t.Fatal(err)
			}
			status, text, header := read(path, "")
			check(t, status == 200 && text == string(want), "the embedded file: "+path)
			check(t, header.Get("Cache-Control") == "no-cache" && header.Get("X-Content-Type-Options") == "nosniff", "its headers")
			status, text, _ = read(path, header.Get("ETag"))
			check(t, status == 304 && text == "", "read once, "+path+" is not sent again")
		}
		status, _, _ := read("/public.go", "")
		check(t, status != 200, "nothing outside the list")

		h.app.assets = given
		if err := os.WriteFile(filepath.Join(given, "boot.js"), []byte("// from the directory"), 0o644); err != nil {
			t.Fatal(err)
		}
		status, text, _ := read("/boot.js", "")
		check(t, status == 200 && text == "// from the directory", "--assets wins")
		status, _, _ = read("/print.css", "")
		check(t, status == 404, "and nothing is mixed in from the binary")
	}
}
