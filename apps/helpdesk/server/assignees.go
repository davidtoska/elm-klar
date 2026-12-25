package main

import (
	"database/sql"
	"strconv"
	"time"
)

// Who may have a ticket. One rule for every way a ticket gets an assignee: the ticket page,
// the new ticket form, a bulk change, a macro and an automation (mayTake), and for a ticket
// that moves out of reach of the person who has it (releaseUnfit, returnTickets).

// worksIn says whether a person of this role can work on the tickets of a queue: the role
// changes tickets, and the person is a member or a lead. Of a restricted queue only members
// and administrators know anything, leads included.
func worksIn(role string, member, restricted bool) bool {
	u := &User{Role: role}
	switch {
	case !u.Can("ticket.update"):
		return false
	case restricted:
		return member || role == "admin"
	}
	return member || u.Can("ticket.assignAny")
}

func mayTake(db DB, user, queue int64) bool {
	var role string
	var member, restricted bool
	err := db.QueryRow(`SELECT u.role_name,EXISTS(SELECT 1 FROM queue_members m WHERE m.queue_id=q.id AND m.user_id=u.id),q.restricted=1
	  FROM users u JOIN queues q ON q.id=? WHERE u.id=? AND u.active=1`, queue, user).Scan(&role, &member, &restricted)
	return err == nil && worksIn(role, member, restricted)
}

// maySee says whether a person may know of the ticket: visibleTickets for somebody who is
// not the one asking.
func maySee(db DB, user, ticket int64) bool {
	return exists(db, `SELECT COUNT(*) FROM tickets t JOIN queues q ON q.id=t.queue_id JOIN users u ON u.id=?
	  WHERE t.id=? AND (q.restricted=0 OR u.role_name='admin' OR EXISTS(SELECT 1 FROM queue_members m WHERE m.queue_id=q.id AND m.user_id=u.id))`, user, ticket)
}

// checkAssignee refuses a new assignee who cannot work on the tickets of the queue.
func (c *Ctx) checkAssignee(user *int64, queue int64) error {
	switch {
	case user == nil || mayTake(c.DB, *user, queue):
		return nil
	case !exists(c.DB, `SELECT COUNT(*) FROM users WHERE id=? AND active=1`, *user):
		return c.Invalid("assigneeId", "That agent does not exist or is inactive.", "Den agenten finnes ikke eller er deaktivert.")
	}
	return c.Invalid("assigneeId", "This person cannot take tickets in the queue of this ticket.", "Denne personen kan ikke ta saker i køen til denne saken.")
}

// releaseUnfit unassigns an active ticket whose assignee cannot work in the queue it is in
// now, with an event. It is called after a move to another queue.
func releaseUnfit(db DB, now time.Time, who actor, cause string, ticket int64) error {
	var assignee sql.NullInt64
	var queue int64
	var status string
	if err := db.QueryRow(`SELECT assignee_id,queue_id,status FROM tickets WHERE id=?`, ticket).Scan(&assignee, &queue, &status); err != nil {
		return err
	}
	if !assignee.Valid || !activeStatuses[status] || mayTake(db, assignee.Int64, queue) {
		return nil
	}
	if _, err := db.Exec(`UPDATE tickets SET assignee_id=NULL WHERE id=?`, ticket); err != nil {
		return err
	}
	return addEvent(db, ticket, now, who, "assignee", strconv.FormatInt(assignee.Int64, 10), "none", cause)
}

// returnTickets gives a person's active tickets back to their queues where the person can no
// longer work on them (deactivated, made an observer, or out of the queue), each with an
// event, and tells the leads of the queues. It answers how many tickets were returned.
func returnTickets(c *Ctx, user int64) (int, error) {
	type freed struct {
		id, queue int64
		subject   string
	}
	var name string
	if err := c.DB.QueryRow(`SELECT name FROM users WHERE id=?`, user).Scan(&name); err != nil {
		return 0, err
	}
	rows, err := c.DB.Query(`SELECT id,queue_id,subject FROM tickets WHERE assignee_id=? AND status IN ('new','open','pending') ORDER BY id`, user)
	if err != nil {
		return 0, err
	}
	var active []freed
	for rows.Next() {
		var t freed
		if err = rows.Scan(&t.id, &t.queue, &t.subject); err != nil {
			rows.Close()
			return 0, err
		}
		active = append(active, t)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return 0, err
	}
	stays, leads, returned := map[int64]bool{}, map[int64][]int64{}, 0
	for _, t := range active {
		if _, seen := stays[t.queue]; !seen {
			if stays[t.queue] = mayTake(c.DB, user, t.queue); !stays[t.queue] {
				if leads[t.queue], err = leadsOf(c, t.queue, user); err != nil {
					return 0, err
				}
			}
		}
		if stays[t.queue] {
			continue
		}
		if _, err = c.DB.Exec(`UPDATE tickets SET assignee_id=NULL,version=version+1 WHERE id=?`, t.id); err != nil {
			return 0, err
		}
		// The cause puts it in the ticket's history: the audit row is the person's or the queue's.
		if err = addEvent(c.DB, t.id, c.Now(), userActor(c.User), "assignee", strconv.FormatInt(user, 10), "none", "returned"); err != nil {
			return 0, err
		}
		for _, lead := range leads[t.queue] {
			lead := lead
			if err = notify(c.DB, c.Now(), &lead, "unassigned", t.id, t.subject, name); err != nil {
				return 0, err
			}
		}
		returned++
	}
	return returned, nil
}

// returnFromQueue is returnTickets for everyone who has an active ticket in the queue, after
// its members or its restricted switch changed.
func returnFromQueue(c *Ctx, queue int64) error {
	rows, err := c.DB.Query(`SELECT DISTINCT assignee_id FROM tickets WHERE queue_id=? AND assignee_id IS NOT NULL AND status IN ('new','open','pending') ORDER BY assignee_id`, queue)
	if err != nil {
		return err
	}
	var users []int64
	for rows.Next() {
		var u int64
		if err = rows.Scan(&u); err != nil {
			rows.Close()
			return err
		}
		users = append(users, u)
	}
	rows.Close()
	if err = rows.Err(); err != nil {
		return err
	}
	for _, u := range users {
		if !mayTake(c.DB, u, queue) {
			if _, err = returnTickets(c, u); err != nil {
				return err
			}
		}
	}
	return nil
}

// workQueues answers, for each person, the queues whose tickets they can be given, among the
// queues the caller may know of.
func (c *Ctx) workQueues() (map[int64][]int64, error) {
	rows, err := c.DB.Query(`SELECT u.id,q.id,u.role_name,EXISTS(SELECT 1 FROM queue_members m WHERE m.queue_id=q.id AND m.user_id=u.id),q.restricted=1
	  FROM users u, queues q WHERE u.active=1 AND ` + c.visibleQueues() + ` ORDER BY u.id,q.id`)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := map[int64][]int64{}
	for rows.Next() {
		var user, queue int64
		var role string
		var member, restricted bool
		if err = rows.Scan(&user, &queue, &role, &member, &restricted); err != nil {
			return nil, err
		}
		if worksIn(role, member, restricted) {
			out[user] = append(out[user], queue)
		}
	}
	return out, rows.Err()
}
