package main

import (
	"fmt"
	"sort"
	"time"
)

var seedTemplates = []struct {
	ID, Title string
	Steps     []string
}{
	{"W01", "Request to quotation", []string{"input", "ai", "review", "action", "decision", "review", "output"}},
	{"W02", "Shortage resolution", []string{"input", "ai", "review", "review", "action", "wait", "output"}},
	{"W03", "Receipt and inspection", []string{"input", "review", "action", "review", "output"}},
	{"W04", "Order change", []string{"input", "ai", "review", "review", "review", "action", "output"}},
	{"W05", "Return and credit", []string{"input", "review", "action", "review", "review", "action", "output"}},
	{"W06", "Supplier delay", []string{"input", "ai", "review", "review", "action", "output"}},
	{"W07", "Price publication", []string{"input", "review", "review", "review", "wait", "action", "output"}},
	{"W08", "Quality containment", []string{"input", "action", "review", "review", "action", "output"}},
}

var seedPersonaNames = func() map[string]string {
	m := map[string]string{"kai": "Kai", "seed": "Seed", "system": "System"}
	for _, a := range personas {
		m[a.ID] = a.Name
	}
	return m
}()

// event remembers a state change; history writes those of the last 90 days to the audit table.
func (g *gen) event(day string, hour int, actor, action, record, kind, number, summary, from, to string) {
	g.events = append(g.events, auditEvent{at: g.at(day, hour, 0), actor: actor, action: action, record: record, kind: kind, number: number, summary: summary, from: from, to: to, revision: 2})
}

// returnCauses are why goods come back; a return without one counts as `other`.
var returnCauses = []string{"damaged", "wrong-item", "defect", "damaged", "not-needed"}

// afterSales writes the returns and the credits that follow delivered orders, and the incidents.
func (g *gen) afterSales(sold []soldOrder) {
	g.sold = sold
	used := map[int]bool{}
	credits := 0
	for r := 0; r < g.size.Returns && len(sold) > 0 && g.err == nil; r++ {
		k := (r*7 + 3) % len(sold)
		for used[k] {
			k = (k + 1) % len(sold)
		}
		used[k] = true
		o := sold[k]
		line := o.lines[0]
		quantity := min(2, num(line, "quantity"))
		product := g.productByID(str(line, "product"))
		status, disposition := "resolved", "restock"
		switch {
		case r >= 8:
			status, disposition = "authorized", ""
		case r >= 6:
			status, disposition = "received", ""
		}
		local := fmt.Sprintf("return-%03d", r+1)
		number := g.number("RMA-", 1001)
		day := g.date(-5 - r*6)
		data := Object{"number": number, "order": o.id, "product": product.id, "quantity": quantity, "line": str(line, "id"), "evidence": "The customer reported damage in transit.", "authorization": "Authorized after photo evidence.", "requestedAt": day, "cause": returnCauses[r%len(returnCauses)]}
		if status == "resolved" {
			data["disposition"], data["inspection"] = disposition, "Inspected: undamaged, back in stock."
			data["batch"] = g.id(fmt.Sprintf("batch-ret%02d", r+1))
		}
		g.put(local, "returns", number+" · "+product.title, status, o.id, o.customer, "", data)
		if status != "resolved" {
			continue
		}
		g.addBatch(fmt.Sprintf("batch-ret%02d", r+1), product.title+" · returned", product, product.home, quantity, day, "available", g.id(local), g.id(local), "return", "Returned goods received", "Returns")
		if credits < g.size.Credits {
			credits++
			amount := lineNet(quantity, num(line, "price"), num(line, "discount"))
			ref := g.number("CN-", 1001)
			g.put(fmt.Sprintf("credit-%03d", credits), "credits", joined(titleCredit, ref), "posted", o.invoice, o.customer, "", Object{"number": ref, "amount": amount, "currency": o.currency, "return": g.id(local), "reason": "Returned goods restocked", "approvedBy": "priya", "issued": day})
			g.event(day, 15, "priya", "credit", g.id(fmt.Sprintf("credit-%03d", credits)), "credits", ref, "Issued "+ref, "", "posted")
		}
	}
	g.put("incident-demo", "incidents", "INC-001 · Packaging damage reported", "open", "", g.id("customer-beacon"), "", Object{"severity": "medium", "owner": "jamie", "notes": "Inspect the next receipt before allocation. This incident has not placed any opening stock on hold."})
	for i := 1; i < g.size.Incidents && g.err == nil; i++ {
		status := "resolved"
		if i%4 == 0 {
			status = "open"
		}
		g.put(fmt.Sprintf("incident-%03d", i), "incidents", fmt.Sprintf("INC-%03d · %s", i+1, []string{"Damaged carton at receiving", "Wrong colour delivered", "Missing screws", "Late carrier pickup"}[i%4]), status, "", "", "", Object{"severity": []string{"low", "medium", "high"}[i%3], "owner": "jamie", "notes": "Synthetic incident for the quality queue."})
	}
}

func (g *gen) productByID(id string) gProduct {
	for _, p := range g.products {
		if p.id == id {
			return p
		}
	}
	return g.products[1]
}

// work writes tasks, projects, bookings, documents, workflow templates and the other fixed records.
func (g *gen) work() {
	titles := []string{"Confirm delivery access", "Check incoming equipment", "Prepare customer briefing", "Review supplier timing"}
	statuses := []string{"ready", "in progress", "blocked", "backlog"}
	owners := []string{"alex", "sam", "morgan", "lin"}
	for i := 0; i < g.size.WorkItems && g.err == nil; i++ {
		c := g.customers[i%len(g.customers)]
		g.put(fmt.Sprintf("work-%03d", i), "work-items", fmt.Sprintf("TASK-%03d · %s", i+1, titles[i%4]), statuses[i%4], "", c.id, "", Object{"owner": owners[i%4], "due": g.wd(-10 + i%30), "dependencies": []string{}, "notes": "Confirm evidence before completing this task."})
	}
	for i := 0; i < g.size.Projects && g.err == nil && len(g.sold) > 0; i++ {
		o := g.sold[(i*5+1)%len(g.sold)]
		status := "completed"
		if i%3 == 0 {
			status = "in progress"
		}
		number := g.number("PRJ-", 1001)
		g.put(fmt.Sprintf("project-%03d", i), "projects", joined(number, titleProject), status, o.id, o.customer, "", Object{"number": number, "owner": "alex", "order": o.id, "due": workday(mustDay(o.date), 12).Format("2006-01-02")})
	}
	oslo, e := time.LoadLocation("Europe/Oslo")
	g.fail(e)
	spacing := max(1, 70/max(1, g.size.Bookings/4))
	for k := 0; k < g.size.Bookings && g.err == nil && g.size.WorkItems > 10; k++ {
		// Counted from a working day, so distinct steps are distinct days (workday(today, 0) on a
		// weekend is the Monday that workday(today, 1) also gives: two sets of slots overlapped).
		day := workday(workday(g.today, -40), (k/4)*spacing)
		// On the clock in Oslo, inside the teams' working hours (07 to 16, Friday to 15).
		start, end := 8*60, 10*60
		if (k/2)%2 == 1 {
			start, end = 11*60+30, 13*60+30
		}
		status := "scheduled"
		if day.Before(g.today) {
			status = "done"
		}
		resource := g.resourceID([]string{"installation-a", "installation-b"}[k%2])
		stamp := func(minutes int) string {
			return time.Date(day.Year(), day.Month(), day.Day(), minutes/60, minutes%60, 0, 0, oslo).UTC().Format(time.RFC3339)
		}
		n := 10 + k%(g.size.WorkItems-10)
		work := fmt.Sprintf("work-%03d", n)
		g.put(fmt.Sprintf("booking-%03d", k), "bookings", joined(titleAppointment, fmt.Sprintf("TASK-%03d", n+1), titles[n%4]), status, g.id(work), "", "", Object{"number": g.number("BKG-", 1001), "resource": resource, "start": stamp(start), "end": stamp(end), "zone": "Europe/Oslo", "owner": "alex"})
	}
	for i := 0; i < g.size.Documents && g.err == nil; i++ {
		visibility, title := "internal", fmt.Sprintf("Operations note %03d", i)
		body := "# Working notes\n\nConfirm quantities, dates and responsibilities with the record owner."
		switch i {
		case 0:
			title, visibility = "Delivery and substitution policy", "customer"
			body = "# Delivery and substitution policy\n\nOnly active, compatible products may be proposed. Customer acceptance is required before changing an agreed delivery date. Held goods must never be dispatched.\n\n**Current policy · version 1**"
		case 1:
			title = "Supplier negotiation notes"
			body = "Internal supplier costs and negotiation strategy. Never shared with external contacts."
		}
		g.put(fmt.Sprintf("document-%03d", i), "documents", title, "current", "", g.id("customer-beacon"), "", Object{"number": fmt.Sprintf("DOC-%d", 1001+i), "body": body, "visibility": visibility, "owner": "noor", "reviewDate": g.date(30 + i)})
	}
	for _, t := range seedTemplates {
		nodes := []Object{}
		for i, kind := range t.Steps {
			nodes = append(nodes, Object{"id": fmt.Sprintf("step-%d", i), "kind": kind, "label": fmt.Sprintf("%d · %s", i+1, kind), "action": "record-evidence", "role": "manager"})
		}
		edges := []Object{}
		for i, kind := range t.Steps[:len(t.Steps)-1] {
			next := Object{"from": fmt.Sprintf("step-%d", i), "to": fmt.Sprintf("step-%d", i+1), "label": "", "maxVisits": nil}
			if kind == "decision" { // a choice needs two ways on: ahead, or back to the first review
				next["label"] = "Ready"
				edges = append(edges, Object{"from": next["from"], "to": "step-2", "label": "Look again", "maxVisits": 2})
			}
			edges = append(edges, next)
		}
		g.put(t.ID, "workflow-definitions", t.ID+" · "+t.Title, "draft", "", "", "", Object{"nodes": nodes, "edges": edges, "version": 1, "notes": say("A template to start from. Choose what each step does and who reviews it before you publish.", "En mal å begynne med. Velg hva hvert trinn gjør, og hvem som kontrollerer det, før du publiserer.")})
	}
	g.put("connector-supplier", "connectors", say("Simulated supplier outbox", "Simulert utboks til leverandører"), "healthy", "", "", "", Object{"configuration": 1, "notes": say("Local delivery only. Queued messages retain their configuration version.", "Leveres bare lokalt. Meldinger i kø beholder sin versjon av oppsettet.")})
	g.put("notification-welcome", "notifications", "Start with the twelve-location request", "unread", g.id("request-beacon"), "", "", Object{"owner": "morgan", "notes": "Prepare the quotation, ask Noor to review it, then accept as Riley in the customer portal."})
}

// signIns writes who signed in on the working days of the last two weeks, as klar-go records it.
func (g *gen) signIns() {
	for back := 14; back > 0; back-- {
		day := g.today.AddDate(0, 0, -back)
		if weekday := day.Weekday(); weekday == time.Saturday || weekday == time.Sunday {
			continue
		}
		for i, a := range personas {
			if (i*7+back*3)%5 == 0 {
				continue // away that day
			}
			g.exec(`INSERT INTO klar_audit(at,user_id,user_name,action,entity,entity_id,summary,detail,idempotency_key,tenant_id)
SELECT ?,m.rowid,m.name,'auth.login','user',m.rowid,m.name||' signed in','{}','',o.rowid FROM memberships m JOIN organizations o ON o.id=m.org WHERE m.org=? AND m.actor=?`,
				g.at(day.Format("2006-01-02"), 6, 10+i*3), g.org, a.ID)
		}
	}
}

// history writes the audit rows of the last 90 days, at most 600, oldest first.
func (g *gen) history() {
	g.signIns()
	// An order may be dated ahead, but nobody has done anything after yesterday yet.
	last := g.wd(-1)
	for i, e := range g.events {
		if e.at[:10] > last {
			g.events[i].at = last + e.at[10:]
		}
	}
	sort.SliceStable(g.events, func(a, b int) bool { return g.events[a].at < g.events[b].at })
	since := g.date(-90)
	var recent []auditEvent
	for _, e := range g.events {
		if e.at[:10] >= since {
			recent = append(recent, e)
		}
	}
	if limit := g.size.AuditCap; len(recent) > limit {
		recent = recent[len(recent)-limit:]
	}
	for i, e := range recent {
		origin := "human"
		if e.actor == "system" {
			origin = "system"
		}
		detail := Object{"changes": []Object{{"field": "status", "from": e.from, "to": e.to}}}
		g.fail(writeAudit(g.tx, auditRow{Org: g.org, Actor: e.actor, ActorName: seedPersonaNames[e.actor], Command: fmt.Sprintf("seed-%05d", i+1), Action: e.action, Record: e.record, Revision: e.revision, At: e.at, Origin: origin, Summary: e.summary, Kind: e.kind, Number: e.number}, detail))
	}
}
