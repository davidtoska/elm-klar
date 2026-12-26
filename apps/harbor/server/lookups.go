package main

import (
	"database/sql"
	"strings"
)

// What a lookup field may choose from. A field names one kind of record, several ("orders,stock"), or
// "colleagues": the people of the organisation. The person only ever finds what they may read, with
// one exception: a customer finds the active products by name and number, to ask for one.

const colleagues = "colleagues"

// relatedKinds is what an incident, a workflow run or a preparation can be about.
const (
	incidentKinds = "orders,shipments,stock,purchases,returns"
	runKinds      = "orders,requests"
	assistKinds   = "quotations,orders"
)

// lookupScope is the SQL of what a person may choose of the kinds.
func lookupScope(db DB, a Actor, wanted string) (string, []any, error) {
	kinds := []string{}
	for _, kind := range strings.Split(wanted, ",") {
		if !contains(resourceKinds, kind) {
			return "", nil, fail(404, "notFound", say("Unknown resource family.", "Ukjent type post."))
		}
		if p := readPermission(kind); p == "" || can(a, p) {
			kinds = append(kinds, kind)
		}
	}
	if len(kinds) == 0 {
		return "", nil, forbidden(readPermission(strings.Split(wanted, ",")[0]))
	}
	if a.Role == "customer" && wanted == "products" {
		return `org=? AND kind='products' AND status='active'`, []any{a.Org}, nil
	}
	where, args := scopeSQL(a)
	where += ` AND kind IN (?` + strings.Repeat(",?", len(kinds)-1) + `)`
	for _, kind := range kinds {
		args = append(args, kind)
	}
	if own := memberWarehouses(db, a); wanted == "warehouses" && len(own) > 0 {
		where += ` AND id IN (?` + strings.Repeat(",?", len(own)-1) + `)`
		for _, w := range own {
			args = append(args, w)
		}
	}
	return where, args, nil
}

// colleagueOptions are the active people of the organisation that work can be given to.
func colleagueOptions(db DB, a Actor, search string) ([]LookupOption, error) {
	if external(a) {
		return nil, forbidden("sales.read")
	}
	rows, e := db.Query(`SELECT actor,name,role FROM memberships WHERE org=? AND active=1 AND role NOT IN ('customer','supplier','auditor') ORDER BY name,actor`, a.Org)
	if e != nil {
		return nil, e
	}
	defer rows.Close()
	out := []LookupOption{}
	for rows.Next() {
		var o LookupOption
		var name, role string
		if e = rows.Scan(&o.ID, &name, &role); e != nil {
			return nil, e
		}
		o.Label = joined(name, codeName(role))
		if search == "" || strings.Contains(strings.ToLower(name+" "+o.ID+" "+inLanguage(o.Label, "en")+" "+inLanguage(o.Label, "nb")), strings.ToLower(search)) {
			out = append(out, o)
		}
	}
	return out, rows.Err()
}

// lookupLabel is a record as a choice: its number and what it is called.
func lookupLabel(rows *sql.Rows) (any, error) {
	var o LookupOption
	var number, title string
	e := rows.Scan(&o.ID, &number, &title, &o.Description)
	o.Label = title
	if number != "" && !strings.Contains(title, number) {
		o.Label = number + " " + title
	}
	return o, e
}

// fillLookup gives a field its first choices; the rest is found by typing (GET P/lookup/{kind}).
func (s *Server) fillLookup(a Actor, r Record, f *Field) {
	if f.LookupKind == colleagues {
		people, _ := colleagueOptions(s.store.db, a, "")
		for _, p := range people {
			f.Options = append(f.Options, Option{p.ID, p.Label})
		}
		return
	}
	actor := a
	if r.Kind == "products" {
		actor.Role = "manager" // goods go to any warehouse of the organisation
	}
	where, args, e := lookupScope(s.store.db, actor, f.LookupKind)
	if e != nil {
		return
	}
	rows, e := s.store.db.Query(`SELECT id,number,title,status FROM records WHERE `+where+` ORDER BY title,id LIMIT 101`, args...)
	if e != nil {
		return
	}
	options, e := scanAll(rows, lookupLabel)
	if e != nil {
		return
	}
	for i, option := range options {
		if i == 100 {
			f.Hint = strings.TrimSpace(f.Hint + " " + say("Type to search; the first 100 are listed.", "Skriv for å søke; de første 100 vises."))
			break
		}
		o := option.(LookupOption)
		f.Options = append(f.Options, Option{o.ID, o.Label})
	}
	if len(f.Options) == 1 && f.Required && f.Value == "" {
		f.Value = f.Options[0].Value
	}
}

// lineOption is a line of an order or a quotation as a choice: where it goes and what is left of it.
func (s *Server) lineOption(r Record, l Object, left int64) Option {
	product := titleOf(s.store.db, r.Org, str(l, "product"), "")
	return Option{str(l, "id"), joined(siteName(s.store.db, r.Org, r.Customer, str(l, "site")), product, unitsOf(left))}
}

// leftToShip is what no shipment is planned for yet on a line, the most the server takes for a new one.
func (s *Server) leftToShip(r Record, l Object) int64 {
	planned, e := plannedShipments(s.store.db, r.Org, r.ID, str(l, "id"), "", "")
	if e != nil {
		return 0
	}
	return num(l, "quantity") - planned
}

// quantityToStart is what the quantity of an order's action starts with: a purchase or a request for
// offers covers what the order is short of, and a shipment follows its line, so it is filled in only
// when there is one line to choose. Nothing is filled in that would be refused.
func (s *Server) quantityToStart(r Record, action string) string {
	var start int64
	if action == "shipment" {
		open := 0
		for _, l := range objects(r.Data, "lines") {
			if left := s.leftToShip(r, l); left > 0 {
				open, start = open+1, left
			}
		}
		if open != 1 {
			return ""
		}
	} else {
		var reserved int64
		_ = s.store.db.QueryRow(`SELECT COALESCE(sum(quantity),0) FROM reservations WHERE org=? AND order_id=?`, r.Org, r.ID).Scan(&reserved)
		start = orderedQuantity(r) - deliveredQuantity(r) - reserved
	}
	if start <= 0 {
		return ""
	}
	return describeInt(start)
}
