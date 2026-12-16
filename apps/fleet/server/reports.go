package main

import (
	"strconv"
	"strings"
)

// likePattern escapes % _ and \ so a search for "50%" finds that text (for a LIKE ... ESCAPE '\').
func likePattern(text string) string {
	return "%" + strings.NewReplacer(`\`, `\\`, "%", `\%`, "_", `\_`).Replace(text) + "%"
}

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

func (q *Ctx) counts(query string, args ...any) ([]count, error) {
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

func (s *Server) dashboard(q *Ctx) (any, error) {
	days := 30
	if raw := q.r.URL.Query().Get("days"); raw != "" {
		n, err := strconv.Atoi(raw)
		if err != nil || n < 1 || n > 90 {
			return nil, fieldProblem("days", "Days must be between 1 and 90.", "Dager må være mellom 1 og 90.")
		}
		days = n
	}
	today := s.today()
	from := addDays(today, -(days - 1))
	out := map[string]any{"days": days, "from": from, "to": today}
	var err error
	if out["ordersByStatus"], err = q.counts("SELECT status,COUNT(*) FROM orders WHERE due_on>=? GROUP BY status ORDER BY status", addDays(today, -windowDays)); err != nil {
		return nil, err
	}
	if out["openExceptionsByKind"], err = q.counts("SELECT kind,COUNT(*) FROM exceptions WHERE status<>'resolved' GROUP BY kind ORDER BY kind"); err != nil {
		return nil, err
	}
	if out["vehiclesByStatus"], err = q.counts("SELECT status,COUNT(*) FROM vehicles GROUP BY status ORDER BY status"); err != nil {
		return nil, err
	}
	if out["routesByStatusToday"], err = q.counts("SELECT status,COUNT(*) FROM routes WHERE planned_on=? GROUP BY status ORDER BY status", today); err != nil {
		return nil, err
	}
	rows, err := q.db.Query(`SELECT day,SUM(delivered),SUM(on_time),SUM(windowed)-SUM(on_time),SUM(failed)
		FROM daily_stats WHERE day>=? AND day<=? GROUP BY day ORDER BY day`, from, today)
	if err != nil {
		return nil, err
	}
	defer rows.Close()
	perf := []dayPerformance{}
	var windowed, onTime int
	for rows.Next() {
		var d dayPerformance
		if err := rows.Scan(&d.Date, &d.Delivered, &d.OnTime, &d.Late, &d.Failed); err != nil {
			return nil, err
		}
		if w := d.OnTime + d.Late; w > 0 {
			d.Rate = float64(d.OnTime) / float64(w)
		}
		windowed += d.OnTime + d.Late
		onTime += d.OnTime
		perf = append(perf, d)
	}
	if err := rows.Err(); err != nil {
		return nil, err
	}
	out["performance"] = perf
	rate := 0.0
	if windowed > 0 {
		rate = float64(onTime) / float64(windowed)
	}
	var open, exceptions, todayRoutes, available, maintenance, dueSoon int
	_ = q.db.QueryRow("SELECT COUNT(*) FROM orders WHERE status IN ('new','planned','dispatched','out')").Scan(&open)
	_ = q.db.QueryRow("SELECT COUNT(*) FROM exceptions WHERE status<>'resolved'").Scan(&exceptions)
	_ = q.db.QueryRow("SELECT COUNT(*) FROM routes WHERE planned_on=? AND status<>'cancelled'", today).Scan(&todayRoutes)
	_ = q.db.QueryRow("SELECT COUNT(*) FROM vehicles WHERE status='in_service'").Scan(&available)
	_ = q.db.QueryRow("SELECT COUNT(*) FROM vehicles WHERE status='workshop'").Scan(&maintenance)
	_ = q.db.QueryRow(`SELECT COUNT(DISTINCT p.vehicle_id) FROM maintenance_plans p JOIN vehicles v ON v.id=p.vehicle_id
		WHERE p.active=1 AND v.status<>'retired' AND p.next_due_on<=?`, addDays(today, 14)).Scan(&dueSoon)
	out["tiles"] = map[string]any{
		"openOrders": open, "openExceptions": exceptions, "todayRoutes": todayRoutes,
		"vehiclesAvailable": available, "vehiclesInMaintenance": maintenance, "serviceDueSoon": dueSoon,
		"onTimeRate": rate, "delivered": onTime,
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
func (s *Server) search(q *Ctx) (any, error) {
	text := strings.TrimSpace(q.r.URL.Query().Get("q"))
	if text == "" {
		return map[string]any{"items": []hit{}}, nil
	}
	if len(text) > 60 {
		return nil, fieldProblem("q", "Use at most 60 characters.", "Bruk høyst 60 tegn.")
	}
	l := likePattern(text)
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
	if err := add("order", `SELECT id,number,customer_name||' - '||city FROM orders WHERE number LIKE ? ESCAPE '\' OR customer_name LIKE ? ESCAPE '\' ORDER BY number LIMIT 6`, l, l); err != nil {
		return nil, err
	}
	if err := add("vehicle", `SELECT id,plate,kind||' - '||status FROM vehicles WHERE plate LIKE ? ESCAPE '\' OR model LIKE ? ESCAPE '\' ORDER BY plate LIMIT 4`, l, l); err != nil {
		return nil, err
	}
	if err := add("customer", `SELECT id,name,number FROM customers WHERE name LIKE ? ESCAPE '\' OR number LIKE ? ESCAPE '\' ORDER BY name LIMIT 4`, l, l); err != nil {
		return nil, err
	}
	if err := add("driver", `SELECT id,name,licence FROM drivers WHERE name LIKE ? ESCAPE '\' OR employee_no LIKE ? ESCAPE '\' ORDER BY name LIMIT 4`, l, l); err != nil {
		return nil, err
	}
	if err := add("route", `SELECT id,code,planned_on||' - '||status FROM routes WHERE code LIKE ? ESCAPE '\' ORDER BY planned_on DESC LIMIT 4`, l); err != nil {
		return nil, err
	}
	return map[string]any{"items": out}, nil
}
