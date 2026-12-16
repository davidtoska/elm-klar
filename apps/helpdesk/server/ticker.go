package main

import (
	"context"
	"database/sql"
	"fmt"
	"math/rand/v2"
	"time"
)

// The ticker (COMMON 1.17, plan section 6): with --simulate, one goroutine makes the desk
// move. Each tick is one step in one transaction, with the server clock, and the step uses
// the same functions as the handlers (customerMessage, applySLA, notify). It never deletes,
// and never touches a ticket a person changed in the last ten minutes, except with a
// customer reply.

const (
	touchedGuard   = 10 * time.Minute
	catchUpMax     = 14 * 24 * time.Hour
	catchUpSteps   = 4000
	catchUpAfter   = 2 * time.Hour
	catchUpStepMin = 90 * time.Second
)

func (s *Server) runTicker(ctx context.Context, every time.Duration) {
	rng := rand.New(rand.NewPCG(uint64(s.now().Unix()), 11))
	tick := time.NewTicker(every)
	defer tick.Stop()
	for {
		select {
		case <-ctx.Done():
			return
		case <-tick.C:
			tx, err := s.store.db.Begin()
			if err != nil {
				continue
			}
			if err = simulateStep(tx, s.now(), rng); err != nil {
				tx.Rollback()
				continue
			}
			_ = tx.Commit()
		}
	}
}

// arrival is how busy the desk is at an hour of the Oslo day, never under 0.3.
func arrival(now time.Time) float64 {
	h := now.In(osloZone).Hour()
	switch {
	case h >= 8 && h < 16:
		return 1
	case h >= 16 && h < 22:
		return 0.6
	}
	return 0.3
}

type step struct {
	weight int
	run    func(db DB, now time.Time, rng *rand.Rand, anyone bool) error
}

var steps = []step{
	{30, stepNewTicket}, {20, stepCustomerReply}, {10, stepTake}, {10, stepReply}, {18, stepSolve}, {12, stepCsat},
}

// simulateStep is one event a real desk would have. The hour decides whether anything
// happens at all (floor 0.3, so something happens every few steps at any hour).
func simulateStep(db DB, now time.Time, rng *rand.Rand) error {
	return simulateAs(db, now, rng, false)
}

// simulateAs is simulateStep; anyone lets the colleagues also work the tickets of demo users,
// which the catch-up needs so that days without a signed-in person do not leave them all late.
func simulateAs(db DB, now time.Time, rng *rand.Rand, anyone bool) error {
	if rng.Float64() > arrival(now) {
		return nil
	}
	total := 0
	for _, s := range steps {
		total += s.weight
	}
	pick := rng.IntN(total)
	for _, s := range steps {
		if pick < s.weight {
			return s.run(db, now, rng, anyone)
		}
		pick -= s.weight
	}
	return nil
}

// pickTicket chooses one ticket from a WHERE clause that may use t. Tickets a person
// changed in the last ten minutes are left alone unless allowRecent.
func pickTicket(db DB, now time.Time, rng *rand.Rand, where string, allowRecent bool) (int64, bool, error) {
	return pickBy(db, now, rng, where, allowRecent, "t.id", n0)
}

// pickUrgent is what a colleague does: one of the five tickets whose clocks run out first.
func pickUrgent(db DB, now time.Time, rng *rand.Rand, where string) (int64, bool, error) {
	return pickBy(db, now, rng, where, false, "t.next_due_at,t.id", 5)
}

// n0 means the whole match.
const n0 = 0

func pickBy(db DB, now time.Time, rng *rand.Rand, where string, allowRecent bool, order string, top int) (int64, bool, error) {
	guard := ""
	args := []any{}
	if !allowRecent {
		guard = ` AND t.updated_at<?`
		args = append(args, stamp(now.Add(-touchedGuard)))
	}
	var n int
	if err := db.QueryRow(`SELECT COUNT(*) FROM tickets t WHERE `+where+guard, args...).Scan(&n); err != nil || n == 0 {
		return 0, false, err
	}
	if top > 0 && n > top {
		n = top
	}
	var id int64
	err := db.QueryRow(`SELECT t.id FROM tickets t WHERE `+where+guard+` ORDER BY `+order+` LIMIT 1 OFFSET ?`, append(args, rng.IntN(n))...).Scan(&id)
	return id, err == nil, err
}

// colleague picks a seeded colleague (no password: not a demo user).
func colleague(db DB, rng *rand.Rand) (id int64, name string, ok bool, err error) {
	var n int
	if err = db.QueryRow(`SELECT COUNT(*) FROM users WHERE active=1 AND password_hash='' AND role='agent'`).Scan(&n); err != nil || n == 0 {
		return
	}
	err = db.QueryRow(`SELECT id,name FROM users WHERE active=1 AND password_hash='' AND role='agent' ORDER BY id LIMIT 1 OFFSET ?`, rng.IntN(n)).Scan(&id, &name)
	return id, name, err == nil, err
}

var simSubjects = []string{
	"Invoice shows the wrong VAT rate", "Cannot log in after changing phone number", "Export tool stops at 90 percent",
	"Webhook retries never stop", "Upgrade to the business plan", "Card was declined but money left the account",
	"Mobile app crashes on the receipt screen", "Need a copy of last year's invoices", "SSO setup for a second domain",
	"API returns 429 on small batches", "Change the billing contact", "Receipt PDF has the wrong company name",
}

func stepNewTicket(db DB, now time.Time, rng *rand.Rand, anyone bool) error {
	// The desk keeps its size: no more arrive in an hour than were solved in it.
	hour := stamp(now.Add(-time.Hour))
	var made, solved int
	if err := db.QueryRow(`SELECT (SELECT COUNT(*) FROM tickets WHERE created_at>?),(SELECT COUNT(*) FROM tickets WHERE resolved_at>?)`, hour, hour).Scan(&made, &solved); err != nil {
		return err
	}
	if made > solved || (anyone && made*2 > solved) {
		return nil
	}
	var customers int
	if err := db.QueryRow(`SELECT COUNT(*) FROM customers`).Scan(&customers); err != nil || customers == 0 {
		return err
	}
	var customer int64
	if err := db.QueryRow(`SELECT id FROM customers ORDER BY id LIMIT 1 OFFSET ?`, rng.IntN(customers)).Scan(&customer); err != nil {
		return err
	}
	var queues int
	if err := db.QueryRow(`SELECT COUNT(*) FROM queues`).Scan(&queues); err != nil || queues == 0 {
		return err
	}
	var queue int64
	if err := db.QueryRow(`SELECT id FROM queues ORDER BY id LIMIT 1 OFFSET ?`, rng.IntN(queues)).Scan(&queue); err != nil {
		return err
	}
	priority := []string{"low", "normal", "normal", "normal", "high", "urgent"}[rng.IntN(6)]
	channel := []string{"email", "email", "web", "chat"}[rng.IntN(4)]
	subject := simSubjects[rng.IntN(len(simSubjects))]
	_, err := newCustomerTicket(db, now, customer, queue, priority, channel, subject,
		"Hello, we have a problem and would like help as soon as possible. Details follow below.")
	return err
}

// newCustomerTicket is a ticket that arrives from a customer: the demo route and the
// ticker make it the same way. It answers the new ticket's id.
func newCustomerTicket(db DB, now time.Time, customer, queue int64, priority, channel, subject, body string) (int64, error) {
	env, err := loadSlaEnv(db)
	if err != nil {
		return 0, err
	}
	var cname string
	var orgID int64
	if err = db.QueryRow(`SELECT name,org_id FROM customers WHERE id=?`, customer).Scan(&cname, &orgID); err != nil {
		return 0, err
	}
	n := stamp(now)
	day, hour, weekday := deriveDays(now)
	res, err := db.Exec(`INSERT INTO tickets(subject,status,priority,queue_id,assignee_id,customer_id,channel,created_at,updated_at,first_response_due,resolution_due,
	  org_id,status_since,last_customer_message_at,created_day,created_hour,created_weekday) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`,
		subject, "new", priority, queue, nil, customer, channel, n, n, n, n, orgID, n, n, day, hour, weekday)
	if err != nil {
		return 0, err
	}
	id, _ := res.LastInsertId()
	if err = applySLA(db, env, id, now, slaChange{replan: true, who: actor{name: cname}}); err != nil {
		return 0, err
	}
	if err = addEvent(db, id, now, actor{name: cname}, "created", "", "new", ""); err != nil {
		return 0, err
	}
	if _, err = db.Exec(`INSERT INTO messages(ticket_id,author_kind,author_id,author_name,internal,body,created_at) VALUES(?,?,?,?,?,?,?)`,
		id, "customer", customer, cname, 0, body, n); err != nil {
		return 0, err
	}
	return id, systemAudit(db, now, "ticket.create", id, subject)
}

func stepCustomerReply(db DB, now time.Time, rng *rand.Rand, anyone bool) error {
	// Most customers answer a question the desk asked; few reopen a solved ticket (and only
	// within three days of the solution).
	where := `t.status='pending'`
	if rng.IntN(12) == 0 {
		where = `t.status='solved' AND t.resolved_at>'` + stamp(now.Add(-72*time.Hour)) + `'`
	}
	id, ok, err := pickTicket(db, now, rng, where, true)
	if err != nil || !ok {
		return err
	}
	if err = customerMessage(db, now, id, "Thanks, but the problem is still there. Could you take another look?"); err != nil {
		return err
	}
	if err = notifyTicket(db, now, id, 0, "customerReply", ""); err != nil {
		return err
	}
	return systemAudit(db, now, "ticket.customerReply", id, "Customer replied")
}

func stepTake(db DB, now time.Time, rng *rand.Rand, anyone bool) error {
	id, ok, err := pickUrgent(db, now, rng, `t.status IN ('new','open') AND t.assignee_id IS NULL`)
	if err != nil || !ok {
		return err
	}
	user, name, ok, err := colleague(db, rng)
	if err != nil || !ok {
		return err
	}
	return assignTo(db, now, id, user, name)
}

func assignTo(db DB, now time.Time, id, user int64, name string) error {
	if _, err := db.Exec(`UPDATE tickets SET assignee_id=?,updated_at=?,version=version+1 WHERE id=?`, user, stamp(now), id); err != nil {
		return err
	}
	if err := addEvent(db, id, now, actor{id: user, name: name}, "assignee", "none", fmt.Sprint(user), ""); err != nil {
		return err
	}
	return systemAudit(db, now, "ticket.take", id, name+" took the ticket")
}

// agentReply writes a public reply from a colleague and moves the ticket to `status`.
func agentReply(db DB, now time.Time, id, user int64, name, status, waitingOn string) error {
	n := stamp(now)
	if _, err := db.Exec(`INSERT INTO messages(ticket_id,author_kind,author_id,author_name,internal,body,created_at,via) VALUES(?,?,?,?,?,?,?,?)`,
		id, "agent", user, name, 0, "Thanks for writing. We have looked into this and here is what we found.", n, "web"); err != nil {
		return err
	}
	if _, err := db.Exec(`UPDATE tickets SET last_agent_message_at=?,first_responded_at=COALESCE(first_responded_at,?),assignee_id=COALESCE(assignee_id,?),updated_at=?,version=version+1 WHERE id=?`,
		n, n, user, n, id); err != nil {
		return err
	}
	env, err := loadSlaEnv(db)
	if err != nil {
		return err
	}
	return applySLA(db, env, id, now, slaChange{move: true, status: status, waitingOn: waitingOn, who: actor{id: user, name: name}})
}

// owner picks the colleague who acts on a ticket: its assignee, or, as for a real reply to an
// unassigned ticket, a colleague who becomes the assignee.
func owner(db DB, now time.Time, rng *rand.Rand, id int64) (int64, string, bool, error) {
	var user sql.NullInt64
	var name sql.NullString
	if err := db.QueryRow(`SELECT t.assignee_id,u.name FROM tickets t LEFT JOIN users u ON u.id=t.assignee_id WHERE t.id=?`, id).Scan(&user, &name); err != nil {
		return 0, "", false, err
	}
	if user.Valid {
		return user.Int64, name.String, true, nil
	}
	u, n, ok, err := colleague(db, rng)
	if err != nil || !ok {
		return 0, "", false, err
	}
	if err = assignTo(db, now, id, u, n); err != nil {
		return 0, "", false, err
	}
	return u, n, true, nil
}

func workable(anyone bool) string {
	if anyone {
		return `1=1`
	}
	return `t.assignee_id IS NULL OR t.assignee_id IN (SELECT id FROM users WHERE password_hash='')`
}

func stepReply(db DB, now time.Time, rng *rand.Rand, anyone bool) error {
	id, ok, err := pickUrgent(db, now, rng, `t.status IN ('new','open') AND (`+workable(anyone)+`)`)
	if err != nil || !ok {
		return err
	}
	user, name, ok, err := owner(db, now, rng, id)
	if err != nil || !ok {
		return err
	}
	if err = agentReply(db, now, id, user, name, "pending", "customer"); err != nil {
		return err
	}
	return systemAudit(db, now, "ticket.reply", id, name+" replied")
}

func stepSolve(db DB, now time.Time, rng *rand.Rand, anyone bool) error {
	id, ok, err := pickUrgent(db, now, rng, `t.status IN ('new','open','pending') AND (`+workable(anyone)+`)`)
	if err != nil || !ok {
		return err
	}
	user, name, ok, err := owner(db, now, rng, id)
	if err != nil || !ok {
		return err
	}
	if err = agentReply(db, now, id, user, name, "solved", ""); err != nil {
		return err
	}
	return systemAudit(db, now, "ticket.solve", id, name+" solved the ticket")
}

func stepCsat(db DB, now time.Time, rng *rand.Rand, anyone bool) error {
	id, ok, err := pickTicket(db, now, rng, `t.status='solved' AND t.csat IS NULL`, false)
	if err != nil || !ok {
		return err
	}
	score := 1 + int(pickScore(rng.Float64()))
	return rateTicket(db, now, id, score, "")
}

// rateTicket records the customer's rating (the demo route and the ticker share it) and
// tells the assignee about a bad one.
func rateTicket(db DB, now time.Time, id int64, score int, comment string) error {
	if _, err := db.Exec(`UPDATE tickets SET csat=?,csat_comment=?,updated_at=?,version=version+1 WHERE id=?`, score, comment, stamp(now), id); err != nil {
		return err
	}
	if score <= 2 {
		if err := notifyTicket(db, now, id, 0, "badRating", fmt.Sprint(score)); err != nil {
			return err
		}
	}
	return systemAudit(db, now, "ticket.rated", id, fmt.Sprintf("Customer rated %d of 5", score))
}

// demoCatchUp replays the ticker on a stepped clock from the newest ticket to now, so a
// demo database that was not running for days is not stale (plan section 6). It adds rows to
// an existing database: a stated deviation. Beyond 14 days it does nothing and says so.
func demoCatchUp(store *Store, now time.Time) (string, error) {
	var newest string
	if err := store.db.QueryRow(`SELECT COALESCE(MAX(created_at),'') FROM tickets`).Scan(&newest); err != nil || newest == "" {
		return "", err
	}
	from := time.UnixMilli(millis(newest)).UTC()
	gap := now.Sub(from)
	if gap <= catchUpAfter {
		return "", nil
	}
	if gap > catchUpMax {
		return "The database is more than 14 days behind the clock: delete data/helpdesk.sqlite to start a fresh demo.", nil
	}
	n := int(gap / catchUpStepMin)
	if n > catchUpSteps {
		n = catchUpSteps
	}
	each := gap / time.Duration(n)
	rng := rand.New(rand.NewPCG(uint64(from.Unix()), 13))
	for i := 1; i <= n; i += 100 {
		tx, err := store.db.Begin()
		if err != nil {
			return "", err
		}
		for j := i; j < i+100 && j <= n; j++ {
			at := from.Add(time.Duration(j) * each)
			if err = simulateAs(tx, at, rng, true); err == nil && j%12 == 0 {
				err = runScheduled(tx, at)
			}
			if err != nil {
				tx.Rollback()
				return "", err
			}
		}
		if err = tx.Commit(); err != nil {
			return "", err
		}
	}
	tx, err := store.db.Begin()
	if err != nil {
		return "", err
	}
	if err = runScheduled(tx, now); err != nil {
		tx.Rollback()
		return "", err
	}
	if err = tx.Commit(); err != nil {
		return "", err
	}
	return fmt.Sprintf("Caught up %d steps over %s.", n, gap.Round(time.Hour)), nil
}

// ---- demo routes (registered only with --demo) ----

// demoNewTicket is POST /demo/new-ticket: a customer writes in, as the ticker's step does.
func demoNewTicket(c *Ctx) (any, error) {
	var customers int
	if err := c.DB.QueryRow(`SELECT COUNT(*) FROM customers`).Scan(&customers); err != nil {
		return nil, err
	}
	rng := rand.New(rand.NewPCG(uint64(c.Now().UnixNano()), 17))
	var customer, queue int64
	if err := c.DB.QueryRow(`SELECT id FROM customers ORDER BY id LIMIT 1 OFFSET ?`, rng.IntN(max(customers, 1))).Scan(&customer); err != nil {
		return nil, err
	}
	if err := c.DB.QueryRow(`SELECT id FROM queues ORDER BY id LIMIT 1`).Scan(&queue); err != nil {
		return nil, err
	}
	subject := simSubjects[rng.IntN(len(simSubjects))]
	id, err := newCustomerTicket(c.DB, c.Now(), customer, queue, "normal", "web", subject, "Hello, we need help with this as soon as possible.")
	if err != nil {
		return nil, err
	}
	if err = c.Audit("demo.newTicket", "ticket", id, "Simulated new ticket", nil); err != nil {
		return nil, err
	}
	return map[string]any{"ticketId": id}, nil
}

// demoCsat is POST /demo/csat: the customer rates a solved ticket (1-5 and a comment).
func demoCsat(c *Ctx) (any, error) {
	var in struct {
		TicketID int64  `json:"ticketId"`
		Score    int    `json:"score"`
		Comment  string `json:"comment"`
	}
	if err := c.Decode(&in); err != nil {
		return nil, err
	}
	if in.Score < 1 || in.Score > 5 {
		return nil, c.Invalid("score", "Choose 1 to 5.", "Velg 1 til 5.")
	}
	if length(in.Comment) > 1000 {
		return nil, c.Invalid("comment", "Write at most 1 000 characters.", "Skriv høyst 1 000 tegn.")
	}
	t, err := c.ticket(in.TicketID)
	if err != nil {
		return nil, err
	}
	if t.Status != "solved" && t.Status != "closed" {
		return nil, c.Fail(409, "notSolved", "Only a solved ticket can be rated.", "Bare en løst sak kan vurderes.")
	}
	if err = rateTicketAs(c, in.TicketID, in.Score, in.Comment); err != nil {
		return nil, err
	}
	return map[string]any{"ticketId": t.ID, "score": in.Score}, nil
}

func rateTicketAs(c *Ctx, id int64, score int, comment string) error {
	if _, err := c.DB.Exec(`UPDATE tickets SET csat=?,csat_comment=?,updated_at=?,version=version+1 WHERE id=?`, score, comment, stamp(c.Now()), id); err != nil {
		return err
	}
	if score <= 2 {
		if err := notifyTicket(c.DB, c.Now(), id, 0, "badRating", fmt.Sprint(score)); err != nil {
			return err
		}
	}
	return c.Audit("demo.csat", "ticket", id, fmt.Sprintf("Simulated rating %d of 5", score), nil)
}
