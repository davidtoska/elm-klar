package platform

import (
	"context"
	"database/sql"
	"fmt"
	"io/fs"
	"net/http"
	"sync"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

type requestContextKey struct{}

// Account adapts a verified platform RequestContext to klar.Account so any klar.App,
// klar.MountResource, klar.Outbox, klar.Jobs, or klar.List handler runs natively inside
// a platform-mounted multi-tenant application without a separate session table or DB pool.
type Account struct {
	User     PlatformUser
	Tenant   TenantInfo
	Access   *Access
	Session  UserSessionInfo
	APIKeyID int64
	Platform *Platform
}

// Can reports whether the platform-resolved 3-level Access grants permission.
func (a *Account) Can(permission string) bool {
	return a != nil && a.Access != nil && a.Access.Can(permission)
}

// AuditName returns the display name recorded in per-tenant klar_audit rows.
func (a *Account) AuditName() string {
	if a == nil {
		return ""
	}
	if a.User.Name != "" {
		return a.User.Name
	}
	if a.User.Email != "" {
		return a.User.Email
	}
	if a.APIKeyID > 0 {
		return fmt.Sprintf("api-key:%d", a.APIKeyID)
	}
	return ""
}

// KlarAppSpec describes a full klar.App[*Account] mounted into the modular monolith platform.
// Each tenant gets its own cached klar.App wired directly to TenantDBPool's single *sql.DB
// handle (no duplicate SQLite connections and automatic invalidation on DB eviction or restore).
type KlarAppSpec struct {
	// Name is the unique lowercase identifier of the app (^[a-z][a-z0-9_-]{0,31}$).
	Name string
	// Prefix is the URL mount prefix; defaults to "/apps/" + Name when empty.
	Prefix string
	// Permissions declares the complete set of action permissions this app recognizes.
	Permissions []string
	// Migrations are applied automatically to each tenant's dedicated SQLite file.
	Migrations []klar.Migration
	// Files is the optional built Elm client served for non-/api/ routes under Prefix.
	Files fs.FS
	// Register registers routes, klar.MountResource specs, and opt-in services (Outbox,
	// Jobs, SavedViews, Notifications, Changes, History, Comments, Attachments, Tags) on
	// the tenant's klar.App instance. Called once per open tenant database handle.
	Register func(app *klar.App[*Account]) error
}

type cachedKlarApp struct {
	db  *sql.DB
	app *klar.App[*Account]
}

// MountKlarApp mounts a klar.App[*Account] on the platform using TenantDBPool's pooled
// per-tenant *sql.DB handles directly and delegating authentication to Platform.
func (p *Platform) MountKlarApp(spec KlarAppSpec) error {
	if err := ValidateAppName(spec.Name); err != nil {
		return err
	}
	if spec.Register == nil {
		return fmt.Errorf("platform: klar app %q Register is required", spec.Name)
	}

	var (
		mu    sync.Mutex
		cache = map[int64]*cachedKlarApp{}
	)
	if p.pool != nil {
		p.pool.OnEvict(func(appName string, tenantID int64) {
			if appName != spec.Name {
				return
			}
			mu.Lock()
			delete(cache, tenantID)
			mu.Unlock()
		})
	}

	getOrBuild := func(rc *RequestContext) (*klar.App[*Account], error) {
		mu.Lock()
		defer mu.Unlock()
		if entry, ok := cache[rc.Tenant.ID]; ok && entry.db == rc.DB {
			return entry.app, nil
		}
		app, err := klar.Open(klar.Config[*Account]{
			Name:          spec.Name,
			ExternalDB:    rc.DB,
			Migrations:    spec.Migrations,
			Files:         spec.Files,
			Now:           p.cfg.Now,
			SessionHeader: true,
			Authenticate: func(r *http.Request) (*Account, int64, error) {
				reqCtx, ok := r.Context().Value(requestContextKey{}).(*RequestContext)
				if !ok || reqCtx == nil || (reqCtx.User.ID <= 0 && reqCtx.APIKeyID <= 0) {
					return nil, 0, sql.ErrNoRows
				}
				uid := reqCtx.User.ID
				if uid <= 0 && reqCtx.APIKeyID > 0 {
					uid = -(reqCtx.APIKeyID + 1)
				}
				return &Account{
					User:     reqCtx.User,
					Tenant:   reqCtx.Tenant,
					Access:   reqCtx.Access,
					Session:  reqCtx.Session,
					APIKeyID: reqCtx.APIKeyID,
					Platform: reqCtx.Platform,
				}, uid, nil
			},
		})
		if err != nil {
			return nil, err
		}
		if err := spec.Register(app); err != nil {
			return nil, err
		}
		cache[rc.Tenant.ID] = &cachedKlarApp{db: rc.DB, app: app}
		return app, nil
	}

	return p.Mount(AppSpec{
		Name:        spec.Name,
		Prefix:      spec.Prefix,
		Permissions: spec.Permissions,
		Migrations:  spec.Migrations,
		Handler: func(rc *RequestContext) http.Handler {
			return http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
				app, err := getOrBuild(rc)
				if err != nil {
					writeProblem(w, r, err)
					return
				}
				ctx := context.WithValue(r.Context(), requestContextKey{}, rc)
				app.ServeHTTP(w, r.WithContext(ctx))
			})
		},
	})
}

// ResourceScopeList returns a klar.ResourceOptions.ScopeList hook that enforces the
// platform's Level-3 record scope (own / team / department / all) on GET list queries.
func ResourceScopeList(permission, ownerCol, teamCol, deptCol string) func(c *klar.Ctx[*Account], l *klar.List) error {
	return func(c *klar.Ctx[*Account], l *klar.List) error {
		if c.User == nil || c.User.Access == nil {
			return c.Fail(403, "forbidden", "No access.", "Ingen tilgang.")
		}
		if !ApplyScopeFilter(l, c.User.Access, permission, ownerCol, teamCol, deptCol) {
			return c.Fail(403, "forbidden", "You do not have permission for this action.", "Du har ikke tilgang til denne handlingen.")
		}
		return nil
	}
}

// ResourceScopeRecord returns a klar.ResourceOptions.ScopeRecord hook that enforces
// Level-3 record isolation (own vs all) on GET/{id}, PUT/{id}, archive, and restore.
// Optional writePerm specifies the write permission checked for non-GET/HEAD requests
// (defaults to readPerm when omitted). Records outside the caller's scope answer 404
// to avoid leaking record existence.
func ResourceScopeRecord[T any](readPerm string, writePerm ...string) func(c *klar.Ctx[*Account], id int64, meta klar.Meta, item T) error {
	return ResourceScopeRecordWith[T](readPerm, nil, nil, writePerm...)
}

// ResourceScopeRecordWith returns a klar.ResourceOptions.ScopeRecord hook supporting
// own, team, department, and all scopes on single-record reads and mutations.
func ResourceScopeRecordWith[T any](readPerm string, teamOf, deptOf func(T) string, writePerm ...string) func(c *klar.Ctx[*Account], id int64, meta klar.Meta, item T) error {
	return func(c *klar.Ctx[*Account], _ int64, meta klar.Meta, item T) error {
		if c.User == nil || c.User.Access == nil {
			return c.Fail(403, "forbidden", "No access.", "Ingen tilgang.")
		}
		perm := readPerm
		if c.R != nil && c.R.Method != http.MethodGet && c.R.Method != http.MethodHead && len(writePerm) > 0 && writePerm[0] != "" {
			perm = writePerm[0]
		}
		scope := c.User.Access.ScopeOf(perm)
		switch scope {
		case ScopeAll:
			return nil
		case ScopeDepartment:
			if c.User.Access.UserID > 0 && meta.OwnerID == c.User.Access.UserID {
				return nil
			}
			if deptOf != nil && c.User.Access.Department != "" && deptOf(item) == c.User.Access.Department {
				return nil
			}
			return c.NotFound()
		case ScopeTeam:
			if c.User.Access.UserID > 0 && meta.OwnerID == c.User.Access.UserID {
				return nil
			}
			if teamOf != nil && c.User.Access.Team != "" && teamOf(item) == c.User.Access.Team {
				return nil
			}
			return c.NotFound()
		case ScopeOwn:
			if c.User.Access.UserID > 0 && meta.OwnerID == c.User.Access.UserID {
				return nil
			}
			return c.NotFound()
		default:
			return c.Fail(403, "forbidden", "You do not have permission for this action.", "Du har ikke tilgang til denne handlingen.")
		}
	}
}
