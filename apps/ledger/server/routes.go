package main

import klar "github.com/davidtoska/elm-klar/klar-go"

// routes registers the application's routes; klar adds health and the session routes.
func (s *Server) routes() {
	a, h := s.app, s.handle
	if s.demo {
		a.Route("GET /api/demo-users", klar.Public, h(demoUserList))
		a.Query("POST /api/demo-session", klar.SignedIn, h(s.demoSwitch))
	}
	a.Route("PUT /api/preferences", klar.SignedIn, h(putPreferences))
	a.Route("GET /api/meta", klar.SignedIn, h(meta))

	a.Route("GET /api/accounts", "ledger.read", h(listAccounts))
	a.Route("GET /api/accounts/tree", "ledger.read", h(accountTree))
	a.Route("GET /api/accounts/{id}/lines", "ledger.read", h(accountLines))
	a.Route("GET /api/accounts/{id}/trend", "ledger.read", h(accountTrend))
	a.Route("GET /api/accounts/{id}/lines/export.csv", "ledger.read", h(exportAccountLines))
	a.Route("POST /api/accounts", "account.manage", h(createAccount))
	a.Route("GET /api/accounts/{id}", "ledger.read", h(getAccount))
	a.Route("PUT /api/accounts/{id}", "account.manage", h(updateAccount))

	a.Route("GET /api/journal", "ledger.read", h(listJournal))
	a.Route("GET /api/journal/export.csv", "ledger.read", h(exportJournal))
	a.Route("GET /api/rates", klar.SignedIn, h(listRates))
	a.Route("GET /api/rates/on", klar.SignedIn, h(getRateOn))
	a.Route("POST /api/journal", "journal.post", h(createJournal))
	a.Route("GET /api/journal/{id}", "ledger.read", h(getJournal))
	a.Route("POST /api/journal/{id}/reverse", "journal.reverse", h(reverseJournal))

	a.Route("GET /api/customers", "customer.read", h(listCustomers))
	a.Route("GET /api/customers/export.csv", "customer.read", h(exportCustomers))
	a.Route("GET /api/customers/{id}/statement", "customer.read", h(customerStatement))
	a.Route("GET /api/views/{list}", klar.SignedIn, h(getViews))
	a.Route("PUT /api/views/{list}", klar.SignedIn, h(putViews))
	a.Route("POST /api/customers", "customer.manage", h(createCustomer))
	a.Route("GET /api/customers/{id}", "customer.read", h(getCustomer))
	a.Route("PUT /api/customers/{id}", "customer.manage", h(updateCustomer))

	a.Route("GET /api/invoices", "invoice.read", h(listInvoices))
	a.Route("GET /api/invoices/summary", "invoice.read", h(invoiceSummary))
	a.Route("GET /api/invoices/export.csv", "invoice.read", h(exportInvoices))
	a.Route("POST /api/invoices/bulk/issue", "invoice.issue", h(bulkIssue))
	a.Route("GET /api/company", klar.SignedIn, h(getCompany))
	a.Route("GET /api/products", "invoice.read", h(listProducts))
	a.Route("POST /api/invoices", "invoice.draft", h(createInvoice))
	a.Route("GET /api/invoices/{id}", "invoice.read", h(getInvoice))
	a.Route("PUT /api/invoices/{id}", "invoice.draft", h(updateInvoice))
	a.Route("DELETE /api/invoices/{id}", "invoice.draft", h(deleteInvoice))
	a.Route("POST /api/invoices/{id}/issue", "invoice.issue", h(issueInvoice))
	a.Route("POST /api/invoices/{id}/credit-note", "invoice.credit", h(creditInvoice))
	a.Route("POST /api/invoices/{id}/payments", "payment.register", h(payInvoice))

	a.Route("GET /api/bank/accounts", "bank.read", h(listBankAccounts))
	a.Route("GET /api/bank/transactions", "bank.read", h(listBank))
	a.Route("GET /api/bank/transactions/{id}", "bank.read", h(getBankLine))
	a.Route("GET /api/bank/transactions/{id}/suggestions", "bank.read", h(bankSuggestions))
	a.Route("POST /api/bank/transactions/{id}/match", "bank.reconcile", h(matchLine))
	a.Route("POST /api/bank/transactions/{id}/unmatch", "bank.reconcile", h(unmatchLine))
	a.Route("POST /api/bank/transactions/{id}/ignore", "bank.reconcile", h(setStatus("open", "ignored", "bank.ignore")))
	a.Route("POST /api/bank/transactions/{id}/restore", "bank.reconcile", h(setStatus("ignored", "open", "bank.restore")))
	a.Route("GET /api/bank/exact", "bank.read", h(exactSummary))
	a.Route("POST /api/bank/transactions/accept-exact", "bank.reconcile", h(acceptExactLines))
	a.Route("POST /api/bank/batches/{id}/undo", "bank.reconcile", h(undoBatch))
	a.Route("GET /api/bank/imports", "bank.read", h(listImports))
	a.Route("GET /api/bank/imports/{id}", "bank.read", h(getImport))
	a.Upload("POST /api/bank/imports", "bank.import", importMaxBytes+(64<<10), h(uploadImport))
	a.Route("PUT /api/bank/imports/{id}/mapping", "bank.import", h(putImportMapping))
	a.Route("POST /api/bank/imports/{id}/commit", "bank.import", h(commitImport))
	a.Route("POST /api/bank/imports/{id}/discard", "bank.import", h(discardImport))
	a.Route("GET /api/bank/sample.csv", "bank.import", h(bankSample))

	a.Route("GET /api/periods", "ledger.read", h(listPeriods))
	a.Route("POST /api/periods/{id}/request-close", "period.requestClose", h(requestClose))
	a.Route("POST /api/periods/{id}/approve-close", "period.approve", h(approveClose))
	a.Route("POST /api/periods/{id}/reject-close", "period.approve", h(rejectClose))

	a.Route("GET /api/reports/dashboard", "ledger.read", h(dashboard))
	s.dashboardRoutes()
	a.Route("GET /api/reports/vat", "ledger.read", h(vatReport))
	a.Route("GET /api/reports/aged-receivables", "ledger.read", h(agedReceivables))
	a.Route("GET /api/reports/trial-balance", "ledger.read", h(trialBalance))
	a.Route("GET /api/audit", "audit.read", h(listAudit))
	a.Route("GET /api/search", "ledger.read", h(search))
}
