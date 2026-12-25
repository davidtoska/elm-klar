package main

import "strings"

// The guided tour of the README follows one request of Beacon Offices to the invoice. The server
// never resets data, so the tour is started again with a new copy of that request.

const tourAction = "start-tour"

// tourCustomer tells whether the customer is the one of the tour (Beacon Offices of its organisation).
func tourCustomer(r Record) bool { return strings.HasSuffix(r.ID, "-customer-beacon") }

// startTour makes the copy: received today, wanted in thirteen working days, and pinned, so the
// simulated company leaves it alone.
func (o Operation) startTour(customer Record) (Record, error) {
	if !tourCustomer(customer) {
		return customer, fail(409, "transition", say("The tour starts at Beacon Offices.", "Omvisningen starter hos Beacon Offices."))
	}
	var id string
	if e := o.db.QueryRow(`SELECT id FROM records WHERE org=? AND kind='requests' AND customer=? AND instr(flags,' pinned ')>0 ORDER BY id LIMIT 1`, customer.Org, customer.ID).Scan(&id); e != nil {
		return customer, e
	}
	first, e := getRecord(o.db, customer.Org, id)
	if e != nil {
		return customer, e
	}
	data := Object{"due": workday(clock(), 13).Format("2006-01-02"), "pinned": true, "owner": o.actor.ID}
	for _, key := range []string{"customer", "product", "quantity", "price", "discount", "currency", "notes"} {
		data[key] = first.Data[key]
	}
	return o.addNumbered("requests", "Twelve locations", "received", "", customer.ID, "", data)
}
