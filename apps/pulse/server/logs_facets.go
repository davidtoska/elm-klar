package main

import (
	"strconv"
)

// GET /logs/facets (slice X6): the commonest values of service, level, host and status under the list's own
// parameters. Service and level come from log_rollup when it can answer, as the histogram's do; host and
// status are always counted over the lines, at most the newest logScanCap of them.

const facetTop = 8

type facetValue struct {
	Value string `json:"value"`
	Label string `json:"label"`
	Count int64  `json:"count"`
}

type facetOut struct {
	Field  string       `json:"field"`
	Values []facetValue `json:"values"`
	// More is how many values are left out; Capped says the counts are of the newest lines only.
	More   int    `json:"more"`
	Capped bool   `json:"capped"`
	Source string `json:"source"`
}

// facetFields are the fields in the order the pane shows them. The filter bar knows the same names.
var facetFields = []struct{ field, column, join, value, label string }{
	{"level", "l.level", "", "g.v", "g.v"},
	{"service", "l.service_id", " JOIN services s ON s.id=g.v", "s.key", "s.name"},
	{"host", "l.host_id", " JOIN hosts h ON h.id=g.v", "h.name", "h.name"},
	{"status", "l.status", "", "g.v", "g.v"},
}

func (s *Server) logFacets(c *Ctx) (any, error) {
	l := &filter{}
	r, err := c.readLogRequest(l)
	if err != nil {
		return nil, err
	}
	rollup := r.rollupOK && c.Param("rule") == "" && r.since%300_000 == 0 && r.until%300_000 == 0
	out := []facetOut{}
	for _, f := range facetFields {
		facet := facetOut{Field: f.field, Values: []facetValue{}, Source: "scan"}
		var grouped string
		var args []any
		if rollup && (f.field == "service" || f.field == "level") {
			facet.Source = "rollup"
			grouped = `SELECT ` + f.column + ` v,SUM(l.n) n FROM log_rollup l WHERE l.bucket>=? AND l.bucket<?`
			args = append(args, r.since/1000, r.until/1000)
			for _, cond := range r.conds {
				grouped += " AND " + cond
			}
			args = append(args, r.args...)
		} else {
			lines := *r
			if !lines.empty() && lines.hi-lines.lo+1 > logScanCap {
				lines.lo = lines.hi - logScanCap + 1
				facet.Capped = true
			}
			facet.Capped = facet.Capped || r.capped
			cond, cargs := lines.where()
			grouped = `SELECT ` + f.column + ` v,COUNT(*) n FROM logs l WHERE ` + cond
			args = cargs
		}
		rows, err := c.DB.Query(`SELECT `+f.value+`,`+f.label+`,g.n FROM (`+grouped+` AND `+f.column+` IS NOT NULL GROUP BY 1) g`+f.join+` ORDER BY g.n DESC,1`, args...)
		if err != nil {
			return nil, err
		}
		for rows.Next() {
			var v facetValue
			if err = rows.Scan(&v.Value, &v.Label, &v.Count); err != nil {
				rows.Close()
				return nil, err
			}
			if len(facet.Values) == facetTop {
				facet.More++
				continue
			}
			if f.field == "level" {
				n, _ := strconv.Atoi(v.Value)
				v.Value, v.Label = logLevelNames[n], logLevelNames[n]
			}
			facet.Values = append(facet.Values, v)
		}
		rows.Close()
		if err = rows.Err(); err != nil {
			return nil, err
		}
		out = append(out, facet)
	}
	return map[string]any{"facets": out, "scanned": logScanCap}, nil
}
