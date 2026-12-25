package main

import (
	"fmt"
	"time"
)

// newTicketRow is what makes a ticket: the handler for a ticket made by staff, the demo
// route and the ticker (a customer writes in) all go through insertTicket, so the SLA
// plan, the history and the first message are the same everywhere.
type newTicketRow struct {
	subject, priority, channel, body string
	queue, customer                  int64
	assignee                         *int64 // nil: unassigned
	tags                             []int64
	answered                         bool  // a phone or chat ticket made by staff: first response met
	who                              actor // the history's actor; the zero value is the customer's name
	cause                            string
}

// insertTicket writes the ticket, its SLA plan, its history rows and its first message
// (from the customer) in the caller's transaction, and answers the new id.
func insertTicket(db DB, now time.Time, t newTicketRow) (int64, error) {
	env, err := loadSlaEnv(db)
	if err != nil {
		return 0, err
	}
	var cname string
	var orgID int64
	if err = db.QueryRow(`SELECT name,org_id FROM customers WHERE id=?`, t.customer).Scan(&cname, &orgID); err != nil {
		return 0, err
	}
	n := stamp(now)
	var answered any
	if t.answered {
		answered = n
	}
	who := t.who
	if who == (actor{}) {
		who = actor{name: cname}
	}
	day, hour, weekday := deriveDays(now)
	res, err := db.Exec(`INSERT INTO tickets(subject,status,priority,queue_id,assignee_id,customer_id,channel,created_at,updated_at,first_response_due,resolution_due,first_responded_at,
	  org_id,status_since,last_customer_message_at,created_day,created_hour,created_weekday) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
		t.subject, "new", t.priority, t.queue, t.assignee, t.customer, t.channel, n, n, n, n, answered, orgID, n, n, day, hour, weekday)
	if err != nil {
		return 0, err
	}
	id, _ := res.LastInsertId()
	if err = applySLA(db, env, id, now, slaChange{replan: true, who: who, cause: t.cause}); err != nil {
		return 0, err
	}
	if err = addEvent(db, id, now, who, "created", "", "new", t.cause); err != nil {
		return 0, err
	}
	if t.assignee != nil {
		if err = addEvent(db, id, now, who, "assignee", "none", idText(t.assignee), t.cause); err != nil {
			return 0, err
		}
	}
	// The tags come before the automations, which may add their own.
	for _, tag := range t.tags {
		res, err := db.Exec(`INSERT OR IGNORE INTO ticket_tags(ticket_id,tag_id) VALUES(?,?)`, id, tag)
		if err != nil {
			return 0, err
		}
		if k, _ := res.RowsAffected(); k == 1 {
			if err = addEvent(db, id, now, who, "tag.add", "", nameOf(db, "tags", tag), t.cause); err != nil {
				return 0, err
			}
		}
	}
	if t.answered {
		if err = addEvent(db, id, now, who, "sla.met", "", "firstResponse", t.cause); err != nil {
			return 0, err
		}
	}
	_, err = db.Exec(`INSERT INTO messages(ticket_id,author_kind,author_id,author_name,internal,body,created_at) VALUES(?,?,?,?,?,?,?)`,
		id, "customer", t.customer, cname, 0, t.body, n)
	if err != nil {
		return id, err
	}
	return id, runTriggers(db, now, "ticket.created", id, lastEventID(db, id))
}

// recordRating stores a customer's rating (the demo route and the ticker share it) and
// tells the assignee about a bad one. The caller writes the audit row.
func recordRating(db DB, now time.Time, id int64, score int, comment string) error {
	if _, err := db.Exec(`UPDATE tickets SET csat=?,csat_comment=?,csat_at=?,updated_at=?,version=version+1 WHERE id=?`, score, comment, stamp(now), stamp(now), id); err != nil {
		return err
	}
	if score <= 2 {
		if err := notifyTicket(db, now, id, 0, "badRating", fmt.Sprint(score)); err != nil {
			return err
		}
	}
	var version int64
	if err := db.QueryRow(`SELECT version FROM tickets WHERE id=?`, id).Scan(&version); err != nil {
		return err
	}
	return runTriggers(db, now, "csat.received", id, version)
}
