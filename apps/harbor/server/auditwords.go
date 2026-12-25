package main

import (
	"encoding/json"
	"strings"
)

// What changed, in words. The audit trail stores a record's own values: amounts in minor units, ids and
// whole objects. A reader gets the amounts in the record's currency, the names behind the ids and an
// approval as a sentence; the trail itself is never rewritten.

var amountKeys = []string{"amount", "total", "price", "cost", "paid", "net", "gross", "vatTotal", "shipping", "creditLimit", "comparisonTotal", "approvedTotal", "difference"}
var personKeys = []string{"owner", "requestedBy", "submittedBy", "approvedBy", "preparer", "returnedBy", "accountManager", "proposer", "commercialReviewer", "planningReviewer", "acceptedBy", "releasedBy"}
var recordKeys = []string{"product", "supplier", "customer", "warehouse", "order", "purchase", "invoice", "return", "credit", "quotation", "offer", "request", "batch", "replacedBy", "preferredSupplier", "priceList", "rfq", "previous", "supersededBy"}
var codeKeys = []string{"status", "exception", "financial", "disposition", "role", "severity", "lostReason", "reasonCode", "segment"}

// readableChanges rewrites {"changes":[{field,from,to}]} for a reader.
func readableChanges(db DB, org, record, detail string) string {
	var stored struct {
		Changes []Object `json:"changes"`
	}
	if json.Unmarshal([]byte(detail), &stored) != nil || len(stored.Changes) == 0 {
		return detail
	}
	currency := "NOK"
	if r, e := recordByID(db, org, record); e == nil {
		currency = firstNonEmpty(str(r.Data, "currency"), currency)
	}
	for _, c := range stored.Changes {
		field := str(c, "field")
		if at := strings.LastIndex(field, "."); at >= 0 {
			field = field[at+1:]
		}
		for _, side := range []string{"from", "to"} {
			if v, has := c[side]; has && v != nil {
				c[side] = readableValue(db, org, field, v, currency)
			}
		}
	}
	return encoded(Object{"changes": stored.Changes})
}

func readableValue(db DB, org, field string, v any, currency string) any {
	switch v := v.(type) {
	case bool:
		if v {
			return say("Yes", "Ja")
		}
		return say("No", "Nei")
	case float64:
		if contains(amountKeys, field) {
			return humanAmount(int64(v), currency)
		}
	case string:
		switch {
		case contains(personKeys, field):
			return memberName(db, org, v)
		case contains(codeKeys, field):
			return codeName(v)
		case contains(recordKeys, field):
			if r, e := recordByID(db, org, v); e == nil {
				number := r.numberIn(db)
				if number != "" && !strings.Contains(r.Title, number) {
					return number + " " + r.Title
				}
				return r.Title
			}
		}
	case map[string]any:
		if steps := objects(Object(v), "steps"); len(steps) > 0 {
			return approvalSentence(steps)
		}
	}
	return v
}

// approvalSentence says of every step who decided it, or whom it waits for.
func approvalSentence(steps []Object) string {
	said := []string{}
	for _, step := range steps {
		who := []string{}
		for _, d := range objects(step, "decisions") {
			who = append(who, str(d, "name"))
		}
		word := say("approved by ", "godkjent av ")
		switch {
		case str(step, "state") == "returned":
			word = say("returned by ", "returnert av ")
		case str(step, "state") == "rejected":
			word = say("refused by ", "avslått av ")
		case str(step, "state") != "approved":
			word = say("waits for ", "venter på ")
			who = nil
			for _, seat := range objects(step, "seats") {
				who = append(who, str(seat, "name"))
			}
		}
		said = append(said, policyName(str(step, "title"))+" – "+word+strings.Join(who, ", "))
	}
	return strings.Join(said, "; ")
}
