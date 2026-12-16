package main

// rowsToList runs a fixed query and returns one map per row; reference lists are small.
func rowsToList(db DB, query string, keys []string, args ...any) ([]map[string]any, error) {
	rows, err := db.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []map[string]any{}
	for rows.Next() {
		vals := make([]any, len(keys))
		ptrs := make([]any, len(keys))
		for i := range vals {
			ptrs[i] = &vals[i]
		}
		if err = rows.Scan(ptrs...); err != nil {
			return nil, err
		}
		m := map[string]any{}
		for i, k := range keys {
			if b, ok := vals[i].([]byte); ok {
				vals[i] = string(b)
			}
			m[k] = vals[i]
		}
		out = append(out, m)
	}
	return out, rows.Err()
}

func (s *Server) termsList(c *Ctx) (any, error) {
	return rowsToList(c.DB, `SELECT id,name,starts_on,ends_on,status,version,academic_year_id FROM terms ORDER BY starts_on`,
		[]string{"id", "name", "startsOn", "endsOn", "status", "version", "academicYearId"})
}

func (s *Server) groupsList(c *Ctx) (any, error) {
	return rowsToList(c.DB, `SELECT id,name,year_level,homeroom_teacher_id,room_id,version FROM groups ORDER BY year_level,name`,
		[]string{"id", "name", "yearLevel", "homeroomTeacherId", "roomId", "version"})
}

func (s *Server) departmentsList(c *Ctx) (any, error) {
	return rowsToList(c.DB, `SELECT id,name FROM departments ORDER BY name`, []string{"id", "name"})
}

func (s *Server) periodsList(c *Ctx) (any, error) {
	return rowsToList(c.DB, `SELECT id,number,starts_min,ends_min FROM periods ORDER BY number`,
		[]string{"id", "number", "startsMin", "endsMin"})
}

func (s *Server) roomsList(c *Ctx) (any, error) {
	// lessons this week: the school week (Monday to Friday) of the clock's day, cancelled ones left out
	day := schoolToday(c.Now())
	monday := day.AddDate(0, 0, -((int(day.Weekday()) + 6) % 7))
	return rowsToList(c.DB, `SELECT r.id,r.code,r.building,r.floor,r.capacity,r.type,r.active,r.version,
		(SELECT count(*) FROM lessons l WHERE l.room_id=r.id AND l.status<>'cancelled' AND l.date BETWEEN ? AND ?)
		FROM rooms r ORDER BY r.building,r.code`,
		[]string{"id", "code", "building", "floor", "capacity", "type", "active", "version", "lessonsWeek"},
		monday.Format("2006-01-02"), monday.AddDate(0, 0, 4).Format("2006-01-02"))
}
