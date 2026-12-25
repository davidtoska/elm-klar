package main

import (
	"database/sql"
	"math/rand/v2"
	"time"
)

// Area 8 of the seed (plan 3.4): the status page of Brygga Commerce, 9 components in 3 groups linked to
// services, 70 posts over the last 90 days (8 of them follow resolved incidents of area 7, 7 are completed
// maintenance, one is a planned maintenance a day ahead), and the maintenance of every silence of area 5 that
// is on the status page and not over (plan 3.2). No incident is open for the public.

type seedComponent struct {
	group, name, description string
	services                 []string
}

var seedComponents = []seedComponent{
	{"Shopping", "Web shop", "Browsing, search and product pages.", []string{"storefront-web", "catalog", "search", "recommendations", "image-proxy"}},
	{"Shopping", "Cart and checkout", "Filling the basket and placing an order.", []string{"cart", "checkout", "pricing"}},
	{"Shopping", "Sign-in", "Customer sign-in, including BankID.", []string{"auth", "accounts", "bankid-gateway", "api-gateway"}},
	{"Payments", "Card payments", "Paying by card.", []string{"payments", "card-acquirer", "fraud-scoring"}},
	{"Payments", "Invoices", "Invoice payment and documents for business customers.", []string{"invoicing", "ledger-sync"}},
	{"Payments", "Orders", "Order history and order changes.", []string{"orders", "orders-db"}},
	{"Delivery", "Shipping", "Delivery options, labels and tracking.", []string{"shipping", "inventory"}},
	{"Delivery", "Messages", "Order emails and text messages.", []string{"notifications", "email-worker", "sms-gateway"}},
	{"Delivery", "Partner integrations", "Webhooks and feeds for partners.", []string{"webhooks", "event-bus", "task-queue"}},
}

var seedStatusTexts = map[string][2]string{
	"investigating": {"We are looking into reports of problems.", "Vi undersøker meldinger om problemer."},
	"identified":    {"We found the cause and are working on a fix.", "Vi har funnet årsaken og jobber med en løsning."},
	"monitoring":    {"A fix is in place. We are watching the result.", "En løsning er på plass. Vi følger med."},
	"resolved":      {"This is resolved. Thank you for your patience.", "Dette er løst. Takk for tålmodigheten."},
}

func seedStatusPage(tx *sql.Tx, rng *rand.Rand, now time.Time, size seedSize) error {
	if _, err := tx.Exec(`INSERT INTO status_page(id,title,intro_md) VALUES(1,'Brygga Commerce status',?)`,
		"Live status for the shop and payments of **Brygga Commerce**. Planned work is listed below. This is a demo with made-up data."); err != nil {
		return err
	}
	var author, sys int64
	_ = tx.QueryRow(`SELECT id FROM users WHERE role IN('comms','admin') AND name<>'System' ORDER BY role='comms' DESC,id LIMIT 1`).Scan(&author)
	if sys, _ = systemUser(tx); sys == 0 {
		sys = author
	}
	var compIDs []int64
	for i, c := range seedComponents {
		res, err := tx.Exec(`INSERT INTO status_components(position,group_name,name,description) VALUES(?,?,?,?)`, i+1, c.group, c.name, c.description)
		if err != nil {
			return err
		}
		id, _ := res.LastInsertId()
		compIDs = append(compIDs, id)
		for _, key := range c.services {
			if _, err = tx.Exec(`INSERT INTO status_component_services(component_id,service_id) SELECT ?,id FROM services WHERE key=?`, id, key); err != nil {
				return err
			}
		}
	}
	post := func(incident any, kind, title string, comp []int64, impact string, start time.Time, length time.Duration, states []string, final string) error {
		end := start.Add(length)
		res, err := tx.Exec(`INSERT INTO status_posts(incident_id,kind,title,state,impact,starts_at,ends_at,created_by) VALUES(?,?,?,?,?,?,?,?)`,
			incident, kind, title, final, impact, stamp(start), stamp(end), author)
		if err != nil {
			return err
		}
		id, _ := res.LastInsertId()
		if err = setPostComponents(tx, id, comp); err != nil {
			return err
		}
		for k, st := range states {
			at := start.Add(length * time.Duration(k) / time.Duration(len(states)))
			text := seedStatusTexts[st][0]
			if kind == "maintenance" {
				text = maintenanceText(st)
			}
			if _, err = tx.Exec(`INSERT INTO status_updates(post_id,at,state,body_md,author_id) VALUES(?,?,?,?,?)`, id, stamp(at), st, text, author); err != nil {
				return err
			}
		}
		return nil
	}
	flow := []string{"investigating", "identified", "monitoring", "resolved"}
	compOf := func(service string) []int64 {
		for i, c := range seedComponents {
			for _, k := range c.services {
				if k == service {
					return []int64{compIDs[i]}
				}
			}
		}
		return nil
	}
	linked := 0
	rows, err := tx.Query(`SELECT i.id,i.title,i.severity,i.opened_at,i.resolved_at,s.key FROM incidents i JOIN services s ON s.id=i.service_id
WHERE i.status='resolved' AND i.resolved_at IS NOT NULL AND i.number<1008 ORDER BY i.number`)
	if err != nil {
		return err
	}
	type inc struct {
		id                                  int64
		title, sev, opened, resolved, svcID string
	}
	var incs []inc
	for rows.Next() {
		var x inc
		if err = rows.Scan(&x.id, &x.title, &x.sev, &x.opened, &x.resolved, &x.svcID); err != nil {
			rows.Close()
			return err
		}
		incs = append(incs, x)
	}
	rows.Close()
	for _, x := range incs {
		comp := compOf(x.svcID)
		if comp == nil {
			continue
		}
		a, b := parseStamp(x.opened), parseStamp(x.resolved)
		if err = post(x.id, "incident", x.title, comp, defaultImpact(x.sev), a, b.Sub(a), flow, "resolved"); err != nil {
			return err
		}
		linked++
	}
	impacts := []string{"degraded", "degraded", "degraded", "degraded", "partial", "partial", "major"}
	titles := []string{"Slow responses", "Some requests fail", "Delays in processing", "Errors for a share of customers", "Intermittent timeouts"}
	for n := linked; n < 62; n++ {
		comp := []int64{compIDs[rng.IntN(len(compIDs))]}
		start := now.Add(-time.Duration(5+rng.IntN(86*24)) * time.Hour).Truncate(time.Minute)
		length := time.Duration(15+rng.IntN(200)) * time.Minute
		if err = post(nil, "incident", titles[rng.IntN(len(titles))]+": "+seedComponents[int(comp[0])-int(compIDs[0])].name, comp,
			impacts[rng.IntN(len(impacts))], start, length, flow, "resolved"); err != nil {
			return err
		}
	}
	for n := 0; n < 7; n++ {
		comp := []int64{compIDs[rng.IntN(len(compIDs))]}
		start := now.Add(-time.Duration(20+rng.IntN(80*24)) * time.Hour).Truncate(time.Hour)
		if err = post(nil, "maintenance", "Planned maintenance: "+seedComponents[int(comp[0])-int(compIDs[0])].name, comp, "none", start,
			time.Duration(1+rng.IntN(3))*time.Hour, []string{"scheduled", "in_progress", "completed"}, "completed"); err != nil {
			return err
		}
	}
	// One planned maintenance ahead; the tick starts it and completes it.
	start := now.Add(30 * time.Hour).Truncate(time.Hour)
	res, err := tx.Exec(`INSERT INTO status_posts(kind,title,state,impact,starts_at,ends_at,created_by) VALUES('maintenance','Planned maintenance: Orders','scheduled','none',?,?,?)`,
		stamp(start), stamp(start.Add(2*time.Hour)), author)
	if err != nil {
		return err
	}
	id, _ := res.LastInsertId()
	if err = setPostComponents(tx, id, []int64{compIDs[5]}); err != nil {
		return err
	}
	if _, err = tx.Exec(`INSERT INTO status_updates(post_id,at,state,body_md,author_id) VALUES(?,?,?,?,?)`, id, stamp(now), "scheduled",
		"We upgrade the orders database. Order history is read only for about two hours.", sys); err != nil {
		return err
	}
	return seedSilencePosts(tx, now)
}

// seedSilencePosts writes the maintenance posts the seeded silences would have made when they were created.
func seedSilencePosts(tx *sql.Tx, now time.Time) error {
	rows, err := tx.Query(`SELECT id,created_by,starts_at FROM silences WHERE on_status_page=1 AND status_post_id IS NULL AND ends_at>? ORDER BY id`, stamp(now))
	if err != nil {
		return err
	}
	type silence struct {
		id, by int64
		start  time.Time
	}
	var all []silence
	for rows.Next() {
		var s silence
		var start string
		if err = rows.Scan(&s.id, &s.by, &start); err != nil {
			rows.Close()
			return err
		}
		s.start = parseStamp(start)
		all = append(all, s)
	}
	rows.Close()
	for _, s := range all {
		if err = syncMaintenance(tx, minTime(now, s.start), s.id, s.by); err != nil {
			return err
		}
	}
	return rows.Err()
}
