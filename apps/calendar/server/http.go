package main

import (
	"database/sql"
	"encoding/json"
	"errors"
	"io"
	"log"
	"net/http"
	"net/url"
	"regexp"
	"strconv"
	"strings"
	"time"
)

// K1 (klar-go) is partly done: passwords and the Problem type are klar-go's (K1a). Sessions,
// the request wrapper, idempotency, audit, lists and migrations are still the app's own:
// KLAR-GO GAP: a klar-go session ends after twelve hours whatever the application says, and it cannot
// take over a session that began before it; Northstar's last thirty days and survive an upgrade.
// Its cookie also has Path=/ always, where the frozen contract wants the prefix. What was tried,
// and what no longer stands in the way, is in plans/apps/calendar.md under K1.
type apiProblem struct {
	code            int
	reason, message string
	retryAfter      int // seconds, for a 429
}

func (e *apiProblem) Error() string { return e.message }
func apiError(code int, reason, message string) error {
	return &apiProblem{code: code, reason: reason, message: message}
}
func sendError(w http.ResponseWriter, r *http.Request, err error) {
	p := &apiProblem{code: 500, reason: "backendError", message: "Internal error"}
	if rb, ok := asRoomBusy(err); ok {
		err = legacyRoomError(rb)
	}
	if !errors.As(err, &p) {
		log.Printf("calendar: %v", err)
	}
	if p.retryAfter > 0 {
		w.Header().Set("Retry-After", strconv.Itoa(p.retryAfter))
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.Header().Set("Cache-Control", "no-store")
	w.WriteHeader(p.code)
	message := legacyText(langOf(r), p.message)
	json.NewEncoder(w).Encode(object{"error": object{"code": p.code, "message": message, "errors": []object{{"domain": "global", "reason": p.reason, "message": message}}}})
}

type application struct {
	store                                   *store
	assets, prefix, googleClientID          string
	demo                                    bool
	googleSecret, googleRedirect, googleKey string
	googleAPI, googleTokenURL               string
	now                                     func() time.Time // set by --clock; nil means the real clock
	extra                                   []route          // routes added by tests (routes.go)
	signIn                                  signInThrottle
	visitors                                visitorThrottle
}

type request struct {
	tx      *sql.Tx // the legacy calendar routes' transaction (events are read and written through it)
	d       *state
	u       *user
	r       *http.Request
	parts   []string
	body    object
	changed bool
	event   *legacyTouch // the event the request wrote, if it wrote one (legacy_guard.go)
	cookie  *http.Cookie
}

// securityHeaders are set on every answer (COMMON 1.16). There is no Origin check: the
// app is mounted behind the website proxy, which forwards the page's Origin (plan 6).
func securityHeaders(w http.ResponseWriter) {
	h := w.Header()
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("Referrer-Policy", "same-origin")
	h.Set("X-Frame-Options", "DENY")
	h.Set("Cross-Origin-Opener-Policy", "same-origin")
	h.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
	h.Set("Content-Security-Policy", "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'")
}

// staticFiles is the explicit list served from the binary or the --assets directory (serveFile).
var staticFiles = map[string]string{"/": "index.html", "/index.html": "index.html", "/main.js": "main.js", "/boot.js": "boot.js", "/print.css": "print.css"}

func (a *application) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	securityHeaders(w)
	path := r.URL.EscapedPath()
	if a.prefix != "" {
		if path == a.prefix {
			http.Redirect(w, r, a.prefix+"/", http.StatusFound)
			return
		}
		if !strings.HasPrefix(path, a.prefix+"/") {
			sendError(w, r, apiError(404, "notFound", "Not Found"))
			return
		}
		path = strings.TrimPrefix(path, a.prefix)
	}
	if r.Method == "GET" && path == "/favicon.ico" {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	if file, ok := staticFiles[path]; ok && r.Method == "GET" {
		a.serveFile(w, r, file)
		return
	}
	r = a.withLanguage(r)
	if a.serveAPI(w, r, path) {
		return
	}
	parts := strings.Split(strings.TrimPrefix(path, "/"), "/")
	for i, p := range parts {
		decoded, err := url.PathUnescape(p)
		if err != nil {
			sendError(w, r, apiError(400, "invalid", "Invalid path."))
			return
		}
		parts[i] = decoded
	}
	q := &request{r: r, parts: parts, body: object{}}
	if r.Method == "POST" || r.Method == "PUT" || r.Method == "PATCH" {
		raw, readErr := io.ReadAll(http.MaxBytesReader(w, r.Body, 50*1024*1024))
		if readErr != nil {
			var tooLarge *http.MaxBytesError
			if errors.As(readErr, &tooLarge) {
				sendError(w, r, apiError(413, "tooLarge", "The request is too large."))
			} else {
				sendError(w, r, readErr)
			}
			return
		}
		if len(raw) > 0 {
			if err := json.Unmarshal(raw, &q.body); err != nil || q.body == nil {
				sendError(w, r, apiError(400, "parseError", "Parse Error"))
				return
			}
		}
	}
	if len(parts) >= 2 && parts[0] == "api" && parts[1] == "workplace" {
		a.serveWorkplace(w, q)
		return
	}
	if len(parts) >= 2 && parts[0] == "api" && (parts[1] == "connections" || parts[1] == "collaboration") {
		a.serveConnections(w, q)
		return
	}
	tx, err := a.store.db.Begin()
	if err != nil {
		sendError(w, r, err)
		return
	}
	defer tx.Rollback()
	d, err := a.store.cachedState(tx)
	if err != nil {
		sendError(w, r, err)
		return
	}
	q.d, q.tx = d, tx
	if cookie, err := r.Cookie(sessionCookie); err == nil {
		email, err := sessionUser(tx, cookie.Value, a.sessionSince())
		if err != nil {
			sendError(w, r, err)
			return
		}
		if email != "" {
			q.u = d.findUser(email)
		}
	}
	public := path == "/config.json" || path == "/healthz" || path == "/auth/login" || path == "/auth/register" || path == "/auth/demo" || path == "/auth/logout"
	if !public && q.u == nil {
		sendError(w, r, apiError(401, "authError", "Sign in first."))
		return
	}
	if q.u != nil {
		if err = requireLegacy(tx, q.u.Email, r.Method, parts); err != nil {
			sendError(w, r, err)
			return
		}
	}
	scope := idempotencyScope(q)
	key := r.Header.Get(idempotencyHeader)
	if scope != "" {
		rp, e := findReplay(tx, key, scope)
		if e != nil {
			sendError(w, r, e)
			return
		}
		if rp != nil {
			writeReplay(w, rp)
			return
		}
	}
	result, err := a.route(q)
	if err == nil && q.changed {
		err = saveState(tx, d)
	}
	if err == nil && q.changed && q.u != nil && r.Method != "GET" && legacyCalendarWrite(path) {
		err = a.auditLegacy(tx, q, path, key)
	}
	var encoded []byte
	status := 0
	if err == nil && scope != "" {
		if encoded, status = encodeResult(result); status != 0 {
			err = storeReplay(tx, key, scope, status, encoded)
		}
	}
	if err == nil {
		err = tx.Commit()
	}
	if err != nil {
		sendError(w, r, err)
		return
	}
	if q.cookie != nil {
		http.SetCookie(w, q.cookie)
	}
	w.Header().Set("Cache-Control", "no-store")
	if result == nil {
		w.WriteHeader(http.StatusNoContent)
		return
	}
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	json.NewEncoder(w).Encode(result)
}

func (a *application) session(q *request, u *user) error {
	var active int
	if err := q.tx.QueryRow("SELECT active FROM work_employees WHERE email=?", u.Email).Scan(&active); err == nil && active == 0 {
		return apiError(403, "accountInactive", (&Ctx{lang: langOf(q.r)}).say("accountInactive"))
	}
	if err := ensureEmployee(q.tx, u); err != nil {
		return err
	}
	token := newID() + newID()
	if err := insertSession(q.tx, token, u.Email, a.clock().Unix()); err != nil {
		return err
	}
	q.changed = true
	q.cookie = a.cookieOf(token, int(sessionAge.Seconds()))
	return nil
}
func requireRole(c *calendar, u *user, minimum string) (string, error) {
	if c == nil {
		return "", apiError(404, "notFound", "Not Found")
	}
	role := roleOf(c, u)
	if roleRank[role] < roleRank[minimum] {
		if roleRank[role] == 0 {
			return "", apiError(404, "notFound", "Not Found")
		}
		return "", apiError(403, "forbidden", "Forbidden")
	}
	return role, nil
}

var emailPattern = regexp.MustCompile(`^[^@\s]+@[^@\s]+\.[^@\s]+$`)
var shareEmailPattern = regexp.MustCompile(`^[^@\s]+@[^@\s]+$`)
