package main

import (
	"net/url"
	"strings"
	"testing"
)

// userID finds a seeded person by the first word of the name.
func (x *testServer) userID(first string) int64 {
	x.t.Helper()
	var id int64
	if err := x.store.db.QueryRow(`SELECT id FROM users WHERE name LIKE ?`, first+" %").Scan(&id); err != nil {
		x.t.Fatal(err)
	}
	return id
}

func userPath(id int64) string { return "/api/users/" + itoa(int(id)) }

// userBodyOf reads a person as the form sends them back.
func (x *testServer) userBodyOf(id int64) map[string]any {
	x.t.Helper()
	var u map[string]any
	decodeBody(x.t, x.get("admin", userPath(id)), &u)
	teams := []any{}
	for _, t := range u["teams"].([]any) {
		m := t.(map[string]any)
		teams = append(teams, map[string]any{"teamId": m["id"], "isLead": m["isLead"]})
	}
	return map[string]any{"name": u["name"], "email": u["email"], "role": u["role"], "title": u["title"], "timeZone": u["timeZone"], "teams": teams, "version": u["version"]}
}

func TestLastAdmin(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	ingrid, kristin := x.userID("Ingrid"), x.userID("Kristin")
	// Kristin steps down: Ingrid is still an admin.
	b := x.userBodyOf(kristin)
	b["role"] = "lead"
	expect(t, x.send("admin", "PUT", userPath(kristin), b), 200)
	// Ingrid is the last admin now: no demotion, no deactivation, each with a message.
	b = x.userBodyOf(ingrid)
	b["role"] = "engineer"
	w := x.send("admin", "PUT", userPath(ingrid), b)
	expect(t, w, 422)
	if msg, _ := asMap(t, w)["fields"].(map[string]any)["role"].(string); !strings.Contains(msg, "last admin") {
		t.Fatalf("role message %q", msg)
	}
	w = x.do(req{as: "admin", method: "POST", path: userPath(ingrid) + "/deactivate", body: map[string]any{}, lang: "nb"})
	expect(t, w, 409)
	if asMap(t, w)["code"] != "self" {
		t.Fatal(w.Body.String())
	}
	// A second admin may deactivate the first; the last one cannot be demoted from any seat.
	marcus := x.userID("Marcus")
	b = x.userBodyOf(marcus)
	b["role"] = "admin"
	expect(t, x.send("admin", "PUT", userPath(marcus), b), 200)
	expect(t, x.send("lead", "POST", userPath(ingrid)+"/deactivate", map[string]any{}), 200)
	var u map[string]any
	decodeBody(t, x.get("lead", userPath(marcus)), &u)
	b = map[string]any{"name": u["name"], "email": u["email"], "role": "viewer", "title": u["title"], "timeZone": u["timeZone"], "teams": []any{}, "version": u["version"]}
	expect(t, x.send("lead", "PUT", userPath(marcus), b), 422)
	// Ingrid's session ended with the deactivation.
	expect(t, x.do(req{token: x.cookies["admin"], method: "GET", path: "/api/session"}), 401)
}

func TestAuditFilters(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	kristin := x.userID("Kristin")
	b := x.userBodyOf(kristin)
	b["title"] = "Platform lead"
	expect(t, x.send("admin", "PUT", userPath(kristin), b), 200)
	rows := func(query string) []map[string]any {
		var page struct{ Items []map[string]any }
		decodeBody(t, x.get("admin", "/api/audit?"+query), &page)
		out := page.Items
		return out
	}
	rule := func(field, op string, values ...string) string {
		vs := `"` + strings.Join(values, `","`) + `"`
		return "rule=" + url.QueryEscape(`{"type":"group","combinator":"all","children":[{"type":"condition","field":"`+field+`","operator":"`+op+`","values":[`+vs+`]}]}`)
	}
	got := rows(rule("action", "is", "user.update"))
	if len(got) != 1 || got[0]["entityId"] != itoa(int(kristin)) {
		t.Fatalf("by action: %v", got)
	}
	detail := got[0]["detail"].(map[string]any)["changes"].([]any)[0].(map[string]any)
	if detail["field"] != "title" || detail["to"] != "Platform lead" {
		t.Fatalf("detail %v", detail)
	}
	if n := len(rows(rule("actor", "is", "Ingrid Solberg") + "&" + "action=user.update")); n != 1 {
		t.Fatalf("by actor and action: %d", n)
	}
	if n := len(rows(rule("actor", "is", "Nobody Here"))); n != 0 {
		t.Fatalf("unknown actor: %d", n)
	}
	if n := len(rows(rule("entity", "is", "user") + "&q=Kristin")); n < 1 {
		t.Fatalf("by entity and text: %d", n)
	}
	if n := len(rows(rule("date", "between", "2000-01-01", "2000-01-02"))); n != 0 {
		t.Fatalf("by date: %d", n)
	}
	expect(t, x.get("admin", "/api/audit?rule=%7Bnope"), 422)
	// The CSV holds the same rows and is itself audited.
	w := x.get("admin", "/api/audit/export.csv?"+rule("action", "is", "user.update"))
	expect(t, w, 200)
	if !strings.Contains(w.Body.String(), "Kristin") || strings.Count(w.Body.String(), "\n") != 2 {
		t.Fatalf("csv %q", w.Body.String())
	}
	expect(t, x.get("viewer", "/api/audit/export.csv"), 403)
}

func TestUserTeamsRows(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	var teams []map[string]any
	var answer struct{ Items []map[string]any }
	decodeBody(t, x.get("admin", "/api/teams"), &answer)
	teams = answer.Items
	a, b := teams[0]["id"], teams[1]["id"]
	body := map[string]any{"name": "Nora Test", "email": "Nora.Test@brygga.example", "role": "engineer", "title": "", "timeZone": "Europe/Oslo",
		"teams": []any{map[string]any{"teamId": a, "isLead": false}, map[string]any{"teamId": a, "isLead": true}}}
	w := x.send("admin", "POST", "/api/users", body)
	expect(t, w, 422)
	f := asMap(t, w)["fields"].(map[string]any)
	if f["teams.1.teamId"] == nil || f["teams.0.teamId"] != nil {
		t.Fatalf("fields %v", f)
	}
	body["teams"] = []any{map[string]any{"teamId": a, "isLead": false}, map[string]any{"teamId": b, "isLead": true}}
	w = x.send("admin", "POST", "/api/users", body)
	expect(t, w, 201)
	created := asMap(t, w)
	if created["email"] != "nora.test@brygga.example" || len(created["teams"].([]any)) != 2 {
		t.Fatalf("created %v", created)
	}
	// The email is taken, whatever the case; the old version is a 409 with the current record.
	expect(t, x.send("admin", "POST", "/api/users", body), 422)
	id := int64(created["id"].(float64))
	edit := x.userBodyOf(id)
	edit["teams"] = []any{map[string]any{"teamId": b, "isLead": false}}
	expect(t, x.send("admin", "PUT", userPath(id), edit), 200)
	w = x.send("admin", "PUT", userPath(id), edit)
	expect(t, w, 409)
	if asMap(t, w)["current"] == nil {
		t.Fatal(w.Body.String())
	}
	// Seen from the team.
	var team map[string]any
	for _, tm := range answerTeams(t, x) {
		if tm["id"] == b {
			team = tm
		}
	}
	members := []any{}
	for _, m := range team["members"].([]any) {
		members = append(members, map[string]any{"userId": m.(map[string]any)["userId"], "isLead": false})
	}
	members = append(members, map[string]any{"userId": x.userID("Kristin"), "isLead": true})
	members = append(members, members[0])
	put := map[string]any{"members": members, "version": team["version"]}
	w = x.send("admin", "PUT", "/api/teams/"+itoa(int(b.(float64)))+"/members", put)
	expect(t, w, 422)
	members = members[:len(members)-1]
	put["members"] = members
	expect(t, x.send("admin", "PUT", "/api/teams/"+itoa(int(b.(float64)))+"/members", put), 200)
	expect(t, x.send("admin", "PUT", "/api/teams/"+itoa(int(b.(float64)))+"/members", put), 409)
	expect(t, x.send("lead", "POST", "/api/users", body), 403)
}

func answerTeams(t *testing.T, x *testServer) []map[string]any {
	var answer struct{ Items []map[string]any }
	decodeBody(t, x.get("admin", "/api/teams"), &answer)
	return answer.Items
}

func TestRolesMatrix(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	var answer struct {
		Permissions []struct {
			Key   string
			Roles []string
		}
		Roles []struct {
			Key         string
			Permissions int
			People      []any
		}
	}
	decodeBody(t, x.get("admin", "/api/roles"), &answer)
	if len(answer.Permissions) != 36 || len(answer.Roles) != 5 {
		t.Fatalf("%d permissions, %d roles", len(answer.Permissions), len(answer.Roles))
	}
	if answer.Roles[0].Key != "admin" || answer.Roles[0].Permissions != 36 || len(answer.Roles[0].People) < 2 {
		t.Fatalf("admin row %v", answer.Roles[0])
	}
	expect(t, x.get("lead", "/api/roles"), 403)
	// The users list for the administration, filtered by a rule, with sign-in times.
	var users struct{ Items []map[string]any }
	rule := `%7B%22type%22%3A%22group%22%2C%22combinator%22%3A%22all%22%2C%22children%22%3A%5B%7B%22type%22%3A%22condition%22%2C%22field%22%3A%22role%22%2C%22operator%22%3A%22is%22%2C%22values%22%3A%5B%22admin%22%5D%7D%5D%7D`
	decodeBody(t, x.get("admin", "/api/users?rule="+rule), &users)
	if len(users.Items) != 2 {
		t.Fatalf("admins: %d", len(users.Items))
	}
}

// TestMembershipVersions (pulse-g2-1): who is in a team is written from the team and from the person. Each save has to
// be a conflict for whoever has the other side open, or it is undone without a word.
func TestMembershipVersions(t *testing.T) {
	t.Parallel()
	x := newTestServer(t)
	teams := answerTeams(t, x)
	team := func(i int) map[string]any { return answerTeams(t, x)[i] }
	path := "/api/teams/" + itoa(int(teams[0]["id"].(float64))) + "/members"
	membersOf := func(from map[string]any) []any {
		out := []any{}
		for _, m := range from["members"].([]any) {
			out = append(out, map[string]any{"userId": m.(map[string]any)["userId"], "isLead": m.(map[string]any)["isLead"]})
		}
		return out
	}
	version := func(row map[string]any) float64 { return row["version"].(float64) }
	stale := func(what string, before map[string]any) {
		t.Helper()
		if w := x.send("admin", "PUT", path, map[string]any{"members": membersOf(before), "version": before["version"]}); w.Code != 409 {
			t.Fatalf("%s: a save of the team as it was is %d, want 409", what, w.Code)
		}
	}
	w := x.send("admin", "POST", "/api/users", map[string]any{"name": "Membership Test", "email": "membership@brygga.example", "role": "engineer", "title": "", "timeZone": "Europe/Oslo", "teams": []any{}})
	expect(t, w, 201)
	id := int64(asMap(t, w)["id"].(float64))

	before, other := team(0), team(1)
	edit := x.userBodyOf(id)
	edit["teams"] = []any{map[string]any{"teamId": teams[0]["id"], "isLead": false}}
	expect(t, x.send("admin", "PUT", userPath(id), edit), 200)
	stale("added from the person", before)
	if version(team(1)) != version(other) {
		t.Fatal("a team the person was not in has a new version")
	}
	before = team(0)
	edit = x.userBodyOf(id)
	edit["teams"], edit["title"] = []any{map[string]any{"teamId": teams[0]["id"], "isLead": false}}, "Another title"
	expect(t, x.send("admin", "PUT", userPath(id), edit), 200)
	if version(team(0)) != version(before) {
		t.Fatal("a new title gave the team a new version")
	}
	expect(t, x.send("admin", "POST", userPath(id)+"/deactivate", nil), 200)
	stale("deactivated", before)
	before = team(0)
	expect(t, x.send("admin", "POST", userPath(id)+"/activate", nil), 200)
	stale("activated", before)

	edit = x.userBodyOf(id)
	left := []any{}
	for _, m := range membersOf(team(0)) {
		if int64(m.(map[string]any)["userId"].(float64)) != id {
			left = append(left, m)
		}
	}
	expect(t, x.send("admin", "PUT", path, map[string]any{"members": left, "version": team(0)["version"]}), 200)
	edit["teams"] = []any{map[string]any{"teamId": teams[0]["id"], "isLead": false}}
	expect(t, x.send("admin", "PUT", userPath(id), edit), 409)
}
