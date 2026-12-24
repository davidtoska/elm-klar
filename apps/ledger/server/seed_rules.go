package main

import "encoding/json"

// seedRules writes the twelve rules of the demo, with the hits their counterparties already had.
func (e *seedEnv) seedRules() error {
	for i, r := range []struct {
		name, direction, field, operator, value, account, vat string
		active, auto                                          bool
	}{
		{"Telenor", "out", "counterparty", "contains", "Telenor", "6900", "1", true, false},
		{"Office rent", "out", "counterparty", "contains", "Eiendom Sentrum", "6300", "", true, false},
		{"Electricity", "out", "counterparty", "contains", "Statkraft", "6340", "1", true, true},
		{"Microsoft 365", "out", "counterparty", "startsWith", "Microsoft", "6540", "1", true, true},
		{"Accountants", "out", "counterparty", "contains", "Revisjon Nord", "6700", "1", true, false},
		{"Advertising", "out", "counterparty", "contains", "Annonsebyraaet", "7320", "1", true, false},
		{"SAS travel", "out", "counterparty", "contains", "SAS", "7140", "1", true, false},
		{"Interest received", "in", "text", "contains", "interest", "8050", "", true, true},
		{"Interest paid", "out", "text", "contains", "interest", "8150", "", true, false},
		{"Taxi", "out", "text", "contains", "taxi", "7140", "", true, false},
		{"Cleaning", "out", "counterparty", "contains", "Renhold", "6320", "1", true, false},
		{"Old phone provider", "out", "counterparty", "contains", "NetCom", "6900", "1", false, false},
	} {
		rule, _ := json.Marshal(map[string]any{"type": "group", "combinator": "all", "not": false,
			"children": []any{map[string]any{"type": "condition", "field": r.field, "operator": r.operator, "values": []string{r.value}}}})
		column := map[string]string{"text": "description", "counterparty": "counterparty"}[r.field]
		if _, err := e.db.Exec(`INSERT INTO bank_rules(name,priority,active,direction,rule_json,account_id,vat_code,memo_template,auto_apply,hit_count,last_hit_at)
 SELECT ?,?,?,?,?,?,?,'{text}',?,COUNT(*),COALESCE(MAX(txn_date)||'T08:00:00Z','') FROM bank_transactions WHERE status='matched' AND instr(`+column+`,?)>0`,
			r.name, i+1, boolInt(r.active), r.direction, string(rule), e.ids[r.account], r.vat, boolInt(r.auto), r.value); err != nil {
			return err
		}
	}
	return nil
}
