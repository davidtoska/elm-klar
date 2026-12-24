package main

import (
	"strings"
	"testing"
)

func TestSeedContentVaried(t *testing.T) {
	t.Parallel()
	for name, cfg := range map[string]seedSize{"small": smallSeed, "mid": midSeed} {
		cfg := cfg
		t.Run(name, func(t *testing.T) {
			s := seededStore(t, cfg)
			// Among the 50 newest tickets of each queue no subject occurs more than twice.
			for q := 1; q <= len(queueNames); q++ {
				rows, err := s.db.Query(`SELECT subject FROM tickets WHERE queue_id=? ORDER BY created_at DESC, id DESC LIMIT 50`, q)
				if err != nil {
					t.Fatal(err)
				}
				seen := map[string]int{}
				for rows.Next() {
					var subject string
					rows.Scan(&subject)
					seen[subject]++
				}
				rows.Close()
				for subject, n := range seen {
					if n > 2 {
						t.Errorf("queue %d: %q occurs %d times among the 50 newest tickets", q, subject, n)
					}
				}
			}
			// No ticket has two identical consecutive messages.
			rows, err := s.db.Query(`SELECT ticket_id, body FROM messages ORDER BY ticket_id, id`)
			if err != nil {
				t.Fatal(err)
			}
			var prevTicket int64
			var prev string
			total, internal := 0, 0
			for rows.Next() {
				var id int64
				var body string
				rows.Scan(&id, &body)
				if id == prevTicket && body == prev {
					t.Errorf("ticket %d has two identical consecutive messages: %.60q", id, body)
				}
				prevTicket, prev = id, body
				total++
			}
			rows.Close()
			s.db.QueryRow(`SELECT COUNT(*) FROM messages WHERE internal=1`).Scan(&internal)
			var openings, distinct int
			s.db.QueryRow(`SELECT COUNT(*), COUNT(DISTINCT body) FROM messages WHERE author_kind='customer' AND id IN (SELECT MIN(id) FROM messages GROUP BY ticket_id)`).Scan(&openings, &distinct)
			if float64(distinct) < 0.8*float64(openings) {
				t.Errorf("%d distinct opening messages of %d tickets, want at least 80 %%", distinct, openings)
			}
			if cfg.Tickets >= 3000 {
				if p := float64(internal) * 100 / float64(total); p < 5 || p > 15 {
					t.Errorf("%.1f %% of the messages are internal notes, want about 10", p)
				}
			}
			var nb int
			s.db.QueryRow(`SELECT COUNT(*) FROM messages WHERE author_kind='customer' AND (body LIKE 'Hei%' OR body LIKE 'God morgen%')`).Scan(&nb)
			if nb == 0 {
				t.Error("no Norwegian customer text")
			}
		})
	}
}

// TestSeedContentPools holds the plan's counts: eight or more subject patterns with a slot per
// reason, openings and resolutions in both languages, four English and three Norwegian
// phrasings per arc line.
func TestSeedContentPools(t *testing.T) {
	if len(topicDefs) != 24 {
		t.Fatalf("%d contact reasons, want 24", len(topicDefs))
	}
	for _, td := range topicDefs {
		if len(td.Subjects) < 8 || len(td.Openings) < 3 || len(td.OpeningsNb) < 2 || len(td.Resolutions) < 2 || len(td.ResolutionsNb) < 1 {
			t.Errorf("%s: %d subjects, %d+%d openings, %d+%d resolutions", td.Name, len(td.Subjects), len(td.Openings), len(td.OpeningsNb), len(td.Resolutions), len(td.ResolutionsNb))
		}
		slotted := 0
		for _, p := range td.Subjects {
			if strings.Contains(p, "{") {
				slotted++
			}
		}
		if slotted < 1 {
			t.Errorf("%s: no subject pattern has a slot", td.Name)
		}
	}
	for key, p := range linePools {
		if len(p.en) < 4 || len(p.nb) < 3 {
			t.Errorf("pool %s has %d English and %d Norwegian phrasings, want 4 and 3", key, len(p.en), len(p.nb))
		}
	}
}

type fixRow struct {
	id                        int64
	queue                     int
	assignee                  *int64
	priority, status, channel string
	typ, created, nextDue     string
	customer                  int64
	waitingOn                 string
	topic                     *int64
}

func (e *fixtureEnv) find(subject string) []fixRow {
	rows, err := e.db.Query(`SELECT id,queue_id,assignee_id,priority,status,channel,type,created_at,next_due_at,customer_id,waiting_on,topic_id FROM tickets WHERE subject=? ORDER BY id`, subject)
	if err != nil {
		e.t.Fatal(err)
	}
	defer rows.Close()
	var out []fixRow
	for rows.Next() {
		var r fixRow
		if err = rows.Scan(&r.id, &r.queue, &r.assignee, &r.priority, &r.status, &r.channel, &r.typ, &r.created, &r.nextDue, &r.customer, &r.waitingOn, &r.topic); err != nil {
			e.t.Fatal(err)
		}
		out = append(out, r)
	}
	return out
}

func (e *fixtureEnv) one(subject string) fixRow {
	rows := e.find(subject)
	if len(rows) != 1 {
		e.t.Fatalf("%q: %d tickets, want 1", subject, len(rows))
	}
	return rows[0]
}

func (e *fixtureEnv) count(q string, args ...any) int {
	var n int
	if err := e.db.QueryRow(q, args...).Scan(&n); err != nil {
		e.t.Fatal(err)
	}
	return n
}

type fixtureEnv struct {
	t  *testing.T
	db DB
}

func TestDemoFixtures(t *testing.T) {
	t.Parallel()
	for name, cfg := range map[string]seedSize{"small": smallSeed, "mid": midSeed} {
		cfg := cfg
		t.Run(name, func(t *testing.T) {
			s := seededStore(t, cfg)
			e := &fixtureEnv{t: t, db: s.db}
			now := stamp(testNow)
			active := `status IN ('new','open','pending')`
			isTopic := func(r fixRow, name string) bool {
				return r.topic != nil && *r.topic == int64(topicID(topicIndex(name)))
			}

			r := e.one(fixChargedTwice)
			if r.queue != 1 || r.assignee == nil || *r.assignee != 1 || r.priority != "high" || !isTopic(r, "Charged twice") {
				t.Errorf("charged twice: %+v", r)
			}
			if r.created != stamp(lastBusinessDayBefore(testNow)) || r.nextDue >= now || e.count(`SELECT COUNT(*) FROM messages WHERE ticket_id=? AND author_kind='agent'`, r.id) != 0 {
				t.Errorf("charged twice must be created 14:00 on the last business day, breached, with no agent reply: %+v", r)
			}
			r = e.one(fixPaymentFail)
			if r.queue != 1 || r.assignee != nil || r.priority != "urgent" || r.status == "solved" || r.status == "closed" {
				t.Errorf("payment failed: %+v", r)
			}
			r = e.one(fixWebhookSig)
			if r.queue != 2 || r.assignee == nil || *r.assignee != 4 || r.status != "open" || e.count(`SELECT COUNT(*) FROM messages WHERE ticket_id=?`, r.id) != 4 {
				t.Errorf("webhook signature: %+v", r)
			}
			var first string
			s.db.QueryRow(`SELECT body FROM messages WHERE ticket_id=? ORDER BY id LIMIT 1`, r.id).Scan(&first)
			if n := strings.Count(first, "\n") + 1; n < 40 {
				t.Errorf("the first webhook message has %d lines, want 40 or more", n)
			}
			r = e.one(fixSSOLoop)
			if r.queue != 4 || r.assignee == nil || *r.assignee != 1 || r.status != "pending" || r.waitingOn != "customer" ||
				e.count(`SELECT COUNT(*) FROM messages WHERE ticket_id=? AND author_kind='agent' AND internal=0`, r.id) != 1 {
				t.Errorf("SSO loop: %+v", r)
			}
			pair := e.find(fixExportPair)
			if len(pair) != 2 || pair[0].customer != pair[1].customer || pair[0].channel == pair[1].channel || !isTopic(pair[0], "Export download fails") || !isTopic(pair[1], "Export download fails") {
				t.Fatalf("export pair: %+v", pair)
			}
			if a, b := parseStamp(pair[0].created), parseStamp(pair[1].created); b.Sub(a).Minutes() != 25 && a.Sub(b).Minutes() != 25 {
				t.Errorf("export pair is %v apart, want 25 minutes", b.Sub(a))
			}
			// The scaled pairs: one customer, one subject and one topic on two active tickets.
			dups := e.count(`SELECT COUNT(*) FROM (SELECT 1 FROM tickets WHERE ` + active + ` GROUP BY customer_id, subject, topic_id HAVING COUNT(*)=2 AND COUNT(DISTINCT channel)=2)`)
			if want := duplicatePairs(cfg) + 1; dups < want {
				t.Errorf("%d duplicate pairs among the active tickets, want %d", dups, want)
			}
			// The problem and its incidents.
			r = e.one(fixProblem)
			if r.typ != "problem" || r.queue != 5 {
				t.Errorf("problem: %+v", r)
			}
			incidents := e.count(`SELECT COUNT(*) FROM tickets WHERE subject LIKE ? AND type='incident' AND `+active, fixIncident+"%")
			orgs := e.count(`SELECT COUNT(DISTINCT org_id) FROM tickets WHERE subject LIKE ?`, fixIncident+"%")
			breached := e.count(`SELECT COUNT(*) FROM tickets WHERE subject LIKE ? AND next_due_at<?`, fixIncident+"%", now)
			if incidents != incidentCount(cfg) || orgs != incidents || breached != 3 {
				t.Errorf("%d incidents from %d organisations, %d breached; want %d, the same number of organisations and 3", incidents, orgs, breached, incidentCount(cfg))
			}
			// The Norwegian refund thread.
			r = e.one(fixNorwegian)
			var lang string
			s.db.QueryRow(`SELECT language FROM customers WHERE id=?`, r.customer).Scan(&lang)
			if lang != "nb" || r.status != "solved" || e.count(`SELECT COUNT(*) FROM messages WHERE ticket_id=? AND body LIKE 'Hei%'`, r.id) < 2 {
				t.Errorf("Norwegian refund: %+v language %s", r, lang)
			}
			// The 210-message thread has no two identical neighbours and real variety.
			long := e.one("Kassesystem: recurring sync failure")
			rows, err := s.db.Query(`SELECT body FROM messages WHERE ticket_id=? ORDER BY id`, long.id)
			if err != nil {
				t.Fatal(err)
			}
			prev, n := "", 0
			bodies := map[string]bool{}
			for rows.Next() {
				var body string
				rows.Scan(&body)
				if body == prev {
					t.Errorf("message %d repeats the one before it", n+1)
				}
				prev, n = body, n+1
				bodies[body] = true
			}
			rows.Close()
			if n != 210 || len(bodies) < 100 {
				t.Errorf("%d messages with %d distinct bodies, want 210 and 100 or more", n, len(bodies))
			}
			// Ada and Jonas keep their counts.
			if cfg.Tickets >= 3000 {
				if ada, jonas := e.count(`SELECT COUNT(*) FROM tickets WHERE assignee_id=1 AND `+active), e.count(`SELECT COUNT(*) FROM tickets WHERE assignee_id=4 AND `+active); ada != 18 || jonas != 14 {
					t.Errorf("Ada has %d and Jonas %d active tickets, want 18 and 14", ada, jonas)
				}
			}
		})
	}
}
