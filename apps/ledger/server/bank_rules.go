package main

import (
	"bytes"
	"database/sql"
	"encoding/json"
	"fmt"
	"math"
	"slices"
	"strconv"
	"strings"
	"unicode/utf8"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Bank rules (plan S28): what a bank line looks like, and the account it is then posted to. The
// first active rule that matches gives the line's score-50 suggestion. A rule never posts by
// itself, except in the commit of an import for the rules marked for it.

const bankRulesSQL = `
CREATE TABLE bank_rules(
  id INTEGER PRIMARY KEY, name TEXT NOT NULL, priority INTEGER NOT NULL, active INTEGER NOT NULL DEFAULT 1,
  direction TEXT NOT NULL CHECK(direction IN ('in','out','any')), rule_json TEXT NOT NULL,
  account_id INTEGER NOT NULL REFERENCES accounts(id), vat_code TEXT NOT NULL DEFAULT '', memo_template TEXT NOT NULL DEFAULT '',
  auto_apply INTEGER NOT NULL DEFAULT 0, hit_count INTEGER NOT NULL DEFAULT 0, last_hit_at TEXT NOT NULL DEFAULT '',
  version INTEGER NOT NULL DEFAULT 1);
CREATE INDEX bank_rules_order ON bank_rules(active, priority);
`

// BankRule is a rule as the API sends it. Rule is the client's own JSON (Klar.Rule.encode),
// stored as it came.
type BankRule struct {
	ID          int64           `json:"id"`
	Name        string          `json:"name"`
	Active      bool            `json:"active"`
	Direction   string          `json:"direction"`
	Rule        json.RawMessage `json:"rule"`
	AccountID   int64           `json:"accountId"`
	AccountCode string          `json:"accountCode"`
	VatCode     string          `json:"vatCode"`
	Memo        string          `json:"memo"`
	AutoApply   bool            `json:"autoApply"`
	Hits        int64           `json:"hits"`
	LastHitAt   string          `json:"lastHitAt"`
	Revision    int64           `json:"version"`
	node        *ruleNode
}

// ruleNode is one node of the JSON of Klar.Rule: a group or a condition.
type ruleNode struct {
	Type       string      `json:"type"`
	Combinator string      `json:"combinator"`
	Not        bool        `json:"not"`
	Children   []*ruleNode `json:"children"`
	Field      string      `json:"field"`
	Operator   string      `json:"operator"`
	Values     []string    `json:"values"`
	numbers    []int64
}

// ruleOperators is the whole vocabulary: the operators each field takes, with how many values.
var ruleOperators = map[string]map[string]int{
	"text":         {"contains": 1, "notContains": 1, "startsWith": 1, "is": 1},
	"counterparty": {"contains": 1, "notContains": 1, "startsWith": 1, "is": 1},
	"amount":       {"gt": 1, "lt": 1, "between": 2, "is": 1},
	"account":      {"is": 1, "anyOf": -1},
}

const ruleDepth = 2

// parseRule reads a rule and checks its shape. A problem names where in the rule it is, as in
// "rule.children.0.operator".
func parseRule(raw json.RawMessage) (*ruleNode, fieldErrors) {
	v := fieldErrors{}
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	var root ruleNode
	if len(raw) == 0 || len(raw) > 20_000 || dec.Decode(&root) != nil || root.Type != "group" {
		v.add("rule", "Add at least one condition.")
		return nil, v
	}
	conditions := 0
	root.check("rule", 1, &conditions, v)
	if len(v) == 0 && conditions == 0 {
		v.add("rule", "Add at least one condition.")
	}
	return &root, v
}

func (n *ruleNode) check(path string, depth int, conditions *int, v fieldErrors) {
	if n.Type == "group" {
		switch {
		case depth > ruleDepth:
			v.add(path, "A rule may have groups in two levels.")
			return
		case n.Not:
			v.add(path+".not", "A group cannot be negated.")
		case n.Combinator != "all" && n.Combinator != "any":
			v.add(path+".combinator", "Unknown value.")
		}
		for i, child := range n.Children {
			at := path + ".children." + strconv.Itoa(i)
			if child == nil {
				v.add(at, "Unknown value.")
				continue
			}
			child.check(at, depth+1, conditions, v)
		}
		return
	}
	*conditions++
	if n.Type != "condition" || *conditions > 50 {
		v.add(path+".type", "Unknown value.")
		return
	}
	operators, known := ruleOperators[n.Field]
	if !known {
		v.add(path+".field", "Unknown value.")
		return
	}
	wants, known := operators[n.Operator]
	if !known {
		v.add(path+".operator", "This condition cannot be used here.")
		return
	}
	if len(n.Values) == 0 || (wants > 0 && len(n.Values) != wants) {
		v.add(path+".values", "Fill in the condition.")
		return
	}
	for _, value := range n.Values {
		switch n.Field {
		case "amount":
			kroner, err := strconv.ParseFloat(value, 64)
			if err != nil || math.IsNaN(kroner) || kroner < 0 || kroner > float64(maxAmount)/100 {
				v.add(path+".values", "Enter an amount of 0 or more.")
				return
			}
			n.numbers = append(n.numbers, int64(math.Round(kroner*100)))
		case "account":
			id, ok := parseID(value)
			if !ok {
				v.add(path+".values", "Unknown value.")
				return
			}
			n.numbers = append(n.numbers, id)
		default:
			if strings.TrimSpace(value) == "" || utf8.RuneCountInString(value) > 200 {
				v.add(path+".values", "Fill in the condition.")
				return
			}
		}
	}
}

// matches runs the rule on a bank line: text without case and accents, the amount without its sign.
func (n *ruleNode) matches(ln *lineCtx) bool {
	if n.Type == "group" {
		for _, child := range n.Children {
			if child.matches(ln) != (n.Combinator == "all") {
				return n.Combinator != "all"
			}
		}
		return n.Combinator == "all"
	}
	switch n.Field {
	case "amount":
		amount := ln.Amount
		if amount < 0 {
			amount = -amount
		}
		switch n.Operator {
		case "gt":
			return amount > n.numbers[0]
		case "lt":
			return amount < n.numbers[0]
		case "between":
			return amount >= min(n.numbers[0], n.numbers[1]) && amount <= max(n.numbers[0], n.numbers[1])
		}
		return amount == n.numbers[0]
	case "account":
		for _, id := range n.numbers {
			if id == ln.BankAccountID {
				return true
			}
		}
		return false
	}
	text := ln.Description
	if n.Field == "counterparty" {
		text = ln.Counterparty
	}
	text, want := fold(strings.TrimSpace(text)), fold(strings.TrimSpace(n.Values[0]))
	switch n.Operator {
	case "contains":
		return strings.Contains(text, want)
	case "notContains":
		return !strings.Contains(text, want)
	case "startsWith":
		return strings.HasPrefix(text, want)
	}
	return text == want
}

func (r *BankRule) matches(ln *lineCtx) bool {
	if r.node == nil || (r.Direction == "in" && ln.Amount < 0) || (r.Direction == "out" && ln.Amount > 0) {
		return false
	}
	return r.node.matches(ln)
}

// memoFor fills {text} and {counterparty} of the rule's memo; an empty memo is the line's text.
func (r *BankRule) memoFor(ln *lineCtx) string {
	if strings.TrimSpace(r.Memo) == "" {
		return ln.Description
	}
	return strings.TrimSpace(strings.NewReplacer("{text}", ln.Description, "{counterparty}", ln.Counterparty).Replace(r.Memo))
}

const bankRuleColumns = `r.id,r.name,r.active,r.direction,r.rule_json,r.account_id,a.code,r.vat_code,r.memo_template,r.auto_apply,r.hit_count,r.last_hit_at,r.version`

// loadRules reads the rules in their order; where is a condition on r, or empty.
func loadRules(db DB, where string, args ...any) ([]*BankRule, error) {
	rows, err := db.Query(`SELECT `+bankRuleColumns+` FROM bank_rules r JOIN accounts a ON a.id=r.account_id `+where+` ORDER BY r.priority,r.id`, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []*BankRule{}
	for rows.Next() {
		var r BankRule
		var raw string
		if err := rows.Scan(&r.ID, &r.Name, &r.Active, &r.Direction, &raw, &r.AccountID, &r.AccountCode, &r.VatCode, &r.Memo, &r.AutoApply, &r.Hits, &r.LastHitAt, &r.Revision); err != nil {
			return nil, err
		}
		r.Rule = json.RawMessage(raw)
		if node, v := parseRule(r.Rule); len(v) == 0 {
			r.node = node
		}
		out = append(out, &r)
	}
	return out, rows.Err()
}

func loadRule(db DB, id int64) (*BankRule, error) {
	rules, err := loadRules(db, `WHERE r.id=?`, id)
	if err != nil {
		return nil, err
	}
	if len(rules) == 0 {
		return nil, fail(404, "notFound", "That bank rule does not exist.")
	}
	return rules[0], nil
}

// firstRule is the rule that decides a line: the first active one that matches.
func firstRule(rules []*BankRule, ln *lineCtx) *BankRule {
	for _, r := range rules {
		if r.Active && r.matches(ln) {
			return r
		}
	}
	return nil
}

// suggestRule proposes the entry of the first active rule that matches (score 50).
func suggestRule(db DB, ln *lineCtx) ([]Suggestion, error) {
	rules, err := loadRules(db, `WHERE r.active=1`)
	if err != nil {
		return nil, err
	}
	r := firstRule(rules, ln)
	if r == nil {
		return nil, nil
	}
	return []Suggestion{{Score: 50, Kind: "rule", Badge: "rule", Acceptable: true, RuleID: r.ID, RuleName: r.Name,
		AccountID: r.AccountID, AccountCode: r.AccountCode, VatCode: r.VatCode, EntryMemo: r.memoFor(ln)}}, nil
}

// ruleHit counts a line a rule posted.
func ruleHit(db DB, rule int64, at string) error {
	_, err := db.Exec(`UPDATE bank_rules SET hit_count=hit_count+1,last_hit_at=? WHERE id=?`, at, rule)
	return err
}

type ruleInput struct {
	Name      string          `json:"name"`
	Active    bool            `json:"active"`
	Direction string          `json:"direction"`
	Rule      json.RawMessage `json:"rule"`
	AccountID int64           `json:"accountId"`
	VatCode   string          `json:"vatCode"`
	Memo      string          `json:"memo"`
	AutoApply bool            `json:"autoApply"`
	Revision  int64           `json:"version"`
}

func (in *ruleInput) validate(db DB) error {
	in.Name, in.Memo = strings.TrimSpace(in.Name), strings.TrimSpace(in.Memo)
	_, v := parseRule(in.Rule)
	if in.Name == "" {
		v.add("name", "Enter a name.")
	} else if utf8.RuneCountInString(in.Name) > 80 {
		v.add("name", "Use at most 80 characters.")
	}
	if in.Direction != "in" && in.Direction != "out" && in.Direction != "any" {
		v.add("direction", "Unknown value.")
	}
	if utf8.RuneCountInString(in.Memo) > 200 {
		v.add("memo", "Use at most 200 characters.")
	}
	var kind, system string
	var postable, active int
	err := db.QueryRow(`SELECT kind,system_key,postable,active FROM accounts WHERE id=?`, in.AccountID).Scan(&kind, &system, &postable, &active)
	switch {
	case err != nil && err != sql.ErrNoRows:
		return err
	case err == sql.ErrNoRows || postable == 0 || active == 0:
		v.add("accountId", "Choose an active account that can be posted to.")
	case system == "ar" || system == "ap":
		v.add("accountId", "Receivables and payables are posted by invoices and bills, not by hand.")
	case in.VatCode != "":
		info, found, err := loadVat(db, in.VatCode)
		if err != nil {
			return err
		}
		if !found {
			v.add("vatCode", "Choose a VAT code from the list.")
		} else if !info.fitsAccount(kind) {
			v.add("vatCode", "This VAT code does not fit this kind of account.")
		}
	}
	return v.err()
}

func listRules(c *Ctx) (any, error) {
	rules, err := loadRules(c.db, "")
	if err != nil {
		return nil, err
	}
	return map[string]any{"items": rules, "total": len(rules)}, nil
}

func createRule(c *Ctx) (any, error) {
	var in ruleInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	if err := in.validate(c.db); err != nil {
		return nil, err
	}
	res, err := c.db.Exec(`INSERT INTO bank_rules(name,priority,active,direction,rule_json,account_id,vat_code,memo_template,auto_apply)
 VALUES(?,(SELECT COALESCE(MAX(priority),0)+1 FROM bank_rules),?,?,?,?,?,?,?)`, in.Name, boolInt(in.Active), in.Direction, string(in.Rule), in.AccountID, in.VatCode, in.Memo, boolInt(in.AutoApply))
	if err != nil {
		return nil, err
	}
	id, _ := res.LastInsertId()
	if err := c.audit("bankrule.create", "bank_rule", id, in.Name); err != nil {
		return nil, err
	}
	c.status = 201
	return loadRule(c.db, id)
}

func updateRule(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in ruleInput
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	cur, err := loadRule(c.db, id)
	if err != nil {
		return nil, err
	}
	if in.Revision != cur.Revision {
		p := fail(409, "conflict", "Someone else changed this rule. Review their version before saving.").(*Problem)
		p.Current = cur
		return nil, p
	}
	if err := in.validate(c.db); err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`UPDATE bank_rules SET name=?,active=?,direction=?,rule_json=?,account_id=?,vat_code=?,memo_template=?,auto_apply=?,version=version+1 WHERE id=?`,
		in.Name, boolInt(in.Active), in.Direction, string(in.Rule), in.AccountID, in.VatCode, in.Memo, boolInt(in.AutoApply), id); err != nil {
		return nil, err
	}
	var changes []klar.Change
	for _, f := range []struct {
		name     string
		from, to any
	}{{"name", cur.Name, in.Name}, {"active", cur.Active, in.Active}, {"direction", cur.Direction, in.Direction}, {"rule", string(cur.Rule), string(in.Rule)},
		{"accountId", cur.AccountID, in.AccountID}, {"vatCode", cur.VatCode, in.VatCode}, {"memo", cur.Memo, in.Memo}, {"autoApply", cur.AutoApply, in.AutoApply}} {
		if f.from != f.to {
			changes = append(changes, klar.Change{Field: f.name, From: f.from, To: f.to})
		}
	}
	if err := c.Audit("bankrule.update", "bank_rule", id, in.Name, changes); err != nil {
		return nil, err
	}
	return loadRule(c.db, id)
}

func deleteRule(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	cur, err := loadRule(c.db, id)
	if err != nil {
		return nil, err
	}
	if _, err := c.db.Exec(`DELETE FROM bank_rules WHERE id=?`, id); err != nil {
		return nil, err
	}
	if err := c.audit("bankrule.delete", "bank_rule", id, cur.Name); err != nil {
		return nil, err
	}
	return map[string]any{"id": id}, nil
}

// orderRules puts the rules in the order of the ids, which has to name every rule once.
func orderRules(c *Ctx) (any, error) {
	var in struct {
		IDs []int64 `json:"ids"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	rules, err := loadRules(c.db, "")
	if err != nil {
		return nil, err
	}
	if slices.EqualFunc(rules, in.IDs, func(r *BankRule, id int64) bool { return r.ID == id }) {
		return c.asItIs(listRules(c))
	}
	left := map[int64]bool{}
	for _, r := range rules {
		left[r.ID] = true
	}
	for i, id := range in.IDs {
		if !left[id] {
			return nil, fail(409, "conflict", "The rules changed in the meantime. Load them again.")
		}
		delete(left, id)
		if _, err := c.db.Exec(`UPDATE bank_rules SET priority=? WHERE id=?`, i+1, id); err != nil {
			return nil, err
		}
	}
	if len(left) > 0 {
		return nil, fail(409, "conflict", "The rules changed in the meantime. Load them again.")
	}
	if err := c.audit("bankrule.order", "bank_rule", 0, fmt.Sprintf("%d rules", len(in.IDs))); err != nil {
		return nil, err
	}
	return listRules(c)
}

// testRule counts the open lines a rule that is being written matches.
func testRule(c *Ctx) (any, error) {
	var in struct {
		Direction string          `json:"direction"`
		Rule      json.RawMessage `json:"rule"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	node, v := parseRule(in.Rule)
	if e := v.err(); e != nil {
		return nil, e
	}
	lines, err := openLines(c.db, 0)
	if err != nil {
		return nil, err
	}
	rule := &BankRule{Direction: in.Direction, node: node}
	count := 0
	for _, ln := range lines {
		if rule.matches(ln) {
			count++
		}
	}
	return map[string]any{"count": count, "total": len(lines)}, nil
}

// ruleDraft is the rule a line coded by hand suggests: the same counterparty (or text) in the
// same direction, to the account and VAT code the line was posted with.
func ruleDraft(c *Ctx) (any, error) {
	id, ok := parseID(c.str("line"))
	if !ok {
		c.badParam("line", "Unknown value.", "Ukjent verdi.")
		return nil, c.refused()
	}
	ln, err := loadLine(c.db, id)
	if err != nil {
		return nil, err
	}
	field, value := "counterparty", strings.TrimSpace(ln.Counterparty)
	if value == "" {
		field, value = "text", strings.TrimSpace(ln.Description)
	}
	out := BankRule{Name: value, Active: true, Direction: "in"}
	if utf8.RuneCountInString(value) > 80 {
		out.Name = string([]rune(value)[:80])
	}
	if ln.Amount < 0 {
		out.Direction = "out"
	}
	children := []any{}
	if value != "" {
		children = append(children, map[string]any{"type": "condition", "field": field, "operator": "contains", "values": []string{value}})
	}
	out.Rule, _ = json.Marshal(map[string]any{"type": "group", "combinator": "all", "not": false, "children": children})
	err = c.db.QueryRow(`SELECT a.id,a.code,l.vat_code FROM bank_matches m JOIN journal_lines l ON l.entry_id=m.entry_id JOIN accounts a ON a.id=l.account_id
 WHERE m.bank_txn_id=? AND m.kind='entry' AND l.account_id<>? AND l.generated=0 ORDER BY m.id,l.line_no LIMIT 1`, id, ln.LedgerAccountID).Scan(&out.AccountID, &out.AccountCode, &out.VatCode)
	if err != nil && err != sql.ErrNoRows {
		return nil, err
	}
	return out, nil
}
