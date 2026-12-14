package main

// registerTable is the route table: every API route that needs a session, each with the
// permission it needs and the wrapper that registers it (read, write, query or upload).
// Sign-in, sign-out, the session, health, the demo users and the demo switch are in
// registerAuth: they take no key and no permission. Tests walk s.table.
//
// Slice F1 keeps only what the five remaining screens use, plus search and the audit list.
// The other handlers return with the slices of plan section 10.
func (s *Server) registerTable() {
	s.write("PUT /api/preferences", anySignedIn, s.savePreferences)
	s.write("PUT /api/preferences/ui", anySignedIn, s.saveUI)
	s.write("PUT /api/session/password", anySignedIn, s.changePassword)
	s.read("GET /api/rules", anySignedIn, s.rules)
	s.read("GET /api/orders", "order.read", s.orderList)
	s.read("GET /api/orders/export.csv", "export.csv", s.orderExport)
	s.read("GET /api/vehicles/export.csv", "export.csv", s.vehicleExport)
	s.read("GET /api/orders/{id}", "order.read", s.orderDetail)
	s.read("GET /api/routes", "route.read", s.routeList)
	s.read("GET /api/routes/{id}", "route.read", s.routeDetail)
	s.read("GET /api/customers/search", "customer.read", s.customerSearch)
	s.read("GET /api/addresses", "customer.read", s.addressList)
	s.read("GET /api/depots", anySignedIn, s.depotList)
	s.read("GET /api/areas", anySignedIn, s.areaList)
	s.read("GET /api/vehicles", "vehicle.read", s.vehicleList)
	s.read("GET /api/dashboard", "report.read", s.dashboard)
	s.read("GET /api/search", "report.read", s.search)
	s.read("GET /api/audit", "audit.read", s.auditList)
}
