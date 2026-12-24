package main

import (
	"net/http"
	"sort"
	"strings"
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
	if inLanguage(p.Fields["warehouse"], "en") != "This field is required." || inLanguage(p.Fields["quantity"], "en") != "Enter a whole number." {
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

// Every action and every field of the catalogue has its words in both languages.
func TestCatalogueHasBothLanguages(t *testing.T) {
	both := func(where, text string) {
		t.Helper()
		if text != "" && !strings.HasPrefix(text, "[{") && text != "SKU" && text != "EAN-13" && (!strings.Contains(text, sayOpen) || strings.TrimSpace(inLanguage(text, "nb")) == "") {
			t.Errorf("%s has no Norwegian text: %q", where, text)
		}
	}
	for kind, actions := range everyAction() {
		for _, a := range actions {
			if a.Label == "" || a.LabelNb == "" || a.Description == "" || a.DescriptionNb == "" {
				t.Errorf("%s/%s lacks a text: build it with entry(id, text(en, nb), text(en, nb), ...)", kind, a.ID)
			}
			for _, f := range a.Fields {
				both(kind+"/"+a.ID+" field "+f.Key, f.Label)
				both(kind+"/"+a.ID+" hint of "+f.Key, f.Hint)
			}
		}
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
