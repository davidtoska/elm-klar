package main

import (
	"fmt"
	"math/rand/v2"
	"sort"
	"strings"
	"time"
)

// seedRecords gives every seeded employee job and pay records that end in the
// snapshot columns, plus the personal data, contacts, work patterns, leavers and
// the access log of plan 3.4 and its named people.

type seedPerson struct {
	id                   int64
	hire                 time.Time
	status               string
	dept, manager, locID int64
	deptName, title      string
	etype, location      string
	currency, first      string
	bonus                int
	hasReports           bool
	family, workDays     string
	level, fte, notice   int
	salary               int
	gender, term, reason string
}

var familyOfDept = [][2]string{{"Platform", "engineering"}, {"Product Engineering", "engineering"}, {"Engineering", "engineering"}, {"Data", "engineering"},
	{"Sales", "sales"}, {"Customer Support", "support"}, {"Customer Success", "support"}, {"Logistics", "operations"}, {"Facilities", "operations"},
	{"Operations", "operations"}, {"Finance", "finance"}, {"People", "people"}, {"Marketing", "product"}, {"Legal", "operations"}, {"Security", "operations"}, {"Executive", "operations"}}

func familyOf(dept, title string) string {
	if strings.Contains(title, "Designer") {
		return "design"
	}
	for _, f := range familyOfDept {
		if strings.HasPrefix(dept, f[0]) {
			return f[1]
		}
	}
	return "operations"
}

func seedRecords(tx *seedTx, today time.Time, n int) error {
	r := rand.New(rand.NewPCG(20260101, 8))
	bands := newStmtCache(tx)
	defer bands.Close()
	if err := seedNamed(tx, today); err != nil {
		return err
	}
	rows, err := tx.Query(`SELECT e.id,e.hire_date,e.status,e.department_id,d.name,COALESCE(e.manager_id,0),e.title,e.employment_type,COALESCE(e.location_id,0),e.location,e.currency,e.bonus_percent,e.first_name,
		EXISTS(SELECT 1 FROM employees c WHERE c.manager_id=e.id) FROM employees e JOIN departments d ON d.id=e.department_id ORDER BY e.id`)
	if err != nil {
		return err
	}
	var people []*seedPerson
	for rows.Next() {
		p := &seedPerson{}
		var hire string
		if err := rows.Scan(&p.id, &hire, &p.status, &p.dept, &p.deptName, &p.manager, &p.title, &p.etype, &p.locID, &p.location, &p.currency, &p.bonus, &p.first, &p.hasReports); err != nil {
			rows.Close()
			return err
		}
		p.hire, _ = time.Parse(dateLayout, hire)
		people = append(people, p)
	}
	rows.Close()
	day := func(offset int) time.Time { return today.AddDate(0, 0, offset) }
	fmtd := func(t time.Time) string { return t.Format(dateLayout) }
	weights := []int{10, 22, 28, 20, 12, 6, 2}

	// Attributes: family, level, pay inside the band, work pattern, leavers.
	for _, p := range people {
		p.family = familyOf(p.deptName, p.title)
		roll, level := r.IntN(100), 1
		for acc := 0; level < 7; level++ {
			if acc += weights[level-1]; roll < acc {
				break
			}
		}
		if strings.HasPrefix(p.title, "Senior ") || strings.HasPrefix(p.title, "Lead ") {
			level = min(7, level+1)
		}
		if strings.HasPrefix(p.title, "Junior ") {
			level = max(1, level-1)
		}
		if p.hasReports || strings.HasPrefix(p.title, "Head of") {
			level = max(level, 5)
		}
		if p.id == 1 {
			level = 7
		}
		p.level, p.fte, p.workDays, p.notice = level, 100, "12345", 3
		if level <= 2 {
			p.notice = 1
		}
		if p.id > 28 && r.IntN(100) < 8 {
			p.workDays = []string{"123", "1234", "135"}[r.IntN(3)]
			p.fte = len(p.workDays) * 20
		}
		switch g := r.IntN(100); {
		case g < 48:
			p.gender = "f"
		case g < 96:
			p.gender = "m"
		case g < 98:
			p.gender = "x"
		}
		cur := p.currency
		_, _, mid, _, ok := bandFor(bands, p.family, p.level, cur)
		if !ok {
			mid = 60000000
		}
		factor := 90 + r.IntN(21)
		if r.IntN(100) < 3 {
			factor = []int{78, 124}[r.IntN(2)]
		}
		if p.level >= 5 && p.gender == "f" {
			factor = factor * 95 / 100
		}
		p.salary = mid * factor / 100
		switch p.id {
		case 4:
			p.salary = 0
		case 7:
			p.workDays, p.fte = "123", 60
		case 10:
			p.level, p.family = 4, "engineering"
			_, _, mid, _, _ := bandFor(bands, "engineering", 4, cur)
			p.salary = mid * 102 / 100
		case 11:
			p.level, p.family = 3, "engineering"
			_, _, _, hi, _ := bandFor(bands, "engineering", 3, "NOK")
			p.salary = hi * 96 / 100
		}
	}
	// Leavers: terminated people get a last day in the last 24 months; some active
	// people are leaving (the first one next week).
	hasState := map[string]int{}
	for _, p := range people {
		if p.status == "terminated" {
			lo := p.hire.AddDate(0, 0, 30)
			if floor := day(-730); lo.Before(floor) {
				lo = floor
			}
			if span := int(day(-1).Sub(lo).Hours() / 24); span < 0 {
				p.status = "active"
			} else {
				p.term, p.reason = fmtd(lo.AddDate(0, 0, r.IntN(span+1))), terminationReasons[r.IntN(len(terminationReasons))]
			}
		}
	}
	var eligible []*seedPerson
	for _, p := range people {
		if p.id > 28 && p.status == "active" && !p.hasReports && p.hire.Before(day(-60)) {
			eligible = append(eligible, p)
		}
	}
	leaving := 1
	if n >= 500 {
		leaving = 10
	}
	for i := 0; i < leaving && i < len(eligible); i++ {
		p := eligible[(i*len(eligible)/leaving+3)%len(eligible)]
		p.term, p.reason = fmtd(day(7+i*5)), terminationReasons[i%len(terminationReasons)]
	}
	for _, p := range people {
		hasState[p.status]++
	}
	forced := func(status string, skip int) {
		if hasState[status] > 0 {
			return
		}
		for i := len(eligible) - 1 - skip; i >= 0; i-- {
			if p := eligible[i]; p.term == "" {
				p.status = status
				if status == "terminated" {
					p.term, p.reason = fmtd(day(-40)), "resignation"
				}
				return
			}
		}
	}
	forced("on_leave", 0)
	forced("terminated", 1)
	upd, err := tx.Prepare(`UPDATE employees SET job_family=?,level=?,salary_minor=?,fte_percent=?,work_days=?,probation_end=?,notice_months=?,gender=?,national_id=?,bank_account=?,private_phone=?,preferred_name=?,
		termination_date=?,termination_reason=?,status=? WHERE id=?`)
	if err != nil {
		return err
	}
	defer upd.Close()
	for _, p := range people {
		probation := ""
		if p.hire.After(day(-180)) {
			probation = fmtd(p.hire.AddDate(0, 0, 180))
		}
		preferred := ""
		if r.IntN(100) < 10 && len(p.first) > 4 {
			preferred = p.first[:4]
		}
		natID := fmt.Sprintf("%02d%02d%02d%05d", 1+r.IntN(28), 1+r.IntN(12), 62+r.IntN(40)%100, r.IntN(100000))
		bank := bankAccount(fmt.Sprintf("%04d%02d%05d", 1000+r.IntN(9000), r.IntN(100), r.IntN(100000)))
		phone := fmt.Sprintf("+47 4%02d %02d %03d", r.IntN(100), r.IntN(100), r.IntN(1000))
		if _, err := upd.Exec(p.family, p.level, p.salary, p.fte, p.workDays, probation, p.notice, p.gender, natID, bank, phone, preferred, p.term, p.reason, p.status, p.id); err != nil {
			return err
		}
	}
	if _, err := tx.Exec(`UPDATE employees SET phone='',address='',birth_date='',private_phone='',preferred_name='',gender='',national_id='',bank_account='',probation_end='',
		emergency_name='',emergency_phone='',emergency_relation='',bonus_percent=0 WHERE id=3`); err != nil {
		return err
	}
	p3 := people[2]
	p3.bonus = 0

	// Record chains.
	insJob, err := tx.Prepare(`INSERT INTO employment_records(employee_id,effective_from,effective_to,department_id,title,job_family,level,manager_id,location_id,employment_type,fte_percent,work_days,reason,note,created_by,created_at)
		VALUES(?,?,?,?,?,?,?,?,?,?,?,?,?,?,?,?)`)
	if err != nil {
		return err
	}
	defer insJob.Close()
	insPay, err := tx.Prepare(`INSERT INTO compensation_records(employee_id,effective_from,effective_to,salary_minor,currency,bonus_percent,band_id,reason,note,created_by,created_at)
		VALUES(?,?,?,?,?,?,?,?,?,?,?)`)
	if err != nil {
		return err
	}
	defer insPay.Close()
	insHistory, err := tx.Prepare(insertHistorySQL)
	if err != nil {
		return err
	}
	defer insHistory.Close()
	// The history says what the records say: the change on the day it took effect. Records that
	// start after today have not happened yet.
	happened := func(p *seedPerson, on time.Time, actor, field, old, next string) error {
		if on.After(today) || old == next {
			return nil
		}
		_, err := insHistory.Exec(p.id, fmtd(on)+"T09:00:00Z", actor, field, old, next)
		return err
	}
	// stamp is when a record was made: on its first day, or yesterday for one that is ahead.
	stamp := func(on time.Time) string {
		if !on.Before(today) {
			on = day(-1)
		}
		return fmtd(on) + "T09:00:00Z"
	}
	type payDay struct {
		emp  int64
		from time.Time
	}
	var recentPay []payDay
	for _, p := range people {
		jobExtra := []int{0, 0, 0, 0, 1, 1, 1, 1, 2, 2, 3}[r.IntN(11)]
		payExtra := []int{0, 0, 1, 1, 1, 2, 2, 2, 3, 3}[r.IntN(10)]
		if p.id == 5 {
			jobExtra = 8
		}
		realEnd := today
		if p.term != "" {
			realEnd, _ = time.Parse(dateLayout, p.term)
		}
		// dates: k change days between hire+30 and the end, at least 30 days apart
		dates := func(k int, lo time.Time) []time.Time {
			span := int(realEnd.Sub(lo).Hours()/24) - 30
			for k > 0 && span < 35*k {
				k--
			}
			var out []time.Time
			for i := 1; i <= k; i++ {
				out = append(out, lo.AddDate(0, 0, 30+span*i/(k+1)+r.IntN(5)))
			}
			return out
		}
		jd, pd := dates(jobExtra, p.hire), dates(payExtra, p.hire)
		titleBefore := func(back int) string {
			t := strings.TrimPrefix(strings.TrimPrefix(p.title, "Senior "), "Lead ")
			if back == 1 && t != p.title {
				return t
			}
			return "Junior " + strings.TrimPrefix(t, "Junior ")
		}
		reasonAt := func(i int) string {
			if i%7 == 6 {
				return "transfer"
			}
			if i%9 == 8 {
				return "contract"
			}
			return "promotion"
		}
		k := len(jd)
		titleWas, levelWas := "", 0
		starts := append([]time.Time{p.hire}, jd...)
		for j := 0; j <= k; j++ {
			back := k - j
			level, title, reason := max(1, p.level-back), p.title, "hire"
			if back > 0 {
				title = titleBefore(back)
			}
			if j > 0 {
				reason = reasonAt(j)
			}
			if reason == "transfer" || reason == "contract" {
				level, title = max(1, p.level-max(0, back-1)), p.title
			}
			if titleWas == p.title { // nobody goes back to the title they had before
				title = p.title
			}
			level = max(level, levelWas)
			var to any
			if j < k {
				to = fmtd(starts[j+1].AddDate(0, 0, -1))
			}
			created := stamp(starts[j])
			by := int64(23)
			if j == 0 {
				by = 0
			}
			if p.term != "" && j == k {
				to = p.term
			}
			if _, err := insJob.Exec(p.id, fmtd(starts[j]), to, p.dept, title, p.family, level, nullable(p.manager), nullable(p.locID), p.etype, p.fte, p.workDays, reason, "", by, created); err != nil {
				return err
			}
			if j == 0 {
				err = happened(p, starts[0], "System", "created", "", title)
			} else if err = happened(p, starts[j], "Kari Moen", "title", titleWas, title); err == nil {
				err = happened(p, starts[j], "Kari Moen", "level", fmt.Sprint(levelWas), fmt.Sprint(level))
			}
			if err != nil {
				return err
			}
			titleWas, levelWas = title, level
		}
		if p.term != "" {
			after := dayAfter(p.term)
			if _, err := insJob.Exec(p.id, after, nil, p.dept, p.title, p.family, p.level, nullable(p.manager), nullable(p.locID), p.etype, p.fte, p.workDays, "termination", "", int64(23), stamp(realEnd)); err != nil {
				return err
			}
		}
		pk := len(pd)
		pstarts := append([]time.Time{p.hire}, pd...)
		for j := 0; j <= pk; j++ {
			sal, reason := p.salary*(100-4*(pk-j))/100, "hire"
			if j > 0 {
				reason = []string{"merit", "merit", "market", "promotion"}[(j+int(p.id))%4]
			}
			var to any
			if j < pk {
				to = fmtd(pstarts[j+1].AddDate(0, 0, -1))
			}
			band := nullable(0)
			if id, _, _, _, ok := bandFor(bands, p.family, p.level, p.currency); ok && j == pk {
				band = id
			}
			by := int64(24)
			if j == 0 {
				by = 0
			} else if d := pstarts[j]; d.After(day(-300)) {
				recentPay = append(recentPay, payDay{p.id, d})
			}
			if _, err := insPay.Exec(p.id, fmtd(pstarts[j]), to, sal, p.currency, p.bonus, band, reason, "", by, stamp(pstarts[j])); err != nil {
				return err
			}
			if j > 0 {
				if err := happened(p, pstarts[j], "Erik Lindqvist", "salary", fmt.Sprint(p.salary*(100-4*(pk-j+1))/100), fmt.Sprint(sal)); err != nil {
					return err
				}
			}
		}
	}
	if err := seedLongHistory(tx, today); err != nil {
		return err
	}
	if err := seedScheduled(tx, today, people, n); err != nil {
		return err
	}
	if err := seedContactsAndAccess(tx, today, n, r, func() []any {
		out := []any{}
		for _, d := range recentPay {
			out = append(out, d.emp, fmtd(d.from))
		}
		return out
	}()); err != nil {
		return err
	}
	_, err = tx.Exec(`INSERT OR REPLACE INTO meta(key,value) VALUES('rolled_to',?)`, fmtd(today))
	return err
}

// seedScheduled adds promotions that start after today: the named Ingrid on the
// first of next month, and about 1 in 90 of the others.
func seedScheduled(tx *seedTx, today time.Time, people []*seedPerson, n int) error {
	next := time.Date(today.Year(), today.Month()+1, 1, 0, 0, 0, 0, time.UTC)
	made := today.AddDate(0, 0, -1).Format(dateLayout) + "T09:00:00Z"
	for _, p := range people {
		if p.id != 10 && !(p.id > 28 && p.id%91 == 7 && p.status == "active" && p.term == "" && p.hire.Before(today.AddDate(0, 0, -90))) {
			continue
		}
		from := next
		if p.id != 10 {
			from = today.AddDate(0, 0, 5+int(p.id)%50)
		}
		day, before := from.Format(dateLayout), from.AddDate(0, 0, -1).Format(dateLayout)
		if _, err := tx.Exec(`UPDATE employment_records SET effective_to=? WHERE employee_id=? AND effective_to IS NULL`, before, p.id); err != nil {
			return err
		}
		if _, err := tx.Exec(`INSERT INTO employment_records(employee_id,effective_from,effective_to,department_id,title,job_family,level,manager_id,location_id,employment_type,fte_percent,work_days,reason,note,created_by,created_at)
			SELECT employee_id,?,NULL,department_id,'Senior '||REPLACE(title,'Senior ',''),job_family,MIN(7,level+1),manager_id,location_id,employment_type,fte_percent,work_days,'promotion','Scheduled promotion',23,?
			FROM employment_records WHERE employee_id=? AND effective_to=?`, day, made, p.id, before); err != nil {
			return err
		}
		if p.salary > 0 {
			if _, err := tx.Exec(`UPDATE compensation_records SET effective_to=? WHERE employee_id=? AND effective_to IS NULL`, before, p.id); err != nil {
				return err
			}
			if _, err := tx.Exec(`INSERT INTO compensation_records(employee_id,effective_from,effective_to,salary_minor,currency,bonus_percent,band_id,reason,note,created_by,created_at)
				SELECT employee_id,?,NULL,salary_minor*106/100,currency,bonus_percent,band_id,'promotion','Scheduled promotion',24,? FROM compensation_records WHERE employee_id=? AND effective_to=?`,
				day, made, p.id, before); err != nil {
				return err
			}
		}
	}
	return nil
}

// seedNamed sets the named people of plan 3.4 that need more than a record chain.
func seedNamed(tx *seedTx, today time.Time) error {
	steps := []struct {
		sql  string
		args []any
	}{
		{`UPDATE employees SET first_name=?,last_name=? WHERE id=1`, []any{strings.Repeat("Maximilian-", 6)[:60], strings.Repeat("Langnavn", 8)[:59]}},
		{`UPDATE employees SET first_name='Siân',last_name='O''Brien-Åsheim' WHERE id=2`, nil},
		{`UPDATE employees SET first_name='Ingrid',last_name='Nygaard' WHERE id=10`, nil},
		{`UPDATE employees SET first_name='Jonas',last_name='Berg' WHERE id=11`, nil},
		{`UPDATE employees SET birth_date=? WHERE id=6`, []any{today.AddDate(-61, -2, 0).Format(dateLayout)}},
		{`UPDATE employees SET hire_date=? WHERE id=5 AND hire_date>?`, []any{today.AddDate(0, 0, -3000).Format(dateLayout), today.AddDate(0, 0, -3000).Format(dateLayout)}},
	}
	for _, s := range steps {
		if _, err := tx.Exec(s.sql, s.args...); err != nil {
			return err
		}
	}
	return nil
}

// seedLongHistory fills the history of number 10005 up to 210 rows: phone and address in turn,
// each from the value before it, the last ones to the values of today.
func seedLongHistory(tx *seedTx, today time.Time) error {
	var phone, address string
	if err := tx.QueryRow(`SELECT phone,address FROM employees WHERE id=5`).Scan(&phone, &address); err != nil {
		return err
	}
	rows := 210 - count(tx, `SELECT COUNT(*) FROM history WHERE employee_id=5`)
	value := func(i int) (string, string) {
		if i%2 == 1 {
			if i+2 >= rows {
				return "address", address
			}
			return "address", fmt.Sprintf("Storgata %d, 0150 Oslo", i+2)
		}
		if i+2 >= rows {
			return "phone", phone
		}
		return "phone", fmt.Sprintf("+47 401 %02d %03d", (i+2)%100, i+2)
	}
	for i := 0; i < rows; i++ {
		_, old := value(i - 2)
		field, next := value(i)
		at := today.AddDate(0, 0, -3000+i*14).Format(dateLayout) + "T10:00:00Z"
		if _, err := tx.Exec(insertHistorySQL, 5, at, "Kari Moen", field, old, next); err != nil {
			return err
		}
	}
	return nil
}

// seedContactsAndAccess writes the emergency contacts and the access log.
func seedContactsAndAccess(tx *seedTx, today time.Time, n int, r *rand.Rand, pay []any) error {
	if _, err := tx.Exec(`INSERT INTO emergency_contacts(employee_id,position,name,relation,phone)
		SELECT e.id,1,e.emergency_name,e.emergency_relation,e.emergency_phone FROM employees e WHERE e.emergency_name<>''`); err != nil {
		return err
	}
	second := 54
	if n < 500 {
		second = 6
	}
	rows, err := tx.Query(`SELECT employee_id,name FROM emergency_contacts WHERE position=1 AND employee_id>28 ORDER BY employee_id`)
	if err != nil {
		return err
	}
	type c struct {
		id   int64
		name string
	}
	var firsts []c
	for rows.Next() {
		var x c
		if err := rows.Scan(&x.id, &x.name); err != nil {
			rows.Close()
			return err
		}
		firsts = append(firsts, x)
	}
	rows.Close()
	for _, x := range firsts {
		if r.IntN(100) < second {
			if _, err := tx.Exec(`INSERT INTO emergency_contacts(employee_id,position,name,relation,phone) VALUES(?,2,?,?,?)`, x.id,
				firstNames[r.IntN(len(firstNames))]+" "+lastNames[r.IntN(len(lastNames))], []string{"Parent", "Sibling", "Friend"}[r.IntN(3)], fmt.Sprintf("+47 9%02d %02d %03d", r.IntN(100), r.IntN(100), r.IntN(1000))); err != nil {
				return err
			}
		}
	}
	// access log: HR (23) and payroll (24) look at pay around the days it changed
	want := 9000
	if n < 500 {
		want = 40
	}
	var picks []struct {
		emp  int64
		from string
	}
	for i := 0; i+1 < len(pay); i += 2 {
		picks = append(picks, struct {
			emp  int64
			from string
		}{pay[i].(int64), pay[i+1].(string)})
	}
	sort.Slice(picks, func(i, j int) bool { return picks[i].emp < picks[j].emp })
	if len(picks) == 0 {
		picks = append(picks, struct {
			emp  int64
			from string
		}{20, today.AddDate(0, 0, -30).Format(dateLayout)})
	}
	for i := 0; i < want; i++ {
		p := picks[r.IntN(len(picks))]
		from, _ := time.Parse(dateLayout, p.from)
		d := from.AddDate(0, 0, r.IntN(5))
		if d.After(today) {
			d = today
		}
		if _, err := tx.Exec(`INSERT OR IGNORE INTO access_log(viewer_id,employee_id,grp,day) VALUES(?,?,'compensation',?)`, 23+int64(i%2), p.emp, d.Format(dateLayout)); err != nil {
			return err
		}
	}
	return nil
}

// bankAccount turns eleven drawn digits into a Norwegian account number whose last
// digit is the modulus 11 check digit, written 1234.56.78901, so the edit form's
// bank account field accepts the seeded value. No extra random draw is made.
func bankAccount(digits string) string {
	d := []byte(digits[:10])
	weights := []int{5, 4, 3, 2, 7, 6, 5, 4, 3, 2}
	for {
		sum := 0
		for i, w := range weights {
			sum += int(d[i]-'0') * w
		}
		check := (11 - sum%11) % 11
		if check < 10 {
			acc := string(d) + string(rune('0'+check))
			return acc[:4] + "." + acc[4:6] + "." + acc[6:]
		}
		d[9] = '0' + (d[9]-'0'+1)%10
	}
}
