package klar

import (
	"bytes"
	"encoding/binary"
	"errors"
	"hash"
	"io"
	"mime"
	"mime/multipart"
	"net/http"
	"strings"
	"time"
)

// maxParts is the most parts an upload may have: a body of many empty parts would cost
// far more memory than its bytes.
const maxParts = 100

// Part is one part of an upload (App.Upload), as the client sent it.
type Part struct {
	// Name is the form field name, such as "file".
	Name string
	// Filename is the base name of the file the client gave (no directory), "" for a plain
	// field. It is the client's word: keep it only as a label, never as a path.
	Filename string
	// Type is the content type the client claims for the part ("" when none). Decide what
	// a file is by its first bytes (http.DetectContentType), never by Type or Filename.
	Type string
	// Body is the whole content of the part, decoded (a part sent quoted-printable arrives
	// as its plain bytes).
	Body []byte
}

// Upload adds a change that takes files: a route whose body is multipart/form-data. The
// handler reads the parts with Ctx.Parts; Ctx.Decode is not for it (a part that holds
// JSON is json.Unmarshal'd from its Body). The rest is a change as Route makes it: the
// session and permission, the same origin, an Idempotency-Key, one transaction with the
// audit rows and the stored answer.
//
// The body is refused before the handler runs: over maxBytes in all, or more than 100
// parts, is a 413 payloadTooLarge; another media type a 415 unsupportedMedia; a body that
// is not well-formed multipart a 400 badRequest. Every part is held in memory whole, so a
// request may take about twice maxBytes while it runs: choose maxBytes for the largest
// file the route takes, not more. A client gets 60 seconds and 5 more per MiB of maxBytes
// to send the body; a slower one is cut off.
//
// The key holds over the parts, not the raw body (a browser writes a new boundary on
// every attempt): the same parts again with the same key (names, file names, types and
// decoded bytes, in order) replay the first answer; other parts with that key are a 422
// idempotencyKeyReused. The package stores no file: the handler puts the bytes where the
// application keeps them, in a table of c.DB (so a refusal leaves nothing behind) or in a
// file of its own.
//
//	app.Upload("POST /api/orders/{id}/files", "order.write", 25<<20, func(c *klar.Ctx[*User]) (any, error) {
//		var file klar.Part
//		for _, p := range c.Parts() {
//			if p.Name == "file" && p.Filename != "" {
//				file = p
//			}
//		}
//		if len(file.Body) == 0 {
//			return nil, c.Invalid("file", "Choose a file.", "Velg en fil.")
//		}
//		kind := http.DetectContentType(file.Body)
//		...
//	})
func (a *App[U]) Upload(pattern string, permission string, maxBytes int64, h Handler[U]) {
	if strings.HasPrefix(pattern, "GET ") || strings.HasPrefix(pattern, "HEAD ") {
		panic("klar: Upload takes a change, got " + pattern)
	}
	if maxBytes <= 0 {
		panic("klar: Upload " + pattern + " needs a positive maxBytes")
	}
	a.add("upload", pattern, permission, maxBytes, h)
}

// Parts are the parts of an upload (App.Upload) in the order they were sent; nil on any
// other route.
func (c *Ctx[U]) Parts() []Part { return c.parts }

// readParts reads a multipart/form-data body of at most limit bytes and maxParts parts.
//
// A multipart form is a "simple" request a page of another site may send without asking,
// so what stops a forged upload is the SameSite cookie, the Origin check and the
// Idempotency-Key header no plain form can set: the key is checked here, before the body
// is read, and is never optional for a cookie session (only a session by header, which no
// other site can send, may leave it out; see Config.SessionHeader).
func (c *Ctx[U]) readParts(w http.ResponseWriter, limit int64) error {
	if _, err := c.idempotencyKey(); err != nil {
		return err
	}
	tooBig := func() error {
		return c.Fail(413, "payloadTooLarge", "The request body is too large.", "Forespørselen er for stor.")
	}
	media, params, err := mime.ParseMediaType(c.R.Header.Get("Content-Type"))
	if err != nil || media != "multipart/form-data" || params["boundary"] == "" {
		return c.Fail(415, "unsupportedMedia", "Send multipart/form-data.", "Send multipart/form-data.")
	}
	if c.R.ContentLength > limit {
		return tooBig()
	}
	// The server has no read timeout of its own (a long export must finish), so the upload
	// sets one: a client that sends slowly cannot hold the request open for long. Not every
	// ResponseWriter can (a test recorder); then there is none.
	rc := http.NewResponseController(w)
	_ = rc.SetReadDeadline(time.Now().Add(time.Minute + time.Duration(limit>>20)*5*time.Second))
	defer rc.SetReadDeadline(time.Time{})
	reader := multipart.NewReader(http.MaxBytesReader(w, c.R.Body, limit), params["boundary"])
	c.parts = []Part{}
	for {
		p, err := reader.NextPart()
		if err == io.EOF {
			return nil
		}
		if err == nil && len(c.parts) == maxParts {
			return tooBig()
		}
		var body []byte
		if err == nil {
			body, err = readPart(p)
		}
		if err != nil {
			var over *http.MaxBytesError
			if errors.As(err, &over) {
				return tooBig()
			}
			return c.Fail(400, "badRequest", "The request body is not valid.", "Forespørselen er ugyldig.")
		}
		c.parts = append(c.parts, Part{Name: p.FormName(), Filename: p.FileName(), Type: p.Header.Get("Content-Type"), Body: body})
	}
}

// readPart reads one part. An empty part costs no buffer (io.ReadAll starts at 512 bytes).
func readPart(p io.Reader) ([]byte, error) {
	var first [1]byte
	if _, err := io.ReadFull(p, first[:]); err == io.EOF {
		return []byte{}, nil
	} else if err != nil {
		return nil, err
	}
	var buf bytes.Buffer
	buf.WriteByte(first[0])
	_, err := buf.ReadFrom(p)
	return buf.Bytes(), err
}

// hashParts writes the parts into the request hash, each field with its length first, so
// no two different lists of parts write the same bytes.
func hashParts(sum hash.Hash, parts []Part) {
	field := func(b []byte) {
		var n [8]byte
		binary.BigEndian.PutUint64(n[:], uint64(len(b)))
		sum.Write(n[:])
		sum.Write(b)
	}
	sum.Write([]byte("multipart\n"))
	for _, p := range parts {
		field([]byte(p.Name))
		field([]byte(p.Filename))
		field([]byte(p.Type))
		field(p.Body)
	}
}
