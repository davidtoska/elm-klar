package main

import (
	"encoding/json"
	"fmt"
	"strconv"
	"strings"
	"time"
)

// A rule is the JSON that Klar.Rule.encode writes:
//
//	{"type":"group","combinator":"all","not":false,"children":[
//	  {"type":"condition","field":"level","operator":"anyOf","values":["error","fatal"]}]}
//
// The server stores it as it is, checks it against the fields of the screen it belongs to, and
// either turns it into SQL (log explorer) or runs it against a row (alert rules).

type ruleNode struct {
	Type       string      `json:"type"`
	Combinator string      `json:"combinator,omitempty"`
	Not        bool        `json:"not,omitempty"`
	Children   []*ruleNode `json:"children,omitempty"`
	Field      string      `json:"field,omitempty"`
	Operator   string      `json:"operator,omitempty"`
	Values     []string    `json:"values,omitempty"`
}

type fieldKind int

const (
	kindText fieldKind = iota
	kindNumber
	kindChoice
	kindDate
)

// ruleField says what a rule may talk about. column is the SQL expression; convert turns a
// rule value into the database value (service key to id, for instance).
type ruleField struct {
	kind    fieldKind
	column  string
	choices []string
	convert func(string) (any, bool)
	// exists makes the field a property of a side table (the tags of a service): the condition is
	// wrapped in EXISTS (SELECT 1 ... AND <exists> AND column <op> ?) and negated operators become NOT EXISTS.
	exists string
}

// maxRuleDepth is how many groups may sit inside one another (plan 5.3); maxRuleNodes caps the whole rule.
const maxRuleDepth = 3
const maxRuleNodes = 64

// ruleProblem is the first thing wrong with a rule, in both languages.
type ruleProblem struct{ en, nb string }

var operatorsByKind = map[fieldKind][]string{
	kindText:   {"is", "isNot", "contains", "notContains", "startsWith", "endsWith", "anyOf", "noneOf", "empty", "notEmpty"},
	kindChoice: {"is", "isNot", "anyOf", "noneOf", "empty", "notEmpty"},
	kindNumber: {"is", "isNot", "lt", "lte", "gt", "gte", "between", "notBetween", "anyOf", "noneOf"},
	kindDate:   {"is", "isNot", "before", "after", "onOrBefore", "onOrAfter", "between", "notBetween", "inLastDays", "inNextDays", "moreThanDaysAgo", "moreThanDaysAhead"},
}

func operandCount(op string) (min, max int) {
	switch op {
	case "empty", "notEmpty", "true", "false":
		return 0, 0
	case "between", "notBetween":
		return 2, 2
	case "anyOf", "noneOf":
		return 1, 100
	}
	return 1, 1
}

func parseRule(raw string) (*ruleNode, error) {
	var n ruleNode
	if err := json.Unmarshal([]byte(raw), &n); err != nil {
		return nil, fmt.Errorf("the rule is not valid JSON: %w", err)
	}
	if n.Type != "group" {
		return nil, fmt.Errorf("the root of a rule must be a group")
	}
	return &n, nil
}

// ruleNumber reads a number a person typed: 2.5, and 2,5 as a Norwegian writes it.
func ruleNumber(text string) (float64, error) {
	return strconv.ParseFloat(strings.Replace(strings.TrimSpace(text), ",", ".", 1), 64)
}

// canonicalRule is the text of a checked rule as it is stored: its numbers with a point, the rest untouched.
func canonicalRule(raw json.RawMessage, fields map[string]ruleField) string {
	n, err := parseRule(string(raw))
	if err != nil || !n.pointNumbers(fields) {
		return compactJSON(raw)
	}
	b, err := json.Marshal(n.encoded())
	if err != nil {
		return compactJSON(raw)
	}
	return string(b)
}

// pointNumbers writes every number with a point and says whether one had a comma.
func (n *ruleNode) pointNumbers(fields map[string]ruleField) bool {
	changed := false
	for _, ch := range n.Children {
		changed = ch.pointNumbers(fields) || changed
	}
	if n.Type == "condition" && fields[n.Field].kind == kindNumber {
		for i, v := range n.Values {
			if p := strings.Replace(strings.TrimSpace(v), ",", ".", 1); p != v {
				n.Values[i], changed = p, true
			}
		}
	}
	return changed
}

// encoded is the node with every key Klar.Rule.decoder reads, also the empty ones.
func (n *ruleNode) encoded() map[string]any {
	if n.Type == "condition" {
		return map[string]any{"type": n.Type, "field": n.Field, "operator": n.Operator, "values": append([]string{}, n.Values...)}
	}
	children := []map[string]any{}
	for _, ch := range n.Children {
		children = append(children, ch.encoded())
	}
	return map[string]any{"type": n.Type, "combinator": n.Combinator, "not": n.Not, "children": children}
}

// validate returns the first problem it finds, or nil. Incomplete conditions (no operands yet) are
// allowed in a draft only when allowIncomplete is true.
func (n *ruleNode) validate(fields map[string]ruleField, allowIncomplete bool) *ruleProblem {
	count := 0
	return n.check(fields, allowIncomplete, 1, &count)
}

func (n *ruleNode) check(fields map[string]ruleField, allowIncomplete bool, depth int, count *int) *ruleProblem {
	*count++
	if *count > maxRuleNodes {
		return &ruleProblem{"The rule has too many parts.", "Regelen har for mange deler."}
	}
	switch n.Type {
	case "group":
		if depth > maxRuleDepth {
			return &ruleProblem{fmt.Sprintf("Groups may be nested %d deep at most.", maxRuleDepth), fmt.Sprintf("Grupper kan være nestet høyst %d nivåer.", maxRuleDepth)}
		}
		if n.Combinator != "all" && n.Combinator != "any" {
			return &ruleProblem{"A group must be \"all\" or \"any\".", "En gruppe må være \"all\" eller \"any\"."}
		}
		for _, ch := range n.Children {
			if ch == nil {
				return &ruleProblem{"A group has an empty child.", "En gruppe har et tomt ledd."}
			}
			if p := ch.check(fields, allowIncomplete, depth+1, count); p != nil {
				return p
			}
		}
		return nil
	case "condition":
		f, ok := fields[n.Field]
		if !ok {
			return &ruleProblem{"Unknown field \"" + n.Field + "\".", "Ukjent felt \"" + n.Field + "\"."}
		}
		allowed := false
		for _, op := range operatorsByKind[f.kind] {
			if op == n.Operator {
				allowed = true
			}
		}
		if !allowed {
			return &ruleProblem{"The operator \"" + n.Operator + "\" does not fit its field.", "Operatoren \"" + n.Operator + "\" passer ikke til feltet sitt."}
		}
		lo, hi := operandCount(n.Operator)
		if len(n.Values) > hi || (len(n.Values) < lo && !allowIncomplete) {
			return &ruleProblem{"A condition needs a value.", "Et vilkår trenger en verdi."}
		}
		if len(n.Values) < lo {
			return nil
		}
		for _, v := range n.Values {
			switch f.kind {
			case kindNumber:
				if _, err := ruleNumber(v); err != nil {
					return &ruleProblem{"\"" + v + "\" is not a number.", "\"" + v + "\" er ikke et tall."}
				}
			case kindDate:
				if strings.Contains(n.Operator, "Days") {
					if _, err := strconv.Atoi(strings.TrimSpace(v)); err != nil {
						return &ruleProblem{"\"" + v + "\" is not a whole number of days.", "\"" + v + "\" er ikke et helt antall dager."}
					}
				} else if _, err := time.Parse("2006-01-02", v); err != nil {
					return &ruleProblem{"\"" + v + "\" is not a date (YYYY-MM-DD).", "\"" + v + "\" er ikke en dato (ÅÅÅÅ-MM-DD)."}
				}
			case kindChoice:
				unknown := &ruleProblem{"\"" + v + "\" is not one of the values to choose from.", "\"" + v + "\" er ikke en av verdiene å velge mellom."}
				if f.convert != nil {
					if _, ok := f.convert(v); !ok {
						return unknown
					}
				} else if len(f.choices) > 0 && !contains(f.choices, v) {
					return unknown
				}
			}
		}
		return nil
	}
	return &ruleProblem{"Unknown node type \"" + n.Type + "\".", "Ukjent nodetype \"" + n.Type + "\"."}
}

func contains(list []string, v string) bool {
	for _, s := range list {
		if s == v {
			return true
		}
	}
	return false
}

// complete is false for a condition that has not got its operands yet; such a condition is
// left out, as Klar.Rule.settled leaves it out.
func (n *ruleNode) complete() bool {
	lo, _ := operandCount(n.Operator)
	if len(n.Values) < lo {
		return false
	}
	for i := 0; i < lo; i++ {
		if strings.TrimSpace(n.Values[i]) == "" {
			return false
		}
	}
	return true
}

type sqlBuilder struct {
	fields map[string]ruleField
	args   []any
	now    time.Time
}

// toSQL returns a condition for the WHERE clause (never empty: "1" when the rule says nothing).
func (n *ruleNode) toSQL(fields map[string]ruleField, now time.Time) (string, []any) {
	b := &sqlBuilder{fields: fields, now: now}
	s := b.node(n)
	if s == "" {
		s = "1"
	}
	return s, b.args
}

func (b *sqlBuilder) node(n *ruleNode) string {
	if n.Type == "group" {
		var parts []string
		for _, ch := range n.Children {
			if s := b.node(ch); s != "" {
				parts = append(parts, s)
			}
		}
		if len(parts) == 0 {
			return ""
		}
		joiner := " AND "
		if n.Combinator == "any" {
			joiner = " OR "
		}
		s := "(" + strings.Join(parts, joiner) + ")"
		if n.Not {
			s = "NOT " + s
		}
		return s
	}
	f, ok := b.fields[n.Field]
	if !ok || !n.complete() {
		return ""
	}
	return b.condition(f, n)
}

func (b *sqlBuilder) val(f ruleField, v string) any {
	v = strings.TrimSpace(v)
	switch f.kind {
	case kindNumber:
		x, _ := ruleNumber(v)
		return x
	case kindChoice:
		if f.convert != nil {
			x, _ := f.convert(v)
			return x
		}
	}
	return v
}

func (b *sqlBuilder) condition(f ruleField, n *ruleNode) string {
	if f.exists != "" {
		return b.existsCondition(f, n)
	}
	col := f.column
	add := func(v any) string { b.args = append(b.args, v); return "?" }
	if f.kind == kindDate {
		return b.dateCondition(col, n)
	}
	switch n.Operator {
	case "is":
		return col + "=" + add(b.val(f, n.Values[0]))
	case "isNot":
		// IS NOT, so that a row without a value counts as "not this one", as the filter bar says it
		return col + " IS NOT " + add(b.val(f, n.Values[0]))
	case "contains":
		return col + " LIKE " + add(likePattern(strings.TrimSpace(n.Values[0]))) + ` ESCAPE '\'`
	case "notContains":
		return col + " NOT LIKE " + add(likePattern(strings.TrimSpace(n.Values[0]))) + ` ESCAPE '\'`
	case "startsWith":
		return col + " LIKE " + add(escapeLike(strings.TrimSpace(n.Values[0]))+"%") + ` ESCAPE '\'`
	case "endsWith":
		return col + " LIKE " + add("%"+escapeLike(strings.TrimSpace(n.Values[0]))) + ` ESCAPE '\'`
	case "lt":
		return col + "<" + add(b.val(f, n.Values[0]))
	case "lte":
		return col + "<=" + add(b.val(f, n.Values[0]))
	case "gt":
		return col + ">" + add(b.val(f, n.Values[0]))
	case "gte":
		return col + ">=" + add(b.val(f, n.Values[0]))
	case "between", "notBetween":
		lo, hi := b.val(f, n.Values[0]), b.val(f, n.Values[1])
		if f.kind == kindNumber && lo.(float64) > hi.(float64) {
			lo, hi = hi, lo
		}
		s := col + " BETWEEN " + add(lo) + " AND " + add(hi)
		if n.Operator == "notBetween" {
			return "NOT (" + s + ")"
		}
		return s
	case "anyOf", "noneOf":
		ph := make([]string, len(n.Values))
		for i, v := range n.Values {
			ph[i] = add(b.val(f, v))
		}
		in := col + " IN (" + strings.Join(ph, ",") + ")"
		if n.Operator == "noneOf" {
			return "NOT (" + in + ")"
		}
		return in
	case "empty":
		return col + "=''"
	case "notEmpty":
		return col + "<>''"
	}
	return ""
}

func (b *sqlBuilder) dateCondition(col string, n *ruleNode) string {
	add := func(v int64) string { b.args = append(b.args, v); return "?" }
	day := func(s string) int64 {
		t, _ := time.Parse("2006-01-02", strings.TrimSpace(s))
		return t.Unix()
	}
	days := func(s string) int64 { d, _ := strconv.Atoi(strings.TrimSpace(s)); return int64(d) * 86400 }
	now := b.now.Unix()
	switch n.Operator {
	case "is":
		return "(" + col + ">=" + add(day(n.Values[0])) + " AND " + col + "<" + add(day(n.Values[0])+86400) + ")"
	case "isNot":
		return "NOT (" + col + ">=" + add(day(n.Values[0])) + " AND " + col + "<" + add(day(n.Values[0])+86400) + ")"
	case "before":
		return col + "<" + add(day(n.Values[0]))
	case "after":
		return col + ">=" + add(day(n.Values[0])+86400)
	case "onOrBefore":
		return col + "<" + add(day(n.Values[0])+86400)
	case "onOrAfter":
		return col + ">=" + add(day(n.Values[0]))
	case "between", "notBetween":
		lo, hi := day(n.Values[0]), day(n.Values[1])
		if lo > hi {
			lo, hi = hi, lo
		}
		s := "(" + col + ">=" + add(lo) + " AND " + col + "<" + add(hi+86400) + ")"
		if n.Operator == "notBetween" {
			return "NOT " + s
		}
		return s
	case "inLastDays":
		return "(" + col + ">=" + add(now-days(n.Values[0])) + " AND " + col + "<=" + add(now) + ")"
	case "inNextDays":
		return "(" + col + ">=" + add(now) + " AND " + col + "<=" + add(now+days(n.Values[0])) + ")"
	case "moreThanDaysAgo":
		return col + "<" + add(now-days(n.Values[0]))
	case "moreThanDaysAhead":
		return col + ">" + add(now+days(n.Values[0]))
	}
	return ""
}

// eval runs the rule against one row (field id to string or float64). Alert rules use it.
func (n *ruleNode) eval(fields map[string]ruleField, row map[string]any) bool {
	r, ok := n.run(fields, row)
	return !ok || r
}

// run returns (result, counted); a condition that is incomplete does not count.
func (n *ruleNode) run(fields map[string]ruleField, row map[string]any) (bool, bool) {
	if n.Type == "group" {
		anyOf := n.Combinator == "any"
		result, counted := !anyOf, false
		for _, ch := range n.Children {
			r, ok := ch.run(fields, row)
			if !ok {
				continue
			}
			counted = true
			if anyOf && r {
				result = true
			}
			if !anyOf && !r {
				result = false
			}
		}
		if !counted {
			return true, false
		}
		if n.Not {
			result = !result
		}
		return result, true
	}
	f, ok := fields[n.Field]
	if !ok || !n.complete() {
		return true, false
	}
	switch v := row[n.Field].(type) {
	case float64:
		return evalNumber(n, v, f), true
	case string:
		return evalText(n, v), true
	}
	return false, true
}

func evalNumber(n *ruleNode, v float64, f ruleField) bool {
	num := func(i int) float64 { x, _ := ruleNumber(n.Values[i]); return x }
	switch n.Operator {
	case "is":
		return v == num(0)
	case "isNot":
		return v != num(0)
	case "lt":
		return v < num(0)
	case "lte":
		return v <= num(0)
	case "gt":
		return v > num(0)
	case "gte":
		return v >= num(0)
	case "between", "notBetween":
		lo, hi := num(0), num(1)
		if lo > hi {
			lo, hi = hi, lo
		}
		in := v >= lo && v <= hi
		return in == (n.Operator == "between")
	case "anyOf", "noneOf":
		found := false
		for i := range n.Values {
			if v == num(i) {
				found = true
			}
		}
		return found == (n.Operator == "anyOf")
	}
	return false
}

func evalText(n *ruleNode, v string) bool {
	lower := strings.ToLower(v)
	arg := func(i int) string { return strings.ToLower(strings.TrimSpace(n.Values[i])) }
	switch n.Operator {
	case "is":
		return lower == arg(0)
	case "isNot":
		return lower != arg(0)
	case "contains":
		return strings.Contains(lower, arg(0))
	case "notContains":
		return !strings.Contains(lower, arg(0))
	case "startsWith":
		return strings.HasPrefix(lower, arg(0))
	case "endsWith":
		return strings.HasSuffix(lower, arg(0))
	case "anyOf", "noneOf":
		found := false
		for i := range n.Values {
			if lower == arg(i) {
				found = true
			}
		}
		return found == (n.Operator == "anyOf")
	case "empty":
		return v == ""
	case "notEmpty":
		return v != ""
	}
	return false
}

func escapeLike(q string) string {
	return strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(q)
}

// likePattern is the escaped pattern for "contains" (COMMON 1.12).
func likePattern(q string) string {
	return "%" + escapeLike(q) + "%"
}

// existsCondition compiles a condition on a side table (the tags of a service): the positive form
// is EXISTS over the rows that satisfy the condition, a negated operator is NOT EXISTS of its
// positive twin, so "tag is not pci" means "no pci tag", not "some other tag".
func (b *sqlBuilder) existsCondition(f ruleField, n *ruleNode) string {
	switch n.Operator {
	case "empty":
		return "NOT EXISTS (" + f.exists + ")"
	case "notEmpty":
		return "EXISTS (" + f.exists + ")"
	}
	positive := map[string]string{"isNot": "is", "noneOf": "anyOf", "notContains": "contains"}
	negate := false
	twin := *n
	if op, ok := positive[n.Operator]; ok {
		twin.Operator, negate = op, true
	}
	inner := f
	inner.exists = ""
	cond := b.condition(inner, &twin)
	if cond == "" {
		return ""
	}
	s := "EXISTS (" + f.exists + " AND " + cond + ")"
	if negate {
		return "NOT " + s
	}
	return s
}

// ruleCondition reads the list's rule= parameter, checks it against the list's whitelist and gives
// the condition, whose values are arguments only (plan 6.2, deviation D4). A problem comes back as
// text for the parameter "rule". A draft with incomplete conditions is allowed: the filter bar
// sends what it has, and an incomplete condition is left out.
func (c *Ctx) ruleCondition(fields map[string]ruleField) (cond string, args []any, problem string) {
	raw := c.Param("rule")
	if raw == "" {
		return "", nil, ""
	}
	if len(raw) > 8192 {
		return "", nil, c.Say("The rule is too long.", "Regelen er for lang.")
	}
	n, err := parseRule(raw)
	if err != nil {
		return "", nil, c.Say("The rule is not a valid rule.", "Regelen er ikke en gyldig regel.")
	}
	if p := n.validate(fields, true); p != nil {
		return "", nil, c.Say(p.en, p.nb)
	}
	cond, args = n.toSQL(fields, c.Now())
	return cond, args, ""
}

// ruleFilter is ruleCondition for the reads that collect their problems in a filter.
func (c *Ctx) ruleFilter(l *filter, fields map[string]ruleField) {
	cond, args, problem := c.ruleCondition(fields)
	if problem != "" {
		l.bad("rule", problem)
	} else if cond != "" {
		l.and(cond, args...)
	}
}
