package main

import (
	"encoding/json"
	"strings"
	"testing"
)

type searchReply struct {
	Groups []struct {
		Kind  string
		Total int
		Items []struct{ Kind, ID, Number, Title, Status string }
	}
}

// A person finds what the lists would show them and nothing else.
func TestSearchScope(t *testing.T) {
	s, base := listServer(t)
	find := func(who, query string) searchReply {
		t.Helper()
		var r searchReply
		if status := getJSON(t, clientFor(t, base, who, "harbor"), base+"/api/v1/search?"+query, &r); status != 200 {
			t.Fatalf("%s %s: %d", who, query, status)
		}
		return r
	}
	kinds := func(r searchReply) string {
		out := []string{}
		for _, g := range r.Groups {
			out = append(out, g.Kind)
			if len(g.Items) == 0 || len(g.Items) > searchHits || g.Total < len(g.Items) {
				t.Errorf("%s: %d hits of %d", g.Kind, len(g.Items), g.Total)
			}
		}
		return strings.Join(out, " ")
	}
	if got := kinds(find("morgan", "q=beacon")); !strings.Contains(got, "customers") || !strings.Contains(got, "orders") {
		t.Errorf("Morgan finds %q for beacon", got)
	}
	// Riley (customer) finds no supplier, no purchase and only the records of Beacon.
	for _, q := range []string{"q=supplier", "q=PO-", "q=an", "q=ORD-"} {
		for _, g := range find("riley", q).Groups {
			if contains([]string{"suppliers", "purchases"}, g.Kind) {
				t.Errorf("Riley finds %s for %s", g.Kind, q)
			}
			for _, hit := range g.Items {
				var customer string
				if e := s.db.QueryRow(`SELECT customer FROM records WHERE id=?`, hit.ID).Scan(&customer); e != nil {
					t.Fatal(e)
				}
				if g.Kind != "products" && hit.ID != "harbor-customer-beacon" && customer != "harbor-customer-beacon" {
					t.Errorf("Riley finds %s %s of %s", g.Kind, hit.Title, customer)
				}
			}
		}
	}
	// A role without supply.read finds no supplier; an administrator no customer.
	if got := kinds(find("morgan", "q=supplier")); strings.Contains(got, "suppliers") {
		t.Errorf("Morgan finds suppliers: %q", got)
	}
	if got := kinds(find("drew", "q=beacon")); got != "" {
		t.Errorf("Drew finds %q", got)
	}
	// An exact number is the first hit; one character is not a search; a wildcard is a character.
	var number string
	if e := s.db.QueryRow(`SELECT number FROM records WHERE org='harbor' AND kind='orders' AND number!='' ORDER BY id LIMIT 1`).Scan(&number); e != nil {
		t.Fatal(e)
	}
	for _, g := range find("morgan", "q="+strings.ToLower(number)).Groups {
		if g.Kind == "orders" && g.Items[0].Number != number {
			t.Errorf("%s is not the first hit: %s", number, g.Items[0].Number)
		}
	}
	if got := kinds(find("morgan", "q=b")); got != "" {
		t.Errorf("one character finds %q", got)
	}
	if got := kinds(find("morgan", "q=%25%25")); got != "" {
		t.Errorf("two wildcards find %q", got)
	}
	// One record by its id, only when the person may read it.
	if got := find("morgan", "kind=customers&id=harbor-customer-beacon"); len(got.Groups) != 1 || got.Groups[0].Items[0].Title == "" {
		t.Errorf("the customer by id: %+v", got)
	}
	if got := find("drew", "kind=customers&id=harbor-customer-beacon"); len(got.Groups) != 0 {
		t.Errorf("Drew reads the customer by id")
	}
}

func TestSavedViewsPerUserAndShared(t *testing.T) {
	_, base := listServer(t)
	type reply struct {
		Shared  []struct{ Key, EN, NB string }
		Views   []struct{ Name string }
		Default string
	}
	morgan, noor := clientFor(t, base, "morgan", "harbor"), clientFor(t, base, "noor", "harbor")
	url := base + "/api/v1/views/orders"
	var r reply
	if status := getJSON(t, morgan, url, &r); status != 200 || len(r.Shared) != 3 || len(r.Views) != 0 || r.Shared[0].NB == "" {
		t.Fatalf("%d %+v", status, r)
	}
	view := func(name string) json.RawMessage { return json.RawMessage(`{"name":` + encoded(name) + `}`) }
	put := func(who string, body any, want int) {
		t.Helper()
		response := httpCall(t, clientFor(t, base, who, "harbor"), "PUT", url, body)
		if text := bodyText(t, response); response.StatusCode != want {
			t.Fatalf("%s: %d, want %d: %s", who, response.StatusCode, want, text)
		}
	}
	put("morgan", storedViews{Views: []json.RawMessage{view("Mine"), view("Fjord")}, Default: "Late orders"}, 200)
	r = reply{}
	if getJSON(t, morgan, url, &r); len(r.Views) != 2 || r.Views[1].Name != "Fjord" || r.Default != "Late orders" || len(r.Shared) != 3 {
		t.Fatalf("Morgan's views: %+v", r)
	}
	r = reply{}
	if getJSON(t, noor, url, &r); len(r.Views) != 0 || r.Default != "" || len(r.Shared) != 3 {
		t.Fatalf("Noor sees Morgan's views: %+v", r)
	}
	put("morgan", storedViews{Views: []json.RawMessage{view("A"), view("a")}}, 422)
	put("morgan", storedViews{Views: []json.RawMessage{view(" ")}}, 422)
	put("morgan", storedViews{Views: []json.RawMessage{view(strings.Repeat("x", 81))}}, 422)
	// Who may read which list: the views follow the list.
	for who, lists := range map[string]map[string]int{
		"morgan": {"quotations": 200, "invoices": 200, "stock-levels": 200, "customers": 404},
		"sam":    {"orders": 200, "invoices": 403, "stock-levels": 200},
		"drew":   {"orders": 403, "invoices": 403, "stock-levels": 403},
		"casey":  {"orders": 403, "stock-levels": 403},
	} {
		client := clientFor(t, base, who, "harbor")
		for list, want := range lists {
			if got := getJSON(t, client, base+"/api/v1/views/"+list, nil); got != want {
				t.Errorf("%s %s: %d, want %d", who, list, got, want)
			}
		}
	}
	put("drew", storedViews{}, 403)
	// Every seeded view narrows its list: its parameters are filters the list knows.
	for list, shared := range seededViews {
		var whole, part struct{ Total int }
		getJSON(t, clientFor(t, base, "priya", "harbor"), base+"/api/v1/"+list, &whole)
		for _, v := range shared {
			query := ""
			for name, value := range v.Params {
				query += "&" + name + "=" + value
			}
			part.Total = -1
			// "late" is the client's word for the switch late=true.
			query = strings.Replace(query, "quick=late", "late=true", 1)
			if status := getJSON(t, clientFor(t, base, "priya", "harbor"), base+"/api/v1/"+list+"?"+query[1:], &part); status != 200 || part.Total < 0 || part.Total >= whole.Total {
				t.Errorf("%s %s: status %d, %d of %d", list, v.Key, status, part.Total, whole.Total)
			}
		}
	}
}
