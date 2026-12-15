package main

import (
	"database/sql"
	"fmt"
)

var personas = []Actor{
	{ID: "morgan", Name: "Morgan", Role: "sales"}, {ID: "noor", Name: "Noor", Role: "commercial"},
	{ID: "lin", Name: "Lin", Role: "procurement"}, {ID: "sam", Name: "Sam", Role: "warehouse"},
	{ID: "alex", Name: "Alex", Role: "planner"}, {ID: "jamie", Name: "Jamie", Role: "quality"},
	{ID: "priya", Name: "Priya", Role: "finance"}, {ID: "taylor", Name: "Taylor", Role: "manager"},
	{ID: "riley", Name: "Riley", Role: "customer", Scope: "customer-beacon"},
	{ID: "casey", Name: "Casey", Role: "supplier", Scope: "supplier-north"},
	{ID: "ellis", Name: "Ellis", Role: "auditor"}, {ID: "drew", Name: "Drew", Role: "admin"},
}

var personaTitles = map[string]string{"morgan": "Sales coordinator", "noor": "Account manager", "lin": "Procurement specialist", "sam": "Warehouse operator", "alex": "Operations planner", "jamie": "Quality reviewer", "priya": "Finance reviewer", "taylor": "Team manager", "riley": "Customer contact", "casey": "Supplier contact", "ellis": "Auditor", "drew": "Organization administrator"}

// demoEmail is the sign-in address of a seeded person. Cove Equipment's people use cove.example.
func demoEmail(org string, a Actor) string {
	if org == "cove" {
		return a.ID + "@cove.example"
	}
	switch a.ID {
	case "riley":
		return "riley@beaconoffices.example"
	case "casey":
		return "casey@suppliernorth.example"
	}
	return a.ID + "@harborsupply.example"
}

// demoPassword follows COMMON 1.5: harbor-<role>-1. Cove Equipment has one demo user, its
// administrator; the other Cove members cannot sign in (empty hash).
func demoPassword(org string, a Actor) string {
	if org == "cove" {
		if a.Role == "admin" {
			return "harbor-admin-2"
		}
		return ""
	}
	return "harbor-" + a.Role + "-1"
}

var templates = []struct {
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

// Versioned deterministic fixture identities; normal startup only seeds an empty database.
func (s *Store) seed() error {
	var count int
	if err := s.db.QueryRow(`SELECT count(*) FROM organizations`).Scan(&count); err != nil {
		return err
	}
	if count != 0 {
		return nil
	}
	if _, e := s.db.Exec(`INSERT OR REPLACE INTO meta VALUES('fixture','harbor-learning-v1'),('seed_size','small'),('seed_date','2026-10-26')`); e != nil {
		return e
	}
	tx, e := s.db.Begin()
	if e != nil {
		return e
	}
	defer tx.Rollback()
	hashes := map[string]string{} // one hash per distinct password, never one per person
	for _, org := range []string{"harbor", "cove"} {
		name := "Harbor Supply"
		if org == "cove" {
			name = "Cove Equipment"
		}
		number := "923456781"
		if org == "cove" {
			number = "923456782"
		}
		if _, e = tx.Exec(`INSERT INTO organizations(id,name,org_number,base_currency,zone) VALUES(?,?,?,?,?)`, org, name, number, "NOK", "Europe/Oslo"); e != nil {
			return e
		}
		id := func(local string) string { return org + "-" + local }
		for _, a := range personas {
			scope := ""
			if a.Scope != "" {
				scope = id(a.Scope)
			}
			var limit any
			switch a.Role {
			case "commercial":
				limit = int64(75_000_000)
			case "manager":
				limit = int64(500_000_000)
			}
			hash := ""
			if password := demoPassword(org, a); password != "" {
				if hashes[password] == "" {
					hashes[password] = hashPassword(password)
				}
				hash = hashes[password]
			}
			if _, e = tx.Exec(`INSERT INTO memberships(org,actor,name,role,scope,email,title,approval_limit,password_hash) VALUES(?,?,?,?,?,?,?,?,?)`, org, a.ID, a.Name, a.Role, scope, demoEmail(org, a), personaTitles[a.ID], limit, hash); e != nil {
				return e
			}
		}
		put := func(local, kind, title, status, parent, customer, supplier string, data Object) error {
			r := Record{ID: id(local), Org: org, Kind: kind, Title: title, Status: status, Parent: parent, Customer: customer, Supplier: supplier, CreatedBy: "fixture-v1", Data: data}
			return insertRecord(tx, &r)
		}
		for _, a := range personas {
			scope := ""
			if a.Scope != "" {
				scope = id(a.Scope)
			}
			if e = put("membership-"+a.ID, "memberships", a.Name+" · "+a.Role, "active", "", "", "", Object{"actor": a.ID, "role": a.Role, "scope": scope, "notes": "Named synthetic persona. Role changes apply to future requests and pending commands."}); e != nil {
				return e
			}
		}
		for i := 0; i < 30; i++ {
			local := fmt.Sprintf("customer-%03d", i)
			title := fmt.Sprintf("Regional customer %02d", i+1)
			if i == 0 {
				local = "customer-beacon"
				title = "Beacon Offices"
			}
			if i == 1 {
				title = "Beacon Office Supplies"
			}
			if i == 2 {
				title = "Ålesund Retail — North"
			}
			sites := []Object{}
			for site := 1; site <= 12; site++ {
				contact := "Site coordinator"
				if i == 0 && site == 12 {
					contact = ""
				}
				sites = append(sites, Object{"id": fmt.Sprintf("site-%02d", site), "name": fmt.Sprintf("Location %02d", site), "contact": contact, "access": "Weekdays 09:00–16:00", "quantity": 10})
			}
			if e = put(local, "customers", title, "active", "", id(local), "", Object{"email": fmt.Sprintf("customer%d@example.invalid", i), "sites": sites, "notes": "Synthetic customer. Confirm the contact and access window at every site."}); e != nil {
				return e
			}
		}
		for i := 0; i < 12; i++ {
			local := fmt.Sprintf("supplier-%03d", i)
			title := fmt.Sprintf("Supply partner %02d", i+1)
			switch i {
			case 0:
				local = "supplier-north"
				title = "Supplier North"
			case 1:
				local = "supplier-east"
				title = "Supplier East"
			case 2:
				local = "supplier-west"
				title = "Supplier West"
			}
			if e = put(local, "suppliers", title, "active", "", "", id(local), Object{"currency": "NOK", "leadDays": 5, "notes": "Local simulated supplier. Outbound messages never leave this application."}); e != nil {
				return e
			}
		}
		for i := 0; i < 3; i++ {
			if e = put(fmt.Sprintf("warehouse-%d", i), "warehouses", []string{"Oslo central", "Bergen west", "Trondheim north"}[i], "active", "", "", "", Object{"region": []string{"East", "West", "North"}[i]}); e != nil {
				return e
			}
		}
		for i := 0; i < 250; i++ {
			local := fmt.Sprintf("product-%03d", i)
			title := fmt.Sprintf("Workplace kit %03d", i)
			status := "active"
			price := int64(15000 + i*100)
			if i == 0 {
				local = "product-dock"
				title = "Dock Pro kit"
				price = 200000
			}
			if i == 1 {
				title = "Dock Legacy kit"
				status = "discontinued"
			}
			if e = put(local, "products", title, status, "", "", "", Object{"sku": fmt.Sprintf("KIT-%04d", i), "unit": "kit", "price": price, "cost": price * 7 / 10, "currency": "NOK", "category": "Equipment / Workstations / Kits", "compatible": id("product-dock")}); e != nil {
				return e
			}
			batch := id(fmt.Sprintf("batch-%03d", i))
			qty := int64(30)
			if i == 0 {
				qty = 80
			}
			if e = put(fmt.Sprintf("batch-%03d", i), "stock", fmt.Sprintf("BATCH-%04d · %s", i, title), "available", "", "", "", Object{"product": id(local), "warehouse": id("warehouse-0"), "bin": "A-01", "notes": "Opening balance from fixture v1."}); e != nil {
				return e
			}
			for j := 0; j < 4; j++ {
				q := qty / 4
				if j == 3 {
					q = qty - 3*(qty/4)
				}
				if _, e = tx.Exec(`INSERT INTO movements(org,batch,product,warehouse,record,kind,quantity,unit_cost,reason,actor,at) VALUES(?,?,?,?,?,?,?,?,?,?,?)`, org, batch, id(local), id("warehouse-0"), batch, "opening", q, price*7/10, "Opening balance", "fixture-v1", "2026-10-26T08:00:00Z"); e != nil {
					return e
				}
			}
		}
		request := Object{"customer": id("customer-beacon"), "product": id("product-dock"), "quantity": 120, "price": 200000, "discount": 500, "currency": "NOK", "due": "2026-11-06", "notes": "Please supply 120 Dock Pro kits to our twelve locations, ten per location. Installation is required. The location 12 contact needs clarification. Substitutes require explicit customer acceptance."}
		if e = put("request-beacon", "requests", "REQ-1042 · Twelve locations", "received", "", id("customer-beacon"), "", request); e != nil {
			return e
		}
		for i := 0; i < 100; i++ {
			lines := []Object{}
			for j := 0; j < 6; j++ {
				lines = append(lines, Object{"id": fmt.Sprintf("line-%d", j), "product": id("product-dock"), "site": fmt.Sprintf("site-%02d", j+1), "quantity": 2, "price": 200000, "discount": 0, "delivered": 0})
			}
			if e = put(fmt.Sprintf("order-%03d", i), "orders", fmt.Sprintf("ORD-%04d · Regional equipment", 1100+i), "draft", "", id("customer-beacon"), "", Object{"lines": lines, "currency": "NOK", "total": 2400000, "due": "2026-11-20", "financial": "not invoiced", "exception": "none"}); e != nil {
				return e
			}
		}
		for i := 0; i < 120; i++ {
			owner := []string{"alex", "sam", "morgan", "lin"}[i%4]
			status := []string{"ready", "in progress", "blocked", "backlog"}[i%4]
			if e = put(fmt.Sprintf("work-%03d", i), "work-items", fmt.Sprintf("TASK-%03d · %s", i+1, []string{"Confirm delivery access", "Check incoming equipment", "Prepare customer briefing", "Review supplier timing"}[i%4]), status, "", id("customer-beacon"), "", Object{"owner": owner, "due": "2026-11-06", "dependencies": []string{}, "notes": "Confirm evidence before completing this task."}); e != nil {
				return e
			}
		}
		for i := 0; i < 150; i++ {
			visibility := "internal"
			title := fmt.Sprintf("Operations note %03d", i)
			body := "# Working notes\n\nConfirm quantities, dates and responsibilities with the record owner."
			if i == 0 {
				title = "Delivery and substitution policy"
				visibility = "customer"
				body = "# Delivery and substitution policy\n\nOnly active, compatible products may be proposed. Customer acceptance is required before changing an agreed delivery date. Held goods must never be dispatched.\n\n**Current policy · version 1**"
			}
			if i == 1 {
				title = "Supplier negotiation notes"
				body = "Internal supplier costs and negotiation strategy. Never shared with external contacts."
			}
			if e = put(fmt.Sprintf("document-%03d", i), "documents", title, "current", "", id("customer-beacon"), "", Object{"body": body, "visibility": visibility, "owner": "noor", "reviewDate": "2027-01-01"}); e != nil {
				return e
			}
		}
		for _, t := range templates {
			nodes := []Object{}
			for i, kind := range t.Steps {
				nodes = append(nodes, Object{"id": fmt.Sprintf("step-%d", i), "kind": kind, "label": fmt.Sprintf("%d · %s", i+1, kind), "action": "record-evidence", "role": "manager"})
			}
			if e = put(t.ID, "workflow-definitions", t.ID+" · "+t.Title, "draft", "", "", "", Object{"nodes": nodes, "version": 1, "notes": "Template scaffold: configure domain bindings and review roles before publishing."}); e != nil {
				return e
			}
		}
		if e = put("connector-supplier", "connectors", "Simulated supplier outbox", "healthy", "", "", "", Object{"configuration": 1, "notes": "Local delivery only. Queued messages retain their configuration version."}); e != nil {
			return e
		}
		if e = put("incident-demo", "incidents", "INC-001 · Packaging damage reported", "open", "", id("customer-beacon"), "", Object{"severity": "medium", "owner": "jamie", "notes": "Inspect the next receipt before allocation. This incident has not placed any opening stock on hold."}); e != nil {
			return e
		}
		if e = put("notification-welcome", "notifications", "Start with the twelve-location request", "unread", id("request-beacon"), "", "", Object{"owner": "morgan", "notes": "Prepare the quotation, ask Noor to review it, then accept as Riley in the customer portal."}); e != nil {
			return e
		}
	}
	for _, org := range []string{"harbor", "cove"} {
		if e = recomputeAllLevels(tx, org); e != nil {
			return e
		}
	}
	return tx.Commit()
}

func fixtureCheckpoint(tx *sql.Tx, org string) (Record, error) {
	return getRecord(tx, org, org+"-request-beacon")
}
