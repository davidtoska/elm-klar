package main

import (
	"encoding/json"
	"net/http"
	"net/http/httptest"
	"strings"
	"testing"
)

// The reads no other test asks for over HTTP: what a role that may gets, and that a role that may
// not is refused with 403. The rules behind them have their own tests.
func TestReadRoutesByRoleOverHTTP(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	var shipment, delivery, day string
	if e := s.db.QueryRow(`SELECT id, CASE WHEN COALESCE(json_extract(data,'$.delivery'),'')='' THEN id ELSE json_extract(data,'$.delivery') END, date FROM records WHERE org='harbor' AND kind='shipments' AND status IN ('planned','picking') ORDER BY date LIMIT 1`).Scan(&shipment, &delivery, &day); e != nil {
		t.Fatal(e)
	}
	command(t, s, "morgan", record(t, s, "harbor-customer-beacon"), "edit-site", fields("site", "site-12", "contact", "Ada", "access", "Weekdays 09:00-16:00"))
	clients := map[string]*http.Client{}
	as := func(who string) *http.Client {
		if clients[who] == nil {
			clients[who] = clientFor(t, server.URL, who, "harbor")
		}
		return clients[who]
	}
	for _, c := range []struct {
		path, allowed, refused string
		holds                  string // a text the answer must have
	}{
		{"availability?product=harbor-product-dock&warehouse=harbor-warehouse-0&quantity=1&date=" + day, "morgan", "drew", `"inStock"`},
		{"replenishment", "lin", "morgan", `"items"`},
		{"shipments/board?date=" + day, "taylor", "drew", delivery},
		{"shipments/pick?date=" + day, "taylor", "drew", `"items"`},
		{"deliveries/" + delivery, "taylor", "drew", delivery},
		{"exports?kind=orders", "morgan", "riley", "ORD-"},
		{"workspace", "morgan", "", `"counts"`},
		{"preferences", "morgan", "", "{"},
		{"drafts?kind=customers&record=harbor-customer-beacon&action=edit-site", "morgan", "", ""},
		{"customers/harbor-customer-beacon/revisions", "morgan", "drew", "["},
		{"customers/harbor-customer-beacon/revisions/2", "morgan", "drew", "Beacon Offices"},
	} {
		url := func(who string) string { return server.URL + "/api/v1/scope/harbor/" + who + "/" + c.path }
		answer := httpCall(t, as(c.allowed), "GET", url(c.allowed), nil)
		if text := bodyText(t, answer); answer.StatusCode != 200 || !strings.Contains(text, c.holds) {
			t.Errorf("%s as %s: %d %.200s", c.path, c.allowed, answer.StatusCode, text)
		}
		if c.refused != "" {
			answer = httpCall(t, as(c.refused), "GET", url(c.refused), nil)
			if text := bodyText(t, answer); answer.StatusCode != 403 {
				t.Errorf("%s as %s: %d %.200s, want 403", c.path, c.refused, answer.StatusCode, text)
			}
		}
		if answer = httpCall(t, http.DefaultClient, "GET", url(c.allowed), nil); answer.StatusCode != 401 {
			t.Errorf("%s signed out: %d, want 401", c.path, answer.StatusCode)
		}
		answer.Body.Close()
	}
}

// klar-go's own sign-in route and the contract are open to everybody.
func TestOpenRoutes(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	answer := httpCall(t, http.DefaultClient, "GET", server.URL+"/api/v1/contract", nil)
	var body map[string]any
	if e := json.Unmarshal([]byte(bodyText(t, answer)), &body); e != nil || answer.StatusCode != 200 || len(body) == 0 {
		t.Errorf("the contract: %d %v", answer.StatusCode, e)
	}
	if answer = httpCall(t, http.DefaultClient, "GET", server.URL+"/api/session", nil); answer.StatusCode != 401 {
		t.Errorf("GET /api/session signed out: %d", answer.StatusCode)
	}
	answer.Body.Close()
	// Harbor signs in at /api/v1/session, with an organisation; the package's route finds nobody.
	answer = httpCall(t, http.DefaultClient, "POST", server.URL+"/api/session", Object{"email": "morgan@harborsupply.example", "password": "harbor-sales-1"})
	if text := bodyText(t, answer); answer.StatusCode != 401 || len(answer.Cookies()) != 0 {
		t.Errorf("POST /api/session: %d %.200s, cookies %v", answer.StatusCode, text, answer.Cookies())
	}
}

// Without --public the binary serves the client it carries: the page (also for an address of the
// client), its scripts and its style sheet, and nothing else of the folder.
func TestEmbeddedClientIsServed(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "", true))
	defer server.Close()
	for path, want := range map[string]int{"/": 200, "/orders/harbor-order-1": 200, "/boot.js": 200, "/print.css": 200, "/embed.go": 404, "/missing.js": 404, "/..%2fgo.mod": 404} {
		response, e := http.Get(server.URL + path)
		if e != nil {
			t.Fatal(e)
		}
		text := bodyText(t, response)
		if response.StatusCode != want {
			t.Errorf("%s: %d, want %d", path, response.StatusCode, want)
		}
		if strings.Contains(text, "module klar-harbor") || strings.Contains(text, "package public") {
			t.Errorf("%s gives a source file", path)
		}
	}
}

// A body over the limit is refused before it is read into a command.
func TestLargeBodyIsRefused(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "../public", true))
	defer server.Close()
	morgan := clientFor(t, server.URL, "morgan", "harbor")
	answer := httpCall(t, morgan, "POST", server.URL+"/api/v1/scope/harbor/morgan/customers/harbor-customer-beacon/commands",
		Command{ID: newID("test"), Action: "edit-site", Revision: 1, Fields: fields("site", "site-12", "contact", strings.Repeat("a", 2<<20), "access", "09-16")})
	if text := bodyText(t, answer); answer.StatusCode != 413 {
		t.Errorf("a body of 2 MB: %d %.200s, want 413", answer.StatusCode, text)
	}
}
