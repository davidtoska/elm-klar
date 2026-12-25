package main

import (
	"encoding/json"
	"fmt"
	"sort"
	"strings"
)

// The recovery plan of an order with something missing (H41): four ways to get the goods, worked out by
// rule from stock, lanes, purchases and offers, with the day, the extra cost and the margin after. Two
// further suggestions are wrong on purpose: a discontinued substitute and a held batch. A person may look
// at them and say no; the server refuses a yes. No model is called.

func recoveryAction() Action {
	return entry("review-recovery", text("Decide on the suggestions", "Ta stilling til forslagene"), text("Reject a suggestion with a reason. A suggestion that breaks a rule cannot be approved.", "Avvis et forslag med begrunnelse. Et forslag som bryter en regel kan ikke godkjennes."),
		"sales planner manager", "confirmed|fulfilling", field("decisions", say("Decisions (JSON)", "Avgjørelser (JSON)"), "[{id,revision,approved,reason}]").is("json"))
}

// recoveryOption is one way out. Extra and Margin are null for a role without margin.read.
type recoveryOption struct {
	ID       string `json:"id"` // wait, supplier, transfer, split
	Possible bool   `json:"possible"`
	Source   string `json:"source"`   // the supplier or the warehouse the goods come from
	SourceID string `json:"sourceId"` // its id
	Date     string `json:"date"`     // when the last unit is there
	OnTime   int64  `json:"onTime"`
	Late     int64  `json:"late"`
	Extra    *int64 `json:"extra"`
	Margin   *int64 `json:"margin"`
	Change   bool   `json:"change"` // the customer has to accept a later day
}

type recoverySource struct {
	Label   string `json:"label"`
	Kind    string `json:"kind"`
	ID      string `json:"id"`
	Excerpt string `json:"excerpt"`
}

// recoverySuggestion is a suggestion to review; Refusal is the code of the rule it breaks.
type recoverySuggestion struct {
	ID       string           `json:"id"`
	Revision string           `json:"revision"`
	Subject  string           `json:"subject"`
	Before   string           `json:"before"`
	Refusal  string           `json:"refusal"`
	Sources  []recoverySource `json:"sources"`
}

// recovery answers GET P/orders/{id}/recovery?line=: the lines with something missing, and the options and
// suggestions for one of them (the first when none is named).
func (c *Ctx) recovery() (any, error) {
	if external(c.a) {
		return nil, fail(403, "forbidden", say("The recovery plan is for the people of the organisation.", "Gjenopprettingsplanen er for organisasjonens egne folk."))
	}
	order, e := authorized(c.db, c.a, c.params["id"])
	if e != nil {
		return nil, e
	}
	if order.Kind != "orders" {
		return nil, fail(404, "notFound", say("Record unavailable.", "Posten er ikke tilgjengelig."))
	}
	view, e := orderView(c.db, c.a.Org, order, clock())
	if e != nil {
		return nil, e
	}
	missing := []Object{}
	var chosen *orderLineView
	lines, _ := view["lines"].([]orderLineView)
	for i, l := range lines {
		if l.Availability.Short == 0 {
			continue
		}
		missing = append(missing, Object{"id": l.ID, "product": l.Product, "productTitle": l.ProductTitle, "site": l.SiteName, "quantity": l.Quantity - l.Delivered, "short": l.Availability.Short, "due": l.Due})
		if wanted := c.r.URL.Query().Get("line"); wanted == l.ID || wanted == "" && chosen == nil {
			chosen = &lines[i]
		}
	}
	var number string
	if e = c.db.QueryRow(`SELECT number FROM records WHERE org=? AND id=?`, c.a.Org, order.ID).Scan(&number); e != nil {
		return nil, e
	}
	may := func(id string) bool {
		return can(c.a, "orders."+id) && contains([]string{"confirmed", "fulfilling"}, order.Status)
	}
	out := Object{"id": order.ID, "warehouse": shipsFrom(c.db, order), "revision": order.Revision, "number": number, "status": order.Status, "exception": firstNonEmpty(str(order.Data, "exception"), "none"),
		"customer": titleOf(c.db, c.a.Org, order.Customer, ""), "promised": str(order.Data, "due"), "missing": missing, "line": "", "margin": nil,
		"options": []recoveryOption{}, "suggestions": []recoverySuggestion{}, "approval": nil, "change": "", "changeStatus": "",
		"canChange": may("change"), "canReview": may("review-recovery"), "canTransfer": can(c.a, "products.transfer"), "canBuy": can(c.a, "rfqs.create")}
	if chosen != nil {
		options, margin, e := recoveryOptions(c.db, c.a, order, lines, *chosen)
		if e != nil {
			return nil, e
		}
		suggestions, e := recoverySuggestions(c.db, order, *chosen)
		if e != nil {
			return nil, e
		}
		out["line"], out["options"], out["margin"], out["suggestions"] = chosen.ID, options, margin, suggestions
	}
	return out, c.recoveryApproval(order, out)
}

// recoveryOptions works out the four options for the units that are missing on a line.
func recoveryOptions(db DB, a Actor, order Record, lines []orderLineView, line orderLineView) ([]recoveryOption, *int64, error) {
	today, month := clock(), todayString()[:7]
	currency := firstNonEmpty(str(order.Data, "currency"), "NOK")
	open, short := line.Quantity-line.Delivered, line.Availability.Short
	var margin int64
	for _, l := range lines {
		margin += toNOK(db, order.Org, currency, month, l.Net) - l.CurrentCost*l.Quantity
	}
	priced := can(a, "margin.read")
	option := func(id, source, sourceID, date string, late, extra int64) recoveryOption {
		o := recoveryOption{ID: id, Possible: true, Source: source, SourceID: sourceID, Date: date, OnTime: open - late, Late: late, Change: date > line.Due}
		if date <= line.Due {
			o.OnTime, o.Late = open, 0
		}
		if priced {
			after := margin - extra
			o.Extra, o.Margin = &extra, &after
		}
		return o
	}
	out := []recoveryOption{}

	// Wait: one delivery when everything is there. What is bought for this order counts before other supply.
	waitDate, waitFor, buying := line.Availability.Earliest, "", ""
	purchases, e := recordsWhere(db, `org=? AND kind='purchases' AND parent=? AND status IN ('approved','placed','acknowledged','delayed','partially received') ORDER BY date DESC,id`, order.Org, order.ID)
	if e != nil {
		return nil, nil, e
	}
	for _, p := range purchases {
		for _, l := range purchaseLinesOf(p) {
			if str(l, "product") == line.Product && waitFor == "" {
				waitDate, waitFor, buying = firstString(p.Data, "revisedDue", "acknowledgedDue", "due"), titleOf(db, order.Org, p.Supplier, ""), p.Supplier
			}
		}
	}
	if waitDate <= todayString() { // the day it was promised for has passed
		waitDate = workday(today, 1).Format("2006-01-02")
	}
	out = append(out, option("wait", waitFor, buying, waitDate, open, 0))
	best := waitDate

	// Another supplier: the earliest delivery among the last offers, then the cheapest.
	type bid struct {
		supplier, title, date string
		extra                 int64
	}
	bids := []bid{}
	product, e := recordByID(db, order.Org, line.Product)
	if e != nil {
		return nil, nil, e
	}
	offers, e := recordsWhere(db, `org=? AND kind='offers' AND product=? AND supplier!='' ORDER BY date DESC,id`, order.Org, line.Product)
	if e != nil {
		return nil, nil, e
	}
	seen := map[string]bool{buying: true}
	for _, offer := range offers {
		if until := str(offer.Data, "validUntil"); seen[offer.Supplier] || until != "" && until < todayString() || product.Status != "active" {
			continue
		}
		seen[offer.Supplier] = true
		s, e := recordByID(db, order.Org, offer.Supplier)
		if e != nil || s.Status != "active" {
			continue
		}
		units := max(short, num(offer.Data, "minimum"))
		if units > short && units > num(offer.Data, "quantity") {
			continue
		}
		unit := toNOK(db, order.Org, firstNonEmpty(str(offer.Data, "currency"), "NOK"), month, num(offer.Data, "price"))
		freight := toNOK(db, order.Org, firstNonEmpty(str(offer.Data, "currency"), "NOK"), month, num(offer.Data, "shipping"))
		// What is bought above the missing units goes to stock and is not a cost of this order.
		bids = append(bids, bid{s.ID, s.Title, workday(today, int(max(1, num(s.Data, "leadDays")))).Format("2006-01-02"), (unit-line.CurrentCost)*short + freight})
	}
	sort.SliceStable(bids, func(i, j int) bool {
		if bids[i].date != bids[j].date {
			return bids[i].date < bids[j].date
		}
		return bids[i].extra < bids[j].extra
	})
	if len(bids) > 0 {
		out = append(out, option("supplier", bids[0].title, bids[0].supplier, bids[0].date, short, bids[0].extra))
		best = min(best, bids[0].date)
	} else {
		out = append(out, recoveryOption{ID: "supplier"})
	}

	// A transfer: the warehouse with enough free units that is nearest in days.
	var from, title string
	var days int
	home := shipsFrom(db, order)
	e = db.QueryRow(`SELECT s.warehouse,coalesce(w.title,s.warehouse),l.transit_days FROM stock_levels s JOIN lanes l ON l.org=s.org AND l.from_warehouse=s.warehouse AND l.to_warehouse=? LEFT JOIN records w ON w.id=s.warehouse
		WHERE s.org=? AND s.product=? AND s.warehouse!=? AND s.on_hand-s.held-s.reserved>=? ORDER BY l.transit_days,s.warehouse LIMIT 1`, home, order.Org, line.Product, home, short).Scan(&from, &title, &days)
	if e == nil {
		o := option("transfer", title, from, workday(today, days).Format("2006-01-02"), short, 0)
		out = append(out, o)
		best = min(best, o.Date)
	} else {
		out = append(out, recoveryOption{ID: "transfer"})
	}

	// A split: what is here goes on the promised day, the rest when it can come.
	if short < open {
		out = append(out, option("split", "", "", best, short, 0))
	} else {
		out = append(out, recoveryOption{ID: "split"})
	}
	if !priced {
		return out, nil, nil
	}
	return out, &margin, nil
}

// shipsFrom is the warehouse of an order: its own, else the one that holds most of what is reserved for it.
func shipsFrom(db DB, order Record) string {
	home := str(order.Data, "warehouse")
	if home == "" {
		_ = db.QueryRow(`SELECT b.warehouse FROM reservations x JOIN records b ON b.id=x.batch WHERE x.org=? AND x.order_id=? GROUP BY b.warehouse ORDER BY sum(x.quantity) DESC,b.warehouse LIMIT 1`, order.Org, order.ID).Scan(&home)
	}
	return home
}

// recoverySuggestions are the two wrong ones, without those a person has already rejected.
func recoverySuggestions(db DB, order Record, line orderLineView) ([]recoverySuggestion, error) {
	out := []recoverySuggestion{}
	before := fmt.Sprintf("%d × %s", line.Availability.Short, line.ProductTitle)
	add := func(id, refusal string, r Record, source recoverySource) error {
		var rejected int
		key := order.ID + "/" + line.ID + "/" + id
		if e := db.QueryRow(`SELECT count(*) FROM records WHERE org=? AND kind='proposals' AND parent=? AND status='rejected' AND json_extract(data,'$.recovery')=?`, order.Org, order.ID, key).Scan(&rejected); e != nil || rejected > 0 {
			return e
		}
		out = append(out, recoverySuggestion{ID: line.ID + "/" + id, Revision: fmt.Sprintf("%d.%d", order.Revision, r.Revision), Subject: source.Label, Before: before, Refusal: refusal, Sources: []recoverySource{source}})
		return nil
	}
	substitutes, e := recordsWhere(db, `org=? AND kind='products' AND status='discontinued' AND id!=? ORDER BY json_extract(data,'$.category')=(SELECT json_extract(data,'$.category') FROM records WHERE id=?) DESC,id LIMIT 1`, order.Org, line.Product, line.Product)
	if e != nil {
		return nil, e
	}
	for _, p := range substitutes {
		if e = add("substitute", "discontinued", p, recoverySource{p.Title, "products", p.ID, joined(str(p.Data, "sku"), strings.TrimSpace(codeName(p.Status)+" "+str(p.Data, "discontinuedAt")))}); e != nil {
			return nil, e
		}
	}
	batches, e := recordsWhere(db, `org=? AND kind='stock' AND status='quarantined' ORDER BY product=? DESC,id LIMIT 1`, order.Org, line.Product)
	if e != nil {
		return nil, e
	}
	for _, b := range batches {
		if e = add("batch", "held", b, recoverySource{b.Title, "stock", b.ID, joined(batchNumber(db, order.Org, b.ID), codeName(b.Status))}); e != nil {
			return nil, e
		}
	}
	return out, nil
}

var suggestionRefusals = map[string]string{
	"discontinued": say("Discontinued products cannot be delivered. Reject this suggestion.", "Utgåtte produkter kan ikke leveres. Avslå dette forslaget."),
	"held":         say("This batch is held by quality and cannot be used before it is released. Reject this suggestion.", "Partiet er sperret av kvalitet og kan ikke brukes før det er frigitt. Avslå dette forslaget."),
}

type recoveryDecision struct {
	ID       string `json:"id"`
	Revision string `json:"revision"`
	Approved bool   `json:"approved"`
	Reason   string `json:"reason"`
}

// reviewRecovery stores the rejections. One approved suggestion that breaks a rule stops them all, and the
// order is not touched in any case.
func (o Operation) reviewRecovery(order Record) (Record, error) {
	var decisions []recoveryDecision
	if json.Unmarshal([]byte(o.command.Fields["decisions"]), &decisions) != nil || len(decisions) == 0 || len(decisions) > 20 {
		return order, invalid("decisions", say("Decide on at least one suggestion.", "Avgjør minst ett forslag."))
	}
	view, e := orderView(o.db, order.Org, order, clock())
	if e != nil {
		return order, e
	}
	current := map[string]recoverySuggestion{}
	for _, l := range view["lines"].([]orderLineView) {
		if l.Availability.Short > 0 {
			list, e := recoverySuggestions(o.db, order, l)
			if e != nil {
				return order, e
			}
			for _, s := range list {
				current[s.ID] = s
			}
		}
	}
	for _, d := range decisions {
		s, ok := current[d.ID]
		switch {
		case !ok || s.Revision != d.Revision:
			return order, fail(409, "outdatedEvidence", say("This suggestion is no longer current. Read the new ones and decide again.", "Forslaget er ikke lenger aktuelt. Les de nye og avgjør på nytt."))
		case d.Approved:
			return order, fail(409, "unsafeProposal", suggestionRefusals[s.Refusal])
		case strings.TrimSpace(d.Reason) == "":
			return order, invalid("decisions", say("Give a reason for each rejection.", "Gi en begrunnelse for hvert avslag."))
		}
	}
	var last Record
	for _, d := range decisions {
		s := current[d.ID]
		last, e = o.add("proposals", "Recovery suggestion · "+s.Subject, "rejected", order.ID, "", "", Object{"target": order.ID, "targetRevision": order.Revision, "recovery": order.ID + "/" + s.ID, "refusal": s.Refusal,
			"before": s.Before, "after": s.Subject, "evidence": s.Sources[0].ID, "decision": d.Reason, "provider": "rules-v1", "valid": false, "owner": o.actor.ID})
		if e != nil {
			return order, e
		}
	}
	return last, nil
}

// recoveryApproval adds the newest delivery change of the order as the steps of an approval: commercial,
// planning, then the customer.
func (c *Ctx) recoveryApproval(order Record, out Object) error {
	changes, e := recordsWhere(c.db, `org=? AND kind='order-changes' AND parent=? ORDER BY created DESC,id DESC LIMIT 1`, c.a.Org, order.ID)
	if e != nil || len(changes) == 0 {
		return e
	}
	change := changes[0]
	history, e := auditEntries(c.db, c.a.Org, change.ID, 50)
	if e != nil {
		return e
	}
	nb := c.s.languageOf(c.r, c.a) == "nb"
	pick := func(t Text) string {
		if nb {
			return t.Nb
		}
		return t.En
	}
	steps, current := []Object{}, 0
	for i, step := range []struct {
		title         Text
		action, roles string
	}{
		{text("Commercial consequence", "Kommersiell konsekvens"), "commercial-review", "commercial manager"},
		{text("Delivery plan", "Leveringsplan"), "planning-review", "planner manager"},
		{text("The customer accepts", "Kunden godtar"), "accept", "customer"},
	} {
		decisions, seats := []Object{}, []Object{}
		for _, h := range history {
			if h.Action == step.action {
				decisions = append(decisions, Object{"actor": h.Actor, "at": h.At, "reason": ""})
				seats = append(seats, Object{"actor": h.Actor, "name": h.ActorName})
			}
		}
		if len(seats) == 0 {
			rows, e := membersWith(c.db, c.a.Org, strings.Fields(step.roles), order.Customer, change.CreatedBy)
			if e != nil {
				return e
			}
			seats = rows
		} else {
			current = i + 1
		}
		state := "pending"
		if len(decisions) > 0 {
			state = "approved"
		}
		steps = append(steps, Object{"title": pick(step.title), "role": step.roles, "quorum": "any", "seats": seats, "decisions": decisions, "state": state})
	}
	problem := ""
	if change.Status == "rejected" {
		problem = pick(text("Rejected: ", "Avvist: ")) + str(change.Data, "decision")
	}
	out["change"], out["changeStatus"] = change.ID, change.Status
	if contains([]string{"commercial review", "planning review", "awaiting customer"}, change.Status) {
		out["canChange"] = false // one open change of a line at a time
	}
	out["approval"] = Object{"state": change.Status, "steps": steps, "current": current, "problem": problem, "preparers": []string{change.CreatedBy}}
	return nil
}

// membersWith are the active people with one of the roles, without the one who proposed; for the
// role customer the contacts of that customer.
func membersWith(db DB, org string, wanted []string, customer, without string) ([]Object, error) {
	rows, e := db.Query(`SELECT actor,name,role,scope FROM memberships WHERE org=? AND active=1 ORDER BY name`, org)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	out := []Object{}
	for rows.Next() {
		var actor, name, role, scope string
		if e = rows.Scan(&actor, &name, &role, &scope); e != nil {
			return nil, e
		}
		if contains(wanted, role) && actor != without && (role != "customer" || scope == customer) {
			out = append(out, Object{"actor": actor, "name": name})
		}
	}
	return out, rows.Err()
}
