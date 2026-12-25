package main

import "strings"

// A change of one delivery: who is to decide next, what they are told, and what the order says of a line
// once the customer has accepted the new day.

// changeSeats are the people who decide a change in its present state: the reviewers apart from the one who
// proposed it, then the customer's contacts.
func changeSeats(db DB, r Record) ([]Object, error) {
	switch r.Status {
	case "commercial review":
		return membersWith(db, r.Org, []string{"commercial", "manager"}, r.Customer, r.CreatedBy)
	case "planning review":
		return membersWith(db, r.Org, []string{"planner", "manager"}, r.Customer, r.CreatedBy)
	case "awaiting customer":
		return membersWith(db, r.Org, []string{"customer"}, r.Customer, "")
	}
	return nil, nil
}

// tellChange tells those who decide next, or the one who proposed the change when it is decided.
func (o Operation) tellChange(r Record) error {
	seats, e := changeSeats(o.db, r)
	if e != nil {
		return e
	}
	about := joined(o.siteName(r, str(r.Data, "site")), o.numberOf(r.Parent))
	title := text(about+" waits for your review: a new delivery day", about+" venter på vurderingen din: ny leveringsdag")
	switch r.Status {
	case "awaiting customer":
		title = text(about+": we propose a new delivery day. Accept or reject it.", about+": vi foreslår en ny leveringsdag. Godta eller avslå den.")
	case "accepted":
		return notifyPerson(o.db, o.command.ID, r, r.CreatedBy, text(about+": the customer accepted the new delivery day", about+": kunden godtok den nye leveringsdagen"))
	case "rejected":
		why := shortened(strings.TrimSpace(o.command.Fields["reason"]), 200)
		return notifyPerson(o.db, o.command.ID, r, r.CreatedBy, text(about+": the new delivery day was rejected: "+why, about+": den nye leveringsdagen ble avslått: "+why))
	}
	for _, s := range seats {
		if e = notifyPerson(o.db, o.command.ID, r, str(s, "actor"), title); e != nil {
			return e
		}
	}
	return nil
}

// numberOf is the number of a record, "" when it is gone.
func (o Operation) numberOf(id string) string {
	r, e := recordByID(o.db, o.actor.Org, id)
	if e != nil {
		return ""
	}
	return firstNonEmpty(r.numberIn(o.db), r.Title)
}

// openChange is the change of a line that is still to be decided, "" when there is none.
func (o Operation) openChange(order Record, line string) (string, error) {
	changes, e := recordsWhere(o.db, `org=? AND kind='order-changes' AND parent=? AND status IN ('commercial review','planning review','awaiting customer')`, order.Org, order.ID)
	for _, c := range changes {
		if str(c.Data, "line") == line {
			return c.Title, e
		}
	}
	return "", e
}

// lineDue is the day a line is to be delivered: the one the customer accepted when it holds for all that
// is left of the line, else the day first promised.
func lineDue(order Record, l Object) string {
	due := firstNonEmpty(str(l, "due"), str(order.Data, "due"))
	left := num(l, "quantity") - num(l, "delivered")
	if revised := str(l, "revisedDue"); revised != "" && left > 0 && num(l, "lateQuantity") >= left {
		return revised
	}
	return due
}

// lateUnits is how many units of a line the customer has accepted later than the rest, and the day.
func lateUnits(l Object) (int64, string) {
	late := min(num(l, "lateQuantity"), num(l, "quantity")-num(l, "delivered"))
	if str(l, "revisedDue") == "" || late <= 0 {
		return 0, ""
	}
	return late, str(l, "revisedDue")
}
