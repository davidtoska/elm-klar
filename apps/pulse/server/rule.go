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
}

const maxRuleDepth = 8
const maxRuleNodes = 64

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

// validate returns a message for the first problem it finds, or "". Incomplete conditions (no
// operands yet) are allowed in a draft only when allowIncomplete is true.
func (n *ruleNode) validate(fields map[string]ruleField, allowIncomplete bool) string {
	count := 0
	return n.check(fields, allowIncomplete, 1, &count)
}

func (n *ruleNode) check(fields map[string]ruleField, allowIncomplete bool, depth int, count *int) string {
	*count++
	if depth > maxRuleDepth || *count > maxRuleNodes {
		return "The rule is too large."
	}
	switch n.Type {
	case "group":
		if n.Combinator != "all" && n.Combinator != "any" {
			return "A group must be \"all\" or \"any\"."
		}
		for _, ch := range n.Children {
			if ch == nil {
				return "A group has an empty child."
			}
			if msg := ch.check(fields, allowIncomplete, depth+1, count); msg != "" {
				return msg
			}
		}
		return ""
	case "condition":
		f, ok := fields[n.Field]
		if !ok {
			return "Unknown field \"" + n.Field + "\"."
		}
		allowed := false
		for _, op := range operatorsByKind[f.kind] {
			if op == n.Operator {
				allowed = true
			}
		}
		if !allowed {
			return "The operator \"" + n.Operator + "\" does not fit the field \"" + n.Field + "\"."
		}
		lo, hi := operandCount(n.Operator)
		if len(n.Values) > hi || (len(n.Values) < lo && !allowIncomplete) {
			return "The condition on \"" + n.Field + "\" needs a value."
		}
		if len(n.Values) < lo {
			return ""
		}
		for _, v := range n.Values {
			switch f.kind {
			case kindNumber:
				if _, err := strconv.ParseFloat(strings.TrimSpace(v), 64); err != nil {
					return "\"" + v + "\" is not a number (field \"" + n.Field + "\")."
				}
			case kindDate:
				if strings.Contains(n.Operator, "Days") {
					if _, err := strconv.Atoi(strings.TrimSpace(v)); err != nil {
						return "\"" + v + "\" is not a whole number of days."
					}
				} else if _, err := time.Parse("2006-01-02", v); err != nil {
					return "\"" + v + "\" is not a date (YYYY-MM-DD)."
				}
			case kindChoice:
				if f.convert != nil {
					if _, ok := f.convert(v); !ok {
						return "\"" + v + "\" is not a known value of \"" + n.Field + "\"."
					}
				} else if len(f.choices) > 0 && !contains(f.choices, v) {
					return "\"" + v + "\" is not a known value of \"" + n.Field + "\"."
				}
			}
		}
		return ""
	}
	return "Unknown node type \"" + n.Type + "\"."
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
		x, _ := strconv.ParseFloat(v, 64)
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
	col := f.column
	add := func(v any) string { b.args = append(b.args, v); return "?" }
	if f.kind == kindDate {
		return b.dateCondition(col, n)
	}
	switch n.Operator {
	case "is":
		return col + "=" + add(b.val(f, n.Values[0]))
	case "isNot":
		return col + "<>" + add(b.val(f, n.Values[0]))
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
	num := func(i int) float64 { x, _ := strconv.ParseFloat(strings.TrimSpace(n.Values[i]), 64); return x }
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
