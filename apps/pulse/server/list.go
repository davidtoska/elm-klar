package main

import (
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// filter collects the conditions and the parameter problems of the two reads that are not a table
// (the log explorer and the metric queries, which page and group their own way). A table list is
// a klar.List.
type filter struct {
	from   string
	where  []string
	args   []any
	fields map[string]string // problems found while reading the request, by parameter
}

func (l *filter) and(cond string, args ...any) {
	l.where = append(l.where, cond)
	l.args = append(l.args, args...)
}

// in keeps the rows whose column is one of the values.
func (l *filter) in(column string, values []string) {
	if len(values) == 0 {
		return
	}
	args := make([]any, len(values))
	for i, v := range values {
		args[i] = v
	}
	l.and(column+" IN ("+placeholders(len(values))+")", args...)
}

// bad records a problem with a request parameter; the request answers 422 with it.
func (l *filter) bad(param, message string) {
	if l.fields == nil {
		l.fields = map[string]string{}
	}
	l.fields[param] = message
}

func (l *filter) condition() string {
	if len(l.where) == 0 {
		return ""
	}
	return " WHERE " + strings.Join(l.where, " AND ")
}

// ruleList adds the rule= parameter to a table list, or returns the 422.
func (c *Ctx) ruleList(l *klar.List, fields map[string]ruleField) error {
	cond, args, problem := c.ruleCondition(fields)
	if problem != "" {
		return c.invalid(map[string]string{"rule": problem})
	}
	if cond != "" {
		l.Where(cond, args...)
	}
	return nil
}
