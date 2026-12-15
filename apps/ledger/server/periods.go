package main

import (
	"database/sql"
	"strings"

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
}

const periodColumns = `p.id,p.label,p.start_date,p.end_date,p.status,COALESCE(r.name,''),COALESCE(p.requested_at,''),COALESCE(k.name,''),COALESCE(p.closed_at,''),p.note,
 (SELECT COUNT(*) FROM journal_entries e WHERE e.period_id=p.id),
 (SELECT COUNT(*) FROM invoices i WHERE i.status='draft' AND i.issue_date>=p.start_date AND i.issue_date<=p.end_date)`
const periodFrom = `periods p LEFT JOIN users r ON r.id=p.requested_by LEFT JOIN users k ON k.id=p.closed_by`

func scanPeriod(r interface{ Scan(...any) error }) (*Period, error) {
	var p Period
	err := r.Scan(&p.ID, &p.Label, &p.Start, &p.End, &p.Status, &p.RequestedBy, &p.RequestedAt, &p.ClosedBy, &p.ClosedAt, &p.Note, &p.Entries, &p.Drafts)
	return &p, err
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

func requestClose(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in struct {
		Note string `json:"note"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	p, err := loadPeriod(c.db, id)
	if err != nil {
		return nil, err
	}
	if p.Status != "open" {
		return nil, fail(409, "notOpen", "Only an open period can be sent for close approval.")
	}
	var earlier int
	if err := c.db.QueryRow(`SELECT COUNT(*) FROM periods WHERE label<? AND status<>'closed'`, p.Label).Scan(&earlier); err != nil {
		return nil, err
	}
	if earlier > 0 {
		return nil, fail(409, "earlierOpen", "Close the earlier periods first.")
	}
	if p.Drafts > 0 {
		return nil, fail(409, "draftsOpen", "Issue or delete the draft invoices dated in this period first.")
	}
	if _, err := c.db.Exec(`UPDATE periods SET status='closing',requested_by=?,requested_at=?,note=? WHERE id=?`, c.user.ID, c.stamp(), strings.TrimSpace(in.Note), id); err != nil {
		return nil, err
	}
	if err := c.audit("period.request-close", "period", id, p.Label); err != nil {
		return nil, err
	}
	return loadPeriod(c.db, id)
}

func approveClose(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	p, err := loadPeriod(c.db, id)
	if err != nil {
		return nil, err
	}
	if p.Status != "closing" {
		return nil, fail(409, "notClosing", "This period has no close request to approve.")
	}
	var requester int64
	if err := c.db.QueryRow(`SELECT requested_by FROM periods WHERE id=?`, id).Scan(&requester); err != nil {
		return nil, err
	}
	if requester == c.user.ID {
		return nil, fail(403, "fourEyes", "A close must be approved by someone other than the person who requested it.")
	}
	if _, err := c.db.Exec(`UPDATE periods SET status='closed',closed_by=?,closed_at=? WHERE id=?`, c.user.ID, c.stamp(), id); err != nil {
		return nil, err
	}
	if err := c.audit("period.close", "period", id, p.Label); err != nil {
		return nil, err
	}
	return loadPeriod(c.db, id)
}

func rejectClose(c *Ctx) (any, error) {
	id, err := c.id()
	if err != nil {
		return nil, err
	}
	var in struct {
		Reason string `json:"reason"`
	}
	if err := c.decode(&in); err != nil {
		return nil, err
	}
	p, err := loadPeriod(c.db, id)
	if err != nil {
		return nil, err
	}
	if p.Status != "closing" {
		return nil, fail(409, "notClosing", "This period has no close request to reject.")
	}
	in.Reason = strings.TrimSpace(in.Reason)
	if in.Reason == "" {
		return nil, fieldErrors{"reason": "Give a reason so the accountant knows what to fix."}.err()
	}
	if _, err := c.db.Exec(`UPDATE periods SET status='open',requested_by=NULL,requested_at=NULL,note=? WHERE id=?`, "Rejected: "+in.Reason, id); err != nil {
		return nil, err
	}
	if err := c.audit("period.reject-close", "period", id, p.Label+": "+in.Reason); err != nil {
		return nil, err
	}
	return loadPeriod(c.db, id)
}
