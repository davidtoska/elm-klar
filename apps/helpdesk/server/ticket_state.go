package main

import (
	"database/sql"
	"errors"
	"time"

	klar "github.com/davidtoska/elm-klar/klar-go"
)

// The ticket state machine (plan section 3). new -> open | pending | solved; open <->
// pending; open | pending -> solved; solved -> open (a reopen) or closed. Nothing moves back
// to new. Deviation, stated in SPEC.md: a lead may still reopen a closed ticket and an agent
// may close a solved one until the automation "Solved 4 days: close" exists (slice S22).

// hasPublicAgentMessage says whether the desk has already written to the customer.
func hasPublicAgentMessage(db DB, id int64) bool {
	return exists(db, `SELECT COUNT(*) FROM messages WHERE ticket_id=? AND author_kind='agent' AND internal=0`, id)
}

// checkMove validates a status move against the machine and returns the waiting_on that
// goes with the new status. pendingReply says a public agent message exists or comes in
// the same request; assignee is the assignee the ticket will have.
func (c *Ctx) checkMove(cur Ticket, to, waitingOn string, pendingReply bool, assignee, topic *int64) (string, error) {
	status := func(en, nb string) error { return c.Invalid("status", en, nb) }
	if to != cur.Status {
		switch {
		case to == "new":
			return "", status("A ticket cannot go back to new.", "En sak kan ikke bli ny igjen.")
		case cur.Status == "solved" && to == "pending":
			return "", status("A solved ticket can only be reopened or closed.", "En løst sak kan bare gjenåpnes eller lukkes.")
		case cur.Status == "closed" && to != "open":
			return "", status("A closed ticket can only be reopened by a team lead.", "En lukket sak kan bare gjenåpnes av en teamleder.")
		}
	}
	if to == "solved" && assignee == nil {
		return "", c.Invalid("assigneeId", "A solved ticket needs an assignee.", "En løst sak trenger en ansvarlig.")
	}
	// From S11 a ticket needs a contact reason to be solved (the inbox opens the picker).
	if to == "solved" && cur.Status != "solved" && topic == nil {
		return "", c.Invalid("topic", "Choose a contact reason before solving.", "Velg en kontaktårsak før du løser saken.")
	}
	if to == "solved" && cur.Status != "solved" && !c.solveAnyway && c.problemUnsolved(cur) {
		p := c.Fail(409, "problemUnsolved", "The problem this incident belongs to is not solved yet. Send again to solve the incident anyway.",
			"Problemet denne hendelsen hører til er ikke løst ennå. Send på nytt for å løse hendelsen likevel.")
		p.Fields["solveAnyway"] = "required"
		return "", p
	}
	if to != "pending" {
		if waitingOn != "" {
			return "", c.Invalid("waitingOn", "Only a pending ticket waits on someone.", "Bare en ventende sak venter på noen.")
		}
		return "", nil
	}
	if waitingOn == "" && to == cur.Status {
		waitingOn = cur.WaitingOn // a change that leaves the ticket pending keeps whom it waits on
	}
	if waitingOn == "" {
		return "", c.Invalid("waitingOn", "Choose customer or vendor.", "Velg customer eller vendor.")
	}
	if waitingOn == "customer" && !pendingReply {
		msg := c.Say("Reply to the customer before waiting on them.", "Svar kunden før du venter på dem.")
		p := c.Fail(422, "replyFirst", "Some fields need attention.", "Noen felt må rettes.")
		p.Fields["status"] = msg
		return "", p
	}
	return waitingOn, nil
}

// customerMessage records a message from the customer: it restarts the next-response
// clock, and a pending or solved ticket is open again (a solved one counts a reopen). A
// closed ticket starts a follow-up ticket (S32).
func customerMessage(db DB, now time.Time, id int64, body string) error {
	_, err := customerMessageTo(db, now, id, body)
	return err
}

// customerMessageTo is customerMessage that answers the ticket the message landed on: a
// message on a merged ticket goes to the ticket it was merged into, and a message on a
// closed ticket starts a follow-up ticket (S32).
func customerMessageTo(db DB, now time.Time, id int64, body string) (int64, error) {
	t, err := getTicket(db, id, now)
	if err != nil {
		return 0, err
	}
	for hops := 0; t.MergedIntoID != nil && hops < 10; hops++ {
		if t, err = getTicket(db, *t.MergedIntoID, now); err != nil {
			return 0, err
		}
	}
	id = t.ID
	if t.Status == "closed" {
		return followUp(db, now, t, body)
	}
	return id, customerMessageOpen(db, now, t, body)
}

// reopening is what a customer's message changes on a ticket that is not closed.
func reopening(t Ticket) []klar.Change {
	if t.Status != "pending" && t.Status != "solved" {
		return nil
	}
	return changesOf([][3]string{{"status", t.Status, "open"}, {"waitingOn", t.WaitingOn, ""}})
}

// customerMessageOpen is the message on a ticket that is not closed.
func customerMessageOpen(db DB, now time.Time, t Ticket, body string) error {
	id := t.ID
	var err error
	n := stamp(now)
	var author, name any
	if err = db.QueryRow(`SELECT id,name FROM customers WHERE id=?`, t.CustomerID).Scan(&author, &name); err != nil {
		return err
	}
	if _, err = db.Exec(`INSERT INTO messages(ticket_id,author_kind,author_id,author_name,internal,body,created_at) VALUES(?,?,?,?,?,?,?)`, id, "customer", author, name, 0, body, n); err != nil {
		return err
	}
	if _, err = db.Exec(`UPDATE tickets SET last_customer_message_at=?,snoozed_until='',updated_at=?,version=version+1 WHERE id=?`, n, n, id); err != nil {
		return err
	}
	env, err := loadSlaEnv(db)
	if err != nil {
		return err
	}
	ch := slaChange{who: actor{name: t.Customer}}
	if t.Status == "pending" || t.Status == "solved" {
		ch = slaChange{move: true, status: "open", who: actor{name: t.Customer}}
	}
	if err = applySLA(db, env, id, now, ch); err != nil {
		return err
	}
	if err = notifyTicket(db, now, id, 0, "customerReply", t.Customer); err != nil {
		return err
	}
	return runTriggers(db, now, "message.customer", id, lastMessageID(db, id))
}

// backfillDerived fills what SQL cannot compute for rows made before the state columns
// existed (and for the seed): Oslo day buckets, message times, the pause of a pending
// ticket and the clocks. It touches only rows whose column is empty, so a second run
// changes nothing.
func backfillDerived(db DB, now time.Time) error {
	type row struct {
		id                                 int64
		created, updated, status, resolved string
	}
	// A solved ticket was asked for a rating when it was solved, and rated no earlier.
	if _, err := db.Exec(`UPDATE tickets SET csat_requested_at=resolved_at WHERE csat_requested_at='' AND resolved_at IS NOT NULL`); err != nil {
		return err
	}
	if _, err := db.Exec(`UPDATE tickets SET csat_at=COALESCE(resolved_at,updated_at) WHERE csat_at='' AND csat IS NOT NULL`); err != nil {
		return err
	}
	var todo []row
	rows, err := db.Query(`SELECT id,created_at,updated_at,status,COALESCE(resolved_at,'') FROM tickets WHERE created_day=''`)
	if err != nil {
		return err
	}
	for rows.Next() {
		var r row
		if err = rows.Scan(&r.id, &r.created, &r.updated, &r.status, &r.resolved); err != nil {
			rows.Close()
			return err
		}
		todo = append(todo, r)
	}
	if err = rows.Err(); err != nil {
		rows.Close()
		return err
	}
	rows.Close()
	if len(todo) == 0 {
		return nil
	}
	type last struct{ cust, agent string }
	times := map[int64]last{}
	mrows, err := db.Query(`SELECT ticket_id,COALESCE(MAX(CASE WHEN author_kind='customer' THEN created_at END),''),
	  COALESCE(MAX(CASE WHEN author_kind='agent' AND internal=0 THEN created_at END),'') FROM messages GROUP BY ticket_id`)
	if err != nil {
		return err
	}
	for mrows.Next() {
		var id int64
		var l last
		if err = mrows.Scan(&id, &l.cust, &l.agent); err != nil {
			mrows.Close()
			return err
		}
		times[id] = l
	}
	if err = mrows.Err(); err != nil {
		mrows.Close()
		return err
	}
	mrows.Close()
	env, err := loadSlaEnv(db)
	if err != nil {
		return err
	}
	preparer, ok := db.(interface {
		Prepare(string) (*sql.Stmt, error)
	})
	if !ok {
		return errors.New("backfillDerived needs a database that prepares statements")
	}
	upd, err := preparer.Prepare(`UPDATE tickets SET created_day=?,created_hour=?,created_weekday=?,resolved_day=?,status_since=?,waiting_on=?,sla_paused_at=?,
	  last_customer_message_at=?,last_agent_message_at=?,closed_at=? WHERE id=?`)
	if err != nil {
		return err
	}
	defer upd.Close()
	for _, r := range todo {
		day, hour, wd := deriveDays(parseStamp(r.created))
		resolvedDay := ""
		if r.resolved != "" {
			resolvedDay, _, _ = deriveDays(parseStamp(r.resolved))
		}
		waiting, pausedAt, closedAt := "", "", ""
		if r.status == "pending" {
			waiting, pausedAt = "customer", r.updated
		}
		if r.status == "closed" {
			closedAt = r.resolved
		}
		l := times[r.id]
		if _, err = upd.Exec(day, hour, wd, resolvedDay, r.updated, waiting, pausedAt, l.cust, l.agent, closedAt, r.id); err != nil {
			return err
		}
		if err = applySLA(db, env, r.id, now, slaChange{replan: true, quiet: true}); err != nil {
			return err
		}
	}
	// Clocks already past due in old data are stamped silently: the scheduler writes its
	// audit rows only for what passes its due time while the desk runs.
	n := stamp(now)
	for _, q := range []string{
		`UPDATE tickets SET first_response_breached_at=first_response_due WHERE status IN ('new','open','pending') AND first_responded_at IS NULL AND first_response_due<=? AND first_response_breached_at=''`,
		`UPDATE tickets SET resolution_breached_at=resolution_due WHERE status IN ('new','open','pending') AND NOT (status='pending' AND waiting_on='customer') AND resolution_due<=? AND resolution_breached_at=''`,
		`UPDATE tickets SET at_risk_seen_due=next_due_at WHERE status IN ('new','open','pending') AND at_risk_at<=? AND at_risk_seen_due=''`,
	} {
		if _, err = db.Exec(q, n); err != nil {
			return err
		}
	}
	return nil
}
