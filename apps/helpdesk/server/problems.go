package main

import (
	"database/sql"
	"strconv"
	"strings"
	"time"
)

// Problems, incidents and follow-ups (S32, F5). An incident may be linked to a problem
// ticket (tickets.problem_id); solving the problem can solve every active linked incident
// with one reply each. A customer's message on a closed ticket starts a follow-up ticket.

// problemLinks reads problem_id and follow_up_of of a ticket.
func problemLinks(db DB, id int64) (problem, followUp *int64) {
	var p, f sql.NullInt64
	if err := db.QueryRow(`SELECT problem_id,follow_up_of FROM tickets WHERE id=?`, id).Scan(&p, &f); err != nil {
		return nil, nil
	}
	if p.Valid {
		problem = &p.Int64
	}
	if f.Valid {
		followUp = &f.Int64
	}
	return problem, followUp
}

// problemUnsolved says whether the ticket is an incident linked to a problem that is not
// solved or closed yet.
func (c *Ctx) problemUnsolved(t Ticket) bool {
	if t.Type != "incident" {
		return false
	}
	return exists(c.DB, `SELECT COUNT(*) FROM tickets i JOIN tickets p ON p.id=i.problem_id WHERE i.id=? AND p.status NOT IN ('solved','closed')`, t.ID)
}

// briefsOf reads tickets as briefs, the ones the user may see.
func (c *Ctx) briefsOf(where string, limit int, args ...any) ([]Brief, error) {
	rows, err := c.DB.Query(`SELECT t.id,t.subject,t.status,t.created_at FROM tickets t WHERE `+where+` AND `+c.visibleTickets()+` ORDER BY t.id LIMIT ?`, append(args, limit)...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []Brief{}
	for rows.Next() {
		var b Brief
		if err = rows.Scan(&b.ID, &b.Subject, &b.Status, &b.CreatedAt); err != nil {
			return nil, err
		}
		out = append(out, b)
	}
	return out, rows.Err()
}

// problemDetail fills the S32 parts of a ticket answer.
func (c *Ctx) problemDetail(d *Detail) error {
	t := d.Ticket
	d.Incidents, d.FollowUps = []Brief{}, []Brief{}
	var err error
	if t.ProblemID != nil {
		list, err := c.briefsOf(`t.id=?`, 1, *t.ProblemID)
		if err != nil {
			return err
		}
		if len(list) == 1 {
			d.Problem = &list[0]
		}
	}
	if t.FollowUpOf != nil {
		list, err := c.briefsOf(`t.id=?`, 1, *t.FollowUpOf)
		if err != nil {
			return err
		}
		if len(list) == 1 {
			d.FollowUpOf = &list[0]
		}
	}
	if d.FollowUps, err = c.briefsOf(`t.follow_up_of=?`, 20, t.ID); err != nil {
		return err
	}
	if t.Type == "problem" {
		const active = `t.problem_id=? AND t.status IN ('new','open','pending') AND t.merged_into_id IS NULL`
		if d.Incidents, err = c.briefsOf(active, 50, t.ID); err != nil {
			return err
		}
		return c.DB.QueryRow(`SELECT COUNT(*) FROM tickets t WHERE `+active, t.ID).Scan(&d.IncidentCount)
	}
	return nil
}

type linkInput struct {
	ProblemID *int64 `json:"problemId"`
	Version   int    `json:"version"`
}

// linkProblem is POST /tickets/{id}/link: link an incident to a problem, or unlink it.
func linkProblem(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in linkInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	t, err := c.changeable(id)
	if err != nil {
		return nil, err
	}
	if err = c.requireMember(t.QueueID); err != nil {
		return nil, err
	}
	if in.Version != 0 && in.Version != t.Version {
		return nil, c.Fail(409, "conflict", "Someone else changed this ticket. Review the current version.", "Noen andre har endret saken. Se gjennom den nåværende versjonen.")
	}
	if t.Type != "incident" {
		return nil, c.Fail(409, "notIncident", "Only an incident can be linked to a problem.", "Bare en hendelse kan knyttes til et problem.")
	}
	from, to := idText(t.ProblemID), idText(in.ProblemID)
	if in.ProblemID != nil {
		p, err := c.ticket(*in.ProblemID)
		if err != nil {
			return nil, c.Invalid("problemId", "Choose a problem ticket.", "Velg en problemsak.")
		}
		switch {
		case p.Type != "problem":
			return nil, c.Invalid("problemId", "Choose a ticket of type problem.", "Velg en sak av typen problem.")
		case p.Status == "closed" || p.MergedIntoID != nil:
			return nil, c.Fail(409, "problemClosed", "The problem is closed. Choose an open problem.", "Problemet er lukket. Velg et åpent problem.")
		}
	}
	if from == to {
		return getDetail(c, id)
	}
	if _, err = c.DB.Exec(`UPDATE tickets SET problem_id=?,updated_at=?,version=version+1 WHERE id=?`, in.ProblemID, stamp(c.Now()), id); err != nil {
		return nil, err
	}
	if err = c.event(id, "problem", from, to); err != nil {
		return nil, err
	}
	if err = c.Audit("ticket.link", "ticket", id, "Problem "+strings.TrimSpace(from+" -> "+to), nil); err != nil {
		return nil, err
	}
	return getDetail(c, id)
}

type solveInput struct {
	// Body is the public reply, with the macro placeholders; each incident gets its own copy.
	Body string `json:"body"`
	// MacroID picks the reply from a macro in each customer's language when Body is empty.
	MacroID *int64 `json:"macroId"`
}

// solveIncidents is POST /tickets/{id}/solve-incidents: every active incident linked to the
// problem gets the reply (public, the customer's own name through the placeholders) and is
// solved, all in the request's transaction. It answers the problem's detail and the count.
func solveIncidents(c *Ctx) (any, error) {
	id, err := c.PathID("id")
	if err != nil {
		return nil, err
	}
	var in solveInput
	if err = c.Decode(&in); err != nil {
		return nil, err
	}
	in.Body = strings.TrimSpace(in.Body)
	var macro Macro
	if in.MacroID != nil {
		if err = c.Require("macro.use"); err != nil {
			return nil, err
		}
		if macro, err = c.macro(*in.MacroID); err != nil {
			return nil, err
		}
	} else if n := length(in.Body); n < 1 || n > 20000 {
		return nil, c.Invalid("body", "Write 1 to 20 000 characters.", "Skriv 1 til 20 000 tegn.")
	}
	p, err := c.writable(id)
	if err != nil {
		return nil, err
	}
	if p.Type != "problem" {
		return nil, c.Fail(409, "notProblem", "Only a problem has linked incidents.", "Bare et problem har knyttede hendelser.")
	}
	if err = c.requireMember(p.QueueID); err != nil {
		return nil, err
	}
	rows, err := c.DB.Query(`SELECT t.id FROM tickets t WHERE t.problem_id=? AND t.type='incident' AND t.status IN ('new','open','pending') AND t.merged_into_id IS NULL ORDER BY t.id`, id)
	if err != nil {
		return nil, err
	}
	var ids []int64
	for rows.Next() {
		var n int64
		if err = rows.Scan(&n); err != nil {
			rows.Close()
			return nil, err
		}
		ids = append(ids, n)
	}
	rows.Close()
	if len(ids) == 0 { // pressed again after its answer was lost, or a colleague was first
		d, err := getDetail(c, id)
		return c.asItIs(map[string]any{"solved": 0, "detail": d}, err)
	}
	c.solveAnyway = true
	c.cause = "problem:" + strconv.FormatInt(id, 10)
	for _, n := range ids {
		t, err := c.ticket(n)
		if err != nil {
			return nil, err
		}
		if err = c.requireMember(t.QueueID); err != nil {
			return nil, err
		}
		text := in.Body
		if in.MacroID != nil {
			text, _ = pickBody(macro, c.customerLanguage(t.CustomerID))
		}
		body := fillMacro(text, c.macroValuesFor(t))
		if _, err = c.addMessage(t, body, false, "solved", "", p.TopicID, "web", in.MacroID); err != nil {
			return nil, err
		}
		if err = c.event(n, "problemSolved", strconv.FormatInt(id, 10), ""); err != nil {
			return nil, err
		}
	}
	if err = c.Audit("ticket.solveIncidents", "ticket", id, strconv.Itoa(len(ids))+" incidents solved", nil); err != nil {
		return nil, err
	}
	d, err := getDetail(c, id)
	if err != nil {
		return nil, err
	}
	return map[string]any{"solved": len(ids), "detail": d}, nil
}

// customerLanguage is the language code of a customer.
func (c *Ctx) customerLanguage(id int64) string {
	var l string
	_ = c.DB.QueryRow(`SELECT language FROM customers WHERE id=?`, id).Scan(&l)
	return l
}

// followUp makes the ticket a customer's message on a closed ticket starts: same customer,
// queue, priority, channel, type and contact reason, unassigned, with a system note on
// both tickets. It answers the new ticket's id.
func followUp(db DB, now time.Time, old Ticket, body string) (int64, error) {
	id, err := insertTicket(db, now, newTicketRow{subject: "Follow-up: " + strings.TrimPrefix(old.Subject, "Follow-up: "), priority: old.Priority, channel: old.Channel, body: body,
		queue: old.QueueID, customer: old.CustomerID, cause: "followUp"})
	if err != nil {
		return 0, err
	}
	if _, err = db.Exec(`UPDATE tickets SET follow_up_of=?,topic_id=?,type=? WHERE id=?`, old.ID, old.TopicID, old.Type, id); err != nil {
		return 0, err
	}
	n := stamp(now)
	oid, nid := strconv.FormatInt(old.ID, 10), strconv.FormatInt(id, 10)
	if err = systemLine(db, id, n, "Follow-up to #"+oid+", which was closed.", "Oppfølging av #"+oid+", som var lukket."); err != nil {
		return 0, err
	}
	if err = systemLine(db, old.ID, n, "The customer wrote again. Follow-up ticket #"+nid+" was created.",
		"Kunden skrev igjen. Oppfølgingssaken #"+nid+" ble opprettet."); err != nil {
		return 0, err
	}
	if err = addEvent(db, id, now, actor{}, "followUp", oid, "", "followUp"); err != nil {
		return 0, err
	}
	return id, nil
}
