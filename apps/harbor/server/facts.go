package main

import (
	"fmt"
	"sort"
	"strings"
)

// The facts of a record's page: which keys of its document are shown, under which name, and with ids
// turned into the names people know.

var factLabels = map[string]string{"due": say("Original delivery date", "Opprinnelig leveringsdato"), "revisedDue": say("Revised delivery date", "Ny leveringsdato"), "currency": say("Currency", "Valuta"), "financial": say("Settlement", "Oppgjør"), "exception": say("Exception", "Unntak"), "quantity": say("Quantity", "Antall"), "received": say("Received", "Mottatt"), "damaged": say("Damaged", "Skadet"), "unallocated": say("Unallocated at last allocation", "Ikke reservert ved siste reservasjon"), "owner": say("Responsible", "Ansvarlig"), "provider": say("Provider", "Tjeneste"), "policy": say("Automation policy", "Regler for automatikk"), "field": say("Proposed field", "Foreslått felt"), "before": say("Before", "Før"), "after": say("After", "Etter"), "evidenceRevision": say("Evidence revision", "Dokumentasjonens revisjon"), "definitionRevision": say("Definition revision", "Definisjonens revisjon"), "index": say("Completed steps", "Fullførte trinn"), "disposition": say("Disposition", "Avgjørelse"), "reference": say("Invoice reference", "Fakturareferanse"), "configuration": say("Configuration version", "Versjon av oppsettet"), "format": say("Numeric format", "Tallformat"), "count": say("Rows", "Rader"), "start": say("Start", "Start"), "end": say("End", "Slutt"), "zone": say("Appointment time zone", "Tidssone for avtalen"), "resource": say("Installation team", "Monteringslag"), "visibility": say("Visibility", "Synlighet"), "approvedBy": say("Approved by", "Godkjent av"), "role": say("Role", "Rolle"), "email": say("Email", "E-post"), "quotationRevision": say("Accepted offer revision", "Akseptert tilbudsrevisjon")}

// kindLabels are the names a key has on one kind of record only.
var kindLabels = map[string]map[string]string{
	"order-changes": {"before": say("Promised delivery date", "Avtalt leveringsdato"), "due": say("New delivery date", "Ny leveringsdato"), "site": say("Site", "Sted"), "reason": say("Reason for the change", "Begrunnelse for endringen"), "proposer": say("Proposed by", "Foreslått av"), "decision": say("Reason for the rejection", "Begrunnelse for avslaget")},
	"credits":       {"reason": say("Reason", "Begrunnelse"), "owner": say("Prepared by", "Laget av"), "issued": say("Issued", "Utstedt")},
	"work-items":    {"due": say("Due date", "Frist")},
	"invoices":      {"due": say("Due date", "Forfallsdato")},
	"rfqs":          {"due": say("Needed by", "Trengs innen")},
	"offers":        {"due": say("Delivery date", "Leveringsdato")},
	"requests":      {"due": say("Wanted delivery date", "Ønsket leveringsdato")},
	"outbox":        {"purchase": say("Purchase", "Innkjøp"), "attempts": say("Attempts to send", "Forsøk på å sende"), "acknowledgedAt": say("Received by the supplier", "Mottatt hos leverandøren"), "reason": say("Reason", "Begrunnelse")},
	"shipments":     {"due": say("Delivery date", "Leveringsdato")},
	"transfers": {"product": say("Product", "Produkt"), "source": say("From", "Fra"), "warehouse": say("To", "Til"), "shipped": say("Sent", "Sendt"),
		"expected": say("Expected", "Ventes"), "reason": say("Reason", "Begrunnelse")},
}

// visibilityNames say who may read a document.
var visibilityNames = map[string]string{"internal": say("Internal", "Intern"), "customer": say("Shared with the customer", "Delt med kunden"), "supplier": say("Shared with the supplier", "Delt med leverandøren")}

// factOrder is what a page tells and in which order, for the kinds where the alphabet of the keys says nothing.
var factOrder = map[string][]string{
	"transfers": {"product", "quantity", "source", "warehouse", "shipped", "expected", "received", "reason"}, // the way the goods go
	"outbox":    {"purchase", "quantity", "reason", "attempts", "acknowledgedAt"},
}

func (s *Server) dataFacts(r Record) []Fact {
	labels := map[string]string{}
	for k, name := range factLabels {
		labels[k] = name
	}
	for k, name := range kindLabels[r.Kind] {
		labels[k] = name
	}
	if r.Kind == "order-changes" {
		delete(labels, "owner") // the same person as the proposer
	}
	keys := []string{}
	for k := range labels {
		if v, ok := r.Data[k]; ok && fmt.Sprint(v) != "" {
			keys = append(keys, k)
		}
	}
	sort.Strings(keys)
	if ordered, own := factOrder[r.Kind]; own {
		keys = ordered
	}
	out := []Fact{}
	for _, k := range keys {
		if r.Data[k] == nil || fmt.Sprint(r.Data[k]) == "" || r.Kind == "outbox" && fmt.Sprint(r.Data[k]) == "0" {
			continue
		}
		v := fmt.Sprint(r.Data[k])
		switch k {
		case "owner", "approvedBy", "proposer":
			v = memberName(s.store.db, r.Org, v)
		case "product", "source", "warehouse", "purchase":
			v = titleOf(s.store.db, r.Org, v, v)
		case "site":
			v = siteName(s.store.db, r.Org, r.Customer, v)
		case "resource":
			v = s.resourceName(r.Org, v)
		case "field":
			v = firstNonEmpty(proposedFields[v], v)
		case "visibility":
			v = firstNonEmpty(visibilityNames[v], v)
		default:
			v = codeName(v)
		}
		out = append(out, Fact{labels[k], v})
	}
	return out
}

func (s *Server) resourceName(org, id string) string {
	resources, e := resourcesOf(s.store.db, org)
	if e == nil {
		for _, x := range resources {
			if x.ID == id {
				return x.Name
			}
		}
	}
	return id
}

// cellNames turns the ids of a section's cells into numbers and names.
func (s *Server) cellName(r Record, key, value string) string {
	switch key {
	case "batch":
		return batchNumber(s.store.db, r.Org, value)
	case "actor":
		return memberName(s.store.db, r.Org, value)
	case "role":
		return codeName(value)
	case "kind":
		return firstNonEmpty(stepKinds[value], value)
	case "action":
		return firstNonEmpty(stepActions[value], value)
	case "label":
		return stepLabel(value)
	}
	return strings.TrimSpace(value)
}
