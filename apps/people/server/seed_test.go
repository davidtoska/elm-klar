package main

import (
	"fmt"
	"path/filepath"
	"strings"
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
	rows, err := db.Query(`SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' AND name NOT IN ('schema_migrations','users','klar_sessions','klar_idempotency') ORDER BY name`)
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
		if a.inactive && r.status != 401 || !a.inactive && r.status != 200 {
			t.Fatalf("%s: sign in answered %d", a.key, r.status)
		}
	}
	list := (&client{t: t, base: ts.URL}).get("/api/demo-users")
	if list.status != 200 || len(list.raw) < 100 {
		t.Fatalf("demo users: %d %s", list.status, list.raw)
	}
}

// The plan (people.md 3.x seed table) has 3 650 people: 3 000 active, 40 starting, 610 who left.
func TestFullSeedSizeAndDeterminism(t *testing.T) {
	if testing.Short() {
		t.Skip("the full seed takes about 6 to 15 seconds")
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
	if a[0] != 3650 || a[1] < 10000 || a[2] < 10000 || a[3] < 3000 {
		t.Fatalf("unexpected sizes employees=%d history=%d leave_days=%d requests=%d", a[0], a[1], a[2], a[3])
	}
}

func TestSmallSeedHasEveryStatusAndEdgeCase(t *testing.T) {
	s, _ := newTestServer(t, smallSeed.employees)
	today := s.today()
	states := map[string]int{}
	rows, err := s.db.Query(employeeSelect)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var e employeeRecord
		if err := e.scan(rows); err != nil {
			t.Fatal(err)
		}
		states[e.state(today)]++
	}
	rows.Close()
	for _, st := range []string{"active", "starting", "leaving", "terminated", "on_leave"} {
		if states[st] == 0 {
			t.Errorf("no employee is %s: %v", st, states)
		}
	}
	checks := map[string]string{
		"a decision in the audit log":     `SELECT COUNT(*)>0 FROM klar_audit WHERE entity='leave' AND action='approve' AND summary LIKE 'Approved the vacation leave of %'`,
		"a name of 120 characters":        `SELECT COUNT(*) FROM employees WHERE id=1 AND length(first_name)+1+length(last_name)=120`,
		"Siân O'Brien-Åsheim":             `SELECT COUNT(*) FROM employees WHERE id=2 AND first_name='Siân' AND last_name='O''Brien-Åsheim'`,
		"every optional field empty":      `SELECT COUNT(*) FROM employees WHERE id=3 AND phone='' AND address='' AND birth_date='' AND private_phone='' AND gender='' AND national_id='' AND bank_account='' AND (SELECT COUNT(*) FROM emergency_contacts WHERE employee_id=3)=0`,
		"unpaid observer, salary 0":       `SELECT COUNT(*) FROM employees WHERE id=4 AND salary_minor=0`,
		"210 history rows, 9 job records": `SELECT COUNT(*) FROM employees WHERE id=5 AND (SELECT COUNT(*) FROM history WHERE employee_id=5)=210 AND (SELECT COUNT(*) FROM employment_records WHERE employee_id=5)=9`,
		"aged 61":                         `SELECT COUNT(*) FROM employees WHERE id=6 AND birth_date<=date('2026-12-01','-61 years') AND birth_date>date('2026-12-01','-62 years')`,
		"works Monday to Wednesday":       `SELECT COUNT(*) FROM employees WHERE id=7 AND work_days='123'`,
		"London employee":                 `SELECT COUNT(*) FROM employees WHERE id=8 AND location='London' AND currency='GBP' AND country='GB'`,
		"an email of one's own":           `SELECT COUNT(*)=4 FROM employees WHERE id||email IN ('1maximilian.langnavn@northwind.example','2sian.obrien-asheim@northwind.example','10ingrid.nygaard@northwind.example','11jonas.berg@northwind.example')`,
		"Ingrid writes her own history":   `SELECT COUNT(*)=0 FROM history h JOIN employees e ON e.id=h.employee_id WHERE h.employee_id IN (1,2,10,11) AND h.field='phone' AND h.actor<>e.first_name||' '||e.last_name`,
		"nobody is ill in the future":     `SELECT COUNT(*)=0 FROM leave_requests WHERE kind='sick' AND start_date>'2026-12-01'`,
		"a promotion scheduled":           `SELECT COUNT(*) FROM employment_records WHERE employee_id=10 AND effective_from='2027-01-01' AND reason='promotion'`,
		"Ingrid's pay inside her band":    `SELECT COUNT(*) FROM employees e JOIN salary_bands b ON b.job_family=e.job_family AND b.level=e.level AND b.currency=e.currency WHERE e.id=10 AND e.level=4 AND e.title='Software Engineer' AND e.salary_minor*106/100 BETWEEN b.min_minor AND b.max_minor`,
		"4 % under the band maximum":      `SELECT COUNT(*) FROM employees e JOIN salary_bands b ON b.job_family=e.job_family AND b.level=e.level AND b.currency=e.currency WHERE e.id=11 AND e.level=3 AND e.salary_minor=b.max_minor*96/100`,
		"a deputy-free hr partner":        `SELECT COUNT(*) FROM departments WHERE hr_partner_id=23 AND name='Platform'`,
		"settings":                        `SELECT COUNT(*) FROM settings WHERE (key='hr_fallback_id' AND value='23') OR (key='payroll_contact_id' AND value='24')`,
		"an access-log row":               `SELECT COUNT(*) FROM access_log`,
		"newhire starts in 9 days":        `SELECT COUNT(*) FROM employees WHERE id=27 AND hire_date=date(?, '+9 days')`,
		"holidays of three countries":     `SELECT COUNT(DISTINCT country) FROM holidays`,
		"six or more locations":           `SELECT COUNT(*) FROM locations`,
	}
	for name, q := range checks {
		args := []any{}
		if name == "newhire starts in 9 days" {
			args = append(args, today)
		}
		n := count(s.db, q, args...)
		want := 1
		switch name {
		case "an access-log row":
			if n < 1 {
				t.Errorf("%s: %d", name, n)
			}
			continue
		case "settings":
			want = 2
		case "holidays of three countries":
			want = 4 // NO, SE, DK, GB
		case "six or more locations":
			if n < 6 {
				t.Errorf("%s: %d", name, n)
			}
			continue
		}
		if n != want {
			t.Errorf("%s: %d, want %d", name, n, want)
		}
	}
	if n := count(s.db, `SELECT COUNT(*) FROM delegations WHERE from_date<=? AND to_date>=?`, today, today); n < 3 {
		t.Errorf("%d delegations hold today, want 3", n)
	}
	if count(s.db, `SELECT COUNT(*) FROM approval_approvers WHERE escalated=1`) == 0 {
		t.Error("no escalated approval step")
	}
	if n := count(s.db, `SELECT COUNT(*) FROM emergency_contacts`); n < 30 || n > 120 {
		t.Errorf("emergency contacts: %d", n)
	}
}

func TestSeededBankAccountsPassTheCheckDigit(t *testing.T) {
	s, _ := newTestServer(t, smallSeed.employees)
	rows, err := s.db.Query(`SELECT bank_account FROM employees WHERE bank_account<>''`)
	if err != nil {
		t.Fatal(err)
	}
	defer rows.Close()
	n := 0
	for rows.Next() {
		var acc string
		if err := rows.Scan(&acc); err != nil {
			t.Fatal(err)
		}
		digits := strings.ReplaceAll(acc, ".", "")
		sum := 0
		for i, w := range []int{5, 4, 3, 2, 7, 6, 5, 4, 3, 2, 1} {
			sum += int(digits[i]-'0') * w
		}
		if len(digits) != 11 || sum%11 != 0 {
			t.Errorf("%s fails the modulus 11 check", acc)
		}
		n++
	}
	if n == 0 {
		t.Fatal("no seeded bank accounts")
	}
}

// The seed writes with the foreign keys off: every reference in it must hold all the same,
// and the connections are as they were afterwards.
func TestSeedReferencesHold(t *testing.T) {
	s, _ := newTestServer(t, smallSeed.employees)
	rows, err := s.db.Query(`PRAGMA foreign_key_check`)
	if err != nil {
		t.Fatal(err)
	}
	for rows.Next() {
		var table, parent string
		var row, key any
		if err := rows.Scan(&table, &row, &parent, &key); err != nil {
			t.Fatal(err)
		}
		t.Errorf("row %v of %s points at nothing in %s", row, table, parent)
	}
	rows.Close()
	var mode string
	if err := s.db.QueryRow(`PRAGMA journal_mode`).Scan(&mode); err != nil || mode != "wal" {
		t.Errorf("the journal mode is %s", mode)
	}
	if n := count(s.db, `PRAGMA foreign_keys`); n != 1 {
		t.Error("the foreign keys are off after the seed")
	}
}
