package main

import (
	"strconv"
	"strings"
)

type count struct {
	Key   string `json:"key"`
	Count int    `json:"count"`
}

type dayPerformance struct {
	Date      string  `json:"date"`
	Delivered int     `json:"delivered"`
	OnTime    int     `json:"onTime"`
	Late      int     `json:"late"`
	Failed    int     `json:"failed"`
	Rate      float64 `json:"rate"`
}

func (s *Server) registerReports() {
	s.handle("GET /api/dashboard", s.dashboard, "dispatcher", "manager")
	s.handle("GET /api/search", s.search, "dispatcher", "manager")
}

func (q *request) counts(query string, args ...any) ([]count, error) {
	rows, err := q.db.Query(query, args...)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	out := []count{}
	for rows.Next() {
		var c count
		if err := rows.Scan(&c.Key, &c.Count); err != nil {
			return nil, err
		}
		out = append(out, c)
	}
	return out, rows.Err()
}

func (s *Server) dashboard(q *request) (any, error) {
	days := 30
	if raw := q.r.URL.Query().Get("days"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 || n > 90 {
			return nil, fieldProblem("days", "Days must be between 1 and 90.")
		}
		days = n
	}
	today := s.now().UTC()
	from := today.AddDate(0, 0, -(days - 1)).Format("2006-01-02")
	out := map[string]any{"days": days, "from": from, "to": today.Format("2006-01-02")}
	var err error
	if out["ordersByStatus"], err = q.counts("SELECT status,COUNT(*) FROM orders GROUP BY status ORDER BY status"); err != nil {
		return nil, err
	}
	if out["openExceptionsByKind"], err = q.counts("SELECT kind,COUNT(*) FROM exceptions WHERE status='open' GROUP BY kind ORDER BY kind"); err != nil {
		return nil, err
	}
	if out["vehiclesByStatus"], err = q.counts("SELECT status,COUNT(*) FROM vehicles GROUP BY status ORDER BY status"); err != nil {
		return nil, err
	}
	if out["routesByStatusToday"], err = q.counts("SELECT status,COUNT(*) FROM routes WHERE planned_on=? GROUP BY status ORDER BY status", s.today()); err != nil {
		return nil, err
	}
	rows, err := q.db.Query(`SELECT substr(completed_at,1,10) d,
		SUM(CASE WHEN status='delivered' THEN 1 ELSE 0 END),
		SUM(CASE WHEN on_time=1 THEN 1 ELSE 0 END),
		SUM(CASE WHEN on_time=0 THEN 1 ELSE 0 END),
		SUM(CASE WHEN status='failed' THEN 1 ELSE 0 END)
		FROM stops WHERE completed_at>=? GROUP BY d ORDER BY d`, from)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	perf := []dayPerformance{}
	var delivered, onTime int
	for rows.Next() {
		var d dayPerformance
		if err := rows.Scan(&d.Date, &d.Delivered, &d.OnTime, &d.Late, &d.Failed); err != nil {
			return nil, err
		}
		if d.Delivered > 0 {
			d.Rate = float64(d.OnTime) / float64(d.Delivered)
		}
		delivered += d.Delivered
		onTime += d.OnTime
		perf = append(perf, d)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	out["performance"] = perf
	rate := 0.0
	if delivered > 0 {
		rate = float64(onTime) / float64(delivered)
	}
	var open, exceptions, todayRoutes, available, maintenance, dueSoon int
	_ = q.db.QueryRow("SELECT COUNT(*) FROM orders WHERE status IN ('new','planned','dispatched')").Scan(&open)
	_ = q.db.QueryRow("SELECT COUNT(*) FROM exceptions WHERE status='open'").Scan(&exceptions)
	_ = q.db.QueryRow("SELECT COUNT(*) FROM routes WHERE planned_on=?", s.today()).Scan(&todayRoutes)
	_ = q.db.QueryRow("SELECT COUNT(*) FROM vehicles WHERE status='available'").Scan(&available)
	_ = q.db.QueryRow("SELECT COUNT(*) FROM vehicles WHERE status='maintenance'").Scan(&maintenance)
	_ = q.db.QueryRow("SELECT COUNT(*) FROM vehicles WHERE status<>'retired' AND next_service_on<=?", today.AddDate(0, 0, 14).Format("2006-01-02")).Scan(&dueSoon)
	out["tiles"] = map[string]any{
		"openOrders": open, "openExceptions": exceptions, "todayRoutes": todayRoutes,
		"vehiclesAvailable": available, "vehiclesInMaintenance": maintenance, "serviceDueSoon": dueSoon,
		"onTimeRate": rate, "delivered": delivered,
	}
	return out, nil
}

type hit struct {
	Kind  string `json:"kind"`
	ID    int64  `json:"id"`
	Title string `json:"title"`
	Hint  string `json:"hint"`
}

// search feeds the command palette: a few orders, vehicles and drivers.
func (s *Server) search(q *request) (any, error) {
	text := strings.TrimSpace(q.r.URL.Query().Get("q"))
	if text == "" {
		return map[string]any{"items": []hit{}}, nil
	}
	if len(text) > 60 {
		return nil, fieldProblem("q", "Use at most 60 characters.")
	}
	l := like(text)
	out := []hit{}
	add := func(kind, query string, args ...any) error {
		rows, err := q.db.Query(query, args...)
		if err != nil {
			return err
		}
		defer rows.Close()
		for rows.Next() {
			h := hit{Kind: kind}
			if err := rows.Scan(&h.ID, &h.Title, &h.Hint); err != nil {
				return err
			}
			out = append(out, h)
		}
		return rows.Err()
	}
	if err := add("order", `SELECT id,number,customer||' - '||city FROM orders WHERE number LIKE ? ESCAPE '\' OR customer LIKE ? ESCAPE '\' ORDER BY number LIMIT 6`, l, l); err != nil {
		return nil, err
	}
	if err := add("vehicle", `SELECT id,plate,kind||' - '||status FROM vehicles WHERE plate LIKE ? ESCAPE '\' ORDER BY plate LIMIT 4`, l); err != nil {
		return nil, err
	}
	if err := add("driver", `SELECT id,name,licence FROM drivers WHERE name LIKE ? ESCAPE '\' ORDER BY name LIMIT 4`, l); err != nil {
		return nil, err
	}
	if err := add("route", `SELECT id,code,planned_on||' - '||status FROM routes WHERE code LIKE ? ESCAPE '\' ORDER BY planned_on DESC LIMIT 4`, l); err != nil {
		return nil, err
	}
	return map[string]any{"items": out}, nil
}
