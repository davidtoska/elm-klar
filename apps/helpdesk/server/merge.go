package main

import (
	"database/sql"
	"errors"
	"strconv"
)

// Merge (S31, F5): the source ticket's messages move to the target, the source is closed
// with merged_into_id set and refuses every later write. A duplicate hint on the ticket
// answer starts it.

// duplicateWindowMinutes is how close in time two tickets of one customer and topic are
// to be called possible duplicates.
const duplicateWindowMinutes = 120

// Duplicate is the hint on a ticket: another active ticket of the same customer and
// contact reason, created within two hours.
type Duplicate struct {
	ID      int64  `json:"id"`
	Subject string `json:"subject"`
	// Minutes is how far apart the two were created; Earlier is true when the other
	// ticket is the older one.
	Minutes int  `json:"minutes"`
	Earlier bool `json:"earlier"`
}

// mergedInto reads merged_into_id of a ticket (nil when it is not merged).
func mergedInto(db DB, id int64) *int64 {
	var v sql.NullInt64
	if err := db.QueryRow(`SELECT merged_into_id FROM tickets WHERE id=?`, id).Scan(&v); err != nil || !v.Valid {
		return nil
	}
	return &v.Int64
}

// refuseMerged is the 409 of a write on a merged ticket; it names the target.
func (c *Ctx) refuseMerged(target int64) error {
	p := c.Fail(409, "merged", "This ticket was merged into #"+strconv.FormatInt(target, 10)+" and cannot be changed.",
		"Saken er slått sammen med #"+strconv.FormatInt(target, 10)+" og kan ikke endres.")
	p.Fields["mergedInto"] = strconv.FormatInt(target, 10)
	return p
}

// writable is ticket for a write: a merged ticket is refused with 409 merged.
func (c *Ctx) writable(id int64) (Ticket, error) {
	t, err := c.ticket(id)
	if err != nil {
		return t, err
	}
	if t.MergedIntoID != nil {
		return t, c.refuseMerged(*t.MergedIntoID)
	}
	return t, nil
}

// refuseClosed is the 409 of a change on a closed ticket: it takes none until a team lead
// opens it again.
func (c *Ctx) refuseClosed() error {
	return c.Fail(409, "ticketClosed", "The ticket is closed and cannot be changed. A team lead can reopen it.", "Saken er lukket og kan ikke endres. En teamleder kan gjenåpne den.")
}

// changeable is writable for a change that a closed ticket does not take.
func (c *Ctx) changeable(id int64) (Ticket, error) {
	t, err := c.writable(id)
	if err == nil && t.Status == "closed" {
		return t, c.refuseClosed()
	}
	return t, err
}

// possibleDuplicate finds the closest other active ticket of the same customer and topic.
func (c *Ctx) possibleDuplicate(t Ticket) (*Duplicate, error) {
	if t.TopicID == nil || !activeStatuses[t.Status] || t.MergedIntoID != nil {
		return nil, nil
	}
	var d Duplicate
	var created string
	err := c.DB.QueryRow(`SELECT t.id,t.subject,t.created_at FROM tickets t WHERE t.customer_id=? AND t.topic_id=? AND t.id<>?
	 AND t.status IN ('new','open','pending') AND t.merged_into_id IS NULL AND `+c.visibleTickets()+`
	 AND ABS(julianday(t.created_at)-julianday(?))*1440 <= ? ORDER BY ABS(julianday(t.created_at)-julianday(?)) LIMIT 1`,
		t.CustomerID, *t.TopicID, t.ID, string(t.CreatedAt), duplicateWindowMinutes, string(t.CreatedAt)).Scan(&d.ID, &d.Subject, &created)
	if errors.Is(err, sql.ErrNoRows) {
		return nil, nil
	}
	if err != nil {
		return nil, err
	}
	diff := millis(string(t.CreatedAt)) - millis(created)
	d.Earlier = diff >= 0
	if diff < 0 {
		diff = -diff
	}
	d.Minutes = int(diff / 60000)
	return &d, nil
}

type mergeInput struct {
	TargetID                 int64 `json:"targetId"`
	ConfirmDifferentCustomer bool  `json:"confirmDifferentCustomer"`
}

// mergeTickets is POST /tickets/{id}/merge: the ticket in the path is the source.
func mergeTickets(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in mergeInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	if in.TargetID <= 0 {
		return nil, c.Invalid("targetId", "Choose the ticket to merge into.", "Velg saken å slå sammen med.")
	}
	src, err := c.ticket(id)
	if err != nil {
		return nil, err
	}
	if src.MergedIntoID != nil {
		return nil, c.refuseMerged(*src.MergedIntoID)
	}
	if in.TargetID == id {
		return nil, c.Fail(409, "sameTicket", "A ticket cannot be merged into itself.", "En sak kan ikke slås sammen med seg selv.")
	}
	dst, err := c.ticket(in.TargetID)
	if err != nil {
		return nil, err
	}
	if err = c.requireMember(src.QueueID); err != nil {
		return nil, err
	}
	if err = c.requireMember(dst.QueueID); err != nil {
		return nil, err
	}
	if dst.Status == "closed" || dst.MergedIntoID != nil {
		return nil, c.Fail(409, "targetClosed", "The target ticket is closed or merged. Choose an open ticket.", "Målsaken er lukket eller sammenslått. Velg en åpen sak.")
	}
	if src.CustomerID != dst.CustomerID && !in.ConfirmDifferentCustomer {
		return nil, c.Fail(409, "differentCustomer", "The tickets belong to different customers. Confirm to merge anyway.", "Sakene tilhører ulike kunder. Bekreft for å slå dem sammen likevel.")
	}
	now := stamp(c.Now())
	// A customer's message without its own channel shows its ticket's: write it down before the
	// message belongs to another ticket.
	if _, err = c.DB.Exec(`UPDATE messages SET via=? WHERE ticket_id=? AND via='' AND author_kind='customer'`, src.Channel, id); err != nil {
		return nil, err
	}
	sid, tid := strconv.FormatInt(id, 10), strconv.FormatInt(dst.ID, 10)
	if _, err = c.DB.Exec(`UPDATE messages SET original_ticket_id=COALESCE(original_ticket_id,ticket_id),ticket_id=? WHERE ticket_id=?`, dst.ID, id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE attachments SET ticket_id=? WHERE ticket_id=? AND message_id IS NOT NULL`, dst.ID, id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`DELETE FROM attachments WHERE ticket_id=? AND message_id IS NULL`, id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`INSERT OR IGNORE INTO ticket_tags(ticket_id,tag_id) SELECT ?,tag_id FROM ticket_tags WHERE ticket_id=?`, dst.ID, id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`INSERT OR IGNORE INTO ticket_followers(ticket_id,user_id) SELECT ?,user_id FROM ticket_followers WHERE ticket_id=?`, dst.ID, id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`DELETE FROM drafts WHERE ticket_id=?`, id); err != nil {
		return nil, err
	}
	for _, m := range []struct {
		ticket int64
		en     string
	}{
		{id, "This ticket was merged into #" + tid + " by " + c.User.Name + "."},
		{dst.ID, "Ticket #" + sid + " was merged into this ticket by " + c.User.Name + "."},
	} {
		if _, err = c.DB.Exec(`INSERT INTO messages(ticket_id,author_kind,author_id,author_name,internal,body,created_at,via) VALUES(?,?,?,?,?,?,?,?)`,
			m.ticket, "system", nil, "System", 1, m.en, now, "automation"); err != nil {
			return nil, err
		}
	}
	if _, err = c.DB.Exec(`UPDATE tickets SET merged_into_id=?,updated_at=?,version=version+1 WHERE id=?`, dst.ID, now, id); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE tickets SET updated_at=?,version=version+1 WHERE id=?`, now, dst.ID); err != nil {
		return nil, err
	}
	env, err := loadSlaEnv(c.DB)
	if err != nil {
		return nil, err
	}
	c.cause = "merge"
	if err = applySLA(c.DB, env, id, c.Now(), slaChange{move: true, status: "closed", who: userActor(c.User), cause: "merge"}); err != nil {
		return nil, err
	}
	if _, err = c.DB.Exec(`UPDATE tickets SET closed_at=? WHERE id=?`, now, id); err != nil {
		return nil, err
	}
	if err = c.event(id, "merged", "", tid); err != nil {
		return nil, err
	}
	if err = c.event(dst.ID, "merged", sid, ""); err != nil {
		return nil, err
	}
	if err = c.Audit("ticket.merge", "ticket", id, "Merged #"+sid+" into #"+tid, nil); err != nil {
		return nil, err
	}
	return getDetail(c, dst.ID)
}
