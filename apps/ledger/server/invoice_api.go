package main

import (
	"database/sql"
	"net/url"
)

// Company is the seller printed on every invoice (plan 3.1, row 1 of `company`).
type Company struct {
	Name           string `json:"name"`
	OrgNo          string `json:"orgNo"`
	VatRegistered  bool   `json:"vatRegistered"`
	Address        string `json:"address"`
	PostalCode     string `json:"postalCode"`
	City           string `json:"city"`
	BankAccountNo  string `json:"bankAccountNo"`
	Iban           string `json:"iban"`
	TermsDays      int    `json:"invoiceTermsDays"`
	Threshold      int64  `json:"billApprovalThreshold"` // gross, NOK minor units
	ReminderFee    int64  `json:"reminderFee"`           // what a run suggests, NOK minor units
	ReminderFeeMax int64  `json:"reminderFeeMax"`
	Version        int    `json:"version"`
}

func loadCompany(db DB) (*Company, error) {
	var co Company
	var reg int
	err := db.QueryRow(`SELECT name,org_no,vat_registered,address,postal_code,city,bank_account_no,iban,invoice_terms_days,bill_approval_threshold,reminder_fee,reminder_fee_max,version FROM company WHERE id=1`).
		Scan(&co.Name, &co.OrgNo, &reg, &co.Address, &co.PostalCode, &co.City, &co.BankAccountNo, &co.Iban, &co.TermsDays, &co.Threshold, &co.ReminderFee, &co.ReminderFeeMax, &co.Version)
	co.VatRegistered = reg == 1
	return &co, err
}

func getCompany(c *Ctx) (any, error) { return loadCompany(c.db) }

type currencyAmount struct {
	Currency string `json:"currency"`
	Amount   int64  `json:"amount"`
}

// invoiceSummary is the four tiles above the invoice list (plan screen 12): outstanding per
// currency and in NOK, overdue, drafts and what was issued this month.
func invoiceSummary(c *Ctx) (any, error) {
	rows, err := c.db.Query(`SELECT currency,SUM(outstanding),SUM(base_claim-base_settled),COUNT(*) FROM invoices
WHERE kind='invoice' AND status='issued' GROUP BY currency ORDER BY currency`)
	if err != nil {
		return nil, err
	}
	outstanding := []currencyAmount{}
	var outBase, count int64
	for rows.Next() {
		var cur string
		var amt, base, n int64
		if err := rows.Scan(&cur, &amt, &base, &n); err != nil {
			rows.Close()
			return nil, err
		}
		outstanding = append(outstanding, currencyAmount{cur, amt})
		outBase += base
		count += n
	}
	rows.Close()
	var overdueBase, overdueCount, drafts, issuedCount, issuedBase int64
	if err := c.db.QueryRow(`SELECT COALESCE(SUM(base_claim-base_settled),0),COUNT(*) FROM invoices
WHERE kind='invoice' AND status='issued' AND due_date<?`, c.today).Scan(&overdueBase, &overdueCount); err != nil {
		return nil, err
	}
	if err := c.db.QueryRow(`SELECT COUNT(*) FROM invoices WHERE status='draft'`).Scan(&drafts); err != nil {
		return nil, err
	}
	if err := c.db.QueryRow(`SELECT COUNT(*),COALESCE(SUM(gross*rate_ppm/1000000),0) FROM invoices
WHERE kind='invoice' AND status<>'draft' AND substr(issue_date,1,7)=?`, c.today[:7]).Scan(&issuedCount, &issuedBase); err != nil {
		return nil, err
	}
	return map[string]any{"outstanding": outstanding, "outstandingBase": outBase, "outstandingCount": count,
		"overdueBase": overdueBase, "overdueCount": overdueCount, "drafts": drafts,
		"issuedThisMonth": issuedCount, "issuedThisMonthBase": issuedBase}, nil
}

func exportInvoices(c *Ctx) (any, error) {
	header := []string{c.say("Number", "Nummer"), c.say("Kind", "Type"), c.say("Customer", "Kunde"), c.say("Issue date", "Fakturadato"),
		c.say("Due date", "Forfallsdato"), c.say("Currency", "Valuta"), c.say("Net", "Netto"), c.say("VAT", "MVA"), c.say("Gross", "Brutto"),
		c.say("Outstanding", "Utestående"), c.say("Status", "Status")}
	return c.writeCSV("invoices", header, invoiceList(c), func(r *sql.Rows) ([]string, error) {
		x, err := scanInvoiceRow(r, c.today)
		if err != nil {
			return nil, err
		}
		return []string{x.Number, x.Kind, x.CustomerName, x.IssueDate, x.DueDate, x.Currency, decimal(x.Net), decimal(x.Vat), decimal(x.Gross),
			decimal(x.Outstanding), x.Status}, nil
	})
}

// bulkBody is the body every bulk route takes (plan 6): the chosen ids, or the list's own
// query string and the ids that were taken out again.
type bulkBody struct {
	IDs    []int64 `json:"ids"`
	Query  *string `json:"query"`
	Except []int64 `json:"except"`
}

type bulkResult struct {
	ID      int64  `json:"id"`
	OK      bool   `json:"ok"`
	Number  string `json:"number"`
	Code    string `json:"code"`
	Message string `json:"message"`
}

// bulkIssue issues many drafts. "All matching" parses the list's own query, so it means what
// the list showed. A draft that cannot be issued is reported by its code and does not stop the
// others; everything that is checked is checked before anything is written for that draft.
func bulkIssue(c *Ctx) (any, error) {
	var in bulkBody
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if (in.Query == nil) == (in.IDs == nil) {
		return nil, fieldErrors{"ids": "Send either ids or a query."}.err()
	}
	ids := in.IDs
	if in.Query != nil {
		q, err := url.ParseQuery(*in.Query)
		if err != nil {
			return nil, fieldErrors{"query": "The query string is malformed."}.err()
		}
		q.Set("status", "draft")
		c.r.URL.RawQuery = q.Encode()
		skip := map[int64]bool{}
		for _, id := range in.Except {
			skip[id] = true
		}
		l := invoiceList(c)
		if err := c.refused(); err != nil {
			return nil, err
		}
		ids = []int64{}
		if _, err := c.All(l, 5000, func(r *sql.Rows) error {
			x, err := scanInvoiceRow(r, c.today)
			if err != nil {
				return err
			}
			if !skip[x.ID] {
				ids = append(ids, x.ID)
			}
			return nil
		}); err != nil {
			return nil, err
		}
	}
	if len(ids) > 500 {
		return nil, fieldErrors{"ids": "Issue at most 500 invoices at a time."}.err()
	}
	results := []bulkResult{}
	issued := 0
	for _, id := range ids {
		res := bulkResult{ID: id}
		inv, err := loadInvoice(c.db, id, c.today)
		switch {
		case err != nil:
			res.Code, res.Message = "notFound", "That invoice does not exist."
		case inv.Status != "draft":
			res.Code, res.Message = "notDraft", "This invoice is already issued."
		case c.user.Role == "sales" && !ownDraft(c.db, id, c.user.ID):
			res.Code, res.Message = "notYours", "A sales user issues only their own drafts."
		default:
			tmp := fieldErrors{}
			period, perr := checkPostingDate(c.db, inv.IssueDate, tmp)
			switch {
			case perr != nil:
				return nil, perr
			case tmp["date"] != "":
				res.Code, res.Message = "periodClosed", tmp["date"]
			case len(inv.Lines) == 0 || inv.Gross <= 0:
				res.Code, res.Message = "validation", "An invoice to issue must have a positive total."
			default:
				number, err := issueCore(c.db, c.user.ID, c.stamp(), inv, period)
				if err != nil {
					return nil, err
				}
				if err := c.audit("invoice.issue", "invoice", id, number); err != nil {
					return nil, err
				}
				res.OK, res.Number = true, number
				issued++
			}
		}
		results = append(results, res)
	}
	return map[string]any{"results": results, "issued": issued, "refused": len(results) - issued}, nil
}

func ownDraft(db DB, id, user int64) bool {
	var n int
	_ = db.QueryRow(`SELECT COUNT(*) FROM invoices WHERE id=? AND created_by=?`, id, user).Scan(&n)
	return n == 1
}
