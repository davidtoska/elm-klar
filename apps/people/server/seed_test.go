package main

import (
	"path/filepath"
	"testing"
)

func TestFullSeedSizeAndDeterminism(t *testing.T) {
	counts := func() [4]int {
		db, err := openDB(filepath.Join(t.TempDir(), "p.sqlite"))
		if err != nil {
			t.Fatal(err)
		}
		defer db.Close()
		if err := seedCompany(db, 3000); err != nil {
			t.Fatal(err)
		}
		if err := seedCompany(db, 3000); err != nil { // a second seed changes nothing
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
	t.Logf("employees=%d history=%d leave_days=%d leave_requests=%d", a[0], a[1], a[2], a[3])
}
