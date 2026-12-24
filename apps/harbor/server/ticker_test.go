package main

import (
	"encoding/json"
	"fmt"
	"net/http/httptest"
	"strings"
	"testing"
	"time"
)

func chainPrint(t *testing.T, s *Store) string {
	t.Helper()
	rows, e := s.db.Query(`SELECT id,status,revision FROM records WHERE org='harbor' AND instr(flags,' pinned ')>0 ORDER BY id`)
	if e != nil {
		t.Fatal(e)
	}
	defer rows.Close()
	var out strings.Builder
	for rows.Next() {
		var id, status string
		var revision int
		if e = rows.Scan(&id, &status, &revision); e != nil {
			t.Fatal(e)
		}
		fmt.Fprintln(&out, id, status, revision)
	}
	return out.String()
}

func TestSimulate300StepsKeepsInvariants(t *testing.T) {
	s, _ := testStore(t)
	saved, moment := clock, clock()
	clock = func() time.Time { return moment }
	t.Cleanup(func() { clock = saved })
	pinned := chainPrint(t, s)
	if strings.Count(pinned, "\n") < 3 {
		t.Fatalf("the flagship chains are pinned: %q", pinned)
	}
	done := map[string]int{}
	for round := uint64(1); round <= 2; round++ {
		tick, e := newTicker(s, round)
		if e != nil {
			t.Fatal(e)
		}
		for i := 0; i < 150; i++ {
			moment = moment.Add(4 * time.Minute)
			kind, e := tick.step("harbor")
			if e != nil {
				t.Fatalf("round %d step %d: %v", round, i, e)
			}
			done[kind]++
		}
	}
	if broken := checkInvariants(s.db); len(broken) > 0 {
		t.Fatalf("after %v: %v", done, broken)
	}
	if after := chainPrint(t, s); after != pinned {
		t.Fatalf("a pinned record changed:\n%s\n%s", pinned, after)
	}
	var commands int
	if e := s.db.QueryRow(`SELECT count(DISTINCT json_extract(detail,'$.command')) FROM klar_audit WHERE json_extract(detail,'$.actor')='system' AND json_extract(detail,'$.command') LIKE 'sim-%' AND json_extract(detail,'$.origin')='system' AND user_name='System'`).Scan(&commands); e != nil || commands < 60 {
		t.Fatalf("%d simulated commands in the trail (%v)", commands, e)
	}
}

func TestTickerSkipsPinnedAndRecent(t *testing.T) {
	s, _ := testStore(t)
	tick, e := newTicker(s, 7)
	if e != nil {
		t.Fatal(e)
	}
	saved, moment := clock, clock()
	clock = func() time.Time { return moment }
	t.Cleanup(func() { clock = saved })
	if _, e = s.db.Exec(`UPDATE records SET updated=? WHERE kind='shipments' AND org='harbor'`, now()); e != nil {
		t.Fatal(e)
	}
	where := "status IN ('planned','dispatched','delivered')"
	if _, ok, e := tick.candidate(s.db, "harbor", "shipments", where); ok || e != nil {
		t.Fatalf("a record changed a moment ago was picked (%v)", e)
	}
	moment = moment.Add(quietTime + time.Minute)
	if _, ok, e := tick.candidate(s.db, "harbor", "shipments", where); !ok || e != nil {
		t.Fatalf("nothing was picked after the quiet time (%v)", e)
	}
	for i := 0; i < 200; i++ {
		if r, ok, e := tick.candidate(s.db, "harbor", "requests", "status='received'"); e != nil || (ok && truthy(r.Data, "pinned")) {
			t.Fatalf("a pinned request was picked: %s (%v)", r.ID, e)
		}
	}
}

func TestSystemCannotSignInOrDoOtherActions(t *testing.T) {
	s, _ := testStore(t)
	if _, e := newTicker(s, 1); e != nil {
		t.Fatal(e)
	}
	granted := []string{}
	for permission, roles := range permissions {
		if contains(roles, systemActor) {
			granted = append(granted, permission)
		}
	}
	if len(granted) != 6 {
		t.Fatalf("the simulation holds six actions, got %v", granted)
	}
	system := Actor{ID: systemActor, Name: "System", Role: systemActor, Org: "harbor"}
	invoice := record(t, s, "harbor-request-beacon")
	_, e := s.execute(system, invoice.Kind, invoice.ID, Command{ID: newID("test"), Action: "qualify", Revision: invoice.Revision, Fields: fields("reason", "No")})
	mustError(t, e, "forbidden")
	server := httptest.NewServer(newServer(s, "", true))
	defer server.Close()
	client := server.Client()
	for _, body := range []Object{{"org": "harbor", "email": "", "password": ""}, {"org": "harbor", "email": "system@harborsupply.example", "password": "harbor-system-1"}, {"org": "harbor", "email": "system", "password": ""}} {
		response := httpCall(t, client, "POST", server.URL+"/api/v1/session", body)
		if text := bodyText(t, response); response.StatusCode < 400 {
			t.Fatalf("the simulation signed in: %s", text)
		}
	}
}

func TestChangesSince(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "", true))
	defer server.Close()
	type answer struct {
		Latest int64    `json:"latest"`
		Kinds  []string `json:"kinds"`
		Role   string   `json:"role"`
	}
	poll := func(who string, since int64) answer {
		response := httpCall(t, clientFor(t, server.URL, who, "harbor"), "GET", fmt.Sprintf("%s/api/v1/scope/harbor/%s/changes?since=%d", server.URL, who, since), nil)
		var out answer
		if text := bodyText(t, response); json.Unmarshal([]byte(text), &out) != nil || response.StatusCode != 200 {
			t.Fatalf("%s: %d %s", who, response.StatusCode, text)
		}
		return out
	}
	start := poll("morgan", 0)
	if start.Latest == 0 || len(start.Kinds) != 0 {
		t.Fatalf("the first poll only learns where the trail is: %+v", start)
	}
	command(t, s, "morgan", record(t, s, "harbor-request-nordlys"), "qualify", fields("reason", "Understood"))
	if got := poll("morgan", start.Latest); !contains(got.Kinds, "requests") || got.Latest <= start.Latest {
		t.Fatalf("morgan: %+v", got)
	}
	if got := poll("morgan", start.Latest); got.Role != "sales/" {
		t.Fatalf("role: %+v", got)
	}
	// Riley is Beacon's contact: another customer's request is not even named.
	if got := poll("riley", start.Latest); contains(got.Kinds, "requests") {
		t.Fatalf("riley learned of another customer: %+v", got)
	}
	// Casey is a supplier's contact and reads no request at all.
	if got := poll("casey", start.Latest); contains(got.Kinds, "requests") {
		t.Fatalf("casey: %+v", got)
	}
}

func TestNotificationsForOwner(t *testing.T) {
	s, _ := testStore(t)
	server := httptest.NewServer(newServer(s, "", true))
	defer server.Close()
	request := record(t, s, "harbor-request-beacon")
	if e := notifyOwner(s.db, "sim-test-000001", request, text("Something happened", "Noe skjedde")); e != nil {
		t.Fatal(e)
	}
	type answer struct {
		Unread int               `json:"unread"`
		Items  []notificationRow `json:"items"`
	}
	mine := func(who string) answer {
		response := httpCall(t, clientFor(t, server.URL, who, "harbor"), "GET", server.URL+"/api/v1/scope/harbor/"+who+"/my-notifications", nil)
		var out answer
		if text := bodyText(t, response); json.Unmarshal([]byte(text), &out) != nil || response.StatusCode != 200 {
			t.Fatal(text)
		}
		return out
	}
	read := func(who string, ids ...string) (int, string) {
		client := clientFor(t, server.URL, who, "harbor")
		response := httpCall(t, client, "POST", server.URL+"/api/v1/scope/harbor/"+who+"/my-notifications/read", Object{"id": newID("read"), "ids": ids})
		return response.StatusCode, bodyText(t, response)
	}
	before := mine("morgan")
	if before.Unread < 1 || before.Items[0].Title != "Something happened" || before.Items[0].TargetKind != "requests" || before.Items[0].Target != request.ID {
		t.Fatalf("morgan: %+v", before)
	}
	if other := mine("noor"); other.Unread != 0 || len(other.Items) != 0 {
		t.Fatalf("noor reads morgan's: %+v", other)
	}
	note := record(t, s, before.Items[0].ID)
	noor := actor("noor")
	if canRead(noor, note) {
		t.Fatal("a notification is the recipient's alone")
	}
	if status, text := read("noor", note.ID); status != 403 || !strings.Contains(text, "recipient") {
		t.Fatalf("noor marks morgan's: %d %s", status, text)
	}
	if status, text := read("morgan", note.ID); status != 200 || !strings.Contains(text, `"read":1`) {
		t.Fatalf("%d %s", status, text)
	}
	if after := mine("morgan"); after.Unread != before.Unread-1 || after.Items[0].Unread {
		t.Fatalf("after reading: %+v", after)
	}
}
