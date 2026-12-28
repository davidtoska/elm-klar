package main

import (
	"encoding/json"
	"path/filepath"
	"testing"
	"time"
)

// Migration 19 moves what each person keeps into klar-go's tables: everything a client could read, and every
// notice, with its sentence taken apart when it is one of those the server wrote.
func TestMigration19MovesPreferencesViewsAndNotifications(t *testing.T) {
	path := filepath.Join(t.TempDir(), "v18.sqlite")
	// newServer wants the newest tables, so the old database is made by the first 18 migrations alone
	all := migrations
	migrations = all[:18]
	old, err := newServer(path, func() time.Time { return testNow }, false, "")
	migrations = all
	if err != nil {
		t.Fatal(err)
	}
	exec := func(query string, args ...any) {
		t.Helper()
		if _, err := old.store.db.Exec(query, args...); err != nil {
			t.Fatal(err)
		}
	}
	for id, email := range []string{"", "one@campus.test", "two@campus.test", "three@campus.test", "four@campus.test"} {
		if id > 0 {
			exec(`INSERT INTO users(id,email,name,role,password_hash) VALUES(?,?,?,'registrar',?)`, id, email, email, hashPassword("migrate-pass"))
		}
	}
	exec(`INSERT INTO preferences(user_id,json) VALUES(1,'{"locale":"nb","mode":"dark","density":"compact"}'),(2,'{"locale":'),(3,'{}'),(4,'["nb"]')`)
	const mine = `[{"v":1,"name":"Mine","isDefault":true,"rule":{"all":[]}}]`
	exec(`INSERT INTO saved_views(user_id,list,json) VALUES(1,'students',?),(1,'absence-log','{"views":[]}'),(2,'students','{"views":'),(3,'students','{"views":null}'),(4,'students','[]')`, `{"views":`+mine+`}`)

	type kept struct {
		kind, title, body, link string
		params                  string
		entity                  string
		id                      int64
	}
	notices := []kept{
		{"waitingListPromotion", "Promoted: Jonas Lie", "Jonas Lie moved from the waiting list of Chemistry 11-1.", "/sections/41", `{"section":"Chemistry 11-1","student":"Jonas Lie"}`, "section", 41},
		{"gradesSubmitted", "Grades submitted: Drama 9", "Drama 9 is waiting for approval.", "/grades/approvals", `{"section":"Drama 9"}`, "gradeApprovals", 0},
		{"gradesReturned", "Grades returned: Drama 9", "Two marks: check them on Monday.", "/gradebook/12", `{"note":"Two marks: check them on Monday.","section":"Drama 9"}`, "gradebook", 12},
		{"registerMissing", "Register missing: Music on stage 8", "The register of Music on stage 8 on 2026-12-14 has not been taken.", "/attendance/lessons/77", `{"date":"2026-12-14","section":"Music on stage 8"}`, "lesson", 77},
		{"coverAssigned", "Cover: Physics 11-1", "You cover Physics 11-1 on 2026-12-15.", "/attendance/lessons/78", `{"date":"2026-12-15","section":"Physics 11-1"}`, "lesson", 78},
		{"paymentReceived", "Payment received: INV-2026-00090", "Payment of 1000.00 NOK on INV-2026-00090", "/fees/invoices/9", `{"number":"INV-2026-00090","sum":"1000.00 NOK"}`, "invoice", 9},
		// written by hand, or by a build nobody remembers: it is shown as it stands
		{"coverAssigned", "Cover: Physics 11-1", "You cover the lab on Tuesday.", "/attendance/lessons/79", `{"title":"Cover: Physics 11-1","body":"You cover the lab on Tuesday.","link":"/attendance/lessons/79"}`, "", 0},
		{"paymentReceived", "Payment received: INV-1", "Payment of 10.00 NOK on INV-2", "/fees/invoices/9", `{"title":"Payment received: INV-1","body":"Payment of 10.00 NOK on INV-2","link":"/fees/invoices/9"}`, "", 0},
	}
	for i, n := range notices {
		exec(`INSERT INTO notifications(id,user_id,at,kind,title,body,link) VALUES(?,1,?,?,?,?,?)`, 10+i, formatMoment(testNow.Add(time.Duration(i)*time.Minute)), n.kind, n.title, n.body, n.link)
	}
	exec(`UPDATE notifications SET read_at='2026-12-14T11:00:00Z' WHERE id=11`)
	exec(`INSERT INTO notifications(id,user_id,at,kind,title,body,link,read_at,dismissed_at) VALUES(30,1,'2026-12-14T12:00:00Z','coverAssigned','Cover: X','You cover X on 2026-12-15.','/attendance/lessons/5',NULL,'2026-12-14T12:30:00Z'),
		(31,2,'2026-12-14T12:01:00Z','coverAssigned','Cover: Y','You cover Y on 2026-12-15.','/attendance/lessons/6',NULL,NULL)`)
	old.app.Close()

	srv, err := newServer(path, func() time.Time { return testNow }, false, "")
	if err != nil {
		t.Fatal(err)
	}
	defer srv.app.Close()
	a := &testApp{t: t, store: srv.store, srv: srv}
	enter := func(email string) string {
		r := a.do("POST", "/api/session", map[string]string{"email": email, "password": "migrate-pass"}, opts{key: "-"})
		if r.status != 200 {
			t.Fatalf("%s: %d %s", email, r.status, r.body)
		}
		return r.cookies[0].Value
	}
	one, two := enter("one@campus.test"), enter("two@campus.test")
	if p, _ := a.get("/api/session", one).json()["preferences"].(map[string]any); p["locale"] != "nb" || p["mode"] != "dark" || p["density"] != "compact" {
		t.Errorf("preferences: %v", p)
	}
	if n := a.count("klar_preferences"); n != 1 {
		t.Errorf("%d rows of preferences, want only the one that can be read", n)
	}
	if p := a.get("/api/session", two).json()["preferences"]; p != nil {
		t.Errorf("broken preferences: %v", p)
	}
	if got := a.oneString(`SELECT views FROM klar_saved_views WHERE user_id=1 AND list='students' AND default_view IS NULL`); got != mine {
		t.Errorf("views: %s", got)
	}
	if v, saved := a.get("/api/saved-views/absence-log", one).json()["views"].([]any); !saved || len(v) != 0 {
		t.Error("a list saved as empty is not empty")
	}
	if n := a.count("klar_saved_views"); n != 2 {
		t.Errorf("%d rows of views, want 2", n)
	}

	bell := a.get("/api/notifications", one)
	if len(bell.items()) != len(notices) || bell.json()["unread"] != float64(len(notices)-1) {
		t.Fatalf("the bell: %s", bell.body)
	}
	for i, n := range notices {
		row := bell.items()[len(notices)-1-i].(map[string]any)
		var want map[string]any
		if err = json.Unmarshal([]byte(n.params), &want); err != nil {
			t.Fatal(err)
		}
		got, _ := json.Marshal(row["params"])
		wanted, _ := json.Marshal(want)
		if row["id"] != float64(10+i) || row["kind"] != n.kind || row["entity"] != n.entity || row["entityId"] != float64(n.id) || string(got) != string(wanted) || row["unread"] != (i != 1) ||
			row["at"] != float64(testNow.Add(time.Duration(i)*time.Minute).UnixMilli()) {
			t.Errorf("notice %d: %v", i, row)
		}
	}
	if a.one(`SELECT count(*) FROM klar_notifications WHERE id=30 AND dismissed_at='2026-12-14T12:30:00Z' AND entity='lesson'`) != 1 {
		t.Error("the dismissed notice is gone or shown again")
	}
	if r := a.get("/api/notifications", two); len(r.items()) != 1 {
		t.Errorf("the other person's bell: %s", r.body)
	}
	for _, table := range tables(a) {
		if table == "preferences" || table == "saved_views" || table == "notifications" {
			t.Errorf("%s is still there", table)
		}
	}
}
