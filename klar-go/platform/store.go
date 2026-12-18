package platform

import (
	"bytes"
	"crypto/rand"
	"crypto/sha256"
	"database/sql"
	"encoding/hex"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"log"
	"mime"
	"net"
	"net/http"
	"net/url"
	"os"
	"path/filepath"
	"regexp"
	"strconv"
	"strings"
	"sync"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
	_ "modernc.org/sqlite"
)

// TenantState represents the lifecycle state of a tenant.
type TenantState string

const (
	TenantTrial     TenantState = "trial"
	TenantActive    TenantState = "active"
	TenantSuspended TenantState = "suspended"
	TenantClosed    TenantState = "closed"
	TenantDeleted   TenantState = "deleted"
)

// CanTransitionTenant reports whether transitioning a tenant from -> to is valid
// according to the platform lifecycle state machine:
//
//	trial     -> active, suspended, closed
//	active    -> suspended, closed
//	suspended -> active, closed
//	closed    -> active, deleted
//	deleted   -> (terminal)
func CanTransitionTenant(from, to TenantState) bool {
	switch from {
	case TenantTrial:
		return to == TenantActive || to == TenantSuspended || to == TenantClosed
	case TenantActive:
		return to == TenantSuspended || to == TenantClosed
	case TenantSuspended:
		return to == TenantActive || to == TenantClosed
	case TenantClosed:
		return to == TenantActive || to == TenantDeleted
	default:
		return false
	}
}

// ValidTenantState reports whether s is one of the defined lifecycle states.
func ValidTenantState(s TenantState) bool {
	switch s {
	case TenantTrial, TenantActive, TenantSuspended, TenantClosed, TenantDeleted:
		return true
	default:
		return false
	}
}

const platformSchema = `
CREATE TABLE IF NOT EXISTS platform_users (
  id               INTEGER PRIMARY KEY,
  email            TEXT NOT NULL UNIQUE,
  name             TEXT NOT NULL DEFAULT '',
  password_hash    TEXT NOT NULL DEFAULT '',
  totp_secret      TEXT NOT NULL DEFAULT '',
  totp_enabled     INTEGER NOT NULL DEFAULT 0,
  totp_last_step   INTEGER NOT NULL DEFAULT -1,
  locked_at        TEXT,
  disabled_at      TEXT,
  preferences_json TEXT NOT NULL DEFAULT '{}',
  created_at       TEXT NOT NULL,
  updated_at       TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS platform_user_sessions (
  token_hash       TEXT PRIMARY KEY,
  user_id          INTEGER NOT NULL REFERENCES platform_users(id) ON DELETE CASCADE,
  tenant_id        INTEGER,
  created_at       TEXT NOT NULL,
  expires_at       TEXT NOT NULL,
  last_seen_at     TEXT NOT NULL,
  address          TEXT NOT NULL DEFAULT '',
  second_factor_at TEXT
);
CREATE INDEX IF NOT EXISTS platform_user_sessions_user ON platform_user_sessions(user_id);

CREATE TABLE IF NOT EXISTS platform_plans (
  key          TEXT PRIMARY KEY,
  name         TEXT NOT NULL,
  limits_json  TEXT NOT NULL DEFAULT '{}',
  apps_json    TEXT NOT NULL DEFAULT '[]',
  price_minor  INTEGER NOT NULL DEFAULT 0,
  currency     TEXT NOT NULL DEFAULT 'NOK'
);

CREATE TABLE IF NOT EXISTS platform_tenants (
  id                   INTEGER PRIMARY KEY,
  slug                 TEXT NOT NULL UNIQUE,
  name                 TEXT NOT NULL,
  state                TEXT NOT NULL CHECK (state IN ('trial','active','suspended','closed','deleted')),
  plan_key             TEXT NOT NULL DEFAULT '' REFERENCES platform_plans(key) ON UPDATE CASCADE,
  settings_json        TEXT NOT NULL DEFAULT '{}',
  security_policy_json TEXT NOT NULL DEFAULT '{}',
  created_at           TEXT NOT NULL,
  updated_at           TEXT NOT NULL,
  deleted_at           TEXT
);

CREATE TABLE IF NOT EXISTS platform_memberships (
  tenant_id   INTEGER NOT NULL REFERENCES platform_tenants(id) ON DELETE CASCADE,
  user_id     INTEGER NOT NULL REFERENCES platform_users(id) ON DELETE CASCADE,
  status      TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','inactive','invited')),
  department  TEXT NOT NULL DEFAULT '',
  team        TEXT NOT NULL DEFAULT '',
  created_at  TEXT NOT NULL,
  PRIMARY KEY (tenant_id, user_id)
);
CREATE INDEX IF NOT EXISTS platform_memberships_user ON platform_memberships(user_id);

CREATE TABLE IF NOT EXISTS platform_groups (
  id          INTEGER PRIMARY KEY,
  tenant_id   INTEGER NOT NULL REFERENCES platform_tenants(id) ON DELETE CASCADE,
  name        TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  created_at  TEXT NOT NULL,
  UNIQUE (tenant_id, name)
);

CREATE TABLE IF NOT EXISTS platform_group_members (
  group_id    INTEGER NOT NULL REFERENCES platform_groups(id) ON DELETE CASCADE,
  user_id     INTEGER NOT NULL REFERENCES platform_users(id) ON DELETE CASCADE,
  created_at  TEXT NOT NULL,
  PRIMARY KEY (group_id, user_id)
);
CREATE INDEX IF NOT EXISTS platform_group_members_user ON platform_group_members(user_id);

CREATE TABLE IF NOT EXISTS platform_roles (
  id               INTEGER PRIMARY KEY,
  tenant_id        INTEGER NOT NULL REFERENCES platform_tenants(id) ON DELETE CASCADE,
  app_name         TEXT NOT NULL,
  name             TEXT NOT NULL,
  permissions_json TEXT NOT NULL DEFAULT '[]',
  scopes_json      TEXT NOT NULL DEFAULT '{}',
  is_admin         INTEGER NOT NULL DEFAULT 0,
  created_at       TEXT NOT NULL,
  UNIQUE (tenant_id, app_name, name)
);
CREATE INDEX IF NOT EXISTS platform_roles_tenant_app ON platform_roles(tenant_id, app_name);

CREATE TABLE IF NOT EXISTS platform_member_roles (
  tenant_id   INTEGER NOT NULL REFERENCES platform_tenants(id) ON DELETE CASCADE,
  user_id     INTEGER NOT NULL REFERENCES platform_users(id) ON DELETE CASCADE,
  role_id     INTEGER NOT NULL REFERENCES platform_roles(id) ON DELETE CASCADE,
  PRIMARY KEY (tenant_id, user_id, role_id)
);

CREATE TABLE IF NOT EXISTS platform_group_roles (
  group_id    INTEGER NOT NULL REFERENCES platform_groups(id) ON DELETE CASCADE,
  role_id     INTEGER NOT NULL REFERENCES platform_roles(id) ON DELETE CASCADE,
  PRIMARY KEY (group_id, role_id)
);

CREATE TABLE IF NOT EXISTS platform_tenant_apps (
  tenant_id   INTEGER NOT NULL REFERENCES platform_tenants(id) ON DELETE CASCADE,
  app_name    TEXT NOT NULL,
  enabled     INTEGER NOT NULL DEFAULT 1,
  PRIMARY KEY (tenant_id, app_name)
);

CREATE TABLE IF NOT EXISTS platform_invitations (
  id            INTEGER PRIMARY KEY,
  tenant_id     INTEGER NOT NULL REFERENCES platform_tenants(id) ON DELETE CASCADE,
  email         TEXT NOT NULL,
  role_ids_json TEXT NOT NULL DEFAULT '[]',
  department    TEXT NOT NULL DEFAULT '',
  team          TEXT NOT NULL DEFAULT '',
  token_hash    TEXT NOT NULL UNIQUE,
  expires_at    TEXT NOT NULL,
  accepted_at   TEXT,
  created_by    INTEGER NOT NULL,
  created_at    TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS platform_invitations_tenant ON platform_invitations(tenant_id);

CREATE TABLE IF NOT EXISTS platform_api_keys (
  id          INTEGER PRIMARY KEY,
  tenant_id   INTEGER NOT NULL REFERENCES platform_tenants(id) ON DELETE CASCADE,
  user_id     INTEGER REFERENCES platform_users(id) ON DELETE CASCADE,
  name        TEXT NOT NULL,
  prefix      TEXT NOT NULL,
  key_hash    TEXT NOT NULL UNIQUE,
  scopes_json TEXT NOT NULL DEFAULT '[]',
  expires_at  TEXT,
  revoked_at  TEXT,
  last_used_at TEXT,
  created_at  TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS platform_api_keys_tenant ON platform_api_keys(tenant_id);

CREATE TABLE IF NOT EXISTS platform_flags (
  app_name    TEXT NOT NULL,
  key         TEXT NOT NULL,
  description TEXT NOT NULL DEFAULT '',
  rollout_pct INTEGER NOT NULL DEFAULT 0 CHECK (rollout_pct >= 0 AND rollout_pct <= 100),
  default_on  INTEGER NOT NULL DEFAULT 0,
  PRIMARY KEY (app_name, key)
);

CREATE TABLE IF NOT EXISTS platform_flag_overrides (
  app_name    TEXT NOT NULL,
  key         TEXT NOT NULL,
  tenant_id   INTEGER NOT NULL REFERENCES platform_tenants(id) ON DELETE CASCADE,
  enabled     INTEGER NOT NULL,
  PRIMARY KEY (app_name, key, tenant_id),
  FOREIGN KEY (app_name, key) REFERENCES platform_flags(app_name, key) ON DELETE CASCADE
);

CREATE TABLE IF NOT EXISTS platform_staff (
  id                      INTEGER PRIMARY KEY,
  email                   TEXT NOT NULL UNIQUE,
  name                    TEXT NOT NULL DEFAULT '',
  password_hash           TEXT NOT NULL DEFAULT '',
  role                    TEXT NOT NULL DEFAULT 'read',
  custom_permissions_json TEXT NOT NULL DEFAULT '[]',
  scoped_tenants_json     TEXT NOT NULL DEFAULT '[]',
  scoped_apps_json        TEXT NOT NULL DEFAULT '[]',
  totp_secret             TEXT NOT NULL DEFAULT '',
  totp_enabled            INTEGER NOT NULL DEFAULT 0,
  totp_last_step          INTEGER NOT NULL DEFAULT -1,
  active                  INTEGER NOT NULL DEFAULT 1,
  created_at              TEXT NOT NULL,
  updated_at              TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS platform_staff_sessions (
  token_hash       TEXT PRIMARY KEY,
  staff_id         INTEGER NOT NULL REFERENCES platform_staff(id) ON DELETE CASCADE,
  created_at       TEXT NOT NULL,
  expires_at       TEXT NOT NULL,
  last_seen_at     TEXT NOT NULL,
  address          TEXT NOT NULL DEFAULT '',
  second_factor_at TEXT
);
CREATE INDEX IF NOT EXISTS platform_staff_sessions_staff ON platform_staff_sessions(staff_id);

CREATE TABLE IF NOT EXISTS platform_staff_grants (
  id          INTEGER PRIMARY KEY,
  staff_id    INTEGER NOT NULL REFERENCES platform_staff(id) ON DELETE CASCADE,
  permission  TEXT NOT NULL,
  tenant_id   INTEGER,
  reason      TEXT NOT NULL,
  expires_at  TEXT NOT NULL,
  granted_by  INTEGER NOT NULL,
  revoked_at  TEXT,
  created_at  TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS platform_staff_grants_staff ON platform_staff_grants(staff_id);

CREATE TABLE IF NOT EXISTS platform_approvals (
  id               INTEGER PRIMARY KEY,
  kind             TEXT NOT NULL CHECK (kind IN ('tenant.delete','database.restore')),
  target_tenant_id INTEGER NOT NULL,
  target_app       TEXT NOT NULL DEFAULT '',
  payload_json     TEXT NOT NULL DEFAULT '{}',
  reason           TEXT NOT NULL,
  requested_by     INTEGER NOT NULL REFERENCES platform_staff(id),
  approved_by      INTEGER REFERENCES platform_staff(id),
  status           TEXT NOT NULL CHECK (status IN ('pending','approved','rejected','executed')),
  created_at       TEXT NOT NULL,
  decided_at       TEXT
);
CREATE INDEX IF NOT EXISTS platform_approvals_status ON platform_approvals(status);

CREATE TABLE IF NOT EXISTS platform_support_requests (
  id               INTEGER PRIMARY KEY,
  staff_id         INTEGER NOT NULL REFERENCES platform_staff(id) ON DELETE CASCADE,
  tenant_id        INTEGER NOT NULL REFERENCES platform_tenants(id) ON DELETE CASCADE,
  reason           TEXT NOT NULL,
  duration_minutes INTEGER NOT NULL DEFAULT 60,
  status           TEXT NOT NULL CHECK (status IN ('pending','approved','denied','revoked','expired')),
  approved_by      INTEGER,
  expires_at       TEXT,
  created_at       TEXT NOT NULL,
  decided_at       TEXT
);
CREATE INDEX IF NOT EXISTS platform_support_requests_staff_tenant ON platform_support_requests(staff_id, tenant_id);

CREATE TABLE IF NOT EXISTS platform_access_reviews (
  id            INTEGER PRIMARY KEY,
  tenant_id     INTEGER NOT NULL REFERENCES platform_tenants(id) ON DELETE CASCADE,
  title         TEXT NOT NULL,
  status        TEXT NOT NULL DEFAULT 'open' CHECK (status IN ('open','completed')),
  created_by    INTEGER NOT NULL,
  completed_by  INTEGER,
  snapshot_json TEXT NOT NULL DEFAULT '{}',
  created_at    TEXT NOT NULL,
  completed_at  TEXT
);
CREATE INDEX IF NOT EXISTS platform_access_reviews_tenant ON platform_access_reviews(tenant_id);

CREATE TABLE IF NOT EXISTS platform_access_requests (
  id          INTEGER PRIMARY KEY,
  tenant_id   INTEGER NOT NULL REFERENCES platform_tenants(id) ON DELETE CASCADE,
  user_id     INTEGER NOT NULL REFERENCES platform_users(id) ON DELETE CASCADE,
  app_name    TEXT NOT NULL,
  role_id     INTEGER,
  reason      TEXT NOT NULL DEFAULT '',
  status      TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','approved','denied')),
  decided_by  INTEGER,
  created_at  TEXT NOT NULL,
  decided_at  TEXT
);
CREATE INDEX IF NOT EXISTS platform_access_requests_tenant ON platform_access_requests(tenant_id);

CREATE TABLE IF NOT EXISTS platform_audit (
  id          INTEGER PRIMARY KEY,
  at          TEXT NOT NULL,
  actor_kind  TEXT NOT NULL CHECK (actor_kind IN ('user','staff','system')),
  actor_id    INTEGER NOT NULL DEFAULT 0,
  actor_name  TEXT NOT NULL DEFAULT '',
  tenant_id   INTEGER,
  app_name    TEXT NOT NULL DEFAULT '',
  action      TEXT NOT NULL,
  entity      TEXT NOT NULL DEFAULT '',
  entity_id   TEXT NOT NULL DEFAULT '',
  reason      TEXT NOT NULL DEFAULT '',
  detail_json TEXT NOT NULL DEFAULT '{}'
);
CREATE INDEX IF NOT EXISTS platform_audit_at ON platform_audit(at, id);
CREATE INDEX IF NOT EXISTS platform_audit_tenant ON platform_audit(tenant_id, at, id);
CREATE INDEX IF NOT EXISTS platform_audit_actor ON platform_audit(actor_kind, actor_id, at);

CREATE TRIGGER IF NOT EXISTS platform_audit_no_update
BEFORE UPDATE ON platform_audit
BEGIN
  SELECT RAISE(ABORT, 'platform_audit is append-only');
END;

CREATE TRIGGER IF NOT EXISTS platform_audit_no_delete
BEFORE DELETE ON platform_audit
BEGIN
  SELECT RAISE(ABORT, 'platform_audit is append-only');
END;
`

func sqliteURI(path, pragmas string) string {
	slash := filepath.ToSlash(path)
	replacer := strings.NewReplacer("%", "%25", "?", "%3F", "#", "%23")
	return "file:" + replacer.Replace(slash) + "?" + pragmas
}

func openPlatformDB(path string) (*sql.DB, error) {
	if dir := filepath.Dir(path); dir != "." {
		if err := os.MkdirAll(dir, 0o700); err != nil {
			return nil, fmt.Errorf("platform: create data dir: %w", err)
		}
	}
	dsn := sqliteURI(path, "_pragma=busy_timeout(5000)&_pragma=foreign_keys(1)&_pragma=journal_mode(WAL)&_pragma=synchronous(NORMAL)&_txlock=immediate")
	db, err := sql.Open("sqlite", dsn)
	if err != nil {
		return nil, fmt.Errorf("platform: open sqlite: %w", err)
	}
	db.SetMaxOpenConns(4)
	db.SetMaxIdleConns(4)
	if _, err := db.Exec(platformSchema); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("platform: init schema: %w", err)
	}
	for _, col := range [][2]string{{"department", "TEXT NOT NULL DEFAULT ''"}, {"team", "TEXT NOT NULL DEFAULT ''"}} {
		var has int
		if err := db.QueryRow(`SELECT COUNT(*) FROM pragma_table_info('platform_invitations') WHERE name=?`, col[0]).Scan(&has); err != nil {
			_ = db.Close()
			return nil, fmt.Errorf("platform: check schema: %w", err)
		}
		if has == 0 {
			if _, err := db.Exec(`ALTER TABLE platform_invitations ADD COLUMN ` + col[0] + ` ` + col[1]); err != nil && !strings.Contains(err.Error(), "duplicate column name") {
				_ = db.Close()
				return nil, fmt.Errorf("platform: migrate schema: %w", err)
			}
		}
	}
	// Ensure a default empty-key plan exists so tenants without an explicit plan can reference "".
	if _, err := db.Exec(`INSERT OR IGNORE INTO platform_plans(key, name, limits_json, apps_json, price_minor, currency) VALUES('', 'Default', '{}', '[]', 0, 'NOK')`); err != nil {
		_ = db.Close()
		return nil, fmt.Errorf("platform: seed default plan: %w", err)
	}
	return db, nil
}

// AuditEntry describes one immutable audit row written to platform_audit.
type AuditEntry struct {
	ID        int64           `json:"id"`
	At        string          `json:"at"`
	ActorKind string          `json:"actorKind"`
	ActorID   int64           `json:"actorId"`
	ActorName string          `json:"actorName"`
	TenantID  *int64          `json:"tenantId,omitempty"`
	AppName   string          `json:"appName,omitempty"`
	Action    string          `json:"action"`
	Entity    string          `json:"entity,omitempty"`
	EntityID  string          `json:"entityId,omitempty"`
	Reason    string          `json:"reason,omitempty"`
	Detail    json.RawMessage `json:"detail"`
}

// WriteAudit appends an immutable row to platform_audit.
func (p *Platform) WriteAudit(db klar.DB, actorKind string, actorID int64, actorName string, tenantID *int64, appName, action, entity, entityID, reason string, detail any) error {
	if db == nil {
		db = p.db
	}
	raw := "{}"
	if detail != nil {
		b, err := json.Marshal(detail)
		if err != nil {
			return fmt.Errorf("platform: marshal audit detail: %w", err)
		}
		raw = string(b)
	}
	var tid any
	if tenantID != nil && *tenantID > 0 {
		tid = *tenantID
	}
	_, err := db.Exec(
		`INSERT INTO platform_audit(at,actor_kind,actor_id,actor_name,tenant_id,app_name,action,entity,entity_id,reason,detail_json) VALUES(?,?,?,?,?,?,?,?,?,?,?)`,
		stamp(p.now()), actorKind, actorID, actorName, tid, appName, action, entity, entityID, reason, raw,
	)
	return err
}

func stamp(t time.Time) string { return t.UTC().Format(time.RFC3339) }

func parseMoment(s string) time.Time {
	t, err := time.Parse(time.RFC3339, s)
	if err != nil {
		return time.Time{}
	}
	return t
}

func newToken() string {
	b := make([]byte, 32)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	return hex.EncodeToString(b)
}

func hashToken(token string) string {
	sum := sha256.Sum256([]byte(token))
	return hex.EncodeToString(sum[:])
}

func newAPIKey() (plaintext, prefix, hash string) {
	b := make([]byte, 24)
	if _, err := rand.Read(b); err != nil {
		panic(err)
	}
	hexStr := hex.EncodeToString(b)
	prefix = "klr_" + hexStr[:8]
	plaintext = prefix + "_" + hexStr[8:]
	hash = hashToken(plaintext)
	return plaintext, prefix, hash
}

var decoy struct {
	sync.Mutex
	rounds int
	hash   string
}

func decoyHash() string {
	decoy.Lock()
	defer decoy.Unlock()
	if decoy.rounds != klar.PasswordRounds {
		decoy.rounds = klar.PasswordRounds
		decoy.hash = klar.HashPassword(newToken())
	}
	return decoy.hash
}

// Bilingual helpers & Problem responses matching klar-go's Problem JSON contract.

func langOf(r *http.Request) string {
	al := strings.ToLower(strings.TrimSpace(r.Header.Get("Accept-Language")))
	if strings.HasPrefix(al, "nb") || strings.HasPrefix(al, "no") || strings.HasPrefix(al, "nn") {
		return "nb"
	}
	return "en"
}

func say(r *http.Request, en, nb string) string {
	if langOf(r) == "nb" {
		return nb
	}
	return en
}

func newProblem(r *http.Request, status int, code, en, nb string) *klar.Problem {
	return &klar.Problem{
		Status:  status,
		Code:    code,
		Message: say(r, en, nb),
		Fields:  map[string]string{},
	}
}

func notFoundProblem(r *http.Request) *klar.Problem {
	return newProblem(r, http.StatusNotFound, "notFound", "That record does not exist.", "Posten finnes ikke.")
}

func validationProblem(r *http.Request, fields map[string]string) *klar.Problem {
	return &klar.Problem{
		Status:  http.StatusUnprocessableEntity,
		Code:    "validation",
		Message: say(r, "Some fields need attention.", "Noen felt må rettes."),
		Fields:  fields,
	}
}

func writeJSON(w http.ResponseWriter, status int, v any) {
	w.Header().Set("Content-Type", "application/json; charset=utf-8")
	w.WriteHeader(status)
	if v != nil {
		_ = json.NewEncoder(w).Encode(v)
	}
}

func writeProblem(w http.ResponseWriter, r *http.Request, err error) {
	var p *klar.Problem
	if !errors.As(err, &p) || p.Status < 400 {
		log.Printf("platform: %s %s: %v", r.Method, r.URL.Path, err)
		p = newProblem(r, http.StatusInternalServerError, "internal",
			"The server could not complete the request.",
			"Tjeneren klarte ikke å fullføre forespørselen.")
	}
	q := *p
	if q.Fields == nil {
		q.Fields = map[string]string{}
	}
	writeJSON(w, q.Status, &q)
}

const (
	maxJSONBody         = 2 << 20 // 2 MiB (supports small base64 restore payloads or normal JSON; larger restores can use raw/higher limit)
	maxProfileJSONBytes = 64 << 10
)

var validTenantSlugRe = regexp.MustCompile(`^[a-z0-9][a-z0-9-]{0,62}$`)

// ValidateTenantSlug validates that slug matches ^[a-z0-9][a-z0-9-]{0,62}$.
func ValidateTenantSlug(slug string) error {
	if !validTenantSlugRe.MatchString(slug) {
		return fmt.Errorf("platform: invalid tenant slug %q", slug)
	}
	return nil
}

func decodeJSON(w http.ResponseWriter, r *http.Request, dst any, maxBytes int64) error {
	if maxBytes <= 0 {
		maxBytes = maxJSONBody
	}
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		ct := r.Header.Get("Content-Type")
		mt, _, err := mime.ParseMediaType(ct)
		if err != nil || mt != "application/json" {
			return newProblem(r, http.StatusUnsupportedMediaType, "unsupportedMedia", "Send application/json.", "Send application/json.")
		}
	}
	_ = http.NewResponseController(w).SetReadDeadline(time.Now().Add(30 * time.Second))
	body, err := io.ReadAll(http.MaxBytesReader(w, r.Body, maxBytes))
	if err != nil {
		var maxErr *http.MaxBytesError
		if errors.As(err, &maxErr) {
			return newProblem(r, http.StatusRequestEntityTooLarge, "payloadTooLarge", "The request body is too large.", "Forespørselen er for stor.")
		}
		return newProblem(r, http.StatusRequestTimeout, "requestTimeout", "The request body could not be read in time.", "Forespørselen tok for lang tid.")
	}
	if len(bytes.TrimSpace(body)) == 0 {
		return newProblem(r, http.StatusBadRequest, "badRequest", "The request body is empty.", "Forespørselen er tom.")
	}
	dec := json.NewDecoder(bytes.NewReader(body))
	dec.DisallowUnknownFields()
	if err := dec.Decode(dst); err != nil {
		return newProblem(r, http.StatusBadRequest, "badRequest", "The request body is not valid.", "Forespørselen er ugyldig.")
	}
	if err := dec.Decode(&struct{}{}); err != io.EOF {
		return newProblem(r, http.StatusBadRequest, "badRequest", "Only one JSON value is allowed.", "Bare én JSON-verdi er tillatt.")
	}
	return nil
}

func (p *Platform) checkOrigin(r *http.Request) error {
	if r.Method == http.MethodGet || r.Method == http.MethodHead || r.Method == http.MethodOptions {
		return nil
	}
	origin := r.Header.Get("Origin")
	if origin == "" {
		return nil
	}
	u, err := url.Parse(origin)
	if err != nil || u.Host == "" || u.User != nil || u.Path != "" || u.RawQuery != "" || u.Fragment != "" {
		return newProblem(r, http.StatusForbidden, "forbidden", "The request origin does not match.", "Opprinnelsen til forespørselen stemmer ikke.")
	}
	if r.TLS != nil || p.cfg.CookieSecure {
		if u.Scheme != "https" {
			return newProblem(r, http.StatusForbidden, "forbidden", "The request origin does not match.", "Opprinnelsen til forespørselen stemmer ikke.")
		}
	} else {
		if u.Scheme != "http" && u.Scheme != "https" {
			return newProblem(r, http.StatusForbidden, "forbidden", "The request origin does not match.", "Opprinnelsen til forespørselen stemmer ikke.")
		}
	}
	if !strings.EqualFold(u.Host, r.Host) {
		return newProblem(r, http.StatusForbidden, "forbidden", "The request origin does not match.", "Opprinnelsen til forespørselen stemmer ikke.")
	}
	return nil
}

func parseListLimit(r *http.Request, defaultLimit, maxLimit int) int {
	limit := defaultLimit
	if limStr := strings.TrimSpace(r.URL.Query().Get("limit")); limStr != "" {
		if n, err := strconv.Atoi(limStr); err == nil && n > 0 {
			if n > maxLimit {
				limit = maxLimit
			} else {
				limit = n
			}
		}
	}
	return limit
}

func remoteHost(r *http.Request) string {
	if host, _, err := net.SplitHostPort(r.RemoteAddr); err == nil {
		return host
	}
	return r.RemoteAddr
}

func parsePathID(r *http.Request, name string) (int64, error) {
	id, err := strconv.ParseInt(r.PathValue(name), 10, 64)
	if err != nil || id <= 0 {
		return 0, notFoundProblem(r)
	}
	return id, nil
}

func ptrInt64(v int64) *int64 { return &v }

func normalizeEmail(email string) string {
	return strings.ToLower(strings.TrimSpace(email))
}

func setSecurityHeaders(w http.ResponseWriter) {
	h := w.Header()
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("Referrer-Policy", "same-origin")
	h.Set("X-Frame-Options", "DENY")
	h.Set("Cross-Origin-Opener-Policy", "same-origin")
	h.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
	h.Set("Content-Security-Policy", "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'")
}

// signInThrottle limits failed attempts to limit per window per key using the platform clock,
// bounded to maxKeys entries to prevent unbounded memory growth.
type signInThrottle struct {
	mu       sync.Mutex
	window   time.Duration
	limit    int
	maxKeys  int
	failures map[string][]time.Time
}

func newSignInThrottle() *signInThrottle {
	return newThrottle(time.Minute, 5, 4096)
}

func newThrottle(window time.Duration, limit, maxKeys int) *signInThrottle {
	if window <= 0 {
		window = time.Minute
	}
	if limit <= 0 {
		limit = 5
	}
	if maxKeys <= 0 {
		maxKeys = 4096
	}
	return &signInThrottle{
		window:   window,
		limit:    limit,
		maxKeys:  maxKeys,
		failures: map[string][]time.Time{},
	}
}

func (t *signInThrottle) tooMany(key string, now time.Time) bool {
	t.mu.Lock()
	defer t.mu.Unlock()
	cut := now.Add(-t.window)
	recent := t.failures[key][:0]
	for _, at := range t.failures[key] {
		if at.After(cut) {
			recent = append(recent, at)
		}
	}
	if len(recent) == 0 {
		delete(t.failures, key)
	} else {
		t.failures[key] = recent
	}
	return len(recent) >= t.limit
}

func (t *signInThrottle) record(key string, now time.Time) {
	t.mu.Lock()
	defer t.mu.Unlock()
	cut := now.Add(-t.window)
	if len(t.failures) >= t.maxKeys {
		// First evict expired entries.
		for k, at := range t.failures {
			if len(at) == 0 || !at[len(at)-1].After(cut) {
				delete(t.failures, k)
			}
		}
		// If still at capacity and key is new, evict the oldest entry.
		if _, exists := t.failures[key]; !exists {
			for len(t.failures) >= t.maxKeys {
				var oldestKey string
				var oldestTime time.Time
				first := true
				for k, at := range t.failures {
					last := time.Time{}
					if len(at) > 0 {
						last = at[len(at)-1]
					}
					if first || last.Before(oldestTime) {
						oldestKey = k
						oldestTime = last
						first = false
					}
				}
				if first {
					break
				}
				delete(t.failures, oldestKey)
			}
		}
	}
	recent := t.failures[key][:0]
	for _, at := range t.failures[key] {
		if at.After(cut) {
			recent = append(recent, at)
		}
	}
	t.failures[key] = append(recent, now)
}

func csvEscape(s string) string {
	// Defuse spreadsheet formula injection (=, +, -, @, tab, cr, lf, or leading whitespace before formula chars).
	if len(s) > 0 {
		dangerous := false
		switch s[0] {
		case '=', '+', '-', '@', '\t', '\r', '\n':
			dangerous = true
		default:
			trimmed := strings.TrimLeft(s, " \t\r\n")
			if len(trimmed) > 0 {
				switch trimmed[0] {
				case '=', '+', '-', '@':
					dangerous = true
				}
			}
		}
		if dangerous {
			s = "'" + s
		}
	}
	if strings.ContainsAny(s, ",\"\n\r") {
		return `"` + strings.ReplaceAll(s, `"`, `""`) + `"`
	}
	return s
}

func clientIP(r *http.Request) string {
	if r == nil {
		return ""
	}
	host, _, err := net.SplitHostPort(strings.TrimSpace(r.RemoteAddr))
	if err != nil {
		return strings.TrimSpace(r.RemoteAddr)
	}
	return host
}
