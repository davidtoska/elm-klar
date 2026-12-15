package main

import "testing"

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
	if got := h.count(`SELECT COUNT(*) FROM klar_audit WHERE action='user.preferences'`); got != 1 {
		t.Fatalf("%d audit rows, want 1", got)
	}
	if r := h.get("accountant", "/api/session"); r.str("preferences", "locale") != "nb" {
		t.Fatalf("a refused save changed them: %v", r.body["preferences"])
	}
}
