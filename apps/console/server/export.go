package main

import (
	"encoding/csv"
	"fmt"
	"strconv"
	"strings"
)

// exportLimit is the most rows one CSV export writes (COMMON 1.18).
const exportLimit = 100000

// guardCell keeps a spreadsheet from reading a cell as a formula.
func guardCell(s string) string {
	if s != "" && strings.ContainsAny(s[:1], "=+-@\t") {
		return "'" + s
	}
	return s
}

// minorText writes minor units as a plain decimal with a dot: 123456 -> "1234.56".
func minorText(minor int64) string {
	sign := ""
	if minor < 0 {
		sign, minor = "-", -minor
	}
	return fmt.Sprintf("%s%d.%02d", sign, minor/100, minor%100)
}

// exportTenants: GET /api/tenants/export.csv (tenant.read). The same filters and sort as the
// list, no paging, streamed row by row, audited.
func exportTenants(c *Ctx) (any, error) {
	l := tenantList(c)
	order := c.order(l)
	if err := l.errs.err(); err != nil {
		return nil, err
	}
	rows, err := c.db.Query(`SELECT t.id,t.slug,t.name,t.status,t.plan_key,t.country,t.seats,t.mrr_nok_minor,t.tags,t.created_at FROM `+
		l.from+l.clause()+order+" LIMIT "+strconv.Itoa(exportLimit+1), l.args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	h := c.w.Header()
	h.Set("Content-Type", "text/csv; charset=utf-8")
	h.Set("Content-Disposition", `attachment; filename="console-tenants-`+c.now().UTC().Format("2006-01-02")+`.csv"`)
	c.streamed = true
	_, _ = c.w.Write([]byte{0xEF, 0xBB, 0xBF}) // UTF-8 byte order mark
	out := csv.NewWriter(c.w)
	_ = out.Write([]string{"id", "slug", c.say("name", "navn"), "status", c.say("plan", "plan"), c.say("country", "land"),
		c.say("seats", "plasser"), "mrr", c.say("currency", "valuta"), c.say("tags", "merker"), c.say("created", "opprettet")})
	n := 0
	for rows.Next() {
		var id, mrr int64
		var seats int
		var slug, name, status, plan, country, tags, created string
		if err := rows.Scan(&id, &slug, &name, &status, &plan, &country, &seats, &mrr, &tags, &created); err != nil {
			return nil, err
		}
		n++
		if n > exportLimit {
			_ = out.Write([]string{c.say("Cut at 100000 rows.", "Avkortet ved 100000 rader.")})
			break
		}
		_ = out.Write([]string{strconv.FormatInt(id, 10), guardCell(slug), guardCell(name), status, plan, country,
			strconv.Itoa(seats), minorText(mrr), "NOK", guardCell(strings.Join(tagList(tags), " ")), created[:min(10, len(created))]})
	}
	out.Flush()
	if err := rows.Err(); err != nil {
		return nil, err
	}
	_ = rows.Close() // the cursor closes before the audit row is written
	_ = c.audit("export.csv", "tenant", 0, c.user.Name+" exported tenants", map[string]any{"rows": min(n, exportLimit), "query": c.r.URL.RawQuery})
	return nil, nil
}
