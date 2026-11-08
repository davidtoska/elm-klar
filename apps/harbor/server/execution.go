package main

import (
	"encoding/json"
	"fmt"
	"time"
	_ "time/tzdata"
)

func (o Operation) eligibleReservations(order, product string) ([]Object, int64, error) {
	rows, e := o.db.Query(`SELECT x.id,x.batch,x.quantity FROM reservations x JOIN records b ON b.id=x.batch WHERE x.org=? AND x.order_id=? AND x.quantity>0 AND b.status='available' AND json_extract(b.data,'$.product')=? ORDER BY x.id`, o.actor.Org, order, product)
	if e != nil {
		return nil, 0, e
	}
	defer rows.Close()
	items := []Object{}
	var total int64
	for rows.Next() {
		var id, batch string
		var q int64
		if e = rows.Scan(&id, &batch, &q); e != nil {
			return nil, 0, e
		}
		items = append(items, Object{"id": id, "batch": batch, "quantity": q})
		total += q
	}
	return items, total, rows.Err()
}
func (o Operation) shipment(r Record) (Record, error) {
	f := o.command.Fields
	q := num(r.Data, "quantity")
	order, e := getRecord(o.db, r.Org, r.Parent)
	if e != nil {
		return r, e
	}
	switch o.command.Action {
	case "pack", "dispatch":
		items, total, e := o.eligibleReservations(order.ID, str(r.Data, "product"))
		if e != nil {
			return r, e
		}
		if total < q {
			return r, fail(409, "stock_unavailable", "Not enough eligible reserved goods. Allocate stock or resolve the quality hold first.")
		}
		if o.command.Action == "pack" {
			r.Status = "packed"
			r.Data["pickEvidence"] = f["reason"]
		} else {
			remaining := q
			allocations := []Object{}
			for _, item := range items {
				take := min(remaining, num(item, "quantity"))
				if take <= 0 {
					break
				}
				balance, _, e := stockBalance(o.db, r.Org, str(item, "batch"))
				if e != nil {
					return r, e
				}
				if balance < take {
					return r, fail(409, "stock_unavailable", "Physical stock does not cover the shipment.")
				}
				if _, e = o.db.Exec(`UPDATE reservations SET quantity=quantity-? WHERE id=? AND quantity>=?`, take, str(item, "id"), take); e != nil {
					return r, e
				}
				if e = o.movement(str(item, "batch"), r.ID, -take, "Shipment dispatched"); e != nil {
					return r, e
				}
				allocations = append(allocations, Object{"batch": str(item, "batch"), "quantity": take})
				remaining -= take
			}
			r.Data["allocations"] = allocations
			r.Status = "dispatched"
			r.Data["dispatchEvidence"] = f["reason"]
			order.Status = "fulfilling"
			if e = o.save(&order); e != nil {
				return r, e
			}
		}
	case "deliver":
		r.Status = "delivered"
		r.Data["deliveryEvidence"] = f["reason"]
		r.Data["deliveredAt"] = now()
		lines := objects(order.Data, "lines")
		found := false
		for _, l := range lines {
			if str(l, "id") == str(r.Data, "line") {
				l["delivered"] = num(l, "delivered") + q
				if num(l, "delivered") > num(l, "quantity") {
					return r, fail(409, "overdelivery", "The shipment exceeds this order line.")
				}
				found = true
			}
		}
		if !found {
			return r, fail(409, "line_missing", "The order line no longer exists.")
		}
		order.Data["lines"] = lines
		if deliveredQuantity(order) == orderedQuantity(order) {
			order.Status = "fulfilled"
		}
		if e = o.save(&order); e != nil {
			return r, e
		}
	case "fail-delivery":
		r.Status = "delivery failed"
		r.Data["failureEvidence"] = f["reason"]
	case "retry-delivery":
		due, e := dateValue(f, "due")
		if e != nil {
			return r, e
		}
		r.Data["revisedDue"] = due
		r.Status = "dispatched"
		r.Data["rescheduleReason"] = f["reason"]
	case "return":
		var previous int64
		if e = o.db.QueryRow(`SELECT COALESCE(sum(json_extract(data,'$.quantity')),0) FROM records WHERE org=? AND kind='returns' AND parent=? AND status!='rejected'`, r.Org, r.ID).Scan(&previous); e != nil {
			return r, e
		}
		count, e := positive(f, "quantity", q-previous)
		if e != nil {
			return r, e
		}
		return o.add("returns", "Return · "+r.Title, "requested", r.ID, r.Customer, "", Object{"quantity": count, "product": str(r.Data, "product"), "order": order.ID, "line": str(r.Data, "line"), "evidence": f["reason"]})
	}
	return r, o.save(&r)
}

func (o Operation) returnGoods(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "authorize":
		r.Status = "authorized"
		r.Data["authorization"] = f["reason"]
	case "receive":
		warehouse, e := o.sameKind(f["warehouse"], "warehouses")
		if e != nil {
			return r, e
		}
		batch, e := o.add("stock", "Returned · "+r.Title, "quarantined", r.ID, "", "", Object{"product": str(r.Data, "product"), "warehouse": warehouse.ID, "bin": "Returns"})
		if e != nil {
			return r, e
		}
		if e = o.movement(batch.ID, r.ID, num(r.Data, "quantity"), "Returned goods received"); e != nil {
			return r, e
		}
		r.Data["batch"] = batch.ID
		r.Status = "received"
	case "inspect":
		if !contains([]string{"restock", "repair", "replace", "reject"}, f["disposition"]) {
			return r, invalid("disposition", "Choose restock, repair, replace or reject.")
		}
		r.Status = "inspected"
		r.Data["disposition"] = f["disposition"]
		r.Data["inspection"] = f["reason"]
		if f["disposition"] == "restock" {
			batch, e := getRecord(o.db, r.Org, str(r.Data, "batch"))
			if e != nil {
				return r, e
			}
			batch.Status = "available"
			batch.Data["releaseEvidence"] = f["reason"]
			if e = o.save(&batch); e != nil {
				return r, e
			}
		}
		if f["disposition"] == "reject" {
			r.Status = "rejected"
		}
	case "credit":
		order, e := getRecord(o.db, r.Org, str(r.Data, "order"))
		if e != nil {
			return r, e
		}
		var amount int64
		for _, l := range objects(order.Data, "lines") {
			if str(l, "id") == str(r.Data, "line") {
				amount = (num(r.Data, "quantity")*num(l, "price")*(10000-num(l, "discount")) + 5000) / 10000
			}
		}
		if amount <= 0 {
			return r, fail(409, "evidence_missing", "A delivered priced line is required for credit.")
		}
		var invoiceID string
		if e = o.db.QueryRow(`SELECT id FROM records WHERE org=? AND kind='invoices' AND parent=? AND json_extract(data,'$.direction')='customer'`, r.Org, order.ID).Scan(&invoiceID); e != nil {
			return r, fail(409, "invoice_missing", "Issue the original invoice before posting a credit.")
		}
		credit, e := o.add("credits", "Credit · "+r.Title, "posted", invoiceID, r.Customer, "", Object{"amount": amount, "currency": str(order.Data, "currency"), "return": r.ID, "reason": f["reason"], "approvedBy": o.actor.ID})
		if e != nil {
			return r, e
		}
		r.Status = "resolved"
		r.Data["credit"] = credit.ID
	}
	return r, o.save(&r)
}

func (o Operation) supplierInvoice() (Record, error) {
	f := o.command.Fields
	p, e := o.sameKind(f["purchase"], "purchases")
	if e != nil {
		return Record{}, e
	}
	q, e := positive(f, "quantity", 1000000)
	if e != nil {
		return Record{}, e
	}
	price, e := positive(f, "price", 100000000)
	if e != nil {
		return Record{}, e
	}
	if !contains([]string{"NOK", "EUR"}, f["currency"]) {
		return Record{}, invalid("currency", "Use NOK or EUR.")
	}
	var duplicate int
	e = o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='invoices' AND supplier=? AND json_extract(data,'$.reference')=?`, o.actor.Org, p.Supplier, f["reference"]).Scan(&duplicate)
	if e != nil {
		return Record{}, e
	}
	status := "issued"
	if duplicate > 0 {
		status = "disputed"
	}
	return o.add("invoices", "Supplier invoice · "+f["reference"], status, p.ID, "", p.Supplier, Object{"purchase": p.ID, "direction": "supplier", "reference": f["reference"], "quantity": q, "price": price, "total": q * price, "currency": f["currency"], "paid": 0, "duplicate": duplicate > 0})
}
func (o Operation) invoice(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "match":
		if str(r.Data, "direction") == "supplier" {
			var duplicate int
			e := o.db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='invoices' AND supplier=? AND id!=? AND json_extract(data,'$.reference')=?`, r.Org, r.Supplier, r.ID, str(r.Data, "reference")).Scan(&duplicate)
			if e != nil {
				return r, e
			}
			if duplicate > 0 {
				return r, fail(409, "duplicate_invoice", "Duplicate supplier invoice reference. No payment is allowed; resolve the duplicate with the supplier.")
			}
			p, e := getRecord(o.db, r.Org, r.Parent)
			if e != nil {
				return r, e
			}
			if str(p.Data, "currency") != str(r.Data, "currency") {
				return r, invalid("currency", "Invoice and purchase currencies differ.")
			}
			if num(p.Data, "cost") != num(r.Data, "price") {
				return r, invalid("price", "The invoiced price differs from the approved purchase.")
			}
			var matched int64
			e = o.db.QueryRow(`SELECT COALESCE(sum(json_extract(data,'$.quantity')),0) FROM records WHERE org=? AND kind='invoices' AND parent=? AND id!=? AND status IN ('matched','partially settled','settled')`, r.Org, p.ID, r.ID).Scan(&matched)
			if e != nil {
				return r, e
			}
			if matched+num(r.Data, "quantity") > num(p.Data, "received") {
				return r, invalid("quantity", "The invoiced quantity exceeds unbilled receipt evidence.")
			}
		} else {
			order, e := getRecord(o.db, r.Org, r.Parent)
			if e != nil {
				return r, e
			}
			if order.Status != "fulfilled" || num(order.Data, "total") != num(r.Data, "total") {
				return r, fail(409, "evidence_missing", "The invoice does not reconcile with completed delivery and accepted terms.")
			}
		}
		r.Status = "matched"
		r.Data["matchEvidence"] = f["reason"]
	case "pay":
		var credits int64
		if e := o.db.QueryRow(`SELECT COALESCE(sum(json_extract(data,'$.amount')),0) FROM records WHERE org=? AND kind='credits' AND parent=?`, r.Org, r.ID).Scan(&credits); e != nil {
			return r, e
		}
		amount, e := positive(f, "amount", num(r.Data, "total")-num(r.Data, "paid")-credits)
		if e != nil {
			return r, e
		}
		if _, e = o.add("payments", "Settlement · "+r.Title, "posted", r.ID, r.Customer, r.Supplier, Object{"amount": amount, "currency": str(r.Data, "currency"), "reason": f["reason"]}); e != nil {
			return r, e
		}
		r.Data["paid"] = num(r.Data, "paid") + amount
		r.Status = "partially settled"
		if num(r.Data, "paid")+credits == num(r.Data, "total") {
			r.Status = "settled"
		}
		if str(r.Data, "direction") == "customer" {
			order, e := getRecord(o.db, r.Org, r.Parent)
			if e != nil {
				return r, e
			}
			order.Data["financial"] = r.Status
			if e = o.save(&order); e != nil {
				return r, e
			}
		}
	}
	return r, o.save(&r)
}

func (o Operation) work(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "assign":
		if e := o.owner(f["owner"]); e != nil {
			return r, e
		}
		r.Data["owner"] = f["owner"]
	case "dependency":
		dep, e := o.sameKind(f["dependency"], "work-items")
		if e != nil {
			return r, e
		}
		seen := map[string]bool{}
		var visit func(string) error
		visit = func(id string) error {
			if id == r.ID {
				return invalid("dependency", "This dependency would create a cycle.")
			}
			if seen[id] {
				return nil
			}
			seen[id] = true
			t, e := getRecord(o.db, r.Org, id)
			if e != nil {
				return e
			}
			for _, p := range stringsIn(t.Data, "dependencies") {
				if e = visit(p); e != nil {
					return e
				}
			}
			return nil
		}
		if e = visit(dep.ID); e != nil {
			return r, e
		}
		deps := stringsIn(r.Data, "dependencies")
		if !contains(deps, dep.ID) {
			deps = append(deps, dep.ID)
		}
		r.Data["dependencies"] = deps
		if dep.Status != "done" {
			r.Status = "blocked"
		}
	case "start", "complete":
		if str(r.Data, "owner") != o.actor.ID && o.actor.Role != "manager" {
			return r, fail(403, "assignment", "Only the assigned operator or manager may perform this task.")
		}
		for _, id := range stringsIn(r.Data, "dependencies") {
			dep, e := getRecord(o.db, r.Org, id)
			if e != nil {
				return r, e
			}
			if dep.Status != "done" {
				return r, fail(409, "blocked", "A mandatory predecessor is not complete: "+dep.Title)
			}
		}
		r.Status = "in progress"
		if o.command.Action == "complete" {
			r.Status = "done"
			r.Data["completionEvidence"] = f["reason"]
		}
	case "book":
		start, e := time.Parse(time.RFC3339, f["start"])
		if e != nil {
			return r, invalid("start", "Use an ISO timestamp with an explicit UTC offset.")
		}
		end, e := time.Parse(time.RFC3339, f["end"])
		if e != nil || !end.After(start) || end.Sub(start) > 24*time.Hour {
			return r, invalid("end", "End must be after start, within 24 hours.")
		}
		zone, e := time.LoadLocation(f["zone"])
		if e != nil {
			return r, invalid("zone", "Choose an IANA time zone.")
		}
		_, offset := start.Zone()
		_, actual := start.In(zone).Zone()
		if offset != actual {
			return r, invalid("start", "The explicit UTC offset does not match this zone at that instant.")
		}
		_, offset = end.Zone()
		_, actual = end.In(zone).Zone()
		if offset != actual {
			return r, invalid("end", "The end offset does not match this zone at that instant.")
		}
		if !contains([]string{"installation-a", "installation-b"}, f["resource"]) {
			return r, invalid("resource", "Choose installation-a or installation-b.")
		}
		bookings, e := recordsWhere(o.db, `org=? AND kind='bookings' AND status='scheduled' AND json_extract(data,'$.resource')=?`, r.Org, f["resource"])
		if e != nil {
			return r, e
		}
		for _, b := range bookings {
			bs, _ := time.Parse(time.RFC3339, str(b.Data, "start"))
			be, _ := time.Parse(time.RFC3339, str(b.Data, "end"))
			if b.Parent != r.ID && start.Before(be) && end.After(bs) {
				return r, fail(409, "capacity", "This team is already booked in that interval.")
			}
		}
		// Superseding retains the old appointment in history instead of deleting it.
		old, e := recordsWhere(o.db, `org=? AND kind='bookings' AND status='scheduled' AND parent=?`, r.Org, r.ID)
		if e != nil {
			return r, e
		}
		for _, b := range old {
			b.Status = "superseded"
			if e = o.save(&b); e != nil {
				return r, e
			}
		}
		booking, e := o.add("bookings", "Appointment · "+r.Title, "scheduled", r.ID, r.Customer, "", Object{"resource": f["resource"], "start": start.UTC().Format(time.RFC3339), "end": end.UTC().Format(time.RFC3339), "zone": f["zone"], "owner": str(r.Data, "owner")})
		if e != nil {
			return r, e
		}
		r.Data["booking"] = booking.ID
	}
	return r, o.save(&r)
}

func validateNodes(nodes []Object) error {
	if len(nodes) < 2 || len(nodes) > 200 {
		return invalid("nodes", "Use 2–200 ordered nodes.")
	}
	seen := map[string]bool{}
	for _, n := range nodes {
		id := str(n, "id")
		if id == "" || seen[id] {
			return invalid("nodes", "Node IDs must be nonempty and unique.")
		}
		seen[id] = true
		if !contains([]string{"input", "ai", "review", "action", "decision", "wait", "output"}, str(n, "kind")) {
			return invalid("nodes", "Unknown node kind.")
		}
		if str(n, "kind") == "action" && !contains([]string{"record-evidence", "reserve", "place", "send", "match"}, str(n, "action")) {
			return invalid("nodes", "Supported bindings are record-evidence, reserve, place, send and match. Other actions require a manual step on the business record.")
		}
		if str(n, "kind") == "review" && !contains([]string{"sales", "commercial", "procurement", "warehouse", "planner", "quality", "finance", "manager"}, str(n, "role")) {
			return invalid("nodes", "A review node needs an eligible internal role.")
		}
		if _, exists := n["next"]; exists {
			return invalid("nodes", "Connections belong in the definition's edges, not in a node's next field.")
		}
		if num(n, "waitSeconds") < 0 || num(n, "waitSeconds") > 86400 {
			return invalid("nodes", "A wait must be between zero and 86400 seconds.")
		}
	}
	if str(nodes[0], "kind") != "input" || str(nodes[len(nodes)-1], "kind") != "output" {
		return invalid("nodes", "The first node must be input and the last output.")
	}
	return nil
}
func (o Operation) definition(r Record) (Record, error) {
	f := o.command.Fields
	switch o.command.Action {
	case "edit":
		var nodes []Object
		if e := json.Unmarshal([]byte(f["nodes"]), &nodes); e != nil {
			return r, invalid("nodes", "Enter a JSON array of nodes.")
		}
		if len(nodes) > 200 {
			return r, invalid("nodes", "Maximum 200 nodes.")
		}
		r.Data["nodes"] = nodes
		var edges []Object
		if f["edges"] != "" && f["edges"] != "null" {
			if e := json.Unmarshal([]byte(f["edges"]), &edges); e != nil {
				return r, invalid("edges", "Invalid workflow connections.")
			}
		}
		if edges == nil {
			for i := 0; i+1 < len(nodes); i++ {
				edges = append(edges, Object{"from": str(nodes[i], "id"), "to": str(nodes[i+1], "id"), "label": "", "maxVisits": nil})
			}
		}
		r.Data["edges"] = edges
	case "publish":
		if e := validateNodes(objects(r.Data, "nodes")); e != nil {
			return r, e
		}
		if e := validateEdges(objects(r.Data, "nodes"), objects(r.Data, "edges")); e != nil {
			return r, e
		}
		r.Status = "published"
		r.Data["publishedBy"] = o.actor.ID
		r.Data["publicationEvidence"] = f["reason"]
	case "new-version":
		data := clone(r.Data)
		data["version"] = num(data, "version") + 1
		data["previous"] = r.ID
		return o.add("workflow-definitions", r.Title, "draft", r.ID, "", "", data)
	case "start":
		target, e := o.get(f["target"])
		if e != nil {
			return r, e
		}
		return o.add("workflow-runs", "Run · "+r.Title, "running", r.ID, "", "", Object{"definition": r.ID, "definitionRevision": r.Revision, "version": num(r.Data, "version"), "nodes": objects(r.Data, "nodes"), "edges": objects(r.Data, "edges"), "target": target.ID, "targetRevision": target.Revision, "index": 0, "attempt": 1, "steps": []Object{}, "visits": Object{}})
	}
	return r, o.save(&r)
}
func (o Operation) run(r Record) (Record, error) {
	switch o.command.Action {
	case "cancel":
		r.Status = "cancelled"
		r.Data["cancelReason"] = o.command.Fields["reason"]
	case "pause":
		r.Data["priorState"] = r.Status
		r.Status = "paused"
	case "resume":
		r.Status = str(r.Data, "priorState")
		if r.Status == "" {
			r.Status = "running"
		}
	case "advance":
		nodes := objects(r.Data, "nodes")
		index := int(num(r.Data, "index"))
		if index < 0 || index >= len(nodes) {
			return r, fail(409, "terminal", "This run has no active step.")
		}
		node := nodes[index]
		if str(node, "kind") == "review" && str(node, "role") != o.actor.Role {
			return r, fail(403, "review_role", "This step requires the published review role: "+str(node, "role"))
		}
		if str(node, "kind") == "wait" {
			deadline, e := time.Parse(time.RFC3339Nano, str(r.Data, "readyAt"))
			if e != nil || time.Now().Before(deadline) {
				return r, fail(409, "waiting", "This wait has not reached its server-owned deadline.")
			}
		}
		if str(node, "kind") == "action" && str(node, "action") != "record-evidence" {
			target, e := o.get(str(r.Data, "target"))
			if e != nil {
				return r, e
			}
			if int64(target.Revision) != num(r.Data, "targetRevision") {
				return r, fail(409, "outdated", "The workflow's target changed after its input snapshot. Start a new reviewed run.")
			}
			var definition *Action
			for _, candidate := range actionCatalog(target.Kind) {
				if candidate.ID == str(node, "action") {
					copy := candidate
					definition = &copy
					break
				}
			}
			if definition == nil || !contains(definition.States, target.Status) {
				return r, fail(409, "action_precondition", "The published action is unavailable for the target's current state.")
			}
			if e = requireRole(o.actor, definition.Roles...); e != nil {
				return r, e
			}
			step := Operation{o.db, o.actor, Command{ID: o.command.ID + "/" + str(node, "id"), Action: str(node, "action"), Revision: target.Revision, Fields: o.command.Fields}}
			target, e = step.change(target)
			if e != nil {
				return r, e
			}
			r.Data["targetRevision"] = target.Revision
		}
		next := index + 1
		edges := objects(r.Data, "edges")
		outgoing := []Object{}
		for _, edge := range edges {
			if str(edge, "from") == str(node, "id") {
				outgoing = append(outgoing, edge)
			}
		}
		if len(edges) > 0 && str(node, "kind") != "output" {
			if len(outgoing) == 0 {
				return r, fail(409, "dead_end", "This definition has no outgoing connection for the active step.")
			}
			chosen := outgoing[0]
			if len(outgoing) > 1 {
				found := false
				for _, edge := range outgoing {
					if str(edge, "to") == o.command.Fields["branch"] {
						chosen = edge
						found = true
					}
				}
				if !found {
					return r, invalid("branch", "Select one of this step's published branches.")
				}
			}
			for i, n := range nodes {
				if str(n, "id") == str(chosen, "to") {
					next = i
					break
				}
			}
			if next <= index {
				key := str(node, "id") + "->" + str(chosen, "to")
				visits := Object{}
				if raw, ok := r.Data["visits"].(map[string]any); ok {
					visits = Object(raw)
				}
				if raw, ok := r.Data["visits"].(Object); ok {
					visits = raw
				}
				count := num(visits, key) + 1
				if count > num(chosen, "maxVisits") {
					return r, fail(409, "return_limit", "The published clarification return limit has been reached.")
				}
				visits[key] = count
				r.Data["visits"] = visits
				r.Data["attempt"] = num(r.Data, "attempt") + 1
			}
		}
		steps := objects(r.Data, "steps")
		steps = append(steps, Object{"node": str(node, "id"), "kind": str(node, "kind"), "actor": o.actor.ID, "command": o.command.ID, "at": now(), "evidence": o.command.Fields["reason"], "attempt": num(r.Data, "attempt")})
		r.Data["steps"] = steps
		r.Data["index"] = next
		r.Status = "running"
		if str(node, "kind") == "output" || next == len(nodes) {
			r.Status = "succeeded"
		} else {
			switch str(nodes[next], "kind") {
			case "review", "input":
				r.Status = "awaiting input"
			case "wait":
				r.Status = "waiting"
				r.Data["readyAt"] = time.Now().Add(time.Duration(num(nodes[next], "waitSeconds")) * time.Second).UTC().Format(time.RFC3339Nano)
			}
		}
	}
	return r, o.save(&r)
}

func validateEdges(nodes, edges []Object) error {
	if len(edges) == 0 {
		return nil
	}
	positions := map[string]int{}
	for i, n := range nodes {
		positions[str(n, "id")] = i
	}
	out := map[string][]string{}
	seen := map[string]bool{}
	for _, edge := range edges {
		from, to := str(edge, "from"), str(edge, "to")
		fi, ok := positions[from]
		if !ok {
			return invalid("nodes", "A connection starts at an unknown node.")
		}
		ti, ok := positions[to]
		if !ok {
			return invalid("nodes", "A connection points to an unknown node.")
		}
		key := from + "->" + to
		if seen[key] {
			return invalid("nodes", "Duplicate connections are not allowed.")
		}
		seen[key] = true
		if fi >= ti && (num(edge, "maxVisits") < 1 || num(edge, "maxVisits") > 100) {
			return invalid("nodes", "Every backward connection needs a return limit from 1 to 100.")
		}
		out[from] = append(out[from], to)
	}
	var reaches func(string, string, map[string]bool) bool
	reaches = func(current, target string, visited map[string]bool) bool {
		if current == target {
			return true
		}
		if visited[current] {
			return false
		}
		visited[current] = true
		for _, next := range out[current] {
			if reaches(next, target, visited) {
				return true
			}
		}
		return false
	}
	for _, n := range nodes {
		id := str(n, "id")
		if !reaches(str(nodes[0], "id"), id, map[string]bool{}) || !reaches(id, str(nodes[len(nodes)-1], "id"), map[string]bool{}) {
			return invalid("nodes", "Every node must be reachable from input and have a path to the mandatory output.")
		}
	}
	return nil
}

func humanAmount(n int64, currency string) string {
	return fmt.Sprintf("%s %d.%02d", currency, n/100, n%100)
}
