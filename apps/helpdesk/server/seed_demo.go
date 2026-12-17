package main

import (
	"fmt"
	"strings"
	"time"
)

// The demo fixtures (plan section 3, "Demo fixtures"): tickets with fixed subjects that the
// five-minute demo script walks through, plus the duplicate pairs and the linked incidents.
// A fixture overwrites an existing seeded ticket in place (so ticket totals, Ada's and
// Jonas's counts and the distributions the shape test asserts stay what they were), and it
// runs before backfillDerived, which gives it its SLA state like every other ticket.

// Fixture subjects, listed in the README. TestDemoFixtures asserts each at the seed instant.
const (
	fixChargedTwice = "Charged twice for the November invoice"
	fixPaymentFail  = "Payment failed after card renewal"
	fixWebhookSig   = "Webhook signature check fails after key rotation"
	fixSSOLoop      = "SSO login loop for new employees"
	fixExportPair   = "Cannot download the October export"
	fixProblem      = "Webhook deliveries delayed"
	fixIncident     = "Webhooks arrive late: "
	fixNorwegian    = "Refund for cancelled plan (Norwegian customer)"
)

func topicIndex(name string) int {
	for i, t := range topicDefs {
		if t.Name == name {
			return i
		}
	}
	panic("no contact reason " + name)
}

type fixMsg struct {
	customer bool
	agent    int64 // user id when not a customer
	internal bool
	body     string
	at       time.Time
}

type fixTicket struct {
	id       int64
	subject  string
	status   string
	priority string
	queue    int
	assignee any
	customer int64
	channel  string
	typ      string
	topic    string // contact reason name, "" for none
	tags     []int
	msgs     []fixMsg
}

type fixer struct {
	db    DB
	now   time.Time
	names map[int64]string
	used  map[int64]bool
	minID int64
}

func (f *fixer) ts(t time.Time) string { return t.UTC().Format(timeLayout) }

// candidates returns n unused ticket ids (never the edge-case tickets, never a restricted-queue
// ticket) whose row matches where, falling back to any ticket when there are too few.
func (f *fixer) candidates(n int, where string, args ...any) ([]int64, error) {
	var out []int64
	for pass := 0; pass < 2 && len(out) < n; pass++ {
		q := `SELECT id FROM tickets WHERE id>? AND queue_id<>6 AND (` + where + `) ORDER BY id DESC LIMIT ?`
		qargs := append([]any{f.minID}, args...)
		if pass == 1 {
			q = `SELECT id FROM tickets WHERE id>? AND queue_id<>6 AND (assignee_id IS NULL OR assignee_id NOT IN (1,4)) ORDER BY (status IN ('new','open','pending')) DESC, id DESC LIMIT ?`
			qargs = []any{f.minID}
		}
		ids, err := queryIDs(f.db, q, append(qargs, n+len(f.used)+8)...)
		if err != nil {
			return nil, err
		}
		for _, id := range ids {
			if len(out) < n && !f.used[id] {
				f.used[id] = true
				out = append(out, id)
			}
		}
	}
	if len(out) < n {
		return nil, fmt.Errorf("seed fixtures: only %d of %d tickets to rewrite", len(out), n)
	}
	return out, nil
}

func (f *fixer) customerOf(id int64) (int64, error) {
	var c int64
	err := f.db.QueryRow(`SELECT customer_id FROM tickets WHERE id=?`, id).Scan(&c)
	return c, err
}

func (f *fixer) customerName(id int64) string {
	var name string
	f.db.QueryRow(`SELECT name FROM customers WHERE id=?`, id).Scan(&name)
	return name
}

// write rewrites ticket t.id completely: row, messages and tags.
func (f *fixer) write(t fixTicket) error {
	var firstResp, resolved any
	updated := f.now
	for i, m := range t.msgs {
		if !m.customer && !m.internal && firstResp == nil {
			firstResp = f.ts(m.at)
		}
		if i == len(t.msgs)-1 {
			updated = m.at
		}
	}
	if t.status == "solved" || t.status == "closed" {
		resolved = f.ts(updated)
	}
	created := t.msgs[0].at
	if _, err := f.db.Exec(`UPDATE tickets SET subject=?,status=?,priority=?,queue_id=?,assignee_id=?,customer_id=?,org_id=(SELECT org_id FROM customers WHERE id=?),channel=?,type=?,topic_id=?,created_at=?,updated_at=?,first_responded_at=?,resolved_at=?,csat=NULL,csat_comment='' WHERE id=?`,
		t.subject, t.status, t.priority, t.queue, t.assignee, t.customer, t.customer, t.channel, t.typ, topicRef(t.topic), f.ts(created), f.ts(updated), firstResp, resolved, t.id); err != nil {
		return err
	}
	if _, err := f.db.Exec(`DELETE FROM messages WHERE ticket_id=?`, t.id); err != nil {
		return err
	}
	if _, err := f.db.Exec(`DELETE FROM ticket_tags WHERE ticket_id=?`, t.id); err != nil {
		return err
	}
	for _, m := range t.msgs {
		kind, author, name, internal := "customer", any(t.customer), f.customerName(t.customer), 0
		if !m.customer {
			kind, author, name = "agent", any(m.agent), f.names[m.agent]
		}
		if m.internal {
			internal = 1
		}
		if _, err := f.db.Exec(`INSERT INTO messages(ticket_id,author_kind,author_id,author_name,internal,body,created_at) VALUES(?,?,?,?,?,?,?)`,
			t.id, kind, author, name, internal, m.body, f.ts(m.at)); err != nil {
			return err
		}
	}
	for _, g := range t.tags {
		if _, err := f.db.Exec(`INSERT OR IGNORE INTO ticket_tags(ticket_id,tag_id) VALUES(?,?)`, t.id, g); err != nil {
			return err
		}
	}
	return nil
}

func topicRef(name string) any {
	if name == "" {
		return nil
	}
	return topicID(topicIndex(name))
}

// lastBusinessDayBefore answers 14:00 Oslo time on the last weekday before now's local date.
func lastBusinessDayBefore(now time.Time) time.Time {
	d := now.In(osloZone)
	day := time.Date(d.Year(), d.Month(), d.Day()-1, 14, 0, 0, 0, osloZone)
	for day.Weekday() == time.Saturday || day.Weekday() == time.Sunday {
		day = day.AddDate(0, 0, -1)
	}
	return day
}

// duplicatePairs and incidentCount scale the plan's 40 pairs and 23 incidents with the seed.
func duplicatePairs(cfg seedSize) int {
	if n := 40 * cfg.Tickets / 30000; n > 2 {
		return n
	}
	return 2
}

func incidentCount(cfg seedSize) int {
	if cfg.Tickets >= 3000 {
		return 23
	}
	return 6
}

// seedDemoFixtures writes every fixture; forced is the number of breached unassigned tickets
// at the start of the id range, the first of which becomes "Payment failed after card renewal".
func seedDemoFixtures(db DB, now time.Time, cfg seedSize, forced int) error {
	f := &fixer{db: db, now: now, names: map[int64]string{}, used: map[int64]bool{}, minID: int64(forced + 4)}
	rows, err := db.Query(`SELECT id,name FROM users`)
	if err != nil {
		return err
	}
	for rows.Next() {
		var id int64
		var name string
		if err = rows.Scan(&id, &name); err != nil {
			rows.Close()
			return err
		}
		f.names[id] = name
	}
	rows.Close()
	const ada, leon, jonas = int64(1), int64(2), int64(4)
	min := func(n int) time.Duration { return time.Duration(n) * time.Minute }

	// Ada's two fixtures take two of her own active tickets, so she keeps 18.
	adas, err := f.candidates(2, `assignee_id=1 AND status IN ('new','open','pending')`)
	if err != nil {
		return err
	}
	cust, _ := f.customerOf(adas[0])
	at := lastBusinessDayBefore(now)
	if err = f.write(fixTicket{id: adas[0], subject: fixChargedTwice, status: "new", priority: "high", queue: 1, assignee: ada, customer: cust,
		channel: "email", typ: "question", topic: "Charged twice", tags: []int{4, 8},
		msgs: []fixMsg{{customer: true, at: at, body: "Hello,\n\nOur card was charged twice for the November invoice. The statement shows two payments of NOK 12 450 on the same day. Please refund one of them.\n\nBest regards,\n" + firstWord(f.customerName(cust))}}}); err != nil {
		return err
	}
	cust, _ = f.customerOf(adas[1])
	at = now.Add(-72 * time.Hour)
	if err = f.write(fixTicket{id: adas[1], subject: fixSSOLoop, status: "pending", priority: "high", queue: 4, assignee: ada, customer: cust,
		channel: "email", typ: "incident", topic: "SSO login loop", tags: []int{11},
		msgs: []fixMsg{
			{customer: true, at: at, body: "Hi team,\n\nNew employees who start this week cannot sign in. After the identity provider step they land on the login page again.\n\nThanks,\n" + firstWord(f.customerName(cust))},
			{agent: ada, at: at.Add(min(95)), body: "Hi " + firstWord(f.customerName(cust)) + ",\n\nThanks for the details. Could you check that the email claim is mapped for the new users in your identity provider and tell us what you find?\n\nBest regards,\nAda"},
		}}); err != nil {
		return err
	}

	// Jonas's fixture takes one of his own active tickets, so he keeps 14.
	jonases, err := f.candidates(1, `assignee_id=4 AND status IN ('new','open','pending')`)
	if err != nil {
		return err
	}
	cust, _ = f.customerOf(jonases[0])
	at = now.Add(-30 * time.Hour)
	if err = f.write(fixTicket{id: jonases[0], subject: fixWebhookSig, status: "open", priority: "high", queue: 2, assignee: jonas, customer: cust,
		channel: "email", typ: "question", topic: "Signature check fails", tags: []int{1, 11},
		msgs: []fixMsg{
			{customer: true, at: at, body: signatureMail(at, firstWord(f.customerName(cust)))},
			{agent: jonas, at: at.Add(min(40)), body: "Hi,\n\nThanks for the log. The signature is computed over the raw body, and your gateway re-serialises the JSON first. Could you hash the body before it is parsed?\n\nBest regards,\nJonas"},
			{customer: true, at: at.Add(min(300)), body: "We tried that and the check still fails for events created before the rotation. New events pass."},
			{agent: jonas, at: at.Add(min(340)), body: "That fits: old events are signed with the previous key for 24 hours. Accept both keys until tomorrow and the old events will verify."},
		}}); err != nil {
		return err
	}

	// The unassigned urgent ticket "Take next" gives Ada: one of the breached unassigned ones.
	pay, err := queryIDs(db, `SELECT id FROM tickets WHERE id<=? AND id NOT IN (SELECT id FROM tickets WHERE queue_id=6) ORDER BY id LIMIT 1`, forced)
	if err != nil || len(pay) == 0 {
		return fmt.Errorf("seed fixtures: no ticket for %q: %v", fixPaymentFail, err)
	}
	f.used[pay[0]] = true
	cust, _ = f.customerOf(pay[0])
	if err = f.write(fixTicket{id: pay[0], subject: fixPaymentFail, status: "new", priority: "urgent", queue: 1, customer: cust,
		channel: "web", typ: "incident", topic: "Payment failed", tags: []int{8},
		msgs: []fixMsg{{customer: true, at: now.Add(-52 * time.Hour), body: "Hello,\n\nOur card was renewed last week and since then every payment fails with E-4411. We cannot pay the invoice that is due today.\n\nThank you,\n" + firstWord(f.customerName(cust))}}}); err != nil {
		return err
	}

	// The same question twice: the duplicate pair of the demo script, then the scaled pairs.
	pairs := duplicatePairs(cfg)
	pairIDs, err := f.candidates(2+2*pairs, `(assignee_id IS NULL OR assignee_id>=8) AND status IN ('new','open','pending')`)
	if err != nil {
		return err
	}
	exportTopic := topicIndex("Export download fails")
	if err = f.writePair(pairIDs[0], pairIDs[1], now.Add(-95*time.Minute), fixExportPair, exportTopic); err != nil {
		return err
	}
	for k := 0; k < pairs; k++ {
		ti := (k*5 + 3) % len(topicDefs)
		a := now.Add(-time.Duration(130+53*k) * time.Minute)
		if err = f.writePair(pairIDs[2+2*k], pairIDs[3+2*k], a, "", ti); err != nil {
			return err
		}
	}

	// A problem with its incidents, from distinct organisations; three are breached.
	if err = f.writeProblem(cfg, leon); err != nil {
		return err
	}

	// A refund thread in Norwegian, solved.
	var nbCust int64
	if err = db.QueryRow(`SELECT id FROM customers WHERE language='nb' ORDER BY id LIMIT 1 OFFSET 5`).Scan(&nbCust); err != nil {
		return err
	}
	nb, err := f.candidates(1, `status='solved'`)
	if err != nil {
		return err
	}
	at = now.Add(-6 * 24 * time.Hour)
	name := firstWord(f.customerName(nbCust))
	return f.write(fixTicket{id: nb[0], subject: fixNorwegian, status: "solved", priority: "normal", queue: 1, assignee: leon, customer: nbCust,
		channel: "email", typ: "question", topic: "Refund request", tags: []int{4},
		msgs: []fixMsg{
			{customer: true, at: at, body: "Hei,\n\nVi sa opp abonnementet 1. november, men ble trukket for hele desember likevel. Kan dere refundere beløpet?\n\nMvh\n" + name},
			{agent: leon, at: at.Add(min(70)), body: "Hei " + name + ",\n\nTakk for beskjeden. Jeg ser at oppsigelsen er registrert, men fornyelsen gikk gjennom før den trådte i kraft. Jeg ber økonomi om å kreditere beløpet.\n\nMvh\nLeon"},
			{customer: true, at: at.Add(min(200)), body: "Flott, takk. Hvor lang tid tar det før pengene er på kontoen?"},
			{agent: leon, at: at.Add(min(260)), body: "Hei " + name + ",\n\nRefusjonen er utbetalt og vises på kontoutskriften om 3-5 dager.\n\nMvh\nLeon"},
		}})
}

// signatureMail is the 40-line customer email of the collision fixture: a pasted log excerpt
// and the quoted earlier mail from support.
func signatureMail(at time.Time, name string) string {
	var b strings.Builder
	b.WriteString("Hello,\n\nSince the key rotation on Tuesday every webhook delivery to our endpoint is rejected by our signature check. Below is the excerpt of our gateway log, and the earlier mail from your support is quoted at the end.\n\n")
	for i := 0; i < 30; i++ {
		t := at.Add(-time.Duration(40-i) * time.Minute).UTC()
		fmt.Fprintf(&b, "%s POST /hooks/tindra 401 signature_mismatch id=evt_%06d attempt=%d\n", t.Format("2006-01-02T15:04:05Z"), 480210+i*7, 1+i%3)
	}
	b.WriteString("\nWe have not changed the endpoint code.\n\n")
	for _, l := range []string{
		"On 8 December you wrote:",
		"Your new signing secret has been created. It becomes active when you press",
		"Rotate in the developer settings. The old secret keeps working for 24 hours,",
		"after that every request is signed with the new one only. The signature is",
		"the HMAC-SHA256 of the raw request body, sent in the Tindra-Signature header.",
		"Please update your endpoint before the old secret expires.",
	} {
		b.WriteString("> " + l + "\n")
	}
	b.WriteString("\nBest regards,\n" + name)
	return b.String()
}

// writePair writes two active tickets from one customer on the same subject, 25 minutes apart,
// by email and web form. With a fixed subject the pair is the demo's own; otherwise the
// subject is drawn from the topic.
func (f *fixer) writePair(first, second int64, at time.Time, subject string, topic int) error {
	cust, err := f.customerOf(first)
	if err != nil {
		return err
	}
	seed := 900000 + int(first)
	nb := false
	td := &topicDefs[topic]
	tc := newThreadCtx(seed, td, nb, f.customerName(cust))
	if subject == "" {
		subject = tc.subject()
	}
	opening := tc.opening()
	for i, id := range []int64{first, second} {
		ch := []string{"email", "web"}[i]
		if err = f.write(fixTicket{id: id, subject: subject, status: "new", priority: td.Priority, queue: td.Queue, customer: cust,
			channel: ch, typ: td.Type, topic: td.Name,
			msgs: []fixMsg{{customer: true, at: at.Add(time.Duration(25*i) * time.Minute), body: opening}}}); err != nil {
			return err
		}
	}
	return nil
}

// writeProblem writes the problem "Webhook deliveries delayed" and the incidents linked to it
// by name: "Webhooks arrive late: <organisation>", one per organisation.
func (f *fixer) writeProblem(cfg seedSize, owner int64) error {
	n := incidentCount(cfg)
	type org struct {
		name string
		cust int64
	}
	var orgs []org
	rows, err := f.db.Query(`SELECT o.name,MIN(c.id) FROM organisations o JOIN customers c ON c.org_id=o.id GROUP BY o.id ORDER BY o.id LIMIT ?`, n+1)
	if err != nil {
		return err
	}
	for rows.Next() {
		var o org
		if err = rows.Scan(&o.name, &o.cust); err != nil {
			rows.Close()
			return err
		}
		orgs = append(orgs, o)
	}
	rows.Close()
	if len(orgs) < 2 {
		return fmt.Errorf("seed fixtures: %d organisations with customers", len(orgs))
	}
	ids, err := f.candidates(len(orgs), `(assignee_id IS NULL OR assignee_id>=8) AND status IN ('new','open','pending')`)
	if err != nil {
		return err
	}
	topic := topicIndex("Webhook deliveries delayed")
	problem := orgs[0]
	pat := f.now.Add(-26 * time.Hour)
	if err = f.write(fixTicket{id: ids[0], subject: fixProblem, status: "open", priority: "high", queue: 5, assignee: owner, customer: problem.cust,
		channel: "email", typ: "problem", topic: "Webhook deliveries delayed", tags: []int{5, 11},
		msgs: []fixMsg{
			{customer: true, at: pat, body: "Hello,\n\nWebhook events from Tindra reach our endpoint ten to twenty minutes late since yesterday morning.\n\nThanks,\n" + firstWord(f.customerName(problem.cust))},
			{agent: owner, internal: true, at: pat.Add(40 * time.Minute), body: "Root cause is the delivery queue of the eu-north cluster. Tracking all affected customers as incidents under this problem."},
		}}); err != nil {
		return err
	}
	for k, o := range orgs[1:] {
		created := f.now.Add(-time.Duration(5+k) * time.Minute)
		priority := "normal"
		if k < 3 { // breached: written two working days ago
			created = f.now.Add(-time.Duration(72+k*5) * time.Hour)
			priority = "high"
		}
		tc := newThreadCtx(800000+k, &topicDefs[topic], false, f.customerName(o.cust))
		if err = f.write(fixTicket{id: ids[k+1], subject: fixIncident + o.name, status: "new", priority: priority, queue: 5, customer: o.cust,
			channel: "web", typ: "incident", topic: "Webhook deliveries delayed", tags: []int{5},
			msgs: []fixMsg{{customer: true, at: created, body: tc.opening()}}}); err != nil {
			return err
		}
		if _, err = f.db.Exec(`UPDATE tickets SET problem_id=? WHERE id=?`, ids[0], ids[k+1]); err != nil {
			return err
		}
	}
	return nil
}
