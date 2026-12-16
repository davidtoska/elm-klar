package main

import (
	crand "crypto/rand"
	"database/sql"
	"encoding/json"
	"math/rand/v2"
	"net/http"
	"net/netip"
	"strings"
	"time"
)

// The /v1 API (F4, S12): the one place a bearer key signs a request in. It is not part of klar's
// /api routes (a session cookie opens nothing here, a bearer opens nothing there), so the
// Server's own ServeHTTP answers it before klar sees the request.
// KLAR-GO GAP: no way to mount a route outside /api/ or to authenticate by a key; see LIBRARY in
// the S12 report (App.Handle for a path outside /api/ and a bearer Account).

const (
	requestRetention = 7 * 24 * time.Hour
	secretLength     = len("ck_live_") + 8 + 1 + 32
)

// v1Refusals is every refusal of F4, in the order the checks run, with its status and texts.
var v1Refusals = map[string]struct {
	status int
	en, nb string
}{
	"invalidKey":        {401, "The API key is missing or not valid.", "API-nøkkelen mangler eller er ugyldig."},
	"keyRevoked":        {401, "This API key has been revoked.", "Denne API-nøkkelen er trukket tilbake."},
	"keyExpired":        {401, "This API key has expired.", "Denne API-nøkkelen har utløpt."},
	"ipNotAllowed":      {403, "This address is not on the key's allow-list.", "Denne adressen står ikke på nøkkelens tillatelsesliste."},
	"tenantSuspended":   {403, "The organisation of this key is suspended.", "Organisasjonen til denne nøkkelen er suspendert."},
	"quotaExceeded":     {429, "The plan's hard limit for API calls is reached.", "Planens faste grense for API-kall er nådd."},
	"insufficientScope": {403, "This key does not have the scope the call needs.", "Nøkkelen har ikke omfanget kallet krever."},
	"notFound":          {404, "No such route.", "Ruten finnes ikke."},
	"methodNotAllowed":  {405, "Use GET on this route.", "Bruk GET på denne ruten."},
}

// v1Route is one route of the API and the scope it needs ("" for any).
var v1Routes = map[string]string{"/v1/whoami": "", "/v1/documents": "documents.read"}

// keyRow is what a call needs to know of a key.
type keyRow struct {
	ID, TenantID         int64
	Name, Env, Prefix    string
	Scopes, IPs          []string
	Status               string
	ExpiresAt, GraceEnds string
	LastUsedAt           string
	TenantStatus         string
	TenantSlug           string
	TenantName           string
}

const keyLookup = `SELECT k.id,k.tenant_id,k.name,k.env,k.prefix,k.scopes,k.ip_allowlist,k.status,COALESCE(k.expires_at,''),COALESCE(k.grace_ends_at,''),COALESCE(k.last_used_at,''),
t.status,t.slug,t.name FROM api_keys k JOIN tenants t ON t.id=k.tenant_id WHERE `

func scanKeyRow(row *sql.Row) (*keyRow, error) {
	var k keyRow
	var scopes, ips string
	err := row.Scan(&k.ID, &k.TenantID, &k.Name, &k.Env, &k.Prefix, &scopes, &ips, &k.Status, &k.ExpiresAt, &k.GraceEnds, &k.LastUsedAt, &k.TenantStatus, &k.TenantSlug, &k.TenantName)
	k.Scopes, k.IPs = splitList(scopes), splitList(ips)
	return &k, err
}

// bearerOf reads `Authorization: Bearer <secret>`; "" when it is absent, malformed or too long
// to be a key (the value is never looked up, stored or logged then).
func bearerOf(r *http.Request) string {
	h := r.Header.Get("Authorization")
	if len(h) < 8 || !strings.EqualFold(h[:7], "Bearer ") {
		return ""
	}
	v := strings.TrimSpace(h[7:])
	if len(v) != secretLength || !strings.HasPrefix(v, "ck_") {
		return ""
	}
	return v
}

// ipAllowed is true when the allow-list is empty or holds a range with the address.
func ipAllowed(list []string, ip string) bool {
	if len(list) == 0 {
		return true
	}
	a, err := netip.ParseAddr(ip)
	if err != nil {
		return false
	}
	for _, text := range list {
		if p, err := netip.ParsePrefix(text); err == nil && p.Contains(a.Unmap()) {
			return true
		}
	}
	return false
}

// v1Verdict is the outcome of F4's checks after the key is known: "" for allowed, else a refusal code.
// The order is the one of F4: revoked or expired, address, tenant, quota (S18), scope.
func v1Verdict(db DB, k *keyRow, route string, ip string, now time.Time) string {
	at := stamp(now)
	switch {
	case k.Status == "revoked", k.Status == "rotating" && k.GraceEnds != "" && k.GraceEnds <= at:
		return "keyRevoked"
	case k.Status == "expired", k.Status == "active" && k.ExpiresAt != "" && k.ExpiresAt <= at:
		return "keyExpired"
	case !ipAllowed(k.IPs, ip):
		return "ipNotAllowed"
	case k.TenantStatus == "suspended", k.TenantStatus == "cancelled", k.TenantStatus == "pendingDeletion":
		return "tenantSuspended"
	}
	if over, _ := overHardCap(db, now, k.TenantID); over {
		return "quotaExceeded"
	}
	if need := v1Routes[route]; need != "" {
		for _, sc := range k.Scopes {
			if sc == need {
				return ""
			}
		}
		return "insufficientScope"
	}
	return ""
}

// logRequest writes the api_requests row of a call with a known key, and marks the key used (at
// most once a minute) when the call was served.
func logRequest(db DB, now time.Time, k *keyRow, method, path string, status int, code, ip string, took time.Duration) error {
	for attempt := 0; ; attempt++ {
		id, err := randomText(crand.Reader, 12)
		if err != nil {
			return err
		}
		_, err = db.Exec(`INSERT INTO api_requests(public_id,tenant_id,key_id,at,method,path,status,duration_ms,error_code,ip) VALUES(?,?,?,?,?,?,?,?,?,?)`,
			"req_"+id, k.TenantID, k.ID, stamp(now), method, path, status, took.Milliseconds(), code, ip)
		if err == nil || attempt > 3 {
			if err != nil {
				return err
			}
			break
		}
	}
	if status < 400 {
		// a served call is one api_call, in the day and the month (S18)
		if err := addUsage(db, now, k.TenantID, "api_calls", 1); err != nil {
			return err
		}
	}
	if status < 400 && (k.LastUsedAt == "" || k.LastUsedAt <= stamp(now.Add(-time.Minute))) {
		_, err := db.Exec(`UPDATE api_keys SET last_used_at=?,last_used_ip=? WHERE id=?`, stamp(now), ip, k.ID)
		return err
	}
	return nil
}

// v1Answer is the status and body of an allowed call.
func v1Answer(k *keyRow, route string, now time.Time) any {
	if route == "/v1/whoami" {
		return map[string]any{
			"key":    map[string]any{"id": k.ID, "name": k.Name, "prefix": k.Prefix, "env": k.Env, "scopes": k.Scopes},
			"tenant": map[string]any{"id": k.TenantID, "slug": k.TenantSlug, "name": k.TenantName},
			"time":   now.UTC().Format(time.RFC3339),
		}
	}
	items := []map[string]any{}
	for i, title := range []string{"Data processing agreement", "Service description", "Security overview"} {
		items = append(items, map[string]any{"id": "doc_" + itoa(k.TenantID) + "_" + itoa(int64(i+1)), "title": title, "type": "pdf"})
	}
	return map[string]any{"items": items, "total": len(items)}
}

func langNB(r *http.Request) bool {
	h := strings.ToLower(r.Header.Get("Accept-Language"))
	return strings.HasPrefix(h, "nb") || strings.HasPrefix(h, "no") || strings.HasPrefix(h, "nn")
}

func writeV1(w http.ResponseWriter, status int, body any) {
	h := w.Header()
	h.Set("Content-Type", "application/json; charset=utf-8")
	h.Set("Cache-Control", "no-store")
	h.Set("X-Content-Type-Options", "nosniff")
	w.WriteHeader(status)
	_ = json.NewEncoder(w).Encode(body)
}

func v1Problem(w http.ResponseWriter, r *http.Request, code string) {
	ref := v1Refusals[code]
	msg := ref.en
	if langNB(r) {
		msg = ref.nb
	}
	if code == "quotaExceeded" || ref.status == 429 {
		w.Header().Set("Retry-After", "3600")
	}
	writeV1(w, ref.status, map[string]any{"code": code, "message": msg, "fields": map[string]string{}})
}

// serveV1 answers a request under /v1. It never reads the session cookie and never audits.
func (s *Server) serveV1(w http.ResponseWriter, r *http.Request) {
	began := time.Now()
	route := strings.TrimSuffix(r.URL.Path, "/")
	_, known := v1Routes[route]
	secret := bearerOf(r)
	if secret == "" {
		v1Problem(w, r, "invalidKey")
		return
	}
	k, err := scanKeyRow(s.store.db.QueryRow(keyLookup+`k.secret_hash=?`, tokenHash(secret)))
	if err == sql.ErrNoRows {
		v1Problem(w, r, "invalidKey")
		return
	}
	if err != nil {
		writeV1(w, 500, map[string]any{"code": "internal", "message": "Something went wrong on the server.", "fields": map[string]string{}})
		return
	}
	now, ip := s.now(), ipOf(r)
	code := ""
	switch {
	case !known:
		code = "notFound"
	case r.Method != http.MethodGet:
		code = "methodNotAllowed"
	default:
		code = v1Verdict(s.store.db, k, route, ip, now)
	}
	status := 200
	if code != "" {
		status = v1Refusals[code].status
	}
	if err := inTx(s.store, func(tx *sql.Tx) error {
		return logRequest(tx, now, k, r.Method, r.URL.Path, status, code, ip, time.Since(began))
	}); err != nil {
		writeV1(w, 500, map[string]any{"code": "internal", "message": "Something went wrong on the server.", "fields": map[string]string{}})
		return
	}
	if code != "" {
		v1Problem(w, r, code)
		return
	}
	writeV1(w, 200, v1Answer(k, route, now))
}

// isV1 is true for a path of the key API.
func isV1(path string) bool { return path == "/v1" || strings.HasPrefix(path, "/v1/") }

// stepAPIRequest is the ticker's API traffic: one call by a key of a live organisation through the
// same checks and the same log as a real one. The secret is not known to the ticker (only its
// hash is stored), so it starts after the lookup.
func stepAPIRequest(db DB, now time.Time, rng *rand.Rand) error {
	k, err := scanKeyRow(db.QueryRow(keyLookup+`k.status IN ('active','rotating') AND k.id >= (ABS(?) % (SELECT MAX(id) FROM api_keys) + 1) ORDER BY k.id LIMIT 1`, rng.Int64()))
	if err == sql.ErrNoRows {
		return nil
	}
	if err != nil {
		return err
	}
	route := "/v1/whoami"
	if rng.Int64N(3) != 0 {
		route = "/v1/documents"
	}
	ip := "203.0.113." + itoa(1+rng.Int64N(250))
	if rng.Int64N(2) == 0 && len(k.IPs) > 0 {
		ip, _, _ = strings.Cut(k.IPs[0], "/")
	}
	code := v1Verdict(db, k, route, ip, now)
	status := 200
	if code != "" {
		status = v1Refusals[code].status
	}
	return logRequest(db, now, k, "GET", route, status, code, ip, time.Duration(20+rng.Int64N(180))*time.Millisecond)
}

// stepSweepRequests deletes what is older than the seven days a log keeps: the one place the
// ticker deletes, because a log is a window.
func stepSweepRequests(db DB, now time.Time, _ *rand.Rand) error {
	_, err := db.Exec(`DELETE FROM api_requests WHERE at < ?`, stamp(now.Add(-requestRetention)))
	return err
}
