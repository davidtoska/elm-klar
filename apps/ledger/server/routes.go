package main

import "net/http"

// route is one line of the route table (COMMON 1.7). kind is the wrapper that registers
// it; tests walk the table, so nothing reaches the mux any other way.
type route struct {
	kind       string
	method     string
	pattern    string
	permission string
	maxBytes   int64 // upload routes only
	demoOnly   bool
	handler    handler
}

var routeTable = []route{
	{kind: kindRead, method: "GET", pattern: "/api/health", permission: permNone, handler: health},
	{kind: kindQuery, method: "POST", pattern: "/api/session", permission: permNone, handler: signIn},
	{kind: kindRead, method: "GET", pattern: "/api/session", permission: permAny, handler: getSession},
	{kind: kindWrite, method: "DELETE", pattern: "/api/session", permission: permAny, handler: signOut},
	{kind: kindRead, method: "GET", pattern: "/api/demo-users", permission: permNone, demoOnly: true, handler: demoUserList},
	{kind: kindQuery, method: "POST", pattern: "/api/demo-session", permission: permAny, demoOnly: true, handler: demoSwitch},
	{kind: kindWrite, method: "PUT", pattern: "/api/preferences", permission: permAny, handler: putPreferences},
	{kind: kindRead, method: "GET", pattern: "/api/meta", permission: permAny, handler: meta},

	{kind: kindRead, method: "GET", pattern: "/api/accounts", permission: "ledger.read", handler: listAccounts},
	{kind: kindRead, method: "GET", pattern: "/api/accounts/tree", permission: "ledger.read", handler: accountTree},
	{kind: kindRead, method: "GET", pattern: "/api/accounts/{id}/lines", permission: "ledger.read", handler: accountLines},
	{kind: kindRead, method: "GET", pattern: "/api/accounts/{id}/trend", permission: "ledger.read", handler: accountTrend},
	{kind: kindRead, method: "GET", pattern: "/api/accounts/{id}/lines/export.csv", permission: "ledger.read", handler: exportAccountLines},
	{kind: kindWrite, method: "POST", pattern: "/api/accounts", permission: "account.manage", handler: createAccount},
	{kind: kindRead, method: "GET", pattern: "/api/accounts/{id}", permission: "ledger.read", handler: getAccount},
	{kind: kindWrite, method: "PUT", pattern: "/api/accounts/{id}", permission: "account.manage", handler: updateAccount},

	{kind: kindRead, method: "GET", pattern: "/api/journal", permission: "ledger.read", handler: listJournal},
	{kind: kindRead, method: "GET", pattern: "/api/journal/export.csv", permission: "ledger.read", handler: exportJournal},
	{kind: kindRead, method: "GET", pattern: "/api/rates", permission: permAny, handler: listRates},
	{kind: kindRead, method: "GET", pattern: "/api/rates/on", permission: permAny, handler: getRateOn},
	{kind: kindWrite, method: "POST", pattern: "/api/journal", permission: "journal.post", handler: createJournal},
	{kind: kindRead, method: "GET", pattern: "/api/journal/{id}", permission: "ledger.read", handler: getJournal},
	{kind: kindWrite, method: "POST", pattern: "/api/journal/{id}/reverse", permission: "journal.reverse", handler: reverseJournal},

	{kind: kindRead, method: "GET", pattern: "/api/customers", permission: "customer.read", handler: listCustomers},
	{kind: kindRead, method: "GET", pattern: "/api/customers/export.csv", permission: "customer.read", handler: exportCustomers},
	{kind: kindRead, method: "GET", pattern: "/api/customers/{id}/statement", permission: "customer.read", handler: customerStatement},
	{kind: kindRead, method: "GET", pattern: "/api/views/{list}", permission: permAny, handler: getViews},
	{kind: kindWrite, method: "PUT", pattern: "/api/views/{list}", permission: permAny, handler: putViews},
	{kind: kindWrite, method: "POST", pattern: "/api/customers", permission: "customer.manage", handler: createCustomer},
	{kind: kindRead, method: "GET", pattern: "/api/customers/{id}", permission: "customer.read", handler: getCustomer},
	{kind: kindWrite, method: "PUT", pattern: "/api/customers/{id}", permission: "customer.manage", handler: updateCustomer},

	{kind: kindRead, method: "GET", pattern: "/api/invoices", permission: "invoice.read", handler: listInvoices},
	{kind: kindWrite, method: "POST", pattern: "/api/invoices", permission: "invoice.draft", handler: createInvoice},
	{kind: kindRead, method: "GET", pattern: "/api/invoices/{id}", permission: "invoice.read", handler: getInvoice},
	{kind: kindWrite, method: "PUT", pattern: "/api/invoices/{id}", permission: "invoice.draft", handler: updateInvoice},
	{kind: kindWrite, method: "DELETE", pattern: "/api/invoices/{id}", permission: "invoice.draft", handler: deleteInvoice},
	{kind: kindWrite, method: "POST", pattern: "/api/invoices/{id}/issue", permission: "invoice.issue", handler: issueInvoice},
	{kind: kindWrite, method: "POST", pattern: "/api/invoices/{id}/credit-note", permission: "invoice.credit", handler: creditInvoice},
	{kind: kindWrite, method: "POST", pattern: "/api/invoices/{id}/payments", permission: "payment.register", handler: payInvoice},

	{kind: kindRead, method: "GET", pattern: "/api/bank", permission: "bank.read", handler: listBank},
	{kind: kindWrite, method: "POST", pattern: "/api/bank/{id}/reconcile", permission: "bank.reconcile", handler: reconcileBank},

	{kind: kindRead, method: "GET", pattern: "/api/periods", permission: "ledger.read", handler: listPeriods},
	{kind: kindWrite, method: "POST", pattern: "/api/periods/{id}/request-close", permission: "period.requestClose", handler: requestClose},
	{kind: kindWrite, method: "POST", pattern: "/api/periods/{id}/approve-close", permission: "period.approve", handler: approveClose},
	{kind: kindWrite, method: "POST", pattern: "/api/periods/{id}/reject-close", permission: "period.approve", handler: rejectClose},

	{kind: kindRead, method: "GET", pattern: "/api/reports/dashboard", permission: "ledger.read", handler: dashboard},
	{kind: kindRead, method: "GET", pattern: "/api/reports/vat", permission: "ledger.read", handler: vatReport},
	{kind: kindRead, method: "GET", pattern: "/api/reports/aged-receivables", permission: "ledger.read", handler: agedReceivables},
	{kind: kindRead, method: "GET", pattern: "/api/reports/trial-balance", permission: "ledger.read", handler: trialBalance},
	{kind: kindRead, method: "GET", pattern: "/api/audit", permission: "audit.read", handler: listAudit},
	{kind: kindRead, method: "GET", pattern: "/api/search", permission: "ledger.read", handler: search},
}

// routes registers the table; a route cannot be added without a permission.
func (s *Server) routes() {
	for _, rt := range routeTable {
		if rt.demoOnly && !s.demo {
			continue
		}
		if rt.permission != permNone && rt.permission != permAny {
			if _, known := permissions[rt.permission]; !known {
				panic("route " + rt.pattern + " names an unknown permission " + rt.permission)
			}
		}
		var h http.HandlerFunc
		switch rt.kind {
		case kindRead:
			h = s.read(rt.permission, rt.handler)
		case kindWrite:
			h = s.write(rt.permission, rt.handler)
		case kindQuery:
			h = s.query(rt.permission, rt.handler)
		case kindUpload:
			h = s.upload(rt.permission, rt.maxBytes, rt.handler)
		default:
			panic("route " + rt.pattern + " has no kind")
		}
		s.mux.HandleFunc(rt.method+" "+rt.pattern, h)
	}
	s.mux.HandleFunc("/api/", func(w http.ResponseWriter, r *http.Request) {
		writeProblem(w, fail(404, "notFound", "No such API route."))
	})
	s.mux.HandleFunc("/", s.static)
}
