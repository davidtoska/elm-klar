package klar

import (
	"context"
	"database/sql"
	"fmt"
	"io/fs"
	"mime"
	"net"
	"net/http"
	"os"
	"os/signal"
	"path"
	"strings"
	"sync"
	"syscall"
	"time"

	"github.com/davidtoska/elm-klar/klar-go/internal/probe"
)

// The permission of a route that is not one of the application's own.
const (
	// Public is the permission of a route that needs no session and never reads one:
	// Ctx.User is the zero value even for a signed-in caller. A Public route only reads (a
	// GET or a Query); a change that anyone may call is Anyone.
	Public = "public"
	// Anyone is the permission of a route that anyone may call, signed in or not: the
	// session is read when the request carries one, so the handler answers a signed-in
	// user (Ctx.User, Ctx.Tenant) differently from a stranger (the zero User). No session,
	// an ended one, a wrong token or a tenant Config.Tenant refuses all leave the request
	// anonymous, never a 401. A change on it (a sign-up that ends in Ctx.SignIn) is, with a
	// session, a SignedIn change; without one it needs no Idempotency-Key and is never
	// replayed, since a key belongs to a user.
	Anyone = "anyone"
	// SignedIn is the permission of a route that any signed-in user may call.
	SignedIn = "session"
)

// Account is the application's signed-in user. Use a pointer to the application's own
// user type: klar.Config[*User].
type Account interface {
	// Can tells whether the user holds a permission named by a route or by Ctx.Require.
	Can(permission string) bool
	// AuditName is the name the audit trail shows for what the user did.
	AuditName() string
}

// Config is what the application says once. Name, Database, LoadUser, Credentials and
// Session are required.
type Config[U Account] struct {
	// Name is one lower-case word: it names the session cookie and the log lines, and
	// GET /api/health answers with it.
	Name string
	// Database is the path of the SQLite file. It is made when missing, never reset.
	Database string
	// Migrations is the application's schema; see Migration.
	Migrations []Migration
	// Files is the built client. A path that is no file gets index.html when a browser opens
	// it as a page (its Accept names text/html), so the client can route by URL, also one
	// whose last segment has a dot (/users/ada@example.com). To any other request a missing
	// path with a dot in its last segment is a 404, so a wrong script or image name never
	// gets HTML. The Content-Security-Policy lets index.html start the client only from files
	// here, never from a script written in the page (see "The client" in the package
	// documentation). Nil serves only the API. A page (.html) is sent with
	// Cache-Control: no-store, so Back after sign-out shows nothing from a cache; every
	// other file with no-cache and an ETag, so an unchanged file is a 304. Text files (js,
	// css, html, svg, json) go gzipped to a browser that takes it: ship them as they are
	// built, and look at the transferred size, not the file's.
	Files fs.FS
	// Now is the clock of every handler and stored moment, and of the sign-in throttle (five
	// wrong passwords for one address inside a minute): a clock that stands still keeps a
	// throttled address locked until it moves past the minute. Nil is the real clock.
	Now func() time.Time

	// LoadUser returns the user with this id, or sql.ErrNoRows when the account is gone
	// or may no longer sign in. It runs on every request with a session.
	LoadUser func(db DB, id int64) (U, error)
	// Credentials returns the id and the stored password hash (HashPassword) of the
	// account with this email address, which arrives trimmed and in lower case, or
	// sql.ErrNoRows when there is none that may sign in.
	Credentials func(db DB, email string) (id int64, passwordHash string, err error)
	// Session builds what the client gets about the signed-in user: the answer of
	// GET /api/session and of a sign-in. Never put Ctx.SessionToken in it: the page reads
	// this answer, and the token is the HttpOnly cookie's secret.
	Session func(c *Ctx[U]) (any, error)

	// Language answers the language a signed-in user has chosen in the application, "en" or
	// "nb"; "" (or any other text) leaves the choice to the Accept-Language header, which a
	// browser always sends. It holds for Ctx.Say, Fail, Fields and every error, and is named
	// in the answer's Content-Language. It is asked on each request with a session, right
	// after LoadUser (so c.User is the user LoadUser gave, and Config.Tenant has not run),
	// and by Ctx.SignIn for the new user; let LoadUser read the choice with the user. A
	// request without a user (a Public route, a failed sign-in) follows the header. Nil
	// always follows the header.
	//
	//	Language: func(c *klar.Ctx[*User]) string { return c.User.Language },
	Language func(c *Ctx[U]) string

	// PermissionName is what people call a permission, in English and Norwegian, for the 403
	// of a route's permission and of Ctx.Require: "Your role may not do this. It needs the
	// permission \"Close tickets\"." Nil, or an empty name, leaves the second sentence out;
	// the permission's code is never in the message, only in the body's member "permission".
	//
	//	PermissionName: func(code string) (en, nb string) { p := permissions[code]; return p.En, p.Nb },
	PermissionName func(code string) (en, nb string)

	// Wrap puts the application's own handler in front of the package's: it gets a handler
	// that serves the App (not the *App itself) and returns what ServeHTTP and Serve then both run. It is called once, by Open. Use it
	// for what is not a route under /api/: a plain handler for another prefix (/v1 with API
	// keys), a request log. A request the wrapper answers itself gets none of the package's
	// checks: no session, permission, origin check, Idempotency-Key, transaction, audit row
	// or security header. Nil serves the App alone.
	//
	// A path outside /api/ that needs the session and the checks is a route all the same: Wrap
	// gives next the request with the path under /api/. See "A proxy, a prefix, another path"
	// in the package documentation, also for a server mounted under a prefix.
	//
	// Open calls Wrap before it returns, so there is no *App yet. A handler that needs the
	// database declares the variable before Open and reads it when a request comes, never
	// while Wrap builds the handler:
	//
	//	var app *klar.App[*User]
	//	app, err := klar.Open(klar.Config[*User]{ // in the same scope, or := makes another app
	//		...
	//		Wrap: func(next http.Handler) http.Handler {
	//			mux := http.NewServeMux()
	//			mux.HandleFunc("GET /v1/orders", func(w http.ResponseWriter, r *http.Request) {
	//				serveOrders(app.DB(), w, r) // looks up the API key, then answers
	//			})
	//			mux.Handle("/", next)
	//			return mux
	//		},
	//	})
	Wrap func(next http.Handler) http.Handler

	// SessionHeader is for an API whose clients are not browsers, such as RealWorld's: the
	// session may then also come as "Authorization: Token <token>" or "Bearer <token>"
	// (the token from Ctx.SessionToken). False, the default, is the rule of every other
	// application: the cookie is the only credential and an Authorization header is ignored.
	//
	// A change whose session came in the header may leave out the Idempotency-Key, as such a
	// client knows nothing of it: the change still runs in one transaction with its audit,
	// but is neither stored nor replayed. A key it does send works as for the cookie, which
	// always needs one (no page of another site can set the header).
	SessionHeader bool

	// ErrorBody shapes the body of every error answer of the API, for an API whose public
	// spec has its own: RealWorld's {"errors":{"title":["can't be blank"]}}. It gets the
	// Problem as the package would send it (an error that is no Problem is already the 500
	// "internal") and returns the value sent as JSON with the Problem's Status, which it cannot
	// change. Return a non-nil value. Nil, the default, sends the Problem itself.
	//
	// The request tells which API was called, for an application that serves two with error
	// bodies of their own: return p itself for the routes that keep the package's. Its path is
	// the one of the route, after any rewriting in Wrap.
	ErrorBody func(r *http.Request, p *Problem) any

	// Tenant is for an application whose data is split into tenants (organisations,
	// warehouses): nil means it has none. It runs on every signed-in request, after the
	// session and before the route's permission, with the tenant of the route or 0 when
	// the pattern has none. The route's tenant is its {tenant} wildcard, named exactly so
	// ("/api/tenants/{tenant}/members"): a wildcard of any other name is not read.
	//
	// It returns the tenant the request acts in, which Ctx.Tenant then gives: the route's
	// own; for 0 the one the session belongs to (a member's organisation), or 0 for none
	// (staff outside every tenant, where a List with Tenant keeps every row). And it
	// returns the user as they are inside that tenant, never nil with a nil error (that is
	// a 500): their Can answers the tenant's permissions, so the route's permission and
	// Ctx.Require are checked in the tenant. c.User is the user LoadUser gave; c.DB and
	// c.R are the request's.
	//
	// sql.ErrNoRows says the user may not know of the tenant, or it does not exist: a 404,
	// as for any record. Any Problem (a closed tenant: c.Fail(409, ...)) is answered as it
	// is. Two exceptions: on GET and DELETE /api/session an error is set aside and the
	// request goes on in no tenant, so a member of a closed tenant can still see why and
	// sign out; at sign-in, which asks it too (of the user who signs in), sql.ErrNoRows
	// refuses the sign-in as a wrong password would, and a Problem refuses it as it is.
	Tenant func(c *Ctx[U], tenant int64) (int64, U, error)

	// SessionPolicy is the application's rule for a session, asked on every request that
	// carries one (after LoadUser, before Config.Tenant) and at every sign-in (POST
	// /api/session and Ctx.SignIn, of the session about to be made). nil, the default,
	// keeps the package's rule alone: a session lasts twelve hours.
	//
	// It reads c.Session() (when it began, when it was last used, this request's client
	// address, when its second factor was confirmed), c.User as LoadUser gave it, c.R (the
	// route is c.R.Pattern) and c.DB, and answers:
	//
	//   - nil: the request goes on; the package notes the use (last_seen_at, to the minute,
	//     and address in klar_sessions), so an idle rule needs no table of the application's.
	//   - sql.ErrNoRows: the session has ended (past the tenant's lifetime, idle too long):
	//     it is deleted and the request is the 401 of an ended session (anonymous on an
	//     Anyone route). At POST /api/session it answers exactly as a wrong password does
	//     (401 badCredentials, audit row auth.failed, counted by the throttle), so the
	//     answer does not tell that the password was right.
	//   - a Problem (an address outside the allow-list: 403; a second factor still due:
	//     403 with the application's own code): that is the answer and the session stays.
	//     At sign-in it refuses the sign-in and no session is made; at POST /api/session it
	//     also writes auth.failed with the Problem's code and counts as a failure for the
	//     throttle, but its answer tells the caller the password was right: return
	//     sql.ErrNoRows instead where that must not show. A second-factor rule lets the
	//     routes that sign in and those that take the code (and GET /api/session, whose
	//     Config.Session tells the client a code is due) pass. Only the package's own
	//     DELETE /api/session goes on whatever the policy answers, so a refused session can
	//     sign out; an application's own sign-out route is asked like any other route.
	//
	// Any other error is a 500. A session never outlives its twelve hours: the policy
	// only shortens it.
	//
	//	SessionPolicy: func(c *klar.Ctx[*User]) error {
	//		p, err := policyOf(c.DB, c.User.TenantID)
	//		s, now := c.Session(), c.Now()
	//		switch {
	//		case err != nil:
	//			return err
	//		case now.Sub(s.Started) >= p.Lifetime, now.Sub(s.LastSeen) >= p.Idle:
	//			return sql.ErrNoRows
	//		case !p.allows(s.Address): // "203.0.113.7", no port
	//			return c.Fail(403, "addressNotAllowed", "...", "...")
	//		case p.RequireCode && s.SecondFactor.IsZero() && !openWithoutCode[c.R.Pattern]:
	//			return c.Fail(403, "secondFactor", "Enter your code.", "Skriv inn koden.")
	//		}
	//		return nil
	//	},
	//
	// The change route that checks the code calls Ctx.ConfirmSecondFactor.
	SessionPolicy func(c *Ctx[U]) error
}

// Handler answers one request. The value it returns is sent as JSON with Ctx.Status
// (200 unless the handler set it); a File is sent as a download (or shown, File.Inline). An error is sent as a
// Problem.
type Handler[U Account] func(c *Ctx[U]) (any, error)

// Route describes one registered route, for a test that walks them all.
type Route struct {
	Method     string
	Pattern    string // the path, such as /api/orders/{id}
	Permission string
	// Kind is "read" (a GET), "write" (a change: JSON body and Idempotency-Key), "upload"
	// (a change too, with an Idempotency-Key, whose body is multipart/form-data, not JSON:
	// App.Upload) or "query" (a POST that only reads).
	Kind string
}

// App is one application: its database and its HTTP server. It is an http.Handler.
type App[U Account] struct {
	cfg    Config[U]
	db     *sql.DB
	mux    *http.ServeMux
	routes []Route

	handler http.Handler // serve, inside Config.Wrap
	files   clientFiles

	mu       sync.Mutex
	failures map[string][]time.Time // failed sign-ins by email address
	pruned   time.Time              // when old idempotency keys were last deleted
}

// Open opens the database, brings its schema up to date and returns the application with
// the routes of the package in place. Add the application's routes, then Serve.
func Open[U Account](cfg Config[U]) (*App[U], error) {
	switch {
	case cfg.Name == "":
		return nil, fmt.Errorf("klar: Config.Name is empty")
	case cfg.LoadUser == nil, cfg.Credentials == nil, cfg.Session == nil:
		return nil, fmt.Errorf("klar: Config.LoadUser, Credentials and Session are required")
	}
	if cfg.Now == nil {
		cfg.Now = time.Now
	}
	db, err := openDB(cfg.Database)
	if err != nil {
		return nil, err
	}
	if err = migrate(db, cfg.Migrations, cfg.Now()); err != nil {
		db.Close()
		return nil, err
	}
	a := &App[U]{cfg: cfg, db: db, mux: http.NewServeMux(), failures: map[string][]time.Time{}}
	a.handler = http.HandlerFunc(a.serve)
	if cfg.Wrap != nil {
		if a.handler = cfg.Wrap(a.handler); a.handler == nil {
			db.Close()
			return nil, fmt.Errorf("klar: Config.Wrap returned nil; return a handler that calls the one it got")
		}
	}
	a.mux.HandleFunc("/api/", func(w http.ResponseWriter, r *http.Request) {
		a.writeProblem(w, r, langOf(r), fail(404, "notFound", say(langOf(r), "No such route.", "Ruten finnes ikke.")))
	})
	a.Route("GET /api/health", Public, a.health)
	a.add("signIn", "POST /api/session", Public, 0, a.signIn)
	a.Route("GET /api/session", SignedIn, func(c *Ctx[U]) (any, error) { return a.cfg.Session(c) })
	a.Route("DELETE /api/session", SignedIn, a.signOut)
	return a, nil
}

// DB is the database itself, for work outside a request: seeding, a scheduled job, a test.
func (a *App[U]) DB() *sql.DB { return a.db }

// Close closes the database.
func (a *App[U]) Close() error { return a.db.Close() }

// Routes lists every route, the package's own included, in the order they were added.
func (a *App[U]) Routes() []Route { return append([]Route(nil), a.routes...) }

// Route adds a route. The pattern is a method and a path as http.ServeMux reads them
// ("GET /api/orders/{id}"); the permission is Public, Anyone, SignedIn or one of the
// application's own, asked of Account.Can.
//
// A GET runs the handler on the database. Any other method is a change: the request must
// carry an Idempotency-Key, and the handler runs in one transaction with its audit rows.
// A change is never Public (that panics); on Anyone a change without
// a session needs no key and is never replayed. With Config.SessionHeader a session by
// header may leave the key out too.
func (a *App[U]) Route(pattern, permission string, h Handler[U]) {
	kind := "write"
	if strings.HasPrefix(pattern, "GET ") {
		kind = "read"
	}
	a.add(kind, pattern, permission, 0, h)
}

// Query adds a POST that only reads, such as a search whose criteria do not fit in a URL:
// a JSON body, no Idempotency-Key, no transaction, no audit row.
func (a *App[U]) Query(pattern, permission string, h Handler[U]) {
	if !strings.HasPrefix(pattern, "POST ") {
		panic("klar: Query takes a POST route, got " + pattern)
	}
	a.add("query", pattern, permission, 0, h)
}

// add registers a route. maxBytes is the multipart limit of an upload, 0 for any other.
func (a *App[U]) add(kind, pattern, permission string, maxBytes int64, h Handler[U]) {
	method, route, ok := strings.Cut(pattern, " ")
	if !ok || !strings.HasPrefix(route, "/api/") {
		panic("klar: a route is a method and a path under /api/, got " + pattern)
	}
	if kind == "write" && permission == Public {
		panic("klar: a change cannot be Public; " + pattern + " is Anyone when anyone may call it (use Query for a public POST that only reads)")
	}
	if kind == "upload" && (permission == Public || permission == Anyone) {
		panic("klar: an upload needs a session; " + pattern + " cannot be " + permission)
	}
	if (permission == Public || permission == Anyone) && strings.Contains(route, "{tenant}") {
		panic("klar: " + pattern + " names {tenant} but is " + permission + "; a tenant needs a session")
	}
	if permission == "" {
		panic("klar: " + pattern + " has no permission; use klar.Public, klar.Anyone or klar.SignedIn when it needs none of the application's")
	}
	public := kind
	if kind == "signIn" {
		public = "query"
	}
	a.routes = append(a.routes, Route{Method: method, Pattern: route, Permission: permission, Kind: public})
	a.mux.HandleFunc(pattern, func(w http.ResponseWriter, r *http.Request) {
		c, err := a.prepare(w, r, permission, maxBytes)
		if err != nil {
			a.writeProblem(w, r, c.lang, err)
			return
		}
		change := kind == "write" || kind == "upload"
		var out any
		if change {
			out, err = a.change(c, h)
		} else {
			out, err = h(c)
		}
		if err != nil {
			if change {
				c.keepRefusal()
			}
			a.writeProblem(w, r, c.lang, c.withParams(err))
			return
		}
		if p := probe.Of(r); p != nil && p.Route != nil {
			p.Route(r.Pattern)
		}
		c.send(out)
	})
}

// ServeHTTP serves the API under /api/ and the built client everywhere else, inside
// Config.Wrap.
func (a *App[U]) ServeHTTP(w http.ResponseWriter, r *http.Request) { a.handler.ServeHTTP(w, r) }

func (a *App[U]) serve(w http.ResponseWriter, r *http.Request) {
	h := w.Header()
	h.Set("X-Content-Type-Options", "nosniff")
	h.Set("Referrer-Policy", "same-origin")
	h.Set("X-Frame-Options", "DENY")
	h.Set("Cross-Origin-Opener-Policy", "same-origin")
	h.Set("Permissions-Policy", "camera=(), microphone=(), geolocation=()")
	h.Set("Content-Security-Policy", "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; img-src 'self' data: blob:; connect-src 'self'; frame-ancestors 'none'; base-uri 'none'; form-action 'self'")
	if r.URL.Path == "/api" || strings.HasPrefix(r.URL.Path, "/api/") {
		h.Set("Cache-Control", "no-store")
		h.Set("Content-Language", langOf(r)) // until the route knows its user
		a.mux.ServeHTTP(w, r)
		return
	}
	h.Set("Cache-Control", "no-cache")
	a.static(w, r)
}

// static serves a file of the client, or index.html for a path that is not a file. A
// missing path with a dot is index.html only for a page navigation (/users/ada@example.com
// opened from a link) and a 404 for the rest, so a wrong script name does not get HTML.
func (a *App[U]) static(w http.ResponseWriter, r *http.Request) {
	if a.cfg.Files == nil {
		http.NotFound(w, r)
		return
	}
	name := strings.TrimPrefix(path.Clean("/"+r.URL.Path), "/")
	if name == "" {
		name = "index.html"
	}
	f, err := a.files.read(a.cfg.Files, name)
	if err != nil {
		if path.Ext(name) != "" && !opensPage(r) {
			http.NotFound(w, r)
			return
		}
		name = "index.html"
		if f, err = a.files.read(a.cfg.Files, name); err != nil {
			http.NotFound(w, r)
			return
		}
	}
	if t := mime.TypeByExtension(path.Ext(name)); t != "" {
		w.Header().Set("Content-Type", t)
	}
	if path.Ext(name) == ".html" {
		// The page is never kept: Back after sign-out must not show it from a cache.
		w.Header().Set("Cache-Control", "no-store")
	}
	f.send(w, r)
}

// opensPage tells whether a browser opens the path as a page: only then does its Accept name
// text/html. A script, a fetch and Elm's Http send */*, an image and a stylesheet their types.
func opensPage(r *http.Request) bool {
	if r.Method != http.MethodGet && r.Method != http.MethodHead {
		return false
	}
	for _, item := range strings.Split(strings.Join(r.Header.Values("Accept"), ","), ",") {
		if t, _, _ := strings.Cut(item, ";"); strings.EqualFold(strings.TrimSpace(t), "text/html") {
			return true
		}
	}
	return false
}

func (a *App[U]) health(c *Ctx[U]) (any, error) {
	var version int
	if err := c.DB.QueryRow(`SELECT COALESCE(MAX(version),0) FROM schema_migrations`).Scan(&version); err != nil {
		return nil, err
	}
	return map[string]any{"status": "ok", "app": a.cfg.Name, "schema": version}, nil
}

// Serve answers requests on the listener, as ServeHTTP does, until the process gets an interrupt or a
// termination signal, then lets the requests under way finish (five seconds at most).
func (a *App[U]) Serve(l net.Listener) error {
	server := &http.Server{Handler: a, ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second}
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
	if err := server.Serve(l); err != nil && err != http.ErrServerClosed {
		return err
	}
	stop()
	<-drained
	return nil
}
