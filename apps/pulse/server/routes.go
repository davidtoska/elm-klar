package main

// route is one row of the route table. kind is read, write, query, public or open:
//   - read: a GET; the person needs the permission.
//   - write: a change; permission, Idempotency-Key, one transaction, audit row, stored answer.
//   - query: a POST that only reads; permission, no key, no transaction, no audit.
//   - public: no session; exactly one route (GET /api/public/status, slice S21).
//   - open: handles the session itself (health, sign-in, the demo switch).
//
// Nothing reaches the mux except through this table, so tests can walk it.
type route struct {
	kind       string
	method     string
	pattern    string
	permission string
	demo       bool // registered only with --demo
	handler    handler
}

func (s *Server) routeTable() []route {
	return []route{
		{"open", "GET", "/api/health", "", false, s.health},
		{"open", "POST", "/api/session", "", false, s.signIn},
		{"read", "GET", "/api/session", signedIn, false, s.getSession},
		{"write", "DELETE", "/api/session", signedIn, false, s.signOut},
		{"write", "PUT", "/api/preferences", signedIn, false, s.putPreferences},
		{"write", "PUT", "/api/profile", signedIn, false, s.putProfile},
		{"open", "GET", "/api/demo-users", "", true, s.demoUsers},
		{"open", "POST", "/api/demo-session", "", true, s.demoSwitch},
		{"read", "GET", "/api/saved-views/{list}", signedIn, false, s.getSavedViews},
		{"write", "PUT", "/api/saved-views/{list}", signedIn, false, s.putSavedViews},
		{"read", "GET", "/api/users", "service.read", false, s.listUsers},
		{"read", "GET", "/api/teams", "service.read", false, s.listTeams},
		{"read", "GET", "/api/audit", "audit.read", false, s.listAudit},
		{"read", "GET", "/api/services", "service.read", false, s.listServices},
		{"read", "GET", "/api/services/export.csv", "service.read", false, s.exportServices},
		{"read", "GET", "/api/services/{key}", "service.read", false, s.getService},
		{"write", "POST", "/api/services", "service.edit", false, s.createService},
		{"write", "PUT", "/api/services/{key}", "service.edit", false, s.updateService},
		{"write", "DELETE", "/api/services/{key}", "service.archive", false, s.archiveService},
		{"read", "GET", "/api/services/{key}/dependencies", "service.read", false, s.getDependencies},
		{"read", "GET", "/api/services/{key}/impact", "service.read", false, s.getImpact},
		{"read", "GET", "/api/services/{key}/deploys", "service.read", false, s.listServiceDeploys},
		{"read", "GET", "/api/metrics/query", "metrics.read", false, s.queryMetrics},
		{"read", "GET", "/api/metrics/matrix", "metrics.read", false, s.getMatrix},
	}
}

func (s *Server) register() {
	s.routes = nil
	for _, r := range s.routeTable() {
		if r.demo && !s.demo {
			continue
		}
		s.routes = append(s.routes, r)
		s.mux.HandleFunc(r.method+" "+r.pattern, s.serve(r.kind, r.permission, r.handler))
	}
}

func (s *Server) health(c *Ctx) (any, error) {
	var one int
	if err := c.db.QueryRow(`SELECT 1`).Scan(&one); err != nil {
		return nil, err
	}
	return map[string]any{"status": "ok", "app": "pulse", "schema": s.store.schemaVersion()}, nil
}
