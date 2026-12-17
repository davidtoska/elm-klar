package main

import klar "github.com/davidtoska/elm-klar/klar-go"

// routes lists the whole API from one table (COMMON 1.7). Every route names the
// permission it needs; permissions.go says which roles hold it. klar.SignedIn is a
// route that needs only a session. klar-go adds health and the session routes; the demo
// routes exist only with --demo.
func (s *Server) routes() {
	a := s.app
	a.Route("PUT /api/preferences", klar.SignedIn, handle(savePreferences))
	a.Route("PUT /api/me", klar.SignedIn, handle(saveProfile))
	if s.demo {
		a.Route("GET /api/demo-users", klar.Public, handle(demoUserList))
		a.Query("POST /api/demo-session", klar.SignedIn, handle(s.demoSwitch))
		a.Route("POST /api/demo/customer-reply", "demo.simulate", handle(demoCustomerReply))
		a.Query("POST /api/demo/presence", "demo.simulate", handle(s.demoPresence))
		a.Route("POST /api/demo/new-ticket", "demo.simulate", handle(demoNewTicket))
		a.Route("POST /api/demo/csat", "demo.simulate", handle(demoCsat))
	}
	a.Route("GET /api/roles", "ticket.read", handle(rolesAnswer))
	a.Route("GET /api/counts", klar.SignedIn, handle(counts))
	a.Route("GET /api/changes", klar.SignedIn, handle(changes))
	a.Route("GET /api/notifications", klar.SignedIn, handle(listNotifications))
	a.Route("POST /api/notifications/read", klar.SignedIn, handle(markNotifications("read_at")))
	a.Route("POST /api/notifications/dismiss", klar.SignedIn, handle(markNotifications("dismissed_at")))

	a.Route("GET /api/inbox", "ticket.read", handle(listInbox))
	a.Route("POST /api/inbox/next", "ticket.assignSelf", handle(takeNext))
	a.Route("GET /api/tickets", "ticket.read", handle(listTickets))
	a.Route("POST /api/tickets", "ticket.create", handle(createTicket))
	a.Route("GET /api/tickets/export.csv", "ticket.export", handle(exportTickets))
	a.Route("POST /api/tickets/bulk", "ticket.bulk", handle(bulkTickets))
	a.Route("GET /api/tickets/{id}", "ticket.read", handle(showTicket))
	a.Route("PUT /api/tickets/{id}", "ticket.update", handle(updateTicket))
	a.Route("GET /api/tickets/{id}/messages", "ticket.read", handle(listMessages))
	a.Route("POST /api/tickets/{id}/messages", "ticket.reply", handle(postMessage))
	a.Route("POST /api/tickets/{id}/merge", "ticket.merge", handle(mergeTickets))
	a.Route("POST /api/tickets/{id}/link", "ticket.update", handle(linkProblem))
	a.Route("POST /api/tickets/{id}/solve-incidents", "ticket.bulk", handle(solveIncidents))
	a.Route("GET /api/tickets/{id}/presence", "ticket.read", handle(s.ticketPresence))
	a.Route("POST /api/tickets/{id}/snooze", "ticket.update", handle(snoozeTicket))
	a.Route("PUT /api/tickets/{id}/draft", "ticket.reply", handle(putDraft))
	a.Route("POST /api/tickets/{id}/macros/{macro}", "macro.use", handle(applyMacro))
	a.Route("POST /api/tickets/{id}/followers", "ticket.update", handle(setFollowers))

	a.Route("GET /api/tickets/{id}/suggestions", "assist.use", handle(listSuggestions))
	a.Route("POST /api/tickets/{id}/suggestions", "assist.use", handle(generateSuggestions))
	a.Route("POST /api/tickets/{id}/suggestions/decisions", "assist.use", handle(decideSuggestions))

	a.Route("GET /api/customers", "customer.read", handle(listCustomers))
	a.Route("GET /api/customers/export.csv", "customer.export", handle(exportCustomers))
	a.Route("GET /api/customers/{id}", "customer.read", handle(showCustomer))
	a.Route("POST /api/customers", "customer.write", handle(createCustomer))
	a.Route("PUT /api/customers/{id}", "customer.write", handle(updateCustomer))
	a.Route("GET /api/organisations", "customer.read", handle(listOrganisations))
	a.Route("GET /api/organisations/{id}", "customer.read", handle(showOrganisation))

	a.Route("GET /api/users", "ticket.read", handle(listUsers))
	a.Route("POST /api/users", "user.manage", handle(createUser))
	a.Route("GET /api/users/{id}", "user.manage", handle(getUser))
	a.Route("PUT /api/users/{id}", "user.manage", handle(updateUser))
	a.Route("GET /api/queues", "ticket.read", handle(listQueues))
	a.Route("GET /api/topics", "ticket.read", handle(listTopics))
	a.Route("GET /api/tags", "ticket.read", handle(listTags))
	a.Route("POST /api/tags", "tag.manage", handle(createTag))
	a.Route("PUT /api/tags/{id}", "tag.manage", handle(updateTag))
	a.Route("PUT /api/queues/{id}", "queue.manage", handle(updateQueue))
	a.Route("PUT /api/queues/{id}/members", "queue.manage", handle(setQueueMembers))

	a.Route("GET /api/macros", "macro.read", handle(listMacros))
	a.Route("POST /api/macros", "macro.write", handle(saveMacro))
	a.Query("POST /api/macros/preview", "macro.write", handle(previewMacro))
	a.Route("PUT /api/macros/{id}", "macro.write", handle(saveMacro))
	a.Route("DELETE /api/macros/{id}", "macro.write", handle(deleteMacro))
	a.Route("GET /api/sla", "ticket.read", handle(listPolicies))
	a.Route("PUT /api/sla", "sla.write", handle(savePolicies))
	a.Route("GET /api/sla/plans", "ticket.read", handle(listSlaPlans))
	a.Route("GET /api/calendars", "ticket.read", handle(listCalendars))
	a.Route("GET /api/sla/preview", "ticket.read", handle(slaPreview))

	a.Route("GET /api/automations", "automation.read", handle(listAutomations))
	a.Route("POST /api/automations", "automation.write", handle(createAutomation))
	a.Route("GET /api/automations/{id}", "automation.read", handle(showAutomation))
	a.Route("PUT /api/automations/{id}", "automation.write", handle(saveAutomation))
	a.Route("DELETE /api/automations/{id}", "automation.write", handle(deleteAutomation))
	a.Route("PUT /api/automations/order", "automation.write", handle(orderAutomations))
	a.Query("POST /api/automations/match-count", "automation.write", handle(matchCount))
	a.Route("POST /api/automations/dry-run", "automation.write", handle(dryRun))
	a.Route("GET /api/automation-runs", "automation.read", handle(listAutomationRuns))

	a.Route("GET /api/views", "ticket.read", handle(listViews))
	a.Route("POST /api/views", "view.save", handle(createView))
	a.Route("PUT /api/views/{key}", "view.save", handle(updateView))
	a.Route("DELETE /api/views/{key}", "view.save", handle(deleteView))

	a.Route("GET /api/dashboard/{tile}", "ticket.read", handle(s.dashboardTile))
	a.Route("GET /api/reports/sla", "report.read", handle(slaReport))
	a.Route("GET /api/reports/volume", "report.read", handle(volumeReport))
	a.Route("GET /api/audit/export.csv", "audit.read", handle(exportAudit))
	a.Route("GET /api/print/ticket/{id}", "ticket.read", handle(printTicket))
	a.Route("GET /api/audit", "audit.read", handle(listAudit))
	a.Route("GET /api/kb/categories", "kb.read", handle(listKbCategories))
	a.Route("GET /api/kb/articles", "kb.read", handle(listKbArticles))
	a.Route("GET /api/kb/articles/{id}", "kb.read", handle(showKbArticle))
	a.Route("GET /api/search", "ticket.read", handle(search))
}
