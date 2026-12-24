package main

import (
	"database/sql"
	"strconv"
	"strings"
)

// GET /logs/patterns (slice X9): the lines of the list's parameters grouped by the template that wrote
// them: how many, the first and the last, how many services, and the newest line as a sample.

const patternTop = 50

type patternOut struct {
	Pattern  string  `json:"pattern"` // what the rule field "pattern" takes
	Text     string  `json:"text"`    // the message with * where the numbers were
	Level    string  `json:"level"`
	Count    int64   `json:"count"`
	Services int     `json:"services"`
	First    int64   `json:"first"`
	Last     int64   `json:"last"`
	Sample   LogLine `json:"sample"`
}

func patternText(template int) string {
	if template < 0 || template >= len(logTemplates) {
		return "?"
	}
	return strings.ReplaceAll(logTemplates[template].format, "%d", "*")
}

// patternField is the rule field: a template's number, one the program knows.
func patternField() ruleField {
	var all []string
	for i := range logTemplates {
		all = append(all, strconv.Itoa(i))
	}
	return ruleField{kind: kindChoice, column: "l.template_id", choices: all, convert: func(v string) (any, bool) {
		n, err := strconv.Atoi(v)
		return n, err == nil && n >= 0 && n < len(logTemplates)
	}}
}

func (s *Server) logPatterns(c *Ctx) (any, error) {
	l := &filter{}
	r, err := c.readLogRequest(l)
	if err != nil {
		return nil, err
	}
	out := []patternOut{}
	capped := r.capped
	if !r.empty() {
		// A pattern is read from the lines themselves, so the cap of a scan holds for every filter.
		if r.hi-r.lo+1 > logScanCap {
			r.lo, capped = r.hi-logScanCap+1, true
		}
		cond, args := r.where()
		type group struct {
			template int
			newest   int64
		}
		var groups []group
		rows, err := c.DB.Query(`SELECT l.template_id,COUNT(*),COUNT(DISTINCT l.service_id),MIN(l.ts),MAX(l.ts),MAX(l.id) FROM logs l WHERE `+cond+` GROUP BY 1 ORDER BY 2 DESC,1 LIMIT ?`, append(args, patternTop)...)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var g group
			var p patternOut
			if err = rows.Scan(&g.template, &p.Count, &p.Services, &p.First, &p.Last, &g.newest); err != nil {
				rows.Close()
				return nil, err
			}
			p.Pattern, p.Text = strconv.Itoa(g.template), patternText(g.template)
			groups, out = append(groups, g), append(out, p)
		}
		rows.Close()
		if err = rows.Err(); err != nil {
			return nil, err
		}
		for i, g := range groups {
			out[i].Sample, err = scanLogLine(c.DB.QueryRow(`SELECT `+logColumns+` FROM `+logFrom+` WHERE l.id=?`, g.newest))
			if err != nil && err != sql.ErrNoRows {
				return nil, err
			}
			out[i].Level = out[i].Sample.Level
		}
	}
	return map[string]any{"items": out, "capped": capped, "scanned": logScanCap}, nil
}
