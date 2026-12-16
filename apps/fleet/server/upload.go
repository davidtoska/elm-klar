package main

import (
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"mime"
	"mime/multipart"
	"net/http"
	"strconv"
	"strings"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// KLAR-GO GAP: multipart key over the parts. klar-go's change path takes a JSON body of at
// most 1 MiB and keys a repeat over method, path and that body; a proof file is a multipart
// body of up to 6 MiB whose key must be over the parts (the boundary differs between two
// attempts). So an upload route is served here, before klar sees the request, on klar's own
// tables (klar_sessions, klar_idempotency, klar_audit) and with klar's answer shapes. This
// file is the only code of Fleet that opens a change by itself.

// part is one part of a multipart upload, in the order it was sent.
type part struct {
	Name, Filename string
	Data           []byte
}

// uploadCtx is one upload: the transaction, the user and the parts already read.
type uploadCtx struct {
	r      *http.Request
	db     DB
	u      *user
	at     time.Time
	key    string
	parts  []part
	status int
	done   bool // an audit row was written
}

type uploadHandler func(c *uploadCtx) (any, error)

type uploadRoute struct{ pattern, permission string }

func (s *Server) upload(pattern, permission string, maxBytes int64, h uploadHandler) {
	s.upTable = append(s.upTable, uploadRoute{pattern, permission})
	s.uploads.HandleFunc(pattern, func(w http.ResponseWriter, r *http.Request) { s.serveUpload(w, r, permission, maxBytes, h) })
}

func (c *uploadCtx) pathID(name string) (int64, error) {
	id, err := strconv.ParseInt(c.r.PathValue(name), 10, 64)
	if err != nil || id < 1 {
		return 0, notFound()
	}
	return id, nil
}

// audit writes the same row as klar.Ctx.Audit.
func (c *uploadCtx) audit(action, entity string, id int64, summary string, detail any) error {
	c.done = true
	raw := "{}"
	if detail != nil {
		b, err := json.Marshal(detail)
		if err != nil {
			return err
		}
		raw = string(b)
	}
	_, err := c.db.Exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key) VALUES(?,?,?,?,?,?,?,?,?)`,
		stamp(c.at), c.u.ID, c.u.Name, action, entity, id, summary, raw, c.key)
	return err
}

func (s *Server) serveUpload(w http.ResponseWriter, r *http.Request, permission string, maxBytes int64, h uploadHandler) {
	h2 := w.Header()
	h2.Set("X-Content-Type-Options", "nosniff")
	h2.Set("Referrer-Policy", "same-origin")
	h2.Set("X-Frame-Options", "DENY")
	h2.Set("Cross-Origin-Opener-Policy", "same-origin")
	h2.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
	h2.Set("Content-Security-Policy", "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'")
	h2.Set("Cache-Control", "no-store")
	lang := languageOf(r)
	fail := func(err error) {
		p, ok := asProblem(err, func(en, nb string) string { return pick(lang, en, nb) }).(*klar.Problem)
		if !ok {
			log.Printf("fleet: %s %s: %v", r.Method, r.URL.Path, err)
			p = &klar.Problem{Status: 500, Code: "internal", Message: pick(lang, "The server could not complete the request.", "Tjeneren klarte ikke å fullføre forespørselen.")}
		}
		if p.Fields == nil {
			p.Fields = map[string]string{}
		}
		h2.Set("Content-Type", "application/json; charset=utf-8")
		w.WriteHeader(p.Status)
		_ = json.NewEncoder(w).Encode(p)
	}
	u, err := s.uploader(r, permission)
	if err != nil {
		fail(err)
		return
	}
	if origin := r.Header.Get("Origin"); origin != "" && !strings.HasSuffix(origin, "//"+r.Host) {
		fail(apiError(403, "forbidden", "The request origin does not match.", "Opprinnelsen til forespørselen stemmer ikke."))
		return
	}
	key := r.Header.Get("Idempotency-Key")
	if key == "" || len(key) > 120 {
		fail(apiError(400, "idempotencyKeyRequired", "Writes need an Idempotency-Key header of 1 to 120 characters.", "Endringer trenger en Idempotency-Key på 1 til 120 tegn."))
		return
	}
	parts, err := readParts(w, r, maxBytes)
	if err != nil {
		fail(err)
		return
	}
	sum := sha256.New()
	fmt.Fprintf(sum, "%s %s\n", r.Method, r.URL.Path)
	for _, p := range parts {
		fmt.Fprintf(sum, "%d:%s|%d:%s|%d|", len(p.Name), p.Name, len(p.Filename), p.Filename, len(p.Data))
		sum.Write(p.Data)
	}
	hash := hex.EncodeToString(sum.Sum(nil))
	tx, err := s.store.db.Begin()
	if err != nil {
		fail(err)
		return
	}
	defer tx.Rollback()
	var oldHash, oldBody string
	var oldStatus int
	err = tx.QueryRow(`SELECT body_hash,status,body FROM klar_idempotency WHERE user_id=? AND key=?`, u.ID, key).Scan(&oldHash, &oldStatus, &oldBody)
	if err == nil {
		if oldHash != hash {
			e := apiError(422, "idempotencyKeyReused", "This Idempotency-Key was used for a different request.", "Denne Idempotency-Key er brukt for en annen forespørsel.")
			e.Fields["Idempotency-Key"], e.FieldsNB["Idempotency-Key"] = "Use a new key.", "Bruk en ny nøkkel."
			fail(e)
			return
		}
		h2.Set("Idempotent-Replay", "true")
		writeStored(w, oldStatus, oldBody)
		return
	}
	if !errors.Is(err, sql.ErrNoRows) {
		fail(err)
		return
	}
	c := &uploadCtx{r: r, db: tx, u: u, at: s.now(), key: key, parts: parts, status: http.StatusOK}
	out, err := h(c)
	if err == nil && !c.done {
		err = c.audit("request.write", "request", 0, r.Method+" "+r.URL.Path, nil)
	}
	if err != nil {
		fail(err)
		return
	}
	raw := "null"
	if c.status != http.StatusNoContent {
		b, err := json.Marshal(out)
		if err != nil {
			fail(err)
			return
		}
		raw = string(b)
	}
	if _, err = tx.Exec(`INSERT INTO klar_idempotency(user_id,key,method,path,body_hash,status,body,at) VALUES(?,?,?,?,?,?,?,?)`,
		u.ID, key, r.Method, r.URL.Path, hash, c.status, raw, stamp(c.at)); err == nil {
		err = tx.Commit()
	}
	if err != nil {
		fail(err)
		return
	}
	writeStored(w, c.status, raw)
}

func writeStored(w http.ResponseWriter, status int, body string) {
	if status == http.StatusNoContent {
		w.WriteHeader(status)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	_, _ = io.WriteString(w, body)
}

// uploader is the signed-in user of the request, who must hold the permission.
func (s *Server) uploader(r *http.Request, permission string) (*user, error) {
	cookie, err := r.Cookie("fleet_session")
	if err != nil || cookie.Value == "" {
		return nil, apiError(401, "unauthenticated", "Sign in to continue.", "Logg inn for å fortsette.")
	}
	sum := sha256.Sum256([]byte(cookie.Value))
	var id int64
	var expires string
	err = s.store.db.QueryRow(`SELECT user_id,expires_at FROM klar_sessions WHERE token_hash=?`, hex.EncodeToString(sum[:])).Scan(&id, &expires)
	if err == nil && expires > stamp(s.now()) {
		var u *user
		if u, err = loadUser(s.store.db, id); err == nil {
			if permission != anySignedIn && !u.Can(permission) {
				return nil, apiError(403, "forbidden", "Your role may not do this. It needs "+permission+".", "Rollen din har ikke lov til dette. Det krever "+permission+".")
			}
			return u, nil
		}
	}
	if err != nil && !errors.Is(err, sql.ErrNoRows) {
		return nil, err
	}
	return nil, apiError(401, "unauthenticated", "Your session has ended. Sign in again.", "Økten er avsluttet. Logg inn på nytt.")
}

// readParts reads the multipart body: its parts in the order sent, at most maxBytes in all.
func readParts(w http.ResponseWriter, r *http.Request, maxBytes int64) ([]part, error) {
	media, params, _ := mime.ParseMediaType(r.Header.Get("Content-Type"))
	if media != "multipart/form-data" || params["boundary"] == "" {
		return nil, apiError(415, "unsupportedMedia", "Send the file as multipart/form-data.", "Send filen som multipart/form-data.")
	}
	reader := multipart.NewReader(http.MaxBytesReader(w, r.Body, maxBytes), params["boundary"])
	var parts []part
	for {
		p, err := reader.NextPart()
		if err == io.EOF {
			return parts, nil
		}
		if err == nil {
			var data []byte
			if data, err = io.ReadAll(p); err == nil {
				parts = append(parts, part{Name: p.FormName(), Filename: p.FileName(), Data: data})
				continue
			}
		}
		var tooBig *http.MaxBytesError
		if errors.As(err, &tooBig) {
			return nil, apiError(413, "payloadTooLarge", "The request is too large.", "Forespørselen er for stor.")
		}
		return nil, apiError(400, "badRequest", "The request body could not be read.", "Forespørselen kunne ikke leses.")
	}
}
