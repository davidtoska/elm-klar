package main

import "time"

// The three charts of the office start page (S21). Each is its own request so each fails alone.

// chartAttendance is the attendance rate (basis points) per school day of the last eight weeks.
func (s *Server) chartAttendance(c *Ctx) (any, error) {
	today, _ := time.Parse("2006-01-02", schoolDate(c.Now()))
	rows, err := c.DB.Query(`SELECT date,sum(marks),sum(absent)+sum(excused) FROM student_days WHERE date>? AND date<=? GROUP BY date ORDER BY date`,
		today.AddDate(0, 0, -56).Format("2006-01-02"), today.Format("2006-01-02"))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	days := []map[string]any{}
	for rows.Next() {
		var date string
		var marks, lost int64
		if err = rows.Scan(&date, &marks, &lost); err != nil {
			return nil, err
		}
		if marks > 0 {
			days = append(days, map[string]any{"date": date, "rateBp": rateBp(int(marks-lost), int(marks))})
		}
	}
	return map[string]any{"days": days}, rows.Err()
}

// chartAbsences counts absent and excused marks of the last 30 days by year level.
func (s *Server) chartAbsences(c *Ctx) (any, error) {
	today := schoolDate(c.Now())
	t, _ := time.Parse("2006-01-02", today)
	rows, err := c.DB.Query(`SELECT st.year_level,sum(d.absent)+sum(d.excused) FROM student_days d JOIN students st ON st.id=d.student_id
		WHERE d.date>? AND d.date<=? GROUP BY st.year_level ORDER BY st.year_level`, t.AddDate(0, 0, -30).Format("2006-01-02"), today)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	years := []map[string]any{}
	for rows.Next() {
		var year, n int64
		if err = rows.Scan(&year, &n); err != nil {
			return nil, err
		}
		years = append(years, map[string]any{"year": year, "count": n})
	}
	return map[string]any{"years": years}, rows.Err()
}

// chartGrades counts the sections of the current term by grade status.
func (s *Server) chartGrades(c *Ctx) (any, error) {
	rows, err := c.DB.Query(`SELECT grade_status,count(*) FROM sections WHERE term_id=? AND status<>'cancelled' GROUP BY 1`, currentTermID(c.DB, schoolDate(c.Now())))
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	counts := map[string]int64{}
	for rows.Next() {
		var st string
		var n int64
		if err = rows.Scan(&st, &n); err != nil {
			return nil, err
		}
		counts[st] = n
	}
	out := []map[string]any{}
	for _, st := range gradeStatuses {
		out = append(out, map[string]any{"status": st, "count": counts[st]})
	}
	return map[string]any{"statuses": out}, rows.Err()
}
