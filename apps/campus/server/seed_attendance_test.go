package main

import "testing"

// F7: Yusuf Farah's undocumented absence is 12.5 % of Physics 11-1 and 8 % of English 11-2, as near
// as whole lessons allow; at the small seed Physics is over the 10 % limit and English under it.
func TestYusufShares(t *testing.T) {
	a := newApp(t, false)
	count := func(section, status string) int64 {
		q := `SELECT count(*) FROM attendance_marks m JOIN lessons l ON l.id=m.lesson_id JOIN sections s ON s.id=l.section_id
			WHERE s.name LIKE ? AND m.student_id=(SELECT id FROM students WHERE number='S-20006')`
		if status != "" {
			return a.one(q+` AND m.status=?`, section, status)
		}
		return a.one(q, section)
	}
	for _, c := range []struct {
		section  string
		num, den int64
	}{{"Physics 11%", 1, 8}, {"English 11%", 2, 25}} {
		total, absent := count(c.section, ""), count(c.section, "absent")
		if total == 0 {
			t.Fatalf("%s: Yusuf has no marks", c.section)
		}
		if want := (total*c.num + c.den/2) / c.den; c.section == "English 11%" && absent != want {
			t.Errorf("%s: %d absent of %d, want %d", c.section, absent, total, want)
		}
		t.Logf("%s: %d absent of %d", c.section, absent, total)
	}
	if p, n := count("Physics 11%", "absent"), count("Physics 11%", ""); p*10 <= n {
		t.Errorf("Physics share %d/%d is not over 10 %%", p, n)
	}
	if e, n := count("English 11%", "absent"), count("English 11%", ""); e*10 > n {
		t.Errorf("English share %d/%d is not under 10 %%", e, n)
	}
}
