package main

import (
	"net/http"
	"sort"
	"testing"
)

// everyAction is the whole catalogue: each kind's actions and its create action.
func everyAction() map[string][]Action {
	all := map[string][]Action{}
	for _, kind := range resourceKinds {
		all[kind] = append(all[kind], actionCatalog(kind)...)
		if create, ok := createAction(kind); ok {
			all[kind] = append(all[kind], create)
		}
	}
	return all
}

func TestEveryFieldHasADeclaredType(t *testing.T) {
	count := 0
	for kind, actions := range everyAction() {
		for _, a := range actions {
			for _, f := range a.Fields {
				count++
				if !contains(fieldTypes, f.Type) {
					t.Errorf("%s/%s field %q has type %q, want one of %v", kind, a.ID, f.Key, f.Type, fieldTypes)
				}
				if f.Type == "lookup" && f.LookupKind == "" {
					t.Errorf("%s/%s field %q is a lookup without a kind", kind, a.ID, f.Key)
				}
				if f.Type != "lookup" && f.LookupKind != "" {
					t.Errorf("%s/%s field %q has a lookup kind but type %q", kind, a.ID, f.Key, f.Type)
				}
			}
		}
	}
	if count < 150 {
		t.Fatalf("checked %d fields; the catalogue has more", count)
	}
	// The purchase receive dialog: a quantity, a warehouse lookup and the reason.
	for _, a := range actionCatalog("purchases") {
		if a.ID != "receive" {
			continue
		}
		got := map[string]string{}
		for _, f := range a.Fields {
			got[f.Key] = f.Type
		}
		if got["quantity"] != "quantity" || got["damaged"] != "quantity" || got["warehouse"] != "lookup" || got["reason"] != "multiline" {
			t.Fatalf("receive fields typed %v", got)
		}
	}
}

func TestAllProblemsReportedAtOnce(t *testing.T) {
	declared := []Field{
		field("quantity", "Quantity", "").is("quantity"),
		field("warehouse", "Warehouse", "").lookup("warehouses"),
		optional("price", "Price", "").money("NOK"),
		optional("due", "Due", "").is("date"),
		optional("start", "Start", "").is("dateTime"),
		field("reason", "Reason", "").is("multiline"),
	}
	e := checkFields(declared, map[string]string{"quantity": "twelve", "price": "12.50", "due": "17.12.2026", "start": "2026-12-17T09:00", "reason": "ok"})
	p, ok := e.(*Problem)
	if !ok || p.Status != 422 {
		t.Fatalf("want a 422 problem, got %v", e)
	}
	keys := []string{}
	for k := range p.Fields {
		keys = append(keys, k)
	}
	sort.Strings(keys)
	want := []string{"due", "price", "quantity", "start", "warehouse"}
	if len(keys) != len(want) {
		t.Fatalf("problems on %v, want %v", keys, want)
	}
	for i := range want {
		if keys[i] != want[i] {
			t.Fatalf("problems on %v, want %v", keys, want)
		}
	}
	if p.Fields["warehouse"] != "This field is required." || p.Fields["quantity"] != "Enter a whole number." {
		t.Fatalf("messages %v", p.Fields)
	}
	if e := checkFields(declared, map[string]string{"quantity": "12", "warehouse": "w", "price": "1250", "due": "2026-12-17", "start": "2026-12-17T09:00:00+01:00", "reason": "ok"}); e != nil {
		t.Fatalf("valid wire values refused: %v", e)
	}

	// Through the command engine: a purchase receive with two bad fields answers both.
	s, _ := testStore(t)
	purchase := placedPurchase(t, s, approvedOrder(t, s))
	_, e = s.execute(actor("sam"), "purchases", purchase.ID, Command{ID: "test-two-bad-fields", Action: "receive", Revision: purchase.Revision, Fields: fields("quantity", "many", "warehouse", "", "reason", "dock 2")})
	p, ok = e.(*Problem)
	if !ok || p.Status != 422 || p.Fields["quantity"] == "" || p.Fields["warehouse"] == "" {
		t.Fatalf("want problems on quantity and warehouse, got %#v", e)
	}
}

func TestNewCatalogueEntriesHaveBothLanguages(t *testing.T) {
	translated := 0
	for kind, actions := range everyAction() {
		for _, a := range actions {
			if a.LabelNb == "" && a.DescriptionNb == "" {
				if !legacyEntries[kind+"/"+a.ID] {
					t.Errorf("%s/%s is new since H11 and has no Norwegian text: build it with entry(id, text(en, nb), ...)", kind, a.ID)
				}
				continue
			}
			translated++
			if a.LabelNb == "" || a.DescriptionNb == "" {
				t.Errorf("%s/%s has only part of its Norwegian text", kind, a.ID)
			}
		}
	}
	if translated == 0 {
		t.Fatal("no catalogue entry has both languages")
	}
	receive := Action{}
	for _, a := range actionCatalog("purchases") {
		if a.ID == "receive" {
			receive = a
		}
	}
	r, _ := http.NewRequest("GET", "/", nil)
	r.Header.Set("Accept-Language", "nb-NO,nb;q=0.9")
	if got := receive.inLanguage(language(r)).Label; got != "Motta varer" {
		t.Fatalf("Norwegian label %q", got)
	}
	if got := receive.inLanguage(language(nil)).Label; got != "Receive goods" {
		t.Fatalf("English label %q", got)
	}
}
