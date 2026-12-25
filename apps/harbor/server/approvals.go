package main

import "strings"

// What an approval leaves behind for the people it concerns: the step that sent the document back and
// why, who approved a decided one, and the names of the steps in the reader's language.

// sendBack notes on the current step who returned (or, with "rejected", refused) the document and why. The steps stay on the record until
// it is sent for approval again, so the page can say what happened.
func (o Operation) sendBack(r *Record, outcome string) {
	reason := strings.TrimSpace(o.command.Fields["reason"])
	r.Data["reviewReason"], r.Data["returnedBy"], r.Data["returnedAt"] = reason, o.actor.ID, now()
	steps := objects(objectOf(r.Data, "approval"), "steps")
	i := currentStep(steps)
	if i < 0 {
		delete(r.Data, "approval")
		return
	}
	step := steps[i]
	seats := objects(step, "seats")
	known := false
	for _, s := range seats {
		known = known || str(s, "actor") == o.actor.ID
	}
	if !known {
		step["seats"] = append(seats, Object{"actor": o.actor.ID, "name": o.actor.Name})
	}
	step["decisions"] = append(objects(step, "decisions"), Object{"actor": o.actor.ID, "name": o.actor.Name, "at": now(), "reason": reason, "outcome": outcome})
	step["state"] = outcome
	r.Data["approval"] = Object{"steps": steps}
}

// stoppedBy is "returned" or "rejected" when the stored steps ended with that, else empty.
func stoppedBy(steps []Object) string {
	for _, s := range steps {
		if state := str(s, "state"); state == "returned" || state == "rejected" {
			return state
		}
	}
	return ""
}

// clearReturn takes the note away when the document goes on.
func clearReturn(r *Record) {
	for _, k := range []string{"reviewReason", "returnedBy", "returnedAt"} {
		delete(r.Data, k)
	}
}

// returnedView is why a document came back, nil when it did not or has moved on since.
func returnedView(db DB, r Record) any {
	if !contains([]string{"draft", "rejected"}, r.Status) || str(r.Data, "reviewReason") == "" {
		return nil
	}
	by := ""
	if id := str(r.Data, "returnedBy"); id != "" {
		by = memberName(db, r.Org, id)
	}
	return Object{"reason": str(r.Data, "reviewReason"), "by": by, "at": str(r.Data, "returnedAt")}
}

// undecided are the states in which a document's approval is still ahead of it or under way.
var undecided = []string{"draft", "rejected", "in review", "awaiting approval"}

// notifyOf is a notice about a record that carries the reason a person gave.
func (o Operation) notifyOf(r Record, en, nb string) error {
	number := firstNonEmpty(r.numberIn(o.db), r.Title)
	why := ""
	if reason := strings.TrimSpace(o.command.Fields["reason"]); reason != "" {
		why = ": " + shortened(reason, 200)
	}
	return notifyOwner(o.db, o.command.ID, r, text(number+" "+en+why, number+" "+nb+why))
}

// tellPreparer tells the owner of an offer what its customer said to it; one who wrote it down for the
// customer knows already.
func (o Operation) tellPreparer(r Record, en, nb, why string) error {
	owner := ownerOf(o.db, r)
	if owner == o.actor.ID {
		return nil
	}
	number := firstNonEmpty(r.numberIn(o.db), r.Title)
	why = ": " + shortened(why, 200)
	return notifyPerson(o.db, o.command.ID, r, owner, text(number+" "+en+inLanguage(why, "en"), number+" "+nb+inLanguage(why, "nb")))
}

// tellCustomer tells the customer's contacts that an invoice for an order has come.
func (o Operation) tellCustomer(invoice, order Record) error {
	contacts, e := membersWith(o.db, order.Org, []string{"customer"}, order.Customer, "")
	if e != nil {
		return e
	}
	number, about := invoice.numberIn(o.db), order.numberIn(o.db)
	gross := humanAmount(invoiceGross(invoice), str(invoice.Data, "currency"))
	for _, c := range contacts {
		if e = notifyPerson(o.db, o.command.ID, invoice, str(c, "actor"), text("Invoice "+number+" for "+about+": "+inLanguage(gross, "en"), "Faktura "+number+" for "+about+": "+inLanguage(gross, "nb"))); e != nil {
			return e
		}
	}
	return nil
}

func shortened(s string, most int) string {
	if letters := []rune(s); len(letters) > most {
		return strings.TrimSpace(string(letters[:most])) + "…"
	}
	return s
}

// The seeded policies have an English name in the database; the reader gets it in the own language.
var policyNames = []Text{
	text("Every quotation: commercial review", "Alle tilbud: kommersiell kontroll"),
	text("Discount over 15 %, margin under 12 % or total over NOK 500 000: manager", "Rabatt over 15 %, margin under 12 % eller sum over 500 000 kr: leder"),
	text("Every purchase: manager", "Alle innkjøp: leder"),
	text("Purchase total over NOK 250 000: finance", "Innkjøp over 250 000 kr: økonomi"),
	text("Credit over NOK 25 000: manager", "Kreditt over 25 000 kr: leder"),
	text("Price down more than 10 % or margin under 7.5 %: commercial", "Pris ned mer enn 10 % eller margin under 7,5 %: kommersiell"),
}

func policyName(title string) string {
	for _, n := range policyNames {
		if n.En == title {
			return say(n.En, n.Nb)
		}
	}
	return title
}

// storedPolicyName is the name to keep when the editor sends a seeded one back in Norwegian.
func storedPolicyName(title string) string {
	for _, n := range policyNames {
		if n.Nb == title {
			return n.En
		}
	}
	return title
}
