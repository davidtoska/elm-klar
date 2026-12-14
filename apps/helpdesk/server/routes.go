package main

// routes lists the whole API. Roles: agent < lead < admin; min is the lowest role
// that may call the route. Every write needs an Idempotency-Key (except sign-in).
func (s *Server) routes() {
	any1, lead, admin := opts{}, opts{min: rank("lead")}, opts{min: rank("admin")}

	s.handle("GET /api/health", opts{public: true}, health)
	s.handle("POST /api/session", opts{public: true, noKey: true}, signIn)
	s.handle("GET /api/session", any1, currentSession)
	s.handle("DELETE /api/session", opts{noKey: true}, signOut)
	s.handle("PUT /api/me", any1, updateMe)

	s.handle("GET /api/tickets", any1, listTickets)
	s.handle("POST /api/tickets", any1, createTicket)
	s.handle("GET /api/tickets/{id}", any1, showTicket)
	s.handle("PUT /api/tickets/{id}", any1, updateTicket)
	s.handle("POST /api/tickets/{id}/messages", any1, postMessage)
	s.handle("POST /api/tickets/{id}/macros/{macro}", any1, applyMacro)
	s.handle("POST /api/tickets/{id}/csat", any1, rateTicket)

	s.handle("GET /api/customers", any1, listCustomers)
	s.handle("GET /api/customers/{id}", any1, showCustomer)
	s.handle("GET /api/organisations", any1, listOrganisations)
	s.handle("GET /api/organisations/{id}", any1, showOrganisation)

	s.handle("GET /api/users", any1, listUsers)
	s.handle("POST /api/users", admin, createUser)
	s.handle("PUT /api/users/{id}", admin, updateUser)
	s.handle("GET /api/queues", any1, listQueues)
	s.handle("GET /api/tags", any1, listTags)
	s.handle("POST /api/tags", lead, createTag)

	s.handle("GET /api/macros", any1, listMacros)
	s.handle("POST /api/macros", lead, saveMacro)
	s.handle("PUT /api/macros/{id}", lead, saveMacro)
	s.handle("DELETE /api/macros/{id}", lead, deleteMacro)
	s.handle("GET /api/sla", any1, listPolicies)
	s.handle("PUT /api/sla", lead, savePolicies)

	s.handle("GET /api/views", any1, listViews)
	s.handle("POST /api/views", any1, createView)
	s.handle("DELETE /api/views/{id}", any1, deleteView)

	s.handle("GET /api/dashboard", any1, dashboard)
	s.handle("GET /api/audit", lead, listAudit)
	s.handle("GET /api/search", any1, search)
}
