package platform

import (
	"context"
	"database/sql"
	"encoding/json"
	"errors"
	"fmt"
	"io/fs"
	"mime"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

const (
	UserSessionCookie  = "klar_platform_session"
	StaffSessionCookie = "klar_staff_session"
)

// Config configures a Platform instance.
type Config struct {
	// DataDir is the root directory containing platform.sqlite and tenants/<app>/tenant_<id>.sqlite.
	DataDir string
	// Now is the clock used for timestamps, sessions, throttles, grants, and TOTP verification.
	// Defaults to time.Now when nil.
	Now func() time.Time
	// CookieSecure sets the Secure attribute on session cookies even when r.TLS is nil
	// (for deployments behind a TLS-terminating reverse proxy).
	CookieSecure bool
	// StaffSessionTTL is the maximum lifetime of a platform staff session (default 2h).
	StaffSessionTTL time.Duration
	// UserSessionTTL is the maximum lifetime of a tenant user session (default 12h).
	UserSessionTTL time.Duration
	// MaxOpenTenantDBs caps concurrently open per-tenant SQLite handles in the LRU pool (default 64).
	MaxOpenTenantDBs int
	// Issuer is the TOTP issuer label shown in authenticator apps (default "Klar Platform").
	Issuer string
	// Files is the optional built SPA client served for non-API routes. Paths with a missing
	// extensionless file fall back to index.html (Cache-Control: no-store); asset files use no-cache.
	Files fs.FS
}

// PlatformUser represents a unified user account in platform.sqlite.
type PlatformUser struct {
	ID          int64          `json:"id"`
	Email       string         `json:"email"`
	Name        string         `json:"name"`
	TOTPEnabled bool           `json:"totpEnabled"`
	LockedAt    string         `json:"lockedAt,omitempty"`
	DisabledAt  string         `json:"disabledAt,omitempty"`
	CreatedAt   string         `json:"createdAt"`
	UpdatedAt   string         `json:"updatedAt"`
	Preferences map[string]any `json:"preferences,omitempty"`
}

// TenantSecurityPolicy defines per-tenant security rules configurable by tenant admins.
type TenantSecurityPolicy struct {
	Require2FA        bool `json:"require2FA"`
	SessionTTLMinutes int  `json:"sessionTTLMinutes"`
	MinPasswordLength int  `json:"minPasswordLength"`
}

// TenantInfo represents a tenant record in platform.sqlite.
type TenantInfo struct {
	ID             int64                `json:"id"`
	Slug           string               `json:"slug"`
	Name           string               `json:"name"`
	State          TenantState          `json:"state"`
	PlanKey        string               `json:"planKey"`
	Settings       map[string]any       `json:"settings"`
	SecurityPolicy TenantSecurityPolicy `json:"securityPolicy"`
	CreatedAt      string               `json:"createdAt"`
	UpdatedAt      string               `json:"updatedAt"`
	DeletedAt      string               `json:"deletedAt,omitempty"`
}

// UserSessionInfo describes an authenticated user session.
type UserSessionInfo struct {
	TokenHash    string    `json:"-"`
	UserID       int64     `json:"userId"`
	TenantID     int64     `json:"tenantId"`
	CreatedAt    time.Time `json:"createdAt"`
	ExpiresAt    time.Time `json:"expiresAt"`
	LastSeenAt   time.Time `json:"lastSeenAt"`
	Address      string    `json:"address"`
	SecondFactor time.Time `json:"secondFactor,omitempty"`
}

// Platform is the core multi-tenant SaaS runtime: unified identity, tenant registry,
// per-tenant SQLite pool, app mounting, staff admin API, and tenant admin API.
type Platform struct {
	cfg  Config
	db   *sql.DB
	pool *TenantDBPool
	mux  *http.ServeMux

	appsMu   sync.RWMutex
	apps     map[string]*AppSpec
	appOrder []string

	userThrottle  *signInThrottle
	staffThrottle *signInThrottle
	totpThrottle  *signInThrottle
	ipThrottle    *signInThrottle
}

// Open opens (or creates) <DataDir>/platform.sqlite, initializes the per-tenant DB pool,
// and wires all platform routes (/api/session, /platform-api/*, /account-api/*).
func Open(cfg Config) (*Platform, error) {
	if strings.TrimSpace(cfg.DataDir) == "" {
		return nil, fmt.Errorf("platform: Config.DataDir is required")
	}
	if cfg.Now == nil {
		cfg.Now = time.Now
	}
	if cfg.StaffSessionTTL <= 0 {
		cfg.StaffSessionTTL = 2 * time.Hour
	}
	if cfg.UserSessionTTL <= 0 {
		cfg.UserSessionTTL = 12 * time.Hour
	}
	if cfg.MaxOpenTenantDBs <= 0 {
		cfg.MaxOpenTenantDBs = 64
	}
	if strings.TrimSpace(cfg.Issuer) == "" {
		cfg.Issuer = "Klar Platform"
	}

	dbPath := filepath.Join(cfg.DataDir, "platform.sqlite")
	db, err := openPlatformDB(dbPath)
	if err != nil {
		return nil, err
	}

	p := &Platform{
		cfg:           cfg,
		db:            db,
		pool:          NewTenantDBPool(cfg.DataDir, cfg.MaxOpenTenantDBs, cfg.Now),
		mux:           http.NewServeMux(),
		apps:          map[string]*AppSpec{},
		userThrottle:  newSignInThrottle(),
		staffThrottle: newSignInThrottle(),
		totpThrottle:  newThrottle(5*time.Minute, 5, 4096),
		ipThrottle:    newThrottle(time.Minute, 20, 4096),
	}
	p.registerSessionRoutes()
	p.registerStaffRoutes()
	p.registerTenantAdminRoutes()
	return p, nil
}

// Close closes all pooled tenant databases and platform.sqlite.
func (p *Platform) Close() error {
	err1 := p.pool.Close()
	err2 := p.db.Close()
	if err1 != nil {
		return err1
	}
	return err2
}

// DB returns the underlying platform.sqlite *sql.DB handle.
func (p *Platform) DB() *sql.DB { return p.db }

// Pool returns the per-tenant database pool.
func (p *Platform) Pool() *TenantDBPool { return p.pool }

// Now returns the current time from the configured clock.
func (p *Platform) Now() time.Time { return p.cfg.Now() }

func (p *Platform) now() time.Time { return p.cfg.Now() }

func (p *Platform) hasMountedPrefix(reqPath string) bool {
	p.appsMu.RLock()
	defer p.appsMu.RUnlock()
	for _, spec := range p.apps {
		if reqPath == spec.Prefix || strings.HasPrefix(reqPath, spec.Prefix+"/") {
			return true
		}
	}
	return false
}

// ServeHTTP serves all platform, staff admin, tenant account, and mounted app routes,
// and optionally serves the built SPA client from Config.Files on other paths.
func (p *Platform) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	setSecurityHeaders(w)
	if p.cfg.CookieSecure {
		w.Header().Set("Strict-Transport-Security", "max-age=31536000; includeSubDomains")
	}
	if strings.HasPrefix(r.URL.Path, "/api/") || r.URL.Path == "/api" ||
		strings.HasPrefix(r.URL.Path, "/platform-api/") || r.URL.Path == "/platform-api" ||
		strings.HasPrefix(r.URL.Path, "/account-api/") || r.URL.Path == "/account-api" ||
		strings.HasPrefix(r.URL.Path, "/apps/") || r.URL.Path == "/apps" ||
		r.URL.Path == "/healthz" || r.URL.Path == "/readyz" ||
		p.hasMountedPrefix(r.URL.Path) {
		w.Header().Set("Cache-Control", "no-store")
		p.mux.ServeHTTP(w, r)
		return
	}
	if p.cfg.Files != nil {
		p.serveStatic(w, r)
		return
	}
	p.mux.ServeHTTP(w, r)
}

func (p *Platform) serveStatic(w http.ResponseWriter, r *http.Request) {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		http.Error(w, "Method Not Allowed", http.StatusMethodNotAllowed)
		return
	}
	name := strings.TrimPrefix(path.Clean("/"+r.URL.Path), "/")
	if name == "" {
		name = "index.html"
	}
	data, err := fs.ReadFile(p.cfg.Files, name)
	if err != nil {
		if path.Ext(name) != "" {
			http.NotFound(w, r)
			return
		}
		name = "index.html"
		if data, err = fs.ReadFile(p.cfg.Files, name); err != nil {
			http.NotFound(w, r)
			return
		}
	}
	if t := mime.TypeByExtension(path.Ext(name)); t != "" {
		w.Header().Set("Content-Type", t)
	}
	if path.Ext(name) == ".html" {
		w.Header().Set("Cache-Control", "no-store")
	} else {
		w.Header().Set("Cache-Control", "no-cache")
	}
	if r.Method == http.MethodHead {
		w.WriteHeader(http.StatusOK)
		return
	}
	_, _ = w.Write(data)
}

// Serve serves HTTP requests on listener l with graceful shutdown on SIGINT/SIGTERM.
func (p *Platform) Serve(l net.Listener) error {
	server := &http.Server{
		Handler:           p,
		ReadHeaderTimeout: 5 * time.Second,
		IdleTimeout:       60 * time.Second,
	}
	ctx, stop := signal.NotifyContext(context.Background(), os.Interrupt, syscall.SIGTERM)
	defer stop()
	drained := make(chan struct{})
	go func() {
		defer close(drained)
		<-ctx.Done()
		shutdown, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		_ = server.Shutdown(shutdown)
	}()
	if err := server.Serve(l); err != nil && !errors.Is(err, http.ErrServerClosed) {
		return err
	}
	stop()
	<-drained
	return nil
}

// --- Bootstrap & programmatic management helpers ---

// CreateTenant inserts a new tenant with the given slug, name, initial state, and plan key.
func (p *Platform) CreateTenant(slug, name string, state TenantState, planKey string) (int64, error) {
	slug = strings.ToLower(strings.TrimSpace(slug))
	name = strings.TrimSpace(name)
	if slug == "" || name == "" {
		return 0, fmt.Errorf("platform: tenant slug and name are required")
	}
	if err := ValidateTenantSlug(slug); err != nil {
		return 0, err
	}
	if state == "" {
		state = TenantTrial
	}
	if !ValidTenantState(state) || state == TenantDeleted {
		return 0, fmt.Errorf("platform: invalid initial tenant state %q", state)
	}
	now := stamp(p.now())
	res, err := p.db.Exec(
		`INSERT INTO platform_tenants(slug, name, state, plan_key, settings_json, security_policy_json, created_at, updated_at)
		 VALUES(?, ?, ?, ?, '{}', '{}', ?, ?)`,
		slug, name, string(state), planKey, now, now,
	)
	if err != nil {
		return 0, err
	}
	return res.LastInsertId()
}

// GetTenant loads a tenant by ID.
func (p *Platform) GetTenant(tenantID int64) (TenantInfo, error) {
	return p.getTenantDB(p.db, tenantID)
}

func (p *Platform) getTenantDB(db klar.DB, tenantID int64) (TenantInfo, error) {
	var t TenantInfo
	var stateStr, settingsRaw, policyRaw string
	var deletedAt sql.NullString
	err := db.QueryRow(
		`SELECT id, slug, name, state, plan_key, settings_json, security_policy_json, created_at, updated_at, deleted_at
		 FROM platform_tenants WHERE id=?`,
		tenantID,
	).Scan(&t.ID, &t.Slug, &t.Name, &stateStr, &t.PlanKey, &settingsRaw, &policyRaw, &t.CreatedAt, &t.UpdatedAt, &deletedAt)
	if err != nil {
		return TenantInfo{}, err
	}
	t.State = TenantState(stateStr)
	t.DeletedAt = deletedAt.String
	t.Settings = map[string]any{}
	if strings.TrimSpace(settingsRaw) != "" {
		_ = json.Unmarshal([]byte(settingsRaw), &t.Settings)
	}
	if strings.TrimSpace(policyRaw) != "" {
		if err := json.Unmarshal([]byte(policyRaw), &t.SecurityPolicy); err != nil {
			return TenantInfo{}, fmt.Errorf("platform: corrupt tenant security policy: %w", err)
		}
	}
	return t, nil
}

// TransitionTenant transitions a tenant's lifecycle state if allowed by CanTransitionTenant
// and appends an immutable audit row.
func (p *Platform) TransitionTenant(tenantID int64, to TenantState, actorKind string, actorID int64, actorName, reason string) error {
	if !ValidTenantState(to) {
		return fmt.Errorf("platform: invalid tenant state %q", to)
	}
	tx, err := p.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()

	t, err := p.getTenantDB(tx, tenantID)
	if err != nil {
		return err
	}
	if !CanTransitionTenant(t.State, to) {
		return &klar.Problem{
			Status:  http.StatusConflict,
			Code:    "invalidTransition",
			Message: fmt.Sprintf("Cannot transition tenant from %s to %s.", t.State, to),
			Fields:  map[string]string{},
		}
	}
	now := stamp(p.now())
	var deletedAt any
	if to == TenantDeleted {
		deletedAt = now
	}
	if _, err := tx.Exec(
		`UPDATE platform_tenants SET state=?, updated_at=?, deleted_at=COALESCE(?, deleted_at) WHERE id=?`,
		string(to), now, deletedAt, tenantID,
	); err != nil {
		return err
	}
	if err := p.WriteAudit(tx, actorKind, actorID, actorName, ptrInt64(tenantID), "", "tenant.state_change", "tenant", fmt.Sprintf("%d", tenantID), reason, map[string]any{
		"from": t.State,
		"to":   to,
	}); err != nil {
		return err
	}
	return tx.Commit()
}

// CreateUser creates a unified user account with a PBKDF2-hashed password.
func (p *Platform) CreateUser(email, name, password string) (int64, error) {
	email = normalizeEmail(email)
	name = strings.TrimSpace(name)
	if email == "" || password == "" {
		return 0, fmt.Errorf("platform: email and password are required")
	}
	now := stamp(p.now())
	hash := klar.HashPassword(password)
	res, err := p.db.Exec(
		`INSERT INTO platform_users(email, name, password_hash, created_at, updated_at) VALUES(?, ?, ?, ?, ?)`,
		email, name, hash, now, now,
	)
	if err != nil {
		return 0, err
	}
	return res.LastInsertId()
}

// AddMembership adds a user as an active member of a tenant with optional department and team.
func (p *Platform) AddMembership(tenantID, userID int64, department, team string) error {
	now := stamp(p.now())
	_, err := p.db.Exec(
		`INSERT INTO platform_memberships(tenant_id, user_id, status, department, team, created_at)
		 VALUES(?, ?, 'active', ?, ?, ?)
		 ON CONFLICT(tenant_id, user_id) DO UPDATE SET status='active', department=excluded.department, team=excluded.team`,
		tenantID, userID, strings.TrimSpace(department), strings.TrimSpace(team), now,
	)
	return err
}

// CreateRole defines a role for (tenantID, appName) with permissions, record scopes, and admin flag.
func (p *Platform) CreateRole(tenantID int64, appName, name string, permissions []string, scopes map[string]AccessScope, isAdmin bool) (int64, error) {
	if permissions == nil {
		permissions = []string{}
	}
	if scopes == nil {
		scopes = map[string]AccessScope{}
	}
	permsJSON, err := json.Marshal(permissions)
	if err != nil {
		return 0, err
	}
	scopesJSON, err := json.Marshal(scopes)
	if err != nil {
		return 0, err
	}
	adm := 0
	if isAdmin {
		adm = 1
	}
	res, err := p.db.Exec(
		`INSERT INTO platform_roles(tenant_id, app_name, name, permissions_json, scopes_json, is_admin, created_at)
		 VALUES(?, ?, ?, ?, ?, ?, ?)`,
		tenantID, appName, strings.TrimSpace(name), string(permsJSON), string(scopesJSON), adm, stamp(p.now()),
	)
	if err != nil {
		return 0, err
	}
	return res.LastInsertId()
}

// AssignRole assigns an existing role to a tenant member.
func (p *Platform) AssignRole(tenantID, userID, roleID int64) error {
	_, err := p.db.Exec(
		`INSERT OR IGNORE INTO platform_member_roles(tenant_id, user_id, role_id) VALUES(?, ?, ?)`,
		tenantID, userID, roleID,
	)
	return err
}

// EnableTenantApp enables or disables an app for a tenant.
func (p *Platform) EnableTenantApp(tenantID int64, appName string, enabled bool) error {
	if err := ValidateAppName(appName); err != nil {
		return err
	}
	en := 0
	if enabled {
		en = 1
	}
	_, err := p.db.Exec(
		`INSERT INTO platform_tenant_apps(tenant_id, app_name, enabled) VALUES(?, ?, ?)
		 ON CONFLICT(tenant_id, app_name) DO UPDATE SET enabled=excluded.enabled`,
		tenantID, appName, en,
	)
	return err
}

// CreateStaff creates a platform staff member account (separate from tenant users).
func (p *Platform) CreateStaff(email, name, password, role string) (int64, error) {
	email = normalizeEmail(email)
	name = strings.TrimSpace(name)
	if email == "" || password == "" {
		return 0, fmt.Errorf("platform: staff email and password are required")
	}
	if role == "" {
		role = "read"
	}
	if _, ok := builtinStaffRoles[role]; !ok {
		return 0, fmt.Errorf("platform: unknown staff role %q", role)
	}
	now := stamp(p.now())
	hash := klar.HashPassword(password)
	res, err := p.db.Exec(
		`INSERT INTO platform_staff(email, name, password_hash, role, active, created_at, updated_at)
		 VALUES(?, ?, ?, ?, 1, ?, ?)`,
		email, name, hash, role, now, now,
	)
	if err != nil {
		return 0, err
	}
	return res.LastInsertId()
}
