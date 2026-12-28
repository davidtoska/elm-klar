package main

import (
	"fmt"
	"testing"
)

// The tests of S25. The file `messages_test.go` is S23's (the server's own sentences are Norwegian).

func messageBody(subject string, audience ...map[string]any) map[string]any {
	return map[string]any{"subject": subject, "body": "Hello **guardians**.", "audience": audience}
}

func TestTeacherAudienceLimited(t *testing.T) {
	a := newApp(t, true)
	ingrid := a.ingrid()
	own := a.one(`SELECT id FROM groups WHERE name='10B'`)
	other := a.one(`SELECT id FROM groups WHERE name='10A'`)
	tree := a.get("/api/messages/audiences", ingrid).json()
	if tree["scope"] != "teacher" {
		t.Fatalf("scope %v", tree["scope"])
	}
	groups := tree["groups"].([]any)
	if len(groups) != 1 || groups[0].(map[string]any)["name"] != "10B" {
		t.Errorf("teacher groups %v, want only 10B", groups)
	}
	for _, s := range tree["sections"].([]any) {
		id := int64(s.(map[string]any)["id"].(float64))
		if n := a.one(`SELECT count(*) FROM section_teachers t JOIN users u ON u.staff_id=t.staff_id WHERE t.section_id=? AND u.name='Ingrid Solberg'`, id); n != 1 {
			t.Errorf("section %d is not Ingrid's", id)
		}
	}
	if r := a.do("POST", "/api/messages", messageBody("Not mine", map[string]any{"kind": "group", "id": other}), opts{cookie: ingrid}); r.status != 403 {
		t.Errorf("a group that is not the homeroom: %d %s", r.status, r.body)
	}
	if r := a.do("POST", "/api/messages", messageBody("Whole school", map[string]any{"kind": "school"}), opts{cookie: ingrid}); r.status != 403 {
		t.Errorf("the whole school: %d %s", r.status, r.body)
	}
	if r := a.do("POST", "/api/messages/audience-count", map[string]any{"audience": []any{map[string]any{"kind": "year", "id": 10}}}, opts{cookie: ingrid, key: "-"}); r.status != 403 {
		t.Errorf("counting a year: %d", r.status)
	}
	if r := a.do("POST", "/api/messages", messageBody("Homeroom", map[string]any{"kind": "group", "id": own}), opts{cookie: ingrid}); r.status != 201 {
		t.Errorf("the own homeroom: %d %s", r.status, r.body)
	}
	if r := a.get("/api/messages", ingrid); len(r.items()) != 2 { // the seeded draft and this one
		t.Errorf("a teacher sees %d messages, want the own two", len(r.items()))
	}
	if r := a.get("/api/messages", a.kari()); r.status != 403 {
		t.Errorf("a guardian reads the staff list: %d", r.status)
	}
}

func TestAudienceExpandsAndDeduplicates(t *testing.T) {
	a := newApp(t, true)
	admin := a.admin()
	g10a := a.one(`SELECT id FROM groups WHERE name='10A'`)
	nodes := []any{map[string]any{"kind": "year", "id": 10}, map[string]any{"kind": "group", "id": g10a}}
	got := a.do("POST", "/api/messages/audience-count", map[string]any{"audience": nodes}, opts{cookie: admin, key: "-"}).json()
	want := a.one(`SELECT count(DISTINCT sg.guardian_id) FROM student_guardians sg JOIN students s ON s.id=sg.student_id
		WHERE sg.receives_messages=1 AND s.status='active' AND s.year_level=10`)
	if int64(got["guardians"].(float64)) != want || want == 0 {
		t.Errorf("guardians %v, want %d", got["guardians"], want)
	}
	if got["norwegian"].(float64)+got["english"].(float64) != got["guardians"].(float64) {
		t.Errorf("the languages do not add up: %v", got)
	}
	// a guardian who does not want messages is left out
	a.store.db.Exec(`UPDATE student_guardians SET receives_messages=0 WHERE guardian_id=(SELECT guardian_id FROM student_guardians sg JOIN students s ON s.id=sg.student_id WHERE s.year_level=10 AND sg.receives_messages=1 ORDER BY sg.guardian_id LIMIT 1)`)
	less := a.do("POST", "/api/messages/audience-count", map[string]any{"audience": nodes}, opts{cookie: admin, key: "-"}).json()
	if less["guardians"].(float64) >= got["guardians"].(float64) {
		t.Errorf("an opted-out guardian is still counted: %v", less)
	}
	before, audit := a.count("messages"), a.one(`SELECT COALESCE(MAX(id),0) FROM klar_audit`)
	a.do("POST", "/api/messages/audience-count", map[string]any{"audience": nodes}, opts{cookie: admin, key: "-"})
	if a.count("messages") != before || a.one(`SELECT COALESCE(MAX(id),0) FROM klar_audit`) != audit {
		t.Error("the count wrote something")
	}
}

func TestRecipientsSnapshot(t *testing.T) {
	a := newApp(t, true)
	reg, kari := a.registrar(), a.kari()
	g10a := a.one(`SELECT id FROM groups WHERE name='10A'`)
	r := a.do("POST", "/api/messages", messageBody("Snapshot", map[string]any{"kind": "group", "id": g10a}), opts{cookie: reg})
	if r.status != 201 {
		t.Fatalf("create: %d %s", r.status, r.body)
	}
	id := int64(r.json()["id"].(float64))
	path := fmt.Sprintf("/api/messages/%d", id)
	if n := a.one(`SELECT count(*) FROM message_recipients WHERE message_id=?`, id); n != 0 {
		t.Fatalf("a draft has %d recipients", n)
	}
	sent := a.do("POST", path+"/send", nil, opts{cookie: reg})
	if sent.status != 200 {
		t.Fatalf("send: %d %s", sent.status, sent.body)
	}
	count := a.one(`SELECT count(*) FROM message_recipients WHERE message_id=?`, id)
	if count == 0 || int64(sent.json()["recipientCount"].(float64)) != count {
		t.Errorf("recipients %d, answer %v", count, sent.json()["recipientCount"])
	}
	// the list does not follow later changes to the group
	a.store.db.Exec(`UPDATE student_guardians SET receives_messages=0 WHERE student_id IN (SELECT id FROM students WHERE group_id=?)`, g10a)
	if n := a.one(`SELECT count(*) FROM message_recipients WHERE message_id=?`, id); n != count {
		t.Errorf("the snapshot changed: %d -> %d", count, n)
	}
	if again := a.do("POST", path+"/send", nil, opts{cookie: reg}); again.status != 409 || again.json()["code"] != "alreadySent" {
		t.Errorf("sending twice: %d %s", again.status, again.body)
	}
	edit := map[string]any{"version": 2, "subject": "Changed", "body": "x", "audience": []any{}}
	if put := a.do("PUT", path, edit, opts{cookie: reg}); put.status != 409 || put.json()["code"] != "alreadySent" {
		t.Errorf("editing a sent message: %d %s", put.status, put.body)
	}
	// Kari is a guardian in 10A: the message is in her inbox, unread; opening it marks it read once
	inbox := a.get("/api/portal/messages", kari).json()
	if inbox["unread"].(float64) < 1 {
		t.Fatalf("Kari has no unread message: %v", inbox)
	}
	for i := 0; i < 2; i++ {
		if o := a.do("POST", "/api/portal/messages/"+fmt.Sprint(id)+"/read", nil, opts{cookie: kari}); o.status != 200 {
			t.Fatalf("read: %d %s", o.status, o.body)
		}
	}
	if n := a.one(`SELECT read_count FROM messages WHERE id=?`, id); n != 1 {
		t.Errorf("read_count %d after two opens, want 1", n)
	}
	if o := a.get("/api/portal/messages/"+fmt.Sprint(id), a.login("Omar Farah", roleGuardian, 2)); o.status != 404 {
		t.Errorf("a guardian who did not receive it: %d", o.status)
	}
}

// The label of an audience is stored in the sender's language and shown in the reader's.
func TestAudienceLabelFollowsTheReader(t *testing.T) {
	a := newApp(t, true)
	id := a.one(`SELECT id FROM messages WHERE audience LIKE '%Klasse 10B%'`)
	for lang, want := range map[string]string{"en": "Group 10B", "nb": "Klasse 10B"} {
		r := a.do("GET", fmt.Sprintf("/api/messages/%d", id), nil, opts{cookie: a.ingrid(), lang: lang})
		got := r.json()["audience"].([]any)[0].(map[string]any)["label"]
		if got != want {
			t.Errorf("%s: %v, want %q", lang, got, want)
		}
	}
}

// What is sent is what the sender saved: with the version of an older draft the send is refused, and nobody gets it.
func TestSendComparesTheVersion(t *testing.T) {
	a := newApp(t, false)
	reg := a.registrar()
	draft := messageBody("First words", map[string]any{"kind": "school", "id": 0})
	r := a.do("POST", "/api/messages", draft, opts{cookie: reg})
	if r.status != 201 {
		t.Fatalf("create: %d %s", r.status, r.body)
	}
	path := fmt.Sprintf("/api/messages/%d", int64(r.json()["id"].(float64)))
	old := r.json()["version"]
	draft["version"], draft["subject"] = old, "Other words"
	changed := a.do("PUT", path, draft, opts{cookie: a.admin()})
	if changed.status != 200 {
		t.Fatalf("change: %d %s", changed.status, changed.body)
	}
	sent := a.do("POST", path+"/send", map[string]any{"version": old}, opts{cookie: reg})
	if sent.status != 409 || sent.json()["code"] != "conflict" || sent.json()["current"].(map[string]any)["subject"] != "Other words" {
		t.Errorf("an older version: %d %s", sent.status, sent.body)
	}
	if got := a.get(path, reg).json()["status"]; got != "draft" {
		t.Errorf("after a refused send the message is %v", got)
	}
	if sent = a.do("POST", path+"/send", map[string]any{"version": changed.json()["version"]}, opts{cookie: reg}); sent.status != 200 {
		t.Errorf("the version shown: %d %s", sent.status, sent.body)
	}
}
