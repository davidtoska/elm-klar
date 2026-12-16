package main

// routes lists the whole API from one table (COMMON 1.7). Every route names the
// permission it needs; permissions.go says which roles hold it. A route with an empty
// permission needs only a session. The demo routes exist only with --demo.
func (s *Server) routes() {
	s.add(route{kind: kindRead, method: "GET", pattern: "/api/health", handler: health, public: true})
	s.add(route{kind: kindWrite, method: "POST", pattern: "/api/session", handler: signIn, public: true, noKey: true})
	s.read("/api/session", "", currentSession)
	s.write("DELETE", "/api/session", "", signOut)
	s.write("PUT", "/api/preferences", "", savePreferences)
	if s.demo {
		s.add(route{kind: kindRead, method: "GET", pattern: "/api/demo-users", handler: demoUserList, public: true})
		s.add(route{kind: kindWrite, method: "POST", pattern: "/api/demo-session", permission: "", handler: demoSwitch, noKey: true})
	}
	s.read("/api/roles", "ticket.read", rolesAnswer)
	s.read("/api/counts", "", counts)

	s.read("/api/tickets", "ticket.read", listTickets)
	s.write("POST", "/api/tickets", "ticket.create", createTicket)
	s.read("/api/tickets/export.csv", "ticket.export", exportTickets)
	s.write("POST", "/api/tickets/bulk", "ticket.bulk", bulkTickets)
	s.read("/api/tickets/{id}", "ticket.read", showTicket)
	s.write("PUT", "/api/tickets/{id}", "ticket.update", updateTicket)
	s.write("POST", "/api/tickets/{id}/messages", "ticket.reply", postMessage)
	s.write("POST", "/api/tickets/{id}/macros/{macro}", "macro.use", applyMacro)
	s.write("POST", "/api/tickets/{id}/csat", "ticket.update", rateTicket)

	s.read("/api/customers", "customer.read", listCustomers)
	s.read("/api/customers/{id}", "customer.read", showCustomer)
	s.read("/api/organisations", "customer.read", listOrganisations)
	s.read("/api/organisations/{id}", "customer.read", showOrganisation)

	s.read("/api/users", "ticket.read", listUsers)
	s.write("POST", "/api/users", "user.manage", createUser)
	s.write("PUT", "/api/users/{id}", "user.manage", updateUser)
	s.read("/api/queues", "ticket.read", listQueues)
	s.read("/api/topics", "ticket.read", listTopics)
	s.read("/api/tags", "ticket.read", listTags)
	s.write("POST", "/api/tags", "tag.manage", createTag)

	s.read("/api/macros", "macro.read", listMacros)
	s.write("POST", "/api/macros", "macro.write", saveMacro)
	s.write("PUT", "/api/macros/{id}", "macro.write", saveMacro)
	s.write("DELETE", "/api/macros/{id}", "macro.write", deleteMacro)
	s.read("/api/sla", "ticket.read", listPolicies)
	s.write("PUT", "/api/sla", "sla.write", savePolicies)
	s.read("/api/sla/plans", "ticket.read", listSlaPlans)
	s.read("/api/calendars", "ticket.read", listCalendars)
	s.read("/api/sla/preview", "ticket.read", slaPreview)

	s.read("/api/views", "ticket.read", listViews)
	s.write("POST", "/api/views", "view.save", createView)
	s.write("PUT", "/api/views/{key}", "view.save", updateView)
	s.write("DELETE", "/api/views/{key}", "view.save", deleteView)

	s.read("/api/dashboard", "report.read", dashboard)
	s.read("/api/audit", "audit.read", listAudit)
	s.read("/api/search", "ticket.read", search)
}
