package main

// registerTable is the route table: every API route that needs a session, each with the
// permission it needs and the wrapper that registers it (read, write, query or upload).
// Sign-in, sign-out, the session and the demo users are in registerAuth: they take no key
// and no permission. Tests walk s.table.
//
// Slice F1 keeps only what the five remaining screens use, plus search and the audit list.
// The other handlers return with the slices of plan section 10.
func (s *Server) registerTable() {
	s.read("GET /api/orders", "order.read", s.orderList)
	s.read("GET /api/orders/{id}", "order.read", s.orderDetail)
	s.read("GET /api/vehicles", "vehicle.read", s.vehicleList)
	s.read("GET /api/dashboard", "report.read", s.dashboard)
	s.read("GET /api/search", "report.read", s.search)
	s.read("GET /api/audit", "audit.read", s.auditList)
}
