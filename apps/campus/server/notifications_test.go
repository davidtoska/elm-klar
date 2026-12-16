package main

import (
	"fmt"
	"math/rand/v2"
	"testing"
	"time"
)

func TestEachTileChecksItsPermission(t *testing.T) {
	a := newApp(t, true)
	teacher, registrar := a.ingrid(), a.registrar()
	for _, tile := range []string{"attendanceRate", "sectionsToApprove", "unexplainedToday"} {
		if r := a.get("/api/dashboard/"+tile, teacher); r.status != 403 {
			t.Errorf("teacher on %s: %d, want 403", tile, r.status)
		}
		if r := a.get("/api/dashboard/"+tile, registrar); r.status != 200 {
			t.Errorf("registrar on %s: %d, want 200", tile, r.status)
		}
	}
	for _, chart := range []string{"attendance", "absences", "grades"} {
		if r := a.get("/api/dashboard/charts/"+chart, teacher); r.status != 403 {
			t.Errorf("teacher on chart %s: %d, want 403", chart, r.status)
		}
		if r := a.get("/api/dashboard/charts/"+chart, registrar); r.status != 200 {
			t.Errorf("registrar on chart %s: %d, want 200", chart, r.status)
		}
	}
	if r := a.get("/api/dashboard/students", a.kari()); r.status != 403 {
		t.Errorf("guardian on students: %d, want 403", r.status)
	}
	if r := a.get("/api/dashboard/nothing", registrar); r.status != 404 {
		t.Errorf("unknown tile: %d, want 404", r.status)
	}
}

func TestMissingRegistersCountsStartedLessons(t *testing.T) {
	a := newApp(t, true)
	want := a.one(`SELECT count(*) FROM lessons l JOIN periods p ON p.id=l.period_id
		WHERE l.date='2026-12-14' AND l.register_status='none' AND l.status<>'cancelled' AND p.starts_min<=?`, nowMinutes(testNow))
	if want == 0 {
		t.Fatal("the fixture day has no started lesson without a register")
	}
	r := a.get("/api/dashboard/registersMissing", a.registrar())
	if got, _ := r.json()["value"].(float64); int64(got) != want {
		t.Errorf("tile %v, want %d", r.json()["value"], want)
	}
}

func TestSimulateKeepsInvariants(t *testing.T) {
	a := newApp(t, true)
	rng := rand.New(rand.NewPCG(7, 11))
	before := a.count("klar_audit")
	for i := 0; i < 300; i++ {
		if err := a.srv.simulateStep(testNow, rng); err != nil {
			t.Fatalf("step %d: %v", i, err)
		}
	}
	if a.count("klar_audit") == before {
		t.Error("no step wrote an audit row")
	}
	a.checkCounters("after 300 steps")
	if a.one(`SELECT count(*) FROM klar_audit WHERE action='register.save' AND user_name<>'System' AND id>?`, before) != 0 {
		t.Error("a step audited as someone else")
	}
}

func TestTickerLeavesFixtures(t *testing.T) {
	a := newApp(t, true)
	lesson := a.dueLesson()
	rng := rand.New(rand.NewPCG(3, 5))
	for i := 0; i < 300; i++ {
		_ = a.srv.simulateStep(testNow, rng)
	}
	if st := a.oneString(fmt.Sprintf(`SELECT register_status FROM lessons WHERE id=%d`, lesson)); st != "none" {
		t.Errorf("the fixture lesson's register is %q after the ticker", st)
	}
	if a.one(`SELECT count(*) FROM notifications`) != 0 {
		t.Error("the ticker wrote notifications")
	}
}

func TestRemindOncePer30Minutes(t *testing.T) {
	a := newApp(t, true)
	lesson := a.dueLesson()
	office, teacher := a.registrar(), a.ingrid()
	body := map[string]any{"lessonIds": []int64{lesson}}
	r := a.do("POST", "/api/attendance/remind", body, opts{cookie: office})
	if r.status != 200 || r.json()["reminded"] != float64(1) {
		t.Fatalf("first reminder: %d %s", r.status, r.body)
	}
	r = a.do("POST", "/api/attendance/remind", body, opts{cookie: office})
	if r.json()["reminded"] != float64(0) || r.json()["skipped"] != float64(1) {
		t.Errorf("second reminder at once: %s", r.body)
	}
	if r = a.do("POST", "/api/attendance/remind", body, opts{cookie: teacher}); r.status != 403 {
		t.Errorf("a teacher may not remind: %d", r.status)
	}
	list := a.get("/api/notifications", teacher)
	if list.json()["unread"] != float64(1) || len(list.items()) != 1 {
		t.Fatalf("the teacher's bell: %s", list.body)
	}
	a.srv.now = func() time.Time { return testNow.Add(31 * time.Minute) }
	r = a.do("POST", "/api/attendance/remind", body, opts{cookie: office})
	if r.json()["reminded"] != float64(1) {
		t.Errorf("after 31 minutes: %s", r.body)
	}
	if r = a.do("POST", "/api/notifications/read", map[string]any{}, opts{cookie: teacher}); r.status != 200 {
		t.Fatalf("read: %d %s", r.status, r.body)
	}
	if a.get("/api/notifications", teacher).json()["unread"] != float64(0) {
		t.Error("unread is not zero after read")
	}
}
