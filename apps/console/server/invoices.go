package main

import (
	"database/sql"
	"encoding/json"
	"strings"
)

// The invoices (screens 34-36, S19): the platform list with per-currency totals, the CSV, the
// detail, and the tenant twins that add `AND tenant_id` through List.Tenant and the lookup.

var invoiceStatuses = []string{"draft", "open", "paid", "void", "uncollectible"}

const remainingSQL = `CASE WHEN i.kind='invoice' AND i.status IN ('open','uncollectible','draft') THEN MAX(0,i.total_minor-i.balance_applied_minor-i.paid_minor-i.credited_minor) ELSE 0 END`

type invoiceItem struct {
	ID             int64  `json:"id"`
	Number         string `json:"number"`
	TenantID       int64  `json:"tenantId"`
	TenantName     string `json:"tenantName"`
	TenantSlug     string `json:"tenantSlug"`
	Kind           string `json:"kind"`
	Reason         string `json:"reason"`
	Status         string `json:"status"`
	Currency       string `json:"currency"`
	NetMinor       int64  `json:"netMinor"`
	VatMinor       int64  `json:"vatMinor"`
	TotalMinor     int64  `json:"totalMinor"`
	RemainingMinor int64  `json:"remainingMinor"`
	IssuedOn       string `json:"issuedOn"`
	DueOn          string `json:"dueOn"`
	PeriodStart    string `json:"periodStart"`
	PeriodEnd      string `json:"periodEnd"`
	PaidAt         *int64 `json:"paidAt"`
	DunningStep    int    `json:"dunningStep"`
	Overdue        bool   `json:"overdue"`
}

// The organisation comes from subqueries, not from a join: the count, the totals per currency and the
// rows before the page then read the invoices alone.
const invoiceTenant = `(SELECT t.name FROM tenants t WHERE t.id=i.tenant_id)`

const invoiceColumns = `i.id,i.number,i.tenant_id,` + invoiceTenant + `,(SELECT t.slug FROM tenants t WHERE t.id=i.tenant_id),i.kind,i.reason,i.status,i.currency,i.net_minor,i.vat_minor,i.total_minor,` + remainingSQL +
	`,i.issued_on,i.due_on,i.period_start,i.period_end,i.paid_at,i.dunning_step`

func scanInvoiceItem(todayText string) func(*sql.Rows) (any, error) {
	return func(rows *sql.Rows) (any, error) {
		var it invoiceItem
		var paid sql.NullString
		if err := rows.Scan(&it.ID, &it.Number, &it.TenantID, &it.TenantName, &it.TenantSlug, &it.Kind, &it.Reason, &it.Status, &it.Currency, &it.NetMinor, &it.VatMinor,
			&it.TotalMinor, &it.RemainingMinor, &it.IssuedOn, &it.DueOn, &it.PeriodStart, &it.PeriodEnd, &paid, &it.DunningStep); err != nil {
			return nil, err
		}
		it.PaidAt = nullMoment(paid)
		it.Overdue = it.pastDue(todayText)
		return it, nil
	}
}

// overdueSQL is an invoice that is owed after its due date, also one that has been given up as
// uncollectible: the filter, the dashboard's tile and its dunning chart all count these. The day
// is its one argument.
const overdueSQL = `i.kind='invoice' AND i.status IN ('open','uncollectible') AND i.due_on < ?`

func (it invoiceItem) pastDue(day string) bool {
	return it.Kind == "invoice" && (it.Status == "open" || it.Status == "uncollectible") && it.DueOn < day
}

// invoiceList builds the list of the request: the list, its totals and the CSV share it.
func invoiceList(c *Ctx) *listSpec {
	l := newList(c, invoiceColumns, `invoices i`, `i.id`, map[string]string{
		"number": `i.number`, "issued": `i.issued_on`, "due": `i.due_on`, "total": `i.total_minor`, "remaining": remainingSQL,
		"tenant": invoiceTenant + ` COLLATE NOCASE`, "status": `i.status`,
	}, "issued", "desc")
	l.Tenant = "i.tenant_id"
	if q := c.Param("q"); q != "" {
		like := "%" + likeEscape(q) + "%"
		l.Where(`i.number LIKE ? ESCAPE '\' OR i.tenant_id IN (SELECT id FROM tenants WHERE name LIKE ? ESCAPE '\')`, like, like)
	}
	l.enum("status", "i.status", invoiceStatuses)
	l.enum("currency", "i.currency", currencyCodes)
	l.intFilter("dunning", "i.dunning_step", "=")
	if c.Tenant() == 0 {
		l.intFilter("tenant", "i.tenant_id", "=")
	}
	if on, err := c.Bool("overdue"); err != nil {
		l.err = err
	} else if on != nil && *on {
		l.Where(overdueSQL, dayOf(today(c.Now())))
	}
	for _, p := range []struct{ name, op string }{{"from", ">="}, {"to", "<="}} {
		day, err := c.Date(p.name)
		if err != nil && l.err == nil {
			l.err = err
		}
		if day != "" {
			l.Where(`i.issued_on `+p.op+` ?`, day)
		}
	}
	return l
}

type currencyTotal struct {
	Currency       string `json:"currency"`
	NetMinor       int64  `json:"netMinor"`
	TotalMinor     int64  `json:"totalMinor"`
	RemainingMinor int64  `json:"remainingMinor"`
}

type invoicePage struct {
	*Page
	Totals []currencyTotal `json:"totals"`
}

// invoiceTotals sums the rows the filters keep, per currency. A credit note counts against revenue.
func (c *Ctx) invoiceTotals(l *listSpec) ([]currencyTotal, error) {
	cond, args, err := c.Filter(&l.List)
	if err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT i.currency,
COALESCE(SUM(CASE WHEN i.kind='creditNote' THEN -i.net_minor ELSE i.net_minor END),0),
COALESCE(SUM(CASE WHEN i.kind='creditNote' THEN -i.total_minor ELSE i.total_minor END),0),
COALESCE(SUM(`+remainingSQL+`),0) FROM `+l.From+cond+` GROUP BY i.currency ORDER BY i.currency`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []currencyTotal{}
	for rows.Next() {
		var t currencyTotal
		if err := rows.Scan(&t.Currency, &t.NetMinor, &t.TotalMinor, &t.RemainingMinor); err != nil {
			return nil, err
		}
		out = append(out, t)
	}
	return out, rows.Err()
}

// listInvoices: GET /api/invoices (invoice.read) and GET T/invoices (billing.invoices).
func listInvoices(c *Ctx) (any, error) {
	l := invoiceList(c)
	page, err := c.page(l, scanInvoiceItem(dayOf(today(c.Now()))))
	if err != nil {
		return nil, err
	}
	totals, err := c.invoiceTotals(l)
	if err != nil {
		return nil, err
	}
	return invoicePage{page, totals}, nil
}

// exportInvoices: GET /api/invoices/export.csv (invoice.read), audited like the other exports.
func exportInvoices(c *Ctx) (any, error) {
	l := invoiceList(c)
	l.Columns = `i.number,` + invoiceTenant + `,i.kind,i.status,i.currency,i.net_minor,i.vat_minor,i.total_minor,` + remainingSQL + `,i.issued_on,i.due_on`
	file, n, err := c.csvExport(l, "invoices", []string{c.Say("number", "nummer"), c.Say("organisation", "organisasjon"), c.Say("kind", "type"), "status",
		c.Say("currency", "valuta"), "net", "vat", "total", c.Say("remaining", "utestående"), c.Say("issued", "utstedt"), c.Say("due", "forfall")},
		func(rows *sql.Rows) ([]string, error) {
			var number, name, kind, status, cur, issued, due string
			var net, vat, total, remaining int64
			if err := rows.Scan(&number, &name, &kind, &status, &cur, &net, &vat, &total, &remaining, &issued, &due); err != nil {
				return nil, err
			}
			return []string{number, guardCell(name), kind, status, cur, minorText(net), minorText(vat), minorText(total), minorText(remaining), issued, due}, nil
		})
	if err != nil {
		return nil, err
	}
	return file, c.audit("export.csv", "invoice", 0, c.User.Name+" exported invoices", map[string]any{"rows": n, "query": c.R.URL.RawQuery})
}

type payItem struct {
	ID          int64  `json:"id"`
	At          *int64 `json:"at"`
	AmountMinor int64  `json:"amountMinor"`
	Status      string `json:"status"`
	Method      string `json:"method"`
	FailureCode string `json:"failureCode"`
}

type creditNoteItem struct {
	ID         int64  `json:"id"`
	Number     string `json:"number"`
	TotalMinor int64  `json:"totalMinor"`
	IssuedOn   string `json:"issuedOn"`
}

// getInvoice: GET /api/invoices/{id} (invoice.read) and the tenant twin (billing.invoices). The
// twin answers 404 for an invoice of another organisation, as for one that does not exist.
func getInvoice(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var it invoiceItem
	var paid, retry, creditsNumber sql.NullString
	var creditsID sql.NullInt64
	var subID int64
	var vatRate int
	var balance, paidMinor, credited, version int64
	var vatNote, lang string
	query := `SELECT ` + invoiceColumns + `,i.subscription_id,i.credits_invoice_id,cr.number,i.vat_rate_bp,i.balance_applied_minor,i.paid_minor,i.credited_minor,i.vat_note,i.language,i.next_retry_on,i.version
FROM invoices i JOIN tenants t ON t.id=i.tenant_id LEFT JOIN invoices cr ON cr.id=i.credits_invoice_id WHERE i.id=?`
	args := []any{id}
	if c.Tenant() != 0 {
		query += ` AND i.tenant_id=?`
		args = append(args, c.Tenant())
	}
	err = c.DB.QueryRow(query, args...).Scan(&it.ID, &it.Number, &it.TenantID, &it.TenantName, &it.TenantSlug, &it.Kind, &it.Reason, &it.Status, &it.Currency, &it.NetMinor, &it.VatMinor,
		&it.TotalMinor, &it.RemainingMinor, &it.IssuedOn, &it.DueOn, &it.PeriodStart, &it.PeriodEnd, &paid, &it.DunningStep,
		&subID, &creditsID, &creditsNumber, &vatRate, &balance, &paidMinor, &credited, &vatNote, &lang, &retry, &version)
	if err == sql.ErrNoRows {
		return nil, c.NotFound()
	}
	if err != nil {
		return nil, err
	}
	it.PaidAt = nullMoment(paid)
	it.Overdue = it.pastDue(dayOf(today(c.Now())))
	lines := []invLine{}
	lr, err := c.DB.Query(`SELECT id,kind,metric,description,quantity,unit_price_micro,amount_minor,period_start,period_end FROM invoice_lines WHERE invoice_id=? ORDER BY id`, id)
	if err != nil {
		return nil, err
	}
	for lr.Next() {
		var l invLine
		if err := lr.Scan(&l.ID, &l.Kind, &l.Metric, &l.Desc, &l.Quantity, &l.UnitMicro, &l.Amount, &l.From, &l.To); err != nil {
			_ = lr.Close()
			return nil, err
		}
		lines = append(lines, l)
	}
	_ = lr.Close()
	pays := []payItem{}
	pr, err := c.DB.Query(`SELECT id,at,amount_minor,status,method,failure_code FROM payments WHERE invoice_id=? ORDER BY at,id`, id)
	if err != nil {
		return nil, err
	}
	for pr.Next() {
		var p payItem
		var at string
		if err := pr.Scan(&p.ID, &at, &p.AmountMinor, &p.Status, &p.Method, &p.FailureCode); err != nil {
			_ = pr.Close()
			return nil, err
		}
		p.At = moment(at)
		pays = append(pays, p)
	}
	_ = pr.Close()
	notes := []creditNoteItem{}
	cr, err := c.DB.Query(`SELECT id,number,total_minor,issued_on FROM invoices WHERE credits_invoice_id=? ORDER BY issued_on,id`, id)
	if err != nil {
		return nil, err
	}
	for cr.Next() {
		var n creditNoteItem
		if err := cr.Scan(&n.ID, &n.Number, &n.TotalMinor, &n.IssuedOn); err != nil {
			_ = cr.Close()
			return nil, err
		}
		notes = append(notes, n)
	}
	_ = cr.Close()
	var settings string
	if err := c.DB.QueryRow(`SELECT json FROM platform_settings WHERE id=1`).Scan(&settings); err != nil {
		return nil, err
	}
	var cfg struct {
		SellerName, SellerAddress, SellerOrgNumber string
		PaymentTermsDays                           int
	}
	_ = json.Unmarshal([]byte(settings), &cfg)
	var name, addr, postal, city, country, org, vat string
	if err := c.DB.QueryRow(`SELECT name,address_line,postal_code,city,country,org_number,vat_id FROM tenants WHERE id=?`, it.TenantID).Scan(&name, &addr, &postal, &city, &country, &org, &vat); err != nil {
		return nil, err
	}
	return map[string]any{
		"id": it.ID, "number": it.Number, "tenantId": it.TenantID, "tenantName": it.TenantName, "tenantSlug": it.TenantSlug, "kind": it.Kind, "reason": it.Reason,
		"status": it.Status, "currency": it.Currency, "netMinor": it.NetMinor, "vatMinor": it.VatMinor, "totalMinor": it.TotalMinor, "remainingMinor": it.RemainingMinor,
		"issuedOn": it.IssuedOn, "dueOn": it.DueOn, "periodStart": it.PeriodStart, "periodEnd": it.PeriodEnd, "paidAt": it.PaidAt, "dunningStep": it.DunningStep, "overdue": it.Overdue,
		"subscriptionId": subID, "creditsInvoiceId": nullInt(creditsID), "creditsNumber": creditsNumber.String, "vatRateBp": vatRate, "balanceAppliedMinor": balance,
		"paidMinor": paidMinor, "creditedMinor": credited, "vatNote": vatNote, "language": lang, "nextRetryOn": nullText(retry), "version": version,
		"lines": lines, "payments": pays, "creditNotes": notes,
		"seller":           map[string]any{"name": cfg.SellerName, "address": cfg.SellerAddress, "orgNumber": cfg.SellerOrgNumber},
		"buyer":            map[string]any{"name": name, "addressLine": addr, "postalCode": postal, "city": city, "country": country, "orgNumber": org, "vatId": vat},
		"paymentReference": paymentReference(it.Number), "paymentTermsDays": cfg.PaymentTermsDays,
	}, nil
}

// invoiceNumberHits adds the exact hits of an INV- or CN- number to a search: staff with
// invoice.read find any, a member with billing.invoices the own organisation's.
func (c *Ctx) invoiceNumberHits(q string, add func(searchHit)) error {
	up := strings.ToUpper(q)
	if !strings.HasPrefix(up, "INV-") && !strings.HasPrefix(up, "CN-") {
		return nil
	}
	cond, args := "", []any{likePrefix(up)}
	kind := "invoice"
	if c.User.Kind == "member" {
		if !c.User.perms["billing.invoices"] {
			return nil
		}
		cond, args, kind = " AND i.tenant_id=?", append(args, c.User.TenantID), "tenantInvoice"
	} else if !c.User.perms["invoice.read"] {
		return nil
	}
	rows, err := c.DB.Query(`SELECT i.id,i.tenant_id,i.number,t.name,i.status FROM invoices i JOIN tenants t ON t.id=i.tenant_id WHERE i.number LIKE ? ESCAPE '\'`+cond+` ORDER BY i.number LIMIT ?`, append(args, searchPerKind+1)...)
	if err != nil {
		return err
	}
	defer rows.Close()
	for rows.Next() {
		var h searchHit
		var tenant, status string
		h.Kind, h.Exact = kind, len(q) >= 11 || strings.HasPrefix(up, "CN-") && len(q) >= 10
		if err := rows.Scan(&h.ID, &h.TenantID, &h.Label, &tenant, &status); err != nil {
			return err
		}
		h.Description = tenant + ", " + status
		add(h)
	}
	return rows.Err()
}
