package main

import (
	"fmt"
	"strconv"
	"strings"
)

func round50(x int) int { return (x + 25) / 50 * 50 }

// entitlementC is what the grant function posts for a year: the policy's annual
// amount, plus the extra from the year the person turns the age, scaled by the
// work pattern (days per week out of five), pro rata by remaining whole months in
// the hire year, rounded to a half day.
func entitlementC(e *leaveEmployee, p *leavePolicy, year int) int {
	if p.Method == "none" {
		return 0
	}
	hire, ok := parseDate(e.HireDate)
	if ok && hire.Year() > year {
		return 0
	}
	base := p.AnnualC
	if birth, ok := parseDate(e.BirthDate); ok && p.ExtraFromAge > 0 && year-birth.Year() >= p.ExtraFromAge {
		base += p.ExtraC
	}
	base = base * min(len(e.WorkDays), 7) / 5
	if ok && hire.Year() == year {
		months := 12 - int(hire.Month())
		if hire.Day() == 1 {
			months++
		}
		base = base * months / 12
	}
	return round50(base)
}

// accrualC is the monthly accrual of month m (1-12): a twelfth rounded down, and
// December takes the remainder.
func accrualC(annual, m int) int {
	if m == 12 {
		return annual - 11*(annual/12)
	}
	return annual / 12
}

// accruedThrough is the cumulative accrual up to and including month m.
func accruedThrough(annual, m int) int {
	total := 0
	for i := 1; i <= m; i++ {
		total += accrualC(annual, i)
	}
	return total
}

type workDay struct {
	Day   string `json:"day"`
	PartC int    `json:"partC"`
}

type holidayHit struct {
	Day    string `json:"day"`
	NameEn string `json:"nameEn"`
	NameNb string `json:"nameNb"`
}

// workingDays lists the days of a range that the person works (by the work
// pattern of the job record that covers each day) and that are no public holiday
// in their country. A half day at either end counts 50.
func workingDays(db DB, e *leaveEmployee, from, to string, halfStart, halfEnd bool) ([]workDay, []holidayHit, error) {
	if _, ok := parseDate(from); !ok {
		return nil, nil, nil
	}
	if _, ok := parseDate(to); !ok || to < from {
		return nil, nil, nil
	}
	hol, err := holidaysIn(db, e.Country, from, to)
	if err != nil {
		return nil, nil, err
	}
	spans, err := patternsIn(db, e.ID, from, to)
	if err != nil {
		return nil, nil, err
	}
	days, inside := countDays(e, hol, spans, from, to, halfStart, halfEnd)
	return days, inside, nil
}

// holidaysIn are the public holidays of a country in a range, by day.
func holidaysIn(db DB, country, from, to string) (map[string]holidayHit, error) {
	hol := map[string]holidayHit{}
	rows, err := db.Query(`SELECT day,name_en,name_nb FROM holidays WHERE country=? AND day>=? AND day<=?`, country, from, to)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var h holidayHit
		if err := rows.Scan(&h.Day, &h.NameEn, &h.NameNb); err != nil {
			return nil, err
		}
		hol[h.Day] = h
	}
	return hol, rows.Err()
}

// patternSpan is the work pattern of a person between two days.
type patternSpan struct{ from, to, days string }

func patternsIn(db DB, employee int64, from, to string) ([]patternSpan, error) {
	var spans []patternSpan
	rows, err := db.Query(`SELECT effective_from,COALESCE(effective_to,'9999-12-31'),work_days FROM employment_records WHERE employee_id=? AND cancelled_at IS NULL AND effective_from<=? AND COALESCE(effective_to,'9999-12-31')>=? ORDER BY effective_from`, employee, to, from)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	for rows.Next() {
		var s patternSpan
		if err := rows.Scan(&s.from, &s.to, &s.days); err != nil {
			return nil, err
		}
		spans = append(spans, s)
	}
	return spans, rows.Err()
}

// countDays is the counting itself, over holidays and patterns already read.
func countDays(e *leaveEmployee, hol map[string]holidayHit, spans []patternSpan, from, to string, halfStart, halfEnd bool) ([]workDay, []holidayHit) {
	start, _ := parseDate(from)
	end, _ := parseDate(to)
	patternOn := func(day string) string {
		for _, s := range spans {
			if day >= s.from && day <= s.to {
				return s.days
			}
		}
		return e.WorkDays
	}
	var days []workDay
	var inside []holidayHit
	for d := start; !d.After(end); d = d.AddDate(0, 0, 1) {
		day := d.Format(dateLayout)
		iso := int(d.Weekday())
		if iso == 0 {
			iso = 7
		}
		if !strings.Contains(patternOn(day), strconv.Itoa(iso)) {
			continue
		}
		if h, ok := hol[day]; ok {
			inside = append(inside, h)
			continue
		}
		part := 100
		if (day == from && halfStart) || (day == to && halfEnd) {
			part = 50
		}
		days = append(days, workDay{day, part})
	}
	return days, inside
}

func sumParts(days []workDay) int {
	n := 0
	for _, d := range days {
		n += d.PartC
	}
	return n
}

func byYear(days []workDay) map[int]int {
	out := map[int]int{}
	for _, d := range days {
		y := 0
		fmt.Sscanf(d.Day[:4], "%d", &y)
		out[y] += d.PartC
	}
	return out
}

func wholeDays(amountC int) int { return (amountC + 99) / 100 }

func fmtDays(c int) string {
	if c%100 == 0 {
		return fmt.Sprint(c / 100)
	}
	return fmt.Sprintf("%.1f", float64(c)/100)
}

// fmtDaysNB is fmtDays with the decimal comma of Norwegian.
func fmtDaysNB(c int) string { return strings.Replace(fmtDays(c), ".", ",", 1) }

// dayNB is a day of the API as Norwegian texts write it: 10.06.2026.
func dayNB(iso string) string {
	if t, ok := parseDate(iso); ok {
		return t.Format("02.01.2006")
	}
	return iso
}

// avail is the balance of one type in one leave year.
