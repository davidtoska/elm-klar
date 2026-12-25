package main

import "database/sql"

// LastImport is the newest committed statement of a bank account.
type LastImport struct {
	ID       int64  `json:"id"`
	Filename string `json:"filename"`
	At       string `json:"at"`
	By       string `json:"by"`
	NewCount int    `json:"newCount"`
}

// BankAccount is one bank account with the four figures of the bank identity (plan 3.2,
// invariant 4c): the ledger balance of its account, the balance on the statement, what is on
// the statement but not yet in the ledger (the open lines) and what is in the ledger but on no
// statement line (ledger lines no matched line explains). Only lines in the account's own
// currency count; a foreign-currency line from the early data is listed but not summed.
type BankAccount struct {
	ID                int64       `json:"id"`
	Name              string      `json:"name"`
	NameNb            string      `json:"nameNb"`
	AccountID         int64       `json:"accountId"`
	AccountCode       string      `json:"accountCode"`
	BankAccountNo     string      `json:"bankAccountNo"`
	IBAN              string      `json:"iban"`
	Currency          string      `json:"currency"`
	OpeningBalance    int64       `json:"openingBalance"`
	LedgerBalance     int64       `json:"ledgerBalance"`
	StatementBalance  int64       `json:"statementBalance"`
	OpenCount         int         `json:"openCount"`
	OpenSum           int64       `json:"openSum"`
	MatchedCount      int         `json:"matchedCount"`
	IgnoredCount      int         `json:"ignoredCount"`
	IgnoredSum        int64       `json:"ignoredSum"` // on the statement, kept out of the ledger
	InLedgerNotOnStmt int64       `json:"inLedgerNotOnStatement"`
	Difference        int64       `json:"difference"`
	Reconciles        bool        `json:"reconciles"`
	LastImport        *LastImport `json:"lastImport"`
}

func loadBankAccounts(db DB) ([]BankAccount, error) {
	rows, err := db.Query(`SELECT b.id,b.name,b.name_nb,b.account_id,a.code,b.bank_account_no,b.iban,b.currency,b.opening_balance
 FROM bank_accounts b JOIN accounts a ON a.id=b.account_id WHERE b.active=1 ORDER BY b.id`)
	if err != nil {
		return nil, err
	}
	out := []BankAccount{}
	for rows.Next() {
		var b BankAccount
		if err := rows.Scan(&b.ID, &b.Name, &b.NameNb, &b.AccountID, &b.AccountCode, &b.BankAccountNo, &b.IBAN, &b.Currency, &b.OpeningBalance); err != nil {
			_ = rows.Close()
			return nil, err
		}
		out = append(out, b)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	_ = rows.Close()
	for i := range out {
		if err := fillBankFigures(db, &out[i]); err != nil {
			return nil, err
		}
	}
	return out, nil
}

func fillBankFigures(db DB, b *BankAccount) error {
	// One walk over the account: its balance, and the part of it no bank line stands behind.
	if err := db.QueryRow(`SELECT COALESCE(SUM(base_debit-base_credit),0),
  COALESCE(SUM(CASE WHEN NOT EXISTS (SELECT 1 FROM bank_matches m WHERE m.entry_id=journal_lines.entry_id) THEN base_debit-base_credit END),0)
 FROM journal_lines WHERE account_id=?`, b.AccountID).Scan(&b.LedgerBalance, &b.InLedgerNotOnStmt); err != nil {
		return err
	}
	var all, matched int64
	if err := db.QueryRow(`SELECT
   COALESCE(SUM(amount),0),
   COALESCE(SUM(CASE WHEN status='matched' THEN amount END),0),
   COALESCE(SUM(CASE WHEN status='open' THEN amount END),0),
   COUNT(CASE WHEN status='open' THEN 1 END),
   COUNT(CASE WHEN status='matched' THEN 1 END),
   COUNT(CASE WHEN status='ignored' THEN 1 END),
   COALESCE(SUM(CASE WHEN status='ignored' THEN amount END),0)
 FROM bank_transactions WHERE bank_account_id=? AND currency=?`, b.ID, b.Currency).
		Scan(&all, &matched, &b.OpenSum, &b.OpenCount, &b.MatchedCount, &b.IgnoredCount, &b.IgnoredSum); err != nil {
		return err
	}
	b.StatementBalance = b.OpeningBalance + all
	b.Difference = b.LedgerBalance - b.OpeningBalance - matched - b.InLedgerNotOnStmt
	b.Reconciles = b.OpenCount == 0 && b.Difference == 0
	var li LastImport
	err := db.QueryRow(`SELECT i.id,i.filename,COALESCE(i.committed_at,i.uploaded_at),u.name,i.new_count FROM bank_imports i JOIN users u ON u.id=i.uploaded_by
 WHERE i.bank_account_id=? AND i.status='committed' ORDER BY i.id DESC LIMIT 1`, b.ID).Scan(&li.ID, &li.Filename, &li.At, &li.By, &li.NewCount)
	if err == nil {
		b.LastImport = &li
	} else if err != sql.ErrNoRows {
		return err
	}
	return nil
}

func listBankAccounts(c *Ctx) (any, error) {
	accounts, err := loadBankAccounts(c.db)
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": accounts, "total": len(accounts)}, nil
}
