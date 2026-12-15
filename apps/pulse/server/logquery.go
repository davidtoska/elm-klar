package main

import (
	"strconv"
	"strings"
)

// The typed query of the log explorer (plan 5.2). Only the server parses it. Terms are separated by
// spaces: key:value for service, level, host, status and trace; a leading - negates; "a phrase" in
// quotes is one term; anything else is a substring of the message. An unknown key or value is a 422
// on q, never a silent empty answer.

const (
	maxLogQueryLength = 500
	maxLogQueryTerms  = 12
)

type logTerm struct {
	negate bool
	key    string // "" for text
	value  string
}

// logQueryKeys are the keys q knows; the query-help popover lists the same.
var logQueryKeys = []string{"service", "level", "host", "status", "trace"}

// splitLogQuery cuts the text into terms. A quote opens a phrase that runs to the next quote (or the
// end); key:"two words" keeps its phrase as the value.
func splitLogQuery(raw string) []logTerm {
	var terms []logTerm
	runes := []rune(raw)
	i := 0
	for i < len(runes) {
		for i < len(runes) && runes[i] == ' ' {
			i++
		}
		if i >= len(runes) {
			break
		}
		term := logTerm{}
		if runes[i] == '-' && i+1 < len(runes) && runes[i+1] != ' ' {
			term.negate = true
			i++
		}
		var word strings.Builder
		quoted := false
		phrase := runes[i] == '"' // a quoted phrase is text even when it holds a colon
		for i < len(runes) && (runes[i] != ' ' || quoted) {
			if runes[i] == '"' {
				quoted = !quoted
				i++
				continue
			}
			word.WriteRune(runes[i])
			i++
		}
		text := word.String()
		if text == "" {
			continue
		}
		if k, v, ok := strings.Cut(text, ":"); ok && k != "" && !phrase {
			term.key, term.value = k, v
		} else {
			term.value = text
		}
		terms = append(terms, term)
	}
	return terms
}

// logQueryFilter is the SQL of a query and what that says about the cost of running it.
type logQueryFilter struct {
	conds    []string
	args     []any
	indexed  bool // only positive service, trace and level >= warn terms: the indexes answer, the total is exact
	rollupOK bool // only positive service and level terms: log_rollup can draw the histogram
}

// compileLogQuery turns the text into conditions on the table alias l. src names the services and
// hosts that exist. A problem comes back as the text of the 422 in both languages.
func compileLogQuery(raw string, src *logSource) (*logQueryFilter, *ruleProblem) {
	f := &logQueryFilter{indexed: true, rollupOK: true}
	if len(raw) > maxLogQueryLength {
		return nil, &ruleProblem{"The query is too long.", "Søket er for langt."}
	}
	terms := splitLogQuery(raw)
	if len(terms) > maxLogQueryTerms {
		return nil, &ruleProblem{"Use at most 12 terms.", "Bruk høyst 12 ledd."}
	}
	serviceIDs := map[string]int64{}
	for _, s := range src.services {
		serviceIDs[s.key] = s.id
	}
	for _, t := range terms {
		not := ""
		if t.negate {
			not = "NOT "
			f.indexed, f.rollupOK = false, false
		}
		switch t.key {
		case "":
			f.indexed, f.rollupOK = false, false
			f.conds = append(f.conds, "l.message "+not+`LIKE ? ESCAPE '\'`)
			f.args = append(f.args, likePattern(t.value))
		case "service":
			ids, ok := lookupAll(t.value, func(v string) (any, bool) { id, ok := serviceIDs[v]; return id, ok })
			if !ok {
				return nil, &ruleProblem{"Unknown service: " + t.value, "Ukjent tjeneste: " + t.value}
			}
			f.conds = append(f.conds, "l.service_id "+not+"IN ("+placeholders(len(ids))+")")
			f.args = append(f.args, ids...)
		case "level":
			levels, ok := lookupAll(t.value, func(v string) (any, bool) {
				for i, name := range logLevelNames {
					if i > 0 && name == v {
						return i, true
					}
				}
				return nil, false
			})
			if !ok {
				return nil, &ruleProblem{"Unknown level: " + t.value + " (use debug, info, warn, error or fatal)", "Ukjent nivå: " + t.value + " (bruk debug, info, warn, error eller fatal)"}
			}
			low := false
			for _, v := range levels {
				low = low || v.(int) < levelWarn
			}
			if low {
				f.indexed = false
			}
			if len(levels) == 1 && !t.negate && strings.Contains(t.value, ",") == false {
				// level:error means error and above (levels 4 and 5)
				cond := "l.level >= ?"
				if levels[0].(int) >= levelWarn {
					cond = "l.level >= 3 AND l.level >= ?" // names the partial index
				}
				f.conds = append(f.conds, cond)
			} else {
				cond := "l.level " + not + "IN (" + placeholders(len(levels)) + ")"
				if !t.negate && !low {
					cond = "l.level >= 3 AND " + cond
				}
				f.conds = append(f.conds, cond)
			}
			f.args = append(f.args, levels...)
		case "host":
			ids, ok := lookupAll(t.value, func(v string) (any, bool) { id, ok := src.hostName[v]; return id, ok })
			if !ok {
				return nil, &ruleProblem{"Unknown host: " + t.value, "Ukjent vert: " + t.value}
			}
			f.indexed, f.rollupOK = false, false
			f.conds = append(f.conds, "l.host_id "+not+"IN ("+placeholders(len(ids))+")")
			f.args = append(f.args, ids...)
		case "status":
			lo, hi, ok := statusRange(t.value)
			if !ok {
				return nil, &ruleProblem{"Use a status such as 500 or 5xx.", "Bruk en status som 500 eller 5xx."}
			}
			f.indexed, f.rollupOK = false, false
			cond := "l.status BETWEEN ? AND ?"
			if t.negate {
				cond = "(l.status IS NULL OR l.status NOT BETWEEN ? AND ?)"
			}
			f.conds = append(f.conds, cond)
			f.args = append(f.args, lo, hi)
		case "trace":
			n, err := strconv.ParseInt(t.value, 10, 64)
			if err != nil || n < 1 {
				return nil, &ruleProblem{"Use a trace number.", "Bruk et sporingsnummer."}
			}
			f.rollupOK = false
			if t.negate {
				f.conds = append(f.conds, "(l.trace_id IS NULL OR l.trace_id <> ?)")
			} else {
				f.conds = append(f.conds, "l.trace_id = ?")
			}
			f.args = append(f.args, n)
		default:
			return nil, &ruleProblem{"Unknown key: " + t.key + " (use " + strings.Join(logQueryKeys, ", ") + ")", "Ukjent nøkkel: " + t.key + " (bruk " + strings.Join(logQueryKeys, ", ") + ")"}
		}
	}
	return f, nil
}

// lookupAll resolves a comma-separated list of values; false when one is unknown or the list is empty.
func lookupAll(value string, find func(string) (any, bool)) ([]any, bool) {
	var out []any
	for _, v := range strings.Split(value, ",") {
		v = strings.TrimSpace(v)
		x, ok := find(v)
		if !ok {
			return nil, false
		}
		out = append(out, x)
	}
	return out, len(out) > 0
}

// statusRange reads 500 as 500-500 and 5xx as 500-599.
func statusRange(v string) (int, int, bool) {
	if len(v) == 3 && strings.HasSuffix(v, "xx") && v[0] >= '1' && v[0] <= '5' {
		lo := int(v[0]-'0') * 100
		return lo, lo + 99, true
	}
	n, err := strconv.Atoi(v)
	if err != nil || n < 100 || n > 599 {
		return 0, 0, false
	}
	return n, n, true
}
