package klar

import (
	"bytes"
	"compress/gzip"
	"io"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
	"testing/fstest"
	"time"
)

func TestClientIsCompressedAndTagged(t *testing.T) {
	h := newHarness(t)
	script := strings.Repeat("function f(){return 1}\n", 200)
	files := fstest.MapFS{
		"index.html": {Data: []byte("<!doctype html>client" + strings.Repeat(" ", 2000))},
		"app.js":     {Data: []byte(script)},
		"small.js":   {Data: []byte("1")},
		"logo.png":   {Data: bytes.Repeat([]byte("p"), 5000)},
	}
	h.app.cfg.Files = files
	unzip := func(a answer) string {
		t.Helper()
		z, err := gzip.NewReader(strings.NewReader(a.body))
		if err != nil {
			t.Fatalf("%v in %v", err, a.header)
		}
		b, _ := io.ReadAll(z)
		return string(b)
	}

	plain := h.call("GET", "/app.js", "")
	if plain.body != script || plain.header.Get("Content-Encoding") != "" || plain.header.Get("Vary") != "Accept-Encoding" || plain.header.Get("ETag") == "" {
		t.Fatalf("without Accept-Encoding: %d bytes %v", len(plain.body), plain.header)
	}
	zipped := h.call("GET", "/app.js", "", "Accept-Encoding", "gzip, deflate, br")
	if zipped.header.Get("Content-Encoding") != "gzip" || unzip(zipped) != script || len(zipped.body) >= len(script)/2 ||
		zipped.header.Get("Cache-Control") != "no-cache" || !strings.Contains(zipped.header.Get("Content-Type"), "javascript") ||
		zipped.header.Get("Vary") != "Accept-Encoding" || zipped.header.Get("ETag") == plain.header.Get("ETag") {
		t.Fatalf("with gzip: %d bytes %v", len(zipped.body), zipped.header)
	}
	for _, no := range []string{"br", "gzip;q=0", "gzip; q=0.0, *", "identity"} {
		if a := h.call("GET", "/app.js", "", "Accept-Encoding", no); a.body != script || a.header.Get("Content-Encoding") != "" {
			t.Fatalf("Accept-Encoding %q got %v", no, a.header)
		}
	}
	if a := h.call("GET", "/app.js", "", "Accept-Encoding", "br, *;q=0.5"); a.header.Get("Content-Encoding") != "gzip" {
		t.Fatalf("a star: %v", a.header)
	}
	// A 304 for each representation, by its own tag only.
	tag := zipped.header.Get("ETag")
	for _, m := range []string{tag, "W/" + tag, `"other", ` + tag, "*"} {
		a := h.call("GET", "/app.js", "", "Accept-Encoding", "gzip", "If-None-Match", m)
		if a.status != 304 || a.body != "" || a.header.Get("ETag") != tag || a.header.Get("Cache-Control") != "no-cache" || a.header.Get("Vary") != "Accept-Encoding" {
			t.Fatalf("If-None-Match %s: %d %v", m, a.status, a.header)
		}
	}
	h.call("GET", "/app.js", "", "If-None-Match", tag).expect(t, 200, "")
	h.call("GET", "/app.js", "", "If-None-Match", plain.header.Get("ETag")).expect(t, 304, "")
	// Small files and images go as they are; a deep link is index.html, never kept.
	for _, p := range []string{"/small.js", "/logo.png"} {
		if a := h.call("GET", p, "", "Accept-Encoding", "gzip"); a.header.Get("Content-Encoding") != "" || a.header.Get("Vary") != "" || a.header.Get("ETag") == "" {
			t.Fatalf("%s: %v", p, a.header)
		}
	}
	a := h.call("GET", "/orders/12", "", "Accept-Encoding", "gzip")
	if !strings.HasPrefix(unzip(a), "<!doctype html>client") || a.header.Get("Cache-Control") != "no-store" || !strings.HasPrefix(a.header.Get("Content-Type"), "text/html") {
		t.Fatalf("a deep link: %v", a.header)
	}
	// The API is never compressed.
	if a = h.call("GET", "/api/health", "", "Accept-Encoding", "gzip"); a.header.Get("Content-Encoding") != "" || a.json["app"] != "orders" {
		t.Fatalf("the API: %v", a.header)
	}
	// A file that changes on disk (os.DirFS in development) is read again.
	files["app.js"] = &fstest.MapFile{Data: []byte("new"), ModTime: time.Now()}
	if a = h.call("GET", "/app.js", ""); a.body != "new" {
		t.Fatalf("a changed file: %.40q", a.body)
	}
}

func TestClientOverTheWire(t *testing.T) {
	h := newHarness(t)
	script := strings.Repeat("function f(){return 1}\n", 200)
	h.app.cfg.Files = fstest.MapFS{"app.js": {Data: []byte(script)}}
	s := httptest.NewServer(h.app)
	defer s.Close()
	res, err := http.Get(s.URL + "/app.js") // Go's client asks for gzip and unpacks it
	if err != nil {
		t.Fatal(err)
	}
	defer res.Body.Close()
	if b, _ := io.ReadAll(res.Body); string(b) != script || !res.Uncompressed {
		t.Fatalf("%d bytes, unpacked %v", len(b), res.Uncompressed)
	}
	head, err := http.Head(s.URL + "/app.js")
	if err != nil || head.StatusCode != 200 || head.ContentLength <= 0 {
		t.Fatalf("HEAD: %v %v", head, err)
	}
}
