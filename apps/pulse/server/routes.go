package main

import klar "github.com/davidtoska/elm-klar/klar-go"

// routes registers the application's routes. klar adds health and the session routes. A change
// (any method but GET) takes an Idempotency-Key and writes its audit row in one transaction.
func (s *Server) routes() {
	a := s.app
	if s.clk != nil && s.clk.mode == "frozen" {
		a.Route("POST /api/simulator/step", "simulator.inject", handle(s.simulatorStep))
	}
	a.Route("PUT /api/preferences", signedIn, handle(s.putPreferences))
	a.Route("PUT /api/profile", signedIn, handle(s.putProfile))
	if s.demo {
		a.Route("GET /api/demo-users", klar.Public, handle(s.demoUsers))
		a.Query("POST /api/demo-session", signedIn, handle(s.demoSwitch))
	}
	a.Route("GET /api/saved-views/{list}", signedIn, handle(s.getSavedViews))
	a.Route("PUT /api/saved-views/{list}", signedIn, handle(s.putSavedViews))
	a.Route("GET /api/users", "service.read", handle(s.listUsers))
	a.Route("GET /api/teams", "service.read", handle(s.listTeams))
	a.Route("GET /api/audit", "audit.read", handle(s.listAudit))
	a.Route("GET /api/services", "service.read", handle(s.listServices))
	a.Route("GET /api/services/export.csv", "service.read", handle(s.exportServices))
	a.Route("GET /api/services/{key}", "service.read", handle(s.getService))
	a.Route("POST /api/services", "service.edit", handle(s.createService))
	a.Route("PUT /api/services/{key}", "service.edit", handle(s.updateService))
	a.Route("DELETE /api/services/{key}", "service.archive", handle(s.archiveService))
	a.Route("GET /api/services/{key}/dependencies", "service.read", handle(s.getDependencies))
	a.Route("GET /api/services/{key}/impact", "service.read", handle(s.getImpact))
	a.Route("GET /api/services/{key}/deploys", "service.read", handle(s.listServiceDeploys))
	a.Route("GET /api/metrics/query", "metrics.read", handle(s.queryMetrics))
	a.Route("GET /api/metrics/matrix", "metrics.read", handle(s.getMatrix))
	a.Route("GET /api/changes", signedIn, handle(s.getChanges))
	a.Route("GET /api/overview/tiles/{name}", "service.read", handle(s.getTile))
	a.Route("GET /api/overview/deploys", "service.read", handle(s.getOverviewDeploys))
	a.Route("GET /api/logs", "logs.read", handle(s.listLogs))
	a.Route("GET /api/logs/histogram", "logs.read", handle(s.logHistogram))
	a.Route("GET /api/logs/export.csv", "logs.export", handle(s.exportLogs))
	a.Route("GET /api/logs/tail", "logs.read", handle(s.tailLogs))
	a.Route("GET /api/logs/{id}", "logs.read", handle(s.getLog))
	a.Route("GET /api/logs/{id}/context", "logs.read", handle(s.logContext))
	a.Route("GET /api/traces/{id}", "logs.read", handle(s.traceLines))
	a.Route("GET /api/alerts", "alert.read", handle(s.listFiring))
	a.Route("POST /api/alerts/unack", "alert.ack", handle(s.unackAlert))
	a.Route("POST /api/alerts/{id}/ack", "alert.ack", handle(s.ackAlert))
	a.Route("GET /api/alert-rules", "alert.read", handle(s.listAlertRules))
	a.Route("GET /api/alert-rules/{id}", "alert.read", handle(s.getAlertRule))
	a.Route("GET /api/alert-rules/{id}/events", "alert.read", handle(s.listRuleEvents))
	a.Route("POST /api/alert-rules", "alert.edit", handle(s.createAlertRule))
	a.Route("PUT /api/alert-rules/{id}", "alert.edit", handle(s.updateAlertRule))
	a.Route("PATCH /api/alert-rules/{id}/enabled", "alert.edit", handle(s.setAlertRuleEnabled))
	a.Route("DELETE /api/alert-rules/{id}", "alert.edit", handle(s.deleteAlertRule))
	a.Query("POST /api/alert-rules/preview", "alert.read", handle(s.previewRule))
	a.Route("GET /api/silences", "alert.read", handle(s.listSilences))
	a.Route("POST /api/silences", "alert.silence", handle(s.createSilence))
	a.Route("PUT /api/silences/{id}", "alert.silence", handle(s.updateSilence))
	a.Route("POST /api/silences/{id}/end", "alert.silence", handle(s.endSilence))
	a.Route("GET /api/simulator", "simulator.inject", handle(s.getSimulator))
	a.Route("POST /api/simulator/scenarios", "simulator.inject", handle(s.runScenario))
	a.Route("POST /api/simulator/faults/{id}/end", "simulator.inject", handle(s.endFault))
}
