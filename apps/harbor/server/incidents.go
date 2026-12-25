package main

import (
	"strings"
)

// Incidents (H31): a quality problem, and the batches quality has put on hold for it. The record
// keeps the ids of its batches; whether one is still held is the batch's own state, so a batch
// released on its own page is released here too.

var incidentSeverities = []string{"low", "medium", "high"}

func createIncidentAction() Action {
	return entry("create", text("Report incident", "Meld avvik"), text("Describe a quality problem. It holds no goods by itself.", "Beskriv et kvalitetsproblem. Det holder ikke tilbake varer i seg selv."), "sales warehouse quality planner customer", "",
		field("title", say("Incident title", "Tittel på avviket"), "").is("text"), optional("severity", say("Severity", "Alvorlighet"), say("Low, medium or high.", "Lav, middels eller høy.")).is("choice"), optional("target", say("Related record", "Post det gjelder"), say("An order, delivery, batch, purchase or return, by number or name.", "En ordre, leveranse, et parti, innkjøp eller en retur, etter nummer eller navn.")).lookup(incidentKinds), multiline("notes", say("Evidence and impact", "Hva som er funnet, og hva det berører"), "").is("multiline"))
}

func incidentActions() []Action {
	return []Action{
		entry("hold-batch", text("Hold a batch", "Hold tilbake et parti"), text("Put a batch in quarantine for this incident. Nothing of it is allocated or sent until it is released.", "Sett et parti i karantene for dette avviket. Ingenting av det tildeles eller sendes før det frigis."), "quality", "open|investigating", field("batch", say("Batch", "Parti"), "").lookup("stock"), reasonField),
		entry("release-batch", text("Release a batch", "Frigi et parti"), text("The goods can be sold again.", "Varene kan selges igjen."), "quality", "open|investigating", field("batch", say("Batch", "Parti"), "").lookup("stock"), reasonField),
		entry("resolve", text("Resolve incident", "Løs avviket"), text("Record what was done. Release or scrap the held batches first.", "Skriv hva som ble gjort. Frigi eller vrak partiene som holdes, først."), "quality", "open|investigating", reasonField),
	}
}

func (o Operation) createIncident() (Record, error) {
	f := o.command.Fields
	severity := firstNonEmpty(f["severity"], "medium")
	if !contains(incidentSeverities, severity) {
		return Record{}, invalid("severity", say("Choose low, medium or high.", "Velg lav, middels eller høy."))
	}
	customer, parent := "", ""
	if f["target"] != "" {
		r, e := o.get(f["target"])
		if e != nil {
			return Record{}, invalid("target", say("Choose a record from the list.", "Velg en post fra listen."))
		}
		parent, customer = r.ID, r.Customer
	}
	if o.actor.Role == "customer" {
		customer = o.actor.Scope
	}
	return o.add("incidents", f["title"], "open", parent, customer, "", Object{"notes": f["notes"], "owner": "jamie", "severity": severity, "reportedAt": todayString()})
}

func (o Operation) changeIncident(r Record) (Record, error) {
	f := o.command.Fields
	held := stringsIn(r.Data, "batches")
	switch o.command.Action {
	case "hold-batch":
		batch, e := o.sameKind(f["batch"], "stock")
		if e != nil {
			return r, e
		}
		switch batch.Status {
		case "available":
			batch.Status = "quarantined"
			batch.Data["holdReason"] = f["reason"]
			if e = o.save(&batch); e != nil {
				return r, e
			}
		case "quarantined":
			if contains(held, batch.ID) {
				return r, invalid("batch", say("This incident already holds the batch.", "Dette avviket sperrer alt partiet."))
			}
		default:
			return r, invalid("batch", say("Only a batch with goods in it can be held.", "Bare et parti med varer i kan sperres."))
		}
		if !contains(held, batch.ID) {
			held = append(held, batch.ID)
		}
		r.Data["batches"] = held
		if r.Status == "open" {
			r.Status = "investigating"
		}
	case "release-batch":
		if !contains(held, f["batch"]) {
			return r, invalid("batch", say("This incident does not hold that batch.", "Dette avviket sperrer ikke det partiet."))
		}
		batch, e := o.sameKind(f["batch"], "stock")
		if e != nil {
			return r, e
		}
		if batch.Status != "quarantined" {
			return r, invalid("batch", say("The batch is already released.", "Partiet er alt frigitt."))
		}
		batch.Status = "available"
		batch.Data["releaseEvidence"] = f["reason"]
		if e = o.save(&batch); e != nil {
			return r, e
		}
	case "resolve":
		still := 0
		for _, id := range held {
			if batch, e := getRecord(o.db, r.Org, id); e == nil && batch.Status == "quarantined" {
				still++
			}
		}
		if still > 0 {
			return r, fail(409, "batchesHeld", oneOrMany(still, say("1 batch is still on hold for this incident. Release it first.", "1 parti er fortsatt sperret av dette avviket. Frigi det først."), sayf("%d batches are still on hold for this incident. Release them first.", "%d partier er fortsatt sperret av dette avviket. Frigi dem først.", still)))
		}
		r.Status = "resolved"
		r.Data["resolution"] = f["reason"]
	}
	return r, o.save(&r)
}

// incidentView is the typed block of the page: the held batches with what each hold affects.
func incidentView(db DB, a Actor, r Record) (Object, error) {
	r = projected(a, r)
	view := Object{"number": r.numberIn(db), "severity": firstNonEmpty(str(r.Data, "severity"), "medium"), "notes": str(r.Data, "notes"), "resolution": str(r.Data, "resolution"), "owner": "", "party": "", "target": nil, "batches": []Object{}}
	if name := seedPersonaNames[str(r.Data, "owner")]; name != "" {
		view["owner"] = name
	}
	if c, e := recordByID(db, r.Org, r.Customer); e == nil {
		view["party"] = c.Title
	}
	if t, e := authorized(db, a, r.Parent); r.Parent != "" && e == nil {
		view["target"] = Object{"id": t.ID, "kind": t.Kind, "number": t.numberIn(db), "title": t.Title}
	}
	if external(a) || !can(a, "stock.read") {
		return view, nil
	}
	batches := []Object{}
	for _, id := range stringsIn(r.Data, "batches") {
		batch, e := recordByID(db, r.Org, id)
		if e != nil {
			continue
		}
		b, e := batchView(db, a, batch)
		if e != nil {
			return nil, e
		}
		batches = append(batches, Object{"id": batch.ID, "number": batch.numberIn(db), "status": batch.Status, "product": b["productTitle"], "warehouse": b["warehouseTitle"], "onHand": b["onHand"], "reserved": b["reserved"], "reservations": b["reservations"], "shipments": b["shipments"]})
	}
	view["batches"] = batches
	return view, nil
}

type incidentRow struct {
	Row
	Severity string `json:"severity"`
	Party    string `json:"party"`
	Held     int    `json:"held"`
	Age      int    `json:"age"`
}

func incidentRows(db DB, a Actor, page any) (any, error) {
	items, ok := page.([]any)
	if !ok {
		return page, nil
	}
	out := make([]any, 0, len(items))
	for _, item := range items {
		row := incidentRow{Row: item.(Row)}
		r, e := getRecord(db, a.Org, row.ID)
		if e != nil {
			return nil, e
		}
		row.Severity = firstNonEmpty(str(r.Data, "severity"), "medium")
		if c, e := recordByID(db, a.Org, r.Customer); e == nil {
			row.Party = c.Title
		}
		if !external(a) {
			for _, id := range stringsIn(r.Data, "batches") {
				if b, e := getRecord(db, a.Org, id); e == nil && b.Status == "quarantined" {
					row.Held++
				}
			}
		}
		if r.Status != "resolved" {
			row.Age = daysSince(row.Date)
		}
		out = append(out, row)
	}
	return out, nil
}

// fillIncidentBatch lists the batches an incident action may name: those it holds to release, else
// the newest 100 with goods for sale.
func (s *Server) fillIncidentBatch(r Record, action string, f *Field) {
	var found []Record
	if action == "release-batch" {
		for _, id := range stringsIn(r.Data, "batches") {
			if b, e := recordByID(s.store.db, r.Org, id); e == nil && b.Status == "quarantined" {
				found = append(found, b)
			}
		}
	} else {
		found, _ = recordsWhere(s.store.db, `org=? AND kind='stock' AND status='available' ORDER BY updated DESC,id LIMIT 100`, r.Org)
	}
	for _, b := range found {
		name, number := b.Title, b.numberIn(s.store.db)
		if !strings.Contains(name, number) {
			name = number + " · " + name
		}
		f.Options = append(f.Options, Option{b.ID, name})
	}
}
