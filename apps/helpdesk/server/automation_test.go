package main

import (
	"strconv"
	"testing"
	"time"
)

// inTx runs fn in a transaction of the test store and commits it.
func inTx(t *testing.T, s *Store, fn func(db DB)) {
	t.Helper()
	tx, err := s.db.Begin()
	if err != nil {
		t.Fatal(err)
	}
	fn(tx)
	if err = tx.Commit(); err != nil {
		t.Fatal(err)
	}
}

func must1(t *testing.T, err error) {
	t.Helper()
	if err != nil {
		t.Fatal(err)
	}
}

func newRule(t *testing.T, db DB, a Automation) int64 {
	t.Helper()
	if a.Combinator == "" {
		a.Combinator = "all"
	}
	a.Active = true
	id, err := insertAutomation(db, a)
	must1(t, err)
	return id
}

func makeTicket(t *testing.T, db DB, subject string) int64 {
	t.Helper()
	id, err := insertTicket(db, testNow, newTicketRow{subject: subject, priority: "normal", channel: "email", body: "Hello", queue: 2, customer: 1})
	must1(t, err)
	return id
}

func runsOf(t *testing.T, e *env, rule int64) int {
	return count(t, e, `SELECT COUNT(*) FROM automation_runs WHERE automation_id=? AND period_key NOT LIKE 'seed:%'`, rule)
}

func TestConditionOperators(t *testing.T) {
	f := &autoFacts{t: Ticket{Status: "open", Priority: "high", Subject: "Invoice 42 is wrong", Channel: "email", QueueID: 3}, tags: []string{"7", "9"},
		orgPlan: "enterprise", lang: "nb", lastCust: "Please HELP", csat: 2, hoursStatus: 80.5, inside: false}
	cases := []struct {
		c    autoCondition
		want bool
	}{
		{cond("status", "is", "open"), true},
		{cond("status", "is", "pending"), false},
		{cond("status", "isNot", "pending"), true},
		{cond("status", "isAnyOf", "pending", "open"), true},
		{cond("status", "isNoneOf", "pending", "open"), false},
		{cond("subject", "contains", "invoice"), true},
		{cond("subject", "notContains", "invoice"), false},
		{cond("subject", "notContains", "refund"), true},
		{cond("lastCustomerMessage", "contains", "help"), true},
		{cond("tag", "is", "7"), true},
		{cond("tag", "isNoneOf", "1", "2"), true},
		{cond("tag", "isNotEmpty"), true},
		{cond("topic", "isEmpty"), true},
		{cond("assignee", "is", "none"), true},
		{cond("queue", "is", "3"), true},
		{cond("csatScore", "lessThan", "3"), true},
		{cond("csatScore", "greaterThan", "2"), false},
		{cond("csatScore", "is", "2"), true},
		{cond("hoursInStatus", "greaterThan", "72"), true},
		{cond("hoursInStatus", "lessThan", "72"), false},
		{cond("businessHours", "is", "outside"), true},
		{cond("orgPlan", "is", "enterprise"), true},
		{cond("customerLanguage", "is", "nb"), true},
	}
	for _, c := range cases {
		got, err := f.check(c.c)
		if err != nil || got != c.want {
			t.Errorf("%s %s %v: got %v (%v), want %v", c.c.Field, c.c.Op, c.c.Values, got, err, c.want)
		}
	}
	if _, err := f.check(cond("nothing", "is", "x")); err == nil {
		t.Error("an unknown field must be an error")
	}
	ok, _ := f.matches("any", []autoCondition{cond("status", "is", "closed"), cond("priority", "is", "high")})
	all, _ := f.matches("all", []autoCondition{cond("status", "is", "open"), cond("priority", "is", "low")})
	if !ok || all {
		t.Errorf("combinators: any=%v all=%v", ok, all)
	}
	f.csat = 0
	if got, _ := f.check(cond("csatScore", "lessThan", "3")); got {
		t.Error("no rating is not less than 3")
	}
}

func TestTriggerRunsInTransaction(t *testing.T) {
	e := newAutoEnv(t)
	var rule int64
	inTx(t, e.store, func(db DB) {
		rule = newRule(t, db, Automation{Name: "T1", Kind: "trigger", Event: "ticket.created",
			Conditions: []autoCondition{cond("subject", "contains", "ZZTRIG")}, Actions: []autoAction{{"setPriority", "urgent"}, {"addNote", "raised"}}})
	})
	lead := e.lead()
	status, out := lead.write("POST", "/api/tickets", map[string]any{"subject": "ZZTRIG please", "body": "Something is broken here", "customerId": 1, "queueId": 2, "priority": "low", "channel": "email", "tags": []int64{}})
	if status != 201 {
		t.Fatalf("create: %d %s", status, out)
	}
	if count(t, e, `SELECT COUNT(*) FROM tickets WHERE subject='ZZTRIG please' AND priority='urgent'`) != 1 {
		t.Error("the ticket made by the request carries the rule's change")
	}
	if runsOf(t, e, rule) != 1 || count(t, e, `SELECT COUNT(*) FROM automation_runs WHERE automation_id=? AND outcome='applied' AND changes LIKE '%urgent%'`, rule) != 1 {
		t.Error("expected one applied run that logs the priority change")
	}
	var runs Page[AutomationRun]
	if lead.get("/api/automation-runs?automation="+strconv.FormatInt(rule, 10), &runs) != 200 || len(runs.Items) != 1 || runs.Items[0].Changes[0].Field != "priority" {
		t.Errorf("run log: %+v", runs)
	}
	if e.observer().get("/api/automation-runs", nil) != 403 {
		t.Error("an observer may not read the run log")
	}
}

func TestTriggerFiresPerCausingRow(t *testing.T) {
	e := newAutoEnv(t)
	var rule, ticket int64
	inTx(t, e.store, func(db DB) {
		rule = newRule(t, db, Automation{Name: "T2", Kind: "trigger", Event: "message.customer", Actions: []autoAction{{"addNote", "seen"}}})
		ticket = makeTicket(t, db, "Two replies")
		must1(t, customerMessage(db, testNow, ticket, "first"))
		must1(t, customerMessage(db, testNow, ticket, "second"))
	})
	if n := runsOf(t, e, rule); n != 2 {
		t.Errorf("two customer messages give two runs, got %d", n)
	}
	inTx(t, e.store, func(db DB) {
		var cause int64
		must1(t, db.QueryRow(`SELECT MAX(id) FROM messages WHERE ticket_id=? AND author_kind='customer'`, ticket).Scan(&cause))
		must1(t, runTriggers(db, testNow, "message.customer", ticket, cause))
	})
	if n := runsOf(t, e, rule); n != 2 {
		t.Errorf("the same causing row runs the rule once, got %d", n)
	}
}

func TestAutomationDoesNotTriggerAutomation(t *testing.T) {
	e := newAutoEnv(t)
	var a, b, c int64
	inTx(t, e.store, func(db DB) {
		a = newRule(t, db, Automation{Name: "A", Kind: "trigger", Event: "ticket.created", Actions: []autoAction{{"setPriority", "high"}, {"addNote", "x"}, {"sendReply", "Hi"}}})
		b = newRule(t, db, Automation{Name: "B", Kind: "trigger", Event: "ticket.updated", Actions: []autoAction{{"addNote", "y"}}})
		c = newRule(t, db, Automation{Name: "C", Kind: "trigger", Event: "message.agent", Actions: []autoAction{{"addNote", "z"}}})
		makeTicket(t, db, "Chain")
	})
	if runsOf(t, e, a) != 1 || runsOf(t, e, b) != 0 || runsOf(t, e, c) != 0 {
		t.Errorf("runs a=%d b=%d c=%d, want 1 0 0", runsOf(t, e, a), runsOf(t, e, b), runsOf(t, e, c))
	}
}

func TestTimeRuleFiresOncePerPeriod(t *testing.T) {
	e := newAutoEnv(t)
	var rule, ticket int64
	mine := func() int {
		return count(t, e, `SELECT COUNT(*) FROM automation_runs WHERE automation_id=? AND ticket_id=?`, rule, ticket)
	}
	inTx(t, e.store, func(db DB) {
		rule = newRule(t, db, Automation{Name: "Time", Kind: "time", Conditions: []autoCondition{cond("status", "is", "pending"), cond("hoursInStatus", "greaterThan", "72")},
			Actions: []autoAction{{"addNote", "remind"}}})
		ticket = makeTicket(t, db, "Waiting")
		_, err := db.Exec(`UPDATE tickets SET status='pending',waiting_on='customer',status_since=? WHERE id=?`, stamp(testNow.Add(-80*time.Hour)), ticket)
		must1(t, err)
		must1(t, runScheduled(db, testNow))
	})
	if n := mine(); n != 1 {
		t.Fatalf("first pass: %d runs, want 1", n)
	}
	inTx(t, e.store, func(db DB) { must1(t, runScheduled(db, testNow.Add(time.Hour))) })
	if n := mine(); n != 1 {
		t.Errorf("the same status period runs once, got %d", n)
	}
	inTx(t, e.store, func(db DB) {
		_, err := db.Exec(`UPDATE tickets SET status_since=? WHERE id=?`, stamp(testNow.Add(-75*time.Hour)), ticket)
		must1(t, err)
		must1(t, runScheduled(db, testNow.Add(2*time.Hour)))
	})
	if n := mine(); n != 2 {
		t.Errorf("a new status period runs again, got %d", n)
	}
}

func onlyAgents(t *testing.T, e *env, n int, capacity int) []int64 {
	t.Helper()
	// No shift plan here: shifts_test.go has what a plan changes.
	_, err := e.store.db.Exec(`DELETE FROM shifts`)
	must1(t, err)
	_, err = e.store.db.Exec(`UPDATE tickets SET assignee_id=NULL`)
	must1(t, err)
	_, err = e.store.db.Exec(`UPDATE users SET availability='offline'`)
	must1(t, err)
	rows, err := e.store.db.Query(`SELECT id FROM users WHERE role_name='agent' AND active=1 ORDER BY id LIMIT ?`, n)
	must1(t, err)
	var ids []int64
	for rows.Next() {
		var id int64
		must1(t, rows.Scan(&id))
		ids = append(ids, id)
	}
	rows.Close()
	for _, id := range ids {
		_, err = e.store.db.Exec(`UPDATE users SET availability='online',capacity=? WHERE id=?`, capacity, id)
		must1(t, err)
	}
	if len(ids) < n {
		t.Fatalf("seed has only %d agents", len(ids))
	}
	return ids
}

func TestRoundRobinFairness(t *testing.T) {
	e := newAutoEnv(t)
	ids := onlyAgents(t, e, 3, 50)
	inTx(t, e.store, func(db DB) {
		for i := 0; i < 9; i++ {
			tk := makeTicket(t, db, "RR "+strconv.Itoa(i))
			who, ok, err := pickRoundRobin(db, testNow, 2)
			must1(t, err)
			if !ok {
				t.Fatal("somebody is eligible")
			}
			cur, _ := readCur(db, tk)
			_, err = assignAuto(db, testNow, autoRule{Name: "rr"}, tk, cur, who)
			must1(t, err)
		}
	})
	for _, id := range ids {
		if n := count(t, e, `SELECT COUNT(*) FROM tickets WHERE assignee_id=?`, id); n != 3 {
			t.Errorf("agent %d has %d tickets, want 3", id, n)
		}
	}
}

func TestRoundRobinRespectsCapacity(t *testing.T) {
	e := newAutoEnv(t)
	onlyAgents(t, e, 2, 1)
	inTx(t, e.store, func(db DB) {
		for i := 0; i < 2; i++ {
			tk := makeTicket(t, db, "Cap "+strconv.Itoa(i))
			who, ok, err := pickRoundRobin(db, testNow, 2)
			must1(t, err)
			if !ok {
				t.Fatalf("ticket %d: somebody is eligible", i)
			}
			cur, _ := readCur(db, tk)
			_, err = assignAuto(db, testNow, autoRule{Name: "rr"}, tk, cur, who)
			must1(t, err)
		}
		if _, ok, _ := pickRoundRobin(db, testNow, 2); ok {
			t.Error("both agents are at capacity: nobody is eligible")
		}
		// and as a rule: a skipped run, not a failure
		rule := newRule(t, db, Automation{Name: "RRrule", Kind: "trigger", Event: "ticket.created", Actions: []autoAction{{"assignRoundRobin", ""}}})
		makeTicket(t, db, "No room")
		var outcome string
		must1(t, db.QueryRow(`SELECT outcome FROM automation_runs WHERE automation_id=?`, rule).Scan(&outcome))
		if outcome != "skipped" {
			t.Errorf("outcome %q, want skipped", outcome)
		}
	})
}

func TestFailedActionRollsBackOnlyThatAutomation(t *testing.T) {
	e := newAutoEnv(t)
	var bad, good, ticket int64
	inTx(t, e.store, func(db DB) {
		bad = newRule(t, db, Automation{Name: "Bad", Kind: "trigger", Event: "ticket.created", Actions: []autoAction{{"setPriority", "urgent"}, {"setQueue", "9999"}}})
		good = newRule(t, db, Automation{Name: "Good", Kind: "trigger", Event: "ticket.created", Actions: []autoAction{{"addNote", "ok"}}})
		ticket = makeTicket(t, db, "Partial")
	})
	var outcome string
	must1(t, e.store.db.QueryRow(`SELECT outcome FROM automation_runs WHERE automation_id=?`, bad).Scan(&outcome))
	if outcome != "failed" {
		t.Errorf("bad rule: %q, want failed", outcome)
	}
	if count(t, e, `SELECT COUNT(*) FROM tickets WHERE id=? AND priority='normal'`, ticket) != 1 {
		t.Error("the failed rule's priority change is rolled back")
	}
	if runsOf(t, e, good) != 1 || count(t, e, `SELECT COUNT(*) FROM messages WHERE ticket_id=? AND body='ok'`, ticket) != 1 {
		t.Error("the next rule still ran and the ticket stands")
	}
}

func TestBulkRoundRobin(t *testing.T) {
	e := newAutoEnv(t)
	ids := onlyAgents(t, e, 2, 50)
	var tickets []int64
	inTx(t, e.store, func(db DB) {
		for i := 0; i < 4; i++ {
			tickets = append(tickets, makeTicket(t, db, "Bulk "+strconv.Itoa(i)))
		}
	})
	_, err := e.store.db.Exec(`UPDATE users SET availability='online' WHERE role_name='lead'`)
	must1(t, err)
	_ = ids
	status, out := e.lead().write("POST", "/api/tickets/bulk", map[string]any{"ids": tickets, "action": "roundRobin", "preview": true})
	if status != 200 {
		t.Fatalf("preview: %d %s", status, out)
	}
	if count(t, e, `SELECT COUNT(*) FROM tickets WHERE id IN (?,?,?,?) AND assignee_id IS NOT NULL`, tickets[0], tickets[1], tickets[2], tickets[3]) != 0 {
		t.Error("a preview writes nothing")
	}
	status, out = e.lead().write("POST", "/api/tickets/bulk", map[string]any{"ids": tickets, "action": "roundRobin"})
	if status != 200 {
		t.Fatalf("bulk: %d %s", status, out)
	}
	if n := count(t, e, `SELECT COUNT(*) FROM tickets WHERE id IN (?,?,?,?) AND assignee_id IS NOT NULL`, tickets[0], tickets[1], tickets[2], tickets[3]); n != 4 {
		t.Errorf("%d of 4 assigned", n)
	}
}

func TestAutomationLatency(t *testing.T) {
	if testing.Short() {
		t.Skip("mid seed")
	}
	s := seededStore(t, midSeed)
	var ticket int64
	inTx(t, s, func(db DB) {
		for i := 0; i < 3; i++ {
			_, err := insertAutomation(db, Automation{Name: "L" + strconv.Itoa(i), Kind: "trigger", Event: "message.customer", Combinator: "all", Active: true,
				Conditions: []autoCondition{cond("status", "isNot", "closed")}, Actions: []autoAction{{"addNote", "n"}}})
			must1(t, err)
		}
		must1(t, db.QueryRow(`SELECT id FROM tickets WHERE status='open' LIMIT 1`).Scan(&ticket))
	})
	began := time.Now()
	inTx(t, s, func(db DB) { must1(t, customerMessage(db, testNow, ticket, "hello")) })
	if d := time.Since(began); d > 500*time.Millisecond {
		t.Errorf("a message with three rules took %s", d)
	}
}

// newAutoEnv is a demo desk with the eleven seeded rules switched off, so a test sees only
// its own rules.
func newAutoEnv(t *testing.T) *env {
	t.Helper()
	e := newEnv(t)
	if _, err := e.store.db.Exec(`UPDATE automations SET active=0`); err != nil {
		t.Fatal(err)
	}
	return e
}

func TestAutomationRoutes(t *testing.T) {
	e := newAutoEnv(t)
	lead, agent := e.lead(), e.agent()
	var list Page[Automation]
	if lead.get("/api/automations", &list) != 200 || len(list.Items) != 11 {
		t.Fatalf("the seed has eleven rules, got %d", len(list.Items))
	}
	rule := map[string]any{"name": "J11 rule", "kind": "trigger", "event": "ticket.created", "combinator": "all",
		"conditions": []map[string]any{{"field": "subject", "op": "contains", "values": []string{"J11"}}},
		"actions":    []map[string]any{{"kind": "setPriority", "value": "urgent"}}}
	if status, _ := agent.write("POST", "/api/automations", rule); status != 403 {
		t.Errorf("an agent may not write rules: %d", status)
	}
	status, out := lead.write("POST", "/api/automations", rule)
	if status != 201 {
		t.Fatalf("create: %d %s", status, out)
	}
	var made Automation
	decodeInto(t, out, &made)
	bad := map[string]any{"name": "Bad time", "kind": "time", "combinator": "all", "conditions": []any{}, "actions": []map[string]any{{"kind": "addNote", "value": "x"}}}
	if status, out = lead.write("POST", "/api/automations", bad); status != 422 {
		t.Errorf("a time rule without hours: %d %s", status, out)
	}
	path := "/api/automations/" + strconv.FormatInt(made.ID, 10)
	if status, out = lead.write("PUT", path, map[string]any{"active": false, "version": made.Version}); status != 200 {
		t.Fatalf("switch off: %d %s", status, out)
	}
	if status, _ = lead.write("PUT", path, map[string]any{"active": true, "version": made.Version}); status != 409 {
		t.Errorf("a stale version: %d, want 409", status)
	}
	var one Automation
	if lead.get(path, &one) != 200 || one.Active || one.Version != made.Version+1 || len(one.Actions) != 1 {
		t.Errorf("rule after the switch: %+v", one)
	}
	if count(t, e, `SELECT COUNT(*) FROM klar_audit WHERE entity='automation' AND entity_id=?`, made.ID) != 2 {
		t.Error("create and switch are audited")
	}
}
