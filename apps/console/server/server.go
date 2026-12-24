package main

import (
	"context"
	"crypto/rand"
	"io"
	"io/fs"
	"net"
	"net/http"
	"os"
	"os/signal"
	"slices"
	"strings"
	"sync"
	"syscall"
	"time"

	"klar-console/public"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Problem is every API error (COMMON 1.11).
type Problem = klar.Problem

// Ctx is one request. It is klar's, wrapped so the application can hang its own helpers on it.
type Ctx struct {
	*klar.Ctx[*User]
	s *Server
}

type handler func(c *Ctx) (any, error)

// Server wires the routes. now is the one clock; handlers never call time.Now.
type Server struct {
	app      *klar.App[*User]
	store    *Store
	routes   []route
	byRoute  map[string]route // by "METHOD /pattern", as the mux names it
	closedOK map[string]bool  // the routes a member of a closed tenant may still reach
	now      func() time.Time
	random   io.Reader // the source of key secrets; a test injects a fixed one
	demo     bool
	fault    string
	pollMs   int
	hit      func(pattern string)
	tiles    sync.Map // dashboard tile answers keyed by tile and latest audit id (dashboard.go)
}

// newServer opens the database (never reset), brings its schema up to date and registers the
// routes. cfg.public empty means the embedded client.
func newServer(database string, cfg config) (*Server, error) {
	var files fs.FS = public.Files
	if cfg.public != "" {
		files = os.DirFS(cfg.public)
	}
	s := &Server{now: cfg.clock(), random: rand.Reader, demo: cfg.demo, fault: cfg.fault, pollMs: cfg.pollMs, closedOK: map[string]bool{}, byRoute: map[string]route{}}
	app, err := klar.Open(klar.Config[*User]{
		Name:          "console",
		Database:      database,
		Migrations:    migrations,
		Files:         files,
		Now:           func() time.Time { return s.now() },
		LoadUser:      loadUser,
		Credentials:   credentials,
		Session:       func(c *klar.Ctx[*User]) (any, error) { return s.sessionBody(&Ctx{c, s}) },
		Tenant:        s.tenant,
		SessionPolicy: s.sessionPolicy,
	})
	if err != nil {
		return nil, err
	}
	s.app, s.store = app, &Store{app.DB()}
	for _, rt := range routeTable(cfg.demo) {
		s.register(rt)
	}
	return s, nil
}

// register adds one route of the table to klar. The scope says whose permission it asks:
// platform and tenant routes ask the route's own (the user is the one of the tenant when the
// pattern has {tenant}), signedIn and open ask none.
func (s *Server) register(rt route) {
	s.routes = append(s.routes, rt)
	s.byRoute[rt.method+" "+rt.pattern] = rt
	pattern, permission := rt.method+" "+rt.pattern, rt.permission
	switch rt.scope {
	case "open":
		permission = klar.Public
	case "signedIn":
		permission = klar.SignedIn
	}
	if rt.closedOK {
		s.closedOK[pattern] = true
	}
	if rt.kind == "query" {
		s.app.Query(pattern, permission, s.wrap(rt))
	} else {
		s.app.Route(pattern, permission, s.wrap(rt))
	}
}

// wrap applies what klar does not know: the suspended tenant, then counts a change made in a
// support view (its other rules run in Config.Tenant, before the permission is asked).
// KLAR-GO GAP: no hook between a route's permission check and its handler.
func (s *Server) wrap(rt route) klar.Handler[*User] {
	return func(kc *klar.Ctx[*User]) (any, error) {
		c := &Ctx{kc, s}
		if rt.kind == "write" && rt.scope == "tenant" && c.User.tenantStatus == "suspended" && !strings.HasPrefix(rt.permission, "billing.") {
			return nil, c.Fail(409, "tenantSuspended", "This organisation is suspended.", "Organisasjonen er suspendert.")
		}
		out, err := rt.handler(c)
		if err == nil && rt.scope != "open" && c.User.imp != nil && rt.kind == "write" && !rt.impOK {
			_, err = c.DB.Exec(`UPDATE impersonations SET writes=writes+1 WHERE id=?`, c.User.imp.ID)
		}
		return out, err
	}
}

func (s *Server) ServeHTTP(w http.ResponseWriter, r *http.Request) {
	if isV1(r.URL.Path) {
		s.serveV1(w, r)
		return
	}
	if s.fault != "" && slices.Contains(strings.Split(s.fault, ","), r.URL.Path) {
		w.Header().Set("Content-Type", "application/json; charset=utf-8")
		w.WriteHeader(500)
		_, _ = w.Write([]byte(`{"code":"internal","message":"Something went wrong on the server.","fields":{}}` + "\n"))
		return
	}
	s.app.ServeHTTP(w, r)
	if s.hit != nil {
		s.hit(r.Pattern)
	}
}

func (c *Ctx) forbidden() *Problem {
	return c.Fail(403, "forbidden", "Your role may not do this.", "Rollen din har ikke tilgang til dette.")
}

// moment turns a stored RFC 3339 text into Unix milliseconds for JSON (COMMON 1.11); an
// empty or unreadable text is null.
func moment(text string) *int64 {
	t, err := time.Parse(time.RFC3339, text)
	if err != nil {
		return nil
	}
	ms := t.UnixMilli()
	return &ms
}

// serve answers on the listener until an interrupt. The server's own ServeHTTP is in front of
// klar's: it answers /v1 (bearer keys) and the test-only --fault.
// KLAR-GO GAP: App.Serve takes no wrapping handler.
func (s *Server) serve(l net.Listener) error {
	server := &http.Server{Handler: s, ReadHeaderTimeout: 5 * time.Second, IdleTimeout: 60 * time.Second}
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
