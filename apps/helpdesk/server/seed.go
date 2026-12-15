package main

import (
	"database/sql"
	"fmt"
	"math"
	"math/rand/v2"
	"strings"
	"time"
)

// seedSize sizes the synthetic company: fullSeed is the demo, smallSeed the tests and the
// browser files (COMMON 1.4).
type seedSize struct {
	Tickets   int
	Customers int
	Orgs      int
	Staff     int
}

var fullSeed = seedSize{Tickets: 30000, Customers: 9000, Orgs: 600, Staff: 16}

// midSeed is a tenth of the full seed on the same code path; only Go tests use it.
var midSeed = seedSize{Tickets: 3000, Customers: 900, Orgs: 60, Staff: 16}

// smallSeed: 150 tickets, at most 600 rows in any table, under a second.
var smallSeed = seedSize{Tickets: 150, Customers: 60, Orgs: 20, Staff: 12}

// Demo sign-ins, passwords `helpdesk-<role>-<n>` (README.md). Only these users have a
// password: every other seeded person has an empty hash and cannot sign in. The last one
// is deactivated.
var demoUsers = []struct {
	email, name, role, password string
	active                      int
}{
	{"agent@helpdesk.test", "Ada Lindqvist", "agent", "helpdesk-agent-1", 1},
	{"lead@helpdesk.test", "Leon Berg", "lead", "helpdesk-lead-1", 1},
	{"admin@helpdesk.test", "Alma Strand", "admin", "helpdesk-admin-1", 1},
	{"agent2@helpdesk.test", "Jonas Moen", "agent", "helpdesk-agent-2", 1},
	{"vidar.wold@helpdesk.test", "Vidar Wold", "agent", "helpdesk-agent-9", 0},
	{"observer@helpdesk.test", "Oda Viken", "observer", "helpdesk-observer-1", 1},
	{"editor@helpdesk.test", "Eirin Åsheim", "editor", "helpdesk-editor-1", 1},
}

// Queue membership of the demo users (plan section 2). Ada and Leon work the five open
// queues; Jonas also sits in the restricted one, and so does the administrator, who sees
// every queue anyway. Eirin writes macros and articles for Onboarding and Accounts only.
var demoMembers = map[string][]int{
	"agent@helpdesk.test":  {1, 2, 3, 4, 5},
	"agent2@helpdesk.test": {1, 2, 3, 4, 5, 6},
	"editor@helpdesk.test": {3, 4},
	"lead@helpdesk.test":   {1, 2, 3, 4, 5},
	"admin@helpdesk.test":  {1, 2, 3, 4, 5, 6},
}

var firstNames = strings.Fields("Anna Bjorn Camilla Daniel Elin Frode Greta Henrik Ida Jonas Kari Lars Maja Nils Olga Per Ragna Sigrid Tor Ulla Vidar Wenche Yngve Aase Birger Cathrine Dag Eva Finn Gro Hakon Ingrid Joar Karin Leif Mari Ole Randi Stein")
var lastNames = strings.Fields("Aasen Berg Dahl Eide Foss Gran Hagen Iversen Jensen Knutsen Lie Moen Nygaard Olsen Pedersen Rud Solberg Thorsen Ulven Vik Wold Haugen Lund Strand Bakken Solheim Brekke Myhre Engen Fjeld")
var orgWords = strings.Fields("Nordic Fjord Aurora Polar Cedar Summit Harbor Granite Lumen Vertex Atlas Birch Cobalt Delta Ember")
var orgKinds = strings.Fields("Logistics Retail Systems Energy Foods Media Health Marine Software Bank Labs Travel Works Group")

type topic struct {
	subject string
	queue   int // index into queueNames
	tags    []int
	detail  string
}

var queueNames = []string{"Billing", "Technical", "Onboarding", "Accounts and access", "Integrations", "Security and privacy"}
var queueNotes = []string{"Invoices, refunds and payment problems", "Bugs, outages and performance", "New customers getting started", "Logins, users and permissions", "Webhooks, the API and single sign-on", "Incidents and data requests: members only"}
var tagNames = []string{"bug", "feature-request", "vip", "refund", "outage", "how-to", "security", "billing-error", "onboarding", "churn-risk", "integration", "data-request"}
var tagColors = []string{"danger", "info", "warning", "neutral", "danger", "neutral", "warning", "warning", "success", "danger", "info", "neutral"}
var products = []string{"the billing portal", "the mobile app", "the API", "the dashboard", "single sign-on", "the export tool", "webhooks", "the invoice archive"}

var topics = []topic{
	{"I was charged twice for %s", 0, []int{3, 7}, "My card was charged **twice** this month."},
	{"Invoice is missing a VAT number", 0, []int{7}, "The latest invoice has no VAT number, our accountant cannot book it."},
	{"Please refund the unused seats", 0, []int{3}, "We removed 12 seats last week and would like a refund for the rest of the period."},
	{"Payment failed for %s", 0, []int{7}, "The payment page shows an error when I enter the card."},
	{"Can we pay by invoice instead of card?", 0, nil, "We would like to move to annual invoicing."},
	{"%s returns 500 errors", 1, []int{0, 10}, "Since this morning every call fails.\n\n```\nHTTP 500 Internal Server Error\n```"},
	{"%s is very slow today", 1, []int{0}, "Pages take more than ten seconds to load."},
	{"Data export from %s is empty", 1, []int{0, 11}, "I run the export and the file has only the header row."},
	{"Webhook deliveries stopped", 4, []int{4, 10}, "We have received **no** webhook events since 09:00."},
	{"Possible security issue in %s", 1, []int{6}, "I think a session stays valid after sign-out."},
	{"How do I get started with %s?", 2, []int{5, 8}, "We are new customers and need a short walk-through."},
	{"Import our customer list into %s", 2, []int{8, 11}, "We have a CSV with 4 000 rows. Which columns are required?"},
	{"Training session for new staff", 2, []int{8}, "Can someone run a one-hour session for our support team?"},
	{"Cannot sign in to %s", 3, []int{5}, "The password reset mail never arrives."},
	{"Add a new administrator", 3, []int{5}, "Please make our new colleague an administrator."},
	{"Single sign-on loops back to the login page", 3, []int{0, 10}, "After the identity provider step we land on the login page again."},
	{"Remove a former employee's access", 3, []int{6}, "Please deactivate this user today."},
	{"Quote for 200 additional seats", 0, []int{}, "We are growing and need a price for 200 more seats."},
	{"Renewal conditions for next year", 0, []int{9}, "We are considering alternatives, what can you offer on renewal?"},
	{"Feature request: %s should support Markdown", 1, []int{1}, "It would save us a lot of time."},
}

var agentReplies = []string{
	"Hi,\n\nThanks for getting in touch. I am looking into this now and will come back to you shortly.\n\nBest regards",
	"Hello,\n\nCould you tell us **which account** this concerns and when it started?\n\n- account name\n- time of the first error\n\nBest regards",
	"Hi,\n\nWe found the cause and have applied a fix. Please try again and tell us if it still fails.\n\nBest regards",
	"Hello,\n\nThis is explained in our [guide](https://docs.example.test/guide). I have also attached the steps below.\n\n1. Open settings\n2. Choose *Integrations*\n3. Save\n\nBest regards",
	"Hi,\n\nThe refund has been issued and should show on your statement within **3-5 days**.\n\nBest regards",
}
var customerFollowups = []string{
	"Thanks, that did not help. It still fails.",
	"Works now, thank you for the quick answer!",
	"Here is the information you asked for. Let me know if you need more.",
	"Any news? This is blocking our team.",
	"Can you also check the other account we have?",
}
var internalNotes = []string{
	"Checked the logs: the failing calls all come from one region.",
	"Customer is on the *Enterprise* plan. Handle with care.",
	"Waiting for engineering, see the incident channel.",
	"Duplicate of an earlier ticket from the same organisation.",
}

var slaDefaults = []struct {
	priority        string
	first, resolves int
}{{"low", 1440, 10080}, {"normal", 480, 4320}, {"high", 120, 1440}, {"urgent", 30, 240}}

// seedDemo fills an empty database with the synthetic company, relative to today. It does
// nothing when the database already has users, and it is deterministic: the same today and
// size give the same rows.
func seedDemo(store *Store, today time.Time, cfg seedSize) error {
	if isEmpty, err := store.empty(); err != nil || !isEmpty {
		if err == nil {
			err = seedMissingAreas(store, today, cfg)
		}
		return err
	}
	now := today
	rng := rand.New(rand.NewPCG(20260101, 7))
	tx, err := store.db.Begin()
	if err != nil {
		return err
	}
	defer tx.Rollback()
	ts := func(t time.Time) string { return t.UTC().Format(timeLayout) }
	must := func(res sql.Result, err error) {
		if err != nil {
			panic(err)
		}
	}
	var seedErr error
	func() {
		defer func() {
			if r := recover(); r != nil {
				seedErr = fmt.Errorf("seed: %v", r)
			}
		}()
		// Staff.
		for i, u := range demoUsers {
			h, e := hashPassword(u.password)
			if e != nil {
				panic(e)
			}
			must(tx.Exec(`INSERT INTO users(id,email,name,role,role_name,password_hash,active,created_at) VALUES(?,?,?,'agent',?,?,?,?)`, i+1, u.email, u.name, u.role, h, u.active, ts(now.AddDate(-2, 0, 0))))
		}
		var agentIDs []int64
		agentIDs = append(agentIDs, 1, 4)
		for i := len(demoUsers); i < cfg.Staff; i++ {
			name := firstNames[(i*7)%len(firstNames)] + " " + lastNames[(i*11+3)%len(lastNames)]
			role := "agent"
			if i%9 == 0 {
				role = "lead"
			}
			email := fmt.Sprintf("%s.%d@helpdesk.test", strings.ToLower(strings.ReplaceAll(name, " ", ".")), i+1)
			must(tx.Exec(`INSERT INTO users(id,email,name,role,role_name,password_hash,created_at) VALUES(?,?,?,'agent',?,?,?)`, i+1, email, name, role, "", ts(now.AddDate(-1, -i%10, 0))))
			agentIDs = append(agentIDs, int64(i+1))
		}
		for i, q := range queueNames {
			must(tx.Exec(`INSERT INTO queues(id,name,description,restricted) VALUES(?,?,?,?)`, i+1, q, queueNotes[i], boolInt(i == len(queueNames)-1)))
		}
		// Queue membership: the demo users as above, every other staff member in the open queues.
		for i, u := range demoUsers {
			for _, q := range demoMembers[u.email] {
				must(tx.Exec(`INSERT INTO queue_members(queue_id,user_id) VALUES(?,?)`, q, i+1))
			}
		}
		for i := len(demoUsers); i < cfg.Staff; i++ {
			for q := 1; q <= len(queueNames)-1; q++ {
				must(tx.Exec(`INSERT INTO queue_members(queue_id,user_id) VALUES(?,?)`, q, i+1))
			}
			if i == len(demoUsers) { // the third member of the restricted queue (with Leon and Alma)
				must(tx.Exec(`INSERT INTO queue_members(queue_id,user_id) VALUES(?,?)`, len(queueNames), i+1))
			}
		}
		for i, t := range tagNames {
			must(tx.Exec(`INSERT INTO tags(id,name,color) VALUES(?,?,?)`, i+1, t, tagColors[i]))
		}
		for _, p := range slaDefaults {
			must(tx.Exec(`INSERT INTO sla_policies(priority,first_response_minutes,resolution_minutes) VALUES(?,?,?)`, p.priority, p.first, p.resolves))
		}
		if err := seedTopics(tx); err != nil {
			panic(err)
		}
		// Organisations and customers.
		// Four draws keep the seed's random sequence; free and team are now standard (S7).
		plans := []string{"standard", "standard", "business", "enterprise"}
		for i := 0; i < cfg.Orgs; i++ {
			name := fmt.Sprintf("%s %s", orgWords[i%len(orgWords)], orgKinds[(i/len(orgWords))%len(orgKinds)])
			if i >= len(orgWords)*len(orgKinds) {
				name = fmt.Sprintf("%s %d", name, i) // the number keeps repeated names unique
			}
			domain := strings.ToLower(strings.ReplaceAll(name, " ", "-")) + ".example.test"
			must(tx.Exec(`INSERT INTO organisations(id,name,plan,domain) VALUES(?,?,?,?)`, i+1, name, plans[rng.IntN(len(plans))], domain))
		}
		orgDomain := func(id int) string {
			var d string
			_ = tx.QueryRow(`SELECT domain FROM organisations WHERE id=?`, id).Scan(&d)
			return d
		}
		domains := map[int]string{}
		type cust struct {
			id   int
			name string
			lang string
		}
		customers := make([]cust, 0, cfg.Customers)
		var topCustomers []cust
		topOrgs := cfg.Orgs / 20
		if topOrgs < 1 {
			topOrgs = 1
		}
		for i := 0; i < cfg.Customers; i++ {
			org := 1 + rng.IntN(cfg.Orgs)
			if domains[org] == "" {
				domains[org] = orgDomain(org)
			}
			name := firstNames[rng.IntN(len(firstNames))] + " " + lastNames[rng.IntN(len(lastNames))]
			if i == 0 { // edge case: a 120-character name
				name = strings.Repeat("Bjorn Odegard-Saether ", 6)[:119] + "r"
			}
			email := fmt.Sprintf("%s.%d@%s", strings.ToLower(strings.ReplaceAll(name, " ", ".")), i+1, domains[org])
			if i == 0 {
				email = fmt.Sprintf("long.name.%d@%s", i+1, domains[org])
			}
			lang := "en"
			if rng.IntN(100) < 45 {
				lang = "nb"
			}
			must(tx.Exec(`INSERT INTO customers(id,org_id,name,email,phone,language,created_at) VALUES(?,?,?,?,?,?,?)`,
				i+1, org, name, email, fmt.Sprintf("+47 %d%07d", 4+rng.IntN(6), rng.IntN(10000000)), lang, ts(now.Add(-time.Duration(rng.IntN(500*24))*time.Hour))))
			customers = append(customers, cust{i + 1, name, lang})
			if org <= topOrgs {
				topCustomers = append(topCustomers, cust{i + 1, name, lang})
			}
		}
		// Tickets with messages.
		insTicket, e := tx.Prepare(`INSERT INTO tickets(id,subject,status,priority,queue_id,assignee_id,customer_id,channel,created_at,updated_at,first_response_due,resolution_due,first_responded_at,resolved_at,version,csat,csat_comment,type,topic_id) VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`)
		if e != nil {
			panic(e)
		}
		insMsg, e := tx.Prepare(`INSERT INTO messages(ticket_id,author_kind,author_id,author_name,internal,body,created_at) VALUES(?,?,?,?,?,?,?)`)
		if e != nil {
			panic(e)
		}
		insTag, e := tx.Prepare(`INSERT OR IGNORE INTO ticket_tags(ticket_id,tag_id) VALUES(?,?)`)
		if e != nil {
			panic(e)
		}
		staffName := func(id int64) string {
			if id <= int64(len(demoUsers)) {
				return demoUsers[id-1].name
			}
			i := int(id) - 1
			return firstNames[(i*7)%len(firstNames)] + " " + lastNames[(i*11+3)%len(lastNames)]
		}
		channels := []string{"email", "web", "chat", "phone"}
		sampler := newArrivalSampler(now)
		breachedTarget := cfg.Tickets / 120 // breached and unassigned at the seed instant
		if breachedTarget < 3 {
			breachedTarget = 3
		}
		policy := map[string][2]int{}
		for _, p := range slaDefaults {
			policy[p.priority] = [2]int{p.first, p.resolves}
		}
		minutes := func(m float64) time.Duration { return time.Duration(m * float64(time.Minute)) }
		minTime := func(a, b time.Time) time.Time {
			if a.Before(b) {
				return a
			}
			return b
		}
		for n := 1; n <= cfg.Tickets; n++ {
			created := sampler.sample(rng)
			forced := n <= breachedTarget
			if forced {
				created = now.Add(-time.Duration(4*24*60+rng.IntN(5*24*60)) * time.Minute)
			}
			ageDays := now.Sub(created).Hours() / 24
			roll := rng.Float64()
			var status string
			switch {
			case ageDays > 14:
				status = pick(roll, []float64{0.9630, 0.9720, 0.9820}, []string{"closed", "solved", "open", "pending"})
			case ageDays > 3:
				status = pick(roll, []float64{0.50, 0.60, 0.80, 0.97}, []string{"closed", "solved", "open", "pending", "new"})
			default:
				status = pick(roll, []float64{0.10, 0.48, 0.73, 0.93}, []string{"new", "open", "pending", "solved", "closed"})
			}
			if forced {
				status = "new"
			}
			prio := pick(rng.Float64(), []float64{0.15, 0.75, 0.95}, []string{"low", "normal", "high", "urgent"})
			ticketType := pick(rng.Float64(), []float64{0.62, 0.90, 0.98}, []string{"question", "incident", "task", "problem"})
			// Heavy organisations: 40 % of the tickets come from the top 5 % of them.
			var cu cust
			if rng.Float64() < 0.4 && len(topCustomers) > 0 {
				cu = topCustomers[rng.IntN(len(topCustomers))]
			} else {
				cu = customers[rng.IntN(len(customers))]
			}
			topicIdx := rng.IntN(len(topicDefs))
			td := topicDefs[topicIdx]
			queueID := td.Queue
			if rng.Float64() < 0.15 { // 15 % sit in a queue that does not fit their reason
				queueID = 1 + rng.IntN(len(queueNames)-1)
			}
			if forced && queueID == 6 {
				queueID = 1
			}
			subject := td.Subjects[rng.IntN(len(td.Subjects))]
			opening := td.Opening
			if cu.lang == "nb" {
				opening = td.OpeningNb
			}
			slot := fmt.Sprintf("INV-%d", 2000+rng.IntN(900))
			if strings.Contains(subject, "%s") {
				subject = fmt.Sprintf(subject, slot)
			}
			if strings.Contains(opening, "%s") {
				opening = fmt.Sprintf(opening, slot)
			}
			tp := topic{subject: subject, queue: queueID - 1, detail: opening}
			for _, g := range td.Tags {
				tp.tags = append(tp.tags, g-1)
			}
			var topicVal any = topicID(topicIdx)
			if (status == "new" || status == "open" || status == "pending") && rng.Float64() < 0.10 {
				topicVal = nil // no reason yet: the assistant has something to propose
			}
			pol := policy[prio]
			frDue := created.Add(minutes(float64(pol[0])))
			rDue := created.Add(minutes(float64(pol[1])))
			var firstResp, resolved *time.Time
			if status != "new" {
				t := minTime(created.Add(minutes(float64(pol[0])*(0.05+1.6*rng.Float64()))), now.Add(-time.Minute))
				if t.Before(created) {
					t = created
				}
				firstResp = &t
			}
			if status == "solved" || status == "closed" {
				t := minTime(created.Add(minutes(float64(pol[1])*(0.1+1.5*rng.Float64()))), now.Add(-time.Minute))
				if firstResp != nil && t.Before(*firstResp) {
					t = firstResp.Add(time.Minute)
				}
				resolved = &t
			}
			var assignee any
			if (status != "new" || rng.IntN(10) < 3) && !forced {
				assignee = agentIDs[rng.IntN(len(agentIDs))]
				if queueID == 6 { // only the three members of the restricted queue work it
					assignee = []int64{3, 8}[rng.IntN(2)]
				}
			}
			// Messages: customer first, then agent and customer turns, internal notes between.
			type msg struct {
				kind     string
				author   any
				name     string
				internal int
				body     string
				at       time.Time
			}
			intro := fmt.Sprintf("Hello,\n\n%s\n\nThanks,\n%s", tp.detail, cu.name)
			msgs := []msg{{"customer", cu.id, cu.name, 0, intro, created}}
			end := now
			if resolved != nil {
				end = *resolved
			}
			if firstResp != nil {
				ag := assignee
				if ag == nil {
					ag = agentIDs[rng.IntN(len(agentIDs))]
				}
				agID := ag.(int64)
				msgs = append(msgs, msg{"agent", agID, staffName(agID), 0, agentReplies[rng.IntN(len(agentReplies))], *firstResp})
				extra := rng.IntN(5)
				if cfg.Tickets < 500 {
					extra = rng.IntN(2) // the small seed keeps every table under 600 rows
				}
				span := end.Sub(*firstResp)
				if span < 0 {
					span = 0
				}
				for i := 1; i <= extra; i++ {
					at := firstResp.Add(span * time.Duration(i) / time.Duration(extra+1))
					switch {
					case i%3 == 0:
						msgs = append(msgs, msg{"agent", agID, staffName(agID), 1, internalNotes[rng.IntN(len(internalNotes))], at})
					case i%2 == 1:
						msgs = append(msgs, msg{"customer", cu.id, cu.name, 0, customerFollowups[rng.IntN(len(customerFollowups))], at})
					default:
						msgs = append(msgs, msg{"agent", agID, staffName(agID), 0, agentReplies[rng.IntN(len(agentReplies))], at})
					}
				}
			}
			updated := msgs[len(msgs)-1].at
			if resolved != nil && resolved.After(updated) {
				updated = *resolved
			}
			var csat any
			comment := ""
			if resolved != nil && rng.IntN(100) < 45 {
				csat = 1 + int(pickScore(rng.Float64()))
				if csat.(int) <= 2 {
					comment = "Took too long."
				} else if csat.(int) == 5 && rng.IntN(3) == 0 {
					comment = "Great help, thanks."
				}
			}
			opt := func(t *time.Time) any {
				if t == nil {
					return nil
				}
				return ts(*t)
			}
			must(insTicket.Exec(n, subject, status, prio, tp.queue+1, assignee, cu.id, pick(rng.Float64(), []float64{0.55, 0.75, 0.90}, channels),
				ts(created), ts(updated), ts(frDue), ts(rDue), opt(firstResp), opt(resolved), 1+len(msgs)/3, csat, comment, ticketType, topicVal))
			for _, m := range msgs {
				must(insMsg.Exec(n, m.kind, m.author, m.name, m.internal, m.body, ts(m.at)))
			}
			for _, g := range tp.tags {
				must(insTag.Exec(n, g+1))
			}
			if rng.IntN(25) == 0 {
				must(insTag.Exec(n, 3)) // vip
			}
		}
		// Macros.
		type macro struct {
			name, body, status, prio string
			tag                      any
			me, internal             int
		}
		for _, m := range []macro{
			{"Acknowledge", "Hi {{customer.name}},\n\nThanks for contacting us. I am on it and will update you soon.\n\n{{agent.name}}", "open", "", nil, 1, 0},
			{"Ask for details", "Hi {{customer.name}},\n\nCould you send us the **exact time** and a screenshot of the problem?\n\n{{agent.name}}", "pending", "", nil, 0, 0},
			{"Refund issued", "Hi {{customer.name}},\n\nYour refund has been issued. It should arrive within 3-5 days.\n\n{{agent.name}}", "solved", "", 4, 0, 0},
			{"Escalate to engineering", "Escalated ticket #{{ticket.id}} to engineering. Customer waits.", "open", "high", 1, 0, 1},
			{"Duplicate", "Hi {{customer.name}},\n\nThis is a duplicate of an earlier request, so we close it here.\n\n{{agent.name}}", "solved", "", nil, 0, 0},
			{"Password reset help", "Hi {{customer.name}},\n\nUse *Forgot password* on the sign-in page. The mail arrives within a minute.\n\n{{agent.name}}", "pending", "", 6, 1, 0},
		} {
			must(tx.Exec(`INSERT INTO macros(name,body,set_status,set_priority,add_tag_id,assign_to_me,internal,updated_at) VALUES(?,?,?,?,?,?,?,?)`,
				m.name, m.body, m.status, m.prio, m.tag, m.me, m.internal, ts(now)))
		}
		// Saved views.
		for _, v := range []struct {
			owner  int
			name   string
			query  string
			shared int
		}{
			{2, "Breached SLA", "sla=breached&sort=due&dir=asc", 1},
			{2, "Unassigned and new", "assignee=none&status=new,open&sort=created&dir=asc", 1},
			{2, "Urgent and high", "priority=urgent,high&status=new,open,pending&sort=due&dir=asc", 1},
			{1, "My queue", "assignee=me&status=new,open,pending&sort=due&dir=asc", 0},
			{1, "Waiting on customer", "assignee=me&status=pending&sort=updated&dir=desc", 0},
		} {
			must(tx.Exec(`INSERT INTO saved_views(owner_id,name,query,shared,created_at) VALUES(?,?,?,?,?)`, v.owner, v.name, v.query, v.shared, ts(now)))
		}
		must(tx.Exec(`UPDATE tickets SET org_id=(SELECT org_id FROM customers WHERE customers.id=tickets.customer_id)`))
		breached := cfg.Tickets / 120
		if breached < 3 {
			breached = 3
		}
		if err := seedFinish(tx, rng, now, cfg, breached); err != nil {
			panic(err)
		}
		if err := seedSla(tx, now); err != nil {
			panic(err)
		}
		// Plan, due times, states and day buckets come from the same functions the
		// handlers call (slice S8).
		if err := backfillDerived(tx, now); err != nil {
			panic(err)
		}
		for _, a := range []string{"core", "tickets"} {
			must(tx.Exec(`INSERT INTO seed_areas(name,version,at) VALUES(?,?,?)`, a, map[string]int{"core": 1, "tickets": ticketsSeedVersion}[a], ts(now)))
		}
		// A little history so the audit screen has content on first start.
		for i := 0; i < 240; i++ {
			actor := agentIDs[rng.IntN(len(agentIDs))]
			tid := 1 + rng.IntN(cfg.Tickets)
			at := now.Add(-time.Duration(rng.IntN(14*24*60)) * time.Minute)
			must(tx.Exec(`INSERT INTO audit_log(at,user_id,user_name,action,entity,entity_id,summary) VALUES(?,?,?,?,?,?,?)`,
				ts(at), actor, staffName(actor), "ticket.update", "ticket", tid, "Ticket updated"))
		}
	}()
	if seedErr != nil {
		return seedErr
	}
	return tx.Commit()
}

// pick chooses the label whose cumulative threshold the roll falls under; the last label is the rest.
func pick(roll float64, cuts []float64, labels []string) string {
	for i, c := range cuts {
		if roll < c {
			return labels[i]
		}
	}
	return labels[len(labels)-1]
}

// pickScore returns 0..4 (CSAT 1..5) with a bias toward satisfied customers.
func pickScore(r float64) float64 {
	cuts := []float64{0.07, 0.15, 0.30, 0.55}
	for i, c := range cuts {
		if r < c {
			return float64(i)
		}
	}
	return math.Min(4, 4)
}
