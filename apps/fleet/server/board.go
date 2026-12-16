package main

// The dispatch board (plan section 5.2, screen 14): GET /api/board/{date}?depot= answers both
// boards in one read. Board A groups the day's routes by status (Draft, Published, Loading, Out,
// Completed); the Loading column carries the depot's loading-bay count. Board B holds the day's
// unassigned orders and, per route that can still take work (draft to out), its pending orders,
// with the free capacity and the slack as numbers the client writes into the column title.

var boardStatuses = []string{"draft", "published", "loading", "out", "completed"}

type boardRoute struct {
	ID             int64   `json:"id"`
	Code           string  `json:"code"`
	DriverName     *string `json:"driverName"`
	Plate          *string `json:"plate"`
	Status         string  `json:"status"`
	Version        int     `json:"version"`
	StopsTotal     int     `json:"stopsTotal"`
	StopsDone      int     `json:"stopsDone"`
	LateMin        int     `json:"lateMin"`  // the worst lateness of a pending stop, 0 when none is late
	SlackMin       *int    `json:"slackMin"` // the smallest slack of a pending stop; null with none
	LoadPct        int     `json:"loadPct"`  // peak weight against the vehicle's capacity, 0 without a vehicle
	LateStops      int     `json:"lateStops"`
	HardViolations int     `json:"hardViolations"`
	ShiftStatus    *string `json:"shiftStatus"`
}

type boardColumn struct {
	Status string       `json:"status"`
	Routes []boardRoute `json:"routes"`
}

type boardOpen struct {
	ID       int64   `json:"id"`
	Code     string  `json:"code"`
	Status   string  `json:"status"`
	Version  int     `json:"version"`
	FreeG    *int    `json:"freeG"` // capacity minus the peak load; null without a vehicle
	SlackMin *int    `json:"slackMin"`
	Orders   []order `json:"orders"`
}

// board is GET /api/board/{date}?depot=.
func (s *Server) board(c *Ctx) (any, error) {
	day := c.r.PathValue("date")
	if !isDate(day) {
		return nil, fieldProblem("date", "Use a date as YYYY-MM-DD.", "Bruk en dato som ÅÅÅÅ-MM-DD.")
	}
	depot, err := c.queryDepot()
	if err != nil {
		return nil, err
	}
	var name string
	var bays int
	if err := c.db.QueryRow("SELECT name,loading_bays FROM depots WHERE id=?", depot).Scan(&name, &bays); err != nil {
		return nil, fieldProblem("depot", "There is no such depot.", "Depotet finnes ikke.")
	}
	rows, err := c.db.Query("SELECT "+routeColumns+" FROM "+routeFrom+" WHERE r.planned_on=? AND r.depot_id=? AND r.status<>'cancelled' ORDER BY r.code", day, depot)
	if err != nil {
		return nil, err
	}
	var all []routeRow
	for rows.Next() {
		r, err := scanRoute(rows)
		if err != nil {
			rows.Close()
			return nil, err
		}
		all = append(all, r)
	}
	rows.Close()
	columns := make([]boardColumn, 0, len(boardStatuses))
	for _, st := range boardStatuses {
		columns = append(columns, boardColumn{Status: st, Routes: []boardRoute{}})
	}
	open := []boardOpen{}
	for _, r := range all {
		in, err := loadPlanInput(c.db, r.ID)
		if err != nil {
			return nil, err
		}
		p := computeSchedule(in)
		br := boardRoute{ID: r.ID, Code: r.Code, DriverName: r.DriverName, Plate: r.Plate, Status: r.Status, Version: r.Version,
			StopsTotal: r.StopsTotal, StopsDone: r.StopsDone, LateStops: r.LateStops, HardViolations: r.HardViol, ShiftStatus: r.ShiftStatus}
		if r.CapacityG != nil && *r.CapacityG > 0 {
			br.LoadPct = 100 * r.PeakG / *r.CapacityG
		}
		for _, st := range p.Stops {
			if st.Status != "pending" {
				continue
			}
			if st.LateMin > br.LateMin {
				br.LateMin = st.LateMin
			}
			if br.SlackMin == nil || st.SlackMin < *br.SlackMin {
				v := st.SlackMin
				br.SlackMin = &v
			}
		}
		for i := range columns {
			if columns[i].Status == r.Status {
				columns[i].Routes = append(columns[i].Routes, br)
			}
		}
		if r.Status == "completed" {
			continue
		}
		bo := boardOpen{ID: r.ID, Code: r.Code, Status: r.Status, Version: r.Version, SlackMin: br.SlackMin, Orders: []order{}}
		if r.CapacityG != nil {
			free := *r.CapacityG - r.PeakG
			bo.FreeG = &free
		}
		orows, err := c.db.Query("SELECT "+orderColumns+" FROM "+orderFrom+` WHERE o.route_id=? AND EXISTS(SELECT 1 FROM stops s WHERE s.order_id=o.id AND s.route_id=o.route_id AND s.status='pending')
			ORDER BY (SELECT s.seq FROM stops s WHERE s.order_id=o.id AND s.route_id=o.route_id AND s.status='pending')`, r.ID)
		if err != nil {
			return nil, err
		}
		for orows.Next() {
			o, err := scanOrder(orows)
			if err != nil {
				orows.Close()
				return nil, err
			}
			bo.Orders = append(bo.Orders, o)
		}
		orows.Close()
		open = append(open, bo)
	}
	unassigned := []order{}
	urows, err := c.db.Query("SELECT "+orderColumns+" FROM "+orderFrom+" WHERE o.depot_id=? AND o.due_on=? AND o.status='new' ORDER BY o.window_from_min,o.id LIMIT 500", depot, day)
	if err != nil {
		return nil, err
	}
	for urows.Next() {
		o, err := scanOrder(urows)
		if err != nil {
			urows.Close()
			return nil, err
		}
		unassigned = append(unassigned, o)
	}
	urows.Close()
	return map[string]any{"date": day, "depotId": depot, "depotName": name, "loadingBays": bays,
		"columns": columns, "unassigned": unassigned, "open": open}, nil
}
