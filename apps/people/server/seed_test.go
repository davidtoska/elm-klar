package main

import (
	"fmt"
	"path/filepath"
	"testing"
)

// tableSums counts the rows of every table and sums two of them.
func tableSums(t *testing.T, size seedSize) string {
	t.Helper()
	db, err := openDB(filepath.Join(t.TempDir(), "p.sqlite"))
	if err != nil {
		t.Fatal(err)
	}
	defer db.Close()
	if err := seedDemo(db, testClock, size); err != nil {
		t.Fatal(err)
	}
	if err := seedDemo(db, testClock, size); err != nil { // a second seed changes nothing
		t.Fatal(err)
	}
	out := ""
	rows, err := db.Query(`SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' AND name NOT IN ('migrations','users','sessions') ORDER BY name`)
	if err != nil {
		t.Fatal(err)
	}
	var names []string
	for rows.Next() {
		var n string
		rows.Scan(&n)
		names = append(names, n)
	}
	rows.Close()
	for _, n := range names {
		out += fmt.Sprintf("%s=%d ", n, count(db, `SELECT COUNT(*) FROM `+n))
	}
	var e, l int
	db.QueryRow(`SELECT SUM(id*length(email||first_name)) FROM employees`).Scan(&e)
	db.QueryRow(`SELECT COALESCE(SUM(id*days),0) FROM leave_requests`).Scan(&l)
	return fmt.Sprintf("%s emp=%d leave=%d", out, e, l)
}

func TestSeedDeterministic(t *testing.T) {
	a, b := tableSums(t, smallSeed), tableSums(t, smallSeed)
	if a != b {
		t.Fatalf("the seed is not deterministic:\n%s\n%s", a, b)
	}
}

func TestSmallSeedShapeAndNamedPeople(t *testing.T) {
	s, ts := newTestServer(t, smallSeed.employees)
	for _, table := range []string{"leave_days", "leave_requests", "history", "employees"} {
		if n := count(s.db, `SELECT COUNT(*) FROM `+table); n > 600 {
			t.Fatalf("the small seed has %d rows in %s", n, table)
		}
	}
	if n := count(s.db, `SELECT COUNT(*) FROM employees WHERE manager_id=21`); n != 8 {
		t.Fatalf("the manager has %d direct reports, want 8", n)
	}
	if count(s.db, `SELECT COUNT(*) FROM employees WHERE id=20 AND manager_id=21`) != 1 || count(s.db, `SELECT COUNT(*) FROM employees WHERE id=21 AND manager_id=22`) != 1 {
		t.Fatal("employee reports to manager, manager to director")
	}
	if count(s.db, `SELECT COUNT(*) FROM employees WHERE id=27 AND hire_date=date(?, '+9 days')`, s.today()) != 1 {
		t.Fatal("newhire must start in 9 days")
	}
	if count(s.db, `SELECT COUNT(*) FROM users`) != 9 || count(s.db, `SELECT COUNT(*) FROM users WHERE active=0`) != 1 {
		t.Fatal("eight demo users and one deactivated")
	}
	for _, a := range demoAccounts {
		r := (&client{t: t, base: ts.URL}).signInRaw(a.email(), a.password())
		if a.inactive && r.status != 401 || !a.inactive && r.status != 201 {
			t.Fatalf("%s: sign in answered %d", a.key, r.status)
		}
	}
	list := (&client{t: t, base: ts.URL}).get("/api/demo-users")
	if list.status != 200 || len(list.raw) < 100 {
		t.Fatalf("demo users: %d %s", list.status, list.raw)
	}
}

func TestFullSeedSizeAndDeterminism(t *testing.T) {
	if testing.Short() {
		t.Skip("the full seed takes about 25 seconds")
	}
	counts := func() [4]int {
		db, err := openDB(filepath.Join(t.TempDir(), "p.sqlite"))
		if err != nil {
			t.Fatal(err)
		}
		defer db.Close()
		if err := seedDemo(db, testClock, fullSeed); err != nil {
			t.Fatal(err)
		}
		return [4]int{count(db, `SELECT COUNT(*) FROM employees`), count(db, `SELECT COUNT(*) FROM history`), count(db, `SELECT COUNT(*) FROM leave_days`), count(db, `SELECT COUNT(*) FROM leave_requests`)}
	}
	a, b := counts(), counts()
	if a != b {
		t.Fatalf("the seed is not deterministic: %v and %v", a, b)
	}
	if a[0] != 3000 || a[1] < 10000 || a[2] < 10000 || a[3] < 3000 {
		t.Fatalf("unexpected sizes employees=%d history=%d leave_days=%d requests=%d", a[0], a[1], a[2], a[3])
	}
}
