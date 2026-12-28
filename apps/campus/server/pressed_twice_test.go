package main

import (
	"fmt"
	"testing"
)

// The page gives every press that sets a state a key of its own (Klar.Api.writeAnew), so a press repeated after a
// lost answer runs the handler again. It finds things as it wants them: it is no error, writes nothing in the log,
// and raises no version that somebody else has read.
func TestAPressRepeatedAfterALostAnswerIsNoSecondChange(t *testing.T) {
	a := newApp(t, true)
	office := a.registrar()
	student := a.one(`SELECT id FROM students WHERE status='active' AND group_id IS NOT NULL ORDER BY id LIMIT 1`)
	group := a.one(`SELECT g.id FROM groups g JOIN students s ON s.id=? AND s.year_level=g.year_level AND s.group_id<>g.id LIMIT 1`, student)
	inTenth := a.one(`SELECT count(*) FROM students WHERE year_level=10 AND status='active'`)
	term := a.closeGrading()
	class := a.one(`SELECT id FROM groups WHERE name='10B'`)
	unread := a.one(`SELECT r.message_id FROM message_recipients r JOIN guardians g ON g.id=r.guardian_id JOIN messages m ON m.id=r.message_id
		WHERE g.first_name='Kari' AND g.last_name='Haugen' AND r.read_at IS NULL AND m.status='sent' LIMIT 1`)
	kari := a.kari()
	if a.one(`SELECT count(*) FROM report_cards WHERE status='draft'`) == 0 || inTenth == 0 || unread == 0 {
		t.Fatal("the seed has nothing to press on")
	}
	leave := map[string]any{"action": "setStatus", "status": "leave", "query": map[string]any{"yearLevel": "10", "status": "active"}}
	for _, c := range []struct {
		name, by, path string
		body           any
		rows           int64 // the rows of the first press
		first, again   map[string]float64
	}{
		{"one student to another group", office, "/api/students/bulk", map[string]any{"action": "setGroup", "groupId": group, "ids": []int64{student}}, 1, map[string]float64{"count": 1}, map[string]float64{"count": 1}},
		{"everybody the filter matches on leave", office, "/api/students/bulk", leave, inTenth, map[string]float64{"count": float64(inTenth)}, map[string]float64{"count": 0}},
		{"a reminder of a register", office, "/api/attendance/remind", map[string]any{"lessonIds": []int64{a.dueLesson()}}, 1, map[string]float64{"reminded": 1}, map[string]float64{"reminded": 0, "recentlyReminded": 1}},
		{"the report cards of a group", office, "/api/report-cards/publish", map[string]any{"termId": term, "groupId": class}, 1, nil, map[string]float64{"published": 0}},
		{"the rest of the report cards", office, "/api/report-cards/publish", map[string]any{"termId": term}, 1, nil, map[string]float64{"published": 0}},
		{"a message that is read", kari, fmt.Sprintf("/api/portal/messages/%d/read", unread), map[string]any{}, 1, nil, nil},
	} {
		logged := func() int64 { return a.one(`SELECT count(*) FROM klar_audit`) }
		versions := func() string {
			return fmt.Sprint(a.one(`SELECT sum(version) FROM students`), a.one(`SELECT sum(version) FROM report_cards`), a.one(`SELECT sum(read_count) FROM messages`))
		}
		press := func(want map[string]float64) {
			r := a.do("POST", c.path, c.body, opts{cookie: c.by})
			if r.status != 200 {
				t.Fatalf("%s: %d %s", c.name, r.status, r.body)
			}
			for field, n := range want {
				if r.json()[field] != n {
					t.Errorf("%s: %s, want %s %v", c.name, r.body, field, n)
				}
			}
		}
		before := logged()
		press(c.first)
		once, seen := logged(), versions()
		if once != before+c.rows {
			t.Errorf("%s: the first press wrote %d rows in the log, want %d", c.name, once-before, c.rows)
		}
		press(c.again)
		if n := logged(); n != once {
			t.Errorf("%s again: %d more rows in the log", c.name, n-once)
		}
		if v := versions(); v != seen {
			t.Errorf("%s again: the versions went from %s to %s", c.name, seen, v)
		}
	}
	// a reminder of an invoice is refused with the day of the last one, and that is no row either
	bursar := a.bursar()
	late := int64(a.get("/api/invoices?overdue=true", bursar).items()[0].(map[string]any)["id"].(float64))
	remind := func() reply {
		return a.do("POST", "/api/invoices/remind", map[string]any{"ids": []int64{late}}, opts{cookie: bursar})
	}
	if r := remind(); r.status != 200 {
		t.Fatalf("remind: %d %s", r.status, r.body)
	}
	rows, level := a.one(`SELECT count(*) FROM klar_audit`), a.one(`SELECT version*100+reminder_level FROM invoices WHERE id=?`, late)
	if r := remind(); r.status != 409 || r.json()["code"] != "remindedRecently" {
		t.Errorf("remind again: %d %s", r.status, r.body)
	}
	if a.one(`SELECT count(*) FROM klar_audit`) != rows || a.one(`SELECT version*100+reminder_level FROM invoices WHERE id=?`, late) != level {
		t.Error("the second reminder of an invoice did something")
	}
}
