package main

import (
	"encoding/json"
	"strings"
	"testing"
)

// One failing request per area, asked in English and in Bokmål: the sentence differs and the Bokmål
// one holds none of the English words the server's own messages are made of.
func TestNorwegianMessagesPerArea(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	cases := []struct {
		area, as, method, path string
		body                   any
	}{
		{"services", "engineer", "POST", "/api/services", map[string]any{}},
		{"alert rules", "engineer", "POST", "/api/alert-rules", map[string]any{}},
		{"silences", "engineer", "POST", "/api/silences", map[string]any{}},
		{"incidents", "engineer", "POST", "/api/incidents", map[string]any{}},
		{"incident missing", "engineer", "GET", "/api/incidents/999999", nil},
		{"schedules", "engineer", "GET", "/api/schedules/999999", nil},
		{"logs", "engineer", "GET", "/api/logs?q=nokey:1", nil},
		{"status", "admin", "POST", "/api/status-posts", map[string]any{}},
		{"postmortems", "engineer", "PATCH", "/api/action-items/1", map[string]any{"title": "", "version": 1}},
		{"forbidden", "viewer", "GET", "/api/logs", nil},
	}
	english := []string{" is required", "must be", "not found", "Not found", "You need", "Enter ", "Choose "}
	for _, c := range cases {
		var got [2]string
		for i, lang := range []string{"", "nb"} {
			key := "-"
			if c.method == "GET" {
				key = ""
			}
			w := x.do(req{as: c.as, method: c.method, path: c.path, body: c.body, key: key, lang: lang})
			if w.Code < 400 {
				t.Fatalf("%s: status %d", c.area, w.Code)
			}
			var p Problem
			_ = json.Unmarshal(w.Body.Bytes(), &p)
			all := p.Message
			for _, f := range p.Fields {
				all += " " + f
			}
			got[i] = all
		}
		if strings.TrimSpace(got[0]) == "" || got[0] == got[1] {
			t.Errorf("%s: %q and %q", c.area, got[0], got[1])
		}
		for _, w := range english {
			if strings.Contains(got[1], w) {
				t.Errorf("%s: English %q left in %q", c.area, w, got[1])
			}
		}
	}
}

// Timeline events the system wrote are stored in English and sent in the reader's language.
func TestEventTextNorwegian(t *testing.T) {
	cases := [][3]string{
		{"ack", "Aisha Rahman acknowledged the incident", "Aisha Rahman bekreftet hendelsen"},
		{"status", "Resolved", "Løst"},
		{"page", "Paged Ingrid Solberg by push", "Varslet Ingrid Solberg med push"},
		{"alert", "Search error rate is above its threshold", "Feilraten for Search er over terskelen"},
		{"recovered", "All 3 alerts have recovered", "Alle 3 varsler er friskmeldt"},
		{"severity", "Severity changed from sev2 to sev1", "Alvorlighet endret fra SEV2 til SEV1"},
		{"opened", "Opened from an alert", "Åpnet fra et varsel"},
		{"note", "Resolved", "Resolved"},
	}
	for _, c := range cases {
		if got := eventText(true, c[0], c[1]); got != c[2] {
			t.Errorf("%s %q: %q", c[0], c[1], got)
		}
		if got := eventText(false, c[0], c[1]); got != c[1] {
			t.Errorf("English changed: %q", got)
		}
	}
}
