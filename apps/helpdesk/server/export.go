package main

import (
	"bytes"
	"database/sql"
	stdcsv "encoding/csv"
	klar "github.com/davidtoska/elm-klar/klar-go"
	"strconv"
	"strings"
)

// csvCell guards a cell against spreadsheet formulas (COMMON 1.18): a cell that starts
// with =, +, - or @, or a tab or carriage return, gets a leading apostrophe.
func csvCell(v string) string {
	if strings.HasPrefix(v, "\t") || strings.HasPrefix(v, "\r") || strings.ContainsRune("=+-@", firstRune(v)) {
		return "'" + v
	}
	return v
}

func firstRune(v string) rune {
	for _, r := range v {
		return r
	}
	return 0
}

// exportLimit is the most rows one CSV holds; the file says so when the list was longer.
const exportLimit = 50000

// exportTickets is GET /tickets/export.csv: the rows of the list's filters and sort, with
// no paging, through the same builder and the same visibility as the list.
func exportTickets(c *Ctx) (any, error) {
	l := &klar.List{Columns: strings.TrimPrefix(ticketColumns, "SELECT "), From: strings.TrimPrefix(ticketFrom, " FROM "), Sorts: ticketSorts, Sort: "created", Desc: true, Key: "t.id"}
	if err := c.ticketFilter(l); err != nil {
		return nil, err
	}
	l.Where(c.visibleTickets())
	var tickets []Ticket
	if _, err := c.All(l, exportLimit, func(rows *sql.Rows) error {
		t, err := scanTicket(rows)
		tickets = append(tickets, t)
		return err
	}); err != nil {
		return nil, err
	}
	var err error
	if err = loadTags(c.DB, tickets); err != nil {
		return nil, err
	}
	env, err := loadSlaEnv(c.DB)
	if err != nil {
		return nil, err
	}
	var out bytes.Buffer
	w := stdcsv.NewWriter(&out)
	_ = w.Write([]string{"id", "subject", "status", "priority", "type", "sla", "awaiting", "queue", "assignee", "customer", "organisation", "channel", "reason", "tags", "created", "updated"})
	for i := range tickets {
		t := &tickets[i]
		env.fill(t, c.Now())
		assignee := ""
		if t.Assignee != nil {
			assignee = *t.Assignee
		}
		tags := make([]string, len(t.Tags))
		for j, g := range t.Tags {
			tags[j] = g.Name
		}
		cells := []string{strconv.FormatInt(t.ID, 10), t.Subject, t.Status, t.Priority, t.Type, t.Sla.State, t.Awaiting, t.Queue, assignee, t.Customer, t.Org,
			t.Channel, t.Topic, strings.Join(tags, "; "), string(t.CreatedAt), string(t.UpdatedAt)}
		for j := range cells {
			cells[j] = csvCell(cells[j])
		}
		_ = w.Write(cells)
	}
	w.Flush()
	return klar.File{Name: "tickets.csv", Type: "text/csv; charset=utf-8", Body: out.Bytes()}, w.Error()
}
