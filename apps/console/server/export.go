package main

import (
	"bytes"
	"database/sql"
	"encoding/csv"
	"fmt"
	"strconv"
	"strings"

	klar "github.com/davidtoska/elm-klar/klar-go"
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

// csvExport runs the list (its Columns are the export's own) with the request's filters and sort
// and answers it as a CSV file, cut at exportLimit rows. n is the number of rows written.
func (c *Ctx) csvExport(l *listSpec, name string, header []string, row func(*sql.Rows) ([]string, error)) (klar.File, int, error) {
	if l.err != nil {
		return klar.File{}, 0, l.err
	}
	var buf bytes.Buffer
	buf.Write([]byte{0xEF, 0xBB, 0xBF}) // UTF-8 byte order mark
	out := csv.NewWriter(&buf)
	_ = out.Write(header)
	total, err := c.All(&l.List, exportLimit, func(rows *sql.Rows) error {
		r, err := row(rows)
		if err != nil {
			return err
		}
		return out.Write(r)
	})
	if err != nil {
		return klar.File{}, 0, err
	}
	if total > exportLimit {
		_ = out.Write([]string{c.Say("Cut at 100000 rows.", "Avkortet ved 100000 rader.")})
	}
	out.Flush()
	return klar.File{Name: "console-" + name + "-" + c.Now().UTC().Format("2006-01-02") + ".csv", Type: "text/csv; charset=utf-8", Body: buf.Bytes()},
		min(total, exportLimit), out.Error()
}

// exportTenants: GET /api/tenants/export.csv (tenant.read). The same filters and sort as the
// list, no paging, audited.
func exportTenants(c *Ctx) (any, error) {
	l := tenantList(c)
	l.Columns = `t.id,t.slug,t.name,t.status,t.plan_key,t.country,t.seats,t.mrr_nok_minor,t.tags,t.created_at`
	file, n, err := c.csvExport(l, "tenants", []string{"id", "slug", c.Say("name", "navn"), "status", c.Say("plan", "plan"), c.Say("country", "land"),
		c.Say("seats", "plasser"), "mrr", c.Say("currency", "valuta"), c.Say("tags", "merker"), c.Say("created", "opprettet")}, func(rows *sql.Rows) ([]string, error) {
		var id, mrr int64
		var seats int
		var slug, name, status, plan, country, tags, created string
		if err := rows.Scan(&id, &slug, &name, &status, &plan, &country, &seats, &mrr, &tags, &created); err != nil {
			return nil, err
		}
		return []string{strconv.FormatInt(id, 10), guardCell(slug), guardCell(name), status, plan, country,
			strconv.Itoa(seats), minorText(mrr), "NOK", guardCell(strings.Join(tagList(tags), " ")), created[:min(10, len(created))]}, nil
	})
	if err != nil {
		return nil, err
	}
	return file, c.audit("export.csv", "tenant", 0, c.User.Name+" exported tenants", map[string]any{"rows": n, "query": c.R.URL.RawQuery})
}
