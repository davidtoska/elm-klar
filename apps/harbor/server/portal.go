package main

import (
	"net/http"
	"sort"
	"strconv"
	"strings"
)

// The customer portal (H15, screens 26-28): hand-built projections, never the staff record with
// keys taken out. Every answer is made of the fields written below, so a new field on a quotation
// or an order reaches the portal only when it is added here. The portal never carries `cost`,
// `margin`, `supplier` or `notes`, nor the approval block: TestPortalNeverReturnsCostMarginSupplier
// walks every portal route as Riley and checks every key of every answer.

// portalCustomer is the customer the signed-in actor speaks for, or the refusal for another role.
func portalCustomer(a Actor) (supplier bool, e error) {
	switch a.Role {
	case "customer":
		return false, nil
	case "supplier":
		return true, nil
	}
	return false, fail(403, "forbidden", say("The portal is for customers and suppliers.", "Portalen er for kunder og leverandører."))
}

// portalHome answers P/portal: what waits for this customer, newest first.
func (s *Server) portalHome(a Actor) (any, error) {
	supplier, e := portalCustomer(a)
	if e != nil {
		return nil, e
	}
	cards := []Object{}
	name := ""
	if supplier {
		party, e := recordByID(s.store.db, a.Org, a.Scope)
		if e != nil {
			return nil, e
		}
		name = party.Title
		if cards, e = supplierCards(s.store.db, a); e != nil {
			return nil, e
		}
	} else {
		customer, e := recordByID(s.store.db, a.Org, a.Scope)
		if e != nil {
			return nil, e
		}
		name = customer.Title
		offers, e := recordsWhere(s.store.db, `org=? AND kind='quotations' AND customer=? AND status='sent' ORDER BY updated DESC,id LIMIT 50`, a.Org, a.Scope)
		if e != nil {
			return nil, e
		}
		for _, q := range offers {
			cards = append(cards, Object{"kind": "offer", "id": q.ID, "number": q.numberIn(s.store.db), "title": q.Title, "status": q.Status,
				"total": num(q.Data, "total"), "currency": firstNonEmpty(str(q.Data, "currency"), "NOK"), "date": firstNonEmpty(str(q.Data, "validUntil"), str(q.Data, "date")),
				"revision": firstNonEmpty(numText(q.Data, "revisionNumber"), "1")})
		}
		changes, e := recordsWhere(s.store.db, `org=? AND kind='order-changes' AND customer=? AND status='awaiting customer' ORDER BY updated DESC,id LIMIT 50`, a.Org, a.Scope)
		if e != nil {
			return nil, e
		}
		for _, c := range changes {
			card, e := changeCard(s.store.db, c)
			if e != nil {
				return nil, e
			}
			cards = append(cards, card)
		}
		orders, e := recordsWhere(s.store.db, `org=? AND kind='orders' AND customer=? AND status IN ('confirmed','fulfilling','fulfilled') ORDER BY updated DESC,id LIMIT 50`, a.Org, a.Scope)
		if e != nil {
			return nil, e
		}
		for _, o := range orders {
			cards = append(cards, Object{"kind": "order", "id": o.ID, "number": o.numberIn(s.store.db), "title": o.Title, "status": o.Status,
				"total": num(o.Data, "total"), "currency": firstNonEmpty(str(o.Data, "currency"), "NOK"), "date": firstNonEmpty(str(o.Data, "due"), str(o.Data, "date")),
				"ordered": orderedQuantity(o), "delivered": deliveredQuantity(o)})
		}
	}
	return Object{"customerName": name, "cards": cards}, nil
}

// changeCard is a proposed new day for a delivery, as the customer has to decide on it.
func changeCard(db DB, c Record) (Object, error) {
	order, e := recordByID(db, c.Org, c.Parent)
	if e != nil {
		return nil, e
	}
	return Object{"kind": "change", "id": c.ID, "number": order.numberIn(db), "title": siteName(db, c.Org, c.Customer, str(c.Data, "site")), "status": c.Status, "total": 0, "currency": firstNonEmpty(str(order.Data, "currency"), "NOK"),
		"date": str(c.Data, "due"), "before": str(c.Data, "before"), "quantity": num(c.Data, "quantity"), "reason": str(c.Data, "reason")}, nil
}

func numText(o Object, k string) string {
	if n := num(o, k); n != 0 {
		return itoa(n)
	}
	return ""
}

func itoa(n int64) string { return strconv.FormatInt(n, 10) }

// portalRecord is the record of a portal route when the actor may read it.
func (s *Server) portalRecord(a Actor, id, kind string) (Record, error) {
	if _, e := portalCustomer(a); e != nil {
		return Record{}, e
	}
	r, e := authorized(s.store.db, a, id)
	if e != nil {
		return Record{}, e
	}
	if r.Kind != kind {
		return Record{}, fail(404, "notFound", say("This record is unavailable in your workspace.", "Denne posten er ikke tilgjengelig i arbeidsområdet ditt."))
	}
	return r, nil
}

// portalActions are the actions the customer may take on the record now, with their fields.
func (s *Server) portalActions(r *http.Request, a Actor, record Record) []Action {
	out := []Action{}
	for _, action := range actionCatalog(record.Kind) {
		if contains(action.Roles, a.Role) && contains(action.States, record.Status) {
			s.fillFields(a, record, &action)
			out = append(out, toCustomer(a, record.Kind, action).inLanguage(s.languageOf(r, a)))
		}
	}
	return out
}

// customerWords are the actions the catalogue describes to the staff, said to the customer who takes them.
var customerWords = map[string][2]Text{
	"quotations.decline":    {text("Decline this offer", "Takk nei til tilbudet"), text("Tell us why, so that we can do better next time. The offer is closed, and nothing is ordered.", "Fortell oss hvorfor, så vi kan gjøre det bedre neste gang. Tilbudet lukkes, og ingenting blir bestilt.")},
	"quotations.accept":     {text("Accept this offer", "Aksepter tilbudet"), text("You order what the offer says, at these prices. We confirm the order at once.", "Du bestiller det som står i tilbudet, til disse prisene. Vi bekrefter ordren med en gang.")},
	"requests.edit":         {text("Edit request", "Rediger forespørsel"), text("Change what you ask for. You can do it until we have made you an offer.", "Endre det du ber om. Det kan du gjøre til vi har laget et tilbud.")},
	"quotations.ask-change": {text("Ask for a change", "Be om endring"), text("We read your message and send you a new offer. Nothing is ordered.", "Vi leser meldingen din og sender deg et nytt tilbud. Ingenting blir bestilt.")},
}

func toCustomer(a Actor, kind string, action Action) Action {
	words, own := customerWords[kind+"."+action.ID]
	if a.Role != "customer" || !own {
		return action
	}
	action.Label, action.LabelNb, action.Description, action.DescriptionNb = words[0].En, words[0].Nb, words[1].En, words[1].Nb
	action.Fields = append([]Field{}, action.Fields...)
	for i := range action.Fields {
		if f := &action.Fields[i]; f.Key == "reason" {
			f.Label, f.Hint = say("Your comment", "Kommentaren din"), say("We keep it with the offer.", "Vi tar vare på den sammen med tilbudet.")
			if action.ID == "decline" {
				f.Hint = say("Must be filled in when the reason is Other.", "Må fylles ut når årsaken er Annet.")
			}
		}
	}
	return action
}

// portalOffer answers P/portal-offer/{id}: the exact revision as it was sent, its lines, totals
// with VAT, what changed since the revision before it, and the actions the customer has.
func (s *Server) portalOffer(r *http.Request, a Actor, id string) (any, error) {
	if waiting, e := withdrawnOffer(s.store.db, a, id); e != nil || waiting != nil {
		return waiting, e
	}
	q, e := s.portalRecord(a, id, "quotations")
	if e != nil {
		return nil, e
	}
	view, e := quotationView(s.store.db, a.Org, q, clock())
	if e != nil {
		return nil, e
	}
	sites := map[string]string{}
	for _, site := range objectsOf(view, "sites") {
		sites[str(site, "id")] = str(site, "name")
	}
	lines := []Object{}
	for _, l := range objectsOf(view, "lines") {
		lines = append(lines, Object{"position": num(l, "position"), "product": str(l, "productTitle"), "sku": str(l, "sku"), "site": sites[str(l, "site")],
			"quantity": num(l, "quantity"), "price": num(l, "price"), "discount": num(l, "discount"), "net": num(l, "net"), "vatBp": num(l, "vatBp")})
	}
	out := Object{"id": q.ID, "number": q.numberIn(s.store.db), "title": q.Title, "status": q.Status, "revision": q.Revision,
		"revisionNumber": maxInt(num(q.Data, "revisionNumber"), 1), "currency": view["currency"], "validUntil": view["validUntil"],
		"paymentTerms": view["paymentTerms"], "remark": view["note"], "lines": lines,
		"net": view["net"], "vat": view["vat"], "vatTotal": view["vatTotal"], "gross": view["gross"],
		"actions": s.portalActions(r, a, q), "changes": []Object{}, "previousNumber": int64(0)}
	if prev := str(q.Data, "previous"); prev != "" {
		if p, e := recordByID(s.store.db, a.Org, prev); e == nil && p.Customer == q.Customer {
			out["previousNumber"] = maxInt(num(p.Data, "revisionNumber"), 1)
			out["changes"] = offerChanges(p, q, sites)
		}
	}
	return out, nil
}

// withdrawnOffer is what a customer sees of an offer it asked to have changed: the offer is with the seller
// again, so nothing of it is shown but the number and the customer's own words. Nil for any other offer.
func withdrawnOffer(db DB, a Actor, id string) (any, error) {
	q, e := getRecord(db, a.Org, id)
	if e != nil || a.Role != "customer" || q.Kind != "quotations" || q.Customer != a.Scope || canRead(a, q) {
		return nil, nil // the ordinary answer, a refusal included
	}
	asked := objectOf(q.Data, "changeRequest")
	if asked == nil {
		return nil, nil
	}
	return Object{"id": q.ID, "number": q.numberIn(db), "title": "", "status": "withdrawn", "revision": q.Revision, "revisionNumber": maxInt(num(q.Data, "revisionNumber"), 1),
		"currency": firstNonEmpty(str(q.Data, "currency"), "NOK"), "validUntil": "", "paymentTerms": 0, "remark": "", "lines": []Object{}, "net": 0, "vat": []Object{}, "vatTotal": 0, "gross": 0,
		"actions": []Action{}, "changes": []Object{}, "previousNumber": 0, "asked": str(asked, "text")}, nil
}

func maxInt(a, b int64) int64 {
	if a > b {
		return a
	}
	return b
}

func objectsOf(o Object, k string) []Object {
	switch v := o[k].(type) {
	case []Object:
		return v
	}
	return nil
}

// offerChanges lists what differs between two revisions of an offer, as before and after texts:
// the header, and every line by product and site.
func offerChanges(before, after Record, sites map[string]string) []Object {
	out := []Object{}
	add := func(label, was, now string) {
		if was != now {
			out = append(out, Object{"label": label, "before": was, "after": now})
		}
	}
	add("validUntil", firstNonEmpty(str(before.Data, "validUntil"), str(before.Data, "date")), firstNonEmpty(str(after.Data, "validUntil"), str(after.Data, "date")))
	add("paymentTerms", itoa(num(before.Data, "paymentTerms")), itoa(num(after.Data, "paymentTerms")))
	add("total", itoa(num(before.Data, "total")), itoa(num(after.Data, "total")))
	index := func(r Record) map[string]Object {
		m := map[string]Object{}
		for _, l := range objects(r.Data, "lines") {
			m[str(l, "product")+"|"+str(l, "site")] = l
		}
		return m
	}
	was, now := index(before), index(after)
	keys := []string{}
	for k := range was {
		keys = append(keys, k)
	}
	for k := range now {
		if _, ok := was[k]; !ok {
			keys = append(keys, k)
		}
	}
	sort.Strings(keys)
	for _, k := range keys {
		label := strings.Replace(k, "|", " / ", 1)
		if p := strings.SplitN(k, "|", 2); len(p) == 2 {
			label = p[0] + " / " + sites[p[1]]
		}
		w, n := was[k], now[k]
		switch {
		case w == nil:
			add("line:"+label, "", itoa(num(n, "quantity"))+" x "+itoa(num(n, "price")))
		case n == nil:
			add("line:"+label, itoa(num(w, "quantity"))+" x "+itoa(num(w, "price")), "")
		default:
			add("line:"+label, itoa(num(w, "quantity"))+" x "+itoa(num(w, "price"))+" -"+itoa(num(w, "discount")), itoa(num(n, "quantity"))+" x "+itoa(num(n, "price"))+" -"+itoa(num(n, "discount")))
		}
	}
	return out
}

// portalOrder answers P/portal-order/{id}: the order's state, and per delivery site what was
// ordered, what has been delivered and the shipments with their state and date.
func (s *Server) portalOrder(a Actor, id string) (any, error) {
	o, e := s.portalRecord(a, id, "orders")
	if e != nil {
		return nil, e
	}
	customer, e := recordByID(s.store.db, a.Org, o.Customer)
	if e != nil {
		return nil, e
	}
	names := map[string]string{}
	for _, site := range objects(customer.Data, "sites") {
		names[str(site, "id")] = str(site, "name")
	}
	titles := map[string]string{}
	title := func(product string) string {
		if t, ok := titles[product]; ok {
			return t
		}
		if p, e := recordByID(s.store.db, a.Org, product); e == nil {
			titles[product] = p.Title
		} else {
			titles[product] = product
		}
		return titles[product]
	}
	shipments, e := recordsWhere(s.store.db, `org=? AND kind='shipments' AND parent=? ORDER BY json_extract(data,'$.due'),id`, a.Org, o.ID)
	if e != nil {
		return nil, e
	}
	o.Data["number"] = o.numberIn(s.store.db)
	for _, sh := range shipments {
		sh.Data["number"] = sh.numberIn(s.store.db)
	}
	var created string
	if e = s.store.db.QueryRow(`SELECT created FROM records WHERE id=?`, o.ID).Scan(&created); e != nil {
		return nil, e
	}
	sites := []Object{}
	position := map[string]int{}
	for _, l := range objects(o.Data, "lines") {
		site := str(l, "site")
		i, ok := position[site]
		if !ok {
			i = len(sites)
			position[site] = i
			sites = append(sites, Object{"id": site, "name": firstNonEmpty(names[site], site), "ordered": int64(0), "delivered": int64(0), "lines": []Object{}, "shipments": []Object{}, "late": []Object{}})
		}
		sites[i]["ordered"] = sites[i]["ordered"].(int64) + num(l, "quantity")
		sites[i]["delivered"] = sites[i]["delivered"].(int64) + num(l, "delivered")
		sites[i]["lines"] = append(sites[i]["lines"].([]Object), Object{"product": title(str(l, "product")), "quantity": num(l, "quantity"), "delivered": num(l, "delivered")})
		if late, due := lateUnits(l); late > 0 {
			sites[i]["late"] = append(sites[i]["late"].([]Object), Object{"quantity": late, "due": due})
		}
	}
	changes, e := recordsWhere(s.store.db, `org=? AND kind='order-changes' AND parent=? AND status='awaiting customer' ORDER BY updated DESC,id`, a.Org, o.ID)
	if e != nil {
		return nil, e
	}
	waiting := []Object{}
	for _, c := range changes {
		card, e := changeCard(s.store.db, c)
		if e != nil {
			return nil, e
		}
		waiting = append(waiting, card)
	}
	for _, sh := range shipments {
		if i, ok := position[str(sh.Data, "site")]; ok {
			sites[i]["shipments"] = append(sites[i]["shipments"].([]Object), Object{"number": str(sh.Data, "number"), "status": sh.Status, "quantity": num(sh.Data, "quantity"), "due": str(sh.Data, "due")})
		}
	}
	bills, e := recordsWhere(s.store.db, `org=? AND kind='invoices' AND parent=? AND json_extract(data,'$.direction')='customer' ORDER BY created,id`, a.Org, o.ID)
	if e != nil {
		return nil, e
	}
	invoices := []Object{}
	for _, b := range bills {
		invoices = append(invoices, Object{"id": b.ID, "number": b.numberIn(s.store.db), "status": b.Status, "gross": invoiceGross(b), "due": str(b.Data, "due")})
	}
	return Object{"invoices": invoices, "events": portalEvents(o, created, shipments), "id": o.ID, "number": o.numberIn(s.store.db), "title": o.Title, "status": o.Status, "currency": firstNonEmpty(str(o.Data, "currency"), "NOK"),
		"total": num(o.Data, "total"), "due": firstNonEmpty(str(o.Data, "due"), str(o.Data, "date")), "ordered": orderedQuantity(o), "delivered": deliveredQuantity(o), "sites": sites, "changes": waiting}, nil
}

// portalEvents is what happened to the order, newest first, as its customer may know it: when it was
// placed, and each shipment that left or arrived. Times that were not recorded give no event.
func portalEvents(order Record, created string, shipments []Record) []Object {
	events := []Object{}
	add := func(at, code string, r Record) {
		if at != "" {
			events = append(events, Object{"at": at, "code": code, "number": str(r.Data, "number"), "quantity": num(r.Data, "quantity")})
		}
	}
	add(firstNonEmpty(str(order.Data, "placedAt"), created), "placed", order)
	for _, sh := range shipments {
		add(str(sh.Data, "dispatchedAt"), "dispatched", sh)
		add(str(sh.Data, "deliveredAt"), "delivered", sh)
	}
	sort.SliceStable(events, func(i, j int) bool { return str(events[i], "at") > str(events[j], "at") })
	return events
}

// requestView is the typed block of a request for staff (screen 25): the original text next to the
// facts it was understood as, and the quotation prepared from it when there is one.
func requestView(db DB, org string, r Record) (Object, error) {
	out := Object{"original": str(r.Data, "notes"), "quantity": num(r.Data, "quantity"), "price": num(r.Data, "price"), "currency": firstNonEmpty(str(r.Data, "currency"), "NOK"),
		"due": str(r.Data, "due"), "number": r.numberIn(db), "owner": memberName(db, r.Org, str(r.Data, "owner")), "quotation": "", "quotationStatus": "", "quotationTitle": ""}
	if c, e := recordByID(db, org, r.Customer); e == nil {
		out["customerTitle"] = c.Title
		out["customerId"] = c.ID
	}
	if p, e := recordByID(db, org, str(r.Data, "product")); e == nil {
		out["productTitle"] = p.Title
		out["sku"] = str(p.Data, "sku")
	}
	quotes, e := recordsWhere(db, `org=? AND kind='quotations' AND parent=? ORDER BY updated DESC,id LIMIT 1`, org, r.ID)
	if e != nil {
		return nil, e
	}
	if len(quotes) > 0 {
		out["quotation"], out["quotationStatus"], out["quotationTitle"] = quotes[0].ID, quotes[0].Status, quotes[0].Title
	}
	return out, nil
}
