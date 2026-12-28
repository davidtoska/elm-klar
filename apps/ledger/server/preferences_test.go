package main

import (
	"strings"
	"testing"
)

// S6: preferences are stored per user (COMMON 1.14), come back in GET /api/session and in a
// new sign-in, accept only the nine tokens, and belong to one user only.
func TestPreferencesPerUser(t *testing.T) {
	h := newHarness(t, 25)
	if r := h.get("accountant", "/api/session"); r.status != 200 || r.body["preferences"] != nil {
		t.Fatalf("no preferences yet: %d %v", r.status, r.body["preferences"])
	}
	saved := map[string]any{"locale": "nb", "mode": "dark", "density": "compact"}
	if r := h.send("accountant", "PUT", "/api/preferences", saved); r.status != 200 || r.str("locale") != "nb" {
		t.Fatalf("save: %d %v", r.status, r.body)
	}
	r := h.get("accountant", "/api/session")
	if r.str("preferences", "locale") != "nb" || r.str("preferences", "mode") != "dark" || r.str("preferences", "density") != "compact" {
		t.Fatalf("session: %v", r.body["preferences"])
	}
	// A new sign-in answers with them too.
	anna := demoUsers[0]
	if r := h.login(anna.Email, anna.Password); r.str("preferences", "mode") != "dark" {
		t.Fatalf("sign-in: %v", r.body["preferences"])
	}
	// Another user's are their own.
	if r := h.get("controller", "/api/session"); r.body["preferences"] != nil {
		t.Fatalf("controller sees %v", r.body["preferences"])
	}
	// A part of them is laid over the rest.
	if r := h.send("accountant", "PUT", "/api/preferences", map[string]any{"mode": "dark"}); r.status != 200 || r.str("locale") != "nb" || r.str("density") != "compact" {
		t.Fatalf("a part: %d %v", r.status, r.body)
	}
	// Only the nine tokens; an unknown key is a 400, a wrong value a 422 naming the field.
	for field, value := range map[string]string{"locale": "de", "mode": "dim", "density": "tiny"} {
		r := h.send("accountant", "PUT", "/api/preferences", map[string]any{field: value})
		if r.status != 422 || r.field(field) == "" {
			t.Fatalf("%s=%s: %d %v", field, value, r.status, r.body)
		}
	}
	if r := h.send("accountant", "PUT", "/api/preferences", map[string]any{"theme": "x"}); r.status != 400 {
		t.Fatalf("unknown key: %d %v", r.status, r.body)
	}
	if got := h.count(`SELECT COUNT(*) FROM klar_audit WHERE action='preferences.update' AND entity='preferences'`); got != 1 {
		t.Fatalf("%d audit rows, want 1", got)
	}
	if r := h.get("accountant", "/api/session"); r.str("preferences", "locale") != "nb" {
		t.Fatalf("a refused save changed them: %v", r.body["preferences"])
	}
}

// ledger-f3-4: the log says what was chosen in words, also for a row that holds the JSON written before.
func TestThePreferencesInTheLogAreWords(t *testing.T) {
	h := newHarness(t, 10)
	if r := h.send("accountant", "PUT", "/api/preferences", map[string]any{"locale": "nb", "mode": "dark", "density": "normal"}); r.status != 200 {
		t.Fatalf("save: %d %v", r.status, r.body)
	}
	const want = "Language: Norwegian, Appearance: Dark, Density: Normal"
	newest := func(action string) string {
		t.Helper()
		rows := h.get("auditor", "/api/audit?action="+action).items()
		if len(rows) != 1 {
			t.Fatalf("%d rows, want 1", len(rows))
		}
		return rows[0]["detail"].(string)
	}
	if got := newest("preferences.update"); got != want {
		t.Fatalf("detail %q, want %q", got, want)
	}
	if csv := h.call(h.as("auditor"), "GET", "/api/audit/export.csv?action=preferences.update&entity=preferences", nil, ""); !strings.Contains(csv.raw, want) {
		t.Fatalf("the CSV file: %s", csv.raw)
	}
	// Before klar-go kept them the action had another name; the first of those rows hold JSON.
	if _, err := h.store.db.Exec(`UPDATE klar_audit SET action='user.preferences',entity='user',detail='{}',summary=? WHERE action='preferences.update'`, want); err != nil {
		t.Fatal(err)
	}
	if got := newest("user.preferences"); got != want {
		t.Fatalf("a row with words: %q, want %q", got, want)
	}
	if _, err := h.store.db.Exec(`UPDATE klar_audit SET summary=? WHERE action='user.preferences'`, `{"locale":"nb","mode":"dark","density":"normal"}`); err != nil {
		t.Fatal(err)
	}
	if got := newest("user.preferences"); got != want {
		t.Fatalf("an old row: %q, want %q", got, want)
	}
	if csv := h.call(h.as("auditor"), "GET", "/api/audit/export.csv?action=user.preferences", nil, ""); !strings.Contains(csv.raw, want) {
		t.Fatalf("the CSV file: %s", csv.raw)
	}
}

// ledger-f1-3: a read has no language but the browser's, so the chosen one answers for it.
func TestARefusedReadIsInTheChosenLanguage(t *testing.T) {
	h := newHarness(t, 10)
	const path = "/api/reports/profit-loss?from=2026-11-01&to=2026-11-15&compare=budget"
	ask := func(header, want string) {
		t.Helper()
		if r := h.sendLang("controller", header, "GET", path, nil); r.status != 422 || !strings.Contains(r.field("compare"), want) {
			t.Fatalf("%s: %d %v", header, r.status, r.body)
		}
	}
	ask("en-GB,en", "whole months")
	ask("nb-NO,nb", "hele måneder")
	for locale, want := range map[string]string{"nb": "hele måneder", "en": "whole months"} {
		if r := h.send("controller", "PUT", "/api/preferences", map[string]any{"locale": locale}); r.status != 200 {
			t.Fatalf("store %s: %d %v", locale, r.status, r.body)
		}
		ask("en-GB,en", want)
		ask("nb-NO,nb", want)
	}
}
