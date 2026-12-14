package main

import (
	"net/http/httptest"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// A client route answers index.html, a file answers itself with a script type, a path under
// /api/ that no route took stays a JSON 404, and the headers are on every answer (COMMON 1.16).
func TestStaticFilesAndFallback(t *testing.T) {
	ts := newEmptyServer(t)
	for _, path := range []string{"/", "/tenants", "/tenants/12?sort=mrr", "/sign-in"} {
		r := ts.anon().get(path)
		if r.code != 200 || !strings.Contains(string(r.body), `<script src="/main.js">`) || !strings.HasPrefix(r.hdr.Get("Content-Type"), "text/html") {
			t.Errorf("%s: %d %s", path, r.code, r.hdr.Get("Content-Type"))
		}
		if r.hdr.Get("Content-Security-Policy") == "" || r.hdr.Get("Cache-Control") != "no-cache" {
			t.Errorf("%s: headers %v", path, r.hdr)
		}
	}
	if r := ts.anon().get("/boot.js"); r.code != 200 || !strings.HasPrefix(r.hdr.Get("Content-Type"), "text/javascript") {
		t.Errorf("boot.js: %d %s", r.code, r.hdr.Get("Content-Type"))
	}
	if r := ts.anon().get("/api/nothing-here"); r.code != 404 || !strings.Contains(string(r.body), `"code":"notFound"`) {
		t.Errorf("an unknown API path: %d %s", r.code, r.body)
	}
	if r := ts.anon().send("POST", "/tenants", nil); r.code != 404 {
		t.Errorf("a POST to a page: %d", r.code)
	}
}

// --public serves from a directory instead of the embedded files.
func TestPublicFlagServesADirectory(t *testing.T) {
	dir := t.TempDir()
	if err := os.WriteFile(filepath.Join(dir, "index.html"), []byte("<p>from disk</p>"), 0600); err != nil {
		t.Fatal(err)
	}
	cfg := testConfig(true)
	cfg.public = dir
	ts := newTestServerCfg(t, cfg)
	rec := httptest.NewRecorder()
	ts.srv.ServeHTTP(rec, httptest.NewRequest("GET", "/anything", nil))
	if rec.Code != 200 || !strings.Contains(rec.Body.String(), "from disk") {
		t.Errorf("%d %s", rec.Code, rec.Body.String())
	}
}
