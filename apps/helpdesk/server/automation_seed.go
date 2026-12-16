package main

import (
	"encoding/json"
	"math/rand/v2"
	"strconv"
	"time"
)

// The seed area "automations": the eleven rules of plan F4 and 60 days of runs (11 / 4 000
// on the full seed, 11 / 400 mid, 11 / 60 small). The runs are history made for the demo;
// they do not touch the tickets.

func init() {
	extraSeedAreas = append(extraSeedAreas, seedArea{name: "automations", version: 1, run: seedAutomations})
}

func cond(field, op string, values ...string) autoCondition {
	return autoCondition{Field: field, Op: op, Values: values}
}

func seedAutomations(db DB, now time.Time, cfg seedSize) error {
	for _, t := range []struct{ name, color string }{{"norsk", "info"}, {"follow-up", "warning"}, {"vip", "warning"}} {
		if _, err := db.Exec(`INSERT OR IGNORE INTO tags(name,color) VALUES(?,?)`, t.name, t.color); err != nil {
			return err
		}
	}
	id := func(table, name string) string {
		var n int64
		if err := db.QueryRow(`SELECT id FROM `+table+` WHERE name=?`, name).Scan(&n); err != nil {
			return "0"
		}
		return strconv.FormatInt(n, 10)
	}
	billing, technical := id("queues", "Billing"), id("queues", "Technical")
	vip, norsk, followUp := id("tags", "vip"), id("tags", "norsk"), id("tags", "follow-up")
	created := func(name, desc, comb string, c []autoCondition, a ...autoAction) Automation {
		return Automation{Name: name, Description: desc, Kind: "trigger", Event: "ticket.created", Combinator: comb, Conditions: c, Actions: a, Active: true}
	}
	timed := func(name, desc string, c []autoCondition, a ...autoAction) Automation {
		return Automation{Name: name, Description: desc, Kind: "time", Combinator: "all", Conditions: c, Actions: a, Active: true}
	}
	rules := []Automation{
		created("Urgent words raise priority", "Subjects with urgent words become urgent and the leads are told.", "any",
			[]autoCondition{cond("subject", "contains", "urgent", "outage", "asap", "haster")},
			autoAction{"setPriority", "urgent"}, autoAction{"notify", "leads"}),
		created("Billing words go to Billing", "Invoice and payment words route the ticket to Billing.", "any",
			[]autoCondition{cond("subject", "contains", "invoice", "refund", "payment", "faktura", "betaling")},
			autoAction{"setQueue", billing}),
		created("Enterprise customers get vip", "Tickets of enterprise organisations are tagged vip.", "all",
			[]autoCondition{cond("orgPlan", "is", "enterprise")}, autoAction{"addTag", vip}),
		created("Auto-reply outside business hours", "A reply in the customer's language when the desk is closed.", "all",
			[]autoCondition{cond("businessHours", "is", "outside")},
			autoAction{"sendReply", "Hello {{customer.firstName}}, thank you for writing. The desk is closed right now; we answer when it opens. Ticket #{{ticket.id}}.||Hei {{customer.firstName}}, takk for at du skrev. Support er stengt nå, og vi svarer når vi åpner. Sak #{{ticket.id}}."}),
		created("Round robin in Technical", "New unassigned Technical tickets go to the agent with the fewest.", "all",
			[]autoCondition{cond("queue", "is", technical), cond("assignee", "is", "none")}, autoAction{"assignRoundRobin", ""}),
		timed("Pending 72 hours: remind", "A reminder to the customer after three days of silence.",
			[]autoCondition{cond("status", "is", "pending"), cond("hoursInStatus", "greaterThan", "72")},
			autoAction{"sendReply", "Hello {{customer.firstName}}, we are still waiting for your answer on #{{ticket.id}}.||Hei {{customer.firstName}}, vi venter fortsatt på svaret ditt på sak #{{ticket.id}}."}),
		timed("Pending 7 days: solve", "A ticket nobody answered for a week is solved, with a note.",
			[]autoCondition{cond("status", "is", "pending"), cond("hoursInStatus", "greaterThan", "168")},
			autoAction{"setStatus", "solved"}, autoAction{"addNote", "Solved by automation: no answer for 7 days."}),
		timed("Solved 4 days: close", "A solved ticket is closed after four days.",
			[]autoCondition{cond("status", "is", "solved"), cond("hoursInStatus", "greaterThan", "96")}, autoAction{"setStatus", "closed"}),
		{Name: "Bad rating: tell the leads", Description: "A rating of 2 or less notifies the leads and tags follow-up.", Kind: "trigger", Event: "csat.received", Combinator: "all",
			Conditions: []autoCondition{cond("csatScore", "lessThan", "3")}, Actions: []autoAction{{"notify", "leads"}, {"addTag", followUp}}, Active: true},
		{Name: "SLA at risk: tell the assignee", Description: "The assignee is notified when a clock is about to run out.", Kind: "trigger", Event: "sla.atRisk", Combinator: "all",
			Conditions: []autoCondition{}, Actions: []autoAction{{"notify", "assignee"}}, Active: true},
		created("Norwegian customers get norsk", "Customers who write in Norwegian are tagged norsk.", "all",
			[]autoCondition{cond("customerLanguage", "is", "nb")}, autoAction{"addTag", norsk}),
	}
	for _, r := range rules {
		if _, err := insertAutomation(db, r); err != nil {
			return err
		}
	}
	return seedAutomationRuns(db, now, cfg, len(rules))
}

func seedAutomationRuns(db DB, now time.Time, cfg seedSize, rules int) error {
	total := map[int]int{150: 60, 3000: 400}[cfg.Tickets]
	if total == 0 {
		total = 4000
	}
	rng := rand.New(rand.NewPCG(22, uint64(cfg.Tickets)))
	// what each rule changes, as the run log shows it
	changes := [][]autoChange{
		{{"priority", "normal", "urgent"}, {"notify", "", "Leon Berg"}},
		{{"queue", "Technical", "Billing"}},
		{{"tag", "", "vip"}},
		{{"reply", "", "Hello, thank you for writing. The desk is closed right now."}},
		{{"assignee", "none", "Ada Moen"}},
		{{"reply", "", "Hello, we are still waiting for your answer."}},
		{{"status", "pending", "solved"}, {"note", "", "Solved by automation: no answer for 7 days."}},
		{{"status", "solved", "closed"}},
		{{"notify", "", "Leon Berg"}, {"tag", "", "follow-up"}},
		{{"notify", "", "Ada Moen"}},
		{{"tag", "", "norsk"}},
	}
	weights := []int{6, 9, 8, 14, 18, 7, 5, 22, 2, 6, 12}
	counts, last := make([]int, rules), make([]string, rules)
	for i := 0; i < total; i++ {
		roll, rule := rng.IntN(130), 0
		for k, w := range weights {
			if roll < w {
				rule = k
				break
			}
			roll -= w
		}
		age := time.Duration(rng.IntN(60*24*60)) * time.Minute
		if i < 12 {
			age = time.Duration(rng.IntN(20*60)) * time.Minute // a dozen runs since yesterday
		}
		at := stamp(now.Add(-age))
		outcome, detail, ch := "applied", "", changes[rule]
		switch {
		case rule == 4 && rng.IntN(9) == 0:
			outcome, detail, ch = "skipped", "Nobody is available in the queue.", nil
		case rng.IntN(60) == 0:
			outcome, detail, ch = "failed", "The ticket was changed by someone else while the rule ran.", nil
		}
		raw, _ := json.Marshal(append([]autoChange{}, ch...))
		ticket := 1 + rng.IntN(cfg.Tickets)
		if _, err := db.Exec(`INSERT INTO automation_runs(automation_id,ticket_id,at,outcome,detail,changes,period_key) VALUES(?,?,?,?,?,?,?)`,
			rule+1, ticket, at, outcome, detail, string(raw), "seed:"+strconv.Itoa(i)); err != nil {
			return err
		}
		counts[rule]++
		if at > last[rule] {
			last[rule] = at
		}
	}
	for k := range counts {
		if _, err := db.Exec(`UPDATE automations SET run_count=?,last_run_at=? WHERE id=?`, counts[k], last[k], k+1); err != nil {
			return err
		}
	}
	return nil
}
