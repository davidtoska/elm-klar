package klar

import (
	"bytes"
	"mime/multipart"
	"net/http"
	"net/http/httptest"
	"net/textproto"
	"strings"
	"testing"
)

// uploadHarness is the test application with an upload route that keeps its file in a
// table, and answers what it was given.
func uploadHarness(t *testing.T) *harness {
	h := newHarness(t)
	if _, err := h.app.DB().Exec(`CREATE TABLE files(id INTEGER PRIMARY KEY, order_id INTEGER NOT NULL, name TEXT NOT NULL, kind TEXT NOT NULL, body BLOB NOT NULL)`); err != nil {
		t.Fatal(err)
	}
	h.app.Upload("POST /api/orders/{id}/files", "order.write", 2<<20, func(c *Ctx[*user]) (any, error) {
		id, err := c.PathID("id")
		if err != nil {
			return nil, err
		}
		var file Part
		var seen []string
		for _, p := range c.Parts() {
			seen = append(seen, p.Name+"|"+p.Filename+"|"+p.Type)
			if p.Name == "file" && p.Filename != "" {
				file = p
			}
		}
		if len(file.Body) == 0 {
			return nil, c.Invalid("file", "Choose a file.", "Velg en fil.")
		}
		kind := http.DetectContentType(file.Body)
		res, err := c.DB.Exec(`INSERT INTO files(order_id,name,kind,body) VALUES(?,?,?,?)`, id, file.Filename, kind, file.Body)
		if err != nil {
			return nil, err
		}
		fid, _ := res.LastInsertId()
		c.Status = http.StatusCreated
		return map[string]any{"id": fid, "kind": kind, "size": len(file.Body), "parts": seen}, c.Audit("file.upload", "file", fid, "Uploaded "+file.Filename, nil)
	})
	h.signIn("ada@example.com")
	return h
}

// part is a part to send: a field when filename is "".
type part struct{ name, filename, ctype, body string }

// multipartBody writes the parts with a boundary of its own, as a browser does on every
// attempt.
func multipartBody(t *testing.T, parts ...part) (string, string) {
	t.Helper()
	var buf bytes.Buffer
	w := multipart.NewWriter(&buf)
	for _, p := range parts {
		hdr := textproto.MIMEHeader{}
		disposition := `form-data; name="` + p.name + `"`
		if p.filename != "" {
			disposition += `; filename="` + p.filename + `"`
		}
		hdr.Set("Content-Disposition", disposition)
		if p.ctype != "" {
			hdr.Set("Content-Type", p.ctype)
		}
		pw, err := w.CreatePart(hdr)
		if err != nil {
			t.Fatal(err)
		}
		_, _ = pw.Write([]byte(p.body))
	}
	if err := w.Close(); err != nil {
		t.Fatal(err)
	}
	return buf.String(), w.FormDataContentType()
}

func (h *harness) upload(key string, parts ...part) answer {
	h.t.Helper()
	body, ctype := multipartBody(h.t, parts...)
	return h.call("POST", "/api/orders/1/files", body, "Content-Type", ctype, "Idempotency-Key", key)
}

func TestUploadReplayAndReuse(t *testing.T) {
	h := uploadHarness(t)
	photo := part{"file", "proof.png", "image/png", "\x89PNG\r\n\x1a\nPIXELS"}
	note := part{"note", "", "", "left at the door"}

	first := h.upload("u1", note, photo)
	first.expect(t, 201, "")
	if first.json["kind"] != "image/png" || first.json["size"] != float64(len(photo.body)) {
		t.Fatalf("first upload: %s", first.body)
	}
	if got := first.body; !strings.Contains(got, `"note||"`) || !strings.Contains(got, `"file|proof.png|image/png"`) {
		t.Fatalf("parts in order with name, file name and type: %s", got)
	}

	// The same parts under a new boundary and the same key: the first answer, nothing new.
	again := h.upload("u1", note, photo)
	if again.status != 201 || again.body != first.body || again.header.Get("Idempotent-Replay") != "true" {
		t.Fatalf("replay: %d %s %v", again.status, again.body, again.header)
	}
	if n := h.count(`SELECT COUNT(*) FROM files`); n != 1 {
		t.Fatalf("files after a replay: %d", n)
	}
	if n := h.count(`SELECT COUNT(*) FROM klar_audit WHERE action='file.upload' AND idempotency_key='u1'`); n != 1 {
		t.Fatalf("audit rows: %d", n)
	}

	// Other bytes, another file name, another type, another field or another order: each is
	// another request under that key.
	for _, parts := range [][]part{
		{note, {"file", "proof.png", "image/png", "\x89PNG\r\n\x1a\nOTHER"}},
		{note, {"file", "other.png", "image/png", photo.body}},
		{note, {"file", "proof.png", "image/jpeg", photo.body}},
		{{"note", "", "", "left with neighbour"}, photo},
		{photo, note},
		{photo},
	} {
		h.upload("u1", parts...).expect(t, 422, "idempotencyKeyReused")
	}
	if n := h.count(`SELECT COUNT(*) FROM files`); n != 1 {
		t.Fatalf("files after reuse: %d", n)
	}
}

func TestUploadChecks(t *testing.T) {
	h := uploadHarness(t)
	photo := part{"file", "proof.png", "image/png", "\x89PNG\r\n\x1a\nPIXELS"}

	// Over the route's own limit: 413, nothing kept.
	big := part{"file", "big.bin", "application/octet-stream", strings.Repeat("x", 2<<20)}
	h.upload("big", big).expect(t, 413, "payloadTooLarge")
	// Under it, and over the 1 MiB of a JSON route: taken.
	h.upload("mid", part{"file", "mid.bin", "", strings.Repeat("y", 3<<19)}).expect(t, 201, "")
	// A JSON route keeps its 1 MiB.
	h.call("POST", "/api/orders", `{"number":"`+strings.Repeat("9", 3<<19)+`"}`, "Idempotency-Key", "j").expect(t, 413, "payloadTooLarge")

	h.call("POST", "/api/orders/1/files", `{"file":"x"}`, "Idempotency-Key", "json").expect(t, 415, "unsupportedMedia")
	h.call("POST", "/api/orders/1/files", "--x\r\nbroken", "Content-Type", "multipart/form-data; boundary=x", "Idempotency-Key", "bad").expect(t, 400, "badRequest")
	body, ctype := multipartBody(t, photo)
	h.call("POST", "/api/orders/1/files", body, "Content-Type", ctype).expect(t, 400, "idempotencyKeyRequired")
	h.call("POST", "/api/orders/1/files", body, "Content-Type", ctype, "Idempotency-Key", "o", "Origin", "https://evil.test").expect(t, 403, "forbidden")

	// At most 100 parts, however small; the key is checked before the body is read.
	many := make([]part, 101)
	for i := range many {
		many[i] = part{"n", "", "", ""}
	}
	h.upload("many", many...).expect(t, 413, "payloadTooLarge")
	h.upload("hundred", many[:100]...).expect(t, 422, "validation")
	body, ctype = multipartBody(t, big)
	h.call("POST", "/api/orders/1/files", body, "Content-Type", ctype).expect(t, 400, "idempotencyKeyRequired")

	// Decode on an upload is the program's mistake.
	h.app.Upload("POST /api/decode", "order.write", 1<<20, func(c *Ctx[*user]) (any, error) {
		var v struct{}
		return nil, c.Decode(&v)
	})
	body, ctype = multipartBody(t, photo)
	h.call("POST", "/api/decode", body, "Content-Type", ctype, "Idempotency-Key", "dec").expect(t, 500, "internal")

	// A refusal stores nothing: the same key with the file then goes through.
	h.upload("fix", part{"note", "", "", "no file"}).expect(t, 422, "validation")
	h.upload("fix", photo).expect(t, 201, "")
	if n := h.count(`SELECT COUNT(*) FROM files`); n != 2 {
		t.Fatalf("files: %d", n)
	}

	// The permission is the route's, and a signed-out request reads no body.
	h.signIn("vera@example.com")
	h.upload("v", photo).expect(t, 403, "forbidden")
	h.cookie = nil
	h.upload("anon", photo).expect(t, 401, "")

	var kind string
	for _, r := range h.app.Routes() {
		if r.Pattern == "/api/orders/{id}/files" {
			kind = r.Kind
		}
	}
	if kind != "upload" {
		t.Fatalf("route kind %q", kind)
	}
}

// TestUploadOverTheWire sends an upload through a real server, where the read deadline is
// set.
func TestUploadOverTheWire(t *testing.T) {
	h := uploadHarness(t)
	server := httptest.NewServer(h.app)
	defer server.Close()
	body, ctype := multipartBody(t, part{"file", "a.png", "image/png", "\x89PNG\r\n\x1a\nPIXELS"})
	r, _ := http.NewRequest("POST", server.URL+"/api/orders/1/files", strings.NewReader(body))
	r.Header.Set("Content-Type", ctype)
	r.Header.Set("Idempotency-Key", "wire")
	r.AddCookie(h.cookie)
	res, err := server.Client().Do(r)
	if err != nil {
		t.Fatal(err)
	}
	res.Body.Close()
	if res.StatusCode != 201 {
		t.Fatalf("status %d", res.StatusCode)
	}
}

func TestUploadRegistration(t *testing.T) {
	h := newHarness(t)
	noop := func(c *Ctx[*user]) (any, error) { return nil, nil }
	for _, f := range []func(){
		func() { h.app.Upload("GET /api/files", "order.write", 1<<20, noop) },
		func() { h.app.Upload("POST /api/files", "order.write", 0, noop) },
		func() { h.app.Upload("POST /api/files", Public, 1<<20, noop) },
	} {
		func() {
			defer func() {
				if recover() == nil {
					t.Fatal("no panic")
				}
			}()
			f()
		}()
	}
}
