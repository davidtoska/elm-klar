package main

import (
	"database/sql"
	"fmt"
	"sort"
	"time"
)

// seedOrg adds the organisation reference data to a seeded company (plan 3.4):
// locations, holidays, settings, HR partners and, in the full seed, teams and
// pods below the larger departments so the tree has four levels. Salary bands
// and exchange rates come from migration 5.
func seedOrg(tx *sql.Tx, today time.Time, n int) error {
	if _, err := tx.Exec(backfillLocationsSQL); err != nil {
		return err
	}
	insert, err := tx.Prepare(`INSERT OR IGNORE INTO holidays(country,day,name_en,name_nb) VALUES(?,?,?,?)`)
	if err != nil {
		return err
	}
	defer insert.Close()
	for year := today.Year() - 1; year <= today.Year()+3; year++ {
		for _, h := range holidaysOf(year) {
			if _, err := insert.Exec(h.country, h.day, h.en, h.nb); err != nil {
				return err
			}
		}
	}
	for key, id := range map[string]int{"hr_fallback_id": 23, "payroll_contact_id": 24, "merit_people_approver_id": 23, "merit_finance_approver_id": 22, "it_contact_id": 26, "ceo_id": 1} {
		if _, err := tx.Exec(`INSERT OR REPLACE INTO settings(key,value) VALUES(?,?)`, key, fmt.Sprint(id)); err != nil {
			return err
		}
	}
	if _, err := tx.Exec(`UPDATE departments SET hr_partner_id=23,updated_at=?`, today.Format(dateLayout)+"T07:00:00Z"); err != nil {
		return err
	}
	if n >= 500 {
		return splitDepartments(tx, today)
	}
	return nil
}

type holiday struct{ country, day, en, nb string }

func easterSunday(year int) time.Time {
	a, b, c := year%19, year/100, year%100
	d, e := b/4, b%4
	f := (b + 8) / 25
	g := (b - f + 1) / 3
	h := (19*a + b - d - g + 15) % 30
	i, k := c/4, c%4
	l := (32 + 2*e + 2*i - h - k) % 7
	m := (a + 11*h + 22*l) / 451
	month := (h + l - 7*m + 114) / 31
	day := (h+l-7*m+114)%31 + 1
	return time.Date(year, time.Month(month), day, 0, 0, 0, 0, time.UTC)
}

// holidaysOf lists the public holidays of Norway, Sweden, Denmark and the United
// Kingdom for any year, computed from Easter; the seed writes four years ahead.
func holidaysOf(year int) []holiday {
	e := easterSunday(year)
	at := func(m time.Month, d int) time.Time { return time.Date(year, m, d, 0, 0, 0, 0, time.UTC) }
	rel := func(days int) time.Time { return e.AddDate(0, 0, days) }
	var out []holiday
	add := func(country string, t time.Time, en, nb string) {
		out = append(out, holiday{country, t.Format(dateLayout), en, nb})
	}
	// the first Monday on or after a day, and the last Monday of a month
	monday := func(t time.Time) time.Time {
		for t.Weekday() != time.Monday {
			t = t.AddDate(0, 0, 1)
		}
		return t
	}
	lastMonday := func(m time.Month) time.Time {
		t := at(m+1, 1).AddDate(0, 0, -1)
		for t.Weekday() != time.Monday {
			t = t.AddDate(0, 0, -1)
		}
		return t
	}
	for _, c := range []string{"NO", "SE", "GB", "DK"} {
		add(c, at(1, 1), "New Year's Day", "Nyttårsdag")
		add(c, rel(-2), "Good Friday", "Langfredag")
		add(c, rel(1), "Easter Monday", "2. påskedag")
		add(c, at(12, 25), "Christmas Day", "1. juledag")
		add(c, at(12, 26), "Boxing Day", "2. juledag")
	}
	for _, c := range []string{"NO", "SE", "DK"} {
		add(c, rel(0), "Easter Sunday", "1. påskedag")
		add(c, rel(39), "Ascension Day", "Kristi himmelfartsdag")
		add(c, rel(49), "Whit Sunday", "1. pinsedag")
	}
	for _, c := range []string{"NO", "SE"} {
		add(c, at(5, 1), "Labour Day", "Arbeidernes dag")
	}
	for _, c := range []string{"NO", "DK"} {
		add(c, rel(-3), "Maundy Thursday", "Skjærtorsdag")
		add(c, rel(50), "Whit Monday", "2. pinsedag")
	}
	add("NO", at(5, 17), "Constitution Day", "Grunnlovsdagen")
	add("SE", at(1, 6), "Epiphany", "Trettondedag jul")
	add("SE", at(6, 6), "National Day", "Nasjonaldag")
	midsummer := at(6, 19)
	for midsummer.Weekday() != time.Friday {
		midsummer = midsummer.AddDate(0, 0, 1)
	}
	add("SE", midsummer, "Midsummer Eve", "Midsommeraften")
	add("SE", at(12, 24), "Christmas Eve", "Julaften")
	add("GB", monday(at(5, 1)), "Early May bank holiday", "Første mai-fridag")
	add("GB", lastMonday(5), "Spring bank holiday", "Vårfridag")
	add("GB", lastMonday(8), "Summer bank holiday", "Sommerfridag")
	return out
}

// splitDepartments gives the larger departments teams (level 3) and the first
// teams pods (level 4), 28 new departments in all, and moves their members.
func splitDepartments(tx *sql.Tx, today time.Time) error {
	type dept struct {
		id      int64
		name    string
		members int
	}
	rows, err := tx.Query(`SELECT d.id,d.name,(SELECT COUNT(*) FROM employees e WHERE e.department_id=d.id) FROM departments d
		WHERE d.parent_id IS NOT NULL AND NOT EXISTS (SELECT 1 FROM departments c WHERE c.parent_id=d.id) ORDER BY 3 DESC,d.id`)
	if err != nil {
		return err
	}
	var big []dept
	for rows.Next() {
		var d dept
		if err := rows.Scan(&d.id, &d.name, &d.members); err != nil {
			rows.Close()
			return err
		}
		if d.members >= 150 {
			big = append(big, d)
		}
	}
	rows.Close()
	stamp := today.Format(dateLayout) + "T07:00:00Z"
	newDept := func(name string, parent int64) (int64, error) {
		res, err := tx.Exec(`INSERT INTO departments(name,parent_id,cost_center,hr_partner_id,updated_at) VALUES(?,?,?,23,?)`, name, parent, fmt.Sprintf("CC%03d", 300+len(name)), stamp)
		if err != nil {
			return 0, err
		}
		return res.LastInsertId()
	}
	var teams []dept
	created := 0
	for _, d := range big {
		k := max(2, d.members/110)
		var ids []int64
		for i := 1; i <= k && created < 22; i++ {
			id, err := newDept(fmt.Sprintf("%s Team %d", d.name, i), d.id)
			if err != nil {
				return err
			}
			ids = append(ids, id)
			teams = append(teams, dept{id, fmt.Sprintf("%s Team %d", d.name, i), d.members / k})
			created++
		}
		if len(ids) == 0 {
			continue
		}
		// everyone but the named people, the head and the leads moves into a team
		mem, err := tx.Query(`SELECT e.id FROM employees e WHERE e.department_id=? AND e.id>28 AND e.id<>COALESCE((SELECT head_id FROM departments WHERE id=?),0)
			AND NOT EXISTS (SELECT 1 FROM employees c WHERE c.manager_id=e.id) ORDER BY e.id`, d.id, d.id)
		if err != nil {
			return err
		}
		var members []int64
		for mem.Next() {
			var id int64
			if err := mem.Scan(&id); err != nil {
				mem.Close()
				return err
			}
			members = append(members, id)
		}
		mem.Close()
		for i, id := range members {
			if _, err := tx.Exec(`UPDATE employees SET department_id=? WHERE id=?`, ids[i%len(ids)], id); err != nil {
				return err
			}
		}
	}
	sort.SliceStable(teams, func(i, j int) bool { return teams[i].members > teams[j].members })
	pods := 0
	for _, t := range teams {
		for _, letter := range []string{"A", "B"} {
			if created+pods >= 28 {
				break
			}
			pod, err := newDept(fmt.Sprintf("%s Pod %s", t.name, letter), t.id)
			if err != nil {
				return err
			}
			pods++
			if _, err := tx.Exec(`UPDATE employees SET department_id=? WHERE id IN (SELECT id FROM employees WHERE department_id=? AND id>28 AND id%6=? AND NOT EXISTS (SELECT 1 FROM employees c WHERE c.manager_id=employees.id))`,
				pod, t.id, map[string]int{"A": 0, "B": 1}[letter]); err != nil {
				return err
			}
		}
	}
	return nil
}
