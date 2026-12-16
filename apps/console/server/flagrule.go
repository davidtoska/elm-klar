package main

import (
	"bytes"
	"encoding/json"
	"math"
	"strconv"
	"strings"
	"time"
)

// Flag targeting rules (F1). A rule is the JSON of Rule.encode (Rule.settled fields rule); this file
// checks it against a whitelist of ten tenant fields and turns it into a SQL condition over
// `tenants`. The same condition serves the match count, one tenant's evaluation and the exposure.

// ruleError is a refusal of a rule, in both languages.
type ruleError struct{ en, nb string }

func (e *ruleError) Error() string { return e.en }

func refuse(en, nb string) *ruleError { return &ruleError{en, nb} }

const (
	maxRuleDepth      = 3
	maxRuleConditions = 20
)

type ruleField struct {
	column string
	kind   string // choice, tag, number, date, text
	ops    []string
	scale  float64 // a number field compared in minor units (mrrNok)
}

var choiceOps = []string{"is", "isNot", "anyOf", "noneOf"}

// ruleFields is the whitelist of section 5 F1: ten fields, each with the operators it handles.
var ruleFields = map[string]ruleField{
	"plan":      {column: "plan_key", kind: "choice", ops: choiceOps},
	"country":   {column: "country", kind: "choice", ops: choiceOps},
	"region":    {column: "region", kind: "choice", ops: choiceOps},
	"status":    {column: "status", kind: "choice", ops: choiceOps},
	"industry":  {column: "industry", kind: "choice", ops: choiceOps},
	"tag":       {column: "tags", kind: "tag", ops: choiceOps},
	"seats":     {column: "seats", kind: "number", ops: []string{"is", "isNot", "lt", "lte", "gt", "gte", "between"}, scale: 1},
	"mrrNok":    {column: "mrr_nok_minor", kind: "number", ops: []string{"is", "isNot", "lt", "lte", "gt", "gte", "between"}, scale: 100},
	"createdOn": {column: "substr(created_at,1,10)", kind: "date", ops: []string{"before", "after", "onOrBefore", "onOrAfter", "inLastDays", "moreThanDaysAgo"}},
	"slug":      {column: "slug", kind: "text", ops: []string{"is", "startsWith", "contains"}},
}

type ruleNode struct {
	Type       string     `json:"type"`
	Combinator string     `json:"combinator"`
	Not        bool       `json:"not"`
	Children   []ruleNode `json:"children"`
	Field      string     `json:"field"`
	Operator   string     `json:"operator"`
	Values     []string   `json:"values"`
}

type ruleTranslator struct {
	today string
	conds int
	args  []any
}

// parseRuleNumber ports Rule.parseNumber: "12.5", "12,5", "1 000" and "1,234.5" are numbers; a text
// that is ten in one language and ten thousand in another ("10.000") is refused.
func parseRuleNumber(s string) (float64, bool) {
	s = strings.TrimSpace(s)
	for _, sp := range []string{" ", " ", " "} {
		s = strings.ReplaceAll(s, sp, "")
	}
	sign := ""
	if strings.HasPrefix(s, "-") || strings.HasPrefix(s, "+") {
		sign, s = s[:1], s[1:]
	}
	if s == "" || s[0] < '0' || s[0] > '9' || s[len(s)-1] < '0' || s[len(s)-1] > '9' {
		return 0, false
	}
	for _, r := range s {
		if (r < '0' || r > '9') && r != ',' && r != '.' {
			return 0, false
		}
	}
	commas, dots := strings.Count(s, ","), strings.Count(s, ".")
	switch {
	case commas > 0 && dots > 0:
		dec, thou := ".", ","
		if strings.LastIndex(s, ",") > strings.LastIndex(s, ".") {
			dec, thou = ",", "."
		}
		if strings.Count(s, dec) != 1 || strings.LastIndex(s, thou) > strings.Index(s, dec) {
			return 0, false
		}
		groups := strings.Split(strings.Split(s, dec)[0], thou)
		if len(groups[0]) > 3 {
			return 0, false
		}
		for _, g := range groups[1:] {
			if len(g) != 3 {
				return 0, false
			}
		}
		s = strings.ReplaceAll(strings.ReplaceAll(s, thou, ""), dec, ".")
	case commas+dots == 1:
		sep := ","
		if dots == 1 {
			sep = "."
		}
		head, tail, _ := strings.Cut(s, sep)
		if len(tail) == 3 && head != "0" {
			return 0, false
		}
		s = head + "." + tail
	case commas+dots > 1:
		sep := ","
		if dots > 0 {
			sep = "."
		}
		parts := strings.Split(s, sep)
		if len(parts[0]) > 3 {
			return 0, false
		}
		for _, p := range parts[1:] {
			if len(p) != 3 {
				return 0, false
			}
		}
		s = strings.Join(parts, "")
	}
	n, err := strconv.ParseFloat(sign+s, 64)
	return n, err == nil && !math.IsInf(n, 0)
}

// translateRule checks a rule and returns its SQL condition over `tenants` and the arguments.
// An empty rule matches every tenant.
func translateRule(raw json.RawMessage, now time.Time) (string, []any, error) {
	var root ruleNode
	dec := json.NewDecoder(bytes.NewReader(raw))
	dec.DisallowUnknownFields()
	if err := dec.Decode(&root); err != nil {
		return "", nil, refuse("The rule is not in the expected shape.", "Regelen har ikke riktig form.")
	}
	if root.Type != "group" {
		return "", nil, refuse("A rule starts with a group.", "En regel starter med en gruppe.")
	}
	t := &ruleTranslator{today: now.UTC().Format("2006-01-02")}
	sql, err := t.node(root, 1)
	if err != nil {
		return "", nil, err
	}
	return sql, t.args, nil
}

func (t *ruleTranslator) node(n ruleNode, depth int) (string, error) {
	switch n.Type {
	case "group":
		if depth > maxRuleDepth {
			return "", refuse("Groups can be nested three deep at most.", "Grupper kan nøstes tre nivåer.")
		}
		if n.Combinator != "all" && n.Combinator != "any" {
			return "", refuse("A group combines with all or any.", "En gruppe kombinerer med alle eller noen.")
		}
		if n.Field != "" || n.Operator != "" || len(n.Values) > 0 {
			return "", refuse("A group has no field.", "En gruppe har ikke noe felt.")
		}
		if len(n.Children) == 0 {
			return "1=1", nil
		}
		parts := make([]string, 0, len(n.Children))
		for _, ch := range n.Children {
			s, err := t.node(ch, depth+1)
			if err != nil {
				return "", err
			}
			parts = append(parts, s)
		}
		joiner := " AND "
		if n.Combinator == "any" {
			joiner = " OR "
		}
		out := "(" + strings.Join(parts, joiner) + ")"
		if n.Not {
			out = "NOT " + out
		}
		return out, nil
	case "condition":
		if len(n.Children) > 0 || n.Not || n.Combinator != "" {
			return "", refuse("A condition has no children.", "En betingelse har ingen undergrupper.")
		}
		t.conds++
		if t.conds > maxRuleConditions {
			return "", refuse("A rule has 20 conditions at most.", "En regel har høyst 20 betingelser.")
		}
		return t.condition(n)
	}
	return "", refuse("Unknown part of a rule.", "Ukjent del av en regel.")
}

func (t *ruleTranslator) add(v ...any) { t.args = append(t.args, v...) }

func (t *ruleTranslator) condition(n ruleNode) (string, error) {
	f, ok := ruleFields[n.Field]
	if !ok {
		return "", refuse("Unknown field “"+n.Field+"”.", "Ukjent felt «"+n.Field+"».")
	}
	if !oneOf(n.Operator, f.ops) {
		return "", refuse("The field “"+n.Field+"” cannot be tested with “"+n.Operator+"”.", "Feltet «"+n.Field+"» kan ikke testes med «"+n.Operator+"».")
	}
	need := func(count int) error {
		if len(n.Values) != count {
			return refuse("The condition on “"+n.Field+"” needs "+strconv.Itoa(count)+" value(s).", "Betingelsen på «"+n.Field+"» trenger "+strconv.Itoa(count)+" verdi(er).")
		}
		return nil
	}
	switch f.kind {
	case "choice", "tag":
		single := n.Operator == "is" || n.Operator == "isNot"
		if single {
			if err := need(1); err != nil {
				return "", err
			}
		} else if len(n.Values) == 0 || len(n.Values) > 50 {
			return "", refuse("Choose at least one value for “"+n.Field+"”.", "Velg minst én verdi for «"+n.Field+"».")
		}
		for _, v := range n.Values {
			if strings.TrimSpace(v) == "" || len(v) > 80 {
				return "", refuse("A value of “"+n.Field+"” is empty or too long.", "En verdi for «"+n.Field+"» er tom eller for lang.")
			}
		}
		negative := n.Operator == "isNot" || n.Operator == "noneOf"
		var parts []string
		for _, v := range n.Values {
			if f.kind == "tag" {
				parts = append(parts, "tags LIKE '%,' || ? || ',%'")
			} else {
				parts = append(parts, f.column+" = ?")
			}
			t.add(v)
		}
		cond := "(" + strings.Join(parts, " OR ") + ")"
		if negative {
			cond = "NOT " + cond
		}
		return cond, nil
	case "number":
		count := 1
		if n.Operator == "between" {
			count = 2
		}
		if err := need(count); err != nil {
			return "", err
		}
		nums := make([]float64, len(n.Values))
		for i, v := range n.Values {
			x, ok := parseRuleNumber(v)
			if !ok {
				return "", refuse("“"+v+"” is not a number.", "«"+v+"» er ikke et tall.")
			}
			nums[i] = x
			if f.scale == 100 {
				nums[i] = math.Round(x * 100)
			}
		}
		op := map[string]string{"is": "=", "isNot": "<>", "lt": "<", "lte": "<=", "gt": ">", "gte": ">="}[n.Operator]
		if n.Operator == "between" {
			t.add(nums[0], nums[1])
			return "(" + f.column + " BETWEEN ? AND ?)", nil
		}
		t.add(nums[0])
		return "(" + f.column + " " + op + " ?)", nil
	case "date":
		if err := need(1); err != nil {
			return "", err
		}
		v := n.Values[0]
		switch n.Operator {
		case "inLastDays", "moreThanDaysAgo":
			days, err := strconv.Atoi(v)
			if err != nil || days < 0 || days > 36500 {
				return "", refuse("Enter a whole number of days.", "Skriv inn et helt antall dager.")
			}
			from := mustDate(t.today).AddDate(0, 0, -days).Format("2006-01-02")
			if n.Operator == "inLastDays" {
				t.add(from, t.today)
				return "(" + f.column + " >= ? AND " + f.column + " <= ?)", nil
			}
			t.add(from)
			return "(" + f.column + " < ?)", nil
		}
		if _, err := time.Parse("2006-01-02", v); err != nil {
			return "", refuse("“"+v+"” is not a date (YYYY-MM-DD).", "«"+v+"» er ikke en dato (ÅÅÅÅ-MM-DD).")
		}
		op := map[string]string{"before": "<", "after": ">", "onOrBefore": "<=", "onOrAfter": ">="}[n.Operator]
		t.add(v)
		return "(" + f.column + " " + op + " ?)", nil
	}
	// text: the slug, compared lower-cased and trimmed
	if err := need(1); err != nil {
		return "", err
	}
	v := strings.ToLower(strings.TrimSpace(n.Values[0]))
	if v == "" || len(v) > 80 {
		return "", refuse("The value of “slug” is empty or too long.", "Verdien for «slug» er tom eller for lang.")
	}
	switch n.Operator {
	case "is":
		t.add(v)
		return "(slug = ?)", nil
	case "startsWith":
		t.add(likeEscape(v) + "%")
	default:
		t.add("%" + likeEscape(v) + "%")
	}
	return "(slug LIKE ? ESCAPE '\\')", nil
}

func likeEscape(s string) string {
	return strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(s)
}

func mustDate(s string) time.Time {
	d, _ := time.Parse("2006-01-02", s)
	return d
}
