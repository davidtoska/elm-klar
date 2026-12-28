package main

import (
	"fmt"
	"net/url"
	"strings"
	"testing"
)

func (a *app) createUserAs(token, email, role string) reply {
	return a.send(token, "POST", "/api/users", map[string]any{"name": "New Person", "email": email, "role": role, "title": "Tester"})
}

func TestLastAdminCannotBeDemoted(t *testing.T) {
	a := newApp(t, 100)
	ada := a.admin()
	var adaID int64
	if err := a.store.db.QueryRow(`SELECT id FROM users WHERE email='ada@northwind.test'`).Scan(&adaID); err != nil {
		t.Fatal(err)
	}
	// Ada is the only administrator: she cannot demote or deactivate herself.
	r := a.send(ada, "PUT", fmt.Sprintf("/api/users/%d", adaID), map[string]any{"role": "member"})
	expect(t, r, 409)
	if r.obj(t)["code"] != "lastAdmin" {
		t.Fatalf("code: %s", r.Raw)
	}
	expect(t, a.send(ada, "PUT", fmt.Sprintf("/api/users/%d", adaID), map[string]any{"active": false}), 409)
	// With a second administrator she still cannot change herself, but she can demote him.
	r = a.createUserAs(ada, "bob@northwind.test", "admin")
	expect(t, r, 201)
	bob := int64(r.obj(t)["id"].(float64))
	r = a.send(ada, "PUT", fmt.Sprintf("/api/users/%d", adaID), map[string]any{"role": "lead"})
	expect(t, r, 409)
	if r.obj(t)["code"] != "self" {
		t.Fatalf("code: %s", r.Raw)
	}
	expect(t, a.send(ada, "PUT", fmt.Sprintf("/api/users/%d", bob), map[string]any{"role": "lead"}), 200)
	if a.count(`SELECT count(*) FROM users WHERE role='admin' AND active=1`) != 1 {
		t.Fatal("the workspace has no single administrator left")
	}
	// A duplicate email is a field error; a viewer may not create people.
	r = a.createUserAs(ada, "bob@northwind.test", "member")
	expect(t, r, 422)
	expect(t, a.createUserAs(a.viewer(), "x@northwind.test", "member"), 403)
}

func TestDeactivateOffersUnassign(t *testing.T) {
	a := newApp(t, 100)
	ada := a.admin()
	var mia int64
	if err := a.store.db.QueryRow(`SELECT id FROM users WHERE email='mia@northwind.test'`).Scan(&mia); err != nil {
		t.Fatal(err)
	}
	open := func() int {
		var l struct {
			Items []AdminUser `json:"items"`
		}
		a.get(ada, "/api/admin/users?q=mia").into(t, &l)
		if len(l.Items) != 1 {
			t.Fatalf("users: %+v", l.Items)
		}
		return l.Items[0].OpenIssues
	}
	n := open()
	if n == 0 {
		t.Fatal("Mia owns no open issues in the seed")
	}
	// Deactivating without unassign keeps the issues; the list still names how many.
	expect(t, a.send(ada, "PUT", fmt.Sprintf("/api/users/%d", mia), map[string]any{"active": false}), 200)
	if open() != n {
		t.Fatal("open issues changed without unassign")
	}
	// Reactivate, then deactivate with unassign: the open issues have no assignee.
	expect(t, a.send(ada, "PUT", fmt.Sprintf("/api/users/%d", mia), map[string]any{"active": true}), 200)
	expect(t, a.send(ada, "PUT", fmt.Sprintf("/api/users/%d", mia), map[string]any{"active": false, "unassign": true}), 200)
	if open() != 0 {
		t.Fatal("open issues stayed assigned")
	}
	if a.count(`SELECT count(*) FROM klar_audit WHERE entity='user' AND entity_id=? AND summary LIKE 'Deactivated%'`, mia) != 2 {
		t.Fatal("the deactivations are not in the audit")
	}
	// A deactivated person cannot sign in.
	r := a.send("", "POST", "/api/demo-session", map[string]any{"email": "mia@northwind.test"})
	if r.Status == 200 {
		t.Fatalf("a deactivated person signed in: %s", r.Raw)
	}
}

func TestAuditListFilters(t *testing.T) {
	a := newApp(t, 100)
	ada := a.admin()
	d := a.newIssue(a.member(), a.projectID("WEB"), nil)
	expect(t, a.patch(a.member(), d.ID, d.Version, map[string]any{"priority": "urgent"}), 200)
	var all, issues struct {
		Total int        `json:"total"`
		Items []AuditRow `json:"items"`
	}
	a.get(ada, "/api/audit?pageSize=5").into(t, &all)
	a.get(ada, "/api/audit?entity=issue&action=update&pageSize=100&q=Updated").into(t, &issues)
	if issues.Total == 0 || issues.Total >= all.Total {
		t.Fatalf("filtered %d of %d", issues.Total, all.Total)
	}
	for _, row := range issues.Items {
		if row.Entity != "issue" || row.Action != "update" {
			t.Fatalf("row %+v", row)
		}
	}
	var mine struct {
		Total int `json:"total"`
	}
	a.get(ada, "/api/audit?user=999999").into(t, &mine)
	if mine.Total != 0 {
		t.Fatalf("unknown user matched %d rows", mine.Total)
	}
	expect(t, a.get(ada, "/api/audit?from=2020-01-01&to=2099-01-01"), 200)
	expect(t, a.get(ada, "/api/audit?from=soon"), 422)
	expect(t, a.get(a.member(), "/api/audit"), 403)
	// The CSV has the header and one line per row of the list; the export is itself audited.
	r := a.get(ada, "/api/audit/export.csv?entity=issue")
	expect(t, r, 200)
	var forIssues struct {
		Total int `json:"total"`
	}
	a.get(ada, "/api/audit?entity=issue&pageSize=1").into(t, &forIssues)
	lines := strings.Split(strings.TrimRight(strings.TrimPrefix(string(r.Raw), "\xEF\xBB\xBF"), "\r\n"), "\n")
	if len(lines) != forIssues.Total+1 {
		t.Fatalf("csv has %d lines, list total %d", len(lines), forIssues.Total)
	}
	expect(t, a.get(a.member(), "/api/audit/export.csv"), 403)
}

func TestAuditDetailHasChanges(t *testing.T) {
	a := newApp(t, 100)
	d := a.newIssue(a.member(), a.projectID("WEB"), nil)
	expect(t, a.patch(a.member(), d.ID, d.Version, map[string]any{"priority": "urgent", "title": "A new title"}), 200)
	var l struct {
		Items []struct {
			Detail struct {
				Method  string `json:"method"`
				Changes map[string]struct {
					From string `json:"from"`
					To   string `json:"to"`
				} `json:"changes"`
			} `json:"detail"`
		} `json:"items"`
	}
	a.get(a.admin(), fmt.Sprintf("/api/audit?entity=issue&action=update&pageSize=1&q=Updated")).into(t, &l)
	if len(l.Items) != 1 {
		t.Fatalf("items %d", len(l.Items))
	}
	c := l.Items[0].Detail.Changes
	if c["priority"].To != "urgent" || c["priority"].From == "" || c["title"].To != "A new title" || l.Items[0].Detail.Method != "PATCH" {
		t.Fatalf("detail: %+v", l.Items[0].Detail)
	}
	// A user edit carries its changes too.
	r := a.createUserAs(a.admin(), "carl@northwind.test", "member")
	expect(t, r, 201)
	id := int64(r.obj(t)["id"].(float64))
	expect(t, a.send(a.admin(), "PUT", fmt.Sprintf("/api/users/%d", id), map[string]any{"role": "lead"}), 200)
	var u struct {
		Items []struct {
			Detail struct {
				Changes map[string]struct {
					From string `json:"from"`
					To   string `json:"to"`
				} `json:"changes"`
			} `json:"detail"`
		} `json:"items"`
	}
	a.get(a.admin(), "/api/audit?entity=user&action=update&pageSize=1").into(t, &u)
	if len(u.Items) != 1 || u.Items[0].Detail.Changes["role"].From != "member" || u.Items[0].Detail.Changes["role"].To != "lead" {
		t.Fatalf("user detail: %+v", u.Items)
	}
}

func TestRolesAnswer(t *testing.T) {
	a := newApp(t, 100)
	var body struct {
		Roles []RoleRow `json:"roles"`
		Names []string  `json:"permissions"`
	}
	r := a.get(a.viewer(), "/api/roles")
	expect(t, r, 200)
	r.into(t, &body)
	if len(body.Roles) != 5 || len(body.Names) != 24 {
		t.Fatalf("%d roles, %d permissions", len(body.Roles), len(body.Names))
	}
	for _, role := range body.Roles {
		if len(role.Permissions) != len(permissionsOf(role.Name)) {
			t.Fatalf("role %s: %v", role.Name, role.Permissions)
		}
	}
	if body.Roles[4].Name != "admin" || body.Roles[4].People < 1 {
		t.Fatalf("admin: %+v", body.Roles[4])
	}
	expect(t, a.get(a.as(roleGuest), "/api/roles"), 403)
}

// The audit log is read by people (tracker-r-5): a status has its name, and the project the client
// remembers for the person leaves no row.
func TestAuditNamesStatusAndSkipsTheRememberedProject(t *testing.T) {
	a := newApp(t, 200)
	if n := a.count(`SELECT count(*) FROM klar_audit WHERE summary LIKE '%: status %'`); n == 0 {
		t.Fatal("the seed has no status row")
	}
	if n := a.count(`SELECT count(*) FROM klar_audit WHERE summary LIKE '%: status %' AND (summary GLOB '*in_progress*' OR summary GLOB '* todo*')`); n != 0 {
		t.Fatalf("%d seeded rows show the key of a status", n)
	}
	member := a.member()
	before := a.count(`SELECT count(*) FROM klar_audit`)
	expect(t, a.send(member, "PUT", "/api/session/project", map[string]any{"project": "WEB"}), 200)
	if n := a.count(`SELECT count(*) FROM klar_audit`); n != before {
		t.Fatalf("remembering the project wrote %d audit row(s)", n-before)
	}
	var id, version int64
	if err := a.store.db.QueryRow(`SELECT i.id,i.version FROM issues i JOIN projects p ON p.id=i.project WHERE p.key='WEB' AND i.status='todo' AND i.deleted_at='' ORDER BY i.id LIMIT 1`).Scan(&id, &version); err != nil {
		t.Fatal(err)
	}
	expect(t, a.send(member, "PATCH", fmt.Sprintf("/api/issues/%d", id), map[string]any{"version": version, "set": map[string]any{"status": "in_progress"}}), 200)
	if a.count(`SELECT count(*) FROM klar_audit WHERE entity='issue' AND entity_id=? AND json_extract(detail,'$.changes.status.from')='To do' AND json_extract(detail,'$.changes.status.to')='In progress'`, id) != 1 {
		t.Fatal("the detail of the edit names the statuses")
	}
}

// The audit log is stored in English and read in the reader's language: the list, its search and the CSV.
func TestAuditInNorwegian(t *testing.T) {
	a := newApp(t, 300)
	admin := a.admin()
	id := int64(a.count(`SELECT min(id) FROM issues WHERE deleted_at=''`))
	key := a.keyOf(id)
	expect(t, a.send(admin, "POST", fmt.Sprintf("/api/issues/%d/comments", id), map[string]any{"body": "For the log"}), 201)
	for lang, want := range map[string]string{"en": "Commented on " + key, "nb": "Kommenterte " + key} {
		r := httptestGet(a, admin, "/api/audit?q="+url.QueryEscape(want), lang)
		if !strings.Contains(string(r.Raw), `"summary":"`+want+`"`) {
			t.Fatalf("%s: %s", lang, r.Raw)
		}
		if csv := httptestGet(a, admin, "/api/audit/export.csv", lang); !strings.Contains(string(csv.Raw), want) {
			t.Fatalf("the CSV in %s lacks %q", lang, want)
		}
	}
	for _, s := range []struct{ entity, en, nb string }{
		{"user", "Created the user Kåre Østby as member", "Opprettet brukeren Kåre Østby som medlem"},
		{"sprint", "Closed API Sprint 8: 10 of 13 points, 3 issues carried", "Avsluttet API Sprint 8: 10 av 13 poeng, 3 saker flyttet videre"},
		{"preferences", "Changed preferences", "Endret innstillinger"},
		{"preferences", "Preferences changed", "Endret innstillinger"},
		{"issue", "WEB-256: priority medium -> low", "WEB-256: prioritet middels -> lav"},
		{"issue", "API-40: sprint - -> API Sprint 9", "API-40: sprint ingen -> API Sprint 9"},
		{"issue", "Created WEB-9 Costs $2 to run", "Opprettet WEB-9 Costs $2 to run"},
		{"issue", "Moved WEB-3 into In review over its WIP limit: Late, to be out", "Flyttet WEB-3 til In review over WIP-grensen: Late, to be out"},
		{"issue", "Bulk changed 1 issues", "Masseendret 1 sak"},
		{"attachment", "Deleted label from print.pdf from WEB-1", "Slettet label from print.pdf fra WEB-1"},
		{"release", "Released 2.4 and moved 0 open issue(s)", "Ga ut 2.4 og flyttet 0 åpne saker"},
	} {
		if nb, ok := auditNb(s.entity, s.en); !ok || nb != s.nb {
			t.Errorf("%q became %q, want %q", s.en, nb, s.nb)
		}
	}
	if nb, ok := auditNb("issue", "Something nobody has written a rule for"); ok || nb != "Something nobody has written a rule for" {
		t.Errorf("an unknown sentence became %q, %v", nb, ok)
	}
}
