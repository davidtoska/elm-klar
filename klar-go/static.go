package klar

import (
	"bytes"
	"compress/gzip"
	"crypto/sha256"
	"encoding/hex"
	"io/fs"
	"net/http"
	"path"
	"strconv"
	"strings"
	"sync"
	"time"
)

// gzipFrom is the smallest file worth compressing: below it the headers weigh as much.
const gzipFrom = 1024

// compressible are the extensions of the text files of a client. Images and fonts are
// compressed already.
var compressible = map[string]bool{".js": true, ".mjs": true, ".css": true, ".html": true, ".svg": true, ".json": true}

// clientFile is one file of Config.Files as it is sent.
type clientFile struct {
	size    int64
	changed time.Time
	raw     []byte
	zipped  []byte // nil when the file is not sent compressed
	text    bool   // the answer depends on Accept-Encoding
	tag     string // of the content, without quotes
}

// clientFiles keeps the files that have been asked for in memory, each compressed once. An
// embedded file never changes; one read from a directory (os.DirFS, in development) is read
// again when its size or time does.
type clientFiles struct {
	mu   sync.Mutex
	kept map[string]*clientFile
}

func (c *clientFiles) read(files fs.FS, name string) (*clientFile, error) {
	info, err := fs.Stat(files, name)
	if err != nil {
		return nil, err
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if f := c.kept[name]; f != nil && f.size == info.Size() && f.changed.Equal(info.ModTime()) {
		return f, nil
	}
	f := &clientFile{size: info.Size(), changed: info.ModTime()}
	if f.raw, err = fs.ReadFile(files, name); err != nil {
		return nil, err
	}
	sum := sha256.Sum256(f.raw)
	f.tag = hex.EncodeToString(sum[:16])
	if compressible[strings.ToLower(path.Ext(name))] && len(f.raw) >= gzipFrom {
		f.text = true
		var b bytes.Buffer
		z := gzip.NewWriter(&b)
		_, _ = z.Write(f.raw) // a bytes.Buffer never fails
		_ = z.Close()
		if b.Len() < len(f.raw) {
			f.zipped = b.Bytes()
		}
	}
	if c.kept == nil {
		c.kept = map[string]*clientFile{}
	}
	c.kept[name] = f
	return f, nil
}

// send answers with the file, compressed when the client takes that, or with a 304 when the
// client has it already.
func (f *clientFile) send(w http.ResponseWriter, r *http.Request) {
	h := w.Header()
	body, tag := f.raw, `"`+f.tag+`"`
	zip := f.zipped != nil && acceptsGzip(r.Header.Values("Accept-Encoding"))
	if zip {
		body, tag = f.zipped, `"`+f.tag+`-gz"`
	}
	if f.text {
		h.Add("Vary", "Accept-Encoding")
	}
	h.Set("ETag", tag)
	if sameTag(r.Header.Values("If-None-Match"), tag) {
		h.Del("Content-Type")
		w.WriteHeader(http.StatusNotModified)
		return
	}
	if zip {
		h.Set("Content-Encoding", "gzip")
	}
	h.Set("Content-Length", strconv.Itoa(len(body)))
	_, _ = w.Write(body)
}

// acceptsGzip reads Accept-Encoding: gzip named with a weight above 0, or covered by "*".
func acceptsGzip(headers []string) bool {
	star := false
	for _, item := range strings.Split(strings.Join(headers, ","), ",") {
		name, params, _ := strings.Cut(item, ";")
		name = strings.ToLower(strings.TrimSpace(name))
		if name != "gzip" && name != "*" {
			continue
		}
		takes := true
		if q, ok := strings.CutPrefix(strings.ToLower(strings.ReplaceAll(params, " ", "")), "q="); ok {
			n, err := strconv.ParseFloat(q, 64)
			takes = err == nil && n > 0
		}
		if name == "gzip" {
			return takes
		}
		star = takes
	}
	return star
}

// sameTag tells whether If-None-Match names the tag (compared weakly, as the header is).
func sameTag(headers []string, tag string) bool {
	for _, item := range strings.Split(strings.Join(headers, ","), ",") {
		item = strings.TrimSpace(item)
		if item == "*" || strings.TrimPrefix(item, "W/") == tag {
			return true
		}
	}
	return false
}
