package main

// SearchHit is one result of the global search.
type SearchHit struct {
	Kind     string `json:"kind"`
	ID       int64  `json:"id"`
	Title    string `json:"title"`
	Subtitle string `json:"subtitle"`
	// SubtitleNb is the Norwegian name of an account or text of an entry; the other kinds have one text.
	SubtitleNb string `json:"subtitleNb"`
	AccountID  int64  `json:"accountId,omitempty"`
}

const searchPerKind = 10

// search is GET /api/search?q= (S23): at most ten hits per kind, only the kinds the role may
// read. A text that reads as a number also matches amounts: an invoice's gross or what is
// still owed, a journal entry's total, a bank line's amount (in or out).
func search(c *Ctx) (any, error) {
	q := c.str("q")
	hits := []SearchHit{}
	if len([]rune(q)) < 2 {
		return map[string]any{"items": hits}, nil
	}
	like := "%" + likeEscape(q) + "%"
	amount, isAmount := parseAmount(q)
	isAmount = isAmount && amount > 0
	type source struct {
		kind, permission, sql string
		args                  []any
	}
	sources := []source{
		{"account", "ledger.read", `SELECT id,code,name,name_nb FROM accounts WHERE code LIKE ? ESCAPE '\' OR name LIKE ? ESCAPE '\' OR name_nb LIKE ? ESCAPE '\' ORDER BY code LIMIT ?`, []any{like, like, like, searchPerKind}},
		{"customer", "customer.read", `SELECT id,name,number FROM customers WHERE name LIKE ? ESCAPE '\' OR number LIKE ? ESCAPE '\' OR email LIKE ? ESCAPE '\' ORDER BY name LIMIT ?`, []any{like, like, like, searchPerKind}},
	}
	invoiceSQL := `SELECT i.id,COALESCE(i.number,'(draft)'),c.name FROM invoices i JOIN customers c ON c.id=i.customer_id WHERE (i.number LIKE ? ESCAPE '\' OR c.name LIKE ? ESCAPE '\'`
	invoiceArgs := []any{like, like}
	memos := memoLikes(c, q)
	journalSQL := `SELECT id,number,memo FROM journal_entries WHERE (number LIKE ? ESCAPE '\' OR ` + memoCondition("memo", len(memos))
	journalArgs := append([]any{like}, memos...)
	bankSQL := `SELECT id,description,counterparty,bank_account_id FROM bank_transactions WHERE (description LIKE ? ESCAPE '\' OR counterparty LIKE ? ESCAPE '\' OR reference LIKE ? ESCAPE '\' OR kid LIKE ? ESCAPE '\'`
	bankArgs := []any{like, like, like, like}
	if isAmount {
		invoiceSQL += ` OR i.gross=? OR i.outstanding=?`
		invoiceArgs = append(invoiceArgs, amount, amount)
		journalSQL += ` OR total=?`
		journalArgs = append(journalArgs, amount)
		bankSQL += ` OR ABS(amount)=?`
		bankArgs = append(bankArgs, amount)
	}
	sources = append(sources,
		source{"invoice", "invoice.read", invoiceSQL + `) ORDER BY i.id DESC LIMIT ?`, append(invoiceArgs, searchPerKind)},
		source{"journal", "ledger.read", journalSQL + `) ORDER BY id DESC LIMIT ?`, append(journalArgs, searchPerKind)},
		source{"bank", "bank.read", bankSQL + `) ORDER BY txn_date DESC,id DESC LIMIT ?`, append(bankArgs, searchPerKind)},
	)
	for _, s := range sources {
		if !c.user.Can(s.permission) {
			continue
		}
		rows, err := c.db.Query(s.sql, s.args...)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			h := SearchHit{Kind: s.kind}
			var scanErr error
			switch s.kind {
			case "bank":
				scanErr = rows.Scan(&h.ID, &h.Title, &h.Subtitle, &h.AccountID)
			case "account":
				scanErr = rows.Scan(&h.ID, &h.Title, &h.Subtitle, &h.SubtitleNb)
			default:
				scanErr = rows.Scan(&h.ID, &h.Title, &h.Subtitle)
				if s.kind == "journal" {
					h.SubtitleNb = memoNb(h.Subtitle)
				}
			}
			if h.SubtitleNb == "" {
				h.SubtitleNb = h.Subtitle
			}
			if err := scanErr; err != nil {
				rows.Close()
				return nil, err
			}
			hits = append(hits, h)
		}
		err = rows.Err()
		rows.Close()
		if err != nil {
			return nil, err
		}
	}
	return map[string]any{"items": hits}, nil
}

// likeEscape makes a typed text literal inside LIKE ... ESCAPE '\'.
func likeEscape(s string) string {
	out := make([]rune, 0, len(s))
	for _, r := range s {
		if r == '\\' || r == '%' || r == '_' {
			out = append(out, '\\')
		}
		out = append(out, r)
	}
	return string(out)
}
