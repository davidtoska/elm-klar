package main

import (
	"fmt"
)

// openLines reads the open lines of every bank account, or of one import, oldest first.
func openLines(db DB, importID int64) ([]*lineCtx, error) {
	q, args := `SELECT id FROM bank_transactions WHERE status='open'`, []any{}
	if importID != 0 {
		q, args = q+` AND import_id=?`, append(args, importID)
	}
	rows, err := db.Query(q+` ORDER BY txn_date,id`, args...)
	if err != nil {
		return nil, err
	}
	var ids []int64
	for rows.Next() {
		var id int64
		if err := rows.Scan(&id); err != nil {
			rows.Close()
			return nil, err
		}
		ids = append(ids, id)
	}
	rows.Close()
	out := make([]*lineCtx, 0, len(ids))
	for _, id := range ids {
		ln, err := loadLine(db, id)
		if err != nil {
			return nil, err
		}
		out = append(out, ln)
	}
	return out, rows.Err()
}

// ruleRun is what applying rules did: a batch that can be undone as one, and the lines whose
// posting was refused, which stay open.
type ruleRun struct {
	BatchID int64 `json:"batchId"`
	Count   int64 `json:"count"`
	Sum     int64 `json:"sum"`
	Refused int64 `json:"refused"`
}

// applyRules posts the open lines whose best suggestion is a rule. A line that may settle an
// invoice or a bill, or is in the ledger already, is left for a person. Each line is posted
// inside its own savepoint, so a refused one leaves no trace. automatic takes only the rules
// marked for imports.
func applyRules(db DB, userID int64, at string, importID int64, automatic bool) (*ruleRun, error) {
	rules, err := loadRules(db, `WHERE r.active=1`)
	if err != nil {
		return nil, err
	}
	lines, err := openLines(db, importID)
	if err != nil {
		return nil, err
	}
	run := &ruleRun{}
	for _, ln := range lines {
		rule := firstRule(rules, ln)
		if rule == nil || (automatic && !rule.AutoApply) {
			continue
		}
		best, err := suggest(db, ln)
		if err != nil {
			return nil, err
		}
		if len(best) == 0 || best[0].Kind != "rule" {
			continue
		}
		if run.BatchID == 0 {
			if run.BatchID, err = nextBatch(db); err != nil {
				return nil, err
			}
		}
		if _, err := db.Exec(`SAVEPOINT bank_rule`); err != nil {
			return nil, err
		}
		err = matchCore(db, userID, at, ln, []matchPart{{Kind: "entry", AccountID: rule.AccountID, VatCode: rule.VatCode, Memo: rule.memoFor(ln), Amount: ln.Amount, RuleID: rule.ID}}, run.BatchID)
		if _, refused := err.(*Problem); refused {
			run.Refused++
			if _, err := db.Exec(`ROLLBACK TO bank_rule`); err != nil {
				return nil, err
			}
		} else if err != nil {
			return nil, err
		} else {
			run.Count++
			run.Sum += ln.Amount
		}
		if _, err := db.Exec(`RELEASE bank_rule`); err != nil {
			return nil, err
		}
	}
	return run, nil
}

// applyRulesNow is POST /api/bank/rules/apply: every active rule on every open line.
func applyRulesNow(c *Ctx) (any, error) {
	if err := c.require("bank.reconcile"); err != nil {
		return nil, err
	}
	run, err := applyRules(c.db, c.user.ID, c.stamp(), 0, false)
	if err != nil {
		return nil, err
	}
	if run.Count > 0 {
		if err := c.audit("bankrule.apply", "bank_batch", run.BatchID, fmt.Sprintf("%d lines, %s", run.Count, minor(run.Sum))); err != nil {
			return nil, err
		}
	} else {
		c.NoAudit()
	}
	c.status = 201
	return run, nil
}
