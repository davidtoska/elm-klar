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
	"shipments":     {"due": say("Delivery date", "Leveringsdato")},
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
	out := []Fact{}
	for _, k := range keys {
		v := fmt.Sprint(r.Data[k])
		switch k {
		case "owner", "approvedBy", "proposer":
			v = memberName(s.store.db, r.Org, v)
		case "site":
			v = siteName(s.store.db, r.Org, r.Customer, v)
		case "resource":
			v = s.resourceName(r.Org, v)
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
	case "kind", "role":
		return codeName(value)
	}
	return strings.TrimSpace(value)
}
