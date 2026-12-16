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
	table := s.baseRoutes()
	if s.clk != nil && s.clk.mode == "frozen" {
		table = append(table, route{"write", "POST", "/api/simulator/step", "simulator.inject", false, s.simulatorStep})
	}
	return table
}

func (s *Server) baseRoutes() []route {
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
		{"read", "GET", "/api/changes", signedIn, false, s.getChanges},
		{"read", "GET", "/api/overview/tiles/{name}", "service.read", false, s.getTile},
		{"read", "GET", "/api/overview/deploys", "service.read", false, s.getOverviewDeploys},
		{"read", "GET", "/api/logs", "logs.read", false, s.listLogs},
		{"read", "GET", "/api/logs/histogram", "logs.read", false, s.logHistogram},
		{"read", "GET", "/api/logs/export.csv", "logs.export", false, s.exportLogs},
		{"read", "GET", "/api/logs/tail", "logs.read", false, s.tailLogs},
		{"read", "GET", "/api/logs/{id}", "logs.read", false, s.getLog},
		{"read", "GET", "/api/logs/{id}/context", "logs.read", false, s.logContext},
		{"read", "GET", "/api/traces/{id}", "logs.read", false, s.traceLines},
		{"read", "GET", "/api/alerts", "alert.read", false, s.listFiring},
		{"write", "POST", "/api/alerts/unack", "alert.ack", false, s.unackAlert},
		{"write", "POST", "/api/alerts/{id}/ack", "alert.ack", false, s.ackAlert},
		{"read", "GET", "/api/alert-rules", "alert.read", false, s.listAlertRules},
		{"read", "GET", "/api/alert-rules/{id}", "alert.read", false, s.getAlertRule},
		{"read", "GET", "/api/alert-rules/{id}/events", "alert.read", false, s.listRuleEvents},
		{"write", "POST", "/api/alert-rules", "alert.edit", false, s.createAlertRule},
		{"write", "PUT", "/api/alert-rules/{id}", "alert.edit", false, s.updateAlertRule},
		{"write", "PATCH", "/api/alert-rules/{id}/enabled", "alert.edit", false, s.setAlertRuleEnabled},
		{"write", "DELETE", "/api/alert-rules/{id}", "alert.edit", false, s.deleteAlertRule},
		{"read", "GET", "/api/silences", "alert.read", false, s.listSilences},
		{"write", "POST", "/api/silences", "alert.silence", false, s.createSilence},
		{"write", "PUT", "/api/silences/{id}", "alert.silence", false, s.updateSilence},
		{"write", "POST", "/api/silences/{id}/end", "alert.silence", false, s.endSilence},
		{"read", "GET", "/api/simulator", "simulator.inject", false, s.getSimulator},
		{"write", "POST", "/api/simulator/scenarios", "simulator.inject", false, s.runScenario},
		{"write", "POST", "/api/simulator/faults/{id}/end", "simulator.inject", false, s.endFault},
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
