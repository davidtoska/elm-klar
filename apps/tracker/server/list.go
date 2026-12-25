package main

import (
	"net/url"
	"strings"
	"time"
)

// The lists themselves are klar's (klar.List, Ctx.Page). What stays here is the rule of a list
// that klar has none for: which filter parameters it takes, and with which values.
//
// KLAR-GO GAP: Ctx.Page refuses a bad page, pageSize, sort or dir, and Ctx.Values, Ints, Date and
// Bool a bad value of a parameter the handler reads, but nothing refuses a parameter that no code
// reads. validateList does, so a typo in the name of a filter is a 422 and not an unfiltered list.

// listRule declares what a list accepts: its filters. A filter with a nil value list takes
// any text (checked by valid, when there is one); one with values takes only those (several,
// comma-separated).
type listRule struct {
	valid   map[string]func(string) bool // extra check of every value of a filter
	dates   []string                     // filters that take a YYYY-MM-DD date
	filters map[string][]string
}

func parseDate(s string) (time.Time, bool) {
	t, err := time.Parse("2006-01-02", s)
	return t, err == nil
}

// validateList answers 422 with the name of every parameter that is unknown or has a bad value.
func validateList(c *Ctx, rule *listRule) error {
	query, err := url.ParseQuery(c.R.URL.RawQuery) // Go would drop a pair with a bare ";" without a word
	if err != nil {
		return c.Invalid("query", "The query string is not valid: "+err.Error(), "Spørringen er ugyldig: "+err.Error())
	}
	bad := map[string]string{}
	for name, values := range query {
		v := strings.TrimSpace(values[0])
		switch name {
		case "page", "pageSize", "sort", "dir", "q": // klar's Page reads these
		case "from", "to":
			if _, ok := parseDate(v); !ok {
				bad[name] = c.Say("Must be a date as YYYY-MM-DD.", "Må være en dato som ÅÅÅÅ-MM-DD.")
			}
		default:
			allowed, known := rule.filters[name]
			if !known {
				bad[name] = c.Say("Unknown parameter.", "Ukjent parameter.")
				continue
			}
			if contains(rule.dates, name) {
				if _, ok := parseDate(v); !ok {
					bad[name] = c.Say("Must be a date as YYYY-MM-DD.", "Må være en dato som ÅÅÅÅ-MM-DD.")
				}
				continue
			}
			for _, part := range strings.Split(v, ",") {
				part = strings.TrimSpace(part)
				if part == "" {
					continue
				}
				if allowed == nil {
					if check := rule.valid[name]; check != nil && !check(part) {
						bad[name] = c.Say("Unknown value ", "Ukjent verdi ") + part + "."
						break
					}
				} else if !contains(allowed, part) {
					bad[name] = c.Say("Unknown value ", "Ukjent verdi ") + part + c.Say(". Use one of: ", ". Bruk en av: ") + strings.Join(allowed, ", ") + "."
					break
				}
			}
		}
	}
	if len(bad) > 0 {
		return invalid(c, bad)
	}
	return nil
}

func contains(list []string, v string) bool {
	for _, s := range list {
		if s == v {
			return true
		}
	}
	return false
}

// where collects SQL conditions and their arguments for a query that is not a list (a summary, a
// board column, a report). It is no klar.List read with Ctx.Filter, because a where also stands inside
// the condition of another query and is used where there is no request (wip.go).
type where struct {
	parts []string
	args  []any
}

func (w *where) add(cond string, args ...any) {
	w.parts = append(w.parts, cond)
	w.args = append(w.args, args...)
}

func (w *where) in(column string, values []string) {
	if len(values) == 0 {
		return
	}
	args := make([]any, len(values))
	for i, v := range values {
		args[i] = v
	}
	w.add(column+" IN ("+placeholders(len(values))+")", args...)
}

func (w *where) sql() string {
	if len(w.parts) == 0 {
		return ""
	}
	return " WHERE " + strings.Join(w.parts, " AND ")
}

func likePattern(q string) string {
	q = strings.NewReplacer(`\`, `\\`, `%`, `\%`, `_`, `\_`).Replace(q)
	return "%" + q + "%"
}

// andWhere adds one condition to an existing " WHERE ..." clause or starts one.
func andWhere(scope, cond string) string {
	if scope == "" {
		return " WHERE " + cond
	}
	return scope + " AND " + cond
}
