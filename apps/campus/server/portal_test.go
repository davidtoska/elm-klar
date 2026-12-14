package main

import "testing"

func TestPortalChildren(t *testing.T) {
	a := newApp(t, true)
	r := a.get("/api/portal/children", a.kari())
	if r.status != 200 || len(r.items()) != 2 {
		t.Fatalf("Kari has two children: %d %s", r.status, r.body)
	}
	first := r.items()[0].(map[string]any)
	for _, k := range []string{"id", "number", "firstName", "yearLevel", "group"} {
		if _, ok := first[k]; !ok {
			t.Errorf("child lacks %s", k)
		}
	}
	omar := a.login("Omar Farah", roleGuardian, 2)
	if r = a.get("/api/portal/children", omar); len(r.items()) != 1 {
		t.Fatalf("Omar has one child: %s", r.body)
	}
	if got := a.get("/api/portal/children", a.admin()).status; got != 403 {
		t.Errorf("staff on the portal route: %d", got)
	}
	a.store.db.Exec(`UPDATE student_guardians SET portal_access=0 WHERE guardian_id=?`, a.one(`SELECT guardian_id FROM users WHERE email=?`, demoEmail("Omar Farah")))
	if r = a.get("/api/portal/children", omar); len(r.items()) != 0 {
		t.Errorf("without portal access: %s", r.body)
	}
}
