package main

import (
	"database/sql"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// Period is one accounting month and its close state.
type Period struct {
	ID          int64  `json:"id"`
	Label       string `json:"label"`
	Start       string `json:"start"`
	End         string `json:"end"`
	Status      string `json:"status"`
	RequestedBy string `json:"requestedBy"`
	RequestedAt string `json:"requestedAt"`
	ClosedBy    string `json:"closedBy"`
	ClosedAt    string `json:"closedAt"`
	Note        string `json:"note"`
	Entries     int    `json:"entries"`
	Drafts      int    `json:"drafts"`
	Reopened    int    `json:"reopenedCount"`
	CloseDue    string `json:"closeDue"`
	Next        bool   `json:"next"` // open, and every earlier period is closed: the one to close now
}

const periodColumns = `p.id,p.label,p.start_date,p.end_date,p.status,COALESCE(r.name,''),COALESCE(p.requested_at,''),COALESCE(k.name,''),COALESCE(p.closed_at,''),p.note,
 (SELECT COUNT(*) FROM journal_entries e WHERE e.period_id=p.id),
 (SELECT COUNT(*) FROM invoices i WHERE i.status='draft' AND i.issue_date>=p.start_date AND i.issue_date<=p.end_date),p.reopened_count,
 p.status='open' AND NOT EXISTS(SELECT 1 FROM periods b WHERE b.label<p.label AND b.status<>'closed')`
const periodFrom = `periods p LEFT JOIN users r ON r.id=p.requested_by LEFT JOIN users k ON k.id=p.closed_by`

func scanPeriod(r interface{ Scan(...any) error }) (*Period, error) {
	var p Period
	err := r.Scan(&p.ID, &p.Label, &p.Start, &p.End, &p.Status, &p.RequestedBy, &p.RequestedAt, &p.ClosedBy, &p.ClosedAt, &p.Note, &p.Entries, &p.Drafts, &p.Reopened, &p.Next)
	p.CloseDue = closeDue(p.End)
	return &p, err
}

// closeDue is the 15th of the month after the period: a close later than that shows Overdue.
func closeDue(end string) string {
	if len(end) < 10 {
		return ""
	}
	return parseDay(end).AddDate(0, 0, 15).Format(dayFormat)
}

func listPeriods(c *Ctx) (any, error) {
	l := &klar.List{Columns: periodColumns, From: periodFrom,
		Sorts: map[string]string{"label": "p.label", "status": "p.status"}, Sort: "label", Desc: true, Key: "p.id"}
	if c.oneOf("status", "open", "closing", "closed") {
		l.Where("p.status = ?", c.str("status"))
	}
	if v := c.str("year"); len(v) == 4 {
		l.Where("substr(p.label,1,4) = ?", v)
	}
	return c.paged(l, func(r *sql.Rows) (any, error) { return scanPeriod(r) })
}

func loadPeriod(db DB, id int64) (*Period, error) {
	p, err := scanPeriod(db.QueryRow(`SELECT `+periodColumns+` FROM `+periodFrom+` WHERE p.id=?`, id))
	if err == sql.ErrNoRows {
		return nil, fail(404, "notFound", "That period does not exist.")
	}
	return p, err
}
